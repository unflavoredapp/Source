#!/usr/bin/env python3
"""Homepage search box shows guest quota, device support, and Browse."""
from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent


class HomeQuotaTest(unittest.TestCase):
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
        self.assertIn("10 decrypts left", html)
        self.assertIn('id="searchForm"', html)
        self.assertIn('id="browseBtn" href="/apps">Browse</a>', html)
        self.assertNotIn('form="searchForm">Search</button>', html)
        script = (ROOT / "store.js").read_text()
        self.assertIn('fetch("/api/quota"', script)
        self.assertIn("function paintHeroQuota", script)
        self.assertIn("testflight\\.apple\\.com", script)
        self.assertTrue((ROOT / "icons" / "testflight.png").is_file())


if __name__ == "__main__":
    unittest.main()
