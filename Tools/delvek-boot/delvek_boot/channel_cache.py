"""Host decrypted IPAs in the Premium Telegram channel and reuse by adam+version."""

from __future__ import annotations

import fcntl
import json
import os
import threading
import time
from pathlib import Path
from typing import Any


_LOCK = threading.Lock()
_UPLOAD_LOCKS: dict[str, "ChannelUploadLock"] = {}


class ChannelUploadLock:
    """Cross-process lock so Telegram, Discord, and website uploads share one post."""

    def __init__(self, path: Path):
        self.path = path
        self._handle = None
        self._thread = threading.Lock()

    def acquire(self) -> None:
        self._thread.acquire()
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._handle = open(self.path, "a+", encoding="utf-8")
        fcntl.flock(self._handle.fileno(), fcntl.LOCK_EX)

    def release(self) -> None:
        handle = self._handle
        self._handle = None
        if handle is not None:
            try:
                fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
            finally:
                handle.close()
        self._thread.release()


def upload_lock(adam: str, version: str, root: Path | None = None) -> ChannelUploadLock:
    """Serialize channel posts for one app version across bot and website uploads."""
    key = cache_key(adam, version) or "unknown"
    safe = "".join(ch if ch.isalnum() or ch in "._-" else "_" for ch in key) or "unknown"
    path = cache_path(root).parent / f"channel-upload-{safe}.lock"
    with _LOCK:
        lock = _UPLOAD_LOCKS.get(str(path))
        if lock is None:
            lock = ChannelUploadLock(path)
            _UPLOAD_LOCKS[str(path)] = lock
        return lock


def _now() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def cache_path(root: Path | None = None) -> Path:
    env = (os.environ.get("STORE_BOT_CHANNEL_CACHE") or "").strip()
    if env:
        return Path(env)
    base = Path(root) if root is not None else Path(
        os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot")
    )
    return base / "xip" / "channel_cache.json"


def cache_key(adam: str, version: str) -> str:
    raw = str(adam or "").strip()
    ver = str(version or "").strip()
    # TestFlight jobs use tf-<invite>. Stripping to digits turns tf-dkujmNW6 and
    # tf-CY6uMBDF into the same key, "6".
    if raw.lower().startswith("tf-"):
        token = "".join(ch for ch in raw[3:] if ch.isalnum())
        return f"tf-{token}|{ver}"
    adam_digits = "".join(ch for ch in raw if ch.isdigit())
    return f"{adam_digits}|{ver}"


def _empty() -> dict[str, Any]:
    return {"updatedAt": _now(), "items": {}}


def _load(root: Path | None = None) -> dict[str, Any]:
    path = cache_path(root)
    if not path.is_file():
        return _empty()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return _empty()
    if not isinstance(data, dict):
        return _empty()
    items = data.get("items")
    if not isinstance(items, dict):
        items = {}
    return {"updatedAt": data.get("updatedAt") or _now(), "items": items}


def _write(data: dict[str, Any], root: Path | None = None) -> None:
    path = cache_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    data["updatedAt"] = _now()
    payload = json.dumps(data, indent=2, sort_keys=True) + "\n"
    tmp = path.with_suffix(".tmp")
    tmp.write_text(payload, encoding="utf-8")
    tmp.replace(path)


def row_for_message(message_id: int, *, root: Path | None = None) -> dict[str, Any] | None:
    """Return the cached channel post for one message id."""
    want = int(message_id or 0)
    if want <= 0:
        return None
    with _LOCK:
        data = _load(root)
        for row in data["items"].values():
            if isinstance(row, dict) and int(row.get("messageId") or 0) == want:
                return dict(row)
    return None


def lookup(adam: str, version: str, *, root: Path | None = None) -> dict[str, Any] | None:
    key = cache_key(adam, version)
    if not key.endswith("|") and "|" in key:
        pass
    identity, _, ver = key.partition("|")
    if not identity or not ver:
        return None
    with _LOCK:
        data = _load(root)
        row = data["items"].get(key)
        if isinstance(row, dict) and row.get("messageId") and row.get("channelId") is not None:
            return dict(row)
    return None


def store(
    *,
    adam: str,
    version: str,
    channel_id: int | str,
    message_id: int,
    display_name: str = "",
    file_size: int = 0,
    track_name: str = "",
    bundle_id: str = "",
    min_os: str = "",
    store_url: str = "",
    evid: str = "",
    log_id: str = "",
    root: Path | None = None,
) -> dict[str, Any]:
    key = cache_key(adam, version)
    identity, _, ver = key.partition("|")
    if not identity or not ver:
        raise ValueError("adam and version required for channel cache")
    row = {
        "key": key,
        "adamId": identity,
        "version": ver,
        "evid": str(evid or ""),
        "channelId": channel_id,
        "messageId": int(message_id),
        "displayName": display_name,
        "fileSize": int(file_size or 0),
        "trackName": track_name,
        "bundleId": bundle_id,
        "minimumOsVersion": min_os,
        "trackViewUrl": store_url,
        "logId": str(log_id or ""),
        "storedAt": _now(),
        "hits": 0,
    }
    with _LOCK:
        data = _load(root)
        prev = data["items"].get(key)
        if isinstance(prev, dict) and prev.get("hits") is not None:
            row["hits"] = int(prev.get("hits") or 0)
        data["items"][key] = row
        _write(data, root)
    return row


def drop(adam: str, version: str, *, root: Path | None = None) -> bool:
    """Forget a cached channel post so the next decrypt uploads it again."""
    key = cache_key(adam, version)
    identity, _, ver = key.partition("|")
    if not identity or not ver:
        return False
    with _LOCK:
        data = _load(root)
        if key not in data["items"]:
            return False
        del data["items"][key]
        _write(data, root)
    return True


def bump_hit(adam: str, version: str, *, root: Path | None = None) -> None:
    key = cache_key(adam, version)
    with _LOCK:
        data = _load(root)
        row = data["items"].get(key)
        if not isinstance(row, dict):
            return
        row["hits"] = int(row.get("hits") or 0) + 1
        row["lastHitAt"] = _now()
        data["items"][key] = row
        _write(data, root)
