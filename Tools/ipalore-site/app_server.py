#!/usr/bin/env python3
"""ipaLore API: hit counter + Telegram channel IPA ingest + apps listing."""
from __future__ import annotations

import json
import os
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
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
LOCK = threading.Lock()

DATA.mkdir(parents=True, exist_ok=True)
FILES_DIR.mkdir(parents=True, exist_ok=True)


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


def bot_stats_payload() -> dict:
    raw = load_json(STORE_BOT_STATS, {})
    bot = raw.get("bot") if isinstance(raw.get("bot"), dict) else {}
    totals = raw.get("totals") if isinstance(raw.get("totals"), dict) else {}
    chats_map = raw.get("chats") if isinstance(raw.get("chats"), dict) else {}
    events = raw.get("events") if isinstance(raw.get("events"), list) else []
    chats = sorted(
        [c for c in chats_map.values() if isinstance(c, dict)],
        key=lambda c: str(c.get("lastSeenAt") or ""),
        reverse=True,
    )
    # Newest first for the log feed.
    events_sorted = list(reversed(events[-200:]))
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
            "chats": len(chats),
        },
        "chats": chats,
        "events": events_sorted,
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
                apps = load_apps()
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
        return self._json(404, {"error": "not found"})

    def do_POST(self) -> None:
        path = urllib.parse.urlparse(self.path).path
        if path in ("/api/hit", "/hit"):
            return self._record_hit()
        if path in ("/api/telegram/webhook", "/telegram/webhook"):
            return self._telegram_webhook()
        if path in ("/api/admin/login",):
            return self._admin_login()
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
    if not STATS_FILE.exists():
        save_json(STATS_FILE, {"hits": 0, "visitors": []})
    if not APPS_FILE.exists():
        save_apps([])
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    server.serve_forever()


if __name__ == "__main__":
    main()
