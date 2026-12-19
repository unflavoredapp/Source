#!/usr/bin/env python3
"""Website /admin should attach live phone worker check-ins."""
from __future__ import annotations

import json
import os
import sys
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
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
    "bot": {"active": True, "username": "iFetch_Bot"},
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
    "installs": {
        "IL-ABC123-XY": {
            "code": "IL-ABC123-XY",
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
            "worker": {
                "lastBeatAt": STALE,
                "armed": True,
                "busy": True,
                "battery": 10,
                "appState": "active",
            },
        },
    }
}))

os.environ["IPALORE_BOT_STATS"] = str(STATS)
os.environ["IPALORE_LICENSE_DB"] = str(LICENSES)

import app_server  # noqa: E402


class AdminWorkerTests(unittest.TestCase):
    def test_home_payload_shows_phone_check_in(self):
        payload = app_server.bot_stats_payload()
        self.assertEqual(payload["workersError"], "")
        self.assertEqual(payload["totals"]["phoneWorkersOnline"], 1)
        self.assertEqual(payload["totals"]["phoneWorkersArmed"], 1)
        live = next(row for row in payload["workers"] if row["code"] == "IL-ABC123-XY")
        self.assertTrue(live["online"])
        self.assertTrue(live["armed"])
        self.assertTrue(live["busy"])
        self.assertEqual(live["battery"], 64)
        self.assertEqual(live["appState"], "background")
        self.assertEqual(live["freeDiskMB"], 1200)
        stale = next(row for row in payload["workers"] if row["code"] == "IL-OLD000-ZZ")
        self.assertFalse(stale["online"])
        self.assertFalse(stale["armed"])
        self.assertFalse(stale["busy"])
        chat = payload["chats"][0]
        self.assertEqual(chat["loreCodes"], ["IL-ABC123-XY"])
        self.assertEqual(chat["workers"][0]["battery"], 64)
        event = payload["events"][0]
        self.assertEqual(event["loreCode"], "IL-ABC123-XY")
        self.assertEqual(event["worker"]["jobId"], "job_live")
        self.assertEqual(event["worker"]["link"], "sse")

    def test_profile_shows_associated_phone(self):
        detail = app_server.build_user_detail(json.loads(STATS.read_text()), "42")
        self.assertIsNotNone(detail)
        self.assertEqual(detail["loreCodes"], ["IL-ABC123-XY"])
        worker = detail["workers"][0]
        self.assertTrue(worker["online"])
        self.assertEqual(worker["appState"], "background")
        self.assertEqual(detail["decrypts"][0]["worker"]["battery"], 64)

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


if __name__ == "__main__":
    unittest.main()
