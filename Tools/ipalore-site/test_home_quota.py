#!/usr/bin/env python3
"""Homepage shows guest quota and browses the decrypted library."""
from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")

import app_server  # noqa: E402

ROOT = Path(__file__).resolve().parent


class HomeQuotaTest(unittest.TestCase):
    def test_guest_quota_starts_at_ten_decrypts(self) -> None:
        payload = app_server.quota_payload(None, "a" * 32, "203.0.113.10")
        self.assertTrue(payload["guest"])
        self.assertEqual(payload["name"], "Guest")
        self.assertEqual(payload["freeDecryptsLeft"], 10)
        self.assertFalse(payload["unlimited"])

    def test_signed_in_quota_is_twenty_five_decrypts(self) -> None:
        self.assertEqual(app_server.FREE_DECRYPTS, 25)
        self.assertEqual(app_server.GUEST_DECRYPTS, 10)

    def test_homepage_markup_keeps_search_and_browse(self) -> None:
        html = (ROOT / "index.html").read_text()
        self.assertIn('id="heroWho">Guest</span>', html)
        self.assertIn('id="heroQuota"', html)
        self.assertIn("/icons/iphone.png", html)
        self.assertIn("/icons/ipad.png", html)
        self.assertIn("/icons/appletv.png?v=3", html)
        self.assertIn("/icons/watch.png", html)
        self.assertIn("/icons/vision.png", html)
        self.assertIn("/icons/testflight.png", html)
        self.assertIn("TestFlight link", html)
        self.assertIn('id="heroLogin"', html)
        self.assertLess(html.index('id="heroLogin"'), html.index('id="searchForm"'))
        self.assertLess(html.index('id="heroLogin"'), html.index('class="hero-box"'))
        self.assertIn("Log in</a> for 25 decrypts a day", html)
        self.assertIn("10 decrypts left", html)
        self.assertIn('id="searchForm"', html)
        self.assertIn('id="browseBtn" href="/apps">Browse</a>', html)
        self.assertNotIn('form="searchForm">Search</button>', html)
        script = (ROOT / "store.js").read_text()
        self.assertIn('fetch("/api/quota"', script)
        self.assertIn("function paintHeroQuota", script)
        self.assertIn("testflight\\.apple\\.com", script)


if __name__ == "__main__":
    unittest.main()
