#!/usr/bin/env python3
"""Operator Apple ID pool: URL downloads without per-chat /login."""

from __future__ import annotations

import json
import os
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
from delvek_boot.storefetch import StoreFetchError, StoreSession  # noqa: E402
from delvek_boot import phone_decrypt, tg_status  # noqa: E402
from delvek_boot.tgstore import (  # noqa: E402
    Incoming,
    Outgoing,
    SessionBook,
    StoreBot,
    VERSION_PAGE_SIZE,
    format_duration,
    format_versions_block,
    versions_match,
    versions_compatible,
    downloaded_ipa_matches,
    parse_version_page_callback,
    parse_version_pick_callback,
    version_page_callback_data,
    version_pick_callback_data,
    version_picker_keyboard,
)


class TgStoreTests(unittest.TestCase):
    def setUp(self) -> None:
        # Unit tests exercise login UX without a real proxy pool.
        self._safety_env = mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_LOGIN_SAFETY": "0",
                "STORE_BOT_REQUIRE_PROXY": "0",
            },
            clear=False,
        )
        self._safety_env.start()
        self.addCleanup(self._safety_env.stop)

    def test_versions_match_ignores_leading_v(self) -> None:
        self.assertTrue(versions_match("3.1.8", "v3.1.8"))
        self.assertTrue(versions_match("v3.1.8", "3.1.8"))
        self.assertFalse(versions_match("3.1.8", "v3.1.9"))

    def test_packed_short_version_matches_store_label(self) -> None:
        self.assertTrue(versions_compatible("21100", "2.11.0"))
        self.assertTrue(versions_compatible("2.11.0", "21100"))
        self.assertTrue(versions_compatible("21000", "2.10.0"))
        self.assertFalse(versions_compatible("21100", "2.10.0"))
        self.assertFalse(versions_compatible("21100", "2.1.10"))

    def test_downloaded_ipa_accepts_matching_store_build(self) -> None:
        import plistlib
        import zipfile

        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "tripo.ipa"
            info = plistlib.dumps(
                {
                    "CFBundleIdentifier": "ai.holymolly.tripo3daimodel",
                    "CFBundleShortVersionString": "21100",
                    "CFBundleVersion": "308",
                }
            )
            meta = plistlib.dumps(
                {
                    "bundleShortVersionString": "21100",
                    "softwareVersionExternalIdentifier": 898167426,
                    "itemId": 6748596826,
                }
            )
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("Payload/Runner.app/Info.plist", info)
                archive.writestr("iTunesMetadata.plist", meta)
            self.assertTrue(downloaded_ipa_matches(path, "2.11.0", "898167426"))
            self.assertTrue(downloaded_ipa_matches(path, "2.11.0", ""))
            self.assertFalse(downloaded_ipa_matches(path, "2.10.0", "897490982"))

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

    def test_status_panel_render_uses_custom_emoji(self) -> None:
        sent: list[Outgoing] = []

        def emit(msg: Outgoing) -> int | None:
            sent.append(msg)
            if msg.edit_message_id:
                return msg.edit_message_id
            return 42

        panel = tg_status.StatusPanel(1, emit, title="Demo")
        panel.start()
        self.assertEqual(len(sent), 1)
        self.assertIn("Processing", sent[0].text or "")
        self.assertIn("Download app", sent[0].text or "")
        self.assertIn("•••", sent[0].text or "")
        self.assertIn("tg-emoji", sent[0].text or "")
        self.assertEqual(sent[0].parse_mode, "HTML")
        panel.set_step(1, detail="FairPlay…")
        self.assertTrue(any(m.edit_message_id == 42 for m in sent))
        self.assertIn("Download app", sent[-1].text or "")
        self.assertIn("✅", sent[-1].text or "")
        self.assertIn("<b>Decrypt</b> •••", sent[-1].text or "")

    def test_status_panel_ignores_emit_errors(self) -> None:
        def boom(_msg: Outgoing) -> int | None:
            raise RuntimeError("HTTP Error 400: Bad Request")

        panel = tg_status.StatusPanel(1, boom, title="Demo")
        # Must not raise — status I/O must never abort decrypt.
        panel.start()
        panel.set_step(1, detail="FairPlay…")
        panel.fail("nope")

    def test_version_picker_callback_roundtrip(self) -> None:
        data = version_pick_callback_data(
            adam="899247664",
            country="us",
            version_id="892783415",
        )
        self.assertEqual(data, "v:899247664:US:892783415")
        self.assertLessEqual(len(data), 64)
        self.assertEqual(
            parse_version_pick_callback(data),
            ("899247664", "US", "892783415", "iphone"),
        )
        tv = version_pick_callback_data(
            adam="544007664",
            country="us",
            version_id="882130306",
            platform="appletv",
        )
        self.assertEqual(tv, "v:544007664:US:882130306:t")
        self.assertEqual(
            parse_version_pick_callback(tv),
            ("544007664", "US", "882130306", "appletv"),
        )
        page = version_page_callback_data(adam="899247664", country="us", page=2)
        self.assertEqual(page, "p:899247664:US:2")
        self.assertEqual(
            parse_version_page_callback(page),
            ("899247664", "US", 2, "iphone"),
        )
        versions = [
            {"versionString": f"1.{i}", "versionId": str(100 - i)}
            for i in range(14)
        ]
        kb = version_picker_keyboard(
            versions,
            adam="899247664",
            country="US",
            page=0,
            page_size=VERSION_PAGE_SIZE,
        )
        rows = kb["inline_keyboard"]
        self.assertEqual(len(rows), VERSION_PAGE_SIZE + 1)  # 6 versions + nav
        self.assertEqual(rows[0][0]["text"], "v1.0 ★")
        self.assertEqual(rows[5][0]["text"], "v1.5")
        nav = rows[-1]
        self.assertEqual(nav[-1]["text"], "Next ›")
        self.assertEqual(nav[-1]["callback_data"], "p:899247664:US:1")
        page2 = version_picker_keyboard(
            versions, adam="899247664", country="US", page=1, page_size=6
        )
        self.assertEqual(page2["inline_keyboard"][0][0]["text"], "v1.6")
        self.assertTrue(
            any(b.get("text") == "‹ Prev" for b in page2["inline_keyboard"][-1])
        )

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
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
            bot.handle(Incoming(admin, 1, "/addaccount us me@icloud.com"))
            bot.handle(Incoming(admin, 2, "s3cret-password"))
            self.assertEqual(seen["password"], "s3cret-password")
            self.assertEqual(seen["country"], "US")
            pool = store_accounts.AccountPool(root).list_accounts()
            self.assertEqual(len(pool), 1)
            self.assertEqual(pool[0].email, "me@icloud.com")
            self.assertEqual(pool[0].country, "US")
            deleted = [m.delete_message_id for m in out if m.delete_message_id]
            self.assertIn(2, deleted)
            self.assertTrue(any("Added me@icloud.com" in (m.text or "") for m in out))

    def test_addaccount_detects_france_storefront(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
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
                return StoreSession(
                    email=email,
                    dsid="10441103594",
                    password_token="token-value",
                    store_front="143442-2,34",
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
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
            bot.handle(Incoming(admin, 1, "/addaccount delvek_appfr@jaipas.lu"))
            self.assertTrue(any("detected after sign-in" in (m.text or "") for m in out))
            bot.handle(Incoming(admin, 2, "s3cret-password"))
            pool = store_accounts.AccountPool(root).list_accounts()
            self.assertEqual(len(pool), 1)
            self.assertEqual(pool[0].country, "FR")
            self.assertTrue(pool[0].store_front.startswith("143442"))
            self.assertTrue(any("storefront FR" in (m.text or "") for m in out))

    def test_url_offers_version_picker_then_downloads(self) -> None:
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
            next_id = {"n": 100}

            def emit(msg: Outgoing) -> int | None:
                out.append(msg)
                if msg.delete_message_id:
                    return None
                if msg.edit_message_id:
                    return msg.edit_message_id
                next_id["n"] += 1
                return next_id["n"]

            def download(
                session,
                adam,
                dest,
                progress,
                chat_id=None,
                account_id=None,
                version_id="",
                platform="",
            ):
                self.assertEqual(session.email, "ops@icloud.com")
                got["adam"] = adam
                got["account_id"] = account_id or ""
                got["version_id"] = version_id or ""
                dest.write_bytes(b"PK\x03\x04" + b"x" * 32)
                return dest

            icon = root / "icons" / "389801252.jpg"
            icon.parent.mkdir(parents=True, exist_ok=True)
            icon.write_bytes(b"\xff\xd8\xff" + b"i" * 80)
            card = {
                "trackName": "Example App",
                "bundleId": "com.example.app",
                "version": "1.0",
                "versions": [
                    {"versionString": "1.0", "versionId": "10"},
                    {"versionString": "0.9", "versionId": "9"},
                ],
                "artworkUrl": "https://example.test/icon.jpg",
            }

            with mock.patch("delvek_boot.tgstore.lookup_app_card", return_value=card):
                with mock.patch(
                    "delvek_boot.tgstore.lookup_app_versions",
                    return_value=card["versions"],
                ):
                    with mock.patch(
                        "delvek_boot.tgstore.fetch_app_icon",
                        return_value=icon,
                    ):
                        bot = StoreBot(
                            book,
                            emit,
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
                        picks = [m for m in out if m.reply_markup and not m.edit_message_id]
                        self.assertEqual(len(picks), 1)
                        self.assertIn("Pick a version", picks[0].text or "")
                        kb = picks[0].reply_markup["inline_keyboard"]
                        bot.handle_callback(Incoming(
                            3,
                            5,
                            "",
                            callback_data=kb[0][0]["callback_data"],
                        ))
            self.assertEqual(got["adam"], "389801252")
            self.assertEqual(got["version_id"], "10")
            self.assertEqual(got["account_id"], store_accounts.account_slug("ops@icloud.com"))
            status = [m for m in out if m.parse_mode == "HTML" and "Download" in (m.text or "")]
            self.assertTrue(status)
            self.assertTrue(any(m.edit_message_id for m in status))
            photos = [m for m in out if m.photo]
            self.assertEqual(len(photos), 1)
            caption = photos[0].text or ""
            self.assertIn("Example App", caption)
            self.assertIn("• v1.0 ★", caption)
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(docs[0].document.is_file())

    def test_version_picker_pages_edit_in_place(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            store_accounts.AccountPool(root).upsert(
                email="ops@icloud.com",
                country="US",
                session=StoreSession(
                    email="ops@icloud.com",
                    dsid="ipatool",
                    password_token="ipatool-session",
                    store_front="143441-1,34",
                ),
            )
            out: list[Outgoing] = []
            versions = [
                {"versionString": f"2.{i}", "versionId": str(200 - i)}
                for i in range(13)
            ]
            card = {
                "trackName": "Paged App",
                "version": "2.0",
                "versions": versions,
                "artworkUrl": "",
            }
            with mock.patch("delvek_boot.tgstore.lookup_app_card", return_value=card):
                with mock.patch(
                    "delvek_boot.tgstore.lookup_app_versions",
                    return_value=versions,
                ):
                    bot = StoreBot(
                        book,
                        out.append,
                        download_fn=lambda *a, **k: Path(td),
                        spawn=False,
                        data_root=root,
                        out_dir=root / "out",
                    )
                    bot._show_version_page(
                        3,
                        "389801252",
                        country="US",
                        page=0,
                    )
                    first = [m for m in out if m.reply_markup][0]
                    kb = first.reply_markup["inline_keyboard"]
                    self.assertEqual(len(kb), 7)  # 6 + nav
                    next_data = kb[-1][-1]["callback_data"]
                    bot.handle_callback(Incoming(
                        3,
                        99,
                        "",
                        callback_data=next_data,
                    ))
            edits = [m for m in out if m.edit_message_id == 99]
            self.assertEqual(len(edits), 1)
            self.assertIn("Page 2/", edits[0].text or "")
            self.assertEqual(
                edits[0].reply_markup["inline_keyboard"][0][0]["text"],
                "v2.6",
            )

    def test_url_without_pool_hides_addaccount_from_public(self) -> None:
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
            self.assertFalse(any("/addaccount" in (m.text or "") for m in out))
            self.assertTrue(any("warming up" in (m.text or "").lower() for m in out))

    def test_ipalore_open_welcome_copy(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_BRAND": "FairDump", "STORE_BOT_OPEN": "1"},
                clear=False,
            ):
                bot = StoreBot(book, out.append, spawn=False, data_root=root)
                bot.handle(Incoming(9, 1, "/start"))
            welcome = next(
                m.text or ""
                for m in out
                if "Compatible with USA" in (m.text or "") and "Devices" in (m.text or "")
            )
            self.assertIn("Bundle ID", welcome)
            self.assertIn("Send an App Store link", welcome)
            self.assertNotIn("/vision", welcome)
            self.assertNotIn("/ipad", welcome)
            self.assertNotIn("/watch", welcome)
            self.assertIn("Apple Watch", welcome)
            self.assertIn("Compatible with USA", welcome)
            self.assertIn("FairDump", welcome.splitlines()[0])
            self.assertIn("English", welcome)
            self.assertIn("it doesn't crack them; paid apps won't work.", welcome)
            self.assertIn("Devices", welcome)
            self.assertNotIn("Used 0/15 decrypts", welcome)
            self.assertNotIn("4 GB", welcome)
            self.assertNotIn("Admin accounts are not capped", welcome)
            self.assertNotIn("/tf", welcome)
            self.assertNotIn("/version", welcome)
            self.assertNotIn("Older version", welcome)
            self.assertNotIn("Other platforms", welcome)
            self.assertNotIn("Any chat", welcome)
            self.assertNotIn("@FairDump", welcome)
            self.assertNotIn("Open lore", welcome)
            self.assertNotIn("IPA in your pocket", welcome)
            self.assertNotIn("Decrypts are open", welcome)
            self.assertIn("tg-emoji", welcome)
            keyboard = next(
                m.reply_markup
                for m in out
                if m.reply_markup and "Compatible with USA" in (m.text or "")
            )
            labels = [
                btn.get("text")
                for row in keyboard.get("inline_keyboard") or []
                for btn in row
            ]
            self.assertIn("Change language", labels)
            self.assertIn("My quota", labels)
            self.assertEqual(
                [btn.get("text") for btn in (keyboard.get("inline_keyboard") or [[]])[0]],
                ["Change language", "My quota"],
            )
            self.assertNotIn("Latest:", welcome)
            self.assertIn("• Send an App Store link", welcome)
            self.assertNotIn("Older version", labels)
            self.assertNotIn("中文", labels)
            out.clear()
            bot.handle_callback(Incoming(9, 2, "", callback_query_id="cq1", callback_data="m:quota"))
            alert = next(m for m in out if m.callback_alert)
            self.assertEqual(alert.callback_alert, "Remaining today: 15/15 apps.")
            self.assertTrue(alert.callback_query_id)

    def test_start_hides_operator_help_by_default(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            public_out: list[Outgoing] = []
            admin_out: list[Outgoing] = []
            public_bot = StoreBot(book, public_out.append, spawn=False, data_root=root)
            public_bot.handle(Incoming(9, 1, "/start"))
            self.assertFalse(any("/addaccount" in (m.text or "") for m in public_out))
            self.assertFalse(any("/accounts" in (m.text or "") for m in public_out))
            welcome = next(
                m.text or ""
                for m in public_out
                if "Compatible with USA" in (m.text or "") and "Devices" in (m.text or "")
            )
            self.assertNotIn("@FairDumpBot", welcome)
            self.assertNotIn("/tf", welcome)
            self.assertIn("Compatible with USA", welcome)
            self.assertNotIn("Used 0/15 decrypts", welcome)
            self.assertTrue(any(m.parse_mode == "HTML" for m in public_out))
            self.assertTrue(any(
                m.reply_markup and m.reply_markup.get("inline_keyboard")
                for m in public_out
            ))
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
            admin_bot = StoreBot(book, admin_out.append, spawn=False, data_root=root)
            admin_bot.handle(Incoming(admin, 2, "/start"))
            # Default: admin welcome is the same public onboarding.
            self.assertFalse(any("/addaccount" in (m.text or "") for m in admin_out))
            self.assertTrue(
                any("Compatible with USA" in (m.text or "") and "Devices" in (m.text or "") for m in admin_out)
            )
            help_out: list[Outgoing] = []
            help_bot = StoreBot(book, help_out.append, spawn=False, data_root=root)
            help_bot.handle(Incoming(admin, 3, "/help"))
            self.assertTrue(any("/addaccount" in (m.text or "") for m in help_out))
            toggle_out: list[Outgoing] = []
            toggle_bot = StoreBot(book, toggle_out.append, spawn=False, data_root=root)
            toggle_bot.handle(Incoming(admin, 4, "/welcomehelp on"))
            start_on: list[Outgoing] = []
            on_bot = StoreBot(book, start_on.append, spawn=False, data_root=root)
            on_bot.handle(Incoming(admin, 5, "/start"))
            self.assertTrue(any("/addaccount" in (m.text or "") for m in start_on))
            toggle_bot.handle(Incoming(admin, 6, "/welcomehelp off"))
            start_off: list[Outgoing] = []
            off_bot = StoreBot(book, start_off.append, spawn=False, data_root=root)
            off_bot.handle(Incoming(admin, 7, "/start"))
            self.assertFalse(any("/addaccount" in (m.text or "") for m in start_off))

    def test_public_cannot_run_operator_commands(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            bot.handle(Incoming(9, 1, "/accounts"))
            bot.handle(Incoming(9, 2, "/addaccount us x@y.z"))
            self.assertFalse(any("pool" in (m.text or "").lower() for m in out))
            self.assertTrue(all("App Store URL" in (m.text or "") for m in out))

    def test_worker_command_admin_only(self) -> None:
        from delvek_boot import phone_decrypt

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            public: list[Outgoing] = []
            admin_out: list[Outgoing] = []
            public_bot = StoreBot(book, public.append, spawn=False, data_root=root)
            public_bot.handle(Incoming(9, 1, "/worker"))
            self.assertTrue(all("App Store URL" in (m.text or "") for m in public))
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
            with mock.patch.object(
                phone_decrypt,
                "format_worker_status",
                return_value="Status: ONLINE · armed · idle",
            ):
                admin_bot = StoreBot(book, admin_out.append, spawn=False, data_root=root)
                admin_bot.handle(Incoming(admin, 2, "/worker"))
                admin_bot.handle(Incoming(admin, 3, "/help"))
            self.assertTrue(any("ONLINE · armed · idle" in (m.text or "") for m in admin_out))
            self.assertTrue(any("/worker" in (m.text or "") for m in admin_out))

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
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
            bot.handle(Incoming(admin, 1, "/addaccount a@b.co"))
            bot.handle(Incoming(admin, 2, "pw"))
            self.assertTrue(started.wait(2))
            for _ in range(20):
                if book.step(admin) == "otp":
                    break
                threading.Event().wait(0.05)
            self.assertEqual(book.step(admin), "otp")
            bot.handle(Incoming(admin, 3, "123456"))
            for _ in range(40):
                if any("Added a@b.co" in (m.text or "") for m in out):
                    break
                threading.Event().wait(0.05)
            self.assertTrue(any("Added a@b.co" in (m.text or "") for m in out))
            pool = store_accounts.AccountPool(root).list_accounts()
            self.assertEqual(len(pool), 1)

    def test_lock_error_stops_account_cascade(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            pool = store_accounts.AccountPool(root)
            for email, cc in (("a@x.co", "US"), ("b@x.co", "US")):
                pool.upsert(
                    email=email,
                    country=cc,
                    session=StoreSession(
                        email=email,
                        dsid="ipatool",
                        password_token="ipatool-session",
                        store_front="143441-1,34",
                    ),
                )
            tried: list[str] = []

            def download(
                session,
                adam,
                dest,
                progress,
                chat_id=None,
                account_id=None,
                version_id="",
                platform="",
            ):
                tried.append(session.email)
                raise StoreFetchError("This Apple ID has been locked")

            bot = StoreBot(
                book,
                lambda *_a, **_k: None,
                download_fn=download,
                spawn=False,
                data_root=root,
                out_dir=root / "out",
            )
            with mock.patch.dict(os.environ, {"STORE_BOT_ACCOUNT_COOLDOWN_S": "60"}):
                bot._download_worker(
                    next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS)),
                    "389801252",
                    country="US",
                    candidates=pool.pick_for_country("US"),
                    version_id="",
                    version_string="1.0",
                )
            self.assertEqual(tried, ["a@x.co"])
            cooled = [a for a in pool.list_accounts() if a.email == "a@x.co"][0]
            self.assertTrue(cooled.cooling_down)

    def test_pick_skips_cooldown_and_cross_storefront_off(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            pool = store_accounts.AccountPool(root)
            pool.upsert(
                email="us@x.co",
                country="US",
                session=StoreSession(
                    email="us@x.co",
                    dsid="1",
                    password_token="t",
                    store_front="143441-1,34",
                ),
            )
            pool.upsert(
                email="fr@x.co",
                country="FR",
                session=StoreSession(
                    email="fr@x.co",
                    dsid="2",
                    password_token="t",
                    store_front="143442-1,34",
                ),
            )
            pool.mark_failure("fr@x.co", reason="locked", locked=True)
            with mock.patch.dict(os.environ, {"STORE_BOT_CROSS_STOREFRONT": "0"}):
                self.assertEqual(
                    [a.email for a in pool.pick_for_country("FR")],
                    [],
                )
                self.assertEqual(
                    [a.email for a in pool.pick_for_country("US")],
                    ["us@x.co"],
                )
            self.assertTrue(store_accounts.is_apple_lock_error("account has been locked"))
            self.assertFalse(store_accounts.is_apple_lock_error("license missing"))
            self.assertFalse(store_accounts.is_apple_lock_error(
                "failed to purchase item with param 'GAME': item is temporarily unavailable"
            ))

    def test_sticky_proxy_assignment_and_redaction(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "proxies.txt").write_text(
                "socks5://u:p@1.example:1080\n"
                "socks5://u:p@2.example:1080\n",
                encoding="utf-8",
            )
            pool = store_accounts.AccountPool(root)
            a = pool.upsert(
                email="a@x.co",
                country="US",
                session=StoreSession(
                    email="a@x.co", dsid="1", password_token="t",
                    store_front="143441-1,34",
                ),
            )
            b = pool.upsert(
                email="b@x.co",
                country="US",
                session=StoreSession(
                    email="b@x.co", dsid="2", password_token="t",
                    store_front="143441-1,34",
                ),
            )
            self.assertTrue(a.proxy.startswith("socks5://"))
            self.assertTrue(b.proxy.startswith("socks5://"))
            self.assertNotEqual(a.proxy, b.proxy)
            self.assertIn("***@", store_accounts.redact_proxy_url(a.proxy))
            self.assertNotIn(":p@", store_accounts.redact_proxy_url(a.proxy))
            session = a.as_session()
            self.assertEqual(session.raw.get("proxy"), a.proxy)
            env: dict[str, str] = {"HTTPS_PROXY": "http://should-clear"}
            from delvek_boot import ipatool_fetch
            ipatool_fetch._apply_proxy_env(env, a.proxy)
            self.assertEqual(env.get("ALL_PROXY"), a.proxy)
            self.assertNotIn("HTTPS_PROXY", env)

    def test_removeaccount_dropdown_and_confirm(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            pool = store_accounts.AccountPool(root)
            pool.upsert(
                email="fr@x.co",
                country="FR",
                session=StoreSession(
                    email="fr@x.co",
                    dsid="1",
                    password_token="t",
                    store_front="143442-1,29",
                ),
            )
            pool.upsert(
                email="us@x.co",
                country="US",
                session=StoreSession(
                    email="us@x.co",
                    dsid="2",
                    password_token="t",
                    store_front="143441-1,34",
                ),
            )
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))

            bot.handle(Incoming(admin, 1, "/removeaccount"))
            pick = next(m for m in out if m.reply_markup)
            kb = pick.reply_markup["inline_keyboard"]
            self.assertEqual(len(kb), 2)
            self.assertTrue(kb[0][0]["callback_data"].startswith("ra:"))

            bot.handle_callback(Incoming(
                admin,
                2,
                "",
                callback_data=kb[0][0]["callback_data"],
            ))
            confirm = next(
                m for m in out
                if m.reply_markup
                and "Yes, delete" in json.dumps(m.reply_markup)
            )
            yes = confirm.reply_markup["inline_keyboard"][0][0]["callback_data"]
            self.assertTrue(yes.startswith("rad:"))

            bot.handle_callback(Incoming(admin, 3, "", callback_data=yes))
            self.assertEqual(len(store_accounts.AccountPool(root).list_accounts()), 1)
            self.assertTrue(
                any("Removed" in (m.text or "") for m in out)
            )

            out.clear()
            bot.handle(Incoming(admin, 4, "/accounts"))
            listed = next(m for m in out if m.reply_markup)
            self.assertEqual(len(listed.reply_markup["inline_keyboard"]), 1)

    def test_login_safety_lock_blocks_burst(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "proxies.txt").write_text(
                "socks5://u:p@proxy.example:1080\n", encoding="utf-8"
            )
            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_LOGIN_SAFETY": "1",
                    "STORE_BOT_REQUIRE_PROXY": "1",
                    "STORE_BOT_LOGIN_MIN_GAP_S": "3600",
                    "STORE_BOT_LOGIN_MAX_PER_HOUR": "2",
                    "STORE_BOT_LOGIN_MAX_PER_DAY": "4",
                },
                clear=False,
            ):
                self.assertIsNone(store_accounts.check_login_safety(root))
                store_accounts.record_login_attempt(root)
                blocked = store_accounts.check_login_safety(root)
                self.assertIsNotNone(blocked)
                self.assertIn("wait", (blocked or "").lower())

            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_REQUIRE_PROXY": "1", "STORE_BOT_LOGIN_SAFETY": "1"},
                clear=False,
            ):
                empty = Path(td) / "empty"
                empty.mkdir()
                msg = store_accounts.check_login_safety(empty)
                self.assertIsNotNone(msg)
                self.assertIn("proxies", (msg or "").lower())

    def test_tv_link_and_inline_payload(self) -> None:
        from delvek_boot.tgstore import inline_start_payload, ipa_cryptid, platform_from_text, strip_bot_mention

        self.assertEqual(platform_from_text("/tv https://apps.apple.com/app/id1"), "appletv")
        self.assertEqual(platform_from_text("/tf tv https://testflight.apple.com/join/abcd"), "appletv")
        self.assertEqual(platform_from_text("/vision https://testflight.apple.com/join/abcd"), "visionos")
        self.assertEqual(platform_from_text("/tf vision https://testflight.apple.com/join/abcd"), "visionos")
        self.assertEqual(platform_from_text("/ tf tv https://testflight.apple.com/join/abcd"), "appletv")
        self.assertEqual(platform_from_text("https://apps.apple.com/app/id1?platform=tv"), "appletv")
        self.assertEqual(platform_from_text("vision 544007664"), "visionos")
        self.assertEqual(platform_from_text("544007664"), "iphone")
        self.assertEqual(inline_start_payload("544007664", "appletv"), "tv_544007664")
        self.assertEqual(strip_bot_mention("@FairDumpBot tv 544007664"), "tv 544007664")
        with tempfile.TemporaryDirectory() as td:
            path = Path(td) / "plain.ipa"
            import plistlib
            import zipfile
            info = plistlib.dumps({"CFBundleExecutable": "App", "CFBundleShortVersionString": "1.0"})
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("Payload/App.app/Info.plist", info)
                archive.writestr("Payload/App.app/App", b"not-macho")
            self.assertIsNone(ipa_cryptid(path))

    def test_channel_gate_blocks_until_joined(self) -> None:
        from delvek_boot.tgstore import split_query_version

        self.assertEqual(split_query_version("544007664 21.50.4"), ("544007664", "21.50.4"))
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_TOKEN": "token",
                    "STORE_BOT_TG_CHANNEL": "-1001",
                    "STORE_BOT_JOIN_URL": "https://t.me/+example",
                },
                clear=False,
            ), mock.patch("delvek_boot.tgstore.user_in_channel", return_value=False):
                bot.handle(Incoming(9, 1, "/start"))
                bot.handle(Incoming(9, 2, "544007664"))
            welcome = "\n".join(m.text or "" for m in out)
            self.assertIn("join the channel", welcome.lower())
            self.assertTrue(any(
                m.reply_markup
                and any(btn.get("url") == "https://t.me/+example" for row in m.reply_markup.get("inline_keyboard") or [] for btn in row)
                for m in out
            ))
            self.assertFalse(any("warming up" in (m.text or "").lower() for m in out))

    def test_admin_must_rejoin_channel(self) -> None:
        admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_TOKEN": "token",
                    "STORE_BOT_TG_CHANNEL": "-1001",
                    "STORE_BOT_JOIN_URL": "https://t.me/+example",
                },
                clear=False,
            ), mock.patch("delvek_boot.tgstore.user_in_channel", return_value=False):
                bot.handle(Incoming(admin, 1, "/start"))
                bot.handle(Incoming(admin, 2, "544007664"))
            welcome = "\n".join(m.text or "" for m in out)
            self.assertIn("join the channel", welcome.lower())
            self.assertFalse(any("warming up" in (m.text or "").lower() for m in out))
            self.assertTrue(any(
                m.reply_markup
                and any(btn.get("url") == "https://t.me/+example" for row in m.reply_markup.get("inline_keyboard") or [] for btn in row)
                for m in out
            ))

    def test_admin_can_preview_join_gate_without_leaving(self) -> None:
        admin = next(iter(store_accounts.DEFAULT_ADMIN_CHAT_IDS))
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_TOKEN": "token",
                    "STORE_BOT_TG_CHANNEL": "-1001",
                    "STORE_BOT_JOIN_URL": "https://t.me/+example",
                },
                clear=False,
            ), mock.patch("delvek_boot.tgstore.user_in_channel", return_value=True):
                bot.handle(Incoming(admin, 1, "/joingate on"))
                bot.handle(Incoming(admin, 2, "544007664"))
                blocked = "\n".join(m.text or "" for m in out)
                self.assertIn("join the channel", blocked.lower())
                self.assertIn("/joingate off", blocked)
                self.assertFalse(any("warming up" in (m.text or "").lower() for m in out))
                out.clear()
                bot.handle(Incoming(admin, 3, "/joingate off"))
                bot.handle(Incoming(admin, 4, "/joingate"))
            status = "\n".join(m.text or "" for m in out)
            self.assertIn("Join gate debug is off.", status)
            self.assertIn("in the channel", status)

    def test_start_login_payload_confirms_website_login(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            login_path = root / "web-login.json"
            login_path.write_text(json.dumps({
                "pending": {
                    "ab" * 16: {"status": "pending", "expires": 4_000_000_000},
                },
                "sessions": {},
            }))
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            with mock.patch.dict(os.environ, {"IPALORE_WEB_LOGIN": str(login_path)}), mock.patch(
                "delvek_boot.tgstore.user_in_channel", return_value=True
            ):
                bot.handle(Incoming(77, 1, "/start login_" + ("ab" * 16), username="lorefan", first_name="Lore"))
            saved = json.loads(login_path.read_text())
            row = saved["pending"]["ab" * 16]
            self.assertEqual(row["status"], "confirmed")
            self.assertEqual(row["user"]["username"], "lorefan")
            self.assertTrue(any("Signed in to FairDump" in (m.text or "") for m in out))
            self.assertFalse(any("loreID" in (m.text or "") for m in out))
            out.clear()
            login_path.write_text(json.dumps({
                "pending": {
                    "cd" * 16: {"status": "pending", "expires": 4_000_000_000},
                },
                "sessions": {},
            }))
            with mock.patch.dict(os.environ, {
                "IPALORE_WEB_LOGIN": str(login_path),
                "STORE_BOT_TOKEN": "token",
                "STORE_BOT_TG_CHANNEL": "-1001",
            }), mock.patch("delvek_boot.tgstore.user_in_channel", return_value=False):
                bot.handle(Incoming(77, 2, "/start login_" + ("cd" * 16), username="lorefan", first_name="Lore"))
            saved = json.loads(login_path.read_text())
            self.assertEqual(saved["pending"]["cd" * 16]["status"], "pending")
            self.assertTrue(any("login link again" in (m.text or "").lower() for m in out))

    def test_link_lore_from_start_payload(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            bot = StoreBot(book, out.append, spawn=False, data_root=root)
            bot.handle(Incoming(9, 1, "/start IL_AD7B1E_8A"))
            self.assertEqual(store_accounts.get_lore_link(root, 9), "FD-AD7B1E-8A")
            self.assertTrue(any("FD-AD7B1E-8A" in (m.text or "") for m in out))
            self.assertTrue(any("FairiD" in (m.text or "") for m in out))
            out.clear()
            bot.handle(Incoming(9, 2, "/fairid"))
            self.assertTrue(any("FD-AD7B1E-8A" in (m.text or "") or "IL-AD7B1E-8A" in (m.text or "") for m in out))
            self.assertTrue(any("FairiD" in (m.text or "") for m in out))
            self.assertFalse(any("loreID" in (m.text or "") for m in out))
            out.clear()
            bot.handle(Incoming(9, 3, "/unlinkfairid"))
            self.assertEqual(store_accounts.get_lore_link(root, 9), "")
            self.assertTrue(any("Cleared" in (m.text or "") for m in out))

    def test_testflight_invite_skips_the_testflight_app(self) -> None:
        from delvek_boot.tgstore import _adam_from_testflight

        html = (
            '<meta property="og:title" content="Join the Google Gemini beta" />'
            '<a href="https://apps.apple.com/us/app/testflight/id899247664">TestFlight</a>'
        )

        class Resp:
            def read(self):
                return html.encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        search = {
            "results": [
                {"trackId": 899247664, "trackName": "TestFlight", "bundleId": "com.apple.TestFlight"},
                {"trackId": 6477489729, "trackName": "Google Gemini", "bundleId": "com.google.gemini"},
            ]
        }

        class SearchResp:
            def read(self):
                return json.dumps(search).encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        def fake_open(req, timeout=0):
            url = req.full_url if hasattr(req, "full_url") else str(req)
            if "itunes.apple.com/search" in url:
                return SearchResp()
            return Resp()

        with mock.patch("delvek_boot.tgstore.urllib.request.urlopen", side_effect=fake_open):
            adam = _adam_from_testflight("https://testflight.apple.com/join/T5SHW9VQ")
            prefixed = _adam_from_testflight("tv https://testflight.apple.com/join/T5SHW9VQ")
        self.assertEqual(adam, "6477489729")
        self.assertEqual(prefixed, "6477489729")

    def test_delisted_name_uses_the_curated_directory(self) -> None:
        from delvek_boot import delisted

        with mock.patch.object(delisted, "itunes_listed", return_value=False), mock.patch.object(
            delisted, "agzy_metadata", return_value={
                "trackId": "6503940939",
                "trackName": "Forward - 新视界",
                "bundleId": "flux.inchmade.app",
                "version": "1.3.18",
            }
        ), mock.patch.object(delisted, "agzy_search", return_value=[]):
            hits = delisted.search_delisted("Forward")
        self.assertEqual(hits[0]["trackId"], "6503940939")
        self.assertEqual(hits[0]["bundleId"], "flux.inchmade.app")

    def test_delisted_id_without_a_mirror_card_keeps_the_id(self) -> None:
        from delvek_boot import delisted

        with mock.patch.object(delisted, "itunes_listed", return_value=False), mock.patch.object(
            delisted, "agzy_metadata", return_value={}
        ), mock.patch.object(delisted, "_directory", return_value=[]):
            meta = delisted.metadata_for_adam("6838265385")
            explained = delisted.explain_download_error(
                "6838265385",
                "failed to purchase item with param 'GAME': item is temporarily unavailable",
            )
        self.assertEqual(meta["trackId"], "6838265385")
        self.assertTrue(meta["delisted"])
        self.assertIn("no longer on the App Store", explained)
        self.assertNotIn("GAME", explained)

    def test_delisted_bundle_resolves_after_itunes_miss(self) -> None:
        from delvek_boot.tgstore import resolve_store_adam

        with mock.patch("delvek_boot.tgstore._adam_from_bundle", return_value=""), mock.patch(
            "delvek_boot.delisted.adam_for_bundle", return_value="6503940939"
        ):
            self.assertEqual(resolve_store_adam("flux.inchmade.app"), "6503940939")

    def test_normalize_lore_payload(self) -> None:
        self.assertEqual(
            store_accounts.normalize_lore_payload("IL_AD7B1E_8A"),
            "FD-AD7B1E-8A",
        )
        self.assertEqual(
            store_accounts.normalize_lore_payload("db-egxlbk-00"),
            "FD-EGXLBK-00",
        )
        self.assertEqual(
            store_accounts.normalize_lore_payload("Fd-37CB3C-A8"),
            "FD-37CB3C-A8",
        )
        self.assertEqual(store_accounts.normalize_lore_payload("nope"), "")


    def test_testflight_progress_edits_one_status_message(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            next_id = {"n": 40}

            def emit(msg: Outgoing) -> int | None:
                out.append(msg)
                if msg.delete_message_id:
                    return msg.delete_message_id
                if msg.edit_message_id:
                    return msg.edit_message_id
                next_id["n"] += 1
                return next_id["n"]

            def decrypt(_adam, dest, progress=None, meta_out=None, **_kwargs):
                if progress:
                    progress("Queuing TestFlight beta · evid testflight…")
                    progress("Job job_tf — waiting for phone TestFlight download…")
                    progress("VPS grab retry: request-pull failed: HTTP 403 {\"error\":\"forbidden\"}")
                    progress("VPS grabbing decrypted IPA from phone Library…")
                    progress("VPS has decrypted IPA → tf.ipa (45 MB)")
                Path(dest).parent.mkdir(parents=True, exist_ok=True)
                Path(dest).write_bytes(b"PK\x03\x04" + b"d" * 120)
                if isinstance(meta_out, dict):
                    meta_out["jobId"] = "job_tf"
                return Path(dest)

            with mock.patch.dict(os.environ, {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_OPEN": "1"}, clear=False):
                with mock.patch.object(phone_decrypt, "available", return_value=True):
                    with mock.patch.object(phone_decrypt, "decrypt", side_effect=decrypt):
                        with mock.patch("urllib.request.urlopen", side_effect=OSError("offline")):
                            bot = StoreBot(
                                book,
                                emit,
                                spawn=False,
                                data_root=root,
                                out_dir=root / "out",
                            )
                            bot.handle(Incoming(9, 1, "/tf tv https://testflight.apple.com/join/abcd1234"))
            texts = [m.text or "" for m in out]
            self.assertFalse(any("VPS grab retry" in text for text in texts))
            self.assertFalse(any(text.startswith("Job job_") for text in texts))
            self.assertFalse(any("Downloading the TestFlight build" in text for text in texts))
            self.assertTrue(any(m.edit_message_id for m in out))
            self.assertTrue(any(m.document for m in out))
            logs = [
                button.get("url") or button.get("callback_data")
                for msg in out
                if isinstance(msg.reply_markup, dict)
                for row in msg.reply_markup.get("inline_keyboard") or []
                for button in row
                if "diagnostics?log=" in str(button.get("url") or "")
                or str(button.get("callback_data") or "").startswith("log:")
            ]
            self.assertTrue(logs)
            self.assertFalse(any(token == "log:none" for token in logs))
            self.assertTrue(any(str(token).startswith("https://fairdump.com/diagnostics?log=") for token in logs))

    def test_ipa_icon_reads_app_icon(self) -> None:
        import zipfile
        from delvek_boot.tgstore import ipa_icon_file

        png = (
            b"\x89PNG\r\n\x1a\n"
            + b"\x00" * 80
        )
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ipa = root / "app.ipa"
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/Demo.app/AppIcon60x60@2x.png", png)
            got = ipa_icon_file(ipa, root / "icon.png")
            self.assertIsNotNone(got)
            self.assertTrue(got.is_file())

    def test_ipa_icon_reads_assets_car_when_no_png(self) -> None:
        import struct
        import zipfile
        import zlib
        from delvek_boot.tgstore import ipa_icon_file

        width = height = 40
        pixels = bytearray()
        for _y in range(height):
            for _x in range(width):
                pixels.extend((20, 180, 40, 255))
        packed = zlib.compress(bytes(pixels), 9)
        payload = bytearray(b"MLEC")
        payload += struct.pack("<3I", 0, 2, len(packed))
        payload += packed
        header = bytearray(184)
        header[0:4] = b"ISTC"
        struct.pack_into("<I", header, 4, 1)
        struct.pack_into("<3I", header, 12, width, height, 100)
        header[24:28] = b"BGRA"
        header[40:40 + len(b"ZZZZFlattenedImage")] = b"ZZZZFlattenedImage"
        struct.pack_into("<4I", header, 168, 0, 1, 0, len(payload))
        car = b"BOMStore" + bytes(header) + bytes(payload)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ipa = root / "car.ipa"
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/Demo.app/Assets.car", car)
            got = ipa_icon_file(ipa, root / "icon.png")
            self.assertIsNotNone(got)
            self.assertEqual(got.read_bytes()[:8], b"\x89PNG\r\n\x1a\n")

    def test_ipa_icon_reads_primary_icon_files(self) -> None:
        import plistlib
        import zipfile
        from delvek_boot.tgstore import ipa_icon_file

        png = b"\x89PNG\r\n\x1a\n" + b"\x00" * 80
        info = plistlib.dumps({
            "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["iris60x60"]}},
        })
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ipa = root / "iris.ipa"
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/Iris.app/Info.plist", info)
                archive.writestr("Payload/Iris.app/iris60x60@2x.png", png)
                archive.writestr("Payload/Iris.app/black-Icon-60x60@3x.png", png + b"x")
            got = ipa_icon_file(ipa, root / "icon.png")
            self.assertIsNotNone(got)
            self.assertEqual(got.read_bytes()[:8], b"\x89PNG\r\n\x1a\n")

    def test_map_progress_hides_vps_grab_retry(self) -> None:
        self.assertEqual(tg_status.map_progress_to_step("VPS grab retry: request-pull failed"), (None, ""))
        self.assertEqual(
            tg_status.map_progress_to_step("VPS grabbing decrypted IPA from phone Library…")[0],
            1,
        )


if __name__ == "__main__":
    unittest.main()
