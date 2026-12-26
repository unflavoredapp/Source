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
from delvek_boot import store_accounts  # noqa: E402
from delvek_boot.tgstore import Incoming, SessionBook, StoreBot  # noqa: E402


class _FakeAPI:
    def __init__(self) -> None:
        self.posts = 0
        self.patches = 0
        self.uploads = 0
        self.last_post = None

    def call(self, method: str, path: str, payload=None, raw=None, content_type: str = "application/json"):
        if method == "POST":
            self.posts += 1
            self.last_post = payload
            if isinstance(payload, dict):
                self.last_post = dict(payload)
                self.last_post["_channel"] = path.split("/")[2] if path.startswith("/channels/") else ""
            return {"id": "100"}
        if method == "PATCH":
            self.patches += 1
            return {"id": path.rsplit("/", 1)[-1]}
        return {}

    def upload(self, channel_id: str, text: str, path: Path, components: list):
        self.uploads += 1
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

    def test_rate_limited_edit_retries_instead_of_posting(self) -> None:
        class RateAPI(_FakeAPI):
            def __init__(self) -> None:
                super().__init__()
                self.fail_once = True

            def call(self, method, path, payload=None, raw=None, content_type="application/json"):
                if method == "PATCH" and self.fail_once:
                    self.fail_once = False
                    self.patches += 1
                    raise RuntimeError("Discord PATCH failed: 429 rate limited")
                return super().call(method, path, payload, raw, content_type)

        api = RateAPI()
        bridge = discord_store_bot.DiscordBridge(api, bot=None)
        chat = discord_store_bot.namespaced_id(42)
        bridge.remember(chat, "chan")
        first = bridge.emit(discord_store_bot.Outgoing(chat, "Processing"))
        with self.assertRaises(RuntimeError):
            bridge.emit(discord_store_bot.Outgoing(chat, "Decrypt", edit_message_id=first))
        self.assertEqual(api.posts, 1)
        self.assertEqual(api.patches, 1)

    def test_discord_api_waits_out_a_rate_limit(self) -> None:
        import io
        import urllib.error
        from unittest import mock

        calls = {"n": 0}

        class _Resp:
            def read(self):
                return b'{"id":"55"}'
            def __enter__(self):
                return self
            def __exit__(self, *args):
                return False

        def fake_urlopen(req, timeout=60):
            calls["n"] += 1
            if calls["n"] == 1:
                raise urllib.error.HTTPError(
                    req.full_url,
                    429,
                    "rate limited",
                    hdrs=None,
                    fp=io.BytesIO(b'{"message":"You are being rate limited.","retry_after":0.01}'),
                )
            return _Resp()

        api = discord_store_bot.DiscordAPI("token")
        with mock.patch("discord_store_bot.urllib.request.urlopen", side_effect=fake_urlopen):
            with mock.patch("discord_store_bot.time.sleep") as slept:
                payload = api.call("PATCH", "/channels/1/messages/2", {"content": "hi"})
        self.assertEqual(payload, {"id": "55"})
        self.assertEqual(calls["n"], 2)
        self.assertTrue(slept.called)

    def test_large_ipa_gets_a_temporary_download_link(self) -> None:
        import tempfile
        from unittest import mock

        api = _FakeAPI()
        bridge = discord_store_bot.DiscordBridge(api, bot=None)
        chat = discord_store_bot.namespaced_id(42)
        bridge.remember(chat, "chan")
        with tempfile.TemporaryDirectory() as td:
            ipa = Path(td) / "Spotify.ipa"
            ipa.write_bytes(b"x" * (discord_store_bot.MAX_UPLOAD + 1))
            with mock.patch.object(
                discord_store_bot,
                "publish_temp_download",
                return_value="https://fairdump.com/t/abc/Spotify.ipa",
            ):
                bridge.emit(discord_store_bot.Outgoing(chat, "Spotify", document=ipa))
        self.assertEqual(api.posts, 1)
        self.assertEqual(api.uploads, 0)
        self.assertIn("https://fairdump.com/t/abc/Spotify.ipa", (api.last_post or {}).get("content") or "")
        self.assertIn("expires in 5 minutes", (api.last_post or {}).get("content") or "")

    def test_temp_download_hosts_locally_without_the_api(self) -> None:
        import tempfile
        from unittest import mock

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            downloads = root / "downloads"
            downloads.mkdir()
            ipa = root / "Spotify.ipa"
            ipa.write_bytes(b"spotify-ipa")
            with mock.patch.dict(
                "os.environ",
                {
                    "STORE_BOT_DIR": str(root),
                    "IPALORE_TEMP_DOWNLOADS": str(downloads),
                },
            ):
                with mock.patch.object(
                    discord_store_bot,
                    "_publish_temp_download_api",
                    side_effect=RuntimeError("api down"),
                ):
                    with mock.patch.object(discord_store_bot.time, "sleep"):
                        url = discord_store_bot.publish_temp_download(ipa)
            self.assertTrue(url.startswith("https://fairdump.com/t/"))
            self.assertTrue(url.endswith("/Spotify.ipa"))
            hosted = list(downloads.glob("*/Spotify.ipa"))
            self.assertEqual(len(hosted), 1)
            self.assertEqual(hosted[0].read_bytes(), b"spotify-ipa")

    def test_discord_help_hides_operator_commands(self) -> None:
        import tempfile
        from unittest import mock

        chat = discord_store_bot.namespaced_id(42)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            out: list = []
            bot = StoreBot(SessionBook(root / "sessions"), out.append, spawn=False, data_root=root)
            with mock.patch.object(store_accounts, "is_admin_chat", return_value=True):
                bot.handle(Incoming(chat, 1, "/help", user_id=chat))
        text = "\n".join(m.text or "" for m in out)
        self.assertIn("Compatible with USA", text)
        for command in (
            "/accounts",
            "/addaccount",
            "/removeaccount",
            "/proxies",
            "/setproxy",
            "/worker",
            "/linklore",
            "/unlinklore",
            "/fairid",
            "/unlinkfairid",
            "/safetylock",
            "/cancel",
            "/welcomehelp",
            "/joingate",
        ):
            self.assertNotIn(command, text)

    def test_busy_job_keeps_the_original_discord_channel(self) -> None:
        class _Book:
            def step(self, chat_id: int) -> str:
                return "busy"

        class _Bot:
            book = _Book()

            def handle(self, incoming) -> None:
                return None

        api = _FakeAPI()
        bridge = discord_store_bot.DiscordBridge(api, bot=_Bot())
        chat = discord_store_bot.namespaced_id(42)
        bridge.remember(chat, "dm-channel")
        bridge.handle_text(
            channel_id="guild-channel",
            user={"id": "42", "username": "mrzefv"},
            text="https://apps.apple.com/app/id1",
        )
        self.assertEqual(bridge.channels[chat], "dm-channel")
        bridge._reply.channel = "guild-channel"
        bridge.emit(discord_store_bot.Outgoing(chat, "Still working on the last request."))
        self.assertEqual((api.last_post or {}).get("_channel"), "guild-channel")
        bridge._reply.channel = None
        bridge.emit(discord_store_bot.Outgoing(chat, "Download link"))
        self.assertEqual((api.last_post or {}).get("_channel"), "dm-channel")

    def test_discord_ids_do_not_collide_with_telegram_ids(self) -> None:
        self.assertNotEqual(discord_store_bot.namespaced_id(8488643900), 8488643900)
        self.assertEqual(
            discord_store_bot.namespaced_id(8488643900) & discord_store_bot.DISCORD_ID_FLAG,
            discord_store_bot.DISCORD_ID_FLAG,
        )


if __name__ == "__main__":
    unittest.main()
