#!/usr/bin/env python3
"""Telegram login service config helpers (no live Telegram calls)."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import tg_login_service  # noqa: E402


class TgLoginServiceTests(unittest.TestCase):
    def test_save_and_load_config(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            tg_login_service.save_config(
                {
                    "apiId": 12345,
                    "apiHash": "abcdef",
                    "phone": "+15551234567",
                    "channel": "-1001",
                },
                root,
            )
            cfg = tg_login_service.load_config(root)
            self.assertEqual(cfg["apiId"], 12345)
            self.assertEqual(cfg["channel"], "-1001")
            self.assertTrue((root / "tg-config.json").is_file())


if __name__ == "__main__":
    unittest.main()
