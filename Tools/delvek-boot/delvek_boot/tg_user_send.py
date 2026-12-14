"""Premium user → Telegram channel upload; bot then copies the post to users.

Bot API caps direct uploads at ~50 MB. A Telegram Premium user session uploads
the IPA into ``STORE_BOT_TG_CHANNEL``; the bot (admin on that channel) copies
the channel message to the requester with the branded caption + buttons.
"""

from __future__ import annotations

import asyncio
import fcntl
import os
import shutil
import time
from pathlib import Path

_MAX_PREMIUM_BYTES = 4 * 1024 * 1024 * 1024 - (1024 * 1024)


def _store_root(root: Path | None = None) -> Path:
    if root is not None:
        return Path(root)
    return Path(os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot"))


def _file_config(root: Path | None = None) -> dict:
    path = _store_root(root) / "tg-config.json"
    if not path.is_file():
        return {}
    try:
        import json

        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def api_credentials(root: Path | None = None) -> tuple[int, str] | None:
    raw_id = (os.environ.get("STORE_BOT_TG_API_ID") or os.environ.get("TG_API_ID") or "").strip()
    api_hash = (os.environ.get("STORE_BOT_TG_API_HASH") or os.environ.get("TG_API_HASH") or "").strip()
    if not raw_id or not api_hash:
        cfg = _file_config(root)
        raw_id = raw_id or str(cfg.get("apiId") or "").strip()
        api_hash = api_hash or str(cfg.get("apiHash") or "").strip()
    if not str(raw_id).isdigit() or not api_hash:
        return None
    return int(raw_id), api_hash


def session_path(root: Path | None = None) -> Path:
    env = (os.environ.get("STORE_BOT_TG_SESSION_PATH") or "").strip()
    if env:
        return Path(env)
    return _store_root(root) / "tg-user.session"


def string_session() -> str:
    return (os.environ.get("STORE_BOT_TG_SESSION") or os.environ.get("TG_SESSION") or "").strip()


def normalize_channel_ref(raw: str) -> str:
    """Normalize channel ids to Bot API ``-100…`` when possible.

    Accepts ``-1004317220426``, ``1004317220426`` (minus omitted), bare
    Telethon ids like ``4317220426``, @username, or invite links.
    """
    s = str(raw or "").strip()
    if not s:
        return ""
    if s.startswith("@") or "://" in s or "t.me/" in s.lower():
        return s
    # Strip spaces / invisible junk from pasted ids.
    compact = "".join(ch for ch in s if ch.isdigit() or ch == "-")
    if compact.startswith("-100") and compact[4:].isdigit():
        return compact
    # User dropped the leading minus: 1004317220426 → -1004317220426
    if compact.startswith("100") and compact.isdigit() and len(compact) >= 10:
        return "-" + compact
    # Bare channel/megagroup id → Bot API form
    if compact.isdigit() and 5 <= len(compact) <= 14:
        return f"-100{compact}"
    return s


def channel_ref(root: Path | None = None) -> str:
    env = (
        os.environ.get("STORE_BOT_TG_CHANNEL")
        or os.environ.get("TG_CHANNEL")
        or ""
    ).strip()
    if env:
        return normalize_channel_ref(env)
    return normalize_channel_ref(str(_file_config(root).get("channel") or "").strip())


def channel_invite(root: Path | None = None) -> str:
    return str(_file_config(root).get("channelInvite") or "").strip()


async def resolve_channel_entity(client, channel: str, root: Path | None = None):
    """Resolve Bot API (-100…) / invite / @name into a Telethon entity."""
    from telethon.tl.types import PeerChannel

    raw = normalize_channel_ref(channel)
    invite = channel_invite(root)
    last_err: Exception | None = None
    for candidate in (c for c in (invite, raw) if c):
        try:
            if candidate.startswith("-100") and candidate[4:].isdigit():
                return await client.get_entity(PeerChannel(int(candidate[4:])))
            if candidate.isdigit():
                return await client.get_entity(PeerChannel(int(candidate)))
            return await client.get_entity(candidate)
        except Exception as e:  # noqa: BLE001 — try next candidate
            last_err = e
            continue
    raise RuntimeError(f"cannot resolve channel {raw!r}: {last_err}")


def available(root: Path | None = None) -> bool:
    if api_credentials(root) is None or not channel_ref(root):
        return False
    if string_session():
        return True
    path = session_path(root)
    return path.is_file() or Path(str(path) + ".session").is_file()


def max_attach_bytes(root: Path | None = None) -> int:
    return _MAX_PREMIUM_BYTES if available(root) else 49 * 1024 * 1024


def _client(api_id: int, api_hash: str, root: Path | None):
    from telethon import TelegramClient
    from telethon.sessions import StringSession

    sess = string_session()
    if sess:
        return TelegramClient(StringSession(sess), api_id, api_hash)
    return TelegramClient(str(session_path(root)), api_id, api_hash)


def _session_lock_path(root: Path | None = None) -> Path:
    return session_path(root).with_suffix(session_path(root).suffix + ".lock")


def upload_to_channel(
    file_path: Path,
    *,
    display_name: str,
    thumb: Path | None = None,
    root: Path | None = None,
) -> tuple[int | str, int]:
    """Upload IPA to the staging channel as the Premium user.

    Returns ``(channel_id, message_id)`` for Bot API ``copyMessage``.

    Serializes Telethon access with a file lock — the SQLite session DB
    raises ``database is locked`` if two clients open it at once.
    """
    creds = api_credentials(root)
    if creds is None:
        raise RuntimeError("STORE_BOT_TG_API_ID / STORE_BOT_TG_API_HASH not set")
    channel = channel_ref(root)
    if not channel:
        raise RuntimeError("STORE_BOT_TG_CHANNEL not set")
    api_id, api_hash = creds
    path = Path(file_path)
    if not path.is_file():
        raise RuntimeError(f"missing file: {path}")
    size = path.stat().st_size
    if size > _MAX_PREMIUM_BYTES:
        raise RuntimeError(f"file too large for Telegram Premium ({size} bytes)")

    try:
        from telethon.tl.types import Channel
    except ImportError as e:
        raise RuntimeError("telethon is not installed") from e

    lock_path = _session_lock_path(root)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 180.0
    with open(lock_path, "a+", encoding="utf-8") as lock_file:
        while True:
            try:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.time() >= deadline:
                    raise RuntimeError(
                        "Telegram session busy — another channel upload is in progress"
                    )
                time.sleep(0.4)
        try:
            return _upload_to_channel_locked(
                path,
                display_name=display_name,
                thumb=thumb,
                root=root,
                api_id=api_id,
                api_hash=api_hash,
                channel=channel,
                Channel=Channel,
            )
        finally:
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)


def _upload_to_channel_locked(
    path: Path,
    *,
    display_name: str,
    thumb: Path | None,
    root: Path | None,
    api_id: int,
    api_hash: str,
    channel: str,
    Channel: type,
) -> tuple[int | str, int]:
    thumb_path = Path(thumb) if thumb and Path(thumb).is_file() else None
    last_err: Exception | None = None
    for attempt in range(1, 6):
        client = _client(api_id, api_hash, root)

        async def _run() -> tuple[int | str, int]:
            await client.connect()
            if not await client.is_user_authorized():
                await client.disconnect()
                raise RuntimeError(
                    "Telegram user session not authorized — run scripts/tg_premium_login.py"
                )
            entity = await resolve_channel_entity(client, channel, root)
            # Telethon channel ids are bare; Bot API wants -100xxxxxxxxxx.
            if isinstance(entity, Channel):
                bot_chat_id: int | str = int(f"-100{int(entity.id)}")
            elif hasattr(entity, "id"):
                bot_chat_id = int(entity.id)
            else:
                bot_chat_id = channel

            upload_path = path
            tmp: Path | None = None
            wanted = (display_name or path.name).strip() or path.name
            if wanted != path.name:
                tmp = path.with_name(wanted)
                if not tmp.exists():
                    try:
                        os.link(path, tmp)
                    except OSError:
                        shutil.copy2(path, tmp)
                    upload_path = tmp

            try:
                from . import tg_fast_upload

                try:
                    uploaded = await tg_fast_upload.upload_file_parallel(
                        client,
                        Path(upload_path),
                    )
                    message = await client.send_file(
                        entity,
                        uploaded,
                        caption=None,
                        force_document=True,
                        allow_cache=False,
                        thumb=str(thumb_path) if thumb_path else None,
                    )
                except Exception:
                    # Parallel path failed — fall back to stock serial upload.
                    message = await client.send_file(
                        entity,
                        str(upload_path),
                        caption=None,
                        force_document=True,
                        allow_cache=False,
                        thumb=str(thumb_path) if thumb_path else None,
                    )
            finally:
                if tmp is not None and tmp != path and tmp.exists():
                    try:
                        tmp.unlink()
                    except OSError:
                        pass

            await client.disconnect()
            mid = int(getattr(message, "id", 0) or 0)
            if mid <= 0:
                raise RuntimeError("channel upload returned no message id")
            return bot_chat_id, mid

        try:
            return asyncio.run(_run())
        except Exception as e:  # noqa: BLE001 — retry sqlite lock only
            last_err = e
            if "database is locked" not in str(e).lower() or attempt >= 5:
                raise
            time.sleep(0.6 * attempt)
            continue
    raise RuntimeError(f"channel upload failed: {last_err}")


# Kept for older call sites / tests — prefer upload_to_channel.
def send_document(
    chat_id: int,
    file_path: Path,
    *,
    caption: str = "",
    root: Path | None = None,
) -> None:
    raise RuntimeError(
        "Direct Premium DM send is disabled — use channel upload + bot copyMessage"
    )
