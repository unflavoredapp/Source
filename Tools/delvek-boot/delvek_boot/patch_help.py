"""Keep the latest non-IPA channel file for the Patch Help button."""

from __future__ import annotations

import json
import threading
import time
from pathlib import Path

from . import channel_site
from . import tg_user_send

_LOCK = threading.Lock()
_BOT_DOWNLOAD_LIMIT = 20 * 1024 * 1024
_SYNC_STARTED = False


def help_dir(root: Path) -> Path:
    return Path(root) / "patch-help"


def _meta_path(root: Path) -> Path:
    return help_dir(root) / "current.json"


def is_library_package(file_name: str, mime: str = "") -> bool:
    lower = str(file_name or "").lower()
    mime = str(mime or "").lower()
    return lower.endswith((".ipa", ".tipa", ".zip")) or "ipa" in mime


def is_patch_help_document(file_name: str, mime: str = "") -> bool:
    name = str(file_name or "").strip()
    return bool(name) and not is_library_package(name, mime)


def _same_channel(chat_id: object, root: Path | None) -> bool:
    configured = tg_user_send.channel_ref(root)
    if not configured or configured.startswith("@") or "t.me/" in configured.lower():
        return True
    got = tg_user_send.normalize_channel_ref(str(chat_id or ""))
    want = tg_user_send.normalize_channel_ref(configured)
    return bool(got) and got == want


def is_primary_patch_document(file_name: str) -> bool:
    name = Path(str(file_name or "").strip()).name.lower()
    return name.startswith("fairdumppatch") and name.endswith(".dylib")


def is_extra_patch_dylib(file_name: str, mime: str = "") -> bool:
    name = Path(str(file_name or "").strip()).name
    if not name.lower().endswith(".dylib") or is_primary_patch_document(name):
        return False
    return is_patch_help_document(name, mime)


def extra_dylibs(root: Path, primary: Path | None = None) -> list[Path]:
    """Other dylibs in the Patch Help folder, such as the IAP patch."""
    folder = help_dir(root)
    if not folder.is_dir():
        return []
    primary_path = None
    if primary is not None:
        try:
            primary_path = primary.resolve()
        except OSError:
            primary_path = None
    found: list[Path] = []
    for path in sorted(folder.iterdir(), key=lambda item: item.name.lower()):
        if not path.is_file() or not path.name.lower().endswith(".dylib"):
            continue
        if primary_path is not None and path.resolve() == primary_path:
            continue
        found.append(path)
    return found


def current_file(root: Path) -> Path | None:
    meta = load_meta(root)
    if not meta:
        return None
    stored = str(meta.get("storedName") or "").strip()
    if not stored or "/" in stored or stored in (".", ".."):
        return None
    path = help_dir(root) / stored
    return path if path.is_file() else None


def current_name(root: Path) -> str:
    meta = load_meta(root) or {}
    name = str(meta.get("fileName") or "").strip()
    path = current_file(root)
    if name:
        return name
    return path.name if path else ""


def load_meta(root: Path) -> dict | None:
    path = _meta_path(root)
    try:
        blob = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    return blob if isinstance(blob, dict) else None


def _write_meta(root: Path, meta: dict) -> None:
    folder = help_dir(root)
    folder.mkdir(parents=True, exist_ok=True)
    tmp = _meta_path(root).with_suffix(".tmp")
    tmp.write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    tmp.replace(_meta_path(root))


def remember_download(
    root: Path,
    *,
    file_name: str,
    source: Path,
    chat_id: str,
    message_id: int,
) -> Path:
    folder = help_dir(root)
    folder.mkdir(parents=True, exist_ok=True)
    previous = current_file(root)
    stored = channel_site._safe_name(file_name)
    dest = folder / stored
    if source.resolve() != dest.resolve():
        tmp = dest.with_suffix(dest.suffix + ".part")
        tmp.write_bytes(source.read_bytes())
        tmp.replace(dest)
    for old in folder.iterdir():
        if old.name in ("current.json", stored) or old.name.endswith(".tmp") or old.name.endswith(".part"):
            continue
        if not old.is_file():
            continue
        if old.name.lower().endswith(".dylib") and (previous is None or old.resolve() != previous.resolve()):
            continue
        old.unlink()
    _write_meta(
        root,
        {
            "fileName": file_name,
            "storedName": stored,
            "chatId": str(chat_id),
            "messageId": int(message_id),
            "size": dest.stat().st_size,
            "savedAt": int(time.time()),
        },
    )
    return dest


def remember_channel_post(token: str, post: dict, *, bot_root: Path) -> Path | None:
    """Download a channel document that is not an IPA and keep it for Patch Help."""
    doc = post.get("document")
    if not isinstance(doc, dict):
        return None
    file_name = str(doc.get("file_name") or "").strip()
    mime = str(doc.get("mime_type") or "")
    if not is_patch_help_document(file_name, mime):
        return None
    if is_extra_patch_dylib(file_name, mime):
        return remember_extra_channel_post(token, post, bot_root=bot_root)
    chat = post.get("chat") if isinstance(post.get("chat"), dict) else {}
    chat_id = str(chat.get("id") or "")
    message_id = int(post.get("message_id") or 0)
    if not chat_id or message_id <= 0 or not _same_channel(chat_id, bot_root):
        return None
    file_size = int(doc.get("file_size") or 0)
    file_id = str(doc.get("file_id") or "")
    folder = help_dir(bot_root)
    folder.mkdir(parents=True, exist_ok=True)
    tmp = folder / "download.part"
    with _LOCK:
        try:
            if file_size and file_size <= _BOT_DOWNLOAD_LIMIT and file_id:
                channel_site._bot_download(token, file_id, tmp)
            else:
                channel_site.download_channel_document(message_id, tmp, root=bot_root)
            saved = remember_download(
                bot_root,
                file_name=file_name,
                source=tmp,
                chat_id=chat_id,
                message_id=message_id,
            )
        finally:
            if tmp.exists():
                tmp.unlink()
    print(f"saved Patch Help file {file_name} from channel message {message_id}", flush=True)
    return saved


def remember_extra_download(root: Path, *, file_name: str, source: Path) -> Path:
    folder = help_dir(root)
    folder.mkdir(parents=True, exist_ok=True)
    stored = channel_site._safe_name(file_name)
    dest = folder / stored
    if source.resolve() != dest.resolve():
        tmp = dest.with_suffix(dest.suffix + ".part")
        tmp.write_bytes(source.read_bytes())
        tmp.replace(dest)
    return dest


def remember_extra_channel_post(token: str, post: dict, *, bot_root: Path) -> Path | None:
    """Keep a non-patch dylib beside the Patch Help file."""
    doc = post.get("document")
    if not isinstance(doc, dict):
        return None
    file_name = str(doc.get("file_name") or "").strip()
    chat = post.get("chat") if isinstance(post.get("chat"), dict) else {}
    chat_id = str(chat.get("id") or "")
    message_id = int(post.get("message_id") or 0)
    if not chat_id or message_id <= 0 or not _same_channel(chat_id, bot_root):
        return None
    file_size = int(doc.get("file_size") or 0)
    file_id = str(doc.get("file_id") or "")
    folder = help_dir(bot_root)
    folder.mkdir(parents=True, exist_ok=True)
    tmp = folder / "extra.part"
    with _LOCK:
        try:
            if file_size and file_size <= _BOT_DOWNLOAD_LIMIT and file_id:
                channel_site._bot_download(token, file_id, tmp)
            else:
                channel_site.download_channel_document(message_id, tmp, root=bot_root)
            saved = remember_extra_download(bot_root, file_name=file_name, source=tmp)
        finally:
            if tmp.exists():
                tmp.unlink()
    print(f"saved extra patch dylib {file_name} from channel message {message_id}", flush=True)
    return saved


def _telethon_file_name(message) -> str:
    file_obj = getattr(message, "file", None)
    name = str(getattr(file_obj, "name", "") or "").strip()
    if name:
        return name
    document = getattr(message, "document", None)
    for attr in getattr(document, "attributes", None) or []:
        candidate = str(getattr(attr, "file_name", "") or "").strip()
        if candidate:
            return candidate
    return ""


def sync_latest_from_channel(*, token: str, bot_root: Path, limit: int = 40) -> Path | None:
    """Pick up a Patch Help file that was posted before this bot version started."""
    if current_file(bot_root) is not None:
        return current_file(bot_root)
    if not tg_user_send.available(bot_root):
        print("Patch Help channel sync skipped: Telegram user session is not ready", flush=True)
        return None
    creds = tg_user_send.api_credentials(bot_root)
    channel = tg_user_send.channel_ref(bot_root)
    if creds is None or not channel:
        return None
    api_id, api_hash = creds
    lock_path = tg_user_send._session_lock_path(bot_root)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 120.0
    with open(lock_path, "a+", encoding="utf-8") as lock_file:
        while True:
            try:
                import fcntl

                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.time() >= deadline:
                    raise RuntimeError("Telegram session busy — Patch Help sync waited too long")
                time.sleep(0.4)
        try:
            import asyncio

            client = tg_user_send._client(api_id, api_hash, bot_root)

            async def _run():
                await client.connect()
                try:
                    if not await client.is_user_authorized():
                        raise RuntimeError("Telegram user session not authorized")
                    entity = await tg_user_send.resolve_channel_entity(client, channel, bot_root)
                    messages = await client.get_messages(entity, limit=limit)
                    folder = help_dir(bot_root)
                    folder.mkdir(parents=True, exist_ok=True)
                    tmp = folder / "download.part"
                    primary = None
                    for message in messages or []:
                        name = _telethon_file_name(message)
                        mime = ""
                        document = getattr(message, "document", None)
                        if document is not None:
                            mime = str(getattr(document, "mime_type", "") or "")
                        if not is_patch_help_document(name, mime):
                            continue
                        saved = await client.download_media(message, file=str(tmp))
                        if not saved or not tmp.is_file():
                            raise RuntimeError(f"Patch Help download failed for {name}")
                        chat_id = str(getattr(getattr(message, "peer_id", None), "channel_id", "") or channel)
                        message_id = int(getattr(message, "id", 0) or 0)
                        if is_extra_patch_dylib(name, mime):
                            remember_extra_download(bot_root, file_name=name, source=tmp)
                            continue
                        if primary is None and (is_primary_patch_document(name) or not name.lower().endswith(".dylib")):
                            primary = remember_download(
                                bot_root,
                                file_name=name,
                                source=tmp,
                                chat_id=chat_id,
                                message_id=message_id,
                            )
                    return primary
                finally:
                    await client.disconnect()
                    tmp = help_dir(bot_root) / "download.part"
                    if tmp.exists():
                        tmp.unlink()

            with _LOCK:
                saved = asyncio.run(_run())
        finally:
            import fcntl

            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)
    if saved is not None:
        print(f"synced Patch Help file {current_name(bot_root)} from the channel", flush=True)
    else:
        print("no Patch Help file found in recent channel posts", flush=True)
    return saved


def channel_ipa(message_id: int, bot_root: Path) -> Path:
    """Find the decrypted IPA saved for a channel post, or download it."""
    from .channel_site import download_channel_document, ingest_root

    mid = int(message_id)
    root = ingest_root()
    if root is not None:
        files = root / "files"
        if files.is_dir():
            matches = sorted(files.glob(f"*_{mid}_*.ipa"))
            if matches:
                return matches[0]
    dest_dir = Path(bot_root) / "patch-help" / "ipas"
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest = dest_dir / f"{mid}.ipa"
    if dest.is_file() and dest.stat().st_size > 0:
        return dest
    download_channel_document(mid, dest, root=bot_root)
    return dest


def refresh_app_post_buttons(bot_root: Path, edit_markup) -> int:
    """Point Patch Help on existing IPA posts at the file link. Leave /start alone."""
    from . import channel_cache
    from .tgstore import result_card_keyboard

    data = channel_cache._load(bot_root)
    items = data.get("items") if isinstance(data, dict) else {}
    if not isinstance(items, dict):
        return 0
    seen: set[tuple[str, int]] = set()
    updated = 0
    for row in items.values():
        if not isinstance(row, dict):
            continue
        try:
            message_id = int(row.get("messageId") or 0)
        except (TypeError, ValueError):
            continue
        chat_id = row.get("channelId")
        key = (str(chat_id or ""), message_id)
        if not chat_id or message_id <= 0 or key in seen:
            continue
        seen.add(key)
        keyboard = result_card_keyboard(
            store_url=str(row.get("trackViewUrl") or ""),
            log_id=str(row.get("logId") or ""),
            premium=True,
            patch_message_id=message_id,
            data_root=bot_root,
        )
        try:
            edit_markup(chat_id, message_id, keyboard)
            updated += 1
        except Exception as exc:  # noqa: BLE001 — keep updating the other posts
            print(f"Patch Help button refresh {message_id}: {exc}", flush=True)
        time.sleep(0.4)
    print(f"refreshed Patch Help on {updated} app posts", flush=True)
    return updated


def start_sync(*, token: str, bot_root: Path) -> None:
    global _SYNC_STARTED
    if _SYNC_STARTED:
        return
    _SYNC_STARTED = True

    def _run() -> None:
        try:
            sync_latest_from_channel(token=token, bot_root=bot_root)
        except Exception as exc:  # noqa: BLE001 — bot should keep serving IPAs
            print(f"Patch Help sync: {exc}", flush=True)

    threading.Thread(target=_run, name="patch-help-sync", daemon=True).start()
