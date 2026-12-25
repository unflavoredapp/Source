"""Copy Telegram channel IPAs onto the website library."""

from __future__ import annotations

import json
import os
import queue
import shutil
import threading
import time
import urllib.request
from pathlib import Path

from . import tg_user_send

_BOT_DOWNLOAD_LIMIT = 20 * 1024 * 1024
_LOCK = threading.Lock()
_QUEUE: queue.Queue = queue.Queue()
_WORKER_STARTED = False


def _stored_unix(value: object) -> int:
    text = str(value or "").strip()
    if not text:
        return int(time.time())
    try:
        from datetime import datetime

        return int(datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp())
    except ValueError:
        return int(time.time())


def ingest_root() -> Path | None:
    raw = (
        os.environ.get("STORE_BOT_INGEST_DIR")
        or os.environ.get("IPALORE_INGEST_DIR")
        or ""
    ).strip()
    return Path(raw) if raw else None


def _safe_name(file_name: str) -> str:
    safe = "".join(ch if ch.isalnum() or ch in "._- ()+" else "_" for ch in file_name)[:180]
    return safe or "file.ipa"


def _apps_path(root: Path) -> Path:
    return root / "data" / "apps.json"


def _load_apps(root: Path) -> list:
    path = _apps_path(root)
    try:
        blob = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {"apps": []}
    except (OSError, json.JSONDecodeError):
        blob = {"apps": []}
    apps = blob.get("apps") if isinstance(blob, dict) else []
    return [row for row in apps if isinstance(row, dict)]


def _save_apps(root: Path, apps: list) -> None:
    path = _apps_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps({"apps": apps, "updated_at": int(time.time())}, indent=2), encoding="utf-8")
    tmp.replace(path)


def _caption_metadata_title(title: str) -> bool:
    low = str(title or "").strip().lower()
    return (
        low == "bundle id"
        or low.startswith("bundle id:")
        or low.startswith("version:")
        or low.startswith("build number:")
        or low.startswith("build id:")
        or low.startswith("patched:")
    )


def _title_from_caption(caption: str) -> str:
    first = str(caption or "").split("\n", 1)[0].strip()[:120]
    if not first or _caption_metadata_title(first):
        return ""
    return first


def _caption_field(caption: str, label: str) -> str:
    prefix = label.lower() + ":"
    for line in str(caption or "").splitlines():
        if line.lower().startswith(prefix):
            return line.split(":", 1)[1].strip()
    return ""


def publish_local_ipa(
    source: Path,
    *,
    file_name: str,
    title: str = "",
    version: str = "",
    bundle_id: str = "",
    track_id: str | int = "",
    caption: str = "",
    site_root: Path | None = None,
) -> Path | None:
    """Put a decrypted IPA on the website without a Telegram channel upload."""
    root = site_root or ingest_root() or Path("/var/www/ipalore")
    if not source.is_file():
        return None
    message_id = int(time.time() * 1000)
    return publish_file(
        chat_id="discord",
        message_id=message_id,
        file_name=file_name,
        source=source,
        caption=caption,
        title=title,
        version=version,
        bundle_id=bundle_id,
        track_id=track_id,
        site_root=root,
    )


def publish_file(
    *,
    chat_id: str,
    message_id: int,
    file_name: str,
    source: Path,
    caption: str = "",
    mime: str = "",
    date: int | None = None,
    site_root: Path | None = None,
    title: str = "",
    version: str = "",
    bundle_id: str = "",
    track_id: str | int = "",
) -> Path | None:
    """Put a local IPA on the website and refresh its library row."""
    root = site_root or ingest_root()
    if root is None or not source.is_file() or int(message_id or 0) <= 0:
        return None
    files_dir = root / "files"
    files_dir.mkdir(parents=True, exist_ok=True)
    app_id = f"{chat_id}_{int(message_id)}"
    dest = files_dir / f"{app_id}_{_safe_name(file_name)}"
    if not dest.exists() or dest.stat().st_size != source.stat().st_size:
        tmp = dest.with_suffix(dest.suffix + ".tmp")
        try:
            os.link(source, tmp)
        except OSError:
            shutil.copy2(source, tmp)
        tmp.replace(dest)
    caption = str(caption or "").strip()
    track = "".join(ch for ch in str(track_id or "") if ch.isdigit())
    previous = next((row for row in _load_apps(root) if isinstance(row, dict) and row.get("id") == app_id), {})
    chosen_title = str(title or "").strip() or _title_from_caption(caption) or str(previous.get("title") or "").strip() or Path(file_name).stem
    if _caption_metadata_title(chosen_title):
        chosen_title = str(previous.get("title") or "").strip()
        if _caption_metadata_title(chosen_title):
            chosen_title = Path(file_name).stem
    entry = {
        "id": app_id,
        "name": file_name,
        "title": chosen_title,
        "caption": caption,
        "size": dest.stat().st_size,
        "file": f"/files/{dest.name}",
        "mime": mime,
        "chat_id": str(chat_id),
        "message_id": int(message_id),
        "date": int(date or time.time()),
        "source": "telegram",
    }
    version = str(version or previous.get("version") or _caption_field(caption, "Version")).strip()
    bundle_id = str(bundle_id or previous.get("bundleId") or _caption_field(caption, "Bundle ID")).strip()
    if not track and previous.get("trackId"):
        track = "".join(ch for ch in str(previous.get("trackId")) if ch.isdigit())
    if version:
        entry["version"] = version
    if bundle_id:
        entry["bundleId"] = bundle_id
    if track:
        entry["trackId"] = int(track)
    with _LOCK:
        apps = [row for row in _load_apps(root) if row.get("id") != app_id]
        apps.insert(0, entry)
        _save_apps(root, apps)
    return dest


def _existing_file(root: Path, chat_id: str, message_id: int) -> Path | None:
    prefix = f"{chat_id}_{int(message_id)}_"
    files_dir = root / "files"
    if not files_dir.is_dir():
        return None
    matches = sorted(files_dir.glob(prefix + "*"))
    return matches[0] if matches else None


def download_channel_document(message_id: int, dest: Path, *, root: Path | None = None) -> int:
    """Download a channel IPA with the Premium session. Bot API stops at 20 MB."""
    creds = tg_user_send.api_credentials(root)
    channel = tg_user_send.channel_ref(root)
    if creds is None or not channel:
        raise RuntimeError("Telegram channel download is not configured")
    api_id, api_hash = creds
    lock_path = tg_user_send._session_lock_path(root)
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.time() + 1800.0
    with open(lock_path, "a+", encoding="utf-8") as lock_file:
        while True:
            try:
                import fcntl

                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.time() >= deadline:
                    raise RuntimeError("Telegram session busy — channel download waited too long")
                time.sleep(0.4)
        try:
            import asyncio

            client = tg_user_send._client(api_id, api_hash, root)

            async def _run() -> int:
                await client.connect()
                try:
                    if not await client.is_user_authorized():
                        raise RuntimeError("Telegram user session not authorized")
                    entity = await tg_user_send.resolve_channel_entity(client, channel, root)
                    message = await client.get_messages(entity, ids=int(message_id))
                    if message is None:
                        raise RuntimeError(f"channel message {message_id} not found")
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    saved = await client.download_media(message, file=str(dest))
                    if not saved or not dest.is_file():
                        raise RuntimeError(f"channel download failed for message {message_id}")
                    return dest.stat().st_size
                finally:
                    await client.disconnect()

            return asyncio.run(_run())
        finally:
            import fcntl

            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)


def _bot_download(token: str, file_id: str, dest: Path) -> int:
    body = json.dumps({"file_id": file_id}).encode("utf-8")
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/getFile",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        meta = json.loads(resp.read().decode("utf-8"))
    if not meta.get("ok"):
        raise RuntimeError(f"telegram getFile failed: {meta}")
    file_path = ((meta.get("result") or {}).get("file_path") or "")
    if not file_path:
        raise RuntimeError(f"getFile missing path: {meta}")
    url = f"https://api.telegram.org/file/bot{token}/{file_path}"
    with urllib.request.urlopen(url, timeout=300) as resp:
        payload = resp.read()
    dest.write_bytes(payload)
    return len(payload)


def is_staging_ipa(file_name: str) -> bool:
    """Patched and tweaked IPAs are copied to the user, then removed from the channel."""
    lower = str(file_name or "").lower()
    return lower.endswith("-patched.ipa") or lower.endswith("-tweaked.ipa")


def ingest_channel_post(token: str, post: dict, *, bot_root: Path | None = None) -> None:
    """Save or refresh a channel IPA on the website, including files over 20 MB."""
    root = ingest_root()
    if root is None:
        return
    doc = post.get("document")
    if not isinstance(doc, dict):
        return
    file_name = str(doc.get("file_name") or "file")
    if is_staging_ipa(file_name):
        return
    lower = file_name.lower()
    mime = str(doc.get("mime_type") or "").lower()
    if not (lower.endswith((".ipa", ".tipa")) or "ipa" in mime or lower.endswith(".zip")):
        return
    chat = post.get("chat") if isinstance(post.get("chat"), dict) else {}
    chat_id = str(chat.get("id") or "")
    message_id = int(post.get("message_id") or 0)
    if not chat_id or message_id <= 0:
        return
    caption = str(post.get("caption") or post.get("text") or "").strip()
    file_size = int(doc.get("file_size") or 0)
    existing = _existing_file(root, chat_id, message_id)
    if existing and existing.is_file() and (file_size <= 0 or existing.stat().st_size == file_size):
        publish_file(
            chat_id=chat_id,
            message_id=message_id,
            file_name=file_name,
            source=existing,
            caption=caption,
            mime=mime,
            date=int(post.get("date") or time.time()),
            site_root=root,
        )
        print(f"updated channel IPA {file_name} on the website", flush=True)
        return
    files_dir = root / "files"
    files_dir.mkdir(parents=True, exist_ok=True)
    dest = files_dir / f"{chat_id}_{message_id}_{_safe_name(file_name)}"
    tmp = dest.with_suffix(dest.suffix + ".part")
    file_id = str(doc.get("file_id") or "")
    try:
        if file_size and file_size <= _BOT_DOWNLOAD_LIMIT and file_id:
            _bot_download(token, file_id, tmp)
        else:
            download_channel_document(message_id, tmp, root=bot_root)
        tmp.replace(dest)
    finally:
        if tmp.exists():
            tmp.unlink()
    publish_file(
        chat_id=chat_id,
        message_id=message_id,
        file_name=file_name,
        source=dest,
        caption=caption,
        mime=mime,
        date=int(post.get("edit_date") or post.get("date") or time.time()),
        site_root=root,
    )
    print(f"ingested channel IPA {file_name} → {dest}", flush=True)


def enqueue_channel_post(token: str, post: dict, bot_root: Path) -> None:
    _QUEUE.put((token, post, bot_root))


def _worker() -> None:
    while True:
        token, post, bot_root = _QUEUE.get()
        try:
            from . import patch_help

            patch_help.remember_channel_post(token, post, bot_root=bot_root)
        except Exception as exc:  # noqa: BLE001 — keep later channel posts moving
            print(f"Patch Help save: {exc}", flush=True)
        try:
            ingest_channel_post(token, post, bot_root=bot_root)
        except Exception as exc:  # noqa: BLE001 — keep later channel posts moving
            print(f"channel ingest: {exc}", flush=True)
        finally:
            _QUEUE.task_done()


def backfill_missing(*, bot_root: Path) -> None:
    """Download channel IPAs that never reached the website."""
    root = ingest_root()
    if root is None:
        return
    from . import channel_cache

    cache = channel_cache._load(bot_root)
    items = cache.get("items") if isinstance(cache, dict) else {}
    if not isinstance(items, dict):
        return
    present = {
        int(row.get("message_id") or 0)
        for row in _load_apps(root)
        if isinstance(row, dict)
    }
    for row in items.values():
        if not isinstance(row, dict):
            continue
        message_id = int(row.get("messageId") or 0)
        if message_id <= 0 or message_id in present:
            continue
        chat_id = str(row.get("channelId") or tg_user_send.channel_ref(bot_root) or "")
        file_name = str(row.get("displayName") or f"channel-{message_id}.ipa")
        dest = (root / "files" / f"{chat_id}_{message_id}_{_safe_name(file_name)}")
        try:
            download_channel_document(message_id, dest, root=bot_root)
            publish_file(
                chat_id=chat_id,
                message_id=message_id,
                file_name=file_name,
                source=dest,
                caption=str(row.get("trackName") or ""),
                date=_stored_unix(row.get("storedAt")),
                site_root=root,
            )
            present.add(message_id)
            print(f"backfilled channel IPA {file_name} message {message_id}", flush=True)
        except Exception as exc:  # noqa: BLE001
            print(f"channel backfill {message_id}: {exc}", flush=True)


def start_background(*, bot_root: Path) -> None:
    global _WORKER_STARTED
    if _WORKER_STARTED:
        return
    _WORKER_STARTED = True
    threading.Thread(target=_worker, name="channel-site-ingest", daemon=True).start()
    threading.Thread(
        target=backfill_missing,
        kwargs={"bot_root": bot_root},
        name="channel-site-backfill",
        daemon=True,
    ).start()
