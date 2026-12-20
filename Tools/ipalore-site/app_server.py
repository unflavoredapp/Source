#!/usr/bin/env python3
"""ipaLore API: hit counter + Telegram channel IPA ingest + apps listing."""
from __future__ import annotations

import ipaddress
import json
import os
import re
import socket
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HOST = "127.0.0.1"
PORT = 8787
ROOT = Path("/var/www/ipalore")
DATA = ROOT / "data"
STATS_FILE = DATA / "stats.json"
APPS_FILE = DATA / "apps.json"
FILES_DIR = ROOT / "files"
SECRETS = Path("/opt/ipalore/secrets/telegram.env")
ADMIN_SECRETS = Path("/opt/ipalore/secrets/admin.env")
STORE_BOT_STATS = Path(
    os.environ.get("IPALORE_BOT_STATS")
    or "/var/lib/ipalore-store-bot/xip/stats.json"
)
LICENSE_DB = Path(
    os.environ.get("IPALORE_LICENSE_DB")
    or (
        str(Path(os.environ["UNL_DATA_DIR"]) / "licenses.json")
        if os.environ.get("UNL_DATA_DIR")
        else "/opt/unl-license-api/data/licenses.json"
    )
)
ARTIFACTS_DIR = Path(
    os.environ.get("IPALORE_ARTIFACTS")
    or str(LICENSE_DB.parent / "artifacts")
)
WORKER_ONLINE_S = 45
LOCK = threading.Lock()

try:
    DATA.mkdir(parents=True, exist_ok=True)
    FILES_DIR.mkdir(parents=True, exist_ok=True)
except OSError:
    # Local/dev hosts may not have /var/www — fine for unit imports.
    pass


def load_env_file(path: Path) -> dict:
    env = {}
    if path.exists():
        for line in path.read_text().splitlines():
            if not line.strip() or line.strip().startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip()
    return env


def load_env() -> dict:
    return load_env_file(SECRETS)


ENV = load_env()
ADMIN_ENV = load_env_file(ADMIN_SECRETS)
BOT_TOKEN = ENV.get("TELEGRAM_BOT_TOKEN", "")
WEBHOOK_SECRET = ENV.get("TELEGRAM_WEBHOOK_SECRET", "")
CHANNEL_ID = ENV.get("TELEGRAM_CHANNEL_ID", "")  # optional pin once known
ADMIN_PASSWORD = (
    os.environ.get("IPALORE_ADMIN_PASSWORD")
    or ADMIN_ENV.get("ADMIN_PASSWORD")
    or ""
).strip()
ADMIN_TOKEN = (
    os.environ.get("IPALORE_ADMIN_TOKEN")
    or ADMIN_ENV.get("ADMIN_TOKEN")
    or ""
).strip()
REPO_URL = ENV.get("REPO_JSON_URL", "https://delvek.net/repo.json")
REPO_CACHE = DATA / "repo_cache.json"
REPO_CACHE_META = {"fetched_at": 0, "ttl": 300}
REPO_LOCK = threading.Lock()


def tg_api(method: str, params: dict | None = None, timeout: int = 60):
    url = f"https://api.telegram.org/bot{BOT_TOKEN}/{method}"
    data = None
    headers = {}
    if params is not None:
        data = json.dumps(params).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode())


def load_json(path: Path, default):
    if not path.exists():
        return default
    try:
        return json.loads(path.read_text())
    except Exception:
        return default


def save_json(path: Path, payload) -> None:
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False))
    tmp.replace(path)


def load_apps() -> list:
    data = load_json(APPS_FILE, {"apps": []})
    return list(data.get("apps", []))


def _iso_unix(value: object) -> int:
    raw = str(value or "").strip()
    if not raw:
        return 0
    try:
        return int(datetime.fromisoformat(raw.replace("Z", "+00:00")).timestamp())
    except ValueError:
        return 0


def _https_icon(value: object) -> str:
    url = str(value or "").strip()
    if url.startswith("https://"):
        return url
    return ""


def web_decrypt_apps() -> list:
    """Completed website decrypts whose IPA is still on disk."""
    try:
        db = json.loads(LICENSE_DB.read_text())
    except (OSError, json.JSONDecodeError):
        return []
    jobs = db.get("jobs") if isinstance(db, dict) else None
    if not isinstance(jobs, dict):
        return []
    out = []
    for job in jobs.values():
        if not isinstance(job, dict):
            continue
        if job.get("type") != "decrypt" or job.get("status") != "completed":
            continue
        job_id = str(job.get("id") or "").strip()
        if not re.fullmatch(r"job_[A-Za-z0-9]+", job_id):
            continue
        artifact = ARTIFACTS_DIR / f"{job_id}.ipa"
        try:
            size = artifact.stat().st_size
        except OSError:
            continue
        if size < 64:
            continue
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        title = str(meta.get("trackName") or meta.get("fileName") or job_id).strip()
        version = str(meta.get("versionString") or "").strip()
        file_name = str(meta.get("fileName") or f"{title}.ipa").strip()
        out.append({
            "id": job_id,
            "name": file_name,
            "title": title,
            "caption": "",
            "version": version,
            "size": size,
            "file": f"/v1/web/decrypt/{job_id}/download",
            "icon": _https_icon(meta.get("artworkUrl")),
            "bundleId": str(meta.get("bundleId") or "").strip(),
            "date": _iso_unix(job.get("updatedAt") or job.get("createdAt")),
            "source": "web",
        })
    return out


def _version_from_name(name: str) -> str:
    match = re.search(r"(?:^|[_\-vV])(\d+(?:\.\d+)+)", name or "")
    return match.group(1) if match else ""


def _display_title(title: str, name: str) -> str:
    raw = (title or name or "App").strip()
    raw = re.sub(r"\.(ipa|tipa)$", "", raw, flags=re.I)
    raw = re.sub(r"\[(?:ipaLore|DELvEK\.BoT)\]$", "", raw, flags=re.I).strip(" _-")
    raw = re.sub(r"-decrypted$", "", raw, flags=re.I).strip(" _-")
    raw = re.sub(r"[_\- ]v?\d+(?:\.\d+)+(?:-decrypted)?$", "", raw, flags=re.I).strip(" _-")
    raw = raw.replace("_", " ").strip()
    if re.fullmatch(r"[A-Za-z0-9]+(?:\.[A-Za-z0-9]+)+", raw):
        raw = raw.split(".")[-1]
    return raw or "App"


def _dedupe_key(row: dict) -> str:
    title = _display_title(str(row.get("title") or ""), str(row.get("name") or "")).lower()
    version = str(row.get("version") or _version_from_name(str(row.get("name") or ""))).lower()
    return f"{title}|{version}"


ICON_CACHE = DATA / "icon-cache.json"


def _itunes_icon(bundle_id: str, title: str) -> str:
    query = ""
    if bundle_id:
        query = "https://itunes.apple.com/lookup?bundleId=" + urllib.parse.quote(bundle_id)
    elif title:
        query = "https://itunes.apple.com/search?entity=software&limit=1&term=" + urllib.parse.quote(title)
    if not query:
        return ""
    try:
        with urllib.request.urlopen(query, timeout=6) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return ""
    results = payload.get("results") if isinstance(payload, dict) else None
    if not isinstance(results, list) or not results:
        return ""
    art = results[0].get("artworkUrl512") or results[0].get("artworkUrl100") or ""
    return _https_icon(art)


def _icon_for(row: dict, cache: dict) -> str:
    existing = _https_icon(row.get("icon"))
    if existing:
        return existing
    bundle_id = str(row.get("bundleId") or "").strip()
    title = str(row.get("title") or "").strip()
    key = bundle_id or title.lower()
    if not key:
        return ""
    cached = cache.get(key)
    if isinstance(cached, str):
        return cached
    icon = _itunes_icon(bundle_id, title)
    cache[key] = icon
    return icon


def library_apps() -> list:
    merged = []
    for app in load_apps():
        if not isinstance(app, dict):
            continue
        row = dict(app)
        row.setdefault("source", "telegram")
        row["version"] = str(row.get("version") or _version_from_name(str(row.get("name") or "")))
        row["title"] = _display_title(str(row.get("title") or ""), str(row.get("name") or ""))
        row.setdefault("icon", "")
        row.setdefault("bundleId", "")
        merged.append(row)
    for row in web_decrypt_apps():
        row["title"] = _display_title(str(row.get("title") or ""), str(row.get("name") or ""))
        merged.append(row)
    merged.sort(key=lambda row: int(row.get("date") or 0), reverse=True)
    picked = {}
    order = []
    for row in merged:
        key = _dedupe_key(row)
        current = picked.get(key)
        if current is None:
            picked[key] = row
            order.append(key)
            continue
        # Same app and version from the channel and a web decrypt: keep the one with an icon.
        if not current.get("icon") and row.get("icon"):
            picked[key] = row
        elif not current.get("bundleId") and row.get("bundleId"):
            current["bundleId"] = row.get("bundleId")
    cache = load_json(ICON_CACHE, {})
    if not isinstance(cache, dict):
        cache = {}
    before = json.dumps(cache, sort_keys=True)
    rows = [picked[key] for key in order]
    for row in rows:
        row["icon"] = _icon_for(row, cache)
    if json.dumps(cache, sort_keys=True) != before:
        try:
            save_json(ICON_CACHE, cache)
        except OSError:
            pass
    return rows


def save_apps(apps: list) -> None:
    save_json(APPS_FILE, {"apps": apps, "updated_at": int(time.time())})


def safe_name(name: str) -> str:
    name = name.strip().replace("\x00", "")
    name = re.sub(r"[^\w.\- ()+]+", "_", name)
    return name[:180] or "file.ipa"


def download_telegram_file(file_id: str, dest: Path) -> int:
    meta = tg_api("getFile", {"file_id": file_id})
    file_path = meta["result"]["file_path"]
    url = f"https://api.telegram.org/file/bot{BOT_TOKEN}/{file_path}"
    with urllib.request.urlopen(url, timeout=300) as resp:
        data = resp.read()
    dest.write_bytes(data)
    return len(data)




def admin_authorized(handler: BaseHTTPRequestHandler) -> bool:
    if not ADMIN_TOKEN and not ADMIN_PASSWORD:
        return False
    auth = (handler.headers.get("Authorization") or "").strip()
    token = (handler.headers.get("X-Admin-Token") or "").strip()
    if auth.lower().startswith("bearer "):
        token = auth[7:].strip() or token
    if ADMIN_TOKEN and token and token == ADMIN_TOKEN:
        return True
    if ADMIN_PASSWORD and token and token == ADMIN_PASSWORD:
        return True
    return False


def _day_key(iso: str) -> str:
    s = str(iso or "")
    return s[:10] if len(s) >= 10 else ""


def _classify_fail_local(detail: str = "", path: str = "") -> str:
    """Mirror bot_stats.classify_fail_reason so analytics works without importing the bot."""
    d = (detail or "").lower()
    p = (path or "").lower()
    if any(
        x in d
        for x in (
            "locked", "rate limit", "rate-limit", "too many requests", "403",
            "http 421", "account is disabled",
        )
    ):
        return "apple_lock"
    if any(
        x in d
        for x in (
            "billing problem", "previous purchase", "purchase item", "stdq",
            "payment", "credit card",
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
            "lore", "license", "il-", "provide the license",
            "from the phone app", "settings on your phone",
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


def _fail_detail(ev: dict) -> str:
    """Prefer title (raw error) over summary text that may include path labels."""
    title = " ".join(str(ev.get("title") or "").split()).strip()
    if title:
        return title
    text = " ".join(str(ev.get("text") or "").split()).strip()
    # Strip trailing chips like "· phone FairPlay" that poison classification.
    if " · " in text:
        text = text.split(" · ")[0].strip()
    detail = " ".join(str(ev.get("detail") or "").split()).strip()
    return title or text or detail


def _fail_reason_for(ev: dict) -> str:
    explicit = str(ev.get("failReason") or "").strip()
    if explicit and explicit.lower() not in ("unknown", "other"):
        return explicit
    classified = _classify_fail_local(_fail_detail(ev), str(ev.get("path") or ""))
    if explicit == "other" and classified == "other":
        return "other"
    return classified if classified != "unknown" or not explicit else explicit or classified


def _storefront_label(country: str | None) -> str:
    cc = str(country or "").strip().upper()
    if not cc or cc in ("?", "NONE", "NULL"):
        return "Unknown"
    return cc


def _last_n_days(n: int = 14) -> list[str]:
    """UTC calendar days ending today (inclusive), oldest → newest."""
    now = time.gmtime()
    end = time.mktime((now.tm_year, now.tm_mon, now.tm_mday, 0, 0, 0, 0, 0, 0))
    out: list[str] = []
    for i in range(n - 1, -1, -1):
        day = time.gmtime(end - (i * 86400))
        out.append(time.strftime("%Y-%m-%d", day))
    return out


def build_analytics(events: list) -> dict:
    """Aggregate failure reasons, storefronts, and daily activity from events."""
    fail_reasons: dict[str, dict] = {}
    storefronts: dict[str, dict[str, int]] = {}
    daily: dict[str, dict[str, int]] = {}
    successes = 0
    failures = 0
    for ev in events:
        if not isinstance(ev, dict):
            continue
        kind = str(ev.get("kind") or "")
        day = _day_key(ev.get("at") or "")
        if day:
            bucket = daily.setdefault(
                day, {"downloads": 0, "successes": 0, "failures": 0, "decrypts": 0, "messages": 0}
            )
            if kind in ("download_ok", "download_fail"):
                bucket["downloads"] += 1
                if kind == "download_ok":
                    bucket["successes"] += 1
                else:
                    bucket["failures"] += 1
            elif kind == "decrypt_ok":
                bucket["decrypts"] += 1
            elif kind in ("message", "command", "store_url"):
                bucket["messages"] += 1
        if kind == "download_ok":
            successes += 1
        if kind == "download_fail":
            failures += 1
            reason = _fail_reason_for(ev)
            detail = _fail_detail(ev)
            row = fail_reasons.setdefault(reason, {"reason": reason, "count": 0, "sample": ""})
            row["count"] += 1
            if detail and not row["sample"]:
                row["sample"] = detail[:180]
        if kind in ("download_ok", "download_fail"):
            cc = _storefront_label(ev.get("country"))
            row = storefronts.setdefault(cc, {"ok": 0, "fail": 0, "total": 0})
            row["total"] += 1
            if kind == "download_ok":
                row["ok"] += 1
            else:
                row["fail"] += 1
    fail_list = sorted(fail_reasons.values(), key=lambda x: (-x["count"], x["reason"]))
    store_list = sorted(
        [{"country": k, **v} for k, v in storefronts.items()],
        key=lambda x: (-x["total"], x["country"]),
    )
    # Always emit 14 calendar buckets (empty days included).
    day_list = []
    for day in _last_n_days(14):
        bucket = daily.get(day) or {
            "downloads": 0, "successes": 0, "failures": 0, "decrypts": 0, "messages": 0
        }
        day_list.append({"day": day, **bucket})
    total = successes + failures
    success_rate = round((successes / total) * 1000) / 10 if total else 0.0
    return {
        "failReasons": fail_list,
        "storefronts": store_list,
        "daily": day_list,
        "successRate": success_rate,
        "successes": successes,
        "failures": failures,
        "downloads": total,
    }


def _parse_iso_ts(value) -> float | None:
    text = str(value or "").strip()
    if not text:
        return None
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        return datetime.fromisoformat(text).timestamp()
    except ValueError:
        return None


def _num_or_none(value):
    if value is None or value == "":
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    if number != number:  # NaN
        return None
    if number.is_integer():
        return int(number)
    return number


OPEN_JOB_STATUSES = {"pending", "claimed", "running"}
PHONE_ACTION_TYPES = {"ping", "wake", "cancel_job"}
LICENSE_CODE_RE = re.compile(
    r"^(?:(?:IL|DB)-[0-9A-Z]{6}-[0-9A-Z]{2}|(?:AS|UNL)-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2})$",
    re.I,
)


def is_license_code(code: str) -> bool:
    return bool(LICENSE_CODE_RE.match(str(code or "").strip()))


def public_worker_view(code: str, worker, now: float, install: dict | None = None) -> dict:
    row = worker if isinstance(worker, dict) else {}
    device = install if isinstance(install, dict) else {}
    beat = row.get("lastBeatAt") or None
    beat_ts = _parse_iso_ts(beat) if beat else None
    online = beat_ts is not None and (now - beat_ts) <= WORKER_ONLINE_S
    battery = _num_or_none(row.get("battery"))
    disk = _num_or_none(row.get("freeDiskMB"))
    low = row.get("lowPower")
    age = None
    if beat_ts is not None:
        age = max(0, int(now - beat_ts))
    return {
        "code": code,
        "online": online,
        "armed": bool(online and row.get("armed") is True),
        "busy": bool(online and row.get("busy") is True),
        "status": str(row["status"]) if row.get("status") is not None else None,
        "link": str(row["link"]) if row.get("link") is not None else None,
        "jobId": str(row["jobId"]) if row.get("jobId") is not None else None,
        "lastBeatAt": beat,
        "beatAgeS": age,
        "deviceModel": device.get("deviceModel") or row.get("deviceModel") or None,
        "systemVersion": row.get("systemVersion") or device.get("systemVersion") or None,
        "version": row.get("version") or None,
        "build": row.get("build") or None,
        "beatCount": int(row.get("beatCount") or 0),
        "battery": battery,
        "lowPower": None if low is None else bool(low),
        "appState": str(row["appState"]) if row.get("appState") is not None else None,
        "freeDiskMB": disk,
        "jobs": [],
    }


def public_open_job(job: dict, now: float) -> dict:
    meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
    created = job.get("createdAt") or None
    created_ts = _parse_iso_ts(created) if created else None
    return {
        "id": str(job.get("id") or ""),
        "code": str(job.get("code") or "").strip().upper(),
        "claimedBy": str(job.get("claimedBy") or "").strip().upper() or None,
        "status": str(job.get("status") or ""),
        "phase": str(job.get("phase") or ""),
        "title": str(meta.get("trackName") or job.get("title") or ""),
        "createdAt": created,
        "updatedAt": job.get("updatedAt") or None,
        "waitS": max(0, int(now - created_ts)) if created_ts is not None else None,
    }


def open_jobs_by_code(jobs, now: float) -> dict[str, list[dict]]:
    by_code: dict[str, list[dict]] = {}
    if not isinstance(jobs, dict):
        return by_code
    for job in jobs.values():
        if not isinstance(job, dict):
            continue
        if str(job.get("type") or "") != "decrypt":
            continue
        if str(job.get("status") or "").lower() not in OPEN_JOB_STATUSES:
            continue
        view = public_open_job(job, now)
        codes = {view["code"], view["claimedBy"] or ""}
        for code in codes:
            if code:
                by_code.setdefault(code, []).append(view)
    for rows in by_code.values():
        rows.sort(key=lambda row: str(row.get("createdAt") or ""))
    return by_code


def _read_license_db() -> tuple[dict | None, str]:
    if not LICENSE_DB.exists():
        return None, f"license store not found ({LICENSE_DB})"
    try:
        raw = json.loads(LICENSE_DB.read_text())
    except OSError as exc:
        return None, f"license store unreadable: {exc}"
    except json.JSONDecodeError:
        time.sleep(0.05)
        try:
            raw = json.loads(LICENSE_DB.read_text())
        except Exception as exc:
            return None, f"license store unreadable: {exc}"
    if not isinstance(raw, dict):
        return None, "license store is not an object"
    return raw, ""


def load_license_workers(now: float | None = None) -> tuple[dict[str, dict], str]:
    """Read phone worker check-ins and open decrypt jobs. Read-only."""
    stamp = time.time() if now is None else now
    raw, error = _read_license_db()
    if raw is None:
        return {}, error
    installs = raw.get("installs") if isinstance(raw.get("installs"), dict) else {}
    jobs = open_jobs_by_code(raw.get("jobs"), stamp)
    out: dict[str, dict] = {}
    for key, install in installs.items():
        if not isinstance(install, dict):
            continue
        code = str(install.get("code") or key or "").strip().upper()
        if not code:
            continue
        view = public_worker_view(code, install.get("worker"), stamp, install)
        view["jobs"] = jobs.get(code, [])
        out[code] = view
    for code, rows in jobs.items():
        if code not in out:
            view = public_worker_view(code, None, stamp)
            view["jobs"] = rows
            out[code] = view
    return out, ""


def license_api_base() -> str:
    return (
        os.environ.get("UNL_API_BASE")
        or os.environ.get("IPALORE_LICENSE_API")
        or "http://127.0.0.1:3010"
    ).rstrip("/")


def license_admin_token() -> str:
    token = (os.environ.get("UNL_ADMIN_TOKEN") or "").strip()
    if token:
        return token
    paths = []
    env_file = (os.environ.get("UNL_ENV_FILE") or "").strip()
    if env_file:
        paths.append(Path(env_file))
    paths.extend([
        Path("/opt/unl-license-api/.env"),
        Path("/opt/ipalore/secrets/license.env"),
    ])
    for path in paths:
        found = (load_env_file(path).get("UNL_ADMIN_TOKEN") or "").strip()
        if found:
            return found
    return ""


def phone_actions_status() -> dict:
    if not license_admin_token():
        return {"ready": False, "error": "license admin token is not configured"}
    return {"ready": True, "error": ""}


def _license_action_error(raw: str, reason: str) -> dict:
    text = (raw or "").strip()
    if text.startswith("<") or "<html" in text[:240].lower():
        return {
            "error": "Phone actions are not available on the license API.",
            "message": "The license API did not accept this phone action.",
        }
    try:
        data = json.loads(text) if text else {}
    except json.JSONDecodeError:
        data = {"error": text or str(reason or "action_failed")}
    if not isinstance(data, dict):
        return {"error": "action_failed"}
    return data


def queue_phone_action(code: str, action_type: str) -> tuple[int, dict]:
    key = str(code or "").strip().upper()
    kind = str(action_type or "").strip().lower()
    if not is_license_code(key):
        return 400, {"error": "invalid_code"}
    if kind not in PHONE_ACTION_TYPES:
        return 400, {"error": "invalid_action_type"}
    token = license_admin_token()
    if not token:
        return 503, {"error": "license admin token is not configured"}
    body = {"code": key, "type": kind}
    if kind == "ping":
        body["title"] = "ipaLore ping"
        body["body"] = "Admin asked this phone to check in."
    elif kind == "wake":
        body["title"] = "Worker wake"
        body["body"] = "Admin asked this phone to pick up waiting jobs."
    payload = json.dumps(body).encode()
    req = urllib.request.Request(
        license_api_base() + "/admin/actions",
        data=payload,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "Authorization": "Bearer " + token,
            "X-UNL-Admin-Token": token,
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=12) as resp:
            raw = resp.read().decode()
            data = json.loads(raw) if raw else {}
            return resp.status, data if isinstance(data, dict) else {"ok": True}
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode(errors="replace")
        data = _license_action_error(raw, exc.reason)
        return exc.code, data
    except Exception as exc:
        return 502, {"error": "license_api_unreachable", "message": str(exc)}


def lore_codes_by_chat(events: list) -> dict[str, list[str]]:
    found: dict[str, set[str]] = {}
    for event in events:
        if not isinstance(event, dict):
            continue
        code = str(event.get("loreCode") or "").strip().upper()
        chat_id = str(event.get("chatId") or "").strip()
        if not code or not chat_id:
            continue
        found.setdefault(chat_id, set()).add(code)
    return {chat_id: sorted(codes) for chat_id, codes in found.items()}


def workers_for_codes(codes: list[str], by_code: dict[str, dict]) -> list[dict]:
    rows = []
    for code in codes:
        row = by_code.get(code)
        if row:
            rows.append(row)
        else:
            rows.append(public_worker_view(code, None, time.time()))
    return rows


def attach_event_workers(events: list, by_code: dict[str, dict]) -> list:
    attached = []
    for event in events:
        if not isinstance(event, dict):
            continue
        row = dict(event)
        code = str(row.get("loreCode") or "").strip().upper()
        if code:
            row["loreCode"] = code
            row["worker"] = by_code.get(code) or public_worker_view(code, None, time.time())
        attached.append(row)
    return attached


def worker_summary(by_code: dict[str, dict]) -> dict:
    checked = [row for row in by_code.values() if row.get("lastBeatAt")]
    return {
        "online": sum(1 for row in checked if row.get("online")),
        "armed": sum(1 for row in checked if row.get("armed")),
        "busy": sum(1 for row in checked if row.get("busy")),
        "checkedIn": len(checked),
    }


def build_user_detail(raw: dict, chat_id: str) -> dict | None:
    chats_map = raw.get("chats") if isinstance(raw.get("chats"), dict) else {}
    chat = chats_map.get(str(chat_id))
    if not isinstance(chat, dict):
        # Try numeric match
        for key, row in chats_map.items():
            if str(key) == str(chat_id) or str((row or {}).get("chatId")) == str(chat_id):
                chat = row
                break
    if not isinstance(chat, dict):
        return None
    events = raw.get("events") if isinstance(raw.get("events"), list) else []
    cid = str(chat.get("chatId") or chat_id)
    mine = [
        e for e in events
        if isinstance(e, dict) and str(e.get("chatId") or "") == cid
    ]
    mine_sorted = list(reversed(mine[-200:]))
    lore_codes = sorted({
        str(e.get("loreCode") or "").strip().upper()
        for e in mine
        if isinstance(e, dict) and e.get("loreCode")
    })
    workers_by_code, workers_error = load_license_workers()
    mine_sorted = attach_event_workers(mine_sorted, workers_by_code)
    downloads = [e for e in mine_sorted if str(e.get("kind") or "").startswith("download_")]
    decrypts = [e for e in mine_sorted if str(e.get("kind") or "").startswith("decrypt_")]
    proxies = [e for e in mine_sorted if e.get("kind") == "proxy_retry"]
    store_urls = [e for e in mine_sorted if e.get("kind") == "store_url"]
    jobs = []
    seen_jobs: set[str] = set()
    for e in mine_sorted:
        jid = str(e.get("jobId") or "").strip()
        if not jid or jid in seen_jobs:
            continue
        seen_jobs.add(jid)
        jobs.append({
            "jobId": jid,
            "sha256": e.get("sha256") or "",
            "kind": e.get("kind") or "",
            "at": e.get("at") or "",
            "title": e.get("title") or e.get("text") or "",
            "adam": e.get("adam") or "",
        })
    fail_reasons: dict[str, dict] = {}
    for e in downloads:
        if e.get("kind") != "download_fail":
            continue
        reason = _fail_reason_for(e)
        detail = _fail_detail(e)
        row = fail_reasons.setdefault(reason, {"reason": reason, "count": 0, "sample": ""})
        row["count"] += 1
        if detail and not row["sample"]:
            row["sample"] = detail[:180]
    return {
        "ok": True,
        "chat": chat,
        "events": mine_sorted,
        "downloads": downloads[:80],
        "decrypts": decrypts[:80],
        "proxyRetries": proxies[:40],
        "storeUrls": store_urls[:20],
        "recentStoreUrl": (store_urls[0].get("text") if store_urls else "") or "",
        "loreCodes": lore_codes,
        "workers": workers_for_codes(lore_codes, workers_by_code),
        "workersError": workers_error,
        "phoneActions": phone_actions_status(),
        "jobs": jobs[:40],
        "failReasons": sorted(
            fail_reasons.values(),
            key=lambda x: (-x["count"], x["reason"]),
        ),
        "firstSeenAt": chat.get("firstSeenAt") or "",
        "lastSeenAt": chat.get("lastSeenAt") or "",
    }


def mutate_chat_suspend(chat_id: str, *, suspended: bool, reason: str = "") -> dict:
    """Update suspended flag in the shared store-bot stats file."""
    with LOCK:
        raw = load_json(STORE_BOT_STATS, {})
        if not isinstance(raw, dict):
            raw = {}
        chats = raw.get("chats") if isinstance(raw.get("chats"), dict) else {}
        key = str(chat_id)
        row = chats.get(key) if isinstance(chats.get(key), dict) else None
        if row is None:
            for k, v in list(chats.items()):
                if isinstance(v, dict) and str(v.get("chatId")) == key:
                    key = k
                    row = v
                    break
        if row is None:
            row = {
                "chatId": int(chat_id) if str(chat_id).lstrip("-").isdigit() else chat_id,
                "username": "",
                "downloads": 0,
                "successes": 0,
                "failures": 0,
                "decrypts": 0,
                "uses": 0,
            }
            chats[key] = row
        row["suspended"] = bool(suspended)
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        if suspended:
            row["suspendedAt"] = now
            row["suspendedReason"] = " ".join(str(reason or "admin").split())[:160]
        else:
            row["suspendedAt"] = ""
            row["suspendedReason"] = ""
        raw["chats"] = chats
        events = raw.get("events") if isinstance(raw.get("events"), list) else []
        events.append({
            "at": now,
            "kind": "user_suspend" if suspended else "user_restore",
            "chatId": row.get("chatId"),
            "username": row.get("username") or "",
            "decrypts": int(row.get("decrypts") or 0),
            "text": row.get("suspendedReason") or ("suspended" if suspended else "restored"),
            "title": "Suspended" if suspended else "Restored",
        })
        raw["events"] = events[-500:]
        raw["updatedAt"] = now
        save_json(STORE_BOT_STATS, raw)
        return dict(row)


def bot_stats_payload() -> dict:
    raw = load_json(STORE_BOT_STATS, {})
    bot = raw.get("bot") if isinstance(raw.get("bot"), dict) else {}
    totals = raw.get("totals") if isinstance(raw.get("totals"), dict) else {}
    chats_map = raw.get("chats") if isinstance(raw.get("chats"), dict) else {}
    events = raw.get("events") if isinstance(raw.get("events"), list) else []
    workers_by_code, workers_error = load_license_workers()
    codes_by_chat = lore_codes_by_chat(events)
    chats = []
    for chat in chats_map.values():
        if not isinstance(chat, dict):
            continue
        row = dict(chat)
        codes = codes_by_chat.get(str(row.get("chatId") or ""), [])
        row["loreCodes"] = codes
        row["workers"] = workers_for_codes(codes, workers_by_code)
        chats.append(row)
    chats.sort(key=lambda c: str(c.get("lastSeenAt") or ""), reverse=True)
    # Newest first for the log feed.
    events_sorted = attach_event_workers(list(reversed(events[-200:])), workers_by_code)
    checked_in = sorted(
        [row for row in workers_by_code.values() if row.get("lastBeatAt") or row.get("jobs")],
        key=lambda row: str(row.get("lastBeatAt") or ""),
        reverse=True,
    )
    phone = worker_summary(workers_by_code)
    return {
        "ok": True,
        "updatedAt": raw.get("updatedAt"),
        "bot": bot,
        "totals": {
            "users": int(totals.get("users") or len(chats)),
            "messages": int(totals.get("messages") or 0),
            "downloads": int(totals.get("downloads") or 0),
            "successes": int(totals.get("successes") or 0),
            "failures": int(totals.get("failures") or 0),
            "decrypts": int(totals.get("decrypts") or 0),
            "proxyRetries": int(totals.get("proxyRetries") or 0),
            "transfers": int(totals.get("transfers") or 0),
            "suspended": sum(1 for c in chats if c.get("suspended")),
            "chats": len(chats),
            "phoneWorkersOnline": phone["online"],
            "phoneWorkersArmed": phone["armed"],
            "phoneWorkersBusy": phone["busy"],
        },
        "chats": chats,
        "events": events_sorted,
        "analytics": build_analytics(events),
        "workers": checked_in,
        "workerSummary": phone,
        "workersError": workers_error,
        "phoneActions": phone_actions_status(),
    }


REPO_JSON_MAX_BYTES = 12 * 1024 * 1024
REPO_JSON_MAX_APPS = 8000


def _public_https_url(url: str) -> str:
    raw = (url or "").strip()
    parsed = urllib.parse.urlparse(raw)
    if parsed.scheme != "https" or not parsed.hostname:
        raise ValueError("Repo URL must be https")
    if parsed.username or parsed.password:
        raise ValueError("Repo URL must not include credentials")
    host = parsed.hostname
    try:
        infos = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
    except socket.gaierror as exc:
        raise ValueError(f"Could not resolve host: {host}") from exc
    if not infos:
        raise ValueError(f"Could not resolve host: {host}")
    for info in infos:
        ip = ipaddress.ip_address(info[4][0])
        if not ip.is_global:
            raise ValueError("Repo host must be a public address")
    return raw


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def fetch_repo_json(url: str) -> tuple[str, object]:
    """Fetch a public https repo.json. Returns (final_url, parsed JSON)."""
    current = _public_https_url(url)
    opener = urllib.request.build_opener(_NoRedirect)
    for _ in range(4):
        req = urllib.request.Request(
            current,
            headers={"User-Agent": "ipaLore-admin/1.0", "Accept": "application/json"},
            method="GET",
        )
        try:
            with opener.open(req, timeout=45) as resp:
                raw = resp.read(REPO_JSON_MAX_BYTES + 1)
        except urllib.error.HTTPError as exc:
            if exc.code in (301, 302, 303, 307, 308):
                location = exc.headers.get("Location")
                if not location:
                    raise ValueError("Repo redirect missing Location") from exc
                current = _public_https_url(urllib.parse.urljoin(current, location))
                continue
            raise ValueError(f"Repo HTTP {exc.code}") from exc
        except urllib.error.URLError as exc:
            raise ValueError(f"Repo fetch failed: {exc.reason}") from exc
        if len(raw) > REPO_JSON_MAX_BYTES:
            raise ValueError("Repo JSON is too large")
        try:
            return current, json.loads(raw.decode("utf-8"))
        except Exception as exc:
            raise ValueError("Repo response is not JSON") from exc
    raise ValueError("Too many repo redirects")


def _catalog_rows(data: object) -> list:
    if isinstance(data, list):
        return [row for row in data if isinstance(row, dict)]
    if not isinstance(data, dict):
        raise ValueError("Repo root must be an object or array")
    rows = (
        data.get("apps")
        or data.get("Applications")
        or data.get("items")
        or data.get("packages")
        or []
    )
    if not isinstance(rows, list):
        raise ValueError("Repo apps must be a list")
    return [row for row in rows if isinstance(row, dict)]


def _catalog_app(row: dict) -> dict | None:
    name = row.get("name") or row.get("displayName") or row.get("title")
    if not isinstance(name, str) or not name.strip():
        return None
    versions = row.get("versions") if isinstance(row.get("versions"), list) else []
    v0 = versions[0] if versions and isinstance(versions[0], dict) else {}
    bundle = (
        row.get("bundleIdentifier")
        or row.get("bundleID")
        or row.get("bundle")
        or row.get("identifier")
        or ""
    )
    version = row.get("version") or v0.get("version") or row.get("versionString") or ""
    size = row.get("size")
    if size in (None, "") and v0:
        size = v0.get("size")
    size_bytes = None
    if isinstance(size, (int, float)) and size > 0:
        size_bytes = int(size)
    elif isinstance(size, str) and size.strip().isdigit():
        size_bytes = int(size.strip())
    download = (
        row.get("downloadURL")
        or row.get("downloadUrl")
        or v0.get("downloadURL")
        or row.get("ipa")
        or ""
    )
    developer = (
        row.get("developerName")
        or row.get("developer")
        or row.get("subtitle")
        or ""
    )
    return {
        "name": name.strip(),
        "bundleIdentifier": str(bundle),
        "version": str(version),
        "developer": str(developer),
        "size": size_bytes,
        "hasDownloadURL": bool(str(download).strip()),
    }


def build_repo_catalog(url: str) -> dict:
    final_url, data = fetch_repo_json(url)
    rows = _catalog_rows(data)
    apps = []
    total_size = 0
    sized = 0
    for row in rows:
        app = _catalog_app(row)
        if not app:
            continue
        apps.append(app)
        if app["size"]:
            total_size += app["size"]
            sized += 1
        if len(apps) >= REPO_JSON_MAX_APPS:
            break
    name = ""
    if isinstance(data, dict):
        name = str(data.get("name") or data.get("repoName") or data.get("title") or "")
    return {
        "url": final_url,
        "name": name,
        "count": len(apps),
        "sized": sized,
        "totalSize": total_size,
        "apps": apps,
    }


def fetch_repo(force: bool = False) -> dict:
    now = time.time()
    with REPO_LOCK:
        if (
            not force
            and REPO_CACHE.exists()
            and now - REPO_CACHE_META.get("fetched_at", 0) < REPO_CACHE_META.get("ttl", 300)
        ):
            try:
                return json.loads(REPO_CACHE.read_text())
            except Exception:
                pass
        req = urllib.request.Request(
            REPO_URL,
            headers={"User-Agent": "ipaLore/1.0", "Accept": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
        data = json.loads(raw.decode())
        REPO_CACHE.write_bytes(raw)
        REPO_CACHE_META["fetched_at"] = now
        return data

def upsert_app(entry: dict) -> None:
    with LOCK:
        apps = load_apps()
        apps = [a for a in apps if a.get("id") != entry["id"]]
        apps.insert(0, entry)
        save_apps(apps)


def handle_channel_post(post: dict) -> None:
    global CHANNEL_ID
    chat = post.get("chat") or {}
    chat_id = str(chat.get("id", ""))
    if chat_id:
        # remember channel id for future
        if not CHANNEL_ID or CHANNEL_ID != chat_id:
            CHANNEL_ID = chat_id
            lines = []
            for k, v in load_env().items():
                if k == "TELEGRAM_CHANNEL_ID":
                    continue
                lines.append(f"{k}={v}")
            lines.append(f"TELEGRAM_CHANNEL_ID={chat_id}")
            SECRETS.write_text("\n".join(lines) + "\n")
            os.chmod(SECRETS, 0o600)

    doc = post.get("document")
    # also accept video/document-as-ipa via document only for now
    if not doc:
        return

    file_name = doc.get("file_name") or "file"
    mime = (doc.get("mime_type") or "").lower()
    lower = file_name.lower()
    if not (lower.endswith(".ipa") or "ipa" in mime or lower.endswith(".tipa") or lower.endswith(".zip")):
        # still keep non-ipa docs from channel if caption says decrypted? keep ipa-like only
        if not lower.endswith((".ipa", ".tipa", ".app.ipa")):
            return

    file_id = doc["file_id"]
    msg_id = post.get("message_id")
    app_id = f"{chat_id}_{msg_id}"
    caption = (post.get("caption") or post.get("text") or "").strip()
    stored = safe_name(file_name)
    # unique on disk
    dest_name = f"{app_id}_{stored}"
    dest = FILES_DIR / dest_name
    size = download_telegram_file(file_id, dest)

    entry = {
        "id": app_id,
        "name": file_name,
        "title": caption.split("\n")[0][:120] if caption else Path(file_name).stem,
        "caption": caption,
        "size": size,
        "file": f"/files/{urllib.parse.quote(dest_name)}",
        "mime": mime,
        "chat_id": chat_id,
        "message_id": msg_id,
        "date": post.get("date") or int(time.time()),
        "source": "telegram",
    }
    upsert_app(entry)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        return

    def _cors(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Cache-Control", "no-store")

    def _json(self, code: int, payload: dict) -> None:
        body = json.dumps(payload).encode()
        self.send_response(code)
        self._cors()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict:
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        try:
            return json.loads(raw.decode() or "{}")
        except Exception:
            return {}

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self._cors()
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header(
            "Access-Control-Allow-Headers",
            "Content-Type, Authorization, X-Admin-Token, X-Telegram-Bot-Api-Secret-Token",
        )
        self.end_headers()

    def do_HEAD(self) -> None:
        self.send_response(200)
        self._cors()
        self.end_headers()

    def do_GET(self) -> None:
        path = urllib.parse.urlparse(self.path).path
        if path in ("/api/stats", "/stats"):
            with LOCK:
                stats = load_json(STATS_FILE, {"hits": 0, "visitors": []})
            return self._json(200, {
                "hits": int(stats.get("hits", 0)),
                "registered_users": len(stats.get("visitors", [])),
            })
        if path in ("/api/hit", "/hit"):
            return self._record_hit()
        if path in ("/api/apps", "/apps"):
            with LOCK:
                apps = library_apps()
            return self._json(200, {"apps": apps, "count": len(apps)})
        if path in ("/api/repo", "/repo"):
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            force = qs.get("refresh", ["0"])[0] in ("1", "true", "yes")
            try:
                data = fetch_repo(force=force)
            except Exception as exc:
                # serve stale cache if present
                if REPO_CACHE.exists():
                    try:
                        data = json.loads(REPO_CACHE.read_text())
                        data = dict(data)
                        data["_stale"] = True
                        data["_error"] = str(exc)
                        return self._json(200, data)
                    except Exception:
                        pass
                return self._json(502, {"error": str(exc)})
            return self._json(200, data)
        if path in ("/api/telegram/status",):
            return self._json(200, {
                "bot": bool(BOT_TOKEN),
                "channel_id": CHANNEL_ID or None,
                "apps": len(load_apps()),
            })
        if path in ("/api/admin/bot", "/api/admin/xip", "/admin/bot/stats"):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, bot_stats_payload())
        user_match = re.match(r"^/api/admin/bot/user/(-?\d+)$", path or "")
        if user_match:
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            raw = load_json(STORE_BOT_STATS, {})
            detail = build_user_detail(raw if isinstance(raw, dict) else {}, user_match.group(1))
            if not detail:
                return self._json(404, {"error": "user_not_found"})
            return self._json(200, detail)
        return self._json(404, {"error": "not found"})

    def do_POST(self) -> None:
        path = urllib.parse.urlparse(self.path).path
        if path in ("/api/hit", "/hit"):
            return self._record_hit()
        if path in ("/api/telegram/webhook", "/telegram/webhook"):
            return self._telegram_webhook()
        if path in ("/api/admin/login",):
            return self._admin_login()
        if path in ("/api/admin/phone-action",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json() or {}
            status, payload = queue_phone_action(body.get("code"), body.get("type"))
            return self._json(status, payload)
        if path in ("/api/admin/repo/catalog",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json()
            url = str((body or {}).get("url") or "").strip()
            if not url:
                return self._json(400, {"error": "url_required"})
            try:
                return self._json(200, build_repo_catalog(url))
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
            except Exception as exc:
                return self._json(502, {"error": str(exc)})
        suspend_match = re.match(
            r"^/api/admin/bot/user/(-?\d+)/(suspend|restore)$", path or ""
        )
        if suspend_match:
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json()
            chat_id = suspend_match.group(1)
            action = suspend_match.group(2)
            reason = str((body or {}).get("reason") or "").strip()
            try:
                row = mutate_chat_suspend(
                    chat_id,
                    suspended=(action == "suspend"),
                    reason=reason,
                )
            except Exception as exc:
                return self._json(500, {"error": str(exc)})
            return self._json(200, {"ok": True, "chat": row})
        return self._json(404, {"error": "not found"})

    def _admin_login(self) -> None:
        if not ADMIN_PASSWORD and not ADMIN_TOKEN:
            return self._json(503, {"error": "admin_not_configured"})
        body = self._read_json()
        password = str(body.get("password") or body.get("token") or "").strip()
        if not password:
            return self._json(400, {"error": "password_required"})
        ok = (ADMIN_PASSWORD and password == ADMIN_PASSWORD) or (
            ADMIN_TOKEN and password == ADMIN_TOKEN
        )
        if not ok:
            return self._json(401, {"error": "unauthorized"})
        token = ADMIN_TOKEN or ADMIN_PASSWORD
        return self._json(200, {"ok": True, "token": token})

    def _client_ip(self) -> str:
        forwarded = self.headers.get("X-Forwarded-For", "")
        if forwarded:
            return forwarded.split(",")[0].strip()
        return self.client_address[0]

    def _record_hit(self) -> None:
        ip = self._client_ip()
        with LOCK:
            stats = load_json(STATS_FILE, {"hits": 0, "visitors": []})
            stats["hits"] = int(stats.get("hits", 0)) + 1
            visitors = list(stats.get("visitors", []))
            if ip and ip not in visitors:
                visitors.append(ip)
                if len(visitors) > 100000:
                    visitors = visitors[-100000:]
            stats["visitors"] = visitors
            save_json(STATS_FILE, stats)
            payload = {"hits": int(stats["hits"]), "registered_users": len(visitors)}
        self._json(200, payload)

    def _telegram_webhook(self) -> None:
        secret = self.headers.get("X-Telegram-Bot-Api-Secret-Token", "")
        if WEBHOOK_SECRET and secret != WEBHOOK_SECRET:
            return self._json(403, {"error": "bad secret"})
        update = self._read_json()
        try:
            post = update.get("channel_post") or update.get("edited_channel_post")
            if post:
                handle_channel_post(post)
            # also accept forwarded channel docs in private messages for bootstrapping
            msg = update.get("message")
            if msg and msg.get("document") and (msg.get("forward_from_chat") or msg.get("forward_origin")):
                handle_channel_post(msg)
        except Exception as exc:
            return self._json(500, {"error": str(exc)})
        return self._json(200, {"ok": True})


def main() -> None:
    try:
        DATA.mkdir(parents=True, exist_ok=True)
        FILES_DIR.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass
    if DATA.exists():
        if not STATS_FILE.exists():
            save_json(STATS_FILE, {"hits": 0, "visitors": []})
        if not APPS_FILE.exists():
            save_apps([])
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    server.serve_forever()


if __name__ == "__main__":
    main()
