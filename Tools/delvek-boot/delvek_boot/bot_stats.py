"""Durable Telegram store-bot activity for the in-app XIP admin console."""

from __future__ import annotations

import json
import os
import threading
import time
from pathlib import Path
from typing import Any


_LOCK = threading.Lock()
_MAX_EVENTS = 400


def _now() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def xip_dir(root: Path | None = None) -> Path:
    base = Path(root) if root is not None else Path(
        os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot")
    )
    path = base / "xip"
    path.mkdir(parents=True, exist_ok=True)
    return path


def stats_path(root: Path | None = None) -> Path:
    return xip_dir(root) / "stats.json"


def mirror_paths() -> list[Path]:
    """Optional copies the license API can read on the same VPS."""
    out: list[Path] = []
    env = (os.environ.get("XIP_STATS_MIRROR") or "").strip()
    if env:
        out.append(Path(env))
    artifacts = (os.environ.get("STORE_BOT_ARTIFACTS_DIR") or "").strip()
    if artifacts:
        out.append(Path(artifacts).resolve().parent / "xip" / "stats.json")
    # Common VPS layout.
    out.append(Path("/opt/unl-license-api/data/xip/stats.json"))
    # De-dupe while preserving order.
    seen: set[str] = set()
    unique: list[Path] = []
    for path in out:
        key = str(path)
        if key in seen:
            continue
        seen.add(key)
        unique.append(path)
    return unique


def _empty() -> dict[str, Any]:
    return {
        "updatedAt": _now(),
        "bot": {
            "id": None,
            "username": None,
            "firstName": None,
            "startedAt": None,
            "lastPollAt": None,
            "lastActivityAt": None,
            "active": False,
        },
        "totals": {
            "messages": 0,
            "downloads": 0,
            "successes": 0,
            "failures": 0,
            "users": 0,
        },
        "chats": {},
        "events": [],
    }


def _load(root: Path | None = None) -> dict[str, Any]:
    path = stats_path(root)
    if not path.is_file():
        return _empty()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return _empty()
    if not isinstance(data, dict):
        return _empty()
    base = _empty()
    base.update({k: v for k, v in data.items() if k in base})
    if isinstance(data.get("bot"), dict):
        base["bot"].update(data["bot"])
    if isinstance(data.get("totals"), dict):
        base["totals"].update(data["totals"])
    if isinstance(data.get("chats"), dict):
        base["chats"] = data["chats"]
    if isinstance(data.get("events"), list):
        base["events"] = data["events"]
    return base


def _write(data: dict[str, Any], root: Path | None = None) -> None:
    data["updatedAt"] = _now()
    bot = data.get("bot") if isinstance(data.get("bot"), dict) else {}
    last = str(bot.get("lastActivityAt") or bot.get("lastPollAt") or "")
    active = False
    if last:
        try:
            # Rough active window: 2 minutes.
            stamp = time.mktime(time.strptime(last, "%Y-%m-%dT%H:%M:%SZ"))
            active = (time.time() - stamp) <= 120
        except (OverflowError, ValueError):
            active = False
    bot["active"] = active
    data["bot"] = bot
    payload = json.dumps(data, indent=2, sort_keys=True) + "\n"
    primary = stats_path(root)
    primary.parent.mkdir(parents=True, exist_ok=True)
    tmp = primary.with_suffix(".tmp")
    tmp.write_text(payload, encoding="utf-8")
    tmp.replace(primary)
    for mirror in mirror_paths():
        if mirror.resolve() == primary.resolve():
            continue
        try:
            mirror.parent.mkdir(parents=True, exist_ok=True)
            mtmp = mirror.with_suffix(".tmp")
            mtmp.write_text(payload, encoding="utf-8")
            mtmp.replace(mirror)
        except OSError:
            continue


def snapshot(root: Path | None = None) -> dict[str, Any]:
    with _LOCK:
        data = _load(root)
        # Refresh active flag for readers.
        _write(data, root)
        return _load(root)


def set_bot_identity(
    *,
    bot_id: int | None,
    username: str | None,
    first_name: str | None = None,
    root: Path | None = None,
) -> None:
    with _LOCK:
        data = _load(root)
        bot = data["bot"]
        if bot_id is not None:
            bot["id"] = int(bot_id)
        if username:
            bot["username"] = str(username).lstrip("@")
        if first_name:
            bot["firstName"] = str(first_name)
        if not bot.get("startedAt"):
            bot["startedAt"] = _now()
        bot["lastPollAt"] = _now()
        data["bot"] = bot
        _write(data, root)


def mark_poll(root: Path | None = None) -> None:
    with _LOCK:
        data = _load(root)
        data["bot"]["lastPollAt"] = _now()
        _write(data, root)


def _chat_key(chat_id: int | str) -> str:
    return str(chat_id)


def _ensure_chat(
    data: dict[str, Any],
    *,
    chat_id: int,
    username: str = "",
    first_name: str = "",
    last_name: str = "",
) -> dict[str, Any]:
    chats = data.setdefault("chats", {})
    if not isinstance(chats, dict):
        chats = {}
        data["chats"] = chats
    key = _chat_key(chat_id)
    row = chats.get(key) if isinstance(chats.get(key), dict) else {}
    if not row:
        data["totals"]["users"] = int(data["totals"].get("users") or 0) + 1
        row = {
            "chatId": int(chat_id),
            "username": "",
            "firstName": "",
            "lastName": "",
            "uses": 0,
            "downloads": 0,
            "successes": 0,
            "failures": 0,
            "firstSeenAt": _now(),
            "lastSeenAt": _now(),
            "lastText": "",
        }
    if username:
        row["username"] = str(username).lstrip("@")
    if first_name:
        row["firstName"] = str(first_name)
    if last_name:
        row["lastName"] = str(last_name)
    row["lastSeenAt"] = _now()
    chats[key] = row
    return row


def _append_event(data: dict[str, Any], event: dict[str, Any]) -> None:
    events = data.get("events")
    if not isinstance(events, list):
        events = []
    events.append(event)
    data["events"] = events[-_MAX_EVENTS:]


def record_message(
    *,
    chat_id: int,
    text: str,
    username: str = "",
    first_name: str = "",
    last_name: str = "",
    kind: str = "message",
    root: Path | None = None,
) -> None:
    with _LOCK:
        data = _load(root)
        row = _ensure_chat(
            data,
            chat_id=chat_id,
            username=username,
            first_name=first_name,
            last_name=last_name,
        )
        row["uses"] = int(row.get("uses") or 0) + 1
        preview = " ".join(str(text or "").split())
        row["lastText"] = preview[:160]
        data["totals"]["messages"] = int(data["totals"].get("messages") or 0) + 1
        data["bot"]["lastActivityAt"] = _now()
        _append_event(
            data,
            {
                "at": _now(),
                "kind": kind,
                "chatId": int(chat_id),
                "username": row.get("username") or "",
                "text": preview[:240],
            },
        )
        _write(data, root)


def record_download(
    *,
    chat_id: int,
    adam: str,
    ok: bool,
    detail: str = "",
    username: str = "",
    root: Path | None = None,
) -> None:
    with _LOCK:
        data = _load(root)
        row = _ensure_chat(data, chat_id=chat_id, username=username)
        row["downloads"] = int(row.get("downloads") or 0) + 1
        if ok:
            row["successes"] = int(row.get("successes") or 0) + 1
            data["totals"]["successes"] = int(data["totals"].get("successes") or 0) + 1
        else:
            row["failures"] = int(row.get("failures") or 0) + 1
            data["totals"]["failures"] = int(data["totals"].get("failures") or 0) + 1
        data["totals"]["downloads"] = int(data["totals"].get("downloads") or 0) + 1
        data["bot"]["lastActivityAt"] = _now()
        _append_event(
            data,
            {
                "at": _now(),
                "kind": "download_ok" if ok else "download_fail",
                "chatId": int(chat_id),
                "username": row.get("username") or "",
                "adam": str(adam or ""),
                "text": str(detail or "")[:240],
            },
        )
        _write(data, root)
