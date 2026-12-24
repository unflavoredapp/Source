"""Durable Telegram store-bot activity for the in-app XIP admin console."""

from __future__ import annotations

import json
import os
import re
import threading
import time
from pathlib import Path
from typing import Any


_LOCK = threading.Lock()
_MAX_EVENTS = 500
_MAX_DECRYPT_ATS = 200
_DEFAULT_DECRYPT_LIMIT = 15
_DEFAULT_DECRYPT_BYTES = 4 * 1024 * 1024 * 1024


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
    out.append(Path("/opt/unl-license-api/data/xip/stats.json"))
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
        "discordBot": {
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
            "decrypts": 0,
            "proxyRetries": 0,
            "transfers": 0,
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
    if isinstance(data.get("discordBot"), dict):
        base["discordBot"].update(data["discordBot"])
    if isinstance(data.get("totals"), dict):
        base["totals"].update(data["totals"])
    if isinstance(data.get("chats"), dict):
        base["chats"] = data["chats"]
    if isinstance(data.get("events"), list):
        base["events"] = data["events"]
    return base


def _mark_active(bot: dict[str, Any]) -> None:
    last = str(bot.get("lastActivityAt") or bot.get("lastPollAt") or "")
    active = False
    if last:
        try:
            stamp = time.mktime(time.strptime(last, "%Y-%m-%dT%H:%M:%SZ"))
            active = (time.time() - stamp) <= 120
        except (OverflowError, ValueError):
            active = False
    bot["active"] = active


def _write(data: dict[str, Any], root: Path | None = None) -> None:
    data["updatedAt"] = _now()
    bot = data.get("bot") if isinstance(data.get("bot"), dict) else {}
    _mark_active(bot)
    data["bot"] = bot
    discord_bot = data.get("discordBot") if isinstance(data.get("discordBot"), dict) else {}
    _mark_active(discord_bot)
    data["discordBot"] = discord_bot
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


DISCORD_ID_FLAG = 1 << 62


def set_discord_bot_identity(
    *,
    bot_id: int | None,
    username: str | None,
    first_name: str | None = None,
    root: Path | None = None,
) -> None:
    with _LOCK:
        data = _load(root)
        bot = data["discordBot"]
        if bot_id is not None:
            bot["id"] = int(bot_id)
        if username:
            bot["username"] = str(username).lstrip("@")
        if first_name:
            bot["firstName"] = str(first_name)
        if not bot.get("startedAt"):
            bot["startedAt"] = _now()
        bot["lastPollAt"] = _now()
        data["discordBot"] = bot
        _write(data, root)


def mark_discord_poll(root: Path | None = None) -> None:
    with _LOCK:
        data = _load(root)
        data["discordBot"]["lastPollAt"] = _now()
        _write(data, root)


def _touch_activity(data: dict[str, Any], chat_id: int | str) -> None:
    key = "discordBot" if discord_user_id(chat_id) else "bot"
    bot = data.get(key)
    if not isinstance(bot, dict):
        bot = {}
        data[key] = bot
    bot["lastActivityAt"] = _now()


def _chat_key(chat_id: int | str) -> str:
    return str(chat_id)


def discord_user_id(chat_id: int | str) -> str:
    try:
        value = int(chat_id)
    except (TypeError, ValueError):
        return ""
    if value & DISCORD_ID_FLAG:
        return str(value & ~DISCORD_ID_FLAG)
    return ""


def chat_source(chat_id: int | str) -> str:
    return "discord" if discord_user_id(chat_id) else "telegram"


def annotate_identity(row: dict[str, Any]) -> dict[str, Any]:
    chat_id = row.get("chatId")
    discord_id = discord_user_id(chat_id) if chat_id is not None else ""
    if discord_id:
        row["source"] = "discord"
        row["discordId"] = discord_id
    else:
        row.setdefault("source", "telegram")
    return row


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
            "decrypts": 0,
            "proxyRetries": 0,
            "transfers": 0,
            "decryptAts": [],
            "suspended": False,
            "suspendedAt": "",
            "suspendedReason": "",
            "firstSeenAt": _now(),
            "lastSeenAt": _now(),
            "lastText": "",
        }
    # Backfill for older stats.json rows.
    row.setdefault("decrypts", 0)
    row.setdefault("proxyRetries", 0)
    row.setdefault("transfers", 0)
    row.setdefault("decryptAts", [])
    row.setdefault("suspended", False)
    row.setdefault("suspendedAt", "")
    row.setdefault("suspendedReason", "")
    if username:
        row["username"] = str(username).lstrip("@")
    if first_name:
        row["firstName"] = str(first_name)
    if last_name:
        row["lastName"] = str(last_name)
    row["lastSeenAt"] = _now()
    annotate_identity(row)
    chats[key] = row
    return row


def _append_event(data: dict[str, Any], event: dict[str, Any]) -> None:
    events = data.get("events")
    if not isinstance(events, list):
        events = []
    annotate_identity(event)
    events.append(event)
    data["events"] = events[-_MAX_EVENTS:]


def _infer_message_kind(text: str, kind: str) -> str:
    explicit = (kind or "").strip().lower()
    if explicit and explicit not in ("message", "msg"):
        return explicit
    preview = (text or "").strip()
    if not preview:
        return "message"
    if preview.startswith("/"):
        return "command"
    lower = preview.lower()
    if "apps.apple.com" in lower or ("/id" in lower and "apple" in lower):
        return "store_url"
    return "message"


def format_duration_label(seconds: float | None) -> str:
    if seconds is None:
        return ""
    try:
        total = max(0, int(round(float(seconds))))
    except (TypeError, ValueError):
        return ""
    if total < 60:
        return f"{total}s"
    minutes, secs = divmod(total, 60)
    if minutes < 60:
        return f"{minutes}m {secs}s"
    hours, minutes = divmod(minutes, 60)
    return f"{hours}h {minutes}m"


def _size_label(size_bytes: int | None) -> str:
    if size_bytes is None:
        return ""
    try:
        n = int(size_bytes)
    except (TypeError, ValueError):
        return ""
    if n <= 0:
        return ""
    mb = n / (1024 * 1024)
    if mb >= 10:
        return f"{int(round(mb))} MB"
    if mb >= 1:
        return f"{mb:.1f} MB"
    kb = n / 1024
    if kb >= 1:
        return f"{int(round(kb))} KB"
    return f"{n} B"


def _path_label(path: str) -> str:
    key = (path or "").strip().lower()
    return {
        "phone": "phone FairPlay",
        "appstorectl": "AppStoreCTL",
        "cache": "channel cache",
        "encrypted": "encrypted IPA",
        "local": "local decrypt",
        "pool": "storefront download",
        "bag_proxy": "VPS bag proxy",
        "direct": "direct Store",
    }.get(key, path.strip() if path else "")


def classify_fail_reason(detail: str = "", *, path: str = "") -> str:
    """Short categorized failure code for admin chips."""
    d = (detail or "").lower()
    p = (path or "").lower()
    if any(
        x in d
        for x in (
            "locked",
            "rate limit",
            "rate-limit",
            "too many requests",
            "403",
            "http 421",
            "account is disabled",
        )
    ):
        return "apple_lock"
    if "no longer on the app store" in d or "temporarily unavailable" in d:
        return "unavailable"
    if any(
        x in d
        for x in (
            "billing problem",
            "previous purchase",
            "purchase item",
            "stdq",
            "payment",
            "credit card",
        )
    ):
        return "billing"
    if any(x in d for x in ("fairplay", "cryptid", "sinf", "amd", "ticket", "kbsync")):
        return "fairplay"
    if "timeout" in d or "timed out" in d:
        return "timeout"
    if any(
        x in d
        for x in (
            "lore",
            "license",
            "il-",
            "provide the license",
            "from the phone app",
            "settings on your phone",
        )
    ):
        return "lore"
    if "armed" in d or "worker" in d or "queue failed" in d or "queuing" in d:
        return "worker"
    if any(x in d for x in ("connection", "reset", "network", "dns", "ssl", "temporarily unavailable")):
        return "network"
    if "upload" in d or "telegram" in d or "channel" in d:
        return "delivery"
    if "no storefront" in d or "no ready apple" in d or "cooling down" in d:
        return "pool"
    if p in ("phone", "appstorectl") and d:
        return "fairplay"
    if not d:
        return "unknown"
    return "other"


def _download_summary(
    *,
    ok: bool,
    detail: str,
    adam: str,
    version: str,
    country: str,
    duration_s: float | None,
    size_bytes: int | None,
    path: str,
    lore_code: str,
    fail_reason: str = "",
) -> str:
    bits: list[str] = []
    title = " ".join(str(detail or "").split()).strip()
    if title:
        bits.append(title[:120])
    elif adam:
        bits.append(f"adam {adam}")
    if version:
        bits.append(f"v{version}")
    if country:
        bits.append(str(country).upper())
    dur = format_duration_label(duration_s)
    if dur:
        bits.append(dur)
    size = _size_label(size_bytes)
    if size:
        bits.append(size)
    via = _path_label(path)
    if via:
        bits.append(via)
    if lore_code and ok:
        bits.append(lore_code)
    if not ok:
        reason = fail_reason or classify_fail_reason(detail, path=path)
        if reason:
            bits.append(reason)
        if not title:
            bits.append("failed")
    return " · ".join(bits)[:240]


def _normalize_timeline(raw: Any) -> list[dict[str, Any]]:
    if not isinstance(raw, list):
        return []
    out: list[dict[str, Any]] = []
    for row in raw[:40]:
        if not isinstance(row, dict):
            continue
        step = str(row.get("step") or row.get("label") or "").strip()
        if not step:
            continue
        item: dict[str, Any] = {
            "step": step[:80],
            "detail": str(row.get("detail") or "")[:160],
            "at": str(row.get("at") or _now()),
        }
        if "ok" in row:
            item["ok"] = bool(row.get("ok"))
        out.append(item)
    return out


def _bump_decrypt_ats(row: dict[str, Any]) -> None:
    ats = row.get("decryptAts")
    if not isinstance(ats, list):
        ats = []
    ats.append(_now())
    row["decryptAts"] = ats[-_MAX_DECRYPT_ATS:]


def _bump_decrypt_bytes(row: dict[str, Any], size_bytes: int) -> None:
    rows = row.get("decryptBytes")
    if not isinstance(rows, list):
        rows = []
    rows.append({"at": _now(), "bytes": int(size_bytes)})
    row["decryptBytes"] = rows[-_MAX_DECRYPT_ATS:]


def decrypt_limit_config() -> tuple[int, int]:
    """Return (max_decrypts, window_seconds). 0 max = disabled."""
    raw = os.environ.get("STORE_BOT_DECRYPT_LIMIT")
    if raw is None or not str(raw).strip():
        limit = _DEFAULT_DECRYPT_LIMIT
    else:
        try:
            limit = int(str(raw).strip())
        except ValueError:
            limit = _DEFAULT_DECRYPT_LIMIT
    try:
        hours = float((os.environ.get("STORE_BOT_DECRYPT_WINDOW_H") or "24").strip() or "24")
    except ValueError:
        hours = 24.0
    window = max(0, int(hours * 3600))
    return max(0, limit), window


def decrypt_byte_limit() -> int:
    """Per-chat byte cap inside the decrypt window. 0 disables the byte cap."""
    raw = os.environ.get("STORE_BOT_DECRYPT_BYTES")
    if raw is None or not str(raw).strip():
        return _DEFAULT_DECRYPT_BYTES
    try:
        return max(0, int(str(raw).strip()))
    except ValueError:
        return _DEFAULT_DECRYPT_BYTES


def _parse_iso(stamp: str) -> float | None:
    try:
        return time.mktime(time.strptime(str(stamp), "%Y-%m-%dT%H:%M:%SZ"))
    except (OverflowError, TypeError, ValueError):
        return None


def decrypt_count_for_chat(
    chat_id: int,
    *,
    root: Path | None = None,
    window_s: int | None = None,
) -> int:
    """Decrypts for a chat (lifetime, or inside window when window_s > 0)."""
    with _LOCK:
        data = _load(root)
        row = data.get("chats", {}).get(_chat_key(chat_id))
        if not isinstance(row, dict):
            return 0
        if not window_s:
            return int(row.get("decrypts") or 0)
        cutoff = time.time() - window_s
        ats = row.get("decryptAts") if isinstance(row.get("decryptAts"), list) else []
        n = 0
        for stamp in ats:
            ts = _parse_iso(str(stamp))
            if ts is not None and ts >= cutoff:
                n += 1
        # Fallback when ats missing on legacy rows.
        if not ats and int(row.get("decrypts") or 0):
            return int(row.get("decrypts") or 0)
        return n


def decrypt_bytes_for_chat(
    chat_id: int,
    *,
    root: Path | None = None,
    window_s: int | None = None,
) -> int:
    """Delivered IPA bytes for a chat inside the window."""
    with _LOCK:
        data = _load(root)
        row = data.get("chats", {}).get(_chat_key(chat_id))
        if not isinstance(row, dict):
            return 0
        rows = row.get("decryptBytes") if isinstance(row.get("decryptBytes"), list) else []
        cutoff = time.time() - window_s if window_s else 0
        total = 0
        for item in rows:
            if not isinstance(item, dict):
                continue
            ts = _parse_iso(str(item.get("at") or ""))
            if window_s and (ts is None or ts < cutoff):
                continue
            try:
                total += max(0, int(item.get("bytes") or 0))
            except (TypeError, ValueError):
                continue
        return total


def check_decrypt_limit(
    chat_id: int,
    *,
    root: Path | None = None,
) -> tuple[bool, int, int]:
    """(allowed, used, limit). limit 0 → count is not capped."""
    limit, window = decrypt_limit_config()
    used = decrypt_count_for_chat(chat_id, root=root, window_s=window or None)
    byte_limit = decrypt_byte_limit()
    used_bytes = decrypt_bytes_for_chat(chat_id, root=root, window_s=window or None)
    count_ok = limit <= 0 or used < limit
    bytes_ok = byte_limit <= 0 or used_bytes < byte_limit
    return count_ok and bytes_ok, used, limit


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
        _touch_activity(data, chat_id)
        event_kind = _infer_message_kind(preview, kind)
        _append_event(
            data,
            {
                "at": _now(),
                "kind": event_kind,
                "chatId": int(chat_id),
                "username": row.get("username") or "",
                "decrypts": int(row.get("decrypts") or 0),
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
    duration_s: float | None = None,
    version: str = "",
    country: str = "",
    size_bytes: int | None = None,
    path: str = "",
    lore_code: str = "",
    job_id: str = "",
    sha256: str = "",
    fail_reason: str = "",
    timeline: list[dict[str, Any]] | None = None,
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
        _touch_activity(data, chat_id)
        reason = (fail_reason or "").strip() or (
            "" if ok else classify_fail_reason(detail, path=path)
        )
        dur_label = format_duration_label(duration_s)
        size_label = _size_label(size_bytes)
        summary = _download_summary(
            ok=ok,
            detail=detail,
            adam=adam,
            version=version,
            country=country,
            duration_s=duration_s,
            size_bytes=size_bytes,
            path=path,
            lore_code=lore_code,
            fail_reason=reason,
        )
        event: dict[str, Any] = {
            "at": _now(),
            "kind": "download_ok" if ok else "download_fail",
            "chatId": int(chat_id),
            "username": row.get("username") or "",
            "decrypts": int(row.get("decrypts") or 0),
            "adam": str(adam or ""),
            "text": summary,
            "title": " ".join(str(detail or "").split())[:160],
            "version": str(version or "").strip(),
            "country": str(country or "").strip().upper(),
            "path": str(path or "").strip().lower(),
            "pathLabel": _path_label(path),
            "loreCode": str(lore_code or "").strip().upper(),
        }
        if not event["country"]:
            event["country"] = ""  # analytics maps blank → Unknown
        if job_id:
            event["jobId"] = str(job_id).strip()
        if sha256:
            event["sha256"] = str(sha256).strip().lower()[:64]
        if not ok:
            event["failReason"] = reason or classify_fail_reason(detail, path=path)
        steps = _normalize_timeline(timeline)
        if steps:
            event["timeline"] = steps
        if duration_s is not None:
            try:
                event["durationS"] = round(float(duration_s), 1)
            except (TypeError, ValueError):
                pass
            if dur_label:
                event["duration"] = dur_label
        if size_bytes is not None:
            try:
                n = int(size_bytes)
            except (TypeError, ValueError):
                n = 0
            if n > 0:
                event["sizeBytes"] = n
                if size_label:
                    event["size"] = size_label
                if ok:
                    _bump_decrypt_bytes(row, n)
        _append_event(data, event)
        _write(data, root)


def record_decrypt(
    *,
    chat_id: int,
    adam: str = "",
    ok: bool = True,
    detail: str = "",
    username: str = "",
    root: Path | None = None,
    job_id: str = "",
    lore_code: str = "",
    path: str = "phone",
    duration_s: float | None = None,
    fail_reason: str = "",
) -> None:
    with _LOCK:
        data = _load(root)
        row = _ensure_chat(data, chat_id=chat_id, username=username)
        if ok:
            row["decrypts"] = int(row.get("decrypts") or 0) + 1
            data["totals"]["decrypts"] = int(data["totals"].get("decrypts") or 0) + 1
            _bump_decrypt_ats(row)
        _touch_activity(data, chat_id)
        reason = (fail_reason or "").strip() or (
            "" if ok else classify_fail_reason(detail, path=path)
        )
        event: dict[str, Any] = {
            "at": _now(),
            "kind": "decrypt_ok" if ok else "decrypt_fail",
            "chatId": int(chat_id),
            "username": row.get("username") or "",
            "decrypts": int(row.get("decrypts") or 0),
            "adam": str(adam or ""),
            "title": " ".join(str(detail or "").split())[:160],
            "text": " ".join(str(detail or "").split())[:240]
            or ("FairPlay ok" if ok else (reason or "decrypt failed")),
            "path": str(path or "").strip().lower(),
            "pathLabel": _path_label(path),
            "loreCode": str(lore_code or "").strip().upper(),
        }
        if job_id:
            event["jobId"] = str(job_id).strip()
        if reason and not ok:
            event["failReason"] = reason
        if duration_s is not None:
            try:
                event["durationS"] = round(float(duration_s), 1)
            except (TypeError, ValueError):
                pass
            label = format_duration_label(duration_s)
            if label:
                event["duration"] = label
        _append_event(data, event)
        _write(data, root)


def record_proxy_retry(
    *,
    chat_id: int,
    detail: str = "",
    username: str = "",
    root: Path | None = None,
    adam: str = "",
    job_id: str = "",
    from_path: str = "direct",
    to_path: str = "bag_proxy",
) -> None:
    with _LOCK:
        data = _load(root)
        row = _ensure_chat(data, chat_id=chat_id, username=username)
        row["proxyRetries"] = int(row.get("proxyRetries") or 0) + 1
        data["totals"]["proxyRetries"] = int(data["totals"].get("proxyRetries") or 0) + 1
        _touch_activity(data, chat_id)
        via = f"{_path_label(from_path) or from_path} → {_path_label(to_path) or to_path}"
        text = " ".join(str(detail or via).split())[:240]
        event: dict[str, Any] = {
            "at": _now(),
            "kind": "proxy_retry",
            "chatId": int(chat_id),
            "username": row.get("username") or "",
            "decrypts": int(row.get("decrypts") or 0),
            "adam": str(adam or ""),
            "text": text or via,
            "title": text or via,
            "fromPath": str(from_path or "").strip().lower(),
            "toPath": str(to_path or "").strip().lower(),
            "pathLabel": via,
        }
        if job_id:
            event["jobId"] = str(job_id).strip()
        _append_event(data, event)
        _write(data, root)


def record_transfer(
    *,
    chat_id: int,
    detail: str = "",
    username: str = "",
    root: Path | None = None,
    adam: str = "",
    job_id: str = "",
    size_bytes: int | None = None,
    version: str = "",
    path: str = "cache",
) -> None:
    with _LOCK:
        data = _load(root)
        row = _ensure_chat(data, chat_id=chat_id, username=username)
        row["transfers"] = int(row.get("transfers") or 0) + 1
        data["totals"]["transfers"] = int(data["totals"].get("transfers") or 0) + 1
        _touch_activity(data, chat_id)
        size_label = _size_label(size_bytes)
        title = " ".join(str(detail or "").split())[:160]
        bits = [b for b in [title, version and f"v{version}", size_label, _path_label(path)] if b]
        event: dict[str, Any] = {
            "at": _now(),
            "kind": "transferred",
            "chatId": int(chat_id),
            "username": row.get("username") or "",
            "decrypts": int(row.get("decrypts") or 0),
            "adam": str(adam or ""),
            "title": title,
            "text": " · ".join(bits)[:240] or "transferred",
            "version": str(version or "").strip(),
            "path": str(path or "").strip().lower(),
            "pathLabel": _path_label(path),
        }
        if job_id:
            event["jobId"] = str(job_id).strip()
        if size_bytes is not None:
            try:
                n = int(size_bytes)
            except (TypeError, ValueError):
                n = 0
            if n > 0:
                event["sizeBytes"] = n
                if size_label:
                    event["size"] = size_label
        _append_event(data, event)
        _write(data, root)


_SHA_RE = re.compile(r"^[a-f0-9]{64}$")


def is_sha256(value: str) -> bool:
    return bool(_SHA_RE.match((value or "").strip().lower()))


def is_suspended(chat_id: int, *, root: Path | None = None) -> bool:
    with _LOCK:
        data = _load(root)
        row = data.get("chats", {}).get(_chat_key(chat_id))
        return bool(isinstance(row, dict) and row.get("suspended"))


def set_suspended(
    chat_id: int,
    *,
    suspended: bool,
    reason: str = "",
    username: str = "",
    root: Path | None = None,
) -> dict[str, Any]:
    with _LOCK:
        data = _load(root)
        row = _ensure_chat(data, chat_id=int(chat_id), username=username)
        row["suspended"] = bool(suspended)
        if suspended:
            row["suspendedAt"] = _now()
            row["suspendedReason"] = " ".join(str(reason or "admin").split())[:160]
        else:
            row["suspendedAt"] = ""
            row["suspendedReason"] = ""
        _touch_activity(data, chat_id)
        _append_event(
            data,
            {
                "at": _now(),
                "kind": "user_suspend" if suspended else "user_restore",
                "chatId": int(chat_id),
                "username": row.get("username") or "",
                "decrypts": int(row.get("decrypts") or 0),
                "text": row.get("suspendedReason")
                or ("suspended" if suspended else "restored"),
                "title": "Suspended" if suspended else "Restored",
            },
        )
        _write(data, root)
        return dict(row)
