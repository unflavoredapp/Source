#!/usr/bin/env python3
"""Telegram Patch Help adds the extra dylib, and Tweak it lists acquired sets."""

from __future__ import annotations

import json
import os
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import patch_help, tweak_sets  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


def _write_library(root: Path) -> Path:
    library = root / "dylib-library"
    folder = library / "Spotify (com.spotify.client)"
    folder.mkdir(parents=True)
    (folder / "app.json").write_text(
        json.dumps({"name": "Spotify", "bundleId": "com.spotify.client"}) + "\n",
        encoding="utf-8",
    )
    first = folder / "54cfd9fe56468f42"
    first.mkdir()
    (first / "set.json").write_text(
        json.dumps({"repo": "https://fastsign.dev/repo.lite.json", "name": "Alan's Gigantic Repo"}) + "\n",
        encoding="utf-8",
    )
    (first / "spotifyglass.dylib").write_bytes(b"glass")
    (first / "Shaders.dylib").write_bytes(b"shaders")
    other = library / "Vitrine (com.spotify.client)"
    other.mkdir()
    (other / "app.json").write_text(
        json.dumps({"name": "Vitrine", "bundleId": "com.spotify.client"}) + "\n",
        encoding="utf-8",
    )
    second = other / "54cfd9fe56468f42"
    second.mkdir()
    (second / "set.json").write_text(
        json.dumps({"repo": "https://fastsign.dev/repo.lite.json", "name": "Alan's Gigantic Repo"}) + "\n",
        encoding="utf-8",
    )
    (second / "zxPluginsInject.dylib").write_bytes(b"zx")
    return library


def _cache_spotify(root: Path, message_id: int = 167) -> None:
    path = root / "xip" / "channel_cache.json"
    path.parent.mkdir(parents=True)
    path.write_text(
        json.dumps({
            "items": {
                "324684580|9.1.90": {
                    "messageId": message_id,
                    "channelId": -1001,
                    "trackName": "Spotify: Music and Podcasts",
                    "bundleId": "com.spotify.client",
                    "version": "9.1.90",
                    "displayName": "Spotify_v9.1.90-[FairDumpBot].ipa",
                }
            }
        })
        + "\n",
        encoding="utf-8",
    )


class TelegramTweakTests(unittest.TestCase):
    def test_tweak_button_only_when_the_app_has_dylib_sets(self) -> None:
        from delvek_boot.tgstore import message_has_tweak_sets, result_card_keyboard

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            library = _write_library(root)
            _cache_spotify(root)
            with mock.patch.dict(os.environ, {"IPALORE_DYLIB_LIBRARY": str(library)}, clear=False):
                self.assertTrue(message_has_tweak_sets(167, root))
                self.assertFalse(message_has_tweak_sets(999, root))
                shown = result_card_keyboard(patch_message_id=167, data_root=root)
                hidden = result_card_keyboard(patch_message_id=999, data_root=root)
            shown_labels = [btn.get("text") for row in shown["inline_keyboard"] for btn in row]
            hidden_labels = [btn.get("text") for row in hidden["inline_keyboard"] for btn in row]
            self.assertTrue(any("Tweak it" in str(label) for label in shown_labels))
            self.assertFalse(any("Tweak it" in str(label) for label in hidden_labels))

    def test_sets_match_spotify_by_bundle_id(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            library = _write_library(Path(td))
            rows = tweak_sets.sets_for_app("Spotify: Music and Podcasts", "com.spotify.client", library=library)
            self.assertEqual([row["name"] for row in rows], ["Spotify", "Vitrine"])
            self.assertEqual([path.name for path in rows[0]["dylibs"]], ["Shaders.dylib", "spotifyglass.dylib"])

    def test_patch_help_injects_the_premium_dylib(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            folder = patch_help.help_dir(root)
            folder.mkdir()
            patch = folder / "FairDumpPatch 2.dylib"
            patch.write_bytes(b"patch")
            premium = folder / "PREMiUM_a4e0.dylib"
            premium.write_bytes(b"premium")
            (folder / "current.json").write_text(
                '{"fileName":"FairDumpPatch 2.dylib","storedName":"FairDumpPatch 2.dylib"}\n',
                encoding="utf-8",
            )
            source = root / "Spotify.ipa"
            source.write_bytes(b"ipa")
            seen: dict = {}

            def fake_inject(ipa, dylib, dest, extras=None):
                seen["extras"] = [path.name for path in extras or []]
                dest.write_bytes(b"patched")
                return dest

            out: list[Outgoing] = []
            bot = StoreBot(SessionBook(root / "sessions"), out.append, spawn=False, data_root=root, out_dir=root / "out")
            with mock.patch.object(patch_help, "channel_ipa", return_value=source), mock.patch(
                "delvek_boot.ipa_inject.inject_ipa", side_effect=fake_inject
            ), mock.patch.object(bot, "_send_patched_ipa"):
                bot.handle(Incoming(9, 1, "/start ph_167"))
            self.assertEqual(seen.get("extras"), ["PREMiUM_a4e0.dylib"])

    def test_tweak_it_shows_sets_then_one_subset(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            library = _write_library(root)
            _cache_spotify(root)
            source = root / "Spotify.ipa"
            with zipfile.ZipFile(source, "w") as zout:
                zout.writestr("Payload/App.app/Info.plist", b"plist")
            seen: dict = {}

            def fake_inject(ipa, dylibs, dest):
                seen["dylibs"] = [path.name for path in dylibs]
                dest.write_bytes(b"tweaked")
                return dest

            out: list[Outgoing] = []
            bot = StoreBot(SessionBook(root / "sessions"), out.append, spawn=False, data_root=root, out_dir=root / "out")
            with mock.patch.dict(os.environ, {"IPALORE_DYLIB_LIBRARY": str(library)}, clear=False):
                bot.handle(Incoming(9, 1, "/start tw_167"))
            menu = next(msg for msg in out if msg.reply_markup)
            labels = [btn["text"] for row in menu.reply_markup["inline_keyboard"] for btn in row]
            self.assertEqual(labels, ["Spotify", "Vitrine"])
            self.assertIn("Choose a dylib set", menu.text)

            out.clear()
            bot.handle_callback(Incoming(9, 44, "", callback_data="tw:s:0"))
            opened = out[-1]
            labels = [btn["text"] for row in opened.reply_markup["inline_keyboard"] for btn in row]
            self.assertEqual(opened.edit_message_id, 44)
            self.assertEqual(labels[0], "Spotify")
            self.assertNotIn("Vitrine", labels)
            self.assertTrue(any(label.endswith("Shaders.dylib") for label in labels))
            self.assertIn("Tweak selected", labels)

            bot.handle_callback(Incoming(9, 44, "", callback_data="tw:d:0"))
            with mock.patch.object(patch_help, "channel_ipa", return_value=source), mock.patch(
                "delvek_boot.ipa_inject.inject_ipa_dylibs", side_effect=fake_inject
            ), mock.patch.object(bot, "_send_patched_ipa") as send:
                bot.handle_callback(Incoming(9, 44, "", callback_data="tw:go"))
            self.assertEqual(seen.get("dylibs"), ["Shaders.dylib"])
            self.assertTrue(send.called)
            self.assertTrue(str(send.call_args[0][1]).endswith("-tweaked.ipa"))

    def test_large_tweaked_ipa_is_copied_then_removed_from_the_channel(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            dest = root / "Spotify-tweaked.ipa"
            dest.write_bytes(b"x" * (50 * 1024 * 1024))
            out: list[Outgoing] = []
            bot = StoreBot(SessionBook(root / "sessions"), out.append, spawn=False, data_root=root, out_dir=root / "out")
            deleted: list[int] = []
            with mock.patch("delvek_boot.tg_user_send.available", return_value=True), mock.patch(
                "delvek_boot.tg_user_send.download_channel_thumb", side_effect=RuntimeError("no thumb")
            ), mock.patch(
                "delvek_boot.tg_user_send.upload_to_channel", return_value=(-1001, 173)
            ), mock.patch(
                "delvek_boot.tg_user_send.delete_channel_message", side_effect=lambda mid, root=None: deleted.append(mid)
            ), mock.patch.object(bot, "_paint_channel_post"):
                bot._send_patched_ipa(
                    9,
                    dest,
                    {"bundleId": "com.spotify.client", "version": "9.1.90"},
                    167,
                    added=["Shaders.dylib", "spotifyglass.dylib"],
                )
            copied = [msg for msg in out if msg.copy_message_id == 173]
            self.assertEqual(len(copied), 1)
            self.assertIn("Patched: yes\nShaders.dylib\nspotifyglass.dylib", copied[0].text)
            self.assertEqual(deleted, [173])


if __name__ == "__main__":
    unittest.main()
