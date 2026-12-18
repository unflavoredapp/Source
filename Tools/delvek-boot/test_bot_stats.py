#!/usr/bin/env python3
"""XIP stats store for Telegram store-bot admin console."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import bot_stats  # noqa: E402


class BotStatsTests(unittest.TestCase):
    def test_records_username_uses_and_downloads(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bot_stats.set_bot_identity(
                bot_id=42,
                username="xip_store_bot",
                first_name="XIP",
                root=root,
            )
            bot_stats.record_message(
                chat_id=8488643900,
                text="https://apps.apple.com/us/app/x/id1",
                username="alice",
                first_name="Alice",
                root=root,
            )
            bot_stats.record_download(
                chat_id=8488643900,
                adam="1",
                ok=True,
                detail="Example",
                username="alice",
                root=root,
                duration_s=45.2,
                version="1.2.3",
                country="us",
                size_bytes=12 * 1024 * 1024,
                path="phone",
                lore_code="IL-AD7B1E-8A",
            )
            snap = bot_stats.snapshot(root)
            self.assertEqual(snap["bot"]["username"], "xip_store_bot")
            self.assertEqual(snap["bot"]["id"], 42)
            self.assertEqual(snap["totals"]["messages"], 1)
            self.assertEqual(snap["totals"]["downloads"], 1)
            self.assertEqual(snap["totals"]["users"], 1)
            chat = snap["chats"]["8488643900"]
            self.assertEqual(chat["username"], "alice")
            self.assertEqual(chat["uses"], 1)
            self.assertEqual(chat["downloads"], 1)
            ok_events = [e for e in snap["events"] if e.get("kind") == "download_ok"]
            self.assertEqual(len(ok_events), 1)
            ev = ok_events[0]
            self.assertEqual(ev.get("duration"), "45s")
            self.assertEqual(ev.get("version"), "1.2.3")
            self.assertEqual(ev.get("country"), "US")
            self.assertEqual(ev.get("size"), "12 MB")
            self.assertEqual(ev.get("pathLabel"), "phone FairPlay")
            self.assertIn("45s", ev.get("text") or "")
            self.assertTrue((root / "xip" / "stats.json").is_file())

            bot_stats.record_message(
                chat_id=8488643900,
                text="/linklore IL-AD7B1E-8A",
                username="alice",
                root=root,
            )
            bot_stats.record_message(
                chat_id=8488643900,
                text="https://apps.apple.com/us/app/x/id1",
                username="alice",
                root=root,
            )
            snap2 = bot_stats.snapshot(root)
            kinds = [e.get("kind") for e in snap2["events"]]
            self.assertIn("command", kinds)
            self.assertIn("store_url", kinds)


if __name__ == "__main__":
    unittest.main()
