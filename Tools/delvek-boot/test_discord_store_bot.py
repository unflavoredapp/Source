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

    def test_discord_ids_do_not_collide_with_telegram_ids(self) -> None:
        self.assertNotEqual(discord_store_bot.namespaced_id(8488643900), 8488643900)
        self.assertEqual(
            discord_store_bot.namespaced_id(8488643900) & discord_store_bot.DISCORD_ID_FLAG,
            discord_store_bot.DISCORD_ID_FLAG,
        )


if __name__ == "__main__":
    unittest.main()
