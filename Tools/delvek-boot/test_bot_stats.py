#!/usr/bin/env python3
"""XIP stats store for Telegram store-bot admin console."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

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
                job_id="job-1",
                sha256="a" * 64,
                timeline=[
                    {"step": "Request accepted", "detail": "adam 1", "ok": True},
                    {"step": "FairPlay", "detail": "job-1", "ok": True},
                ],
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
            self.assertEqual(ev.get("jobId"), "job-1")
            self.assertEqual(ev.get("sha256"), "a" * 64)
            self.assertEqual(len(ev.get("timeline") or []), 2)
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

    def test_ops_events_decrypt_proxy_transfer_and_limit(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bot_stats.record_decrypt(
                chat_id=1,
                adam="99",
                ok=True,
                detail="App",
                username="bob",
                job_id="j2",
                lore_code="IL-AAAAAA-AA",
                path="phone",
                root=root,
            )
            bot_stats.record_proxy_retry(
                chat_id=1,
                adam="99",
                detail="US failed — next",
                from_path="direct",
                to_path="pool",
                job_id="j2",
                root=root,
            )
            bot_stats.record_transfer(
                chat_id=1,
                adam="99",
                detail="App",
                version="1.0",
                size_bytes=1024 * 1024,
                path="cache",
                job_id="j2",
                root=root,
            )
            bot_stats.record_download(
                chat_id=1,
                adam="99",
                ok=False,
                detail="Apple ID locked",
                path="pool",
                root=root,
            )
            snap = bot_stats.snapshot(root)
            chat = snap["chats"]["1"]
            self.assertEqual(chat["decrypts"], 1)
            self.assertEqual(chat["proxyRetries"], 1)
            self.assertEqual(chat["transfers"], 1)
            self.assertEqual(snap["totals"]["decrypts"], 1)
            kinds = [e.get("kind") for e in snap["events"]]
            self.assertIn("decrypt_ok", kinds)
            self.assertIn("proxy_retry", kinds)
            self.assertIn("transferred", kinds)
            fail = [e for e in snap["events"] if e.get("kind") == "download_fail"][0]
            self.assertEqual(fail.get("failReason"), "apple_lock")
            self.assertEqual(fail.get("decrypts"), 1)

            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_DECRYPT_LIMIT": "1", "STORE_BOT_DECRYPT_WINDOW_H": "24"},
                clear=False,
            ):
                allowed, used, limit = bot_stats.check_decrypt_limit(1, root=root)
                self.assertFalse(allowed)
                self.assertEqual(used, 1)
                self.assertEqual(limit, 1)

            bot_stats.record_download(
                chat_id=1,
                adam="99",
                ok=True,
                detail="App",
                size_bytes=4 * 1024 * 1024 * 1024,
                root=root,
            )
            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_DECRYPT_LIMIT": "15", "STORE_BOT_DECRYPT_BYTES": str(4 * 1024 * 1024 * 1024)},
                clear=False,
            ):
                allowed, used, limit = bot_stats.check_decrypt_limit(1, root=root)
                self.assertFalse(allowed)
                self.assertEqual(
                    bot_stats.decrypt_bytes_for_chat(1, root=root, window_s=24 * 3600),
                    4 * 1024 * 1024 * 1024,
                )

    def test_discord_identity_stays_beside_telegram(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bot_stats.set_bot_identity(
                bot_id=9185327954,
                username="FairDumpBot",
                first_name="FairDump",
                root=root,
            )
            bot_stats.set_discord_bot_identity(
                bot_id=1585579718462406738,
                username="FairDump",
                first_name="FairDump",
                root=root,
            )
            discord_chat = 4611686018427387904 | 4242
            bot_stats.record_message(
                chat_id=discord_chat,
                text="/start",
                username="discorder",
                first_name="Discord User",
                root=root,
            )
            bot_stats.record_decrypt(
                chat_id=discord_chat,
                adam="99",
                ok=True,
                detail="App",
                username="discorder",
                root=root,
            )
            snap = bot_stats.snapshot(root)
            self.assertEqual(snap["bot"]["username"], "FairDumpBot")
            self.assertEqual(snap["bot"]["id"], 9185327954)
            self.assertEqual(snap["discordBot"]["username"], "FairDump")
            self.assertEqual(snap["discordBot"]["id"], 1585579718462406738)
            self.assertTrue(snap["discordBot"]["lastActivityAt"])
            chat = snap["chats"][str(discord_chat)]
            self.assertEqual(chat["username"], "discorder")
            self.assertEqual(chat["source"], "discord")
            self.assertEqual(chat["discordId"], "4242")
            decrypt = [e for e in snap["events"] if e.get("kind") == "decrypt_ok"][0]
            self.assertEqual(decrypt["source"], "discord")
            self.assertEqual(decrypt["discordId"], "4242")
            self.assertEqual(decrypt["username"], "discorder")

    def test_suspend_and_restore(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bot_stats.set_suspended(
                42, suspended=True, reason="abuse", username="bob", root=root
            )
            self.assertTrue(bot_stats.is_suspended(42, root=root))
            snap = bot_stats.snapshot(root)
            self.assertTrue(snap["chats"]["42"]["suspended"])
            kinds = [e.get("kind") for e in snap["events"]]
            self.assertIn("user_suspend", kinds)
            bot_stats.set_suspended(42, suspended=False, root=root)
            self.assertFalse(bot_stats.is_suspended(42, root=root))


if __name__ == "__main__":
    unittest.main()
