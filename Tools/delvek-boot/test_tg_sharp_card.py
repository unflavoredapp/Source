#!/usr/bin/env python3
"""Sharp welcome card rendering for Telegram /start."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path
_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import store_accounts, tg_sharp_card  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


class TgSharpCardTests(unittest.TestCase):
    def test_render_welcome_jpeg(self) -> None:
        try:
            from PIL import Image
        except ImportError:
            self.skipTest("Pillow not installed")
        with tempfile.TemporaryDirectory() as td:
            dest = Path(td) / "welcome.jpg"
            out = tg_sharp_card.render_welcome(dest)
            self.assertTrue(out.is_file())
            self.assertGreater(out.stat().st_size, 8_000)
            with Image.open(out) as img:
                self.assertEqual(img.size, (1024, 512))

    def test_start_sends_sharp_photo(self) -> None:
        try:
            from PIL import Image  # noqa: F401
        except ImportError:
            self.skipTest("Pillow not installed")
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            bot.handle(Incoming(9, 1, "/start"))
            self.assertEqual(len(out), 1)
            self.assertIsNotNone(out[0].photo)
            self.assertTrue(Path(out[0].photo).is_file())
            self.assertIn("🇬🇧", out[0].text or "")
            self.assertNotIn("Austria", out[0].text or "")
            self.assertEqual(out[0].parse_mode, "HTML")
            self.assertTrue(out[0].reply_markup)

    def test_admin_help_stays_text(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
            bot.handle(Incoming(admin, 1, "/help"))
            self.assertTrue(out)
            self.assertIsNone(out[0].photo)
            self.assertIn("/addaccount", out[0].text or "")


if __name__ == "__main__":
    unittest.main()
