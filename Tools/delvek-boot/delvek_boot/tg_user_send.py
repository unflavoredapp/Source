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


def download_channel_thumb(message_id: int, dest: Path, *, root: Path | None = None) -> Path:
    """Save the channel post thumbnail so a patched IPA can reuse the app icon."""
    creds = api_credentials(root)
    channel = channel_ref(root)
    if creds is None or not channel:
        raise RuntimeError("Telegram channel download is not configured")
    api_id, api_hash = creds
    lock_path = _session_lock_path(root)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 120.0
    with open(lock_path, "a+", encoding="utf-8") as lock_file:
        while True:
            try:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.time() >= deadline:
                    raise RuntimeError("Telegram session busy — icon download waited too long")
                time.sleep(0.4)
        try:
            client = _client(api_id, api_hash, root)

            async def _run() -> Path:
                await client.connect()
                try:
                    if not await client.is_user_authorized():
                        raise RuntimeError("Telegram user session not authorized")
                    entity = await resolve_channel_entity(client, channel, root)
                    message = await client.get_messages(entity, ids=int(message_id))
                    if message is None:
                        raise RuntimeError(f"channel message {message_id} not found")
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    saved = await client.download_media(message, file=str(dest), thumb=-1)
                    if not saved or not dest.is_file() or dest.stat().st_size < 32:
                        raise RuntimeError("channel thumbnail download failed")
                    return dest
                finally:
                    await client.disconnect()

            return asyncio.run(_run())
        finally:
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)


def document_thumb(thumb: Path | None) -> Path | None:
    """Telegram document thumbnails must be JPEG. IPA icons are often PNG."""
    if thumb is None:
        return None
    path = Path(thumb)
    if not path.is_file():
        return None
    try:
        header = path.read_bytes()[:3]
    except OSError:
        return None
    if header.startswith(b"\xff\xd8\xff"):
        return path
    dest = path.with_suffix(".jpg")
    converted = _png_file_to_jpeg(path, dest)
    return converted if converted is not None else path


def delete_channel_message(message_id: int, *, root: Path | None = None) -> None:
    """Remove a staging channel post after the bot has copied it to the user."""
    mid = int(message_id or 0)
    if mid <= 0:
        raise RuntimeError("channel message id is missing")
    creds = api_credentials(root)
    channel = channel_ref(root)
    if creds is None or not channel:
        raise RuntimeError("Telegram channel delete is not configured")
    api_id, api_hash = creds
    lock_path = _session_lock_path(root)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 60.0
    with open(lock_path, "a+", encoding="utf-8") as lock_file:
        while True:
            try:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.time() >= deadline:
                    raise RuntimeError("Telegram session busy — channel delete waited too long")
                time.sleep(0.4)
        try:
            client = _client(api_id, api_hash, root)

            async def _run() -> None:
                await client.connect()
                try:
                    if not await client.is_user_authorized():
                        raise RuntimeError("Telegram user session not authorized")
                    entity = await resolve_channel_entity(client, channel, root)
                    await client.delete_messages(entity, [mid])
                finally:
                    await client.disconnect()

            asyncio.run(_run())
        finally:
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)


def channel_message_present(message_id: int, *, root: Path | None = None) -> bool | None:
    """True if the channel post is still there, False if it was deleted.

    None means the check could not run, so callers should keep the cached post.
    """
    if not available(root):
        return None
    try:
        mid = int(message_id)
    except (TypeError, ValueError):
        return False
    if mid <= 0:
        return False
    creds = api_credentials(root)
    channel = channel_ref(root)
    if creds is None or not channel:
        return None
    api_id, api_hash = creds
    lock_path = _session_lock_path(root)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 25.0
    with open(lock_path, "a+", encoding="utf-8") as lock_file:
        while True:
            try:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.time() >= deadline:
                    return None
                time.sleep(0.4)
        try:
            client = _client(api_id, api_hash, root)

            async def _run() -> bool:
                await client.connect()
                try:
                    if not await client.is_user_authorized():
                        raise RuntimeError("Telegram user session not authorized")
                    entity = await resolve_channel_entity(client, channel, root)
                    message = await client.get_messages(entity, ids=mid)
                    if message is None or type(message).__name__ == "MessageEmpty":
                        return False
                    return int(getattr(message, "id", 0) or 0) == mid
                finally:
                    await client.disconnect()

            return bool(asyncio.run(_run()))
        except Exception:
            return None
        finally:
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)


def posted_channel_cache(adam: str, version: str, *, root: Path | None = None) -> dict | None:
    """Return the cached channel post only while that message still exists."""
    from . import channel_cache

    cached = channel_cache.lookup(adam, version, root=root)
    if not cached:
        return None
    present = channel_message_present(int(cached.get("messageId") or 0), root=root)
    if present is False:
        channel_cache.drop(adam, version, root=root)
        print(
            f"channel cache dropped missing message {cached.get('messageId')} for {adam} {version}",
            flush=True,
        )
        return None
    return cached


def upload_to_channel(
    file_path: Path,
    *,
    display_name: str,
    thumb: Path | None = None,
    root: Path | None = None,
    caption: str = "",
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
                caption=caption,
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
    caption: str = "",
) -> tuple[int | str, int]:
    thumb_path = document_thumb(thumb)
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
                        caption=(caption or None),
                        parse_mode="html" if caption else None,
                        force_document=True,
                        allow_cache=False,
                        thumb=str(thumb_path) if thumb_path else None,
                    )
                except Exception:
                    # Parallel path failed — fall back to stock serial upload.
                    message = await client.send_file(
                        entity,
                        str(upload_path),
                        caption=(caption or None),
                        parse_mode="html" if caption else None,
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


def _png_file_to_jpeg(src: Path, dest: Path) -> Path | None:
    try:
        width, height, rgb = _decode_png_rgb(src.read_bytes())
        jpeg = _encode_jpeg(width, height, rgb)
    except (OSError, ValueError, zlib_error()):
        return None
    if len(jpeg) < 32:
        return None
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(jpeg)
    return dest


def zlib_error():
    import zlib

    return zlib.error


def _decode_png_rgb(data: bytes) -> tuple[int, int, bytes]:
    import struct
    import zlib

    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("not a png")
    pos = 8
    width = height = 0
    bit_depth = color = interlace = 0
    idat = bytearray()
    palette = b""
    while pos + 8 <= len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, bit_depth, color, _comp, _filter, interlace = struct.unpack(">IIBBBBB", body)
        elif kind == b"PLTE":
            palette = body
        elif kind == b"IDAT":
            idat.extend(body)
        elif kind == b"IEND":
            break
    if width <= 0 or height <= 0 or bit_depth != 8 or interlace != 0:
        raise ValueError("unsupported png")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(color)
    if not channels:
        raise ValueError("unsupported png color")
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    rows = []
    prev = bytearray(stride)
    offset = 0
    for _ in range(height):
        filter_type = raw[offset]
        scan = bytearray(raw[offset + 1:offset + 1 + stride])
        offset += 1 + stride
        _unfilter_png_row(filter_type, scan, prev, channels)
        rows.append(bytes(scan))
        prev = scan
    rgb = bytearray(width * height * 3)
    out = 0
    for scan in rows:
        for x in range(width):
            i = x * channels
            if color == 6:
                r, g, b, a = scan[i:i + 4]
            elif color == 2:
                r, g, b = scan[i:i + 3]
                a = 255
            elif color == 4:
                r = g = b = scan[i]
                a = scan[i + 1]
            elif color == 0:
                r = g = b = scan[i]
                a = 255
            else:
                idx = scan[i] * 3
                r, g, b = palette[idx:idx + 3]
                a = 255
            if a != 255:
                r = (r * a + 255 * (255 - a)) // 255
                g = (g * a + 255 * (255 - a)) // 255
                b = (b * a + 255 * (255 - a)) // 255
            rgb[out:out + 3] = bytes((r, g, b))
            out += 3
    if width > 320 or height > 320:
        width, height, rgb = _shrink_rgb(width, height, bytes(rgb), 320)
    return width, height, bytes(rgb)


def _unfilter_png_row(filter_type: int, scan: bytearray, prev: bytearray, bpp: int) -> None:
    if filter_type == 0:
        return
    for i, value in enumerate(scan):
        left = scan[i - bpp] if i >= bpp else 0
        up = prev[i]
        up_left = prev[i - bpp] if i >= bpp else 0
        if filter_type == 1:
            scan[i] = (value + left) & 255
        elif filter_type == 2:
            scan[i] = (value + up) & 255
        elif filter_type == 3:
            scan[i] = (value + ((left + up) // 2)) & 255
        elif filter_type == 4:
            scan[i] = (value + _paeth(left, up, up_left)) & 255
        else:
            raise ValueError("bad png filter")


def _paeth(left: int, up: int, up_left: int) -> int:
    estimate = left + up - up_left
    dist_left = abs(estimate - left)
    dist_up = abs(estimate - up)
    dist_up_left = abs(estimate - up_left)
    if dist_left <= dist_up and dist_left <= dist_up_left:
        return left
    if dist_up <= dist_up_left:
        return up
    return up_left


def _shrink_rgb(width: int, height: int, rgb: bytes, limit: int) -> tuple[int, int, bytes]:
    scale = min(limit / width, limit / height)
    new_w = max(1, int(width * scale))
    new_h = max(1, int(height * scale))
    out = bytearray(new_w * new_h * 3)
    for y in range(new_h):
        src_y = min(height - 1, int(y / scale))
        for x in range(new_w):
            src_x = min(width - 1, int(x / scale))
            src = (src_y * width + src_x) * 3
            dest = (y * new_w + x) * 3
            out[dest:dest + 3] = rgb[src:src + 3]
    return new_w, new_h, bytes(out)


_JPEG_ZIGZAG = (
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
)
_JPEG_QY = (
    16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55,
    14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
    18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92,
    49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99,
)
_JPEG_QC = (
    17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
)
_JPEG_DC_Y = (
    (0, 2), (1, 3), (2, 3), (3, 3), (4, 3), (5, 3), (6, 4), (7, 5),
    (8, 6), (9, 7), (10, 8), (11, 9),
)
_JPEG_AC_Y = None  # filled below
_JPEG_DC_C = (
    (0, 2), (1, 2), (2, 2), (3, 3), (4, 4), (5, 5), (6, 6), (7, 7),
    (8, 8), (9, 9), (10, 10), (11, 11),
)


def _jpeg_ac_table(bits: tuple[int, ...], values: tuple[int, ...]) -> dict[int, tuple[int, int]]:
    table = {}
    code = 0
    index = 0
    for length, count in enumerate(bits, start=1):
        for _ in range(count):
            table[values[index]] = (code, length)
            code += 1
            index += 1
        code <<= 1
    return table


_JPEG_AC_LUMA = _jpeg_ac_table(
    (0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D),
    (
        0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
        0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, 0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
        0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28,
        0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
        0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
        0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
        0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
        0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
        0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
        0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
        0xF9, 0xFA,
    ),
)
_JPEG_AC_CHROMA = _jpeg_ac_table(
    (0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77),
    (
        0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
        0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0,
        0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24, 0x34, 0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26,
        0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
        0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
        0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
        0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5,
        0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
        0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
        0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
        0xF9, 0xFA,
    ),
)
_JPEG_DC_LUMA = _jpeg_ac_table((0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0), tuple(range(12)))
_JPEG_DC_CHROMA = _jpeg_ac_table((0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0), tuple(range(12)))


class _JpegBits:
    def __init__(self) -> None:
        self.out = bytearray()
        self.acc = 0
        self.n = 0

    def write(self, value: int, length: int) -> None:
        for shift in range(length - 1, -1, -1):
            self.acc = (self.acc << 1) | ((value >> shift) & 1)
            self.n += 1
            if self.n == 8:
                self.out.append(self.acc)
                if self.acc == 0xFF:
                    self.out.append(0)
                self.acc = 0
                self.n = 0

    def finish(self) -> bytes:
        if self.n:
            self.acc <<= 8 - self.n
            self.acc |= (1 << (8 - self.n)) - 1
            self.out.append(self.acc)
            if self.acc == 0xFF:
                self.out.append(0)
        return bytes(self.out)


def _encode_jpeg(width: int, height: int, rgb: bytes) -> bytes:
    import math

    def huffman_header(table_class: int, table_id: int, bits: tuple[int, ...], values: tuple[int, ...]) -> bytes:
        import struct

        payload = bytes((table_class << 4 | table_id,)) + bytes(bits) + bytes(values)
        return b"\xff\xc4" + struct.pack(">H", len(payload) + 2) + payload

    # Annex K tables, already expanded above for encoding.
    dc_luma_bits = (0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0)
    dc_luma_vals = tuple(range(12))
    dc_chroma_bits = (0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0)
    ac_luma_bits = (0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D)
    ac_chroma_bits = (0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77)

    body = bytearray(b"\xff\xd8")
    body += b"\xff\xdb\x00\x43\x00" + bytes(_JPEG_QY[i] for i in _JPEG_ZIGZAG)
    body += b"\xff\xdb\x00\x43\x01" + bytes(_JPEG_QC[i] for i in _JPEG_ZIGZAG)
    import struct

    body += b"\xff\xc0\x00\x11\x08" + struct.pack(">HH", height, width) + b"\x03\x01\x11\x00\x02\x11\x01\x03\x11\x01"
    body += huffman_header(0, 0, dc_luma_bits, dc_luma_vals)
    body += huffman_header(1, 0, ac_luma_bits, _ac_values(_JPEG_AC_LUMA))
    body += huffman_header(0, 1, dc_chroma_bits, dc_luma_vals)
    body += huffman_header(1, 1, ac_chroma_bits, _ac_values(_JPEG_AC_CHROMA))
    body += b"\xff\xda\x00\x0c\x03\x01\x00\x02\x11\x03\x11\x00\x3f\x00"

    cos = [[math.cos((2 * x + 1) * u * math.pi / 16) for x in range(8)] for u in range(8)]
    bits = _JpegBits()
    prev_dc = [0, 0, 0]

    def sample(px: int, py: int) -> tuple[int, int, int]:
        x = min(width - 1, max(0, px))
        y = min(height - 1, max(0, py))
        i = (y * width + x) * 3
        return rgb[i], rgb[i + 1], rgb[i + 2]

    for by in range(0, height, 8):
        for bx in range(0, width, 8):
            blocks = []
            for component in range(3):
                block = [0.0] * 64
                for y in range(8):
                    for x in range(8):
                        r, g, b = sample(bx + x, by + y)
                        if component == 0:
                            value = 0.299 * r + 0.587 * g + 0.114 * b - 128
                        elif component == 1:
                            value = -0.168736 * r - 0.331264 * g + 0.5 * b
                        else:
                            value = 0.5 * r - 0.418688 * g - 0.081312 * b
                        block[y * 8 + x] = value
                blocks.append(block)
            for component, block in enumerate(blocks):
                quant = _JPEG_QY if component == 0 else _JPEG_QC
                dct = [0] * 64
                for v in range(8):
                    for u in range(8):
                        total = 0.0
                        for y in range(8):
                            for x in range(8):
                                total += block[y * 8 + x] * cos[u][x] * cos[v][y]
                        cu = 1 / math.sqrt(2) if u == 0 else 1
                        cv = 1 / math.sqrt(2) if v == 0 else 1
                        dct[v * 8 + u] = int(round((cu * cv * total / 4) / quant[v * 8 + u]))
                dc = dct[0]
                diff = dc - prev_dc[component]
                prev_dc[component] = dc
                dc_table = _JPEG_DC_LUMA if component == 0 else _JPEG_DC_CHROMA
                ac_table = _JPEG_AC_LUMA if component == 0 else _JPEG_AC_CHROMA
                _write_dc(bits, dc_table, diff)
                run = 0
                for index in range(1, 64):
                    coeff = dct[_JPEG_ZIGZAG[index]]
                    if coeff == 0:
                        run += 1
                        continue
                    while run > 15:
                        code, length = ac_table[0xF0]
                        bits.write(code, length)
                        run -= 16
                    size = _bit_size(coeff)
                    symbol = (run << 4) | size
                    code, length = ac_table[symbol]
                    bits.write(code, length)
                    bits.write(_coeff_bits(coeff, size), size)
                    run = 0
                if run:
                    code, length = ac_table[0x00]
                    bits.write(code, length)
    body += bits.finish()
    body += b"\xff\xd9"
    return bytes(body)


def _ac_values(table: dict[int, tuple[int, int]]) -> tuple[int, ...]:
    ordered = sorted(table.items(), key=lambda item: (item[1][1], item[1][0]))
    return tuple(symbol for symbol, _code in ordered)


def _bit_size(value: int) -> int:
    value = abs(value)
    size = 0
    while value:
        size += 1
        value >>= 1
    return size


def _coeff_bits(value: int, size: int) -> int:
    if value >= 0:
        return value
    return value + (1 << size) - 1


def _write_dc(bits: _JpegBits, table: dict[int, tuple[int, int]], diff: int) -> None:
    size = _bit_size(diff)
    code, length = table[size]
    bits.write(code, length)
    if size:
        bits.write(_coeff_bits(diff, size), size)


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
