#!/usr/bin/env python3
"""Phone-worker decrypt: VPS IPA → phone FairPlay → VPS delivery."""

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

from delvek_boot import config as boot_config  # noqa: E402
from delvek_boot import phone_decrypt  # noqa: E402
from delvek_boot.storefetch import StoreFetchError, StoreSession  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


class PhoneDecryptTests(unittest.TestCase):
    def test_available_reads_env(self) -> None:
        with mock.patch.dict(os.environ, {"STORE_BOT_AS_CODE": "DB-TEST01-00"}, clear=False):
            self.assertTrue(phone_decrypt.available())
            self.assertEqual(phone_decrypt.as_code(), "DB-TEST01-00")

    def test_config_decrypt_api_base_honors_store_bot_env(self) -> None:
        """api.web_decrypt must not stick to import-time decrypt.team."""
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_DECRYPT_API": "https://fairdump.com",
                "UNL_DECRYPT_API": "https://decrypt.team",
                "DELVEK_BOOT_DECRYPT_API": "https://decrypt.team",
            },
            clear=False,
        ):
            self.assertEqual(boot_config.decrypt_api_base(), "https://fairdump.com")
            self.assertEqual(phone_decrypt.decrypt_api_base(), "https://fairdump.com")

    def test_request_pull_uses_linked_lore_code(self) -> None:
        seen: list[str] = []

        class FakeResp:
            def read(self) -> bytes:
                return b'{"ok": true}'

            def __enter__(self):
                return self

            def __exit__(self, *args) -> None:
                return None

        def fake_urlopen(req, timeout=0):
            seen.append(req.get_header("X-as-code") or req.headers.get("X-AS-Code") or "")
            return FakeResp()

        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_AS_CODE": "FD-BOTDEFAULT",
                "AS_CODE": "FD-37CB3C-A8",
                "STORE_BOT_DECRYPT_API": "https://fairdump.com",
            },
            clear=False,
        ):
            with mock.patch("urllib.request.urlopen", side_effect=fake_urlopen):
                phone_decrypt.request_pull("job_test")
        self.assertEqual(seen, ["FD-37CB3C-A8"])

    def test_with_api_env_aligns_config_decrypt_host(self) -> None:
        seen: list[str] = []

        def capture() -> str:
            seen.append(boot_config.decrypt_api_base())
            return "ok"

        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_AS_CODE": "IL-AD7B1E-8A",
                "STORE_BOT_DECRYPT_API": "https://fairdump.com",
                "UNL_DECRYPT_API": "",
                "DELVEK_BOOT_DECRYPT_API": "",
            },
            clear=False,
        ):
            phone_decrypt._with_api_env(capture, code="IL-AD7B1E-8A")
        self.assertEqual(seen, ["https://fairdump.com"])

    def test_decrypt_stages_encrypted_and_takes_local_artifact(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            artifacts = root / "artifacts"
            artifacts.mkdir()
            enc = root / "in.ipa"
            enc.write_bytes(b"PK\x03\x04" + b"e" * 80)
            dest = root / "out.ipa"
            progress: list[str] = []

            def fake_versions(adam):
                return {"versions": [{"versionId": "999", "versionString": "1.2.3"}]}

            def fake_web_decrypt(**kwargs):
                self.assertTrue(kwargs.get("vps_owned"))
                return {"job": {"id": "job_abc"}}

            pulls: list[str] = []
            state = {"n": 0}

            def fake_get(job_id):
                state["n"] += 1
                if state["n"] == 1:
                    return {
                        "job": {
                            "id": job_id,
                            "status": "running",
                            "phase": "ready_for_pull",
                            "meta": {"readyForPull": True},
                        }
                    }
                (artifacts / f"{job_id}.ipa").write_bytes(b"PK\x03\x04" + b"d" * 120)
                return {"job": {"id": job_id, "status": "completed", "phase": "uploaded"}}

            def fake_request_pull(job_id):
                pulls.append(job_id)
                return {"ok": True, "action": "stream"}

            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_AS_CODE": "DB-TEST01-00",
                    "STORE_BOT_DECRYPT_API": "https://delvek.bot",
                    "STORE_BOT_ARTIFACTS_DIR": str(artifacts),
                },
                clear=False,
            ):
                with mock.patch("delvek_boot.api.store_versions", side_effect=fake_versions):
                    with mock.patch("delvek_boot.api.web_decrypt", side_effect=fake_web_decrypt):
                        with mock.patch("delvek_boot.api.get_decrypt_job", side_effect=fake_get):
                            with mock.patch.object(
                                phone_decrypt, "request_pull", side_effect=fake_request_pull
                            ):
                                got = phone_decrypt.decrypt(
                                    "389801252",
                                    dest,
                                    progress=progress.append,
                                    encrypted_ipa=enc,
                                )
            self.assertEqual(got, dest)
            self.assertTrue(dest.is_file())
            self.assertTrue((artifacts / "job_abc.encrypted.ipa").is_file())
            self.assertEqual(pulls, ["job_abc"])
            joined = " ".join(progress).lower()
            self.assertTrue(
                "grabbing" in joined or "landed" in joined or "has decrypted" in joined,
                progress,
            )

    def test_decrypt_appstorectl_queues_without_encrypted_ipa(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            artifacts = root / "artifacts"
            artifacts.mkdir()
            dest = root / "out.ipa"
            progress: list[str] = []
            queued: dict = {}

            def fake_web_decrypt(**kwargs):
                queued.update(kwargs)
                self.assertEqual(kwargs.get("decrypt_via"), "appstorectl")
                self.assertEqual(kwargs.get("bundle_id"), "com.example.app")
                self.assertTrue(kwargs.get("vps_owned"))
                return {"job": {"id": "job_ctl"}}

            state = {"n": 0}

            def fake_get(job_id):
                state["n"] += 1
                if state["n"] == 1:
                    return {
                        "job": {
                            "id": job_id,
                            "status": "running",
                            "phase": "ready_for_pull",
                            "meta": {"readyForPull": True, "decryptVia": "appstorectl"},
                        }
                    }
                (artifacts / f"{job_id}.ipa").write_bytes(b"PK\x03\x04" + b"d" * 120)
                return {"job": {"id": job_id, "status": "completed", "phase": "uploaded"}}

            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_AS_CODE": "DB-TEST01-00",
                    "STORE_BOT_DECRYPT_API": "https://delvek.bot",
                    "STORE_BOT_ARTIFACTS_DIR": str(artifacts),
                },
                clear=False,
            ):
                with mock.patch("delvek_boot.api.web_decrypt", side_effect=fake_web_decrypt):
                    with mock.patch("delvek_boot.api.get_decrypt_job", side_effect=fake_get):
                        with mock.patch.object(
                            phone_decrypt, "request_pull", return_value={"ok": True}
                        ):
                            got = phone_decrypt.decrypt(
                                "389801252",
                                dest,
                                progress=progress.append,
                                track_name="Example",
                                bundle_id="com.example.app",
                                decrypt_via="appstorectl",
                            )
            self.assertEqual(got, dest)
            self.assertTrue(dest.is_file())
            self.assertNotIn("encrypted_ipa", queued)
            joined = " ".join(progress).lower()
            self.assertIn("appstorectl", joined)

    def test_decrypt_testflight_queues_invite_without_encrypted_ipa(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            artifacts = root / "artifacts"
            artifacts.mkdir()
            dest = root / "out.ipa"
            queued: dict = {}

            def fake_web_decrypt(**kwargs):
                queued.update(kwargs)
                self.assertEqual(kwargs.get("decrypt_via"), "testflight")
                self.assertEqual(kwargs.get("version_id"), "testflight")
                self.assertEqual(kwargs.get("platform"), "appletv")
                self.assertIn("testflight.apple.com/join/abcd1234", kwargs.get("testflight_invite") or "")
                self.assertTrue(kwargs.get("vps_owned"))
                return {"job": {"id": "job_tf"}}

            state = {"n": 0}

            def fake_get(job_id):
                state["n"] += 1
                if state["n"] == 1:
                    return {
                        "job": {
                            "id": job_id,
                            "status": "running",
                            "phase": "ready_for_pull",
                            "meta": {"readyForPull": True, "decryptVia": "testflight"},
                        }
                    }
                (artifacts / f"{job_id}.ipa").write_bytes(b"PK\x03\x04" + b"d" * 120)
                return {"job": {"id": job_id, "status": "completed", "phase": "uploaded"}}

            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_AS_CODE": "DB-TEST01-00",
                    "STORE_BOT_DECRYPT_API": "https://delvek.bot",
                    "STORE_BOT_ARTIFACTS_DIR": str(artifacts),
                },
                clear=False,
            ):
                with mock.patch("delvek_boot.api.web_decrypt", side_effect=fake_web_decrypt):
                    with mock.patch("delvek_boot.api.get_decrypt_job", side_effect=fake_get):
                        with mock.patch.object(
                            phone_decrypt, "request_pull", return_value={"ok": True}
                        ):
                            got = phone_decrypt.decrypt(
                                "",
                                dest,
                                track_name="Beta",
                                version_id="testflight",
                                version_string="TestFlight beta",
                                decrypt_via="testflight",
                                testflight_invite="https://testflight.apple.com/join/abcd1234",
                                platform="appletv",
                            )
            self.assertEqual(got, dest)
            self.assertTrue(dest.is_file())

    def test_format_worker_status_two_lines(self) -> None:
        def fake_status(code=None):
            code = (code or "").upper()
            if code == "DB-PHONE-00":
                return {"worker": {"online": True, "armed": True, "busy": False}}
            if code == "DB-JB-00":
                return {"worker": {"online": False, "armed": False, "busy": False}}
            raise AssertionError(f"unexpected code {code}")

        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_AS_CODE": "DB-PHONE-00",
                "STORE_BOT_JB_AS_CODE": "DB-JB-00",
                "AS_CODE": "",
                "DELVEK_BOOT_AS_CODE": "",
            },
            clear=False,
        ):
            with mock.patch.object(phone_decrypt, "fetch_worker_status", side_effect=fake_status):
                text = phone_decrypt.format_worker_status()
        self.assertEqual(
            text,
            "Phone worker: ONLINE · armed · idle · DB-PHONE-00\nJB worker: OFFLINE",
        )

    def test_format_worker_status_jb_omitted_when_unset(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_AS_CODE": "DB-PHONE-00",
                "STORE_BOT_JB_AS_CODE": "",
                "STORE_BOT_JB_LICENSE": "",
                "AS_CODE": "",
                "DELVEK_BOOT_AS_CODE": "",
            },
            clear=False,
        ):
            with mock.patch.object(
                phone_decrypt,
                "fetch_worker_status",
                return_value={"worker": {"online": True, "armed": True, "busy": True}},
            ):
                text = phone_decrypt.format_worker_status()
        self.assertEqual(text, "Phone worker: ONLINE · armed · BUSY · DB-PHONE-00")
        self.assertNotIn("JB worker", text)

    def test_format_worker_status_requires_code(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_AS_CODE": "",
                "AS_CODE": "",
                "DELVEK_BOOT_AS_CODE": "",
                "STORE_BOT_JB_AS_CODE": "",
            },
            clear=False,
        ):
            text = phone_decrypt.format_worker_status()
        self.assertEqual(
            text,
            "Phone worker: unset · link loreID (/linklore) or set STORE_BOT_AS_CODE",
        )
        self.assertNotIn("JB worker", text)

    def test_decrypt_appstorectl_requires_bundle_id(self) -> None:
        with mock.patch.dict(os.environ, {"STORE_BOT_AS_CODE": "DB-TEST01-00"}, clear=False):
            with self.assertRaises(StoreFetchError) as ctx:
                phone_decrypt.decrypt(
                    "1",
                    Path("/tmp/out.ipa"),
                    decrypt_via="appstorectl",
                )
            self.assertIn("bundleId", str(ctx.exception))

    def test_artifact_ready_ignores_phone_verify_before_vps_pull(self) -> None:
        job = {
            "status": "running",
            "phase": "ready_for_pull",
            "meta": {
                "readyForPull": True,
                "fileBytes": 16013415,
                "verification": "clean",
                "vpsOwned": True,
            },
        }
        self.assertFalse(phone_decrypt._artifact_ready(job))
        job["phase"] = "uploaded"
        job["status"] = "completed"
        job["meta"]["artifactReady"] = True
        self.assertTrue(phone_decrypt._artifact_ready(job))

    def test_poll_accepts_local_artifact_even_if_status_stuck_running(self) -> None:
        """Phone log flush used to reopen completed jobs; bot must still finish."""
        with tempfile.TemporaryDirectory() as td:
            artifacts = Path(td) / "artifacts"
            artifacts.mkdir()
            job_id = "job_stuck"
            (artifacts / f"{job_id}.ipa").write_bytes(b"PK\x03\x04" + b"d" * 200)

            def fake_get(_job_id):
                return {
                    "job": {
                        "id": job_id,
                        "status": "running",
                        "phase": "decrypting",
                        "meta": {"readyForPull": True, "vpsOwned": True},
                    }
                }

            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_ARTIFACTS_DIR": str(artifacts)},
                clear=False,
            ):
                with mock.patch("delvek_boot.api.get_decrypt_job", side_effect=fake_get):
                    with mock.patch.object(phone_decrypt, "request_pull", return_value={"ok": True}):
                        done = phone_decrypt._poll_and_pull(
                            job_id, timeout_s=5, progress=None, interval=0.01
                        )
            job = done.get("job") or {}
            self.assertEqual(job.get("status"), "completed")
            self.assertTrue((job.get("meta") or {}).get("artifactReady"))

    def test_poll_reports_upload_percent_while_grabbing(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            artifacts = Path(td) / "artifacts"
            artifacts.mkdir()
            job_id = "job_pct"
            state = {"n": 0}
            lines: list[str] = []

            def fake_get(_job_id):
                state["n"] += 1
                if state["n"] == 1:
                    return {
                        "job": {
                            "id": job_id,
                            "status": "running",
                            "phase": "pulling",
                            "meta": {
                                "readyForPull": True,
                                "vpsOwned": True,
                                "uploadPercent": 42,
                            },
                        }
                    }
                (artifacts / f"{job_id}.ipa").write_bytes(b"PK\x03\x04" + b"d" * 120)
                return {
                    "job": {
                        "id": job_id,
                        "status": "completed",
                        "phase": "uploaded",
                        "meta": {"artifactReady": True, "uploadPercent": 100},
                    }
                }

            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_ARTIFACTS_DIR": str(artifacts)},
                clear=False,
            ):
                with mock.patch("delvek_boot.api.get_decrypt_job", side_effect=fake_get):
                    with mock.patch.object(phone_decrypt, "request_pull", return_value={"ok": True}):
                        phone_decrypt._poll_and_pull(
                            job_id, timeout_s=5, progress=lines.append, interval=0.01
                        )
            joined = " ".join(lines)
            self.assertIn("42%", joined)

    def test_map_progress_includes_pull_percent(self) -> None:
        from delvek_boot import tg_status

        step, detail = tg_status.map_progress_to_step(
            "VPS grabbing decrypted IPA from phone Library… 85%"
        )
        self.assertEqual(step, 1)
        self.assertIn("85%", detail)

    def test_bot_downloads_then_phone_decrypts(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            from delvek_boot import store_accounts

            store_accounts.AccountPool(root).upsert(
                email="me@icloud.com",
                country="US",
                session=StoreSession(
                    email="me@icloud.com",
                    dsid="42",
                    password_token="ipatool-session",
                ),
            )
            out: list[Outgoing] = []
            next_id = {"n": 50}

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
                dest.write_bytes(b"PK\x03\x04" + b"e" * 64)
                return dest

            def decrypt(
                adam,
                dest,
                *,
                progress=None,
                track_name=None,
                timeout_s=1800.0,
                encrypted_ipa=None,
                version_id=None,
                version_string=None,
                bundle_id=None,
                decrypt_via=None,
                code=None,
                **_extra,
            ):
                self.assertIsNotNone(encrypted_ipa)
                self.assertTrue(Path(encrypted_ipa).is_file())
                self.assertEqual(version_id, "10")
                self.assertEqual(code, "DB-TEST01-00")
                dest.write_bytes(b"PK\x03\x04" + b"d" * 90)
                return dest

            versions = [
                {"versionString": "1.0", "versionId": "10"},
                {"versionString": "0.9", "versionId": "9"},
            ]
            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_DECRYPT": "phone"},
                clear=False,
            ):
                with mock.patch.object(phone_decrypt, "available", return_value=True):
                    with mock.patch.object(phone_decrypt, "decrypt", side_effect=decrypt):
                        with mock.patch(
                            "delvek_boot.tgstore.lookup_app_card",
                            return_value={
                                "trackName": "Example",
                                "version": "1.0",
                                "versions": versions,
                                "artworkUrl": "",
                            },
                        ):
                            with mock.patch(
                                "delvek_boot.tgstore.lookup_app_versions",
                                return_value=versions,
                            ):
                                bot = StoreBot(
                                    book,
                                    emit,
                                    download_fn=download,
                                    spawn=False,
                                    data_root=root,
                                    out_dir=root / "out",
                                )
                                bot.handle(Incoming(
                                    9,
                                    1,
                                    "https://apps.apple.com/us/app/example/id389801252",
                                ))
                                picks = [m for m in out if m.reply_markup]
                                self.assertEqual(len(picks), 1)
                                bot.handle_callback(Incoming(
                                    9,
                                    2,
                                    "",
                                    callback_data=picks[0].reply_markup["inline_keyboard"][0][0][
                                        "callback_data"
                                    ],
                                ))
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(str(docs[0].document).endswith(".decrypted.ipa"))
            self.assertTrue(any("⏰" in (m.text or "") or "🕐" in (m.text or "") or "⏱" in (m.text or "") for m in out if m.document or m.photo))
            self.assertTrue(any(m.parse_mode == "HTML" for m in out))

    def test_bot_requires_pool_account_for_phone_path(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_DECRYPT": "phone"},
                clear=False,
            ):
                with mock.patch.object(phone_decrypt, "available", return_value=True):
                    bot = StoreBot(
                        book,
                        out.append,
                        spawn=False,
                        data_root=root,
                        out_dir=root / "out",
                    )
                    bot.handle(Incoming(
                        9,
                        1,
                        "https://apps.apple.com/us/app/example/id389801252",
                    ))
            # No operator Apple ID pool yet — public users get a warm-up message,
            # not /addaccount or /login hints.
            self.assertFalse(any("/addaccount" in (m.text or "") for m in out))
            self.assertFalse(any("Sign in with /login" in (m.text or "") for m in out))
            self.assertTrue(any("warming up" in (m.text or "").lower() for m in out))

    def test_bot_appstorectl_skips_pool_login(self) -> None:
        """JB AppStoreCTL path must not require VPS pool Apple IDs."""
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []
            next_id = {"n": 80}
            calls: list[dict] = []

            def emit(msg: Outgoing) -> int | None:
                out.append(msg)
                if msg.delete_message_id:
                    return None
                if msg.edit_message_id:
                    return msg.edit_message_id
                next_id["n"] += 1
                return next_id["n"]

            def download(*_a, **_k):
                raise AssertionError("ipatool download must not run for appstorectl")

            def decrypt(adam, dest, **kwargs):
                calls.append({"adam": adam, **kwargs})
                self.assertEqual(kwargs.get("decrypt_via"), "appstorectl")
                self.assertEqual(kwargs.get("bundle_id"), "com.example.app")
                self.assertIsNone(kwargs.get("encrypted_ipa"))
                dest.write_bytes(b"PK\x03\x04" + b"d" * 90)
                return dest

            versions = [{"versionString": "2.0", "versionId": "20"}]
            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_DECRYPT": "appstorectl"},
                clear=False,
            ):
                with mock.patch.object(phone_decrypt, "available", return_value=True):
                    with mock.patch.object(phone_decrypt, "decrypt", side_effect=decrypt):
                        with mock.patch(
                            "delvek_boot.tgstore.lookup_app_card",
                            return_value={
                                "trackName": "Example",
                                "bundleId": "com.example.app",
                                "version": "2.0",
                                "versions": versions,
                                "artworkUrl": "",
                            },
                        ):
                            with mock.patch(
                                "delvek_boot.tgstore.lookup_app_versions",
                                return_value=versions,
                            ):
                                bot = StoreBot(
                                    book,
                                    emit,
                                    download_fn=download,
                                    spawn=False,
                                    data_root=root,
                                    out_dir=root / "out",
                                )
                                bot.handle(Incoming(
                                    9,
                                    1,
                                    "https://apps.apple.com/us/app/example/id389801252",
                                ))
                                picks = [m for m in out if m.reply_markup]
                                self.assertEqual(len(picks), 1)
                                bot.handle_callback(Incoming(
                                    9,
                                    2,
                                    "",
                                    callback_data=picks[0].reply_markup["inline_keyboard"][0][0][
                                        "callback_data"
                                    ],
                                ))
            self.assertEqual(len(calls), 1)
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(str(docs[0].document).endswith(".decrypted.ipa"))

    def test_missing_code_raises(self) -> None:
        with mock.patch.dict(
            os.environ,
            {"STORE_BOT_AS_CODE": "", "AS_CODE": "", "DELVEK_BOOT_AS_CODE": ""},
            clear=False,
        ):
            with tempfile.TemporaryDirectory() as td:
                with self.assertRaises(StoreFetchError):
                    phone_decrypt.decrypt("1", Path(td) / "x.ipa")


if __name__ == "__main__":
    unittest.main()
