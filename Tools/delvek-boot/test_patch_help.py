#!/usr/bin/env python3
"""Patch Help keeps the latest non-IPA channel file and sends it on request."""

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

from delvek_boot import patch_help  # noqa: E402
from delvek_boot.tgstore import (  # noqa: E402
    Incoming,
    Outgoing,
    SessionBook,
    StoreBot,
    result_card_keyboard,
)


class PatchHelpTests(unittest.TestCase):
    def test_ipa_posts_are_not_patch_help_files(self) -> None:
        self.assertFalse(patch_help.is_patch_help_document("App.ipa"))
        self.assertFalse(patch_help.is_patch_help_document("App.tipa"))
        self.assertFalse(patch_help.is_patch_help_document("bundle.zip"))
        self.assertTrue(patch_help.is_patch_help_document("FairDumpPatch 2.dylib"))
        self.assertTrue(patch_help.is_patch_help_document("notes.txt"))

    def test_channel_document_is_saved_for_patch_help(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            source = root / "upload.bin"
            source.write_bytes(b"dylib-bytes")

            def fake_download(token, file_id, dest):
                dest.write_bytes(source.read_bytes())
                return dest.stat().st_size

            post = {
                "message_id": 91,
                "chat": {"id": -1001},
                "document": {
                    "file_name": "FairDumpPatch 2.dylib",
                    "file_id": "abc",
                    "file_size": 11,
                    "mime_type": "application/octet-stream",
                },
            }
            with mock.patch.dict(os.environ, {"STORE_BOT_TG_CHANNEL": "-1001"}, clear=False), mock.patch(
                "delvek_boot.channel_site._bot_download", side_effect=fake_download
            ):
                saved = patch_help.remember_channel_post("token", post, bot_root=root)
            self.assertIsNotNone(saved)
            self.assertEqual(patch_help.current_name(root), "FairDumpPatch 2.dylib")
            self.assertEqual(patch_help.current_file(root).read_bytes(), b"dylib-bytes")

            ipa_post = {
                "message_id": 92,
                "chat": {"id": -1001},
                "document": {"file_name": "App.ipa", "file_id": "ipa", "file_size": 4},
            }
            with mock.patch.dict(os.environ, {"STORE_BOT_TG_CHANNEL": "-1001"}, clear=False):
                self.assertIsNone(patch_help.remember_channel_post("token", ipa_post, bot_root=root))
            self.assertEqual(patch_help.current_name(root), "FairDumpPatch 2.dylib")

    def test_start_patchhelp_asks_for_an_app_post(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            out: list[Outgoing] = []
            bot = StoreBot(SessionBook(root / "sessions"), out.append, spawn=False, data_root=root)
            bot.handle(Incoming(9, 1, "/start patchhelp"))
            self.assertTrue(any("Tap Patch Help on the app message" in (msg.text or "") for msg in out))
            self.assertFalse(any(msg.document for msg in out))

    def test_start_does_not_show_patch_help(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            out: list[Outgoing] = []
            bot = StoreBot(SessionBook(root / "sessions"), out.append, spawn=False, data_root=root)
            bot.handle(Incoming(9, 1, "/start"))
            labels = [
                btn.get("text")
                for msg in out
                if isinstance(msg.reply_markup, dict)
                for row in msg.reply_markup.get("inline_keyboard") or []
                for btn in row
            ]
            self.assertTrue(labels)
            self.assertFalse(any("Patch Help" in str(label) for label in labels))

    def test_patched_ipa_uses_the_app_filename(self) -> None:
        from delvek_boot.tgstore import _patched_ipa_name

        name = _patched_ipa_name(
            {"displayName": "Swipewipe_Photo_Cleaner_v3.5.6-[FairDumpBot].ipa"},
            Path("-1004317220426_140_Swipewipe_Photo_Cleaner_v3.5.6-_FairDumpBot_.ipa"),
        )
        self.assertEqual(name, "Swipewipe_Photo_Cleaner_v3.5.6-[FairDumpBot]-patched.ipa")

    def test_patch_help_button_opens_the_file_link(self) -> None:
        with mock.patch.dict(os.environ, {"STORE_BOT_PATCH_HELP_URL": ""}, clear=False):
            kb = result_card_keyboard()
            self.assertEqual(kb["inline_keyboard"][0][0]["url"], "https://t.me/FairDumpBot?start=patchhelp")
            linked = result_card_keyboard(patch_message_id=136, show_tweak=True)
            self.assertEqual(linked["inline_keyboard"][0][0]["url"], "https://t.me/FairDumpBot?start=ph_136")
            self.assertEqual(linked["inline_keyboard"][0][1]["url"], "https://t.me/FairDumpBot?start=tw_136")
            plain = result_card_keyboard(patch_message_id=136, show_tweak=False)
            labels = [btn.get("text") for row in plain["inline_keyboard"] for btn in row]
            self.assertFalse(any("Tweak it" in str(label) for label in labels))


class PatchHelpExtraTests(unittest.TestCase):
    def test_saving_a_new_patch_keeps_the_premium_dylib(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            folder = patch_help.help_dir(root)
            folder.mkdir()
            current = folder / "FairDumpPatch 2.dylib"
            current.write_bytes(b"old")
            premium = folder / "PREMiUM_a4e0.dylib"
            premium.write_bytes(b"premium")
            (folder / "current.json").write_text(
                '{"fileName":"FairDumpPatch 2.dylib","storedName":"FairDumpPatch 2.dylib"}\n',
                encoding="utf-8",
            )
            newer = root / "FairDumpPatch 3.dylib"
            newer.write_bytes(b"new")
            patch_help.remember_download(
                root,
                file_name="FairDumpPatch 3.dylib",
                source=newer,
                chat_id="-1001",
                message_id=200,
            )
            self.assertEqual(patch_help.current_name(root), "FairDumpPatch 3.dylib")
            self.assertFalse(current.exists())
            self.assertEqual(premium.read_bytes(), b"premium")
            extras = patch_help.extra_dylibs(root, patch_help.current_file(root))
            self.assertEqual([path.name for path in extras], ["PREMiUM_a4e0.dylib"])

    def test_channel_premium_dylib_does_not_replace_the_patch(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            source = root / "upload.bin"
            source.write_bytes(b"premium-bytes")

            def fake_download(token, file_id, dest):
                dest.write_bytes(source.read_bytes())
                return dest.stat().st_size

            folder = patch_help.help_dir(root)
            folder.mkdir()
            (folder / "FairDumpPatch 2.dylib").write_bytes(b"patch")
            (folder / "current.json").write_text(
                '{"fileName":"FairDumpPatch 2.dylib","storedName":"FairDumpPatch 2.dylib"}\n',
                encoding="utf-8",
            )
            post = {
                "message_id": 180,
                "chat": {"id": -1001},
                "document": {
                    "file_name": "PREMiUM_a4e0.dylib",
                    "file_id": "prem",
                    "file_size": 13,
                    "mime_type": "application/octet-stream",
                },
            }
            with mock.patch.dict(os.environ, {"STORE_BOT_TG_CHANNEL": "-1001"}, clear=False), mock.patch(
                "delvek_boot.channel_site._bot_download", side_effect=fake_download
            ):
                saved = patch_help.remember_channel_post("token", post, bot_root=root)
            self.assertIsNotNone(saved)
            self.assertEqual(saved.name, "PREMiUM_a4e0.dylib")
            self.assertEqual(patch_help.current_name(root), "FairDumpPatch 2.dylib")
            self.assertEqual((folder / "PREMiUM_a4e0.dylib").read_bytes(), b"premium-bytes")


if __name__ == "__main__":
    unittest.main()
