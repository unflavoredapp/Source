"""Send large Telegram documents via the operator’s Premium user account.

Bot API caps uploads at ~50 MB. A Telegram Premium user session (Telethon)
can attach up to ~4 GB. Commands still go through the bot token; only the
file bytes use this user client when configured.
"""

from __future__ import annotations

import asyncio
import os
from pathlib import Path

_MAX_PREMIUM_BYTES = 4 * 1024 * 1024 * 1024 - (1024 * 1024)


def api_credentials() -> tuple[int, str] | None:
    raw_id = (os.environ.get("STORE_BOT_TG_API_ID") or os.environ.get("TG_API_ID") or "").strip()
    api_hash = (os.environ.get("STORE_BOT_TG_API_HASH") or os.environ.get("TG_API_HASH") or "").strip()
    if not raw_id.isdigit() or not api_hash:
        return None
    return int(raw_id), api_hash


def session_path(root: Path | None = None) -> Path:
    env = (os.environ.get("STORE_BOT_TG_SESSION_PATH") or "").strip()
    if env:
        return Path(env)
    base = Path(root) if root is not None else Path(
        os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot")
    )
    return base / "tg-user.session"


def string_session() -> str:
    return (os.environ.get("STORE_BOT_TG_SESSION") or os.environ.get("TG_SESSION") or "").strip()


def available(root: Path | None = None) -> bool:
    if api_credentials() is None:
        return False
    if string_session():
        return True
    path = session_path(root)
    # Telethon writes path.session (adds suffix) or uses path as-is.
    return path.is_file() or Path(str(path) + ".session").is_file()


def max_attach_bytes(root: Path | None = None) -> int:
    return _MAX_PREMIUM_BYTES if available(root) else 49 * 1024 * 1024


def send_document(
    chat_id: int,
    file_path: Path,
    *,
    caption: str = "",
    root: Path | None = None,
) -> None:
    """Upload ``file_path`` to ``chat_id`` as the Premium user. Raises on failure."""
    creds = api_credentials()
    if creds is None:
        raise RuntimeError("STORE_BOT_TG_API_ID / STORE_BOT_TG_API_HASH not set")
    api_id, api_hash = creds
    path = Path(file_path)
    if not path.is_file():
        raise RuntimeError(f"missing file: {path}")
    size = path.stat().st_size
    if size > _MAX_PREMIUM_BYTES:
        raise RuntimeError(f"file too large for Telegram Premium ({size} bytes)")

    try:
        from telethon import TelegramClient
        from telethon.sessions import StringSession
    except ImportError as e:
        raise RuntimeError("telethon is not installed") from e

    sess = string_session()
    if sess:
        client = TelegramClient(StringSession(sess), api_id, api_hash)
    else:
        client = TelegramClient(str(session_path(root)), api_id, api_hash)

    async def _run() -> None:
        await client.connect()
        if not await client.is_user_authorized():
            await client.disconnect()
            raise RuntimeError(
                "Telegram user session not authorized — run scripts/tg_premium_login.py"
            )
        await client.send_file(
            int(chat_id),
            str(path),
            caption=(caption or "")[:1024] or None,
            force_document=True,
            allow_cache=False,
        )
        await client.disconnect()

    asyncio.run(_run())
