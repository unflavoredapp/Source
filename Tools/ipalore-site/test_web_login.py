#!/usr/bin/env python3
"""Website login is confirmed by the Telegram bot."""
from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")
os.environ["IPALORE_STAFF"] = str(TMP_PATH / "staff.json")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")

import app_server  # noqa: E402


class WebLoginTest(unittest.TestCase):
    def test_bot_confirm_creates_a_session(self) -> None:
        started = app_server.start_web_login()
        code = started["code"]
        self.assertTrue(started["url"].startswith("https://t.me/FairDumpBot?start=login_"))
        status, payload, cookie = app_server.poll_web_login(code)
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "pending")
        self.assertIsNone(cookie)
        self.assertTrue(app_server.confirm_web_login(code, {
            "id": 42,
            "username": "lorefan",
            "first_name": "Lore",
        }))
        app_server.BOT_TOKEN = "token"
        app_server._MEMBER_CACHE.clear()
        with mock.patch.object(app_server, "user_in_site_channel", return_value=False):
            status, payload, cookie = app_server.poll_web_login(code)
        self.assertEqual(payload["status"], "need_channel")
        self.assertIsNone(cookie)
        app_server.BOT_TOKEN = ""
        status, payload, cookie = app_server.poll_web_login(code)
        self.assertEqual(status, 200)
        self.assertEqual(payload["user"]["username"], "lorefan")
        self.assertIn("ipalore_session=", cookie or "")
        status, payload, _cookie = app_server.poll_web_login(code)
        self.assertEqual(status, 404)

    def test_password_and_library_follow_the_telegram_account(self) -> None:
        user = {"id": 7, "username": "lorefan", "firstName": "Lore"}
        app_server.set_account_password(user, "long-enough")
        status, payload, cookie = app_server.login_with_password("lorefan", "long-enough")
        self.assertEqual(status, 200)
        self.assertEqual(payload["user"]["username"], "lorefan")
        self.assertIn("ipalore_session=", cookie or "")
        app_server.add_decrypt_request(user, "YouTube")
        app_server.set_library_app(user, "job_ready1", True)
        token = app_server.issue_library_token(user)
        snap = app_server.account_snapshot(user)
        self.assertEqual(snap["requests"][0]["query"], "YouTube")
        self.assertEqual(snap["library"], ["job_ready1"])
        self.assertTrue(token.startswith("ILIB-"))
        self.assertEqual(app_server.free_decrypts_left(user), 25)
        self.assertFalse(app_server.is_site_admin(user))

    def test_profile_photo_picks_the_largest_size(self) -> None:
        file_id = app_server._largest_profile_photo({
            "result": {
                "photos": [[
                    {"file_id": "small", "width": 160},
                    {"file_id": "large", "width": 640},
                ]]
            }
        })
        self.assertEqual(file_id, "large")
        self.assertEqual(app_server._largest_profile_photo({"result": {"photos": []}}), "")

    def test_admin_telegram_account_has_unlimited_decrypts(self) -> None:
        admin = {"id": 8488643900, "username": "mrzefie", "firstName": "Admin"}
        self.assertTrue(app_server.is_site_admin(admin))
        app_server.add_decrypt_request(admin, "Audiomack", consume=True)
        app_server.add_decrypt_request(admin, "Audiomack", consume=True)
        app_server.add_decrypt_request(admin, "Audiomack", consume=True)
        status = app_server.request_status(admin)
        self.assertTrue(status["unlimited"])
        guest = {"id": 8, "username": "guest", "firstName": "Guest"}
        for _ in range(25):
            app_server.add_decrypt_request(guest, "YouTube", consume=True)
        self.assertEqual(app_server.free_decrypts_left(guest), 0)
        self.assertEqual(app_server.free_bytes_left(guest), app_server.FREE_DECRYPT_BYTES)
        self.assertFalse(app_server.request_status(guest)["unlimited"])
        app_server.save_staff([55])
        staff = {"id": 55, "username": "helper", "firstName": "Help"}
        self.assertTrue(app_server.is_site_staff(staff))
        self.assertFalse(app_server.is_site_admin(staff))
        self.assertTrue(app_server.request_status(staff)["unlimited"])
        self.assertTrue(app_server.request_status(admin)["founder"])
        self.assertTrue(app_server.request_status(staff)["staff"])
        self.assertFalse(app_server.request_status(staff)["founder"])
        self.assertEqual(app_server.request_status(guest)["freeDecrypts"], 25)
        self.assertFalse(app_server.is_site_staff(guest))


if __name__ == "__main__":
    unittest.main()
