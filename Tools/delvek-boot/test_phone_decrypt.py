#!/usr/bin/env python3
"""Phone-worker decrypt queue for the Telegram store bot."""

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
from delvek_boot.storefetch import StoreFetchError  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


class PhoneDecryptTests(unittest.TestCase):
    def test_available_reads_env(self) -> None:
        with mock.patch.dict(os.environ, {"STORE_BOT_AS_CODE": "DB-TEST01-00"}, clear=False):
            self.assertTrue(phone_decrypt.available())
            self.assertEqual(phone_decrypt.as_code(), "DB-TEST01-00")

    def test_decrypt_queues_polls_downloads(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            dest = Path(td) / "out.ipa"
            progress: list[str] = []

            def fake_versions(adam):
                return {"versions": [{"versionId": "999", "versionString": "1.2.3"}]}

            def fake_web_decrypt(**kwargs):
                self.assertEqual(kwargs["adam_id"], "389801252")
                self.assertEqual(kwargs["version_id"], "999")
                return {"job": {"id": "job_abc"}}

            def fake_poll(job_id, **kwargs):
                self.assertEqual(job_id, "job_abc")
                return {"job": {"id": job_id, "status": "completed"}}

            def fake_download(job_id, path):
                Path(path).write_bytes(b"PK\x03\x04" + b"d" * 80)
                return Path(path)

            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_AS_CODE": "DB-TEST01-00",
                    "STORE_BOT_DECRYPT_API": "https://delvek.bot",
                },
                clear=False,
            ):
                with mock.patch("delvek_boot.api.store_versions", side_effect=fake_versions):
                    with mock.patch("delvek_boot.api.web_decrypt", side_effect=fake_web_decrypt):
                        with mock.patch("delvek_boot.api.poll_decrypt", side_effect=fake_poll):
                            with mock.patch(
                                "delvek_boot.api.download_decrypt_artifact",
                                side_effect=fake_download,
                            ):
                                got = phone_decrypt.decrypt(
                                    "389801252",
                                    dest,
                                    progress=progress.append,
                                )
            self.assertEqual(got, dest)
            self.assertTrue(dest.is_file())
            self.assertTrue(any("phone worker" in line.lower() for line in progress))

    def test_bot_uses_phone_without_login(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            out: list[Outgoing] = []

            def decrypt(adam, dest, *, progress=None, track_name=None, timeout_s=1800.0):
                dest.write_bytes(b"PK\x03\x04" + b"d" * 90)
                if progress:
                    progress("queued")
                return dest

            with mock.patch.dict(
                os.environ,
                {"STORE_BOT_AS_CODE": "DB-TEST01-00", "STORE_BOT_DECRYPT": "phone"},
                clear=False,
            ):
                with mock.patch.object(phone_decrypt, "available", return_value=True):
                    with mock.patch.object(phone_decrypt, "decrypt", side_effect=decrypt):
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
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(str(docs[0].document).endswith(".decrypted.ipa"))

    def test_missing_code_raises(self) -> None:
        with mock.patch.dict(os.environ, {"STORE_BOT_AS_CODE": "", "AS_CODE": "", "DELVEK_BOOT_AS_CODE": ""}, clear=False):
            with tempfile.TemporaryDirectory() as td:
                with self.assertRaises(StoreFetchError):
                    phone_decrypt.decrypt("1", Path(td) / "x.ipa")


if __name__ == "__main__":
    unittest.main()
