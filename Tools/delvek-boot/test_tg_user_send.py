#!/usr/bin/env python3
"""Premium Telegram channel-card helpers."""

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

from delvek_boot import tg_user_send  # noqa: E402
from delvek_boot.tgstore import (  # noqa: E402
    branded_ipa_name,
    ipa_caption_fields,
    result_card_caption,
    result_card_keyboard,
)


class TgUserSendTests(unittest.TestCase):
    def test_upload_workers_clamped(self) -> None:
        from delvek_boot import tg_fast_upload

        with mock.patch.dict(os.environ, {"STORE_BOT_TG_UPLOAD_WORKERS": "99"}, clear=False):
            self.assertEqual(tg_fast_upload.upload_workers(), 16)
        with mock.patch.dict(os.environ, {"STORE_BOT_TG_UPLOAD_WORKERS": "0"}, clear=False):
            self.assertEqual(tg_fast_upload.upload_workers(), 1)

    def test_normalize_channel_ref(self) -> None:
        self.assertEqual(
            tg_user_send.normalize_channel_ref("-1004317220426"),
            "-1004317220426",
        )
        self.assertEqual(
            tg_user_send.normalize_channel_ref("1004317220426"),
            "-1004317220426",
        )
        self.assertEqual(
            tg_user_send.normalize_channel_ref("4317220426"),
            "-1004317220426",
        )
        self.assertEqual(
            tg_user_send.normalize_channel_ref("https://t.me/+e3BiOpG8QEw5MTEx"),
            "https://t.me/+e3BiOpG8QEw5MTEx",
        )

    def test_max_attach_without_channel_is_bot_limit(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            with mock.patch.dict(os.environ, {}, clear=False):
                for key in (
                    "STORE_BOT_TG_API_ID",
                    "STORE_BOT_TG_API_HASH",
                    "STORE_BOT_TG_SESSION",
                    "STORE_BOT_TG_CHANNEL",
                ):
                    os.environ.pop(key, None)
                self.assertFalse(tg_user_send.available(Path(td)))
                self.assertEqual(tg_user_send.max_attach_bytes(Path(td)), 49 * 1024 * 1024)

    def test_available_needs_channel_and_session(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_TG_API_ID": "12345",
                "STORE_BOT_TG_API_HASH": "abcdef",
                "STORE_BOT_TG_SESSION": "1AgA...",
                "STORE_BOT_TG_CHANNEL": "-100123",
            },
            clear=False,
        ):
            self.assertTrue(tg_user_send.available())
            self.assertGreater(tg_user_send.max_attach_bytes(), 100 * 1024 * 1024)

    def test_card_caption_and_name(self) -> None:
        name = branded_ipa_name(app_name="Star Desk", version="1.6.1", fallback="x.ipa")
        self.assertIn("Star_Desk_v1.6.1-", name)
        tv_name = branded_ipa_name(app_name="YouTube", version="4.54.01", fallback="x.ipa", platform="tvOS")
        self.assertEqual(tv_name, "YouTube_(tvOS)_4.54.01.ipa")
        self.assertTrue(name.endswith(".ipa"))
        caption = result_card_caption(
            bundle_id="com.stardesk",
            version="1.6.1",
            min_os="15.0",
            store_url="https://apps.apple.com/app/id1",
            elapsed_s=12,
            build_number="42",
            build_id="262994418",
            release_date="2026-12-08",
            expiration_date="2027-03-08",
        )
        self.assertEqual(
            caption,
            "\n".join(
                [
                    "Bundle ID: com.stardesk",
                    "Version: 1.6.1",
                    "Build number: 42",
                    "Build ID: 262994418",
                    "Release date: 2026-12-08",
                    "Expiration date: 2027-03-08",
                    "Time: 12s",
                    "Patched: no",
                ]
            ),
        )
        self.assertNotIn("📁", caption)
        self.assertNotIn("App Store Link", caption)
        tv_caption = result_card_caption(
            bundle_id="com.google.ios.youtube",
            version="4.54.01",
            min_os="",
            store_url="",
            platform="tvOS",
        )
        self.assertIn("Bundle ID: com.google.ios.youtube", tv_caption)
        self.assertNotIn("tvOS", tv_caption)
        tf_caption = result_card_caption(
            bundle_id="com.example.coreview",
            version="1.0",
            min_os="",
            store_url="https://testflight.apple.com/join/abcd1234",
        )
        self.assertIn("Version: 1.0", tf_caption)
        self.assertNotIn("TestFlight Link", tf_caption)
        self.assertIn("Patched: no", caption)
        patched_caption = result_card_caption(
            bundle_id="com.stardesk",
            version="1.6.1",
            min_os="",
            store_url="",
            patched=True,
        )
        self.assertIn("Patched: yes", patched_caption)
        added_caption = result_card_caption(
            bundle_id="com.spotify.client",
            version="9.1.90",
            min_os="",
            store_url="",
            patched=True,
            added=["Shaders.dylib", "spotifyglass.dylib"],
        )
        self.assertIn("Patched: yes\nShaders.dylib\nspotifyglass.dylib", added_caption)

    def test_ipa_caption_fields(self) -> None:
        import plistlib
        import zipfile

        with tempfile.TemporaryDirectory() as tmp:
            ipa = Path(tmp) / "app.ipa"
            info = {
                "CFBundleIdentifier": "com.aoklab.fewerphotos",
                "CFBundleShortVersionString": "3.5.6",
                "CFBundleVersion": "7",
            }
            meta = {
                "softwareVersionBundleId": "com.aoklab.fewerphotos",
                "bundleShortVersionString": "3.5.6",
                "bundleVersion": "7",
                "softwareVersionExternalIdentifier": 896289177,
                "itemId": 1583884012,
                "releaseDate": "2022-03-05T08:00:00Z",
            }
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/App.app/Info.plist", plistlib.dumps(info))
                archive.writestr("iTunesMetadata.plist", plistlib.dumps(meta))
            fields = ipa_caption_fields(ipa)
        self.assertEqual(fields["bundle_id"], "com.aoklab.fewerphotos")
        self.assertEqual(fields["version"], "3.5.6")
        self.assertEqual(fields["build_number"], "7")
        self.assertEqual(fields["build_id"], "896289177")
        self.assertEqual(fields["adam_id"], "1583884012")
        self.assertEqual(fields["expiration_date"], "")
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_OPEN": "1",
                "STORE_BOT_VIP_URL": "",
                "STORE_BOT_PATCH_HELP_URL": "",
            },
            clear=False,
        ):
            kb = result_card_keyboard()
            self.assertEqual(len(kb["inline_keyboard"][0]), 2)
            self.assertEqual(kb["inline_keyboard"][0][0]["text"], "✨ Patch Help")
            self.assertEqual(kb["inline_keyboard"][0][1]["text"], "Logs")
            self.assertEqual(kb["inline_keyboard"][0][0]["style"], "primary")
            self.assertEqual(kb["inline_keyboard"][0][1]["style"], "success")
            premium_kb = result_card_keyboard(premium=True, log_id="abc", patch_message_id=136, show_tweak=True)
            self.assertEqual(premium_kb["inline_keyboard"][0][0]["style"], "primary")
            self.assertEqual(premium_kb["inline_keyboard"][0][1]["text"], "Tweak it")
            self.assertEqual(premium_kb["inline_keyboard"][1][0]["style"], "success")
            self.assertEqual(kb["inline_keyboard"][0][0]["url"], "https://t.me/FairDumpBot?start=patchhelp")
            linked = result_card_keyboard(patch_message_id=136, show_tweak=True)
            self.assertEqual(linked["inline_keyboard"][0][0]["url"], "https://t.me/FairDumpBot?start=ph_136")
            self.assertEqual(linked["inline_keyboard"][0][1]["url"], "https://t.me/FairDumpBot?start=tw_136")
            hidden = result_card_keyboard(patch_message_id=136, show_tweak=False)
            hidden_labels = [btn.get("text") for row in hidden["inline_keyboard"] for btn in row]
            self.assertFalse(any("Tweak it" in str(label) for label in hidden_labels))
            self.assertEqual(kb["inline_keyboard"][0][1]["callback_data"], "log:none")
            with tempfile.TemporaryDirectory() as td:
                from delvek_boot.tgstore import load_decrypt_log, save_decrypt_log

                log_id = save_decrypt_log(Path(td), "Download app\nDecrypt finished")
                self.assertEqual(load_decrypt_log(Path(td), log_id), "Download app\nDecrypt finished")
                from delvek_boot.tgstore import redact_decrypt_log
                cleaned = redact_decrypt_log(
                    "job:job_abc123\n"
                    "Claimed by phone · IL-AD7B1E-8A\n"
                    "root    /private/var/mobile/Containers/Data/Application/ABC/tmp\n"
                    "source  job_abc123.encrypted.ipa\n"
                    "— diagnostics —\n"
                    "📱 iPhone14,5 · iOS 27.0.1 · 4 GB · 6 cores\n"
                    "Decrypt finished"
                )
                self.assertNotIn("job_abc123", cleaned)
                self.assertNotIn("IL-AD7B1E-8A", cleaned)
                self.assertNotIn("/private/var/mobile", cleaned)
                self.assertNotIn("iPhone14,5", cleaned)
                self.assertNotIn("diagnostics", cleaned)
                self.assertIn("Decrypt finished", cleaned)
                repeated = redact_decrypt_log(
                    "⏱ FairPlay 8.1s · Total 17.8s\n📊 42 decrypted\n⏱ FairPlay 8.1s · Total 17.8s\n📊 42 decrypted"
                )
                self.assertEqual(repeated.count("FairPlay 8.1s"), 1)
                self.assertEqual(repeated.count("42 decrypted"), 1)
                plain = redact_decrypt_log("▸ EXTRACT\n⏱ FairPlay 8.1s · Total 17.8s\n📊 42 decrypted · 41 binaries\n📦 615.5 MB → 705.8 MB")
                self.assertEqual(plain, "EXTRACT\nFairPlay 8.1s · Total 17.8s\n42 decrypted · 41 binaries\n615.5 MB -> 705.8 MB")
                with mock.patch("delvek_boot.tgstore.fetch_device_decrypt_log", return_value="FairPlay 365ms\nDecrypt finished"):
                    device_id = save_decrypt_log(Path(td), "bot progress", "job_abc123")
                    self.assertIn("FairPlay 365ms", load_decrypt_log(Path(td), device_id))
                    self.assertNotIn("bot progress", load_decrypt_log(Path(td), device_id))
                logged = result_card_keyboard(log_id=log_id)
                self.assertEqual(
                    logged["inline_keyboard"][0][1]["url"],
                    f"https://fairdump.com/diagnostics?log={log_id}",
                )


if __name__ == "__main__":
    unittest.main()
