#!/usr/bin/env python3
"""FairDump API: hit counter + Telegram channel IPA ingest + apps listing."""
from __future__ import annotations

import fcntl
import hashlib
import hmac
import ipaddress
import json
import os
import plistlib
import re
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zipfile
import zlib
import urllib.error
import urllib.parse
import urllib.request
from contextvars import ContextVar
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

_APP_DIR = str(Path(__file__).resolve().parent)
if _APP_DIR not in sys.path:
    sys.path.insert(0, _APP_DIR)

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


def _download_job_id(path: str) -> str:
    match = re.fullmatch(r"/v1/web/decrypt/(job_[A-Za-z0-9]+)/download", str(path or "").strip())
    return match.group(1) if match else ""


def _web_jobs_index() -> dict[str, dict]:
    raw, error = _read_license_db()
    if raw is None or error:
        return {}
    jobs = raw.get("jobs") if isinstance(raw.get("jobs"), dict) else {}
    out: dict[str, dict] = {}
    for job_id, job in jobs.items():
        if not isinstance(job, dict):
            continue
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        key = str(job.get("id") or job_id or "").strip()
        if not re.fullmatch(r"job_[A-Za-z0-9]+", key):
            continue
        out[key] = {
            "jobId": key,
            "trackName": str(meta.get("trackName") or "").strip(),
            "versionString": str(meta.get("versionString") or "").strip(),
            "bundleId": str(meta.get("bundleId") or "").strip(),
            "adamId": str(meta.get("adamId") or "").strip(),
            "platform": str(meta.get("platform") or "").strip(),
            "status": str(job.get("status") or "").strip(),
        }
    return out


def _web_job_meta(job_id: str, index: dict[str, dict] | None = None) -> dict:
    key = str(job_id or "").strip()
    if not key:
        return {}
    table = index if isinstance(index, dict) else _web_jobs_index()
    row = table.get(key)
    return dict(row) if isinstance(row, dict) else {}


def _job_track_name(job_id: str) -> str:
    return str((_web_job_meta(job_id) or {}).get("trackName") or "").strip()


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
        platform = meta.get("platform") or _artifact_platform(artifact, file_name)
        platform = _library_platform({
            "platform": platform,
            "title": title,
            "name": file_name,
        })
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
            "trackId": int(str(meta.get("adamId") or "0") or 0) if str(meta.get("adamId") or "").isdigit() else 0,
            "platform": _download_platform(platform),
            "date": _iso_unix(job.get("updatedAt") or job.get("createdAt")),
            "source": "web",
        })
    return out


def _version_from_name(name: str) -> str:
    match = re.search(r"(?:^|[_\-vV])(\d+(?:\.\d+)+)", name or "")
    return match.group(1) if match else ""


def _caption_metadata_title(title: str) -> bool:
    raw = str(title or "").strip()
    low = raw.lower()
    return (
        low == "bundle id"
        or low.startswith("bundle id:")
        or low.startswith("version:")
        or low.startswith("build number:")
        or low.startswith("build id:")
        or low.startswith("patched:")
    )


def _display_title(title: str, name: str) -> str:
    if _caption_metadata_title(title):
        title = ""
    raw = (title or name or "App").strip()
    raw = re.sub(r"\.(ipa|tipa)$", "", raw, flags=re.I)
    raw = re.sub(r"\[(?:FairDump|FairDumpBot|ipaLore|iFetch_Bot|DELvEK\.BoT)\]$", "", raw, flags=re.I).strip(" _-")
    raw = re.sub(r"^uN(?=[A-Za-z])", "", raw)
    raw = re.sub(r"-decrypted$", "", raw, flags=re.I).strip(" _-")
    raw = re.sub(r"[_\- ]v?\d+(?:\.\d+)+(?:-decrypted)?$", "", raw, flags=re.I).strip(" _-")
    beta = re.sub(r"[\s_\-]+testflight(?:[\s_\-]+beta)?$", "", raw, flags=re.I).strip(" _-")
    if beta:
        raw = beta
    raw = raw.replace("_", " ").strip()
    if re.fullmatch(r"[A-Za-z0-9]+(?:\.[A-Za-z0-9]+)+", raw):
        raw = raw.split(".")[-1]
    return raw or "App"


def _row_platform(row: dict) -> str:
    raw = str(row.get("platform") or "").strip().lower()
    if raw in ("testflight", "tf"):
        return "testflight"
    if raw in ("appletv", "tv", "tvos", "appletvos"):
        return "appletv"
    if raw in ("visionos", "vision", "xros"):
        return "visionos"
    if raw in ("ipad", "ipados"):
        return "ipad"
    if raw in ("watchos", "watch"):
        return "watchos"
    return _library_platform(row)


def _title_version_key(row: dict) -> str:
    title = _display_title(str(row.get("title") or ""), str(row.get("name") or "")).lower()
    version = str(row.get("version") or _version_from_name(str(row.get("name") or ""))).lower()
    if not title:
        return ""
    return f"{title}|{version}|{_row_platform(row)}"


def _dedupe_key(row: dict) -> str:
    """One library listing per App Store / bundle identity and platform.

    Title+version alone lets channel posts and web decrypts of the same IPA
    show twice when captions differ. iOS and tvOS copies stay separate.
    Downloads of that IPA stay unrestricted; this only collapses public
    library / recent / trending rows.
    """
    plat = _row_platform(row)
    track = str(row.get("trackId") or row.get("adamId") or "").strip()
    if track.isdigit() and int(track) > 0:
        return f"id:{track}|{plat}"
    bundle = str(row.get("bundleId") or "").strip().lower()
    if bundle:
        return f"bundle:{bundle}|{plat}"
    tv = _title_version_key(row)
    return f"title:{tv}" if tv else f"title:app|{plat}"


def _dedupe_aliases(row: dict) -> list[str]:
    """Identity keys that should collapse to one library row."""
    keys = []
    primary = _dedupe_key(row)
    keys.append(primary)
    tv = _title_version_key(row)
    if tv:
        title_key = f"title:{tv}"
        if title_key not in keys:
            keys.append(title_key)
    return keys


ICON_CACHE = DATA / "icon-cache.json"
STORE_MISS_TTL_S = 6 * 3600
WEB_LOGIN_FILE = Path(os.environ.get("IPALORE_WEB_LOGIN") or (DATA / "web-login.json"))
AVATAR_DIR = Path(os.environ.get("IPALORE_AVATARS") or (DATA / "avatars"))
AVATAR_TTL_S = 24 * 3600
APPROVALS_FILE = Path(os.environ.get("IPALORE_APPROVALS") or (DATA / "decrypt-approvals.json"))
STAFF_FILE = Path(os.environ.get("IPALORE_STAFF") or (DATA / "staff.json"))
VERSION_SIZE_CACHE = Path(os.environ.get("IPALORE_VERSION_SIZES") or (DATA / "version-sizes.json"))
VERSION_ICON_DIR = Path(os.environ.get("IPALORE_VERSION_ICONS") or (DATA / "version-icons"))
WEB_LOGIN_SECRET = Path(os.environ.get("IPALORE_WEB_LOGIN_SECRET") or (DATA / "web-login-secret"))
LOGIN_TTL_S = 10 * 60
SESSION_TTL_S = 30 * 24 * 3600
LOGIN_CODE_RE = re.compile(r"^[a-f0-9]{32}$")
BOT_USERNAME = (os.environ.get("IPALORE_TELEGRAM_BOT") or "FairDumpBot").lstrip("@")


def _login_secret() -> bytes:
    try:
        if WEB_LOGIN_SECRET.exists():
            raw = WEB_LOGIN_SECRET.read_text().strip()
            if raw:
                return raw.encode()
        secret = secrets.token_hex(32)
        WEB_LOGIN_SECRET.parent.mkdir(parents=True, exist_ok=True)
        WEB_LOGIN_SECRET.write_text(secret)
        try:
            os.chmod(WEB_LOGIN_SECRET, 0o600)
        except OSError:
            pass
        return secret.encode()
    except OSError:
        return b"ipalore-web-login"


def _login_load() -> dict:
    data = load_json(WEB_LOGIN_FILE, {})
    if not isinstance(data, dict):
        data = {}
    data.setdefault("pending", {})
    data.setdefault("sessions", {})
    return data


def _login_save(data: dict) -> None:
    WEB_LOGIN_FILE.parent.mkdir(parents=True, exist_ok=True)
    save_json(WEB_LOGIN_FILE, data)


def _login_locked():
    WEB_LOGIN_FILE.parent.mkdir(parents=True, exist_ok=True)
    lock_path = WEB_LOGIN_FILE.with_suffix(".lock")
    handle = open(lock_path, "a+")
    fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
    return handle


def _prune_logins(data: dict, now: int) -> None:
    pending = data.get("pending") if isinstance(data.get("pending"), dict) else {}
    sessions = data.get("sessions") if isinstance(data.get("sessions"), dict) else {}
    data["pending"] = {
        code: row for code, row in pending.items()
        if isinstance(row, dict) and int(row.get("expires") or 0) > now
    }
    data["sessions"] = {
        sid: row for sid, row in sessions.items()
        if isinstance(row, dict) and int(row.get("expires") or 0) > now
    }


def start_web_login() -> dict:
    now = int(time.time())
    code = secrets.token_hex(16)
    handle = _login_locked()
    try:
        data = _login_load()
        _prune_logins(data, now)
        data["pending"][code] = {"created": now, "expires": now + LOGIN_TTL_S, "status": "pending"}
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    return {
        "code": code,
        "bot": BOT_USERNAME,
        "url": f"https://t.me/{BOT_USERNAME}?start=login_{code}",
        "expires": now + LOGIN_TTL_S,
    }


def confirm_web_login(code: str, user: dict) -> bool:
    code = str(code or "").strip().lower()
    if not LOGIN_CODE_RE.fullmatch(code):
        return False
    now = int(time.time())
    handle = _login_locked()
    try:
        data = _login_load()
        _prune_logins(data, now)
        row = data["pending"].get(code)
        if not isinstance(row, dict) or row.get("status") not in ("pending", "confirmed"):
            return False
        row["status"] = "confirmed"
        row["user"] = {
            "id": int(user.get("id") or 0),
            "username": str(user.get("username") or ""),
            "firstName": str(user.get("firstName") or user.get("first_name") or ""),
        }
        row["confirmedAt"] = now
        data["pending"][code] = row
        _login_save(data)
        return True
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _sign_session(session_id: str) -> str:
    return hmac.new(_login_secret(), session_id.encode(), hashlib.sha256).hexdigest()


def _session_cookie(session_id: str) -> str:
    token = f"{session_id}.{_sign_session(session_id)}"
    return (
        f"ipalore_session={token}; Path=/; Max-Age={SESSION_TTL_S}; "
        "HttpOnly; Secure; SameSite=Lax"
    )


def _clear_session_cookie() -> str:
    return "ipalore_session=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax"


def _cookie_session_id(handler: BaseHTTPRequestHandler) -> str:
    raw = handler.headers.get("Cookie") or ""
    for part in raw.split(";"):
        name, _, value = part.strip().partition("=")
        if name != "ipalore_session" or "." not in value:
            continue
        session_id, _, sig = value.partition(".")
        if session_id and hmac.compare_digest(sig, _sign_session(session_id)):
            return session_id
    return ""


_MEMBER_CACHE: dict[int, tuple[float, bool]] = {}
SITE_JOIN_URL = (os.environ.get("STORE_BOT_JOIN_URL") or "https://t.me/+e3BiOpG8QEw5MTEx").strip()


def site_join_channel() -> str:
    return (
        str(CHANNEL_ID or "").strip()
        or (os.environ.get("STORE_BOT_JOIN_CHANNEL") or "").strip()
        or (os.environ.get("STORE_BOT_TG_CHANNEL") or "").strip()
        or "-1004317220426"
    )


def user_in_site_channel(user_id: int) -> bool:
    """Website access requires the Telegram account to be in the channel."""
    try:
        user_id = int(user_id or 0)
    except (TypeError, ValueError):
        return False
    if user_id <= 0:
        return False
    if not BOT_TOKEN:
        return True
    now = time.time()
    cached = _MEMBER_CACHE.get(user_id)
    if cached and now - cached[0] < 45:
        return cached[1]
    ok = False
    try:
        payload = tg_api(
            "getChatMember",
            {"chat_id": site_join_channel(), "user_id": user_id},
            timeout=8,
        )
        result = payload.get("result") if isinstance(payload, dict) else {}
        status = str((result or {}).get("status") or "")
        ok = status in ("creator", "administrator", "member") or (
            status == "restricted" and bool((result or {}).get("is_member"))
        )
    except Exception:
        ok = False
    _MEMBER_CACHE[user_id] = (now, ok)
    return ok


def poll_web_login(code: str) -> tuple:
    code = str(code or "").strip().lower()
    if not LOGIN_CODE_RE.fullmatch(code):
        return 400, {"error": "bad_code"}, None
    now = int(time.time())
    handle = _login_locked()
    try:
        data = _login_load()
        _prune_logins(data, now)
        row = data["pending"].get(code)
        if not isinstance(row, dict):
            _login_save(data)
            return 404, {"error": "expired"}, None
        if row.get("status") != "confirmed":
            _login_save(data)
            return 200, {"status": "pending"}, None
        user = row.get("user") if isinstance(row.get("user"), dict) else {}
        if not user_in_site_channel(int(user.get("id") or 0)):
            _login_save(data)
            return 200, {
                "status": "need_channel",
                "joinUrl": SITE_JOIN_URL,
                "error": "Join the channel, then return here.",
            }, None
        session_id = secrets.token_hex(16)
        data["sessions"][session_id] = {"user": user, "expires": now + SESSION_TTL_S}
        data["pending"].pop(code, None)
        _login_save(data)
        return 200, {"status": "ok", "user": user}, _session_cookie(session_id)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def avatar_file(user_id: int) -> Path:
    return AVATAR_DIR / f"{int(user_id)}.jpg"


def _largest_profile_photo(payload: dict) -> str:
    result = payload.get("result") if isinstance(payload, dict) else None
    photos = result.get("photos") if isinstance(result, dict) else None
    if not isinstance(photos, list) or not photos or not isinstance(photos[0], list):
        return ""
    best = ""
    best_width = -1
    for item in photos[0]:
        if not isinstance(item, dict):
            continue
        file_id = str(item.get("file_id") or "")
        try:
            width = int(item.get("width") or 0)
        except (TypeError, ValueError):
            width = 0
        if file_id and width >= best_width:
            best = file_id
            best_width = width
    return best


def ensure_user_avatar(user: dict) -> str:
    try:
        user_id = int(user.get("id") or 0)
    except (TypeError, ValueError):
        return ""
    if user_id <= 0 or not BOT_TOKEN:
        return ""
    dest = avatar_file(user_id)
    try:
        fresh = dest.is_file() and dest.stat().st_size > 32 and (time.time() - dest.stat().st_mtime) < AVATAR_TTL_S
    except OSError:
        fresh = False
    if not fresh:
        try:
            photos = tg_api("getUserProfilePhotos", {"user_id": user_id, "limit": 1}, timeout=8)
            file_id = _largest_profile_photo(photos if isinstance(photos, dict) else {})
            if file_id:
                meta = tg_api("getFile", {"file_id": file_id}, timeout=8)
                file_path = str(((meta or {}).get("result") or {}).get("file_path") or "")
                if file_path and ".." not in file_path and not file_path.startswith("/"):
                    url = f"https://api.telegram.org/file/bot{BOT_TOKEN}/{file_path}"
                    with urllib.request.urlopen(url, timeout=12) as resp:
                        data = resp.read(2_000_000)
                    if data:
                        AVATAR_DIR.mkdir(parents=True, exist_ok=True)
                        tmp = dest.with_suffix(".tmp")
                        tmp.write_bytes(data)
                        tmp.replace(dest)
        except (urllib.error.URLError, TimeoutError, OSError, KeyError, TypeError, ValueError, json.JSONDecodeError):
            pass
    try:
        if dest.is_file() and dest.stat().st_size > 32:
            return "/api/account/avatar?v=" + str(int(dest.stat().st_mtime))
    except OSError:
        return ""
    return ""


def public_web_user(user: dict) -> dict:
    row = {
        "id": int(user.get("id") or 0),
        "username": str(user.get("username") or ""),
        "firstName": str(user.get("firstName") or ""),
    }
    photo = ensure_user_avatar(user)
    if photo:
        row["photo"] = photo
    return row


def current_web_user(handler: BaseHTTPRequestHandler) -> dict:
    session_id = _cookie_session_id(handler)
    if not session_id:
        return {}
    now = int(time.time())
    handle = _login_locked()
    try:
        data = _login_load()
        _prune_logins(data, now)
        row = data["sessions"].get(session_id)
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    if not isinstance(row, dict):
        return {}
    user = row.get("user")
    if not isinstance(user, dict):
        return {}
    if not user_in_site_channel(int(user.get("id") or 0)):
        return {}
    return user


def logout_web_user(handler: BaseHTTPRequestHandler) -> None:
    session_id = _cookie_session_id(handler)
    if not session_id:
        return
    handle = _login_locked()
    try:
        data = _login_load()
        data.get("sessions", {}).pop(session_id, None)
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _account_key(user: dict) -> str:
    return str(int(user.get("id") or 0))


def _blank_account(user: dict) -> dict:
    username = str(user.get("username") or "").strip()
    return {
        "user": {
            "id": int(user.get("id") or 0),
            "username": username,
            "firstName": str(user.get("firstName") or ""),
        },
        "loginId": username or ("tg" + _account_key(user)),
        "password": "",
        "requests": [],
        "library": [],
        "libraryToken": "",
        "freeDecryptsUsed": 0,
        "freeDecryptAts": [],
    }


def _account_for(data: dict, user: dict) -> dict:
    accounts = data.setdefault("accounts", {})
    key = _account_key(user)
    row = accounts.get(key)
    if not isinstance(row, dict):
        row = _blank_account(user)
        accounts[key] = row
    row.setdefault("requests", [])
    row.setdefault("library", [])
    row.setdefault("libraryToken", "")
    row.setdefault("freeDecryptsUsed", 0)
    row.setdefault("freeDecryptAts", [])
    row.setdefault("loginId", str(user.get("username") or "") or ("tg" + key))
    row["user"] = {
        "id": int(user.get("id") or 0),
        "username": str(user.get("username") or ""),
        "firstName": str(user.get("firstName") or ""),
    }
    return row


def _hash_password(password: str, salt: str | None = None) -> str:
    salt = salt or secrets.token_hex(8)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt.encode(), 120000).hex()
    return salt + "$" + digest


def _password_ok(stored: str, password: str) -> bool:
    if not stored or "$" not in stored or not password:
        return False
    salt, _, digest = stored.partition("$")
    check = hashlib.pbkdf2_hmac("sha256", password.encode(), salt.encode(), 120000).hex()
    return hmac.compare_digest(digest, check)


def _decrypt_jobs() -> dict:
    try:
        db = json.loads(LICENSE_DB.read_text())
    except (OSError, json.JSONDecodeError):
        return {}
    jobs = db.get("jobs") if isinstance(db, dict) else None
    return jobs if isinstance(jobs, dict) else {}


def _request_ready(item: dict, jobs: dict) -> bool:
    job_id = str(item.get("jobId") or "")
    if not re.fullmatch(r"job_[A-Za-z0-9]+", job_id):
        return False
    job = jobs.get(job_id)
    if not isinstance(job, dict):
        return False
    meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
    ready = str(job.get("status") or "") == "completed" or bool(meta.get("artifactReady"))
    if not ready:
        return False
    try:
        return (ARTIFACTS_DIR / f"{job_id}.ipa").stat().st_size >= 64
    except OSError:
        return False


def _request_job_status(item: dict, jobs: dict) -> str:
    job_id = str(item.get("jobId") or "")
    job = jobs.get(job_id) if job_id else None
    if not isinstance(job, dict):
        return ""
    return str(job.get("status") or "")


def _request_can_retry(item: dict, jobs: dict) -> bool:
    if _request_ready(item, jobs):
        return False
    status = str(item.get("status") or "")
    if status in ("waiting", "denied"):
        return False
    if not (item.get("versionId") or item.get("versionString")):
        return False
    if not (item.get("adamId") or item.get("query") or item.get("trackName")):
        return False
    job_status = _request_job_status(item, jobs)
    if not job_status:
        return True
    return job_status in ("failed", "cancelled", "completed")


def account_snapshot(user: dict) -> dict:
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        _login_save(data)
        jobs = _decrypt_jobs()
        requests = []
        for item in list(row.get("requests") or [])[:40]:
            if not isinstance(item, dict):
                continue
            copy = dict(item)
            copy["ready"] = bool(copy.get("file")) or _request_ready(copy, jobs)
            copy["jobStatus"] = _request_job_status(copy, jobs)
            copy["canRetry"] = _request_can_retry(copy, jobs)
            requests.append(copy)
        return {
            "user": row["user"],
            "loginId": row.get("loginId") or "",
            "hasPassword": bool(row.get("password")),
            "requests": requests,
            "library": list(row.get("library") or []),
            "libraryToken": row.get("libraryToken") or "",
        }
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


FREE_DECRYPTS = 15
FREE_DECRYPT_BYTES = 4 * 1024 * 1024 * 1024
FREE_DECRYPT_WINDOW_S = 24 * 3600
# Same Telegram operator the store bot treats as admin.
DEFAULT_ADMIN_CHAT_IDS = frozenset({8488643900})
LICENSE_ENV = Path("/opt/unl-license-api/.env")
DECRYPT_API = os.environ.get("UNL_API_BASE") or "http://127.0.0.1:3010"
_DECRYPT_REQUESTER: ContextVar[dict | None] = ContextVar("decrypt_requester", default=None)


def admin_chat_ids() -> set[int]:
    out = set(DEFAULT_ADMIN_CHAT_IDS)
    raw = (os.environ.get("STORE_BOT_ADMIN_CHATS") or "").strip()
    for part in raw.replace(";", ",").split(","):
        part = part.strip()
        if not part:
            continue
        try:
            out.add(int(part))
        except ValueError:
            continue
    return out


def is_site_admin(user: dict | None) -> bool:
    if not isinstance(user, dict):
        return False
    try:
        chat_id = int(user.get("id") or 0)
    except (TypeError, ValueError):
        return False
    return chat_id in admin_chat_ids()


def staff_chat_ids() -> set[int]:
    data = load_json(STAFF_FILE, {})
    rows = data.get("ids") if isinstance(data, dict) else []
    out: set[int] = set()
    if isinstance(rows, list):
        for item in rows:
            try:
                out.add(int(item))
            except (TypeError, ValueError):
                continue
    raw = (os.environ.get("STORE_BOT_STAFF_CHATS") or "").strip()
    for part in raw.replace(";", ",").split(","):
        part = part.strip()
        if not part:
            continue
        try:
            out.add(int(part))
        except ValueError:
            continue
    return out


def is_site_staff(user: dict | None) -> bool:
    if is_site_admin(user):
        return True
    if not isinstance(user, dict):
        return False
    try:
        chat_id = int(user.get("id") or 0)
    except (TypeError, ValueError):
        return False
    return chat_id in staff_chat_ids()


def list_staff() -> list[int]:
    return sorted(staff_chat_ids())


def save_staff(ids: list) -> list[int]:
    clean = []
    seen = set()
    for item in ids:
        try:
            chat_id = int(item)
        except (TypeError, ValueError):
            continue
        if chat_id <= 0 or chat_id in seen or chat_id in admin_chat_ids():
            continue
        seen.add(chat_id)
        clean.append(chat_id)
    save_json(STAFF_FILE, {"ids": clean})
    return list_staff()


def _window_start() -> int:
    return int(time.time()) - FREE_DECRYPT_WINDOW_S


def _decrypt_ats(row: dict) -> list[int]:
    cutoff = _window_start()
    out = []
    for stamp in row.get("freeDecryptAts") or []:
        try:
            value = int(stamp)
        except (TypeError, ValueError):
            continue
        if value >= cutoff:
            out.append(value)
    return out


def _request_bytes(item: dict) -> int:
    try:
        stored = int(item.get("size") or 0)
    except (TypeError, ValueError):
        stored = 0
    if stored > 0:
        return stored
    job_id = str(item.get("jobId") or "")
    if not re.fullmatch(r"job_[A-Za-z0-9]+", job_id):
        return 0
    try:
        return max(0, (ARTIFACTS_DIR / f"{job_id}.ipa").stat().st_size)
    except OSError:
        return 0


def _bytes_used(row: dict) -> int:
    cutoff = _window_start()
    total = 0
    for item in row.get("requests") or []:
        if not isinstance(item, dict):
            continue
        try:
            at = int(item.get("at") or 0)
        except (TypeError, ValueError):
            continue
        if at < cutoff:
            continue
        if str(item.get("status") or "") in ("denied", "cancelled", "failed"):
            continue
        total += _request_bytes(item)
    return total


def free_decrypts_left(user: dict) -> int:
    if is_site_staff(user):
        return FREE_DECRYPTS
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        used = len(_decrypt_ats(row))
        _login_save(data)
        return max(0, FREE_DECRYPTS - used)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def free_bytes_left(user: dict) -> int:
    if is_site_staff(user):
        return FREE_DECRYPT_BYTES
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        used = _bytes_used(row)
        _login_save(data)
        return max(0, FREE_DECRYPT_BYTES - used)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def decrypt_quota_block(user: dict, extra_bytes: int = 0) -> str:
    """Empty when this user can start another decrypt."""
    if is_site_staff(user):
        return ""
    if free_decrypts_left(user) <= 0:
        return "No free decrypts left."
    left = free_bytes_left(user)
    if left <= 0 or (extra_bytes > 0 and extra_bytes > left):
        return "4 GB decrypt limit reached for 24 hours."
    return ""


def bot_capacity() -> dict:
    try:
        with urllib.request.urlopen(DECRYPT_API.rstrip("/") + "/v1/worker/online", timeout=4) as resp:
            data = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return {"available": False, "armed": 0, "idle": 0, "busy": 0}
    armed = int(data.get("armed") or 0)
    return {
        "available": armed > 0,
        "armed": armed,
        "idle": int(data.get("idle") or 0),
        "busy": int(data.get("busy") or 0),
    }


def request_status(user: dict) -> dict:
    bot = bot_capacity()
    admin = is_site_staff(user)
    left = free_decrypts_left(user)
    return {
        "freeDecrypts": FREE_DECRYPTS,
        "freeDecryptsLeft": left,
        "freeBytes": FREE_DECRYPT_BYTES,
        "freeBytesLeft": free_bytes_left(user),
        "windowHours": 24,
        "unlimited": admin,
        "staff": admin,
        "founder": is_site_admin(user),
        "botAvailable": bool(bot.get("available")),
        "botIdle": int(bot.get("idle") or 0),
        "botBusy": int(bot.get("busy") or 0),
    }


def _owner_worker_code() -> str:
    direct = canonical_license_code(os.environ.get("UNL_OWNER_WORKER_CODE") or "")
    if direct:
        return direct
    try:
        for line in LICENSE_ENV.read_text().splitlines():
            if line.startswith("UNL_OWNER_WORKER_CODE="):
                return canonical_license_code(line.split("=", 1)[1].strip().strip('"'))
    except OSError:
        return ""
    return ""


_TESTFLIGHT_RE = re.compile(r"(?:https?://)?testflight\.apple\.com/join/[A-Za-z0-9]+", re.I)
_BUNDLE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]+\.[A-Za-z0-9][A-Za-z0-9.-]+$")
_PLATFORM_VERSION_CACHE: dict = {}
_PLATFORM_VERSION_LOCK = threading.Lock()


def _download_platform(value) -> str:
    raw = str(value or "iphone").strip().lower()
    if raw in ("appletv", "tv", "tvos", "appletvos"):
        return "appletv"
    if raw in ("visionos", "vision", "xros"):
        return "visionos"
    if raw in ("ipad", "ipados"):
        return "ipad"
    if raw in ("watchos", "watch"):
        return "watchos"
    return "iphone"


def _platform_label(platform: str) -> str:
    plat = _download_platform(platform)
    if plat == "appletv":
        return "tvOS"
    if plat == "visionos":
        return "visionOS"
    if plat == "ipad":
        return "iPadOS"
    if plat == "watchos":
        return "watchOS"
    return "iOS"


_ARTIFACT_PLATFORM_CACHE: dict = {}
_LIBRARY_IPA_CACHE: dict = {}


def _library_ipa_path(row: dict) -> Path | None:
    raw = str(row.get("file") or "").strip()
    if raw.startswith("/files/"):
        return ROOT / raw.lstrip("/")
    job_id = _download_job_id(raw)
    if job_id:
        return ARTIFACTS_DIR / f"{job_id}.ipa"
    return None


def _platform_from_ipa_info(info: dict) -> str:
    declared = str(info.get("DTPlatformName") or "").strip().lower()
    family = info.get("UIDeviceFamily") if isinstance(info.get("UIDeviceFamily"), list) else []
    if declared == "appletvos" or family == [3]:
        return "appletv"
    if declared in ("xros", "visionos") or 7 in family:
        return "visionos"
    if declared == "watchos" or family == [4]:
        return "watchos"
    if family == [2]:
        return "ipad"
    return "iphone"


def _library_ipa_info(row: dict) -> dict:
    """Bundle, version, and platform from a stored IPA."""
    path = _library_ipa_path(row)
    if path is None:
        return {}
    try:
        stat = path.stat()
    except OSError:
        return {}
    key = (str(path), stat.st_mtime_ns, stat.st_size)
    cached = _LIBRARY_IPA_CACHE.get(key)
    if isinstance(cached, dict):
        return cached
    info: dict = {}
    try:
        with zipfile.ZipFile(path) as archive:
            names = [
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2
            ]
            plist = plistlib.loads(archive.read(names[0])) if names else {}
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, KeyError, IndexError):
        plist = {}
    if isinstance(plist, dict) and plist:
        info = {
            "bundleId": str(plist.get("CFBundleIdentifier") or "").strip(),
            "version": str(plist.get("CFBundleShortVersionString") or "").strip(),
            "platform": _platform_from_ipa_info(plist),
        }
    _LIBRARY_IPA_CACHE[key] = info
    return info


def _bundle_from_library_ipa(row: dict) -> str:
    """Read the bundle id from a library IPA when the listing never stored one."""
    return str(_library_ipa_info(row).get("bundleId") or "")


_TESTFLIGHT_JOB_CACHE: dict = {"at": 0.0, "rows": []}


def _testflight_jobs() -> list:
    now = time.time()
    if now - float(_TESTFLIGHT_JOB_CACHE.get("at") or 0) < 30:
        return list(_TESTFLIGHT_JOB_CACHE.get("rows") or [])
    rows = []
    try:
        db = json.loads(LICENSE_DB.read_text())
    except (OSError, json.JSONDecodeError):
        db = {}
    jobs = db.get("jobs") if isinstance(db, dict) else None
    if isinstance(jobs, dict):
        for job in jobs.values():
            if not isinstance(job, dict) or job.get("status") != "completed":
                continue
            meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
            if str(meta.get("decryptVia") or "").strip().lower() != "testflight":
                continue
            job_id = str(job.get("id") or "").strip()
            bundle = str(meta.get("bundleId") or "").strip().lower()
            if not bundle and job_id:
                bundle = str(_library_ipa_info({"file": f"/v1/web/decrypt/{job_id}/download"}).get("bundleId") or "").strip().lower()
            try:
                size = int(meta.get("fileSize") or meta.get("fileBytes") or 0)
            except (TypeError, ValueError):
                size = 0
            if size <= 0 and job_id:
                try:
                    size = (ARTIFACTS_DIR / f"{job_id}.ipa").stat().st_size
                except OSError:
                    size = 0
            if bundle and size > 0:
                rows.append((bundle, size))
    _TESTFLIGHT_JOB_CACHE["at"] = now
    _TESTFLIGHT_JOB_CACHE["rows"] = rows
    return list(rows)


def _testflight_job_matches(bundle: str, size: int) -> bool:
    bundle = str(bundle or "").strip().lower()
    if not bundle or size <= 0:
        return False
    return (bundle, size) in set(_testflight_jobs())


def _row_names_testflight_beta(row: dict) -> bool:
    bundle = str(row.get("bundleId") or "").strip().lower()
    title = _display_title(str(row.get("title") or ""), str(row.get("name") or "")).lower()
    if bundle == "com.apple.testflight" or title == "testflight":
        return False
    text = f"{row.get('title') or ''} {row.get('name') or ''} {row.get('version') or ''}"
    if re.search(r"testflight", text, re.I):
        return True
    try:
        size = int(row.get("size") or 0)
    except (TypeError, ValueError):
        size = 0
    return _testflight_job_matches(bundle, size)


def _prepare_library_row(row: dict) -> dict:
    """Fill identity from the IPA and keep a TestFlight beta off the store version name."""
    info = _library_ipa_info(row)
    bundle = str(row.get("bundleId") or "").strip()
    ipa_bundle = str(info.get("bundleId") or "").strip()
    if ipa_bundle and (not bundle or bundle.lower() == "com.apple.testflight"):
        row["bundleId"] = ipa_bundle
        if ipa_bundle.lower() != "com.apple.testflight" and str(row.get("trackId") or "") == "899247664":
            row["trackId"] = 0
    named = str(row.get("version") or "").strip() or _version_from_name(str(row.get("name") or ""))
    ipa_version = str(info.get("version") or "").strip()
    if _row_names_testflight_beta(row):
        row["version"] = "TestFlight beta"
    elif ipa_version and named and ipa_version != named:
        row["version"] = ipa_version
    else:
        row["version"] = named
    row["title"] = _display_title(str(row.get("title") or ""), str(row.get("name") or ""))
    ipa_platform = str(info.get("platform") or "").strip()
    if ipa_platform:
        row["platform"] = ipa_platform
    else:
        row["platform"] = _library_platform(row)
    if str(row.get("version") or "") == "TestFlight beta":
        row["testflight"] = True
    row.setdefault("icon", "")
    row.setdefault("bundleId", "")
    return row


def _artifact_platform(path: Path, name: str = "") -> str:
    named = _platform_from_name(name)
    if named != "iphone":
        return named
    key = str(path)
    cached = _ARTIFACT_PLATFORM_CACHE.get(key)
    if cached:
        return cached
    platform = "iphone"
    try:
        with zipfile.ZipFile(path) as archive:
            infos = [
                item for item in archive.namelist()
                if item.startswith("Payload/") and item.endswith(".app/Info.plist") and item.count("/") == 2
            ]
            info = plistlib.loads(archive.read(infos[0])) if infos else {}
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, KeyError, IndexError):
        info = {}
    if isinstance(info, dict):
        declared = str(info.get("DTPlatformName") or "").strip().lower()
        family = info.get("UIDeviceFamily") if isinstance(info.get("UIDeviceFamily"), list) else []
        if declared == "appletvos" or family == [3]:
            platform = "appletv"
        elif declared in ("xros", "visionos") or 7 in family:
            platform = "visionos"
        elif declared == "watchos" or family == [4]:
            platform = "watchos"
        elif family == [2]:
            platform = "ipad"
    _ARTIFACT_PLATFORM_CACHE[key] = platform
    return platform


def _library_platform(row: dict) -> str:
    raw = str(row.get("platform") or "").strip().lower()
    if raw in ("testflight", "tf"):
        return "testflight"
    stored = _download_platform(row.get("platform") or "")
    if stored != "iphone":
        return stored
    named = _platform_from_name(f"{row.get('title') or ''} {row.get('name') or ''}")
    # A TestFlight filename still belongs to the IPA's device platform.
    if named == "testflight":
        return "iphone"
    return named


def _platform_from_name(name: str) -> str:
    text = str(name or "")
    if "(tvOS)" in text or "tvOS" in text:
        return "appletv"
    if "(visionOS)" in text or "visionOS" in text:
        return "visionos"
    if "(iPadOS)" in text or "iPadOS" in text:
        return "ipad"
    if "(watchOS)" in text or "watchOS" in text:
        return "watchos"
    if re.search(r"testflight", text, re.I):
        return "testflight"
    return "iphone"


def _adam_id_from_query(query: str) -> str:
    match = re.search(r"/id(\d{5,})", query) or re.fullmatch(r"\d{6,}", query.strip())
    if match:
        return match.group(1) if match.lastindex else match.group(0)
    return ""


def _adam_from_testflight(url: str) -> str:
    match = _TESTFLIGHT_RE.search(str(url or ""))
    if not match:
        return ""
    url = match.group(0)
    if not url.lower().startswith("http"):
        url = "https://" + url
    try:
        req = urllib.request.Request(
            url,
            headers={"User-Agent": "Mozilla/5.0", "Accept": "text/html"},
        )
        with urllib.request.urlopen(req, timeout=20) as resp:
            html = resp.read().decode("utf-8", errors="replace")
    except (urllib.error.URLError, TimeoutError, OSError):
        return ""
    for match in re.finditer(r"(?:/id|adamId(?:\"|')?\s*[:=]\s*(?:\"|')?)(\d{5,})", html):
        adam = match.group(1)
        if adam != "899247664":
            return adam
    title = ""
    meta = re.search(r'property="og:title"\s+content="([^"]+)"', html, re.I)
    if not meta:
        meta = re.search(r"<title>([^<]+)</title>", html, re.I)
    if meta:
        title = meta.group(1)
    title = re.sub(r"\s*[-|]\s*TestFlight.*$", "", title, flags=re.I).strip()
    title = re.sub(r"^Join the\s+", "", title, flags=re.I).strip()
    title = re.sub(r"\s+beta$", "", title, flags=re.I).strip()
    if not title:
        return ""
    try:
        query = (
            "https://itunes.apple.com/search?country=us&entity=software&limit=8&term="
            + urllib.parse.quote(title)
        )
        with urllib.request.urlopen(query, timeout=12) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError):
        return ""
    want = title.lower()
    fallback = ""
    for item in payload.get("results") or []:
        if not isinstance(item, dict):
            continue
        adam = str(item.get("trackId") or "").strip()
        name = str(item.get("trackName") or "").strip()
        bundle = str(item.get("bundleId") or "").strip().lower()
        if not adam or adam == "899247664" or bundle == "com.apple.testflight":
            continue
        if name.lower() == want:
            return adam
        if not fallback and want in name.lower():
            fallback = adam
    return fallback


def _ipatool_versions(adam_id: str, platform: str) -> list:
    """tvOS and visionOS history is listed by the license API, which can read the Store account."""
    key = (str(adam_id), platform)
    now = time.time()
    with _PLATFORM_VERSION_LOCK:
        cached = _PLATFORM_VERSION_CACHE.get(key)
        if cached and now - cached[0] < 15 * 60:
            return list(cached[1])
    url = (
        DECRYPT_API.rstrip("/")
        + "/v1/store/versions?id="
        + urllib.parse.quote(adam_id)
        + "&platform="
        + urllib.parse.quote(platform)
    )
    try:
        with urllib.request.urlopen(url, timeout=12) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return []
    rows = payload.get("versions") if isinstance(payload, dict) else None
    rows = rows if isinstance(rows, list) else []
    if rows:
        with _PLATFORM_VERSION_LOCK:
            _PLATFORM_VERSION_CACHE[key] = (time.time(), list(rows))
    return rows


def _query_matches_app(query: str, result: dict) -> bool:
    words = [word for word in re.findall(r"[a-z0-9]+", query.lower()) if len(word) > 1]
    if not words:
        return False
    blob = " ".join([
        str(result.get("trackName") or ""),
        str(result.get("artistName") or ""),
        str(result.get("bundleId") or ""),
    ]).lower()
    return all(word in blob for word in words)


def _delisted_result(meta: dict) -> dict:
    if not meta:
        return {}
    return {
        "trackId": meta.get("trackId"),
        "trackName": meta.get("trackName") or str(meta.get("trackId") or ""),
        "bundleId": meta.get("bundleId") or "",
        "version": meta.get("version") or "",
        "artworkUrl512": meta.get("artworkUrl") or "",
        "artworkUrl100": meta.get("artworkUrl") or "",
        "price": 0,
    }


def resolve_request_app(query: str, platform: str = "iphone") -> dict:
    import delisted_apps

    platform = _download_platform(platform)
    tf_match = _TESTFLIGHT_RE.search(query)
    if tf_match:
        invite = tf_match.group(0)
        if not invite.lower().startswith("http"):
            invite = "https://" + invite
        name = "TestFlight beta"
        try:
            req = urllib.request.Request(invite, headers={"User-Agent": "Mozilla/5.0", "Accept": "text/html"})
            with urllib.request.urlopen(req, timeout=20) as resp:
                html = resp.read().decode("utf-8", errors="replace")
            title = ""
            meta = re.search(r'property="og:title"\s+content="([^"]+)"', html, re.I)
            if not meta:
                meta = re.search(r"<title>([^<]+)</title>", html, re.I)
            if meta:
                title = meta.group(1)
            title = re.sub(r"\s*[-|]\s*TestFlight.*$", "", title, flags=re.I).strip()
            title = re.sub(r"^Join the\s+", "", title, flags=re.I).strip()
            title = re.sub(r"\s+beta$", "", title, flags=re.I).strip()
            if title:
                name = title
        except (urllib.error.URLError, TimeoutError, OSError):
            pass
        code = re.search(r"join/([A-Za-z0-9]+)", invite, re.I)
        return {
            "adamId": code.group(1) if code else "testflight",
            "bundleId": "",
            "trackName": name,
            "artworkUrl": "",
            "platform": platform,
            "testflightInvite": invite,
            "versions": [{
                "versionString": "TestFlight beta",
                "versionId": "testflight",
                "releaseDate": "",
                "isCurrent": True,
            }],
        }
    adam_id = _adam_id_from_query(query)
    resolved = bool(adam_id)
    delisted_hit = False
    if adam_id:
        result = _itunes_result_by_id(adam_id)
        if not result:
            result = _delisted_result(delisted_apps.metadata_for_adam(adam_id))
            delisted_hit = bool(result)
    elif _BUNDLE_RE.match(query.strip()):
        result = _itunes_result(query.strip(), "")
        if not result:
            adam_id = delisted_apps.adam_for_bundle(query.strip())
            result = _delisted_result(delisted_apps.metadata_for_adam(adam_id)) if adam_id else {}
        resolved = True
    else:
        term = query
        if "apps.apple.com" in query or "testflight.apple.com" in query:
            raise ValueError("Paste an App Store link, TestFlight link, app ID, Bundle ID, or app name.")
        delisted_hits = delisted_apps.directory_matches(term)
        exact = [
            row for row in delisted_hits
            if delisted_apps.normalize(str(row.get("name") or "")) == delisted_apps.normalize(term)
        ]
        if exact:
            adam_id = str(exact[0].get("id") or "")
            result = _delisted_result(delisted_apps.metadata_for_adam(adam_id))
            resolved = bool(result)
        else:
            result = _itunes_result("", term)
            if not result:
                hits = delisted_apps.search_delisted(term)
                result = _delisted_result(hits[0]) if hits else {}
                resolved = bool(result)
    if not result:
        raise ValueError("That app was not found on the App Store.")
    if not resolved and not _query_matches_app(query, result):
        raise ValueError("That app was not found on the App Store.")
    price = result.get("price")
    try:
        paid = float(price) > 0
    except (TypeError, ValueError):
        paid = False
    if paid:
        raise ValueError("Paid apps are not supported.")
    track_id = str(result.get("trackId") or adam_id or "").strip()
    versions = _store_versions(track_id, platform)
    if not versions and delisted_hit and platform == "iphone":
        # No public history. The Store download can still fetch the current build
        # when this account already owns the delisted app.
        versions = [{"versionString": "Latest", "versionId": "latest", "isCurrent": True}]
    # TestFlight invites for Apple TV betas have no iOS history.
    if not versions and platform == "iphone" and _TESTFLIGHT_RE.search(query):
        tv_versions = _store_versions(track_id, "appletv")
        if tv_versions:
            platform = "appletv"
            versions = tv_versions
    if not versions:
        label = _platform_label(platform)
        raise ValueError(f"No {label} version is available for that app.")
    return {
        "adamId": track_id,
        "bundleId": str(result.get("bundleId") or ""),
        "trackName": str(result.get("trackName") or query),
        "artworkUrl": str(result.get("artworkUrl512") or result.get("artworkUrl100") or ""),
        "platform": platform,
        "versions": [
            {
                "versionString": str(row.get("versionString") or ""),
                "versionId": str(row.get("versionId") or ""),
                "releaseDate": str(row.get("releaseDate") or ""),
                "isCurrent": bool(row.get("isCurrent")) or index == 0 and platform != "iphone",
            }
            for index, row in enumerate(versions)
            if isinstance(row, dict) and row.get("versionId")
        ],
    }


def lookup_request_app(user: dict | None, query: str, platform: str = "iphone", guest_id: str = "", ip: str = "") -> tuple:
    query = str(query or "").strip()
    platform = _download_platform(platform)
    if not query:
        return 400, {"error": "Paste an App Store URL or app name."}
    try:
        app = resolve_request_app(query, platform)
    except ValueError as exc:
        return 400, {"error": str(exc)}
    return 200, {
        "ok": True,
        "app": {
            "adamId": app["adamId"],
            "trackName": app["trackName"],
            "artworkUrl": app["artworkUrl"],
            "bundleId": app["bundleId"],
        },
        "versions": app["versions"],
        "platform": app.get("platform") or platform,
        "freeDecrypts": FREE_DECRYPTS if user and user.get("id") else GUEST_DECRYPTS,
        "freeDecryptsLeft": free_decrypts_left(user) if user and user.get("id") else guest_decrypts_left(guest_id, ip),
        "unlimited": bool(user and user.get("id") and is_site_staff(user)),
        "staff": bool(user and user.get("id") and is_site_staff(user)),
        "guest": not bool(user and user.get("id")),
        "botAvailable": bool(bot_capacity().get("available")),
    }


def _itunes_result_by_id(adam_id: str, entity: str = "software") -> dict:
    query = (
        "https://itunes.apple.com/lookup?country=us&id="
        + urllib.parse.quote(adam_id)
        + "&entity="
        + urllib.parse.quote(entity or "software")
    )
    try:
        with urllib.request.urlopen(query, timeout=6) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return {}
    results = payload.get("results") if isinstance(payload, dict) else None
    if not isinstance(results, list) or not results or not isinstance(results[0], dict):
        return {}
    return results[0]


def _store_versions(adam_id: str, platform: str = "iphone") -> list:
    platform = _download_platform(platform)
    if platform not in ("iphone",):
        return _ipatool_versions(adam_id, platform)
    key = (str(adam_id), "iphone")
    now = time.time()
    with _PLATFORM_VERSION_LOCK:
        cached = _PLATFORM_VERSION_CACHE.get(key)
        if cached and now - cached[0] < 15 * 60:
            return list(cached[1])
    url = DECRYPT_API.rstrip("/") + "/v1/store/versions?id=" + urllib.parse.quote(adam_id)
    try:
        with urllib.request.urlopen(url, timeout=12) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return []
    rows = payload.get("versions") if isinstance(payload, dict) else None
    rows = rows if isinstance(rows, list) else []
    if rows:
        with _PLATFORM_VERSION_LOCK:
            _PLATFORM_VERSION_CACHE[key] = (time.time(), list(rows))
    return rows


def set_decrypt_requester(handler: BaseHTTPRequestHandler, user: dict | None = None, *, username: str = "") -> None:
    user = user or {}
    _DECRYPT_REQUESTER.set({
        "ip": handler._client_ip(),
        "userAgent": str(handler.headers.get("User-Agent") or "")[:240],
        "userId": str(user.get("id") or ""),
        "username": str(username or user.get("username") or ""),
    })


def _decrypt_request_headers() -> dict:
    headers = {"Content-Type": "application/json", "Host": "ipalore.com", "User-Agent": "FairDump/1.0"}
    row = _DECRYPT_REQUESTER.get() or {}
    if row.get("ip"):
        headers["X-Forwarded-For"] = str(row["ip"])
    if row.get("userAgent"):
        headers["User-Agent"] = str(row["userAgent"])
    if row.get("userId"):
        headers["X-Ipalore-User-Id"] = str(row["userId"])
    if row.get("username"):
        headers["X-Ipalore-Username"] = str(row["username"])
    token = license_admin_token()
    if token:
        headers["X-Ipalore-Internal"] = token
    return headers


def queue_owner_decrypt(app: dict) -> dict:
    code = _owner_worker_code()
    if not code:
        raise ValueError("Decrypt bot is not configured.")
    body = json.dumps({
        "code": code,
        "adamId": app["adamId"],
        "bundleId": app.get("bundleId") or "",
        "trackName": app.get("trackName") or "",
        "artworkUrl": app.get("artworkUrl") or "",
        "versionString": app.get("versionString") or "",
        "versionId": app.get("versionId") or "",
        "platform": _download_platform(app.get("platform")),
        "decryptVia": "testflight" if app.get("testflightInvite") else None,
        "testflightInvite": app.get("testflightInvite") or "",
    }).encode()
    req = urllib.request.Request(
        DECRYPT_API.rstrip("/") + "/v1/web/decrypt",
        data=body,
        headers=_decrypt_request_headers(),
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as exc:
        try:
            payload = json.loads(exc.read().decode() or "{}")
        except Exception:
            payload = {}
        message = str(payload.get("message") or payload.get("error") or "Could not queue that decrypt.")
        raise ValueError(message) from exc
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError) as exc:
        raise ValueError("Could not queue that decrypt.") from exc
    job = payload.get("job") if isinstance(payload.get("job"), dict) else {}
    job_id = str(job.get("id") or "").strip()
    if not job_id:
        raise ValueError("Could not queue that decrypt.")
    return {"jobId": job_id, "versionString": app.get("versionString") or ""}


def submit_decrypt_request(user: dict, query: str, version_id: str = "", platform: str = "iphone") -> tuple:
    query = str(query or "").strip()
    version_id = str(version_id or "").strip()
    platform = _download_platform(platform)
    if not query:
        return 400, {"error": "Paste an App Store URL or app name."}
    if not version_id:
        return 400, {"error": "Choose a version before downloading."}
    unlimited = is_site_staff(user)
    left = free_decrypts_left(user)
    blocked = decrypt_quota_block(user)
    if not unlimited and blocked:
        return 403, {"error": blocked, "freeDecryptsLeft": left, "unlimited": False}
    bot = bot_capacity()
    if not bot.get("available"):
        return 409, {
            "error": "The bot is not available to queue this request.",
            "botAvailable": False,
            "freeDecryptsLeft": left,
            "unlimited": unlimited,
        }
    try:
        app = resolve_request_app(query, platform)
        platform = str(app.get("platform") or platform)
        chosen = next((row for row in app["versions"] if row.get("versionId") == version_id), None)
        if not chosen:
            raise ValueError("That version is not available for this app.")
        app["versionId"] = chosen["versionId"]
        app["versionString"] = chosen["versionString"]
        app["platform"] = platform
        if app.get("testflightInvite"):
            app["versionId"] = "testflight"
        queued = queue_owner_decrypt(app)
    except ValueError as exc:
        return 400, {"error": str(exc), "freeDecryptsLeft": left, "unlimited": unlimited, "botAvailable": True}
    item = add_decrypt_request(
        user,
        query,
        status="queued",
        job_id=queued["jobId"],
        consume=not unlimited,
        app=app,
    )
    return 200, {
        "ok": True,
        "request": item,
        "freeDecryptsLeft": free_decrypts_left(user),
        "unlimited": unlimited,
        "botAvailable": True,
    }


def _owned_request(user: dict, request_id: str) -> dict:
    request_id = str(request_id or "").strip()
    if not request_id:
        return {}
    for item in account_snapshot(user).get("requests") or []:
        if isinstance(item, dict) and str(item.get("id") or "") == request_id:
            return item
    return {}


def _resolve_retry_version(item: dict) -> dict:
    invite = str(item.get("testflightInvite") or "").strip()
    stored_query = str(item.get("query") or "").strip()
    if invite:
        query = invite
    elif _TESTFLIGHT_RE.search(stored_query):
        query = stored_query
    else:
        query = str(item.get("adamId") or stored_query or item.get("trackName") or "").strip()
    if not query:
        raise ValueError("This request has no app to push.")
    app = resolve_request_app(query, item.get("platform") or "iphone")
    version_id = str(item.get("versionId") or "").strip()
    version = str(item.get("versionString") or "").strip()
    chosen = None
    for row in app.get("versions") or []:
        if version_id and str(row.get("versionId") or "") == version_id:
            chosen = row
            break
        if not version_id and version and str(row.get("versionString") or "") == version:
            chosen = row
            break
    if not chosen:
        raise ValueError("That version is not available for this app.")
    app["versionId"] = chosen["versionId"]
    app["versionString"] = chosen["versionString"]
    app["platform"] = _download_platform(item.get("platform"))
    return app


def retry_decrypt_request(user: dict, request_id: str) -> tuple:
    item = _owned_request(user, request_id)
    if not item:
        return 404, {"error": "That request is not on this account."}
    if item.get("ready"):
        return 409, {"error": "That decrypt is already finished."}
    if not item.get("canRetry"):
        return 409, {"error": "That decrypt is still running."}
    unlimited = is_site_staff(user)
    left = free_decrypts_left(user)
    blocked = decrypt_quota_block(user)
    if not unlimited and blocked and str(item.get("status") or "") == "requested":
        return 403, {"error": blocked, "freeDecryptsLeft": left}
    bot = bot_capacity()
    if not bot.get("available"):
        return 409, {"error": "The bot is not available to queue this request.", "botAvailable": False}
    try:
        app = _resolve_retry_version(item)
        queued = queue_owner_decrypt(app)
    except ValueError as exc:
        return 400, {"error": str(exc)}
    job_id = str(queued.get("jobId") or "")
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        for saved in row.get("requests") or []:
            if isinstance(saved, dict) and str(saved.get("id") or "") == str(item.get("id") or ""):
                saved["status"] = "queued"
                saved["jobId"] = job_id
                saved["versionId"] = app.get("versionId") or saved.get("versionId") or ""
                saved["versionString"] = app.get("versionString") or saved.get("versionString") or ""
                saved["platform"] = app.get("platform") or saved.get("platform") or "iphone"
                saved["adamId"] = app.get("adamId") or saved.get("adamId") or ""
                saved["at"] = int(time.time())
                break
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    return 200, {"ok": True, "status": "queued", "jobId": job_id, "requestId": item.get("id")}


def account_job(user: dict, job_id: str) -> tuple:
    job_id = str(job_id or "").strip()
    if not re.fullmatch(r"job_[A-Za-z0-9]+", job_id):
        return 400, {"error": "bad_job"}
    snap = account_snapshot(user)
    owned = any(str(item.get("jobId") or "") == job_id for item in snap.get("requests") or [])
    if not owned:
        return 404, {"error": "not_found"}
    try:
        with urllib.request.urlopen(DECRYPT_API.rstrip("/") + "/v1/web/decrypt/" + job_id, timeout=8) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as exc:
        return exc.code, {"error": "job_unavailable"}
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return 502, {"error": "job_unavailable"}
    if isinstance(payload, dict):
        job = payload.get("job") if isinstance(payload.get("job"), dict) else {}
        ready = str(job.get("status") or "") == "completed" or bool((job.get("meta") or {}).get("artifactReady"))
        if ready and not payload.get("downloadPath"):
            payload["downloadPath"] = "/v1/web/decrypt/" + job_id + "/download"
        payload["appPath"] = "/app?id=" + urllib.parse.quote(job_id)
    return 200, payload


def _approval_locked():
    APPROVALS_FILE.parent.mkdir(parents=True, exist_ok=True)
    handle = open(APPROVALS_FILE.with_suffix(".lock"), "a+", encoding="utf-8")
    fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
    return handle


def _approvals_load() -> dict:
    data = load_json(APPROVALS_FILE, {})
    if not isinstance(data, dict):
        data = {}
    rows = data.get("requests")
    if not isinstance(rows, list):
        rows = []
    data["requests"] = [row for row in rows if isinstance(row, dict)]
    stamps = data.get("guestDecrypts")
    if not isinstance(stamps, list):
        stamps = []
    data["guestDecrypts"] = [row for row in stamps if isinstance(row, dict)]
    return data


def _approvals_save(data: dict) -> None:
    save_json(APPROVALS_FILE, data)


def _raw_library_row(app_id: str) -> dict:
    app_id = str(app_id or "").strip()
    for item in load_apps():
        if isinstance(item, dict) and str(item.get("id") or "") == app_id:
            return dict(item)
    for item in web_decrypt_apps():
        if str(item.get("id") or "") == app_id:
            return dict(item)
    return {}


def _library_row(app_id: str) -> dict:
    app_id = str(app_id or "").strip()
    if not app_id:
        return {}
    rows = library_apps()
    for row in rows:
        if str(row.get("id") or "") == app_id:
            return row
    raw = _raw_library_row(app_id)
    if not raw:
        return {}
    prepared = _prepare_library_row(raw)
    bundle = str(prepared.get("bundleId") or "").strip().lower()
    platform = _library_platform(prepared)
    track = str(prepared.get("trackId") or prepared.get("adamId") or "").strip()
    for row in rows:
        if _library_platform(row) != platform:
            continue
        row_bundle = str(row.get("bundleId") or "").strip().lower()
        row_track = str(row.get("trackId") or row.get("adamId") or "").strip()
        if bundle and row_bundle == bundle:
            return row
        if track.isdigit() and int(track) > 0 and row_track == track:
            return row
    return prepared


def _decrypted_versions(app: dict, platform: str = "iphone") -> dict:
    platform = _download_platform(platform)
    bundle = str(app.get("bundleId") or "").strip()
    title = _display_title(str(app.get("title") or ""), str(app.get("name") or "")).lower()
    found = {}
    rows = []
    for item in load_apps():
        if isinstance(item, dict):
            rows.append(_prepare_library_row(dict(item)))
    for item in web_decrypt_apps():
        rows.append(_prepare_library_row(dict(item)))
    for row in rows:
        row_bundle = str(row.get("bundleId") or "").strip()
        row_title = _display_title(str(row.get("title") or ""), str(row.get("name") or "")).lower()
        same = (bundle and row_bundle and bundle == row_bundle) or (title and row_title == title)
        if not same:
            continue
        version = str(row.get("version") or "").strip()
        file_url = str(row.get("file") or "").strip()
        row_platform = _download_platform(row.get("platform") or _library_platform(row))
        if row_platform != platform:
            continue
        if not version or not file_url or version in found:
            continue
        found[version] = {
            "jobId": str(row.get("id") or ""),
            "file": file_url,
            "size": int(row.get("size") or 0),
        }
    return found


GUEST_DECRYPTS = 1
GUEST_DECRYPT_WINDOW_S = 24 * 3600


def _guest_decrypt_stamps(data: dict) -> list[dict]:
    cutoff = int(time.time()) - GUEST_DECRYPT_WINDOW_S
    kept = []
    for row in data.get("guestDecrypts") or []:
        if not isinstance(row, dict):
            continue
        try:
            at = int(row.get("at") or 0)
        except (TypeError, ValueError):
            continue
        if at >= cutoff:
            kept.append(row)
    data["guestDecrypts"] = kept
    return kept


def guest_decrypts_left(guest_id: str, ip: str = "") -> int:
    guest_id = str(guest_id or "").strip()
    ip = str(ip or "").strip()
    if not guest_id and not ip:
        return GUEST_DECRYPTS
    handle = _approval_locked()
    try:
        data = _approvals_load()
        used = 0
        for row in _guest_decrypt_stamps(data):
            same_guest = guest_id and str(row.get("guestId") or "") == guest_id
            same_ip = ip and str(row.get("ip") or "") == ip
            if same_guest or same_ip:
                used += 1
        return max(0, GUEST_DECRYPTS - used)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _record_guest_decrypt(guest_id: str, ip: str, request_id: str) -> None:
    handle = _approval_locked()
    try:
        data = _approvals_load()
        stamps = _guest_decrypt_stamps(data)
        stamps.append({
            "guestId": str(guest_id or ""),
            "ip": str(ip or ""),
            "requestId": str(request_id or ""),
            "at": int(time.time()),
        })
        data["guestDecrypts"] = stamps[-500:]
        _approvals_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _guest_cookie_header(guest_id: str, handler: BaseHTTPRequestHandler) -> str:
    host = str(handler.headers.get("Host") or "").split(":")[0].lower()
    secure = "" if host in ("127.0.0.1", "localhost") else " Secure;"
    return f"ipalore_guest={guest_id}; Path=/; Max-Age=31536000; HttpOnly;{secure} SameSite=Lax"


def guest_id_from(handler: BaseHTTPRequestHandler) -> tuple[str, str | None]:
    raw = handler.headers.get("Cookie") or ""
    for part in raw.split(";"):
        name, _, value = part.strip().partition("=")
        if name == "ipalore_guest" and re.fullmatch(r"[a-f0-9]{32}", value or ""):
            return value, None
    guest_id = secrets.token_hex(16)
    return guest_id, _guest_cookie_header(guest_id, handler)


def _guest_rows(guest_id: str) -> list[dict]:
    guest_id = str(guest_id or "").strip()
    if not guest_id:
        return []
    handle = _approval_locked()
    try:
        data = _approvals_load()
        return [row for row in data["requests"] if str(row.get("guestId") or "") == guest_id]
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _guest_request_view(row: dict) -> dict:
    job_id = str(row.get("jobId") or "")
    file_url = ""
    status = str(row.get("status") or "")
    if job_id.startswith("job_"):
        file_url = "/v1/web/decrypt/" + job_id + "/download"
    ready = False
    if job_id and status in ("approved", "queued", "completed"):
        try:
            with urllib.request.urlopen(DECRYPT_API.rstrip("/") + "/v1/web/decrypt/" + job_id, timeout=6) as resp:
                payload = json.loads(resp.read().decode() or "{}")
            job = payload.get("job") if isinstance(payload.get("job"), dict) else {}
            ready = str(job.get("status") or "") == "completed" or bool((job.get("meta") or {}).get("artifactReady"))
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError, urllib.error.HTTPError):
            ready = False
    return {
        "id": str(row.get("id") or ""),
        "versionId": str(row.get("versionId") or ""),
        "versionString": str(row.get("versionString") or ""),
        "platform": str(row.get("platform") or "iphone"),
        "status": "completed" if ready else ("queued" if job_id and status in ("approved", "queued", "completed") else status),
        "jobId": job_id,
        "ready": ready,
        "file": file_url if ready else "",
        "trackName": str(row.get("trackName") or ""),
        "adamId": str(row.get("adamId") or ""),
        "appId": str(row.get("appId") or ""),
    }


def _guest_app_requests(guest_id: str, app: dict) -> list:
    adam = str(app.get("trackId") or "")
    app_id = str(app.get("id") or "")
    title = str(app.get("title") or "").lower()
    out = []
    for row in _guest_rows(guest_id):
        if app_id and str(row.get("appId") or "") == app_id:
            out.append(_guest_request_view(row))
        elif adam and str(row.get("adamId") or "") == adam:
            out.append(_guest_request_view(row))
        elif title and str(row.get("trackName") or "").lower() == title:
            out.append(_guest_request_view(row))
    return out


def guest_request_version(
    guest_id: str,
    ip: str,
    *,
    app_id: str = "",
    query: str = "",
    version_id: str = "",
    platform: str = "iphone",
) -> tuple:
    platform = _download_platform(platform)
    version_id = str(version_id or "").strip()
    if not version_id:
        return 400, {"error": "Choose a version before requesting it."}
    try:
        if app_id:
            app = _library_row(app_id)
            if not app:
                return 404, {"error": "That IPA is not in the library."}
            chosen = _chosen_store_version(app, version_id, platform)
            library = app
        else:
            resolved = resolve_request_app(query, platform)
            platform = str(resolved.get("platform") or platform)
            chosen_row = next((row for row in resolved["versions"] if str(row.get("versionId") or "") == version_id), None)
            if not chosen_row:
                raise ValueError("That version is not available for this app.")
            chosen = {
                "adamId": resolved["adamId"],
                "bundleId": resolved.get("bundleId") or "",
                "trackName": resolved.get("trackName") or "",
                "artworkUrl": resolved.get("artworkUrl") or "",
                "versionId": chosen_row["versionId"],
                "versionString": chosen_row["versionString"],
                "platform": platform,
                "appId": "",
                "testflightInvite": resolved.get("testflightInvite") or "",
            }
            library = {
                "bundleId": chosen["bundleId"],
                "title": chosen["trackName"],
                "name": chosen["trackName"],
                "trackId": chosen["adamId"],
            }
    except ValueError as exc:
        return 400, {"error": str(exc)}
    ready = {} if chosen.get("testflightInvite") else (_decrypted_versions(library, platform).get(chosen["versionString"]) or {})
    if ready.get("file"):
        return 200, {
            "ok": True,
            "status": "download",
            "file": ready["file"],
            "jobId": ready.get("jobId") or "",
            "versionString": chosen["versionString"],
        }
    existing = None
    for row in _guest_rows(guest_id):
        if str(row.get("versionId") or "") != chosen["versionId"]:
            continue
        if _download_platform(row.get("platform")) != platform:
            continue
        if str(row.get("status") or "") in ("denied", "cancelled", "failed"):
            continue
        existing = row
        break
    if existing and str(existing.get("jobId") or ""):
        view = _guest_request_view(existing)
        return 200, {
            "ok": True,
            "status": "download" if view.get("ready") else view["status"],
            "request": view,
            "file": view.get("file") or "",
            "jobId": view.get("jobId") or "",
            "freeDecryptsLeft": guest_decrypts_left(guest_id, ip),
        }
    left = guest_decrypts_left(guest_id, ip)
    if left <= 0:
        return 429, {
            "error": "Guest decrypt limit reached. Log in for 15 decrypts a day.",
            "freeDecryptsLeft": 0,
            "guest": True,
        }
    bot = bot_capacity()
    if not bot.get("available"):
        return 409, {"error": "The bot is not available to queue this request.", "botAvailable": False, "freeDecryptsLeft": left}
    try:
        queued = queue_owner_decrypt(chosen)
    except ValueError as exc:
        return 400, {"error": str(exc), "freeDecryptsLeft": left}
    now = int(time.time())
    request_id = str((existing or {}).get("id") or "") or ("guest_" + secrets.token_hex(6))
    handle = _approval_locked()
    try:
        data = _approvals_load()
        saved = None
        for row in data["requests"]:
            if str(row.get("id") or "") == request_id:
                saved = row
                break
        if saved is None:
            saved = {
                "id": request_id,
                "userId": 0,
                "guestId": guest_id,
                "username": "",
                "ip": str(ip or ""),
                "appId": chosen.get("appId") or "",
                "adamId": chosen["adamId"],
                "bundleId": chosen["bundleId"],
                "trackName": chosen["trackName"],
                "artworkUrl": chosen["artworkUrl"],
                "versionId": chosen["versionId"],
                "versionString": chosen["versionString"],
                "platform": platform,
                "testflightInvite": chosen.get("testflightInvite") or "",
            }
            data["requests"].insert(0, saved)
        saved["status"] = "approved"
        saved["jobId"] = queued["jobId"]
        saved["at"] = now
        saved["ip"] = str(ip or saved.get("ip") or "")
        data["requests"] = data["requests"][:200]
        _approvals_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    _record_guest_decrypt(guest_id, ip, request_id)
    return 200, {
        "ok": True,
        "status": "queued",
        "jobId": queued["jobId"],
        "freeDecryptsLeft": guest_decrypts_left(guest_id, ip),
        "request": {
            "id": request_id,
            "versionId": chosen["versionId"],
            "versionString": chosen["versionString"],
            "platform": platform,
            "status": "queued",
            "jobId": queued["jobId"],
            "trackName": chosen["trackName"],
            "artworkUrl": chosen["artworkUrl"],
        },
    }


def guest_job(guest_id: str, job_id: str) -> tuple:
    job_id = str(job_id or "").strip()
    if not re.fullmatch(r"job_[A-Za-z0-9]+", job_id):
        return 400, {"error": "bad_job"}
    owned = any(str(row.get("jobId") or "") == job_id for row in _guest_rows(guest_id))
    if not owned:
        return 404, {"error": "not_found"}
    return _job_payload(job_id)


def _job_payload(job_id: str) -> tuple:
    try:
        with urllib.request.urlopen(DECRYPT_API.rstrip("/") + "/v1/web/decrypt/" + job_id, timeout=8) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as exc:
        return exc.code, {"error": "job_unavailable"}
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return 502, {"error": "job_unavailable"}
    if isinstance(payload, dict):
        job = payload.get("job") if isinstance(payload.get("job"), dict) else {}
        ready = str(job.get("status") or "") == "completed" or bool((job.get("meta") or {}).get("artifactReady"))
        if ready and not payload.get("downloadPath"):
            payload["downloadPath"] = "/v1/web/decrypt/" + job_id + "/download"
        payload["appPath"] = "/app?id=" + urllib.parse.quote(job_id)
    return 200, payload


def _user_app_requests(user: dict | None, app: dict) -> list:
    if not user:
        return []
    adam = str(app.get("trackId") or "")
    app_id = str(app.get("id") or "")
    title = str(app.get("title") or "").lower()
    out = []
    for item in account_snapshot(user).get("requests") or []:
        if not isinstance(item, dict):
            continue
        if app_id and str(item.get("appId") or "") == app_id:
            out.append(item)
        elif adam and str(item.get("adamId") or "") == adam:
            out.append(item)
        elif title and str(item.get("trackName") or item.get("query") or "").lower() == title:
            out.append(item)
    return out


def _png_chunks(data: bytes):
    pos = 8
    while pos + 8 <= len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        yield kind, body
        pos += 12 + length
        if kind == b"IEND":
            break


def cgbi_png_to_png(data: bytes) -> bytes:
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        return b""
    parts = list(_png_chunks(data))
    if not any(kind == b"CgBI" for kind, _body in parts):
        return data
    ihdr = next((body for kind, body in parts if kind == b"IHDR"), b"")
    if len(ihdr) < 10:
        return b""
    width, height, bit_depth, color_type = struct.unpack(">IIBB", ihdr[:10])
    if bit_depth != 8 or color_type not in (2, 6) or width <= 0 or height <= 0:
        return b""
    try:
        raw = zlib.decompress(b"".join(body for kind, body in parts if kind == b"IDAT"), -15)
    except zlib.error:
        return b""
    bpp = 4 if color_type == 6 else 3
    stride = width * bpp
    if len(raw) < height * (stride + 1):
        return b""
    rows = []
    prev = bytearray(stride)
    offset = 0
    for _ in range(height):
        filt = raw[offset]
        scan = bytearray(raw[offset + 1:offset + 1 + stride])
        offset += stride + 1
        for i in range(stride):
            left = scan[i - bpp] if i >= bpp else 0
            up = prev[i]
            up_left = prev[i - bpp] if i >= bpp else 0
            if filt == 1:
                scan[i] = (scan[i] + left) & 255
            elif filt == 2:
                scan[i] = (scan[i] + up) & 255
            elif filt == 3:
                scan[i] = (scan[i] + ((left + up) // 2)) & 255
            elif filt == 4:
                estimate = left + up - up_left
                pa, pb, pc = abs(estimate - left), abs(estimate - up), abs(estimate - up_left)
                nearest = left if pa <= pb and pa <= pc else (up if pb <= pc else up_left)
                scan[i] = (scan[i] + nearest) & 255
            elif filt != 0:
                return b""
        if bpp == 4:
            for i in range(0, stride, 4):
                blue, green, red, alpha = scan[i:i + 4]
                if alpha and alpha != 255:
                    red = min(255, (red * 255) // alpha)
                    green = min(255, (green * 255) // alpha)
                    blue = min(255, (blue * 255) // alpha)
                scan[i:i + 4] = bytes((red, green, blue, alpha))
        else:
            for i in range(0, stride, 3):
                blue, green, red = scan[i:i + 3]
                scan[i:i + 3] = bytes((red, green, blue))
        rows.append(b"\x00" + bytes(scan))
        prev = scan

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")


def _main_app_plist_name(names: list[str]) -> str:
    for name in names:
        if "__MACOSX" in name:
            continue
        parts = name.split("/")
        if len(parts) == 3 and parts[0] == "Payload" and parts[1].endswith(".app") and parts[2] == "Info.plist":
            return name
    return ""


def _icon_stems_from_plist(plist: object) -> list[str]:
    if not isinstance(plist, dict):
        return []
    stems: list[str] = []

    def add(value: object) -> None:
        text = str(value or "").strip()
        if text.lower().endswith(".png"):
            text = text[:-4]
        if text and text not in stems:
            stems.append(text)

    for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
        block = plist.get(key)
        if not isinstance(block, dict):
            continue
        primary = block.get("CFBundlePrimaryIcon")
        if isinstance(primary, dict):
            for item in primary.get("CFBundleIconFiles") or []:
                add(item)
            add(primary.get("CFBundleIconName"))
        else:
            add(primary)
    files = plist.get("CFBundleIconFiles")
    if isinstance(files, list):
        for item in files:
            add(item)
    add(plist.get("CFBundleIconFile"))
    return stems


def _icon_file_matches(filename: str, stem: str) -> bool:
    base = str(filename or "").rsplit("/", 1)[-1]
    stem = str(stem or "").strip()
    if stem.lower().endswith(".png"):
        stem = stem[:-4]
    if not stem or not base.lower().endswith(".png"):
        return False
    core = base[:-4]
    if core == stem:
        return True
    if not core.startswith(stem):
        return False
    rest = core[len(stem):]
    if rest[0] in "@~-_":
        return True
    return rest[0].isdigit() and not stem[-1].isdigit()


def _app_root_pngs(names: list[str], app_prefix: str) -> list[str]:
    found = []
    for name in names:
        if "__MACOSX" in name or not name.startswith(app_prefix):
            continue
        rest = name[len(app_prefix):]
        if "/" in rest or not rest.lower().endswith(".png"):
            continue
        found.append(name)
    return found


def _primary_icon_members(archive: zipfile.ZipFile) -> list[str]:
    names = archive.namelist()
    plist_name = _main_app_plist_name(names)
    app_prefix = plist_name[: -len("Info.plist")] if plist_name else ""
    root_pngs = _app_root_pngs(names, app_prefix) if app_prefix else []
    stems: list[str] = []
    if plist_name:
        try:
            stems = _icon_stems_from_plist(plistlib.loads(archive.read(plist_name)))
        except (plistlib.InvalidFileException, OSError, ValueError, KeyError):
            stems = []
    matched = [
        name for name in root_pngs
        if any(_icon_file_matches(name, stem) for stem in stems)
    ]
    if not matched:
        matched = [
            name for name in names
            if "/AppIcon" in name and name.lower().endswith(".png") and "__MACOSX" not in name
        ]
    matched.sort(key=lambda name: archive.getinfo(name).file_size, reverse=True)
    return matched


def _lzfse_decompress(data: bytes) -> bytes:
    tool = shutil.which("lzfse") or "/usr/local/bin/lzfse"
    if not Path(tool).is_file() or not data:
        return b""
    with tempfile.TemporaryDirectory() as td:
        src = Path(td) / "in.bvx"
        dest = Path(td) / "out.raw"
        src.write_bytes(data)
        try:
            subprocess.run(
                [tool, "-decode", "-i", str(src), "-o", str(dest)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=20,
            )
        except (OSError, subprocess.SubprocessError):
            return b""
        try:
            return dest.read_bytes()
        except OSError:
            return b""


def _decode_car_chunk(compression: int, data: bytes) -> bytes:
    if compression == 0:
        return data
    if compression == 2:
        try:
            return zlib.decompress(data)
        except zlib.error:
            return b""
    if compression == 4:
        return _lzfse_decompress(data)
    return b""


def _car_payload_pixels(payload: bytes) -> tuple[int, bytes]:
    if len(payload) < 16 or payload[:4] != b"MLEC":
        return 0, b""
    version, compression, raw_len = struct.unpack_from("<3I", payload, 4)
    chunks: list[tuple[int, bytes]] = []
    pos = 16
    if version in (0, 2):
        decoded = _decode_car_chunk(compression, payload[pos:pos + raw_len])
        return (-1 if decoded else 0), decoded
    elif version in (1, 3):
        for _ in range(raw_len):
            if pos + 20 > len(payload):
                return 0, b""
            _tag, _a, _b, height, chunk_len = struct.unpack_from("<5I", payload, pos)
            pos += 20
            chunks.append((height, payload[pos:pos + chunk_len]))
            pos += chunk_len
    else:
        return 0, b""
    pixels = bytearray()
    rows = 0
    for height, chunk in chunks:
        decoded = _decode_car_chunk(compression, chunk)
        if not decoded:
            return 0, b""
        pixels.extend(decoded)
        rows += height
    return rows, bytes(pixels)


def _rgba_png(width: int, height: int, pixels: bytes, stride: int, encoding: bytes) -> bytes:
    if width <= 0 or height <= 0 or stride < width * 4 or len(pixels) < stride * height:
        return b""
    rows = []
    for y in range(height):
        row = bytearray(b"\x00")
        base = y * stride
        for x in range(width):
            sample = pixels[base + x * 4:base + x * 4 + 4]
            if encoding == b"ARGB":
                a, r, g, b = sample
            else:
                b, g, r, a = sample
            row.extend((r, g, b, a))
        rows.append(bytes(row))

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")


def car_icon_png(car: bytes) -> bytes:
    """Read the flattened app icon from a compiled Assets.car catalog."""
    if not car.startswith(b"BOMStore"):
        return b""
    best: tuple[int, bytes] | None = None
    idx = 0
    while True:
        pos = car.find(b"ISTC", idx)
        if pos < 0 or pos + 184 > len(car):
            break
        idx = pos + 4
        width, height, _scale = struct.unpack_from("<3I", car, pos + 12)
        encoding = car[pos + 24:pos + 28]
        name = car[pos + 40:pos + 168].split(b"\x00", 1)[0].decode("utf-8", "replace")
        tvl, _count, _zero, rendition_len = struct.unpack_from("<4I", car, pos + 168)
        if width < 40 or height < 40 or width != height or encoding not in (b"BGRA", b"ARGB"):
            continue
        tlv_blob = car[pos + 184:pos + 184 + tvl]
        stride = width * 4
        tlv_at = 0
        while tlv_at + 8 <= len(tlv_blob):
            tag, length = struct.unpack_from("<II", tlv_blob, tlv_at)
            body = tlv_blob[tlv_at + 8:tlv_at + 8 + length]
            if tag == 1007 and len(body) >= 4:
                stride = struct.unpack_from("<I", body, 0)[0] or stride
            tlv_at += 8 + length
        payload = car[pos + 184 + tvl:pos + 184 + tvl + rendition_len]
        rows, pixels = _car_payload_pixels(payload)
        if rows < 0 and stride:
            rows = len(pixels) // stride
        if rows != height:
            continue
        png = _rgba_png(width, height, pixels, stride, encoding)
        if len(png) < 64:
            continue
        score = width
        if name.startswith("ZZZZFlattenedImage"):
            score += 100000
        elif "appicon" in name.lower():
            score += 10000
        if best is None or score > best[0]:
            best = (score, png)
    return best[1] if best else b""


def _ipa_catalog_icon(archive: zipfile.ZipFile) -> bytes:
    names = [
        name for name in archive.namelist()
        if name.startswith("Payload/")
        and name.endswith(".app/Assets.car")
        and name.count("/") == 2
        and "__MACOSX" not in name
    ]
    for name in names:
        try:
            png = car_icon_png(archive.read(name))
        except (OSError, KeyError, struct.error, ValueError):
            png = b""
        if png:
            return png
    return b""


def _icon_cache_name(key: str) -> str:
    return re.sub(r"[^A-Za-z0-9_.-]+", "_", key)[:180]


def _icon_ipa_path(key: str) -> Path | None:
    key = str(key or "").strip()
    if re.fullmatch(r"job_[A-Za-z0-9]+", key):
        return ARTIFACTS_DIR / f"{key}.ipa"
    if not re.fullmatch(r"-?[0-9]+_[0-9]+", key):
        return None
    for row in load_apps():
        if not isinstance(row, dict) or str(row.get("id") or "") != key:
            continue
        path = _library_ipa_path(row)
        if path is not None:
            return path
    return None


def version_icon_png(job_id: str) -> bytes:
    job_id = str(job_id or "").strip()
    artifact = _icon_ipa_path(job_id)
    if artifact is None:
        return b""
    cached = VERSION_ICON_DIR / f"{_icon_cache_name(job_id)}.png"
    try:
        if cached.is_file() and cached.stat().st_size > 32:
            return cached.read_bytes()
    except OSError:
        pass
    png = b""
    try:
        with zipfile.ZipFile(artifact) as archive:
            for name in _primary_icon_members(archive):
                png = cgbi_png_to_png(archive.read(name))
                if png:
                    break
            if not png:
                png = _ipa_catalog_icon(archive)
    except (OSError, zipfile.BadZipFile, KeyError):
        return b""
    if not png:
        return b""
    try:
        VERSION_ICON_DIR.mkdir(parents=True, exist_ok=True)
        cached.write_bytes(png)
    except OSError:
        pass
    return png


def _library_ipa_icon_url(row: dict) -> str:
    key = str(row.get("id") or "").strip()
    if not key or _icon_ipa_path(key) is None:
        return ""
    path = _icon_ipa_path(key)
    if path is None or not path.is_file():
        return ""
    return "/api/app/version-icon?job=" + urllib.parse.quote(key)


def _testflight_invite_for_row(row: dict) -> str:
    bundle = str(row.get("bundleId") or "").strip().lower()
    try:
        size = int(row.get("size") or 0)
    except (TypeError, ValueError):
        size = 0
    if not bundle:
        return ""
    try:
        db = json.loads(LICENSE_DB.read_text())
    except (OSError, json.JSONDecodeError):
        return ""
    jobs = db.get("jobs") if isinstance(db, dict) else None
    if not isinstance(jobs, dict):
        return ""
    fallback = ""
    for job in jobs.values():
        if not isinstance(job, dict) or job.get("status") != "completed":
            continue
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        if str(meta.get("decryptVia") or "").strip().lower() != "testflight":
            continue
        job_id = str(job.get("id") or "").strip()
        job_bundle = str(meta.get("bundleId") or "").strip().lower()
        if not job_bundle and job_id:
            job_bundle = str(_library_ipa_info({
                "file": f"/v1/web/decrypt/{job_id}/download",
            }).get("bundleId") or "").strip().lower()
        try:
            meta_size = int(meta.get("fileSize") or meta.get("fileBytes") or 0)
        except (TypeError, ValueError):
            meta_size = 0
        if job_bundle and job_bundle != bundle:
            continue
        if not job_bundle and not (size > 0 and meta_size == size):
            continue
        invite = str(meta.get("testflightInvite") or meta.get("storeUrl") or "").strip()
        if invite and not invite.lower().startswith("http"):
            invite = "https://" + invite
        if not invite.lower().startswith("https://testflight.apple.com/join/"):
            continue
        job_size = 0
        if job_id:
            try:
                job_size = (ARTIFACTS_DIR / f"{job_id}.ipa").stat().st_size
            except OSError:
                job_size = 0
        if size > 0 and job_size == size:
            return invite
        fallback = fallback or invite
    return fallback


def _parse_size(value: object) -> int:
    if isinstance(value, (int, float)):
        return int(value) if value > 0 else 0
    text = str(value or "").strip().upper().replace(",", "")
    match = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)\s*(B|KB|MB|GB)?", text)
    if not match:
        return 0
    amount = float(match.group(1))
    unit = match.group(2) or "B"
    scale = {"B": 1, "KB": 1024, "MB": 1024 * 1024, "GB": 1024 * 1024 * 1024}[unit]
    return int(amount * scale)


def _version_sizes(track_id: str) -> dict:
    track_id = str(track_id or "").strip()
    if not track_id:
        return {}
    cache = load_json(VERSION_SIZE_CACHE, {})
    if not isinstance(cache, dict):
        cache = {}
    row = cache.get(track_id)
    now = int(time.time())
    if isinstance(row, dict) and now - int(row.get("at") or 0) < 6 * 3600 and isinstance(row.get("sizes"), dict):
        return {str(key): int(value) for key, value in row["sizes"].items() if int(value or 0) > 0}
    sizes: dict[str, int] = {}
    urls = [
        "https://apis.bilin.eu.org/history/" + urllib.parse.quote(track_id),
        "https://app.agzy.cn/searchVersion?appid=" + urllib.parse.quote(track_id),
    ]
    for url in urls:
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "FairDump/1.0", "Accept": "application/json"})
            with urllib.request.urlopen(req, timeout=12) as resp:
                payload = json.loads(resp.read().decode() or "{}")
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
            continue
        rows = payload.get("data") if isinstance(payload, dict) else None
        if not isinstance(rows, list):
            continue
        for item in rows:
            if not isinstance(item, dict):
                continue
            version = str(item.get("bundle_version") or item.get("version") or "").strip()
            size = _parse_size(item.get("size"))
            if version and size and version not in sizes:
                sizes[version] = size
        if sizes:
            break
    if sizes:
        cache[track_id] = {"at": now, "sizes": sizes}
        try:
            save_json(VERSION_SIZE_CACHE, cache)
        except OSError:
            pass
    return sizes


_PRESENTATION_CACHE: dict = {}


def _device_families(result: dict) -> list:
    devices = []
    for item in result.get("supportedDevices") or []:
        name = str(item or "")
        family = ""
        if name.startswith("iPhone"):
            family = "iPhone"
        elif name.startswith("iPad"):
            family = "iPad"
        elif name.startswith("iPod"):
            family = "iPod"
        elif name.startswith("AppleTV"):
            family = "Apple TV"
        elif name.startswith("AppleVision"):
            family = "Apple Vision"
        elif name.startswith("Watch"):
            family = "Apple Watch"
        if family and family not in devices:
            devices.append(family)
    return devices


def _platform_presentation(track_id: str, platform: str, testflight: bool = False) -> dict:
    """Screenshots, devices, and OS text for the selected app-page platform."""
    platform = _download_platform(platform)
    key = (str(track_id), platform, bool(testflight))
    cached = _PRESENTATION_CACHE.get(key)
    if isinstance(cached, dict) and time.time() - float(cached.get("at") or 0) < 600:
        return dict(cached["view"])
    if platform == "appletv":
        result = _itunes_result_by_id(track_id, "tvSoftware") if track_id else {}
        shots = _https_list(result.get("appletvScreenshotUrls"))[:10]
        devices = ["Apple TV"]
        min_os = str(result.get("minimumOsVersion") or "").strip()
        compat = f"tvOS {min_os}+" if min_os else "tvOS"
    elif platform == "visionos":
        result = _itunes_result_by_id(track_id) if track_id else {}
        families = _device_families(result)
        vision = "Apple Vision" in families
        shots = _https_list(result.get("screenshotUrls"))[:10] if vision else []
        devices = ["Apple Vision"]
        min_os = str(result.get("minimumOsVersion") or "").strip() if vision else ""
        compat = f"visionOS {min_os}+" if min_os else "visionOS"
    elif platform == "ipad":
        result = _itunes_result_by_id(track_id) if track_id else {}
        shots = _https_list(result.get("ipadScreenshotUrls"))[:10] or _https_list(result.get("screenshotUrls"))[:10]
        devices = ["iPad"]
        min_os = str(result.get("minimumOsVersion") or "").strip()
        compat = f"iPadOS {min_os}+" if min_os else "iPadOS"
    elif platform == "watchos":
        result = _itunes_result_by_id(track_id) if track_id else {}
        shots = []
        devices = ["Apple Watch"]
        min_os = str(result.get("minimumOsVersion") or "").strip()
        compat = f"watchOS {min_os}+" if min_os else "watchOS"
    else:
        result = _itunes_result_by_id(track_id) if track_id else {}
        shots = (_https_list(result.get("screenshotUrls")) + _https_list(result.get("ipadScreenshotUrls")))[:10]
        devices = [name for name in _device_families(result) if name in ("iPhone", "iPad", "iPod")]
        if testflight:
            devices = ["TestFlight"] + devices
        min_os = str(result.get("minimumOsVersion") or "").strip()
        if testflight:
            compat = f"TestFlight · iOS {min_os}+" if min_os else "TestFlight"
        elif min_os and devices == ["iPhone"]:
            compat = f"iOS {min_os}+"
        elif min_os:
            compat = f"iOS or iPadOS {min_os}+"
        else:
            compat = "iOS"
    view = {
        "platform": "testflight" if testflight else platform,
        "devices": devices,
        "screenshots": shots,
        "minOs": min_os,
        "compat": compat,
    }
    _PRESENTATION_CACHE[key] = {"at": time.time(), "view": dict(view)}
    return view


def app_versions_payload(app_id: str, user: dict | None, platform: str = "iphone", guest_id: str = "", ip: str = "") -> tuple:
    app = _library_row(app_id)
    if not app:
        return 404, {"error": "That IPA is not in the library."}
    raw_platform = str(platform or "iphone").strip().lower()
    testflight = raw_platform in ("testflight", "tf")
    platform = _download_platform(platform)
    track_id = str(app.get("trackId") or "").strip()
    store_versions = _store_versions(track_id, platform) if track_id else []
    decrypted = _decrypted_versions(app, platform)
    sizes = _version_sizes(track_id)
    store_icon = str(app.get("icon") or "")
    versions = []
    seen = set()
    for row in store_versions:
        if not isinstance(row, dict):
            continue
        version_id = str(row.get("versionId") or "").strip()
        version = str(row.get("versionString") or "").strip()
        if not version_id or not version or version in seen:
            continue
        if platform != "iphone" and version == version_id:
            continue
        seen.add(version)
        ready = decrypted.get(version) or {}
        job_id = str(ready.get("jobId") or "")
        icon = store_icon if row.get("isCurrent") else ""
        if job_id.startswith("job_"):
            icon = "/api/app/version-icon?job=" + urllib.parse.quote(job_id)
        versions.append({
            "versionString": version,
            "versionId": version_id,
            "releaseDate": str(row.get("releaseDate") or ""),
            "isCurrent": bool(row.get("isCurrent")) or (platform != "iphone" and not versions),
            "decrypted": bool(ready.get("file")),
            "file": str(ready.get("file") or ""),
            "jobId": job_id if ready.get("file") else "",
            "size": int(ready.get("size") or sizes.get(version) or 0),
            "icon": icon or store_icon,
        })
    for version, ready in decrypted.items():
        if version in seen:
            continue
        job_id = str(ready.get("jobId") or "")
        versions.append({
            "versionString": version,
            "versionId": "testflight" if version == "TestFlight beta" else "",
            "releaseDate": "",
            "isCurrent": False,
            "decrypted": bool(ready.get("file")),
            "file": str(ready.get("file") or ""),
            "jobId": job_id if ready.get("file") else "",
            "size": int(ready.get("size") or sizes.get(version) or 0),
            "icon": ("/api/app/version-icon?job=" + urllib.parse.quote(job_id)) if job_id.startswith("job_") else store_icon,
        })
    if any(str(row.get("versionId") or "").strip() for row in versions):
        versions = [
            row for row in versions
            if str(row.get("versionId") or "").strip()
            or (row.get("decrypted") and str(row.get("versionString") or "") == "TestFlight beta")
        ]
    signed_in = bool(user and user.get("id"))
    return 200, {
        "ok": True,
        "appId": str(app.get("id") or ""),
        "trackId": track_id,
        "platform": "testflight" if testflight else platform,
        "presentation": _platform_presentation(track_id, platform, testflight),
        "versions": versions,
        "signedIn": signed_in,
        "unlimited": bool(signed_in and is_site_staff(user)),
        "staff": bool(signed_in and is_site_staff(user)),
        "founder": bool(signed_in and is_site_admin(user)),
        "freeDecrypts": FREE_DECRYPTS if signed_in else GUEST_DECRYPTS,
        "freeDecryptsLeft": free_decrypts_left(user) if signed_in else guest_decrypts_left(guest_id, ip),
        "freeBytesLeft": free_bytes_left(user) if signed_in else 0,
        "freeBytes": FREE_DECRYPT_BYTES,
        "windowHours": 24,
        "requests": _user_app_requests(user, app) if signed_in else _guest_app_requests(guest_id, app),
    }


def _chosen_store_version(app: dict, version_id: str, platform: str = "iphone") -> dict:
    track_id = str(app.get("trackId") or "").strip()
    version_id = str(version_id or "").strip()
    platform = _download_platform(platform)
    for row in _store_versions(track_id, platform) if track_id else []:
        if isinstance(row, dict) and str(row.get("versionId") or "") == version_id:
            version = str(row.get("versionString") or "")
            if platform != "iphone" and version == version_id:
                continue
            return {
                "adamId": track_id,
                "bundleId": str(app.get("bundleId") or ""),
                "trackName": str(app.get("title") or ""),
                "artworkUrl": str(app.get("icon") or ""),
                "versionId": version_id,
                "versionString": version,
                "platform": platform,
                "appId": str(app.get("id") or ""),
            }
    raise ValueError("That version is not available for this app.")


def act_on_app_version(user: dict, app_id: str, version_id: str, platform: str = "iphone") -> tuple:
    app = _library_row(app_id)
    if not app:
        return 404, {"error": "That IPA is not in the library."}
    platform = _download_platform(platform)
    chosen = _chosen_store_version(app, version_id, platform)
    ready = _decrypted_versions(app, platform).get(chosen["versionString"])
    for item in _user_app_requests(user, app):
        if str(item.get("versionId") or "") != chosen["versionId"]:
            continue
        if _download_platform(item.get("platform")) != platform:
            continue
        if item.get("ready") and (item.get("file") or (ready and ready.get("file"))):
            return 200, {
                "ok": True,
                "status": "download",
                "file": item.get("file") or ready.get("file"),
                "jobId": item.get("jobId") or "",
                "request": item,
            }
        if item.get("status") == "waiting":
            return 200, {"ok": True, "status": "waiting", "request": item}
        if item.get("jobId") and item.get("status") not in ("failed", "cancelled", "denied"):
            return 200, {"ok": True, "status": "queued", "jobId": item.get("jobId"), "request": item}
    unlimited = is_site_staff(user)
    left = free_decrypts_left(user)
    extra = 0
    try:
        extra = int((ready or {}).get("size") or chosen.get("size") or 0)
    except (TypeError, ValueError):
        extra = 0
    if ready and ready.get("file") and (unlimited or not decrypt_quota_block(user, extra)):
        cached = dict(chosen)
        cached["size"] = extra
        item = add_decrypt_request(
            user,
            chosen["trackName"] or chosen["adamId"],
            status="completed",
            job_id=str(ready.get("jobId") or ""),
            consume=not unlimited,
            app=cached,
        )
        _set_request_file(user, item.get("id") or "", str(ready.get("file") or ""), extra)
        return 200, {
            "ok": True,
            "status": "download",
            "file": ready["file"],
            "jobId": ready.get("jobId") or "",
            "request": item,
            "unlimited": unlimited,
            "freeDecryptsLeft": free_decrypts_left(user),
        }
    if unlimited or not decrypt_quota_block(user, extra):
        bot = bot_capacity()
        if not bot.get("available"):
            return 409, {"error": "The bot is not available to queue this request.", "botAvailable": False}
        queued = queue_owner_decrypt(chosen)
        item = add_decrypt_request(
            user,
            chosen["trackName"] or chosen["adamId"],
            status="queued",
            job_id=queued["jobId"],
            consume=not unlimited,
            app=chosen,
        )
        return 200, {
            "ok": True,
            "status": "queued",
            "jobId": queued["jobId"],
            "request": item,
            "unlimited": unlimited,
            "freeDecryptsLeft": free_decrypts_left(user),
        }
    item = add_decrypt_request(
        user,
        chosen["trackName"] or chosen["adamId"],
        status="waiting",
        app=chosen,
    )
    handle = _approval_locked()
    try:
        data = _approvals_load()
        data["requests"].insert(0, {
            "id": item["id"],
            "userId": int(user.get("id") or 0),
            "username": str(user.get("username") or ""),
            "appId": chosen["appId"],
            "adamId": chosen["adamId"],
            "bundleId": chosen["bundleId"],
            "trackName": chosen["trackName"],
            "artworkUrl": chosen["artworkUrl"],
            "versionId": chosen["versionId"],
            "versionString": chosen["versionString"],
            "platform": platform,
            "testflightInvite": str(chosen.get("testflightInvite") or ""),
            "status": "waiting",
            "at": int(time.time()),
            "jobId": "",
        })
        data["requests"] = data["requests"][:200]
        _approvals_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    return 200, {"ok": True, "status": "waiting", "request": item}


def list_decrypt_approvals() -> list:
    handle = _approval_locked()
    try:
        data = _approvals_load()
        return [row for row in data["requests"] if row.get("status") == "waiting"]
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _set_request_file(user: dict, request_id: str, file_url: str, size: int = 0) -> None:
    request_id = str(request_id or "").strip()
    file_url = str(file_url or "").strip()
    if not request_id or not file_url:
        return
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        for item in row.get("requests") or []:
            if isinstance(item, dict) and str(item.get("id") or "") == request_id:
                item["file"] = file_url
                item["status"] = "completed"
                if size > 0:
                    item["size"] = int(size)
                break
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _set_user_request_status(user_id: int, request_id: str, status: str, job_id: str = "") -> None:
    handle = _login_locked()
    try:
        data = _login_load()
        row = (data.get("accounts") or {}).get(str(int(user_id)))
        if not isinstance(row, dict):
            return
        for item in row.get("requests") or []:
            if isinstance(item, dict) and str(item.get("id") or "") == request_id:
                item["status"] = status
                if job_id:
                    item["jobId"] = job_id
                break
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def decide_decrypt_approval(request_id: str, approve: bool) -> tuple:
    request_id = str(request_id or "").strip()
    handle = _approval_locked()
    try:
        data = _approvals_load()
        row = next((item for item in data["requests"] if str(item.get("id") or "") == request_id), None)
        if not row or row.get("status") != "waiting":
            return 404, {"error": "That request is not waiting."}
        if not approve:
            row["status"] = "denied"
            _approvals_save(data)
            user_id = int(row.get("userId") or 0)
        else:
            chosen = {
                "adamId": str(row.get("adamId") or ""),
                "bundleId": str(row.get("bundleId") or ""),
                "trackName": str(row.get("trackName") or ""),
                "artworkUrl": str(row.get("artworkUrl") or ""),
                "versionString": str(row.get("versionString") or ""),
                "versionId": str(row.get("versionId") or ""),
                "platform": _download_platform(row.get("platform")),
                "testflightInvite": str(row.get("testflightInvite") or ""),
            }
            user_id = int(row.get("userId") or 0)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    if not approve:
        if user_id > 0:
            _set_user_request_status(user_id, request_id, "denied")
        return 200, {"ok": True, "status": "denied"}
    current = dict(_DECRYPT_REQUESTER.get() or {})
    current["userId"] = str(user_id or "")
    current["username"] = str(row.get("username") or current.get("username") or "")
    _DECRYPT_REQUESTER.set(current)
    bot = bot_capacity()
    if not bot.get("available"):
        return 409, {"error": "The bot is not available to queue this request."}
    queued = queue_owner_decrypt(chosen)
    handle = _approval_locked()
    try:
        data = _approvals_load()
        for item in data["requests"]:
            if str(item.get("id") or "") == request_id:
                item["status"] = "approved"
                item["jobId"] = queued["jobId"]
                break
        _approvals_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()
    if user_id > 0:
        _set_user_request_status(user_id, request_id, "queued", queued["jobId"])
    return 200, {"ok": True, "status": "queued", "jobId": queued["jobId"]}


def admin_version_lookup(query: str, platform: str = "iphone") -> tuple:
    query = str(query or "").strip()
    platform = _download_platform(platform)
    if not query:
        return 400, {"error": "Paste an App Store URL or app name."}
    try:
        app = resolve_request_app(query, platform)
    except ValueError as exc:
        return 400, {"error": str(exc)}
    decrypted = _decrypted_versions({
        "bundleId": app.get("bundleId") or "",
        "title": app.get("trackName") or "",
        "name": app.get("trackName") or "",
    }, platform)
    versions = []
    for row in app.get("versions") or []:
        version = str(row.get("versionString") or "")
        ready = decrypted.get(version) or {}
        versions.append({
            "versionString": version,
            "versionId": str(row.get("versionId") or ""),
            "releaseDate": str(row.get("releaseDate") or ""),
            "isCurrent": bool(row.get("isCurrent")),
            "decrypted": bool(ready.get("file")),
            "file": str(ready.get("file") or ""),
        })
    return 200, {
        "ok": True,
        "app": {
            "adamId": app["adamId"],
            "trackName": app["trackName"],
            "artworkUrl": app["artworkUrl"],
            "bundleId": app["bundleId"],
            "testflightInvite": app.get("testflightInvite") or "",
        },
        "versions": versions,
    }


def admin_push_decrypt(query: str, version_id: str, platform: str = "iphone") -> tuple:
    platform = _download_platform(platform)
    status, payload = admin_version_lookup(query, platform)
    if status != 200:
        return status, payload
    version_id = str(version_id or "").strip()
    chosen_row = next((row for row in payload["versions"] if row.get("versionId") == version_id), None)
    if not chosen_row:
        return 400, {"error": "Choose a version before pushing it to the phone."}
    if chosen_row.get("decrypted") and chosen_row.get("file"):
        return 200, {"ok": True, "status": "download", "file": chosen_row["file"], "versionString": chosen_row["versionString"]}
    bot = bot_capacity()
    if not bot.get("available"):
        return 409, {"error": "The phone worker is not available.", "botAvailable": False}
    app = payload["app"]
    queued = queue_owner_decrypt({
        "adamId": app["adamId"],
        "bundleId": app.get("bundleId") or "",
        "trackName": app.get("trackName") or "",
        "artworkUrl": app.get("artworkUrl") or "",
        "versionString": chosen_row.get("versionString") or "",
        "versionId": chosen_row.get("versionId") or "",
        "platform": platform,
        "testflightInvite": app.get("testflightInvite") or "",
    })
    return 200, {
        "ok": True,
        "status": "queued",
        "jobId": queued["jobId"],
        "versionString": chosen_row.get("versionString") or "",
        "trackName": app.get("trackName") or "",
    }


def add_decrypt_request(
    user: dict,
    query: str,
    status: str = "requested",
    job_id: str = "",
    consume: bool = False,
    app: dict | None = None,
) -> dict:
    query = str(query or "").strip()
    if not query:
        raise ValueError("query_required")
    app = app if isinstance(app, dict) else {}
    item = {
        "id": secrets.token_hex(6),
        "query": query[:300],
        "at": int(time.time()),
        "status": status,
        "jobId": job_id,
        "trackName": str(app.get("trackName") or ""),
        "artworkUrl": str(app.get("artworkUrl") or ""),
        "versionString": str(app.get("versionString") or ""),
        "versionId": str(app.get("versionId") or ""),
        "platform": _download_platform(app.get("platform")),
        "adamId": str(app.get("adamId") or ""),
        "appId": str(app.get("appId") or ""),
        "testflightInvite": str(app.get("testflightInvite") or ""),
        "size": int(app.get("size") or 0),
    }
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        requests = list(row.get("requests") or [])
        requests.insert(0, item)
        row["requests"] = requests[:40]
        if consume:
            row["freeDecryptsUsed"] = int(row.get("freeDecryptsUsed") or 0) + 1
            stamps = _decrypt_ats(row)
            stamps.append(int(time.time()))
            row["freeDecryptAts"] = stamps[-40:]
        _login_save(data)
        return item
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def set_library_app(user: dict, app_id: str, add: bool) -> list:
    app_id = str(app_id or "").strip()
    if not app_id:
        raise ValueError("app_required")
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        library = [item for item in (row.get("library") or []) if item != app_id]
        if add:
            library.insert(0, app_id)
        row["library"] = library[:50]
        _login_save(data)
        return list(row["library"])
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def issue_library_token(user: dict) -> str:
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        if not row.get("libraryToken"):
            row["libraryToken"] = "ILIB-" + secrets.token_hex(8).upper()
        _login_save(data)
        return str(row["libraryToken"])
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def set_account_password(user: dict, password: str) -> None:
    password = str(password or "")
    if len(password) < 8:
        raise ValueError("password_short")
    handle = _login_locked()
    try:
        data = _login_load()
        row = _account_for(data, user)
        row["password"] = _hash_password(password)
        _login_save(data)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def login_with_password(login_id: str, password: str) -> tuple:
    login_id = str(login_id or "").strip().lstrip("@")
    password = str(password or "")
    if not login_id or not password:
        return 400, {"error": "login_required"}, None
    now = int(time.time())
    handle = _login_locked()
    try:
        data = _login_load()
        _prune_logins(data, now)
        match = None
        for row in (data.get("accounts") or {}).values():
            if not isinstance(row, dict):
                continue
            names = {
                str(row.get("loginId") or "").lower(),
                str((row.get("user") or {}).get("username") or "").lower(),
            }
            if login_id.lower() in names and _password_ok(str(row.get("password") or ""), password):
                match = row
                break
        if not match:
            return 401, {"error": "unauthorized"}, None
        user = match.get("user") if isinstance(match.get("user"), dict) else {}
        if not user_in_site_channel(int(user.get("id") or 0)):
            return 403, {
                "error": "Join the channel before signing in.",
                "joinUrl": SITE_JOIN_URL,
            }, None
        session_id = secrets.token_hex(16)
        data.setdefault("sessions", {})[session_id] = {"user": user, "expires": now + SESSION_TTL_S}
        _login_save(data)
        return 200, {"status": "ok", "user": user}, _session_cookie(session_id)
    finally:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        handle.close()


def _is_apple_testflight_store(result: dict) -> bool:
    track = str((result or {}).get("trackId") or "").strip()
    bundle = str((result or {}).get("bundleId") or "").strip().lower()
    return track == "899247664" or bundle == "com.apple.testflight"


def _row_is_apple_testflight(row: dict) -> bool:
    bundle = str((row or {}).get("bundleId") or "").strip().lower()
    title = str((row or {}).get("title") or "").strip().lower()
    return bundle == "com.apple.testflight" or title == "testflight"


def _itunes_result(bundle_id: str, title: str) -> dict:
    query = ""
    if bundle_id:
        query = (
            "https://itunes.apple.com/lookup?country=us&bundleId="
            + urllib.parse.quote(bundle_id)
        )
    elif title:
        query = (
            "https://itunes.apple.com/search?country=us&entity=software&limit=8&term="
            + urllib.parse.quote(title)
        )
    if not query:
        return {}
    try:
        with urllib.request.urlopen(query, timeout=6) as resp:
            payload = json.loads(resp.read().decode() or "{}")
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError, OSError):
        return {}
    results = payload.get("results") if isinstance(payload, dict) else None
    if not isinstance(results, list) or not results:
        return {}
    for item in results:
        if not isinstance(item, dict):
            continue
        if _is_apple_testflight_store(item):
            # A beta title contains TestFlight, and the first hit is often Apple's TestFlight app.
            want = title.strip().lower()
            if want not in ("testflight", "testflight beta") and not want.startswith("testflight "):
                continue
        if title and not bundle_id and not _title_search_matches(title, item):
            continue
        return item
    return {}


def _title_search_matches(title: str, result: dict) -> bool:
    skip = {
        "for", "the", "and", "app", "ios", "tvos", "ipados", "watchos", "visionos",
        "testflight", "beta", "apple",
    }
    words = [
        word for word in re.findall(r"[a-z0-9]+", title.lower())
        if len(word) > 2 and word not in skip
    ]
    if not words:
        return True
    blob = " ".join([
        str(result.get("trackName") or ""),
        str(result.get("bundleId") or ""),
    ]).lower()
    return words[0] in blob


def _https_list(values: object) -> list:
    out = []
    if not isinstance(values, list):
        return out
    for item in values:
        url = _https_icon(item)
        if url and url not in out:
            out.append(url)
    return out


def _store_record(result: dict) -> dict:
    if not isinstance(result, dict) or not result:
        return {}
    genres = result.get("genres") if isinstance(result.get("genres"), list) else []
    genre = str(result.get("primaryGenreName") or (genres[0] if genres else "") or "").strip()
    track_id = result.get("trackId")
    try:
        track_id = int(track_id)
    except (TypeError, ValueError):
        track_id = 0
    rating = result.get("averageUserRating")
    try:
        rating = round(float(rating), 2) if rating is not None else None
    except (TypeError, ValueError):
        rating = None
    rating_count = result.get("userRatingCount")
    try:
        rating_count = int(rating_count) if rating_count is not None else 0
    except (TypeError, ValueError):
        rating_count = 0
    store_size = result.get("fileSizeBytes")
    try:
        store_size = int(store_size) if store_size not in (None, "") else 0
    except (TypeError, ValueError):
        store_size = 0
    store_url = str(result.get("trackViewUrl") or "").strip()
    if not store_url.startswith("https://"):
        store_url = ""
    screenshots = _https_list(result.get("screenshotUrls")) + _https_list(result.get("ipadScreenshotUrls"))
    devices = []
    for item in result.get("supportedDevices") or []:
        name = str(item or "")
        family = ""
        if name.startswith("iPhone"):
            family = "iPhone"
        elif name.startswith("iPad"):
            family = "iPad"
        elif name.startswith("iPod"):
            family = "iPod"
        if family and family not in devices:
            devices.append(family)
    return {
        "icon": _https_icon(result.get("artworkUrl512") or result.get("artworkUrl100") or ""),
        "bundleId": str(result.get("bundleId") or "").strip(),
        "trackId": track_id,
        "seller": str(result.get("artistName") or result.get("sellerName") or "").strip(),
        "genre": genre,
        "rating": rating,
        "ratingCount": rating_count,
        "screenshots": screenshots[:10],
        "minOs": str(result.get("minimumOsVersion") or "").strip(),
        "storeUrl": store_url,
        "storeSize": store_size,
        "releaseNotes": str(result.get("releaseNotes") or "").strip(),
        "devices": devices,
    }


def _store_for(row: dict, cache: dict) -> dict:
    bundle_id = str(row.get("bundleId") or "").strip()
    title = str(row.get("title") or "").strip()
    track_id = str(row.get("trackId") or "").strip()
    key = track_id or bundle_id or title.lower()
    if not key:
        return {}
    cached = cache.get(key)
    if isinstance(cached, dict) and cached.get("miss") and time.time() - float(cached.get("at") or 0) < STORE_MISS_TTL_S:
        return {}
    if isinstance(cached, dict) and (cached.get("trackId") or cached.get("genre") or cached.get("seller")) and "releaseNotes" in cached:
        cached_is_testflight = _is_apple_testflight_store(cached)
        if cached_is_testflight and not _row_is_apple_testflight(row):
            cached = None
        elif not track_id or str(cached.get("trackId") or "") == track_id:
            return cached
    if track_id.isdigit() and not (track_id == "899247664" and not _row_is_apple_testflight(row)):
        record = _store_record(_itunes_result_by_id(track_id))
    else:
        record = _store_record(_itunes_result(bundle_id, title))
    if record and _is_apple_testflight_store(record) and not _row_is_apple_testflight(row):
        record = {}
    if not record and isinstance(cached, str) and cached:
        record = {"icon": cached}
    if record:
        cache[key] = record
        alias = str(record.get("bundleId") or "").strip()
        if alias and alias != key:
            cache[alias] = record
    else:
        # A TestFlight-only app has no App Store record. Remember the miss so
        # every library request does not wait on the same empty lookup again.
        cache[key] = {"miss": True, "at": time.time()}
    return record


def _apply_store(row: dict, cache: dict) -> None:
    store = _store_for(row, cache)
    if not row.get("icon"):
        row["icon"] = _https_icon(store.get("icon"))
    if not row.get("bundleId") and store.get("bundleId"):
        row["bundleId"] = store.get("bundleId")
    row["seller"] = str(store.get("seller") or row.get("seller") or "")
    row["genre"] = str(store.get("genre") or row.get("genre") or "")
    row["trackId"] = int(store.get("trackId") or row.get("trackId") or 0)
    row["rating"] = store.get("rating")
    row["ratingCount"] = int(store.get("ratingCount") or 0)
    row["screenshots"] = list(store.get("screenshots") or [])
    row["minOs"] = str(store.get("minOs") or "")
    row["storeUrl"] = str(store.get("storeUrl") or "")
    row["storeSize"] = int(store.get("storeSize") or 0)
    row["releaseNotes"] = str(store.get("releaseNotes") or "")
    row["devices"] = list(store.get("devices") or [])


def library_apps() -> list:
    merged = []
    for app in load_apps():
        if not isinstance(app, dict):
            continue
        row = _prepare_library_row(dict(app))
        row.setdefault("source", "telegram")
        job_match = re.fullmatch(r"job[_ ]([A-Za-z0-9]+)", str(row.get("title") or "").strip())
        if job_match:
            named = _job_track_name("job_" + job_match.group(1))
            if named:
                row["title"] = named
        merged.append(row)
    for row in web_decrypt_apps():
        merged.append(_prepare_library_row(dict(row)))
    merged.sort(key=lambda row: int(row.get("date") or 0), reverse=True)
    cache = load_json(ICON_CACHE, {})
    if not isinstance(cache, dict):
        cache = {}
    before = json.dumps(cache, sort_keys=True)
    # Fill App Store ids before dedupe. Channel posts often only have a caption
    # title, so collapsing on title alone misses the matching web decrypt row.
    for row in merged:
        _apply_store(row, cache)
        current = str(row.get("platform") or "").strip().lower()
        if current not in ("appletv", "visionos", "ipad", "watchos", "iphone"):
            row["platform"] = _library_platform(row)
        if not row.get("icon"):
            row["icon"] = _library_ipa_icon_url(row)
        if row.get("testflight") and not str(row.get("storeUrl") or "").strip():
            invite = _testflight_invite_for_row(row)
            if invite:
                row["storeUrl"] = invite
                row["testflightInvite"] = invite
    picked = {}
    order = []
    alias = {}

    def _canon(key: str) -> str:
        seen = set()
        while key in alias and key not in seen:
            seen.add(key)
            key = alias[key]
        return key

    for row in merged:
        keys = _dedupe_aliases(row)
        primary = keys[0]
        existing = None
        for key in keys:
            candidate = _canon(key)
            if candidate in picked:
                existing = candidate
                break
        if existing is None:
            picked[primary] = row
            order.append(primary)
            for key in keys:
                alias[key] = primary
            continue
        current = picked[existing]
        # Same app from the channel and a web decrypt: keep the richer row.
        if not current.get("icon") and row.get("icon"):
            picked[existing] = row
            current = picked[existing]
        if not current.get("bundleId") and row.get("bundleId"):
            current["bundleId"] = row.get("bundleId")
        if not (current.get("trackId") or current.get("adamId")) and (row.get("trackId") or row.get("adamId")):
            current["trackId"] = row.get("trackId") or row.get("adamId")
        if not current.get("file") and row.get("file"):
            current["file"] = row.get("file")
        target = existing
        if primary.startswith(("id:", "bundle:")) and existing.startswith("title:"):
            picked[primary] = current
            del picked[existing]
            order[order.index(existing)] = primary
            alias[existing] = primary
            target = primary
        for key in keys:
            alias[key] = target
    if json.dumps(cache, sort_keys=True) != before:
        try:
            save_json(ICON_CACHE, cache)
        except OSError:
            pass
    return [picked[key] for key in order]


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
    if "no longer on the app store" in d or "temporarily unavailable" in d:
        return "unavailable"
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
    r"^(?:(?:FD|IL|DB)-[0-9A-Z]{6}-[0-9A-Z]{2}|(?:AS|UNL)-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2})$",
    re.I,
)


def canonical_license_code(code: str) -> str:
    key = str(code or "").strip().upper()
    match = re.fullmatch(r"(?:FD|IL|DB)-([0-9A-Z]{6})-([0-9A-Z]{2})", key)
    if match:
        return f"FD-{match.group(1)}-{match.group(2)}"
    return key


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
        "code": canonical_license_code(job.get("code") or ""),
        "claimedBy": canonical_license_code(job.get("claimedBy") or "") or None,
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


def web_decrypt_queue_events() -> list[dict]:
    """Earlier website decrypt requests, including ones stored before request logs."""
    raw, error = _read_license_db()
    if raw is None or error:
        return []
    events = raw.get("events") if isinstance(raw.get("events"), dict) else {}
    owners = account_job_owners()
    out = []
    seen = set()
    for rows in events.values():
        if not isinstance(rows, list):
            continue
        for row in rows:
            if not isinstance(row, dict):
                continue
            message = str(row.get("message") or "")
            if not message.startswith("Web decrypt queued"):
                continue
            meta = row.get("meta") if isinstance(row.get("meta"), dict) else {}
            job_id = str(meta.get("jobId") or "")
            if not job_id or job_id in seen:
                continue
            seen.add(job_id)
            owner = owners.get(job_id) or {}
            title = message.split("·", 1)[-1].strip() if "·" in message else message
            out.append({
                "at": row.get("at") or "",
                "kind": "web_decrypt",
                "username": str(owner.get("username") or ""),
                "chatId": owner.get("userId") or "",
                "title": title,
                "text": "WEB DECRYPT · " + title,
                "jobId": job_id,
                "ip": str(row.get("ip") or ""),
                "userAgent": "",
            })
    return out


def web_decrypt_log_events() -> list[dict]:
    raw, error = _read_license_db()
    if raw is None or error:
        return web_decrypt_queue_events()
    rows = raw.get("webDecryptLogs") if isinstance(raw.get("webDecryptLogs"), list) else []
    events = []
    for row in rows[:200]:
        if not isinstance(row, dict):
            continue
        action = str(row.get("action") or "queued")
        if action == "downloaded":
            kind = "web_decrypt_download"
            label = "WEB DOWNLOAD"
        elif action == "rejected":
            kind = "web_decrypt_fail"
            label = "WEB DECRYPT FAIL"
        else:
            kind = "web_decrypt"
            label = "WEB DECRYPT"
        title = str(row.get("trackName") or row.get("adamId") or "App")
        version = str(row.get("versionString") or "")
        text = label + " · " + title + ((" · " + version) if version else "")
        if row.get("reason"):
            text += " · " + str(row.get("reason"))
        chat_id = row.get("userId")
        events.append({
            "at": row.get("at") or "",
            "kind": kind,
            "username": str(row.get("username") or ""),
            "chatId": int(chat_id) if str(chat_id or "").isdigit() else chat_id,
            "title": title,
            "text": text,
            "version": version,
            "jobId": str(row.get("jobId") or ""),
            "adam": str(row.get("adamId") or ""),
            "ip": str(row.get("ip") or ""),
            "userAgent": str(row.get("userAgent") or ""),
            "pathLabel": str(row.get("source") or ""),
        })
    logged_jobs = {str(row.get("jobId") or "") for row in events}
    for row in web_decrypt_queue_events():
        if row.get("jobId") not in logged_jobs:
            events.append(row)
    return events


ACCESS_LOG = Path(os.environ.get("IPALORE_ACCESS_LOG") or "/var/log/nginx/access.log")
_ACCESS_RE = re.compile(
    r'^(\S+) \S+ \S+ \[([^\]]+)\] "(\S+) ([^"]*?) HTTP/[^"]*" (\d+)'
)


_JOB_IN_PATH = re.compile(r"(job_[A-Za-z0-9_]+)")


def account_job_owners() -> dict[str, dict]:
    """Telegram account that requested each web decrypt job, from saved logins."""
    data = load_json(WEB_LOGIN_FILE, {})
    accounts = data.get("accounts") if isinstance(data, dict) else {}
    owners: dict[str, dict] = {}
    if not isinstance(accounts, dict):
        return owners
    for row in accounts.values():
        if not isinstance(row, dict):
            continue
        user = row.get("user") if isinstance(row.get("user"), dict) else {}
        username = str(user.get("username") or row.get("loginId") or "").strip()
        user_id = str(user.get("id") or "").strip()
        if not username and not user_id:
            continue
        owner = {"username": username, "userId": user_id}
        for item in row.get("requests") or []:
            if not isinstance(item, dict):
                continue
            job_id = str(item.get("jobId") or "").strip()
            if job_id:
                owners[job_id] = owner
        for job_id in row.get("library") or []:
            job_id = str(job_id or "").strip()
            if job_id and job_id not in owners:
                owners[job_id] = owner
    return owners


def _hit_kind(path_only: str, method: str = "GET") -> str:
    if path_only.startswith("/v1/jobs") or path_only in ("/v1/worker/heartbeat", "/v1/actions"):
        return "worker"
    # Status polls of an existing job are not a new decrypt request.
    if path_only == "/v1/web/decrypt" and method.upper() == "POST":
        return "decrypt"
    if path_only.startswith("/v1/web/decrypt/") and path_only.endswith("/download"):
        return "download"
    if (
        path_only.startswith("/api/guest")
        or path_only in (
            "/api/account/app-version",
            "/api/account/request",
            "/api/account/request-retry",
        )
    ):
        return "decrypt"
    if path_only.startswith("/api/") or path_only.startswith("/v1/"):
        return "api"
    return "page"


def website_hit_log(limit: int = 400) -> dict:
    """Recent nginx requests, newest first. Query strings are omitted.

    Phone polling fills the newest requests, so page hits are also kept
    from a longer slice of the access log.
    """
    empty = {"recent": [], "pages": [], "decrypts": [], "totals": {}}
    if not ACCESS_LOG.is_file():
        return empty
    try:
        with ACCESS_LOG.open("rb") as handle:
            handle.seek(0, 2)
            size = handle.tell()
            handle.seek(max(0, size - 2_000_000))
            chunk = handle.read().decode("utf-8", "replace")
    except OSError:
        return empty
    rows = []
    for line in chunk.splitlines():
        match = _ACCESS_RE.match(line)
        if not match:
            continue
        ip, when, method, path, status = match.groups()
        path_only = path.split("?", 1)[0]
        rows.append({
            "at": when,
            "ip": ip,
            "method": method,
            "path": path_only,
            "status": int(status),
            "kind": _hit_kind(path_only, method),
        })
    rows.reverse()
    owners = account_job_owners()
    jobs = {}
    raw, error = _read_license_db()
    if raw is not None and not error and isinstance(raw.get("jobs"), dict):
        jobs = raw["jobs"]
    for row in rows:
        match = _JOB_IN_PATH.search(row["path"])
        if not match:
            continue
        job_id = match.group(1)
        owner = owners.get(job_id) or {}
        job = jobs.get(job_id) if isinstance(jobs.get(job_id), dict) else {}
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        requester = meta.get("requester") if isinstance(meta.get("requester"), dict) else {}
        row["jobId"] = job_id
        row["username"] = str(requester.get("username") or owner.get("username") or "")
        row["userId"] = str(requester.get("userId") or owner.get("userId") or "")
        row["app"] = str(meta.get("trackName") or "")
    ip_counts: dict[str, int] = {}
    kind_counts: dict[str, int] = {}
    for row in rows:
        ip_counts[row["ip"]] = ip_counts.get(row["ip"], 0) + 1
        kind_counts[row["kind"]] = kind_counts.get(row["kind"], 0) + 1
    top_ips = sorted(ip_counts.items(), key=lambda item: item[1], reverse=True)[:8]
    pages = [row for row in rows if row["kind"] == "page"][:200]
    decrypts = [row for row in rows if row["kind"] == "decrypt"][:200]
    return {
        "recent": rows[:limit],
        "pages": pages,
        "decrypts": decrypts,
        "totals": {
            "since": rows[-1]["at"] if rows else "",
            "requests": len(rows),
            "addresses": len(ip_counts),
            "pages": kind_counts.get("page", 0),
            "worker": kind_counts.get("worker", 0),
            "decrypt": kind_counts.get("decrypt", 0),
            "api": kind_counts.get("api", 0),
            "top": [{"ip": ip, "count": count} for ip, count in top_ips],
        },
    }


IP_PROFILES_FILE = Path(os.environ.get("IPALORE_IP_PROFILES") or (DATA / "ip-profiles.json"))


def _nginx_iso(when: str) -> str:
    try:
        parsed = datetime.strptime(when, "%d/%b/%Y:%H:%M:%S %z")
    except ValueError:
        return when
    return parsed.strftime("%Y-%m-%dT%H:%M:%SZ")


def _profile_touch(profile: dict, at: str) -> None:
    if not profile.get("firstSeen") or at < str(profile.get("firstSeen")):
        profile["firstSeen"] = at
    if not profile.get("lastSeen") or at > str(profile.get("lastSeen")):
        profile["lastSeen"] = at


def _empty_ip_profile(ip: str) -> dict:
    return {
        "ip": ip,
        "requests": 0,
        "pages": 0,
        "downloads": 0,
        "decrypts": 0,
        "accounts": [],
        "apps": [],
        "downloaded": [],
        "recent": [],
    }


def _profile_remember_download(profile: dict, *, job_id: str, at: str, meta: dict | None = None) -> None:
    info = dict(meta or {})
    if not info.get("trackName") and job_id:
        info.update(_web_job_meta(job_id))
    downloaded = profile.get("downloaded") if isinstance(profile.get("downloaded"), list) else []
    entry = {
        "jobId": job_id,
        "trackName": str(info.get("trackName") or ""),
        "versionString": str(info.get("versionString") or ""),
        "bundleId": str(info.get("bundleId") or ""),
        "adamId": str(info.get("adamId") or ""),
        "platform": str(info.get("platform") or ""),
        "status": "downloaded",
        "at": at,
    }
    # One row per job: keep the newest download of that IPA.
    kept = []
    for row in downloaded:
        if not isinstance(row, dict):
            continue
        if job_id and str(row.get("jobId") or "") == job_id:
            older = str(row.get("at") or "")
            if older and (not at or older > at):
                entry = dict(row)
                for key, value in (
                    ("trackName", info.get("trackName")),
                    ("versionString", info.get("versionString")),
                    ("bundleId", info.get("bundleId")),
                    ("adamId", info.get("adamId")),
                    ("platform", info.get("platform")),
                ):
                    if value and not entry.get(key):
                        entry[key] = value
            continue
        kept.append(row)
    kept.insert(0, entry)
    profile["downloaded"] = kept[:80]


def _enrich_profile_hits(profile: dict, jobs: dict[str, dict]) -> None:
    recent = profile.get("recent") if isinstance(profile.get("recent"), list) else []
    for hit in recent:
        if not isinstance(hit, dict):
            continue
        path = str(hit.get("path") or "")
        job_id = str(hit.get("jobId") or "") or _download_job_id(path)
        if not job_id:
            continue
        info = _web_job_meta(job_id, jobs)
        if not info:
            continue
        hit["jobId"] = job_id
        if path.endswith("/download"):
            hit["kind"] = "download"
        for key in ("trackName", "versionString", "bundleId", "adamId", "platform"):
            if not hit.get(key) and info.get(key):
                hit[key] = info[key]
        if hit.get("kind") == "download":
            _profile_remember_download(
                profile,
                job_id=job_id,
                at=str(hit.get("at") or ""),
                meta=info,
            )
    downloaded = profile.get("downloaded") if isinstance(profile.get("downloaded"), list) else []
    for row in downloaded:
        if not isinstance(row, dict):
            continue
        job_id = str(row.get("jobId") or "")
        info = _web_job_meta(job_id, jobs)
        if not info:
            continue
        for key in ("trackName", "versionString", "bundleId", "adamId", "platform"):
            if not row.get(key) and info.get(key):
                row[key] = info[key]
    profile["downloaded"] = downloaded[:80]
    profile["downloads"] = max(int(profile.get("downloads") or 0), len(downloaded))


def ip_profiles() -> list[dict]:
    """Keep one profile per address, updated from new access-log lines and decrypt jobs."""
    jobs_index = _web_jobs_index()
    with LOCK:
        stored = load_json(IP_PROFILES_FILE, {})
        if not isinstance(stored, dict):
            stored = {}
        profiles = stored.get("profiles") if isinstance(stored.get("profiles"), dict) else {}
        offset = int(stored.get("accessOffset") or 0)
        if ACCESS_LOG.is_file():
            size = ACCESS_LOG.stat().st_size
            if size < offset:
                offset = 0
            with ACCESS_LOG.open("rb") as handle:
                handle.seek(offset)
                chunk = handle.read().decode("utf-8", "replace")
                offset = handle.tell()
            lines = chunk.splitlines()
            if chunk and not chunk.endswith("\n"):
                offset -= len(lines[-1].encode("utf-8", "replace"))
                lines = lines[:-1]
            for line in lines:
                match = _ACCESS_RE.match(line)
                if not match:
                    continue
                ip, when, method, path, status = match.groups()
                path_only = path.split("?", 1)[0]
                at = _nginx_iso(when)
                profile = profiles.get(ip) if isinstance(profiles.get(ip), dict) else _empty_ip_profile(ip)
                profile["requests"] = int(profile.get("requests") or 0) + 1
                kind = _hit_kind(path_only, method)
                if kind == "page":
                    profile["pages"] = int(profile.get("pages") or 0) + 1
                job_id = _download_job_id(path_only)
                app = _web_job_meta(job_id, jobs_index) if job_id else {}
                if kind == "download" or job_id:
                    profile["downloads"] = int(profile.get("downloads") or 0) + 1
                    _profile_remember_download(profile, job_id=job_id, at=at, meta=app)
                _profile_touch(profile, at)
                recent = profile.get("recent") if isinstance(profile.get("recent"), list) else []
                hit = {
                    "at": at,
                    "method": method,
                    "path": path_only,
                    "status": int(status),
                    "kind": kind,
                }
                if job_id:
                    hit["jobId"] = job_id
                    hit["trackName"] = str(app.get("trackName") or "")
                    hit["versionString"] = str(app.get("versionString") or "")
                    hit["bundleId"] = str(app.get("bundleId") or "")
                    hit["adamId"] = str(app.get("adamId") or "")
                    hit["platform"] = str(app.get("platform") or "")
                recent.insert(0, hit)
                profile["recent"] = recent[:40]
                profiles[ip] = profile
        for row in web_decrypt_history():
            ip = str(row.get("ip") or "").strip()
            if not ip:
                continue
            profile = profiles.get(ip) if isinstance(profiles.get(ip), dict) else _empty_ip_profile(ip)
            job_id = str(row.get("jobId") or "")
            kind = str(row.get("kind") or "")
            if kind == "job":
                apps = profile.get("apps") if isinstance(profile.get("apps"), list) else []
                if job_id and not any(str(app.get("jobId") or "") == job_id for app in apps if isinstance(app, dict)):
                    apps.insert(0, {
                        "jobId": job_id,
                        "trackName": str(row.get("trackName") or ""),
                        "versionString": str(row.get("versionString") or ""),
                        "bundleId": str(row.get("bundleId") or ""),
                        "adamId": str(row.get("adamId") or ""),
                        "platform": str(row.get("platform") or ""),
                        "status": str(row.get("status") or ""),
                        "at": str(row.get("at") or ""),
                    })
                profile["apps"] = apps[:80]
                profile["decrypts"] = len(profile["apps"])
            elif kind == "downloaded":
                _profile_remember_download(
                    profile,
                    job_id=job_id,
                    at=str(row.get("at") or ""),
                    meta={
                        "trackName": row.get("trackName") or "",
                        "versionString": row.get("versionString") or "",
                        "bundleId": row.get("bundleId") or "",
                        "adamId": row.get("adamId") or "",
                        "platform": row.get("platform") or "",
                    },
                )
                profile["downloads"] = max(int(profile.get("downloads") or 0), len(profile.get("downloaded") or []))
            account = str(row.get("username") or "")
            accounts = profile.get("accounts") if isinstance(profile.get("accounts"), list) else []
            if account and account not in accounts:
                accounts.append(account)
            profile["accounts"] = accounts
            _profile_touch(profile, str(row.get("at") or ""))
            profiles[ip] = profile
        for profile in profiles.values():
            if isinstance(profile, dict):
                _enrich_profile_hits(profile, jobs_index)
        try:
            IP_PROFILES_FILE.parent.mkdir(parents=True, exist_ok=True)
            save_json(IP_PROFILES_FILE, {"accessOffset": offset, "profiles": profiles})
        except OSError:
            pass
    rows = [row for row in profiles.values() if isinstance(row, dict)]
    rows.sort(key=lambda row: str(row.get("lastSeen") or ""), reverse=True)
    return rows


HUMAN_VISITOR_FILE = Path(os.environ.get("IPALORE_HUMAN_VISITORS") or (DATA / "human-visitors.json"))
_PAGE_PATHS = {
    "/", "/app", "/apps", "/login", "/request", "/library", "/requests",
    "/settings", "/password", "/upgrade", "/redeem", "/decrypted", "/admin",
    "/diagnostics", "/imsg", "/dylibs",
}
_BOT_UA = re.compile(
    r"bot|crawl|spider|slurp|curl|wget|python|go-http|scrapy|facebookexternalhit|preview|monitor|httpclient|java/",
    re.I,
)
_ACCESS_UA_RE = re.compile(
    r'^(\S+) \S+ \S+ \[([^\]]+)\] "(\S+) ([^"]*?) HTTP/[^"]*" (\d+) \S+ "[^"]*" "([^"]*)"'
)


def _is_site_page(path_only: str) -> bool:
    return path_only in _PAGE_PATHS or path_only.endswith(".html")


def _is_human_browser(user_agent: str) -> bool:
    ua = str(user_agent or "")
    return "Mozilla/" in ua and not _BOT_UA.search(ua)


def human_visitor_stats() -> dict:
    """Unique browser visitors who loaded a site page. Bots and API polling are excluded."""
    with LOCK:
        stored = load_json(HUMAN_VISITOR_FILE, {})
        if not isinstance(stored, dict):
            stored = {}
        visitors = stored.get("visitors") if isinstance(stored.get("visitors"), dict) else {}
        offset = int(stored.get("accessOffset") or 0)
        page_views = int(stored.get("pageViews") or 0)
        today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
        today_ids = set(stored.get("todayIds") or []) if stored.get("today") == today else set()
        page_views_today = int(stored.get("pageViewsToday") or 0) if stored.get("today") == today else 0
        if ACCESS_LOG.is_file():
            size = ACCESS_LOG.stat().st_size
            if size < offset:
                offset = 0
                visitors = {}
                page_views = 0
                today_ids = set()
                page_views_today = 0
            with ACCESS_LOG.open("rb") as handle:
                handle.seek(offset)
                chunk = handle.read().decode("utf-8", "replace")
                offset = handle.tell()
            lines = chunk.splitlines()
            if chunk and not chunk.endswith("\n"):
                offset -= len(lines[-1].encode("utf-8", "replace"))
                lines = lines[:-1]
            for line in lines:
                match = _ACCESS_UA_RE.match(line)
                if not match:
                    continue
                ip, when, method, path, status, user_agent = match.groups()
                path_only = path.split("?", 1)[0]
                if method != "GET" or not _is_site_page(path_only) or not _is_human_browser(user_agent):
                    continue
                if int(status) >= 400:
                    continue
                at = _nginx_iso(when)
                row = visitors.get(ip) if isinstance(visitors.get(ip), dict) else {"firstSeen": at, "views": 0}
                row["views"] = int(row.get("views") or 0) + 1
                row["lastSeen"] = at
                if not row.get("firstSeen") or at < str(row.get("firstSeen")):
                    row["firstSeen"] = at
                visitors[ip] = row
                page_views += 1
                if at.startswith(today):
                    today_ids.add(ip)
                    page_views_today += 1
        payload = {
            "accessOffset": offset,
            "visitors": visitors,
            "pageViews": page_views,
            "today": today,
            "todayIds": sorted(today_ids),
            "pageViewsToday": page_views_today,
        }
        try:
            HUMAN_VISITOR_FILE.parent.mkdir(parents=True, exist_ok=True)
            save_json(HUMAN_VISITOR_FILE, payload)
        except OSError:
            pass
    return {
        "visitors": len(visitors),
        "pageViews": page_views,
        "visitorsToday": len(today_ids),
        "pageViewsToday": page_views_today,
    }


def web_decrypt_history() -> list[dict]:
    """Every stored web decrypt job, plus later download and reject rows."""
    raw, error = _read_license_db()
    if raw is None or error:
        return []
    jobs = raw.get("jobs") if isinstance(raw.get("jobs"), dict) else {}
    events = raw.get("events") if isinstance(raw.get("events"), dict) else {}
    ip_by_job: dict[str, str] = {}
    for rows in events.values():
        if not isinstance(rows, list):
            continue
        for row in rows:
            if not isinstance(row, dict):
                continue
            meta = row.get("meta") if isinstance(row.get("meta"), dict) else {}
            job_id = str(meta.get("jobId") or "")
            ip = str(row.get("ip") or "").strip()
            queued = "queued" in str(row.get("message") or "").lower()
            if job_id and ip and (queued or job_id not in ip_by_job):
                ip_by_job[job_id] = ip
    logs = raw.get("webDecryptLogs") if isinstance(raw.get("webDecryptLogs"), list) else []
    owners = account_job_owners()
    who_by_job: dict[str, dict] = {}
    for row in logs:
        if not isinstance(row, dict):
            continue
        job_id = str(row.get("jobId") or "")
        if job_id and job_id not in who_by_job and (row.get("username") or row.get("ip") or row.get("userId")):
            who_by_job[job_id] = row
    out = []
    for job in jobs.values():
        if not isinstance(job, dict):
            continue
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        if str(job.get("source") or "") != "web" and not meta.get("web"):
            continue
        job_id = str(job.get("id") or "")
        requester = meta.get("requester") if isinstance(meta.get("requester"), dict) else {}
        logged = who_by_job.get(job_id) or {}
        owner = owners.get(job_id) or {}
        username = str(requester.get("username") or logged.get("username") or owner.get("username") or "")
        user_id = str(requester.get("userId") or logged.get("userId") or owner.get("userId") or "")
        ip = str(requester.get("ip") or logged.get("ip") or ip_by_job.get(job_id) or "")
        status = str(job.get("status") or "")
        out.append({
            "at": str(job.get("createdAt") or job.get("updatedAt") or ""),
            "updatedAt": str(job.get("updatedAt") or ""),
            "kind": "job",
            "jobId": job_id,
            "status": status,
            "phase": str(job.get("phase") or ""),
            "trackName": str(meta.get("trackName") or ""),
            "versionString": str(meta.get("versionString") or ""),
            "platform": str(meta.get("platform") or ""),
            "adamId": str(meta.get("adamId") or ""),
            "username": username,
            "userId": user_id,
            "ip": ip,
            "userAgent": str(requester.get("userAgent") or logged.get("userAgent") or ""),
            "error": str(job.get("error") or ""),
            "source": str(requester.get("source") or logged.get("source") or ""),
        })
    job_meta = {}
    for job in jobs.values():
        if not isinstance(job, dict):
            continue
        key = str(job.get("id") or "").strip()
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        if key:
            job_meta[key] = meta
    for row in logs:
        if not isinstance(row, dict):
            continue
        action = str(row.get("action") or "")
        if action not in ("downloaded", "rejected"):
            continue
        job_id = str(row.get("jobId") or "")
        meta = job_meta.get(job_id) if isinstance(job_meta.get(job_id), dict) else {}
        out.append({
            "at": str(row.get("at") or ""),
            "updatedAt": str(row.get("at") or ""),
            "kind": action,
            "jobId": job_id,
            "status": "failed" if action == "rejected" else "downloaded",
            "phase": action,
            "trackName": str(row.get("trackName") or meta.get("trackName") or ""),
            "versionString": str(row.get("versionString") or meta.get("versionString") or ""),
            "platform": str(meta.get("platform") or ""),
            "bundleId": str(meta.get("bundleId") or ""),
            "adamId": str(row.get("adamId") or meta.get("adamId") or ""),
            "username": str(row.get("username") or ""),
            "userId": str(row.get("userId") or ""),
            "ip": str(row.get("ip") or ""),
            "userAgent": str(row.get("userAgent") or ""),
            "error": str(row.get("reason") or ""),
            "source": str(row.get("source") or ""),
        })
    out.sort(key=lambda row: str(row.get("at") or ""), reverse=True)
    return out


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
        code = canonical_license_code(install.get("code") or key or "")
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
    key = canonical_license_code(code)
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
        body["title"] = "FairDump ping"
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
        code = canonical_license_code(event.get("loreCode") or "")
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
        code = canonical_license_code(row.get("loreCode") or "")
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
    chat = _annotate_bot_identity(dict(chat))
    events = raw.get("events") if isinstance(raw.get("events"), list) else []
    cid = str(chat.get("chatId") or chat_id)
    mine = [
        e for e in events
        if isinstance(e, dict) and str(e.get("chatId") or "") == cid
    ]
    mine_sorted = list(reversed(mine[-200:]))
    for event in mine_sorted:
        if isinstance(event, dict):
            _annotate_bot_identity(event)
    lore_codes = sorted({
        canonical_license_code(e.get("loreCode") or "")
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
        events.append(_annotate_bot_identity({
            "at": now,
            "kind": "user_suspend" if suspended else "user_restore",
            "chatId": row.get("chatId"),
            "username": row.get("username") or "",
            "decrypts": int(row.get("decrypts") or 0),
            "text": row.get("suspendedReason") or ("suspended" if suspended else "restored"),
            "title": "Suspended" if suspended else "Restored",
        }))
        raw["events"] = events[-500:]
        raw["updatedAt"] = now
        save_json(STORE_BOT_STATS, raw)
        return dict(row)


DISCORD_ID_FLAG = 1 << 62


def _annotate_bot_identity(row: dict) -> dict:
    try:
        chat_id = int(row.get("chatId"))
    except (TypeError, ValueError):
        return row
    # Discord snowflakes and namespaced chat ids exceed JavaScript's safe integer range.
    row["chatId"] = str(chat_id)
    if chat_id & DISCORD_ID_FLAG:
        row["source"] = "discord"
        row["discordId"] = str(chat_id & ~DISCORD_ID_FLAG)
    else:
        row.setdefault("source", "telegram")
    return row


def _public_bot(bot: dict) -> dict:
    row = dict(bot)
    if row.get("id") is not None:
        row["id"] = str(row["id"])
    return row


def bot_stats_payload() -> dict:
    raw = load_json(STORE_BOT_STATS, {})
    bot = raw.get("bot") if isinstance(raw.get("bot"), dict) else {}
    discord_bot = raw.get("discordBot") if isinstance(raw.get("discordBot"), dict) else {}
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
        _annotate_bot_identity(row)
        chats.append(row)
    chats.sort(key=lambda c: str(c.get("lastSeenAt") or ""), reverse=True)
    # Newest first for the log feed. Web decrypt rows come from the license store.
    combined = list(events[-200:]) + web_decrypt_log_events()
    combined.sort(key=lambda row: str(row.get("at") or ""), reverse=True)
    events_sorted = attach_event_workers(combined[:200], workers_by_code)
    for event in events_sorted:
        if isinstance(event, dict):
            _annotate_bot_identity(event)
    checked_in = sorted(
        [row for row in workers_by_code.values() if row.get("lastBeatAt") or row.get("jobs")],
        key=lambda row: str(row.get("lastBeatAt") or ""),
        reverse=True,
    )
    phone = worker_summary(workers_by_code)
    return {
        "ok": True,
        "updatedAt": raw.get("updatedAt"),
        "bot": _public_bot(bot),
        "discordBot": _public_bot(discord_bot),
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
        "webDecrypts": web_decrypt_history(),
        "websiteHits": website_hit_log(),
        "ipProfiles": ip_profiles(),
        "humanVisitors": human_visitor_stats(),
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


def import_dylib_json(url: str) -> dict:
    """Load a public https JSON file for the dylib library."""
    final_url, data = fetch_repo_json(url)
    return {"url": final_url, "data": data}


def fetch_repo_json(url: str) -> tuple[str, object]:
    """Fetch a public https repo.json. Returns (final_url, parsed JSON)."""
    current = _public_https_url(url)
    opener = urllib.request.build_opener(_NoRedirect)
    for _ in range(4):
        req = urllib.request.Request(
            current,
            headers={"User-Agent": "FairDump-admin/1.0", "Accept": "application/json"},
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
            headers={"User-Agent": "FairDump/1.0", "Accept": "application/json"},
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


DECRYPT_LOG_DIR = Path(
    os.environ.get("IPALORE_DECRYPT_LOGS") or "/var/lib/ipalore-store-bot/decrypt-logs"
)
CHANNEL_CACHE_FILE = Path(
    os.environ.get("IPALORE_CHANNEL_CACHE") or "/var/lib/ipalore-store-bot/xip/channel_cache.json"
)
_SLICE_HEAD = re.compile(
    r"slice\[(\d+)\](?:\s+cpu=(0x[0-9a-fA-F]+)/(0x[0-9a-fA-F]+))?.*?cryptoff=(0x[0-9a-fA-F]+|\d+).*?cryptsize=(0x[0-9a-fA-F]+|\d+)"
    r"(?:.*?cryptid=(\d+))?(?:.*?cs=(0x[0-9a-fA-F]+)\+(0x[0-9a-fA-F]+))?",
    re.I,
)
_SLICE_RESULT = re.compile(
    r"slice\[(\d+)\].*?pages=(\d+)/(\d+).*?firstfail=kr(-?\d+)@(0x[0-9a-fA-F]+|\d+)"
    r".*?entropy\s+([0-9.]+)->([0-9.]+).*?\((\d+)\s*ms\).*?verdict\s+new=([^\s/]+)(?:/legacy=([^\s]+))?",
    re.I,
)
_SLICE_LEDGER = re.compile(
    r"slice\[(\d+)\]\s+ledger:\s+won\s+(\S+).*?attempted\s+(\d+).*?fallbacks\s+(\d+).*?skipped\s+(\d+)",
    re.I,
)
_BINARY_STATUS = re.compile(r"^binary:\s*(.+?)\s*·\s*status\s+(\S+)", re.I)


def _parse_int(value: str) -> int:
    text = str(value or "").strip().lower()
    if text.startswith("0x"):
        return int(text, 16)
    return int(text or 0)


def _page_size_for(cryptsize: int, pages_total: int) -> int:
    if pages_total <= 0 or cryptsize <= 0:
        return 16384
    if cryptsize % pages_total == 0:
        size = cryptsize // pages_total
        if size in (4096, 16384):
            return size
    for size in (16384, 4096):
        if (pages_total - 1) * size < cryptsize <= pages_total * size:
            return size
    return 16384


def parse_decrypt_diagnostics(text: str) -> dict:
    """Turn a saved decrypt log into binaries, slices, and page counts."""
    binaries: list[dict] = []
    current: dict | None = None
    pending_name = ""

    def ensure(name: str) -> dict:
        nonlocal current
        label = str(name or "").strip() or "binary"
        if current and current.get("name") == label:
            return current
        current = {"name": label, "status": "", "slices": []}
        binaries.append(current)
        return current

    for raw in str(text or "").splitlines():
        line = raw.strip()
        if not line:
            continue
        status = _BINARY_STATUS.match(line)
        if status:
            row = ensure(status.group(1))
            row["status"] = status.group(2)
            pending_name = ""
            continue
        head = _SLICE_HEAD.search(line)
        if head and "pages=" not in line:
            if pending_name:
                ensure(pending_name)
            elif current is None:
                ensure("binary")
            assert current is not None
            current["slices"].append({
                "index": int(head.group(1)),
                "cpu": head.group(2) or "",
                "cpuSubtype": head.group(3) or "",
                "cryptoff": _parse_int(head.group(4)),
                "cryptsize": _parse_int(head.group(5)),
                "cryptid": int(head.group(6) or 0),
                "codeSignOff": head.group(7) or "",
                "codeSignSize": head.group(8) or "",
                "pagesOk": 0,
                "pagesTotal": 0,
                "pageSize": 16384,
                "firstFailKr": 0,
                "firstFailOff": 0,
                "entropyBefore": 0,
                "entropyAfter": 0,
                "ms": 0,
                "verdict": "",
                "legacyVerdict": "",
                "mode": "",
                "sig": "",
                "mmap": "",
                "mremap": "",
                "mremapErrno": "",
                "changed": "",
                "codeWordsBefore": "",
                "codeWordsAfter": "",
                "attempted": "",
                "fallbacks": "",
                "skipped": "",
            })
            continue
        result = _SLICE_RESULT.search(line)
        if result and current and current["slices"]:
            index = int(result.group(1))
            slice_row = next((item for item in current["slices"] if item["index"] == index), current["slices"][-1])
            slice_row["pagesOk"] = int(result.group(2))
            slice_row["pagesTotal"] = int(result.group(3))
            slice_row["firstFailKr"] = int(result.group(4))
            slice_row["firstFailOff"] = _parse_int(result.group(5))
            slice_row["entropyBefore"] = float(result.group(6))
            slice_row["entropyAfter"] = float(result.group(7))
            slice_row["ms"] = int(result.group(8))
            slice_row["verdict"] = result.group(9)
            slice_row["legacyVerdict"] = result.group(10) or ""
            slice_row["pageSize"] = _page_size_for(int(slice_row["cryptsize"]), int(slice_row["pagesTotal"]))
            mode = re.search(r"\[DECRYPTED\]\s+(\S+)", line)
            sig = re.search(r"sig=(\S+)", line)
            mmap = re.search(r"mmap=(\S+)", line)
            remap = re.search(r"mremap=(-?\d+)\(errno\s+(-?\d+)\s+([^)]+)\)", line)
            changed = re.search(r"changed=(\d+)", line)
            words = re.search(r"code-words\s+(\d+)->(\d+)", line)
            if mode:
                slice_row["mode"] = mode.group(1).rstrip(":")
            if sig:
                slice_row["sig"] = sig.group(1)
            if mmap:
                slice_row["mmap"] = mmap.group(1)
            if remap:
                slice_row["mremap"] = remap.group(1)
                slice_row["mremapErrno"] = remap.group(2) + " " + remap.group(3)
            if changed:
                slice_row["changed"] = changed.group(1)
            if words:
                slice_row["codeWordsBefore"] = words.group(1)
                slice_row["codeWordsAfter"] = words.group(2)
            continue
        ledger = _SLICE_LEDGER.search(line)
        if ledger and current and current["slices"]:
            index = int(ledger.group(1))
            slice_row = next((item for item in current["slices"] if item["index"] == index), current["slices"][-1])
            slice_row["mode"] = slice_row.get("mode") or ledger.group(2)
            slice_row["attempted"] = ledger.group(3)
            slice_row["fallbacks"] = ledger.group(4)
            slice_row["skipped"] = ledger.group(5)
            continue
        if line in ("DECRYPT", "VERIFY", "PACK", "DONE", "EXTRACT", "SINF") or line.startswith((
            "job:", "app:", "version:", "requester:", "ip:", "Queued", "Claimed", "slice[", "path:", "verify:",
        )):
            continue
        if re.fullmatch(r"[A-Za-z0-9_./+-]+", line) and line not in ("DECRYPT", "VERIFY", "PACK", "DONE", "EXTRACT", "SINF"):
            pending_name = line
    pages_ok = 0
    pages_total = 0
    for binary in binaries:
        for slice_row in binary["slices"]:
            pages_ok += int(slice_row.get("pagesOk") or 0)
            pages_total += int(slice_row.get("pagesTotal") or 0)
    return {
        "binaries": binaries,
        "pagesOk": pages_ok,
        "pagesTotal": pages_total,
        "binaryCount": len(binaries),
    }


def _decrypt_log_token(value: str) -> str:
    return "".join(ch for ch in str(value or "") if ch.isalnum())[:40]


def _log_path_for_token(token: str) -> Path | None:
    clean = _decrypt_log_token(token)
    if not clean:
        return None
    path = DECRYPT_LOG_DIR / f"{clean}.txt"
    return path if path.is_file() else None


def _log_token_for_app(app_id: str) -> str:
    raw = str(app_id or "").strip()
    if raw.startswith("job_"):
        return _decrypt_log_token(raw)
    match = re.fullmatch(r"(-?\d+)_(\d+)", raw)
    if not match:
        return ""
    message_id = int(match.group(2))
    try:
        cache = json.loads(CHANNEL_CACHE_FILE.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return ""
    items = cache.get("items") if isinstance(cache, dict) else None
    if not isinstance(items, dict):
        return ""
    for row in items.values():
        if isinstance(row, dict) and int(row.get("messageId") or 0) == message_id:
            return _decrypt_log_token(str(row.get("logId") or ""))
    direct = _log_path_for_token(raw.replace("-", ""))
    return direct.stem if direct else ""


_MACHO_MAGICS = {
    0xFEEDFACE,
    0xFEEDFACF,
    0xCEFAEDFE,
    0xCFFAEDFE,
    0xCAFEBABE,
    0xBEBAFECA,
    0xCAFEBABF,
    0xBFBAFECA,
}
_IPA_PAGE = 16384


def _empty_slice(index: int) -> dict:
    return {
        "index": index,
        "cpu": "",
        "cpuSubtype": "",
        "cryptoff": 0,
        "cryptsize": 0,
        "cryptid": 0,
        "codeSignOff": "",
        "codeSignSize": "",
        "pagesOk": 0,
        "pagesTotal": 0,
        "pageSize": _IPA_PAGE,
        "firstFailKr": 0,
        "firstFailOff": 0,
        "entropyBefore": 0,
        "entropyAfter": 0,
        "ms": 0,
        "verdict": "",
        "legacyVerdict": "",
        "mode": "",
        "sig": "",
        "mmap": "",
        "mremap": "",
        "mremapErrno": "",
        "changed": "",
        "codeWordsBefore": "",
        "codeWordsAfter": "",
        "attempted": "",
        "fallbacks": "",
        "skipped": "",
    }


def _macho_slices(data: bytes) -> list[dict]:
    """Read FairPlay slice headers from one Mach-O or fat binary."""
    if len(data) < 8:
        return []
    magic_be = struct.unpack_from(">I", data, 0)[0]
    fat: list[tuple[int, int]] = []
    if magic_be in (0xCAFEBABE, 0xCAFEBABF):
        count = struct.unpack_from(">I", data, 4)[0]
        wide = magic_be == 0xCAFEBABF
        cursor = 8
        step = 32 if wide else 20
        for index in range(count):
            if cursor + step > len(data):
                break
            if wide:
                offset = struct.unpack_from(">Q", data, cursor + 8)[0]
            else:
                offset = struct.unpack_from(">I", data, cursor + 8)[0]
            fat.append((index, int(offset)))
            cursor += step
    else:
        fat.append((0, 0))
    slices = []
    for index, offset in fat:
        if offset < 0 or offset + 28 > len(data):
            continue
        magic = struct.unpack_from("<I", data, offset)[0]
        if magic == 0xFEEDFACF:
            header = 32
        elif magic == 0xFEEDFACE:
            header = 28
        else:
            continue
        cpu = struct.unpack_from("<i", data, offset + 4)[0]
        subtype = struct.unpack_from("<i", data, offset + 8)[0]
        ncmds = struct.unpack_from("<I", data, offset + 16)[0]
        cursor = offset + header
        crypt = None
        codesign = None
        for _ in range(ncmds):
            if cursor + 8 > len(data):
                break
            cmd, cmdsize = struct.unpack_from("<II", data, cursor)
            if cmdsize < 8 or cursor + cmdsize > len(data):
                break
            if cmd in (0x21, 0x2C) and cmdsize >= 20:
                crypt = struct.unpack_from("<III", data, cursor + 8)
            elif cmd == 0x1D and cmdsize >= 16:
                codesign = struct.unpack_from("<II", data, cursor + 8)
            cursor += cmdsize
        row = _empty_slice(index)
        row["cpu"] = f"0x{cpu & 0xFFFFFFFF:x}"
        row["cpuSubtype"] = f"0x{subtype & 0xFFFFFFFF:x}"
        if crypt:
            cryptoff, cryptsize, cryptid = crypt
            pages = (cryptsize + _IPA_PAGE - 1) // _IPA_PAGE if cryptsize else 0
            row["cryptoff"] = int(cryptoff)
            row["cryptsize"] = int(cryptsize)
            row["cryptid"] = int(cryptid)
            row["pagesTotal"] = pages
            row["pagesOk"] = pages if cryptid == 0 else 0
            row["pageSize"] = _IPA_PAGE
        if codesign:
            row["codeSignOff"] = f"0x{codesign[0]:x}"
            row["codeSignSize"] = f"0x{codesign[1]:x}"
        slices.append(row)
    return slices


def _ipa_diagnostics_binaries(ipa_path: Path) -> list[dict]:
    """Build binary and slice rows from the finished IPA."""
    binaries = []
    try:
        archive = zipfile.ZipFile(ipa_path)
    except (OSError, zipfile.BadZipFile):
        return []
    with archive:
        app_prefix = ""
        for name in archive.namelist():
            if name.startswith("Payload/") and ".app/" in name:
                app_prefix = name.split(".app/", 1)[0] + ".app/"
                break
        if not app_prefix:
            return []
        for info in archive.infolist():
            name = info.filename
            if not name.startswith(app_prefix) or name.endswith("/") or info.file_size < 28:
                continue
            try:
                with archive.open(name) as handle:
                    head = handle.read(4)
            except (OSError, zipfile.BadZipFile, RuntimeError):
                continue
            if len(head) < 4:
                continue
            magic_le = struct.unpack_from("<I", head, 0)[0]
            magic_be = struct.unpack_from(">I", head, 0)[0]
            if magic_le not in _MACHO_MAGICS and magic_be not in _MACHO_MAGICS:
                continue
            try:
                data = archive.read(name)
            except (OSError, zipfile.BadZipFile, RuntimeError):
                continue
            slices = _macho_slices(data)
            if not slices:
                continue
            encrypted = any(int(item.get("cryptsize") or 0) > 0 for item in slices)
            remaining = any(int(item.get("cryptid") or 0) != 0 for item in slices)
            if not encrypted:
                status = "plain"
            elif remaining:
                status = "encrypted"
            else:
                status = "ok"
            binaries.append({
                "name": name[len(app_prefix):],
                "status": status,
                "slices": slices,
            })
    binaries.sort(key=lambda row: (
        0 if any(int(item.get("pagesTotal") or 0) > 0 for item in row["slices"]) else 1,
        str(row.get("name") or ""),
    ))
    return binaries


def _channel_row_for_log(token: str) -> dict:
    clean = _decrypt_log_token(token)
    if not clean:
        return {}
    try:
        cache = json.loads(CHANNEL_CACHE_FILE.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    items = cache.get("items") if isinstance(cache, dict) else None
    if not isinstance(items, dict):
        return {}
    for row in items.values():
        if isinstance(row, dict) and _decrypt_log_token(str(row.get("logId") or "")) == clean:
            return row
    return {}


def _ipa_path_for_diagnostics(token: str, text: str) -> Path | None:
    names = []
    row = _channel_row_for_log(token)
    message_id = int(row.get("messageId") or 0) if row else 0
    if message_id:
        names.extend(sorted(FILES_DIR.glob(f"*_{message_id}_*.ipa")))
    job = ""
    for line in str(text or "").splitlines():
        if line.startswith("job:"):
            job = line.split(":", 1)[1].strip()
            break
    if job.startswith("job_"):
        names.extend(sorted(FILES_DIR.glob(f"*{job}*.ipa")))
    seen = set()
    found = []
    for path in names:
        if path in seen or not path.is_file():
            continue
        seen.add(path)
        found.append(path)
    if not found:
        return None
    found.sort(key=lambda path: path.stat().st_mtime, reverse=True)
    return found[0]


def _diagnostics_need_ipa(parsed: dict) -> bool:
    binaries = parsed.get("binaries") if isinstance(parsed, dict) else None
    if not isinstance(binaries, list) or not binaries:
        return False
    if int(parsed.get("pagesTotal") or 0) > 0:
        return False
    return not any(binary.get("slices") for binary in binaries if isinstance(binary, dict))


def _fill_diagnostics_from_ipa(parsed: dict, ipa_path: Path) -> dict:
    """Restore slice and page coverage when the saved log dropped those lines."""
    recovered = _ipa_diagnostics_binaries(ipa_path)
    if not recovered:
        return parsed
    by_name = {str(row.get("name") or ""): row for row in parsed.get("binaries") or [] if isinstance(row, dict)}
    merged = []
    seen = set()
    for row in recovered:
        name = str(row.get("name") or "")
        seen.add(name)
        previous = by_name.get(name)
        if previous and previous.get("status") and row.get("status") == "plain":
            row = {**row, "status": previous.get("status")}
        merged.append(row)
    for name, row in by_name.items():
        if name not in seen:
            merged.append(row)
    pages_ok = 0
    pages_total = 0
    for binary in merged:
        for slice_row in binary.get("slices") or []:
            pages_ok += int(slice_row.get("pagesOk") or 0)
            pages_total += int(slice_row.get("pagesTotal") or 0)
    return {
        "binaries": merged,
        "pagesOk": pages_ok,
        "pagesTotal": pages_total,
        "binaryCount": len(merged),
    }


def decrypt_diagnostics(app_id: str = "", log_id: str = "") -> tuple[int, dict]:
    token = _decrypt_log_token(log_id) or _log_token_for_app(app_id)
    path = _log_path_for_token(token)
    if path is None and app_id:
        path = _log_path_for_token(_log_token_for_app(app_id))
    if path is None:
        return 404, {"error": "No decryption diagnostics are saved for this app."}
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return 404, {"error": "No decryption diagnostics are saved for this app."}
    parsed = parse_decrypt_diagnostics(text)
    if _diagnostics_need_ipa(parsed):
        ipa_path = _ipa_path_for_diagnostics(path.stem, text)
        if ipa_path is not None:
            parsed = _fill_diagnostics_from_ipa(parsed, ipa_path)
    if not parsed["binaries"]:
        return 404, {"error": "This decrypt log has no page diagnostics."}
    title = ""
    version = ""
    for line in text.splitlines():
        if line.startswith("app:"):
            title = line.split(":", 1)[1].strip()
        elif line.startswith("version:"):
            version = line.split(":", 1)[1].strip()
    if not title or not version:
        row = _channel_row_for_log(path.stem)
        if not title:
            title = str(row.get("trackName") or row.get("title") or row.get("displayName") or "").strip()
        if not version:
            version = str(row.get("version") or "").strip()
    payload = {
        "ok": True,
        "title": title,
        "version": version,
        "logId": path.stem,
        **parsed,
    }
    payload.update(_diagnostics_validation(text, path.stem))
    return 200, payload


_VERIFY_LINE = re.compile(
    r"verify:\s*Mach-O\s+(\d+),\s*decrypted\s+(\d+),\s*encrypted remaining\s+(\d+)"
    r"(?:\s*·\s*entropy\s+(\S+))?",
    re.I,
)
_HOST_SUMMARY = re.compile(
    r"summary:\s*(\d+)\s+plain,\s*(\d+)\s+encrypted,\s*(\d+)\s+Mach-O",
    re.I,
)


def _job_id_from_log(text: str) -> str:
    for line in str(text or "").splitlines():
        if line.startswith("job:"):
            job = line.split(":", 1)[1].strip()
            if job.startswith("job_"):
                return job
    return ""


def _license_job(job_id: str) -> dict:
    if not job_id.startswith("job_"):
        return {}
    try:
        db = json.loads(LICENSE_DB.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    jobs = db.get("jobs") if isinstance(db, dict) else None
    if isinstance(jobs, dict) and isinstance(jobs.get(job_id), dict):
        return jobs[job_id]
    return {}


def _history_time(job: dict, prefix: str) -> str:
    for row in job.get("history") or []:
        if not isinstance(row, dict):
            continue
        message = str(row.get("message") or "")
        if message.startswith(prefix) or prefix in message:
            return str(row.get("at") or "")
    return ""


def _diagnostics_validation(text: str, token: str) -> dict:
    """Phone verify, host cryptid check, and acceptance for the diagnostics cards."""
    job = _license_job(_job_id_from_log(text))
    phone = {
        "status": "not recorded",
        "checkedAt": "",
        "summary": "",
        "raw": "",
        "machO": None,
        "decrypted": None,
        "encryptedRemaining": None,
        "entropy": "",
        "failures": [],
    }
    for line in str(text or "").splitlines():
        match = _VERIFY_LINE.search(line)
        if not match:
            continue
        remaining = int(match.group(3))
        phone = {
            "status": "clean" if remaining == 0 else "failed",
            "checkedAt": _history_time(job, "verify:"),
            "summary": line.strip(),
            "raw": line.strip(),
            "machO": int(match.group(1)),
            "decrypted": int(match.group(2)),
            "encryptedRemaining": remaining,
            "entropy": match.group(4) or "",
            "failures": [],
        }
        break
    meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
    host_raw = str(meta.get("verificationSummary") or "").strip()
    host_match = _HOST_SUMMARY.search(host_raw)
    host = {
        "status": "not recorded",
        "checkedAt": "",
        "summary": "",
        "raw": "",
        "plain": None,
        "encrypted": None,
        "machO": None,
    }
    if host_match:
        encrypted = int(host_match.group(2))
        host = {
            "status": "clean" if encrypted == 0 and str(meta.get("verification") or "") != "failed" else "failed",
            "checkedAt": _history_time(job, "VPS fetched") or str(job.get("updatedAt") or ""),
            "summary": host_raw,
            "raw": host_raw,
            "plain": int(host_match.group(1)),
            "encrypted": encrypted,
            "machO": int(host_match.group(3)),
        }
    elif str(meta.get("verification") or "") == "clean":
        host["status"] = "clean"
        host["summary"] = str(meta.get("verificationSummary") or "Host cryptid check passed")
        host["raw"] = host["summary"]
        host["checkedAt"] = str(job.get("updatedAt") or "")
    phone_ok = phone.get("status") == "clean"
    host_ok = host.get("status") == "clean"
    if phone_ok and host_ok:
        acceptance = {"status": "usable", "detail": "Phone and host cryptid checks both succeeded."}
    elif phone.get("status") == "failed" or host.get("status") == "failed":
        acceptance = {"status": "not usable", "detail": "A cryptid check reported encrypted code."}
    else:
        acceptance = {"status": "not established", "detail": "Slice diagnostics describe decryption. Usability waits on both cryptid checks."}
    timeline = []
    if phone.get("checkedAt"):
        timeline.append({"label": "Phone check", "at": phone["checkedAt"]})
    upload_at = _history_time(job, "VPS fetched") or _history_time(job, "uploaded")
    if upload_at:
        timeline.append({"label": "VPS upload", "at": upload_at})
    if host.get("checkedAt"):
        timeline.append({"label": "Host check", "at": host["checkedAt"]})
    accepted_at = _history_time(job, "uploaded · completed") or (str(job.get("updatedAt") or "") if acceptance["status"] == "usable" else "")
    if accepted_at:
        timeline.append({"label": "Package accepted", "at": accepted_at})
    return {
        "phoneValidation": phone,
        "hostValidation": host,
        "acceptance": acceptance,
        "timeline": timeline,
    }


PATCH_HELP_DIR = Path(os.environ.get("IPALORE_PATCH_HELP") or "/var/lib/ipalore-store-bot/patch-help")
PATCH_LOCK = threading.Lock()
PATCH_FIXED = "iCloud, app groups, Siri, and VPN"


def _patch_dylib() -> Path | None:
    meta_path = PATCH_HELP_DIR / "current.json"
    try:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    stored = str((meta or {}).get("storedName") or "").strip()
    if not stored or "/" in stored or stored in (".", ".."):
        return None
    path = PATCH_HELP_DIR / stored
    return path if path.is_file() else None


def _safe_library_part(value: str, fallback: str) -> str:
    text = re.sub(r"[^A-Za-z0-9._ -]+", "_", str(value or "").strip())
    text = re.sub(r"\s+", " ", text).strip(" ._")
    return text[:80] or fallback


def _library_folder(app_name: str, bundle_id: str) -> str:
    return f"{_safe_library_part(app_name, 'App')} ({_safe_library_part(bundle_id, 'unknown')})"


def _dylib_library_file(name: str) -> Path | None:
    raw = urllib.parse.unquote(str(name or "")).strip().replace("\\", "/")
    if not raw or raw.startswith("/") or raw in (".", ".."):
        return None
    parts = [part for part in raw.split("/") if part]
    if not parts or len(parts) > 3 or any(part in (".", "..") for part in parts):
        return None
    if not parts[-1].lower().endswith(".dylib"):
        return None
    if len(parts) == 3 and not re.fullmatch(r"[A-Za-z0-9._-]{1,40}", parts[1]):
        return None
    folders = (DYLIB_LIBRARY_DIR,) if len(parts) >= 2 else (DYLIB_LIBRARY_DIR, PATCH_HELP_DIR)
    for folder in folders:
        path = folder.joinpath(*parts).resolve()
        try:
            path.relative_to(folder.resolve())
        except ValueError:
            continue
        if path.is_file():
            return path
    return None


IPA_INSPECT_MAX_BYTES = 2 * 1024 * 1024 * 1024
DYLIB_INSPECT_DIR = Path(os.environ.get("IPALORE_DYLIB_INSPECT") or "/tmp/ipalore-dylib-inspect")
DYLIB_LIBRARY_DIR = Path(os.environ.get("IPALORE_DYLIB_LIBRARY") or "/var/lib/ipalore/dylib-library")
DYLIB_INSPECT_LOCK = threading.Lock()


def _safe_dylib_name(name: str) -> str | None:
    base = Path(str(name or "").replace("\\", "/")).name
    if not base or base in (".", "..") or "/" in base or "\\" in base:
        return None
    if not base.lower().endswith(".dylib"):
        return None
    return base


def extract_ipa_dylibs(ipa_path: Path, dest_dir: Path) -> list[dict]:
    dest_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    used: set[str] = set()
    with zipfile.ZipFile(ipa_path) as archive:
        for info in archive.infolist():
            member = str(info.filename or "").replace("\\", "/")
            if not member or member.endswith("/") or not member.lower().endswith(".dylib"):
                continue
            if ".." in Path(member).parts:
                continue
            base = _safe_dylib_name(member)
            if base is None:
                continue
            stored = base
            n = 2
            while stored.lower() in used:
                stored = f"{base[:-6]}-{n}.dylib"
                n += 1
            used.add(stored.lower())
            target = dest_dir / stored
            with archive.open(info) as src, target.open("wb") as out:
                shutil.copyfileobj(src, out)
            data = target.read_bytes()
            rows.append({
                "name": stored,
                "path": member,
                "size": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            })
    rows.sort(key=lambda row: row["name"].lower())
    return rows


def _download_public_https(url: str, dest: Path, max_bytes: int) -> str:
    current = _public_https_url(url)
    opener = urllib.request.build_opener(_NoRedirect)
    for _ in range(5):
        req = urllib.request.Request(
            current,
            headers={"User-Agent": "FairDump-dylib-library/1.0"},
            method="GET",
        )
        try:
            resp = opener.open(req, timeout=180)
        except urllib.error.HTTPError as exc:
            if exc.code in (301, 302, 303, 307, 308):
                location = exc.headers.get("Location")
                if not location:
                    raise ValueError("Download redirect missing Location") from exc
                current = _public_https_url(urllib.parse.urljoin(current, location))
                continue
            raise ValueError(f"Download HTTP {exc.code}") from exc
        except urllib.error.URLError as exc:
            raise ValueError(f"Download failed: {exc.reason}") from exc
        with resp:
            length = resp.headers.get("Content-Length")
            if length and int(length) > max_bytes:
                raise ValueError("IPA is too large")
            written = 0
            with dest.open("wb") as handle:
                while True:
                    chunk = resp.read(256 * 1024)
                    if not chunk:
                        break
                    written += len(chunk)
                    if written > max_bytes:
                        raise ValueError("IPA is too large")
                    handle.write(chunk)
        return current
    raise ValueError("Too many download redirects")


def inspect_ipa_dylibs(url: str) -> dict:
    token = hashlib.sha256(str(url or "").strip().encode()).hexdigest()[:24]
    dest_dir = DYLIB_INSPECT_DIR / token
    with DYLIB_INSPECT_LOCK:
        DYLIB_INSPECT_DIR.mkdir(parents=True, exist_ok=True)
        if dest_dir.exists():
            shutil.rmtree(dest_dir)
        dest_dir.mkdir(parents=True, exist_ok=True)
        ipa_path = dest_dir / "download.ipa"
        try:
            final_url = _download_public_https(url, ipa_path, IPA_INSPECT_MAX_BYTES)
            rows = extract_ipa_dylibs(ipa_path, dest_dir)
        except zipfile.BadZipFile as exc:
            if dest_dir.exists():
                shutil.rmtree(dest_dir)
            raise ValueError("That download is not an IPA.") from exc
        except Exception:
            if dest_dir.exists():
                shutil.rmtree(dest_dir)
            raise
        if not rows and ipa_path.exists():
            shutil.rmtree(dest_dir)
    dylibs = []
    for row in rows:
        dylibs.append({
            **row,
            "url": "/api/dylibs/extracted?id=" + token + "&name=" + urllib.parse.quote(row["name"]),
        })
    return {"id": token, "url": final_url, "count": len(dylibs), "dylibs": dylibs}


def _inspect_dir(token: str) -> Path | None:
    if not re.fullmatch(r"[0-9a-f]{24}", str(token or "")):
        return None
    path = (DYLIB_INSPECT_DIR / token).resolve()
    try:
        path.relative_to(DYLIB_INSPECT_DIR.resolve())
    except ValueError:
        return None
    return path if path.is_dir() else None


def discard_inspected_ipa(token: str) -> None:
    path = _inspect_dir(token)
    if path is not None:
        shutil.rmtree(path)


def _repo_set_id(repo: str) -> str:
    raw = str(repo or "").strip()
    if not raw:
        return ""
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()[:16]


def _repo_label(repo: str, name: str = "") -> str:
    label = str(name or "").strip()
    if label:
        return label
    raw = str(repo or "").strip()
    if not raw:
        return "Saved library"
    host = urllib.parse.urlparse(raw).hostname or raw
    return host


def add_inspected_dylibs(
    token: str,
    names: list,
    app_name: str = "",
    bundle_id: str = "",
    repo: str = "",
    repo_name: str = "",
) -> dict:
    dest_dir = _inspect_dir(token)
    if dest_dir is None:
        raise ValueError("That downloaded app is no longer available.")
    chosen = []
    for name in names:
        stored = _safe_dylib_name(str(name or ""))
        if stored is None:
            continue
        source = dest_dir / stored
        if source.is_file():
            chosen.append(source)
    if not chosen:
        raise ValueError("Check at least one dylib to add.")
    folder_name = _library_folder(app_name, bundle_id)
    folder = DYLIB_LIBRARY_DIR / folder_name
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "app.json").write_text(
        json.dumps({"name": str(app_name or "").strip() or "App", "bundleId": str(bundle_id or "").strip()}, indent=2) + "\n",
        encoding="utf-8",
    )
    set_id = _repo_set_id(repo)
    dest_dir = folder / set_id if set_id else folder
    dest_dir.mkdir(parents=True, exist_ok=True)
    if set_id:
        (dest_dir / "set.json").write_text(
            json.dumps({
                "repo": str(repo or "").strip(),
                "name": _repo_label(repo, repo_name),
            }, indent=2) + "\n",
            encoding="utf-8",
        )
    added = []
    for source in chosen:
        target_name = source.name
        target = dest_dir / target_name
        n = 2
        while target.exists():
            target_name = f"{source.name[:-6]}-{n}.dylib"
            target = dest_dir / target_name
            n += 1
        shutil.copyfile(source, target)
        rel = f"{folder_name}/{set_id}/{target_name}" if set_id else f"{folder_name}/{target_name}"
        added.append(rel)
    discard_inspected_ipa(token)
    return {"added": added, "count": len(added), "deleted": True, "folder": folder_name, "set": set_id}


def extracted_dylib_file(token: str, name: str) -> Path | None:
    if not re.fullmatch(r"[0-9a-f]{24}", str(token or "")):
        return None
    stored = _safe_dylib_name(name)
    if stored is None:
        return None
    path = (DYLIB_INSPECT_DIR / token / stored).resolve()
    try:
        path.relative_to(DYLIB_INSPECT_DIR.resolve())
    except ValueError:
        return None
    return path if path.is_file() else None


def _folder_identity(folder: Path) -> tuple[str, str]:
    name = ""
    bundle = ""
    meta_path = folder / "app.json"
    if meta_path.is_file():
        try:
            loaded = json.loads(meta_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            loaded = {}
        if isinstance(loaded, dict):
            name = str(loaded.get("name") or "").strip()
            bundle = str(loaded.get("bundleId") or "").strip()
    if not name or not bundle:
        match = re.fullmatch(r"(.+) \(([^)]+)\)", folder.name)
        if match:
            name = name or match.group(1).strip()
            bundle = bundle or match.group(2).strip()
    return name, bundle


def _folder_matches_app(folder: Path, title: str, bundle_id: str) -> bool:
    folder_name, folder_bundle = _folder_identity(folder)
    want_title = str(title or "").strip().lower()
    want_bundle = str(bundle_id or "").strip().lower()
    if want_bundle and folder_bundle.lower() == want_bundle:
        return True
    if want_title and folder_name.lower() == want_title:
        return True
    return False


def _dylib_files(folder: Path) -> list[Path]:
    if not folder.is_dir():
        return []
    return [
        child
        for child in sorted(folder.iterdir(), key=lambda item: item.name.lower())
        if child.is_file() and child.name.lower().endswith(".dylib")
    ]


def acquired_dylib_sets_for_app(title: str, bundle_id: str) -> list[dict]:
    if not str(title or "").strip() and not str(bundle_id or "").strip():
        return []
    if not DYLIB_LIBRARY_DIR.is_dir():
        return []
    sets: list[dict] = []
    for folder in sorted(DYLIB_LIBRARY_DIR.iterdir(), key=lambda item: item.name.lower()):
        if not folder.is_dir() or not _folder_matches_app(folder, title, bundle_id):
            continue
        legacy = _dylib_files(folder)
        if legacy:
            sets.append({
                "id": "saved",
                "repo": "",
                "name": "Saved library",
                "dylibs": legacy,
            })
        for child in sorted(folder.iterdir(), key=lambda item: item.name.lower()):
            if not child.is_dir():
                continue
            files = _dylib_files(child)
            if not files:
                continue
            meta = {}
            meta_path = child / "set.json"
            if meta_path.is_file():
                try:
                    loaded = json.loads(meta_path.read_text(encoding="utf-8"))
                    if isinstance(loaded, dict):
                        meta = loaded
                except (OSError, json.JSONDecodeError):
                    meta = {}
            repo = str(meta.get("repo") or "")
            sets.append({
                "id": child.name,
                "repo": repo,
                "name": _repo_label(repo, str(meta.get("name") or "")),
                "dylibs": files,
            })
    return sets


def acquired_dylibs_for_app(title: str, bundle_id: str, repo_set: str = "") -> list[Path]:
    sets = acquired_dylib_sets_for_app(title, bundle_id)
    if repo_set:
        sets = [row for row in sets if row["id"] == repo_set]
    found: list[Path] = []
    seen: set[str] = set()
    for row in sets:
        for child in row["dylibs"]:
            key = child.name.lower()
            if key in seen:
                continue
            seen.add(key)
            found.append(child)
    return found


def dylib_library_manifest() -> dict:
    rows = []

    def add_row(
        path: Path,
        folder_name: str = "",
        app_name: str = "",
        bundle_id: str = "",
        repo: str = "",
        repo_name: str = "",
        set_id: str = "",
    ) -> None:
        data = path.read_bytes()
        parts = [part for part in (folder_name, set_id, path.name) if part]
        rel = "/".join(parts) if parts else path.name
        rows.append({
            "name": path.name,
            "folder": folder_name,
            "app": app_name,
            "bundleId": bundle_id,
            "repo": repo,
            "repoName": _repo_label(repo, repo_name) if (repo or repo_name or set_id) else "",
            "set": set_id or ("saved" if folder_name else ""),
            "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
            "url": "/dylibs/" + "/".join(urllib.parse.quote(part) for part in rel.split("/")),
        })

    if DYLIB_LIBRARY_DIR.is_dir():
        for path in sorted(DYLIB_LIBRARY_DIR.iterdir(), key=lambda item: item.name.lower()):
            if path.is_file() and path.name.lower().endswith(".dylib"):
                add_row(path)
            elif path.is_dir():
                meta = {}
                meta_path = path / "app.json"
                if meta_path.is_file():
                    try:
                        loaded = json.loads(meta_path.read_text(encoding="utf-8"))
                        if isinstance(loaded, dict):
                            meta = loaded
                    except (OSError, json.JSONDecodeError):
                        meta = {}
                app_name = str(meta.get("name") or "")
                bundle_id = str(meta.get("bundleId") or "")
                for child in sorted(path.iterdir(), key=lambda item: item.name.lower()):
                    if child.is_file() and child.name.lower().endswith(".dylib"):
                        add_row(child, path.name, app_name, bundle_id)
                    elif child.is_dir():
                        set_meta = {}
                        set_path = child / "set.json"
                        if set_path.is_file():
                            try:
                                loaded = json.loads(set_path.read_text(encoding="utf-8"))
                                if isinstance(loaded, dict):
                                    set_meta = loaded
                            except (OSError, json.JSONDecodeError):
                                set_meta = {}
                        for nested in _dylib_files(child):
                            add_row(
                                nested,
                                path.name,
                                app_name,
                                bundle_id,
                                str(set_meta.get("repo") or ""),
                                str(set_meta.get("name") or ""),
                                child.name,
                            )
    if PATCH_HELP_DIR.is_dir():
        for path in sorted(PATCH_HELP_DIR.iterdir(), key=lambda item: item.name.lower()):
            if path.is_file() and path.name.lower().endswith(".dylib"):
                add_row(path)
    rows.sort(key=lambda row: (row.get("folder") or "", row["name"].lower()))
    return {"dylibs": rows}


def _ipa_path_for_file(file_url: str) -> Path | None:
    raw = str(file_url or "").strip()
    if raw.startswith("/files/"):
        name = urllib.parse.unquote(raw[len("/files/"):])
        if not name or "/" in name or name in (".", ".."):
            return None
        path = FILES_DIR / name
        return path if path.is_file() else None
    job_id = _download_job_id(raw)
    if job_id:
        path = ARTIFACTS_DIR / f"{job_id}.ipa"
        return path if path.is_file() else None
    return None


def _load_ipa_inject():
    bot_lib = Path(os.environ.get("IPALORE_STORE_BOT") or "/opt/ipalore/store-bot")
    local_lib = Path(__file__).resolve().parents[1] / "delvek-boot"
    for folder in (bot_lib, local_lib):
        if str(folder) not in sys.path and folder.is_dir():
            sys.path.insert(0, str(folder))
    from delvek_boot import ipa_inject
    return ipa_inject


def patch_app_version(app_id: str, version: str, platform: str = "iphone") -> tuple:
    app = _library_row(app_id)
    if not app:
        return 404, {"error": "That IPA is not in the library."}
    version = str(version or "").strip()
    if not version:
        return 400, {"error": "Pick a version first."}
    status, payload = app_versions_payload(app_id, None, platform)
    if status != 200:
        return status, payload
    row = None
    for item in payload.get("versions") or []:
        if str(item.get("versionString") or "") == version or str(item.get("versionId") or "") == version:
            row = item
            break
    if not row or not row.get("decrypted") or not row.get("file"):
        return 409, {"error": "That version is not decrypted yet."}
    source = _ipa_path_for_file(str(row.get("file") or ""))
    if source is None:
        return 404, {"error": "The decrypted IPA file is missing."}
    dylib = _patch_dylib()
    if dylib is None:
        return 503, {"error": "No patch file is available yet."}
    title = str(app.get("title") or "App").strip() or "App"
    safe = re.sub(r"[^A-Za-z0-9._-]+", "_", f"{title}_v{row.get('versionString') or version}").strip("_") or "app"
    dest_name = f"{safe}-patched.ipa"
    dest = FILES_DIR / dest_name
    stamp = f"{source.stat().st_mtime_ns}:{dylib.stat().st_mtime_ns}:{source.stat().st_size}"
    stamp_path = dest.with_suffix(".stamp")
    with PATCH_LOCK:
        fresh = dest.is_file() and stamp_path.is_file() and stamp_path.read_text(encoding="utf-8").strip() == stamp
        if not fresh:
            try:
                _load_ipa_inject().inject_ipa(source, dylib, dest)
            except Exception as exc:  # noqa: BLE001 — return the inject error to the page
                return 500, {"error": f"Could not put the patch into this IPA: {exc}"}
            stamp_path.write_text(stamp + "\n", encoding="utf-8")
    icon = str(row.get("icon") or app.get("icon") or "")
    return 200, {
        "ok": True,
        "title": title,
        "version": str(row.get("versionString") or version),
        "bundleId": str(app.get("bundleId") or ""),
        "icon": icon,
        "fixed": PATCH_FIXED,
        "thanks": "Thanks mrzefv",
        "file": f"/files/{urllib.parse.quote(dest_name)}",
        "size": dest.stat().st_size if dest.is_file() else 0,
    }


def tweak_app_version(app_id: str, version: str, platform: str = "iphone", repo_set: str = "") -> tuple:
    app = _library_row(app_id)
    if not app:
        return 404, {"error": "That IPA is not in the library."}
    version = str(version or "").strip()
    if not version:
        return 400, {"error": "Pick a version first."}
    status, payload = app_versions_payload(app_id, None, platform)
    if status != 200:
        return status, payload
    row = None
    for item in payload.get("versions") or []:
        if str(item.get("versionString") or "") == version or str(item.get("versionId") or "") == version:
            row = item
            break
    if not row or not row.get("decrypted") or not row.get("file"):
        return 409, {"error": "That version is not decrypted yet."}
    source = _ipa_path_for_file(str(row.get("file") or ""))
    if source is None:
        return 404, {"error": "The decrypted IPA file is missing."}
    title = str(app.get("title") or "App").strip() or "App"
    bundle_id = str(app.get("bundleId") or "").strip()
    sets = acquired_dylib_sets_for_app(title, bundle_id)
    if not sets:
        return 404, {"error": "No acquired dylibs for this app name or bundle ID."}
    repo_set = str(repo_set or "").strip()
    if len(sets) > 1 and not repo_set:
        return 409, {
            "error": "Choose a repo set.",
            "sets": [
                {
                    "id": row["id"],
                    "name": row["name"],
                    "repo": row["repo"],
                    "dylibs": [path.name for path in row["dylibs"]],
                }
                for row in sets
            ],
        }
    dylibs = acquired_dylibs_for_app(title, bundle_id, repo_set if len(sets) > 1 else "")
    if not dylibs:
        return 404, {"error": "No acquired dylibs for this app name or bundle ID."}
    safe = re.sub(r"[^A-Za-z0-9._-]+", "_", f"{title}_v{row.get('versionString') or version}").strip("_") or "app"
    dest_name = f"{safe}-tweaked.ipa"
    dest = FILES_DIR / dest_name
    stamp_parts = [f"{source.stat().st_mtime_ns}:{source.stat().st_size}"]
    for dylib in dylibs:
        stamp_parts.append(f"{dylib.name}:{dylib.stat().st_mtime_ns}:{dylib.stat().st_size}")
    stamp = "|".join(stamp_parts)
    stamp_path = dest.with_suffix(".stamp")
    with PATCH_LOCK:
        fresh = dest.is_file() and stamp_path.is_file() and stamp_path.read_text(encoding="utf-8").strip() == stamp
        if not fresh:
            try:
                _load_ipa_inject().inject_ipa_dylibs(source, dylibs, dest)
            except Exception as exc:  # noqa: BLE001 — return the inject error to the page
                return 500, {"error": f"Could not put the acquired dylibs into this IPA: {exc}"}
            stamp_path.write_text(stamp + "\n", encoding="utf-8")
    icon = str(row.get("icon") or app.get("icon") or "")
    return 200, {
        "ok": True,
        "title": title,
        "version": str(row.get("versionString") or version),
        "bundleId": bundle_id,
        "icon": icon,
        "dylibs": [dylib.name for dylib in dylibs],
        "file": f"/files/{urllib.parse.quote(dest_name)}",
        "size": dest.stat().st_size if dest.is_file() else 0,
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        return

    def _cors(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Cache-Control", "no-store")

    def _json(self, code: int, payload: dict, cookie: str | None = None) -> None:
        body = json.dumps(payload).encode()
        self.send_response(code)
        self._cors()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if cookie:
            self.send_header("Set-Cookie", cookie)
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
            human = human_visitor_stats()
            return self._json(200, {
                "hits": int(stats.get("hits", 0)),
                "registered_users": human["visitors"],
                "visitors": human["visitors"],
                "pageViews": human["pageViews"],
                "visitorsToday": human["visitorsToday"],
                "pageViewsToday": human["pageViewsToday"],
            })
        if path in ("/api/hit", "/hit"):
            return self._record_hit()
        if path in ("/api/decrypt-diagnostics",):
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            status, payload = decrypt_diagnostics(
                qs.get("id", [""])[0],
                qs.get("log", [""])[0],
            )
            return self._json(status, payload)
        if path in ("/api/apps", "/apps"):
            apps = library_apps()
            return self._json(200, {"apps": apps, "count": len(apps)})
        if path in ("/api/app/version-icon",):
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            png = version_icon_png(qs.get("job", [""])[0])
            if not png:
                return self._json(404, {"error": "not found"})
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(png)))
            self.send_header("Cache-Control", "public, max-age=86400")
            self.end_headers()
            self.wfile.write(png)
            return
        if path in ("/api/app/versions",):
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            user = current_web_user(self)
            guest_id, guest_cookie = ("", None)
            if not user:
                guest_id, guest_cookie = guest_id_from(self)
            try:
                status, payload = app_versions_payload(
                    qs.get("id", [""])[0],
                    user or None,
                    qs.get("platform", ["iphone"])[0],
                    guest_id,
                    self._client_ip() if guest_id else "",
                )
            except Exception:
                return self._json(502, {"error": "Could not list versions for that platform."})
            return self._json(status, payload, guest_cookie)
        if path in ("/api/guest/job",):
            guest_id, guest_cookie = guest_id_from(self)
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            status, payload = guest_job(guest_id, qs.get("id", [""])[0])
            return self._json(status, payload, guest_cookie)
        if path in ("/api/admin/decrypt-requests",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, {"requests": list_decrypt_approvals()})
        if path in ("/api/admin/staff",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, {"founder": sorted(admin_chat_ids()), "staff": list_staff()})
        if path in ("/api/admin/app-versions",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            status, payload = admin_version_lookup(qs.get("q", [""])[0], qs.get("platform", ["iphone"])[0])
            return self._json(status, payload)
        if path in ("/api/dylibs/extracted",):
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            stored = extracted_dylib_file(qs.get("id", [""])[0], qs.get("name", [""])[0])
            if stored is None:
                return self._json(404, {"error": "not found"})
            data = stored.read_bytes()
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(len(data)))
            self.send_header(
                "Content-Disposition",
                'attachment; filename="' + stored.name.replace('"', "") + '"',
            )
            self.end_headers()
            self.wfile.write(data)
            return
        if path in ("/dylibs.json", "/api/dylibs.json"):
            return self._json(200, dylib_library_manifest())
        if path.startswith("/dylibs/") and path.lower().endswith(".dylib"):
            stored = _dylib_library_file(path[len("/dylibs/"):])
            if stored is None:
                return self._json(404, {"error": "not found"})
            data = stored.read_bytes()
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(len(data)))
            self.send_header(
                "Content-Disposition",
                'attachment; filename="' + stored.name.replace('"', "") + '"',
            )
            self.end_headers()
            self.wfile.write(data)
            return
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
        if path in ("/api/login/status",):
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            status, payload, cookie = poll_web_login(qs.get("code", [""])[0])
            return self._json(status, payload, cookie)
        if path in ("/api/login/me",):
            user = current_web_user(self)
            return self._json(200, {"user": public_web_user(user) if user else None})
        if path in ("/api/account/avatar",):
            user = current_web_user(self)
            if not user:
                return self._json(401, {"error": "signed_out"})
            try:
                user_id = int(user.get("id") or 0)
            except (TypeError, ValueError):
                user_id = 0
            dest = avatar_file(user_id) if user_id > 0 else None
            try:
                data = dest.read_bytes() if dest and dest.is_file() else b""
            except OSError:
                data = b""
            if len(data) < 32:
                return self._json(404, {"error": "not found"})
            kind = "image/png" if data.startswith(b"\x89PNG") else "image/jpeg"
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "private, max-age=300")
            self.end_headers()
            self.wfile.write(data)
            return
        if path in ("/api/account",):
            user = current_web_user(self)
            if not user:
                return self._json(401, {"error": "signed_out"})
            return self._json(200, account_snapshot(user))
        if path in ("/api/account/request-status",):
            user = current_web_user(self)
            if not user:
                return self._json(401, {"error": "Please log in first."})
            return self._json(200, request_status(user))
        if path in ("/api/account/user-requests",):
            user = current_web_user(self)
            if not user:
                return self._json(401, {"error": "Please log in first."})
            if not is_site_staff(user):
                return self._json(403, {"error": "Staff only."})
            return self._json(200, {"requests": list_decrypt_approvals()})
        if path in ("/api/account/job",):
            user = current_web_user(self)
            if not user:
                return self._json(401, {"error": "Please log in first."})
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            status, payload = account_job(user, qs.get("id", [""])[0])
            return self._json(status, payload)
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
        if path in ("/api/login/start",):
            return self._json(200, start_web_login())
        if path in ("/api/login/logout",):
            logout_web_user(self)
            return self._json(200, {"ok": True}, _clear_session_cookie())
        if path in ("/api/login/password",):
            body = self._read_json() or {}
            status, payload, cookie = login_with_password(body.get("loginId"), body.get("password"))
            return self._json(status, payload, cookie)
        if path in ("/api/dylibs/add",):
            body = self._read_json() or {}
            token = str(body.get("id") or "").strip()
            names = body.get("names") if isinstance(body.get("names"), list) else []
            try:
                payload = add_inspected_dylibs(
                token,
                names,
                str(body.get("app") or ""),
                str(body.get("bundleId") or ""),
                str(body.get("repo") or ""),
                str(body.get("repoName") or ""),
            )
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
            except Exception:
                return self._json(502, {"error": "Could not add those dylibs to the library."})
            return self._json(200, payload)
        if path in ("/api/dylibs/inspect",):
            body = self._read_json() or {}
            url = str(body.get("url") or "").strip()
            if not url:
                return self._json(400, {"error": "Choose an app with an IPA download URL."})
            try:
                payload = inspect_ipa_dylibs(url)
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
            except Exception:
                return self._json(502, {"error": "Could not read dylibs from that IPA."})
            return self._json(200, payload)
        if path in ("/api/dylibs/import",):
            body = self._read_json() or {}
            url = str(body.get("url") or "").strip()
            if not url:
                return self._json(400, {"error": "Enter a JSON URL."})
            try:
                payload = import_dylib_json(url)
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
            except Exception:
                return self._json(502, {"error": "Could not load that JSON URL."})
            return self._json(200, payload)
        if path in ("/api/app/patch",):
            body = self._read_json() or {}
            status, payload = patch_app_version(
                str(body.get("id") or ""),
                str(body.get("version") or ""),
                str(body.get("platform") or "iphone"),
            )
            return self._json(status, payload)
        if path in ("/api/app/tweak",):
            body = self._read_json() or {}
            status, payload = tweak_app_version(
                str(body.get("id") or ""),
                str(body.get("version") or ""),
                str(body.get("platform") or "iphone"),
                str(body.get("set") or ""),
            )
            return self._json(status, payload)
        if path in ("/api/guest/app-version", "/api/guest/request"):
            guest_id, guest_cookie = guest_id_from(self)
            body = self._read_json() or {}
            if path == "/api/guest/request" and not body.get("versionId"):
                status, payload = lookup_request_app(None, body.get("query"), body.get("platform"), guest_id, self._client_ip())
                return self._json(status, payload, guest_cookie)
            status, payload = guest_request_version(
                guest_id,
                self._client_ip(),
                app_id=str(body.get("id") or ""),
                query=str(body.get("query") or ""),
                version_id=str(body.get("versionId") or ""),
                platform=str(body.get("platform") or "iphone"),
            )
            return self._json(status, payload, guest_cookie)
        if path.startswith("/api/account/"):
            user = current_web_user(self)
            if not user:
                return self._json(401, {"error": "Please log in first."})
            body = self._read_json() or {}
            try:
                if path == "/api/account/request":
                    if body.get("versionId"):
                        set_decrypt_requester(self, user)
                        status, payload = submit_decrypt_request(
                            user, body.get("query"), body.get("versionId"), body.get("platform")
                        )
                    else:
                        status, payload = lookup_request_app(user, body.get("query"), body.get("platform"))
                    return self._json(status, payload)
                if path == "/api/account/request-retry":
                    set_decrypt_requester(self, user)
                    status, payload = retry_decrypt_request(user, body.get("id"))
                    return self._json(status, payload)
                if path == "/api/account/app-version":
                    set_decrypt_requester(self, user)
                    status, payload = act_on_app_version(
                        user, body.get("id"), body.get("versionId"), body.get("platform")
                    )
                    return self._json(status, payload)
                if path == "/api/account/library":
                    library = set_library_app(user, body.get("id"), body.get("add", True) is not False)
                    return self._json(200, {"ok": True, "library": library})
                if path == "/api/account/token":
                    return self._json(200, {"token": issue_library_token(user)})
                if path == "/api/account/password":
                    set_account_password(user, body.get("password"))
                    return self._json(200, {"ok": True})
                if path == "/api/account/user-requests":
                    if not is_site_staff(user):
                        return self._json(403, {"error": "Staff only."})
                    action = str(body.get("action") or "").strip()
                    if action not in ("approve", "deny"):
                        return self._json(400, {"error": "Choose approve or deny."})
                    set_decrypt_requester(self, user)
                    status, payload = decide_decrypt_approval(body.get("id"), action == "approve")
                    return self._json(status, payload)
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
            return self._json(404, {"error": "not found"})
        if path in ("/api/admin/login",):
            return self._admin_login()
        if path in ("/api/admin/phone-action",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json() or {}
            status, payload = queue_phone_action(body.get("code"), body.get("type"))
            return self._json(status, payload)
        if path in ("/api/admin/decrypt-requests",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json() or {}
            action = str(body.get("action") or "").strip()
            if action not in ("approve", "deny"):
                return self._json(400, {"error": "Choose approve or deny."})
            set_decrypt_requester(self, username="admin")
            status, payload = decide_decrypt_approval(body.get("id"), action == "approve")
            return self._json(status, payload)
        if path in ("/api/admin/push-decrypt",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json() or {}
            try:
                set_decrypt_requester(self, username="admin")
                status, payload = admin_push_decrypt(body.get("query"), body.get("versionId"), body.get("platform"))
            except ValueError as exc:
                return self._json(400, {"error": str(exc)})
            return self._json(status, payload)
        if path in ("/api/admin/staff",):
            if not admin_authorized(self):
                return self._json(401, {"error": "unauthorized"})
            body = self._read_json() or {}
            action = str(body.get("action") or "").strip()
            try:
                chat_id = int(body.get("id") or 0)
            except (TypeError, ValueError):
                chat_id = 0
            if chat_id <= 0 or action not in ("add", "remove"):
                return self._json(400, {"error": "Enter a Telegram ID."})
            current = set(staff_chat_ids())
            if action == "add":
                current.add(chat_id)
            else:
                current.discard(chat_id)
            return self._json(200, {"ok": True, "staff": save_staff(sorted(current)), "founder": sorted(admin_chat_ids())})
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
