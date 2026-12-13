#!/usr/bin/env python3
"""Premium Telegram attach helpers."""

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


class TgUserSendTests(unittest.TestCase):
    def test_max_attach_without_session_is_bot_limit(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            with mock.patch.dict(os.environ, {}, clear=False):
                os.environ.pop("STORE_BOT_TG_API_ID", None)
                os.environ.pop("STORE_BOT_TG_API_HASH", None)
                os.environ.pop("STORE_BOT_TG_SESSION", None)
                self.assertFalse(tg_user_send.available(Path(td)))
                self.assertEqual(tg_user_send.max_attach_bytes(Path(td)), 49 * 1024 * 1024)

    def test_available_with_string_session(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_TG_API_ID": "12345",
                "STORE_BOT_TG_API_HASH": "abcdef",
                "STORE_BOT_TG_SESSION": "1AgA...",
            },
            clear=False,
        ):
            self.assertTrue(tg_user_send.available())
            self.assertGreater(tg_user_send.max_attach_bytes(), 100 * 1024 * 1024)


if __name__ == "__main__":
    unittest.main()
