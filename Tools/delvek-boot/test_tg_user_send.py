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
from delvek_boot.tgstore import branded_ipa_name, result_card_caption, result_card_keyboard  # noqa: E402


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
        )
        self.assertIn("📁", caption)
        self.assertIn("com.stardesk", caption)
        self.assertIn("Version: 1.6.1 · 15.0+", caption)
        tv_caption = result_card_caption(
            bundle_id="com.google.ios.youtube",
            version="4.54.01",
            min_os="",
            store_url="",
            platform="tvOS",
        )
        self.assertIn("tvOS", tv_caption)
        self.assertIn("App Store Link", caption)
        tf_caption = result_card_caption(
            bundle_id="com.example.coreview",
            version="TestFlight beta",
            min_os="",
            store_url="https://testflight.apple.com/join/abcd1234",
        )
        self.assertIn("TestFlight Link", tf_caption)
        self.assertNotIn("App Store Link", tf_caption)
        self.assertIn("🕐", caption)
        self.assertIn("📺 tvOS", tv_caption)
        self.assertIn("Patched: no", caption)
        patched_caption = result_card_caption(
            bundle_id="com.stardesk",
            version="1.6.1",
            min_os="",
            store_url="",
            patched=True,
        )
        self.assertIn("Patched: yes", patched_caption)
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
            self.assertEqual(kb["inline_keyboard"][0][0]["url"], "https://t.me/iFetch_Bot?start=patchhelp")
            linked = result_card_keyboard(patch_message_id=136)
            self.assertEqual(linked["inline_keyboard"][0][0]["url"], "https://t.me/iFetch_Bot?start=ph_136")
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
                    f"https://ipalore.com/diagnostics?log={log_id}",
                )


if __name__ == "__main__":
    unittest.main()
