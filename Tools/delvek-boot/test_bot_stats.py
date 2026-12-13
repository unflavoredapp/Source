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
            self.assertTrue(any(e.get("kind") == "download_ok" for e in snap["events"]))
            self.assertTrue((root / "xip" / "stats.json").is_file())


if __name__ == "__main__":
    unittest.main()
