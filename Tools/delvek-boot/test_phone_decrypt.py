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

from delvek_boot import phone_decrypt  # noqa: E402
from delvek_boot.storefetch import StoreFetchError, StoreSession  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


class PhoneDecryptTests(unittest.TestCase):
    def test_available_reads_env(self) -> None:
        with mock.patch.dict(os.environ, {"STORE_BOT_AS_CODE": "DB-TEST01-00"}, clear=False):
            self.assertTrue(phone_decrypt.available())
            self.assertEqual(phone_decrypt.as_code(), "DB-TEST01-00")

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

    def test_format_worker_status_online_armed(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "STORE_BOT_AS_CODE": "DB-TEST01-00",
                "STORE_BOT_DECRYPT_API": "https://delvek.bot",
                "STORE_BOT_DECRYPT": "appstorectl",
            },
            clear=False,
        ):
            with mock.patch.object(
                phone_decrypt,
                "fetch_worker_status",
                return_value={
                    "ok": True,
                    "worker": {
                        "online": True,
                        "armed": True,
                        "busy": False,
                        "status": "Armed · Wi‑Fi",
                        "lastBeatAt": "2026-12-17T01:00:00.000Z",
                        "systemVersion": "16.6",
                        "version": "1.2.3",
                    },
                    "pendingCount": 0,
                    "nextJobId": None,
                },
            ):
                with mock.patch.object(
                    phone_decrypt,
                    "fetch_worker_online_summary",
                    return_value={
                        "ok": True,
                        "online": 1,
                        "armed": 1,
                        "busy": 0,
                        "idle": 1,
                    },
                ):
                    text = phone_decrypt.format_worker_status()
            self.assertIn("ONLINE · armed · idle", text)
            self.assertIn("DB-TEST01-00", text)
            self.assertIn("AppStoreCTL mode on", text)
            self.assertIn("Fleet: 1 online", text)
            self.assertIn("one license = one worker slot", text)

    def test_format_worker_status_hides_stale_connecting(self) -> None:
        with mock.patch.dict(
            os.environ,
            {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_DECRYPT": "auto"},
            clear=False,
        ):
            with mock.patch.object(
                phone_decrypt,
                "fetch_worker_status",
                return_value={
                    "ok": True,
                    "worker": {
                        "online": True,
                        "armed": True,
                        "busy": False,
                        "status": "Connecting to delvek.bot…",
                        "lastBeatAt": "2026-12-17T00:52:13.741Z",
                        "jobId": "job_stale",
                    },
                    "pendingCount": 0,
                },
            ):
                with mock.patch.object(
                    phone_decrypt, "fetch_worker_online_summary", return_value={}
                ):
                    text = phone_decrypt.format_worker_status()
        self.assertIn("ONLINE · armed · idle", text)
        self.assertNotIn("Connecting to delvek.bot", text)
        self.assertIn("Stale job id", text)
        self.assertIn("STORE_BOT_DECRYPT=appstorectl", text)

    def test_format_worker_status_requires_code(self) -> None:
        with mock.patch.dict(
            os.environ,
            {"STORE_BOT_AS_CODE": "", "AS_CODE": "", "DELVEK_BOOT_AS_CODE": ""},
            clear=False,
        ):
            text = phone_decrypt.format_worker_status()
        self.assertIn("unset", text.lower())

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
            ):
                self.assertIsNotNone(encrypted_ipa)
                self.assertTrue(Path(encrypted_ipa).is_file())
                self.assertEqual(version_id, "10")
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
            self.assertTrue(any("⏱" in (m.text or "") for m in out if m.document or m.photo))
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
