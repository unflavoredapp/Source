#!/usr/bin/env python3
"""Telegram Bot API transient retry (connection reset / timeout)."""

from __future__ import annotations

import io
import json
import sys
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

import telegram_store_bot as bot  # noqa: E402


class TelegramApiRetryTests(unittest.TestCase):
    def test_transient_connection_reset(self) -> None:
        err = urllib.error.URLError(ConnectionResetError(104, "Connection reset by peer"))
        self.assertTrue(bot._is_transient_telegram_error(err))

    def test_api_retries_then_succeeds(self) -> None:
        ok = json.dumps({"ok": True, "result": {"message_id": 9}}).encode()
        calls = {"n": 0}

        class _Resp:
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self):
                return ok

        def fake_urlopen(req, timeout=70):
            calls["n"] += 1
            if calls["n"] < 3:
                raise urllib.error.URLError(
                    ConnectionResetError(104, "Connection reset by peer")
                )
            return _Resp()

        with mock.patch("urllib.request.urlopen", side_effect=fake_urlopen):
            with mock.patch("telegram_store_bot.time.sleep", return_value=None):
                data = bot._api("TOKEN", "copyMessage", body=b"{}", content_type="application/json")
        self.assertEqual(calls["n"], 3)
        self.assertEqual(data["result"]["message_id"], 9)


if __name__ == "__main__":
    unittest.main()
