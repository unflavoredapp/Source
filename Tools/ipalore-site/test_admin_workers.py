#!/usr/bin/env python3
"""Website /admin should attach live phone worker check-ins."""
from __future__ import annotations

import json
import os
import sys
import tempfile
import threading
import unittest
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
STATS = TMP_PATH / "stats.json"
LICENSES = TMP_PATH / "licenses.json"
NOW = datetime.now(timezone.utc)
FRESH = (NOW - timedelta(seconds=8)).strftime("%Y-%m-%dT%H:%M:%SZ")
STALE = (NOW - timedelta(minutes=10)).strftime("%Y-%m-%dT%H:%M:%SZ")

STATS.write_text(json.dumps({
    "updatedAt": NOW.strftime("%Y-%m-%dT%H:%M:%SZ"),
    "bot": {"active": True, "username": "FairDumpBot"},
    "totals": {"users": 1, "downloads": 1, "successes": 1, "decrypts": 1},
    "chats": {
        "42": {
            "chatId": 42,
            "username": "ada",
            "downloads": 1,
            "successes": 1,
            "failures": 0,
            "decrypts": 1,
            "lastSeenAt": NOW.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "lastText": "decrypt",
        }
    },
    "events": [
        {
            "at": NOW.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "kind": "decrypt_ok",
            "chatId": 42,
            "username": "ada",
            "decrypts": 1,
            "loreCode": "il-abc123-xy",
            "jobId": "job_live",
            "title": "Notes",
        }
    ],
}))
LICENSES.write_text(json.dumps({
    "webDecryptLogs": [
        {
            "at": NOW.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "action": "queued",
            "jobId": "job_web",
            "adamId": "544007664",
            "trackName": "YouTube",
            "versionString": "19.1",
            "ip": "203.0.113.9",
            "userAgent": "Mozilla/5.0",
            "userId": "77",
            "username": "mira",
            "source": "website",
        },
        {
            "at": STALE,
            "action": "downloaded",
            "jobId": "job_web",
            "adamId": "544007664",
            "trackName": "YouTube",
            "versionString": "19.1",
            "ip": "198.51.100.4",
            "userAgent": "Safari",
            "userId": "77",
            "username": "mira",
            "source": "direct",
        },
    ],
    "installs": {
        "IL-ABC123-XY": {
            "code": "IL-ABC123-XY",
            "deviceModel": "iPhone15,2",
            "systemVersion": "18.1",
            "worker": {
                "lastBeatAt": FRESH,
                "armed": True,
                "busy": True,
                "link": "sse",
                "jobId": "job_live",
                "battery": 64,
                "lowPower": False,
                "appState": "background",
                "freeDiskMB": 1200,
                "version": "3.8.9",
                "build": "389",
                "beatCount": 3,
            },
        },
        "IL-OLD000-ZZ": {
            "code": "IL-OLD000-ZZ",
            "deviceModel": "iPhone14,5",
            "systemVersion": "17.6",
            "worker": {
                "lastBeatAt": STALE,
                "armed": True,
                "busy": True,
                "battery": 10,
                "freeDiskMB": 400,
                "appState": "active",
            },
        },
    },
    "jobs": {
        "job_live": {
            "id": "job_live",
            "code": "IL-ABC123-XY",
            "type": "decrypt",
            "status": "running",
            "phase": "decrypting",
            "claimedBy": "IL-ABC123-XY",
            "createdAt": FRESH,
            "updatedAt": FRESH,
            "meta": {"trackName": "Notes"},
        },
        "job_wait": {
            "id": "job_wait",
            "code": "IL-ABC123-XY",
            "type": "decrypt",
            "status": "pending",
            "phase": "queued",
            "createdAt": STALE,
            "updatedAt": STALE,
            "meta": {"trackName": "Maps"},
        },
        "job_done": {
            "id": "job_done",
            "code": "IL-ABC123-XY",
            "type": "decrypt",
            "status": "completed",
            "phase": "done",
            "createdAt": STALE,
        },
        "job_old_web": {
            "id": "job_old_web",
            "code": "IL-ABC123-XY",
            "type": "decrypt",
            "source": "web",
            "status": "completed",
            "phase": "uploaded",
            "createdAt": STALE,
            "updatedAt": STALE,
            "meta": {
                "web": True,
                "trackName": "Old Notes",
                "versionString": "1.0",
                "platform": "iphone",
                "adamId": "123",
            },
        },
    },
}))

os.environ["IPALORE_BOT_STATS"] = str(STATS)
os.environ["IPALORE_LICENSE_DB"] = str(LICENSES)

import app_server  # noqa: E402


class AdminWorkerTests(unittest.TestCase):
    def test_home_payload_includes_web_decrypt_logs(self):
        payload = app_server.bot_stats_payload()
        web = [row for row in payload["events"] if str(row.get("kind") or "").startswith("web_decrypt")]
        self.assertEqual(len(web), 2)
        queued = next(row for row in web if row["kind"] == "web_decrypt")
        self.assertEqual(queued["username"], "mira")
        self.assertEqual(queued["ip"], "203.0.113.9")
        self.assertEqual(queued["jobId"], "job_web")
        self.assertIn("YouTube", queued["text"])
        downloaded = next(row for row in web if row["kind"] == "web_decrypt_download")
        self.assertEqual(downloaded["username"], "mira")
        self.assertEqual(downloaded["ip"], "198.51.100.4")
        history = payload["webDecrypts"]
        old = next(row for row in history if row["jobId"] == "job_old_web" and row["kind"] == "job")
        self.assertEqual(old["trackName"], "Old Notes")
        self.assertEqual(old["status"], "completed")
        self.assertEqual(old["username"], "")
        self.assertTrue(any(row["kind"] == "downloaded" for row in history))

    def test_older_web_decrypt_queue_events_appear_in_logs(self):
        raw = json.loads(LICENSES.read_text())
        raw["events"] = {
            "IL-ABC123-XY": [{
                "at": "2026-12-21T02:26:23Z",
                "kind": "decrypt",
                "message": "Web decrypt queued · KARE Heroes · 2.9.0",
                "ip": "71.191.163.207",
                "meta": {"jobId": "job_kare", "source": "web"},
            }]
        }
        LICENSES.write_text(json.dumps(raw))
        try:
            payload = app_server.bot_stats_payload()
        finally:
            raw.pop("events", None)
            LICENSES.write_text(json.dumps(raw))
        queued = [row for row in payload["events"] if row.get("jobId") == "job_kare"]
        self.assertEqual(len(queued), 1)
        self.assertEqual(queued[0]["ip"], "71.191.163.207")
        self.assertIn("KARE Heroes", queued[0]["text"])

    def test_ip_profile_counts_new_requests_once(self):
        log_path = TMP_PATH / "profile-access.log"
        log_path.write_text(
            '172.59.25.173 - - [21/Dec/2026:09:00:25 +0000] "POST /v1/web/decrypt HTTP/1.1" 201 12 "-" "Mozilla/5.0"\n'
            '172.59.25.173 - - [21/Dec/2026:09:00:30 +0000] "GET /v1/web/decrypt/job_cc55a68298df595d/download HTTP/1.1" 200 12 "-" "Mozilla/5.0"\n'
        )
        profile_path = TMP_PATH / "ip-profiles.json"
        previous_log = app_server.ACCESS_LOG
        previous_profiles = app_server.IP_PROFILES_FILE
        app_server.ACCESS_LOG = log_path
        app_server.IP_PROFILES_FILE = profile_path
        try:
            first = app_server.ip_profiles()
            second = app_server.ip_profiles()
        finally:
            app_server.ACCESS_LOG = previous_log
            app_server.IP_PROFILES_FILE = previous_profiles
        row = next(item for item in first if item["ip"] == "172.59.25.173")
        again = next(item for item in second if item["ip"] == "172.59.25.173")
        self.assertEqual(row["requests"], 2)
        self.assertEqual(again["requests"], 2)
        self.assertEqual(again["downloads"], 1)

    def test_ip_profile_download_shows_app_name(self):
        licenses = TMP_PATH / "profile-download-licenses.json"
        licenses.write_text(json.dumps({
            "jobs": {
                "job_71c81bdb20745c9d": {
                    "id": "job_71c81bdb20745c9d",
                    "type": "decrypt",
                    "status": "completed",
                    "source": "web",
                    "meta": {
                        "trackName": "ShuttrGo",
                        "versionString": "1.2.0",
                        "bundleId": "com.psupro.shuttrgo",
                        "adamId": "6838882341",
                        "platform": "iphone",
                        "web": True,
                    },
                }
            },
            "webDecryptLogs": [],
            "events": {},
        }))
        log_path = TMP_PATH / "profile-download-access.log"
        log_path.write_text(
            '97.208.209.208 - - [21/Dec/2026:14:38:49 +0000] "GET /v1/web/decrypt/job_71c81bdb20745c9d/download HTTP/1.1" 206 12 "-" "Mozilla/5.0"\n'
        )
        profile_path = TMP_PATH / "profile-download-ips.json"
        previous_log = app_server.ACCESS_LOG
        previous_profiles = app_server.IP_PROFILES_FILE
        previous_db = app_server.LICENSE_DB
        app_server.ACCESS_LOG = log_path
        app_server.IP_PROFILES_FILE = profile_path
        app_server.LICENSE_DB = licenses
        try:
            rows = app_server.ip_profiles()
        finally:
            app_server.ACCESS_LOG = previous_log
            app_server.IP_PROFILES_FILE = previous_profiles
            app_server.LICENSE_DB = previous_db
        row = next(item for item in rows if item["ip"] == "97.208.209.208")
        self.assertEqual(row["downloads"], 1)
        self.assertEqual(row["downloaded"][0]["trackName"], "ShuttrGo")
        self.assertEqual(row["downloaded"][0]["versionString"], "1.2.0")
        self.assertEqual(row["recent"][0]["kind"], "download")
        self.assertEqual(row["recent"][0]["trackName"], "ShuttrGo")
        self.assertEqual(row["recent"][0]["adamId"], "6838882341")

    def test_human_visitors_ignore_bots_and_api_polls(self):
        log_path = TMP_PATH / "human-access.log"
        log_path.write_text(
            '203.0.113.10 - - [21/Dec/2026:09:12:16 +0000] "GET /app?id=job_1 HTTP/1.1" 200 12 "-" "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36"\n'
            '203.0.113.10 - - [21/Dec/2026:09:12:18 +0000] "GET /apps HTTP/1.1" 200 12 "-" "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36"\n'
            '66.249.66.34 - - [21/Dec/2026:09:12:19 +0000] "GET / HTTP/1.1" 200 12 "-" "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"\n'
            '104.230.219.254 - - [21/Dec/2026:09:12:20 +0000] "GET /v1/jobs/pending HTTP/1.1" 304 0 "-" "FairDump/3.8.9 CFNetwork/3896.100.1.2.1 Darwin/27.0.0"\n'
        )
        visitor_path = TMP_PATH / "human-visitors.json"
        previous_log = app_server.ACCESS_LOG
        previous_file = app_server.HUMAN_VISITOR_FILE
        app_server.ACCESS_LOG = log_path
        app_server.HUMAN_VISITOR_FILE = visitor_path
        try:
            first = app_server.human_visitor_stats()
            second = app_server.human_visitor_stats()
        finally:
            app_server.ACCESS_LOG = previous_log
            app_server.HUMAN_VISITOR_FILE = previous_file
        self.assertEqual(first["visitors"], 1)
        self.assertEqual(first["pageViews"], 2)
        self.assertEqual(second["visitors"], 1)
        self.assertEqual(second["pageViews"], 2)

    def test_website_hit_log_reads_recent_requests(self):
        log_path = TMP_PATH / "access.log"
        log_path.write_text(
            '203.0.113.10 - - [21/Dec/2026:09:12:16 +0000] "GET /app?id=job_1 HTTP/1.1" 200 12 "-" "Mozilla"\n'
            '198.51.100.20 - - [21/Dec/2026:09:12:16 +0000] "GET /api/apps HTTP/1.1" 200 12 "-" "Mozilla"\n'
            '104.230.219.254 - - [21/Dec/2026:09:12:16 +0000] "GET /v1/jobs/pending?code=IL-TEST HTTP/1.1" 304 0 "-" "worker"\n'
        )
        previous = app_server.ACCESS_LOG
        app_server.ACCESS_LOG = log_path
        try:
            payload = app_server.website_hit_log()
        finally:
            app_server.ACCESS_LOG = previous
        rows = payload["recent"]
        self.assertEqual(rows[0]["path"], "/v1/jobs/pending")
        self.assertEqual(rows[0]["kind"], "worker")
        self.assertEqual(rows[1]["path"], "/api/apps")
        self.assertEqual(rows[1]["kind"], "api")
        self.assertEqual(app_server._hit_kind("/api/app/versions"), "api")
        self.assertEqual(app_server._hit_kind("/v1/web/decrypt/job_old_web", "GET"), "api")
        self.assertEqual(app_server._hit_kind("/v1/web/decrypt", "POST"), "decrypt")
        self.assertEqual(app_server._hit_kind("/v1/web/decrypt/job_old_web/download", "GET"), "decrypt")
        self.assertEqual(rows[2]["ip"], "203.0.113.10")
        self.assertEqual(rows[2]["kind"], "page")
        self.assertNotIn("code=", rows[0]["path"])
        self.assertEqual(payload["pages"][0]["path"], "/app")
        self.assertEqual(payload["totals"]["addresses"], 3)

    def test_decrypt_hits_show_telegram_account(self):
        login_path = TMP_PATH / "web-login.json"
        login_path.write_text(json.dumps({
            "accounts": {
                "77": {
                    "loginId": "mira",
                    "user": {"id": 77, "username": "mira"},
                    "requests": [{"jobId": "job_old_web", "title": "Old Notes"}],
                    "library": [],
                }
            }
        }))
        log_path = TMP_PATH / "decrypt-access.log"
        log_path.write_text(
            '203.0.113.44 - - [21/Dec/2026:09:20:00 +0000] "GET /v1/web/decrypt/job_old_web/download HTTP/1.1" 200 12 "-" "Mozilla"\n'
        )
        previous_login = app_server.WEB_LOGIN_FILE
        previous_log = app_server.ACCESS_LOG
        app_server.WEB_LOGIN_FILE = login_path
        app_server.ACCESS_LOG = log_path
        try:
            history = app_server.web_decrypt_history()
            hits = app_server.website_hit_log()
        finally:
            app_server.WEB_LOGIN_FILE = previous_login
            app_server.ACCESS_LOG = previous_log
        old = next(row for row in history if row["jobId"] == "job_old_web" and row["kind"] == "job")
        self.assertEqual(old["username"], "mira")
        self.assertEqual(old["userId"], "77")
        self.assertEqual(hits["decrypts"][0]["username"], "mira")
        self.assertEqual(hits["decrypts"][0]["path"], "/v1/web/decrypt/job_old_web/download")

    def test_home_payload_shows_phone_check_in(self):
        payload = app_server.bot_stats_payload()
        self.assertEqual(payload["workersError"], "")
        self.assertEqual(payload["totals"]["phoneWorkersOnline"], 1)
        self.assertEqual(payload["totals"]["phoneWorkersArmed"], 1)
        live = next(row for row in payload["workers"] if row["code"] == "FD-ABC123-XY")
        self.assertTrue(live["online"])
        self.assertTrue(live["armed"])
        self.assertTrue(live["busy"])
        self.assertEqual(live["battery"], 64)
        self.assertEqual(live["appState"], "background")
        self.assertEqual(live["freeDiskMB"], 1200)
        self.assertEqual(live["deviceModel"], "iPhone15,2")
        self.assertEqual(live["systemVersion"], "18.1")
        self.assertIsNotNone(live["beatAgeS"])
        self.assertLessEqual(live["beatAgeS"], 45)
        self.assertEqual([job["id"] for job in live["jobs"]], ["job_wait", "job_live"])
        self.assertEqual(live["jobs"][0]["title"], "Maps")
        self.assertGreaterEqual(live["jobs"][0]["waitS"], 60)
        stale = next(row for row in payload["workers"] if row["code"] == "FD-OLD000-ZZ")
        self.assertFalse(stale["online"])
        self.assertFalse(stale["armed"])
        self.assertFalse(stale["busy"])
        self.assertEqual(stale["deviceModel"], "iPhone14,5")
        self.assertGreater(stale["beatAgeS"], 45)
        chat = payload["chats"][0]
        self.assertEqual(chat["loreCodes"], ["FD-ABC123-XY"])
        self.assertEqual(chat["workers"][0]["battery"], 64)
        event = payload["events"][0]
        self.assertEqual(event["loreCode"], "FD-ABC123-XY")
        self.assertEqual(event["worker"]["jobId"], "job_live")
        self.assertEqual(event["worker"]["link"], "sse")

    def test_profile_shows_associated_phone(self):
        detail = app_server.build_user_detail(json.loads(STATS.read_text()), "42")
        self.assertIsNotNone(detail)
        self.assertEqual(detail["loreCodes"], ["FD-ABC123-XY"])
        worker = detail["workers"][0]
        self.assertTrue(worker["online"])
        self.assertEqual(worker["appState"], "background")
        self.assertEqual(detail["decrypts"][0]["worker"]["battery"], 64)

    def test_payload_lists_telegram_then_discord_and_names_discord_users(self):
        original = STATS.read_text()
        discord_chat = (1 << 62) | 4242
        raw = json.loads(original)
        raw["discordBot"] = {
            "id": 1585579718462406738,
            "username": "FairDump",
            "active": True,
            "lastActivityAt": FRESH,
        }
        raw["chats"][str(discord_chat)] = {
            "chatId": discord_chat,
            "username": "discorder",
            "firstName": "Discord User",
            "downloads": 1,
            "successes": 1,
            "failures": 0,
            "decrypts": 1,
            "lastSeenAt": FRESH,
            "lastText": "/start",
        }
        raw["events"].append({
            "at": FRESH,
            "kind": "decrypt_ok",
            "chatId": discord_chat,
            "username": "discorder",
            "decrypts": 1,
            "text": "App",
        })
        STATS.write_text(json.dumps(raw))
        try:
            payload = app_server.bot_stats_payload()
        finally:
            STATS.write_text(original)
        self.assertEqual(payload["bot"]["username"], "FairDumpBot")
        self.assertEqual(payload["discordBot"]["username"], "FairDump")
        self.assertEqual(payload["discordBot"]["id"], "1585579718462406738")
        discord_user = next(row for row in payload["chats"] if row.get("discordId") == "4242")
        self.assertEqual(discord_user["source"], "discord")
        self.assertEqual(discord_user["username"], "discorder")
        self.assertEqual(discord_user["chatId"], str(discord_chat))
        telegram_user = next(row for row in payload["chats"] if str(row.get("chatId")) == "42")
        self.assertEqual(telegram_user["source"], "telegram")
        decrypt = next(row for row in payload["events"] if row.get("discordId") == "4242")
        self.assertEqual(decrypt["source"], "discord")
        self.assertEqual(decrypt["username"], "discorder")
        detail = app_server.build_user_detail(json.loads(STATS.read_text()) | {
            "chats": {str(discord_chat): raw["chats"][str(discord_chat)]},
            "events": [raw["events"][-1]],
        }, str(discord_chat))
        self.assertEqual(detail["chat"]["discordId"], "4242")
        self.assertEqual(detail["chat"]["source"], "discord")
        self.assertEqual(detail["chat"]["chatId"], str(discord_chat))

    def test_missing_license_store_does_not_break_console(self):
        missing = TMP_PATH / "missing.json"
        original = app_server.LICENSE_DB
        app_server.LICENSE_DB = missing
        try:
            payload = app_server.bot_stats_payload()
        finally:
            app_server.LICENSE_DB = original
        self.assertIn("not found", payload["workersError"])
        self.assertEqual(payload["workers"], [])
        self.assertEqual(payload["chats"][0]["username"], "ada")

    def test_phone_action_forwards_to_license_api(self):
        seen = {}

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, fmt, *args):
                return

            def do_POST(self):
                length = int(self.headers.get("Content-Length") or 0)
                seen["path"] = self.path
                seen["auth"] = self.headers.get("Authorization")
                seen["body"] = json.loads(self.rfile.read(length).decode())
                payload = json.dumps({"ok": True, "action": {"id": "act_1", "type": seen["body"].get("type")}}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        previous_base = os.environ.get("UNL_API_BASE")
        previous_token = os.environ.get("UNL_ADMIN_TOKEN")
        os.environ["UNL_API_BASE"] = f"http://127.0.0.1:{server.server_address[1]}"
        os.environ["UNL_ADMIN_TOKEN"] = "license-admin-token"
        try:
            status, payload = app_server.queue_phone_action("il-abc123-xy", "ping")
        finally:
            server.shutdown()
            server.server_close()
            if previous_base is None:
                os.environ.pop("UNL_API_BASE", None)
            else:
                os.environ["UNL_API_BASE"] = previous_base
            if previous_token is None:
                os.environ.pop("UNL_ADMIN_TOKEN", None)
            else:
                os.environ["UNL_ADMIN_TOKEN"] = previous_token
        self.assertEqual(status, 200)
        self.assertEqual(payload["action"]["id"], "act_1")
        self.assertEqual(seen["path"], "/admin/actions")
        self.assertEqual(seen["auth"], "Bearer license-admin-token")
        self.assertEqual(seen["body"]["code"], "FD-ABC123-XY")
        self.assertEqual(seen["body"]["type"], "ping")

    def test_phone_action_rejects_unknown_type(self):
        status, payload = app_server.queue_phone_action("IL-ABC123-XY", "force_update")
        self.assertEqual(status, 400)
        self.assertEqual(payload["error"], "invalid_action_type")

    def test_phone_action_hides_html_license_errors(self):
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_args):
                return

            def do_POST(self):
                body = b"<!DOCTYPE html><html><body><pre>Cannot POST /admin/actions</pre></body></html>"
                self.send_response(404)
                self.send_header("Content-Type", "text/html")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        previous_base = os.environ.get("UNL_API_BASE")
        previous_token = os.environ.get("UNL_ADMIN_TOKEN")
        os.environ["UNL_API_BASE"] = f"http://127.0.0.1:{server.server_address[1]}"
        os.environ["UNL_ADMIN_TOKEN"] = "license-admin-token"
        try:
            status, payload = app_server.queue_phone_action("IL-ABC123-XY", "ping")
        finally:
            server.shutdown()
            server.server_close()
            if previous_base is None:
                os.environ.pop("UNL_API_BASE", None)
            else:
                os.environ["UNL_API_BASE"] = previous_base
            if previous_token is None:
                os.environ.pop("UNL_ADMIN_TOKEN", None)
            else:
                os.environ["UNL_ADMIN_TOKEN"] = previous_token
        self.assertEqual(status, 404)
        self.assertEqual(payload["error"], "Phone actions are not available on the license API.")
        self.assertNotIn("<html", payload["error"].lower())


if __name__ == "__main__":
    unittest.main()
