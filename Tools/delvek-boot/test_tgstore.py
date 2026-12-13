#!/usr/bin/env python3
"""Operator Apple ID pool: URL downloads without per-chat /login."""

from __future__ import annotations

import json
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import store_accounts  # noqa: E402
from delvek_boot.api import extract_country_code  # noqa: E402
from delvek_boot.storefetch import StoreSession  # noqa: E402
from delvek_boot.tgstore import (  # noqa: E402
    Incoming,
    Outgoing,
    SessionBook,
    StoreBot,
    format_duration,
    format_versions_block,
)


class TgStoreTests(unittest.TestCase):
    def test_format_duration(self) -> None:
        self.assertEqual(format_duration(2.4), "2s")
        self.assertEqual(format_duration(72), "1m 12s")
        self.assertEqual(format_duration(3661), "1h 1m 1s")

    def test_format_versions_block_like_app(self) -> None:
        block = format_versions_block(
            [
                {"versionString": "3.5.9", "versionId": "1"},
                {"versionString": "3.5.8", "versionId": "2"},
                {"versionString": "3.5.7", "versionId": "3"},
            ],
            delivered="3.5.9",
            limit=2,
        )
        self.assertIn("3 Versions Available", block)
        self.assertIn("• v3.5.9 ★", block)
        self.assertIn("• v3.5.8", block)
        self.assertIn("+1 more", block)

    def test_extract_country_from_url(self) -> None:
        self.assertEqual(
            extract_country_code("https://apps.apple.com/gb/app/x/id389801252"),
            "GB",
        )
        self.assertEqual(
            extract_country_code("https://apps.apple.com/app/x/id1?country=jp"),
            "JP",
        )
        self.assertIsNone(extract_country_code("389801252"))

    def test_password_is_not_written_when_adding_account(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            seen: dict[str, str] = {}
            out: list[Outgoing] = []

            def login(
                email,
                password,
                code="",
                progress=None,
                otp_prompt=None,
                chat_id=None,
                account_id=None,
                country="US",
            ):
                seen["password"] = password
                seen["country"] = country
                seen["account_id"] = account_id or ""
                return StoreSession(
                    email=email,
                    dsid="42",
                    password_token="token-value",
                    store_front="143441-1,34",
                    guid=f"ipatool-account:{account_id}",
                    raw={"backend": "ipatool", "account_id": account_id, "country": country},
                )

            bot = StoreBot(
                book,
                out.append,
                login_fn=login,
                download_fn=lambda *a, **k: Path(td),
                spawn=False,
                data_root=root,
            )
            bot.handle(Incoming(7, 1, "/addaccount us me@icloud.com"))
            bot.handle(Incoming(7, 2, "s3cret-password"))
            self.assertEqual(seen["password"], "s3cret-password")
            self.assertEqual(seen["country"], "US")
            pool = store_accounts.AccountPool(root).list_accounts()
            self.assertEqual(len(pool), 1)
            self.assertEqual(pool[0].email, "me@icloud.com")
            self.assertEqual(pool[0].country, "US")
            deleted = [m.delete_message_id for m in out if m.delete_message_id]
            self.assertIn(2, deleted)
            self.assertTrue(any("Added me@icloud.com" in (m.text or "") for m in out))

    def test_url_downloads_without_chat_login(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            pool = store_accounts.AccountPool(root)
            pool.upsert(
                email="ops@icloud.com",
                country="US",
                session=StoreSession(
                    email="ops@icloud.com",
                    dsid="ipatool",
                    password_token="ipatool-session",
                    store_front="143441-1,34",
                ),
            )
            got: dict[str, str] = {}
            out: list[Outgoing] = []

            def download(session, adam, dest, progress, chat_id=None, account_id=None):
                self.assertEqual(session.email, "ops@icloud.com")
                got["adam"] = adam
                got["account_id"] = account_id or ""
                dest.write_bytes(b"PK\x03\x04" + b"x" * 32)
                return dest

            icon = root / "icons" / "389801252.jpg"
            icon.parent.mkdir(parents=True, exist_ok=True)
            icon.write_bytes(b"\xff\xd8\xff" + b"i" * 80)

            with mock.patch(
                "delvek_boot.tgstore.lookup_app_card",
                return_value={
                    "trackName": "Example App",
                    "bundleId": "com.example.app",
                    "version": "1.0",
                    "versions": [
                        {"versionString": "1.0", "versionId": "10"},
                        {"versionString": "0.9", "versionId": "9"},
                    ],
                    "artworkUrl": "https://example.test/icon.jpg",
                },
            ):
                with mock.patch(
                    "delvek_boot.tgstore.fetch_app_icon",
                    return_value=icon,
                ):
                    bot = StoreBot(
                        book,
                        out.append,
                        download_fn=download,
                        spawn=False,
                        public_base="https://delvek.bot/store-ipa",
                        data_root=root,
                        out_dir=root / "out",
                    )
                    bot.handle(Incoming(
                        3,
                        4,
                        "https://apps.apple.com/us/app/example/id389801252",
                    ))
            self.assertEqual(got["adam"], "389801252")
            self.assertEqual(got["account_id"], store_accounts.account_slug("ops@icloud.com"))
            photos = [m for m in out if m.photo]
            self.assertEqual(len(photos), 1)
            caption = photos[0].text or ""
            self.assertIn("Example App", caption)
            self.assertIn("com.example.app", caption)
            self.assertIn("2 Versions Available", caption)
            self.assertIn("• v1.0 ★", caption)
            self.assertIn("⏱", caption)
            self.assertTrue(any("Versions Available" in (m.text or "") for m in out))
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(docs[0].document.is_file())

    def test_url_without_pool_asks_for_addaccount(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            bot.handle(Incoming(
                9,
                1,
                "https://apps.apple.com/us/app/example/id389801252",
            ))
            self.assertTrue(any("/addaccount" in (m.text or "") for m in out))

    def test_otp_roundtrip_for_addaccount(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            started = threading.Event()

            def login(
                email,
                password,
                code="",
                progress=None,
                otp_prompt=None,
                chat_id=None,
                account_id=None,
                country="US",
            ):
                started.set()
                digits = otp_prompt()
                self.assertEqual(digits, "123456")
                return StoreSession(
                    email=email,
                    dsid="1",
                    password_token="t",
                    raw={"backend": "ipatool", "account_id": account_id},
                )

            bot = StoreBot(
                book,
                out.append,
                login_fn=login,
                spawn=True,
                data_root=root,
            )
            bot.handle(Incoming(1, 1, "/addaccount a@b.co"))
            bot.handle(Incoming(1, 2, "pw"))
            self.assertTrue(started.wait(2))
            for _ in range(20):
                if book.step(1) == "otp":
                    break
                threading.Event().wait(0.05)
            self.assertEqual(book.step(1), "otp")
            bot.handle(Incoming(1, 3, "123456"))
            for _ in range(40):
                if any("Added a@b.co" in (m.text or "") for m in out):
                    break
                threading.Event().wait(0.05)
            self.assertTrue(any("Added a@b.co" in (m.text or "") for m in out))
            pool = store_accounts.AccountPool(root).list_accounts()
            self.assertEqual(len(pool), 1)


if __name__ == "__main__":
    unittest.main()
