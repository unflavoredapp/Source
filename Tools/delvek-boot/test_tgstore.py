#!/usr/bin/env python3
"""Session book never stores the Apple ID password; a URL starts a download."""

from __future__ import annotations

import json
import sys
import tempfile
import threading
import unittest
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot.storefetch import StoreSession  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


class TgStoreTests(unittest.TestCase):
    def test_password_is_not_written(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root)
            seen: dict[str, str] = {}
            out: list[Outgoing] = []

            def login(email, password, code="", progress=None, otp_prompt=None):
                seen["password"] = password
                self.assertIsNone(otp_prompt() if False else None)
                return StoreSession(
                    email=email,
                    dsid="42",
                    password_token="token-value",
                    guid="ABC",
                )

            bot = StoreBot(
                book,
                out.append,
                login_fn=login,
                download_fn=lambda *a, **k: Path(td),
                spawn=False,
            )
            bot.handle(Incoming(7, 1, "/login me@icloud.com"))
            bot.handle(Incoming(7, 2, "s3cret-password"))
            self.assertEqual(seen["password"], "s3cret-password")
            raw = json.loads((root / "7.json").read_text(encoding="utf-8"))
            blob = json.dumps(raw)
            self.assertNotIn("s3cret-password", blob)
            self.assertNotIn("password", {k.lower() for k in raw})
            self.assertEqual(raw["passwordToken"], "token-value")
            self.assertEqual(raw["email"], "me@icloud.com")
            deleted = [m.delete_message_id for m in out if m.delete_message_id]
            self.assertIn(2, deleted)

    def test_url_downloads_for_saved_session(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root)
            book.save_session(3, StoreSession(
                email="me@icloud.com",
                dsid="9",
                password_token="tok",
            ))
            got: dict[str, str] = {}
            out: list[Outgoing] = []

            def download(session, adam, dest, progress):
                self.assertEqual(session.email, "me@icloud.com")
                got["adam"] = adam
                dest.write_bytes(b"PK\x03\x04" + b"x" * 32)
                return dest

            bot = StoreBot(
                book,
                out.append,
                download_fn=download,
                spawn=False,
                public_base="https://delvek.bot/store-ipa",
            )
            bot.handle(Incoming(
                3,
                4,
                "https://apps.apple.com/us/app/example/id389801252",
            ))
            self.assertEqual(got["adam"], "389801252")
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(docs[0].document.is_file())
            self.assertIn("389801252", docs[0].text)

    def test_otp_roundtrip(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            book = SessionBook(Path(td))
            out: list[Outgoing] = []
            started = threading.Event()

            def login(email, password, code="", progress=None, otp_prompt=None):
                started.set()
                digits = otp_prompt()
                self.assertEqual(digits, "123456")
                return StoreSession(email=email, dsid="1", password_token="t")

            bot = StoreBot(book, out.append, login_fn=login, spawn=True)
            bot.handle(Incoming(1, 1, "/login a@b.co"))
            bot.handle(Incoming(1, 2, "pw"))
            self.assertTrue(started.wait(2))
            for _ in range(20):
                if book.step(1) == "otp":
                    break
                threading.Event().wait(0.05)
            self.assertEqual(book.step(1), "otp")
            bot.handle(Incoming(1, 3, "123456"))
            for _ in range(40):
                if any("Signed in" in m.text for m in out):
                    break
                threading.Event().wait(0.05)
            self.assertTrue(any("Signed in as a@b.co" in m.text for m in out))
            raw = (Path(td) / "1.json").read_text(encoding="utf-8")
            self.assertNotIn("pw", raw)


if __name__ == "__main__":
    unittest.main()
