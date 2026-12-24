#!/usr/bin/env python3
"""Discord store bot keeps the Telegram commands and welcome wording."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

import discord_store_bot  # noqa: E402


class _FakeAPI:
    def __init__(self) -> None:
        self.posts = 0
        self.patches = 0

    def call(self, method: str, path: str, payload=None, raw=None, content_type: str = "application/json"):
        if method == "POST":
            self.posts += 1
            return {"id": "100"}
        if method == "PATCH":
            self.patches += 1
            return {"id": path.rsplit("/", 1)[-1]}
        return {}

    def upload(self, channel_id: str, text: str, path: Path, components: list):
        self.posts += 1
        return {"id": "101"}


class DiscordStoreBotTest(unittest.TestCase):
    def test_welcome_markup_becomes_plain_discord_text(self) -> None:
        raw = '<tg-emoji emoji-id="1">✨</tg-emoji> FairDump\n<b>Devices</b>'
        self.assertEqual(discord_store_bot.plain_text(raw), "✨ FairDump\nDevices")

    def test_slash_command_keeps_the_telegram_command_text(self) -> None:
        self.assertEqual(
            discord_store_bot.slash_text("watch", [{"value": "https://apps.apple.com/us/app/id1"}]),
            "/watch https://apps.apple.com/us/app/id1",
        )
        self.assertEqual(discord_store_bot.slash_text("start", []), "/start")

    def test_version_buttons_become_discord_components(self) -> None:
        markup = {"inline_keyboard": [[
            {"text": "v8.45.2 ★", "callback_data": "v:1041517543:US:898480188:w"},
        ], [
            {"text": "Join channel", "url": "https://t.me/+example"},
        ]]}
        components = discord_store_bot.keyboard_components(markup)
        self.assertEqual(components[0]["components"][0]["custom_id"], "v:1041517543:US:898480188:w")
        self.assertEqual(components[0]["components"][1]["url"], "https://t.me/+example")

    def test_status_edit_returns_the_same_discord_message(self) -> None:
        api = _FakeAPI()
        bridge = discord_store_bot.DiscordBridge(api, bot=None)
        chat = discord_store_bot.namespaced_id(42)
        bridge.remember(chat, "chan")
        first = bridge.emit(discord_store_bot.Outgoing(chat, "Processing"))
        edited = bridge.emit(discord_store_bot.Outgoing(chat, "Upload", edit_message_id=first))
        self.assertEqual(first, 100)
        self.assertEqual(edited, 100)
        self.assertEqual(api.posts, 1)
        self.assertEqual(api.patches, 1)

        def emit(msg):
            return bridge.emit(msg)

        self.assertEqual(emit(discord_store_bot.Outgoing(chat, " again", edit_message_id=first)), first)

    def test_login_records_the_discord_bot_identity(self) -> None:
        import tempfile
        from delvek_boot import bot_stats

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bot_stats.set_discord_bot_identity(
                bot_id=1585579718462406738,
                username="FairDump",
                first_name="FairDump",
                root=root,
            )
            snap = bot_stats.snapshot(root)
            self.assertEqual(snap["discordBot"]["id"], 1585579718462406738)
            self.assertEqual(snap["discordBot"]["username"], "FairDump")
            self.assertIsNone(snap["bot"]["username"])

    def test_discord_ids_do_not_collide_with_telegram_ids(self) -> None:
        self.assertNotEqual(discord_store_bot.namespaced_id(8488643900), 8488643900)
        self.assertEqual(
            discord_store_bot.namespaced_id(8488643900) & discord_store_bot.DISCORD_ID_FLAG,
            discord_store_bot.DISCORD_ID_FLAG,
        )


if __name__ == "__main__":
    unittest.main()
