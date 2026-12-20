#!/usr/bin/env python3
"""ipadecrypt readiness + local decrypt wrapper."""

from __future__ import annotations

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import ipadecrypt_fetch, phone_decrypt  # noqa: E402
from delvek_boot.storefetch import StoreFetchError, StoreSession  # noqa: E402
from delvek_boot.tgstore import Incoming, Outgoing, SessionBook, StoreBot  # noqa: E402


def _seed_mint(root: Path, dsid: str = "12345") -> None:
    root.mkdir(parents=True, exist_ok=True)
    (root / "config.json").write_text(
        json.dumps({"apple": {"directoryServicesIdentifier": dsid, "email": "a@b.co"}}),
        encoding="utf-8",
    )
    cred = root / "credentials"
    cred.mkdir(parents=True, exist_ok=True)
    (cred / f"{dsid}.bin").write_bytes(b"\x00" * 16)


class IpaDecryptFetchTests(unittest.TestCase):
    def test_credentials_ready_matches_dsid(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            data = Path(td)
            mint = data / "ipadecrypt"
            _seed_mint(mint, "99")
            self.assertTrue(ipadecrypt_fetch.credentials_ready(data, dsid="99"))
            self.assertFalse(ipadecrypt_fetch.credentials_ready(data, dsid="88"))

    def test_decrypt_mode_appstorectl_aliases(self) -> None:
        for raw in ("appstorectl", "ctl", "jb", "jailbreak", "jbctl"):
            with mock.patch.dict(os.environ, {"STORE_BOT_DECRYPT": raw}):
                self.assertEqual(ipadecrypt_fetch.decrypt_mode(), "appstorectl", raw)
        # Ensure we did not leave a sticky STORE_BOT_DECRYPT for later tests.
        with mock.patch.dict(os.environ, {"STORE_BOT_DECRYPT": "auto"}):
            self.assertEqual(ipadecrypt_fetch.decrypt_mode(), "auto")

    def test_should_decrypt_auto_without_binary(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            data = Path(td)
            _seed_mint(data / "ipadecrypt")
            with mock.patch.dict(os.environ, {"STORE_BOT_DECRYPT": "auto"}, clear=False):
                with mock.patch.object(ipadecrypt_fetch, "available", return_value=False):
                    self.assertFalse(ipadecrypt_fetch.should_decrypt(data, dsid="12345"))

    def test_should_decrypt_forced_without_mint_raises(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            data = Path(td)
            with mock.patch.dict(os.environ, {"STORE_BOT_DECRYPT": "ipadecrypt"}, clear=False):
                with mock.patch.object(ipadecrypt_fetch, "available", return_value=True):
                    with mock.patch.object(ipadecrypt_fetch, "ipadecrypt_bin", return_value="/bin/ipadecrypt"):
                        with self.assertRaises(StoreFetchError) as ctx:
                            ipadecrypt_fetch.should_decrypt(data, dsid="1")
                        self.assertIn("bootstrap", str(ctx.exception).lower())

    def test_decrypt_local_invokes_cli(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            data = Path(td)
            _seed_mint(data / "ipadecrypt", "7")
            enc = data / "in.ipa"
            enc.write_bytes(b"PK\x03\x04" + b"e" * 64)
            out = data / "out.ipa"

            def fake_run(cmd, **kwargs):
                Path(cmd[cmd.index("-o") + 1]).write_bytes(b"PK\x03\x04" + b"d" * 128)
                return mock.Mock(returncode=0, stdout="ok", stderr="")

            with mock.patch.object(ipadecrypt_fetch, "ipadecrypt_bin", return_value="/bin/ipadecrypt"):
                with mock.patch("subprocess.run", side_effect=fake_run) as run:
                    got = ipadecrypt_fetch.decrypt_local(enc, out, data_root=data)
            self.assertEqual(got, out)
            self.assertTrue(out.is_file())
            argv = run.call_args.args[0]
            self.assertIn("--no-on-device", argv)
            self.assertIn("--root-dir", argv)
            self.assertIn(str(data / "ipadecrypt"), argv)

    def test_download_auto_decrypts_when_ready(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            book = SessionBook(root / "sessions")
            session = StoreSession(
                email="me@icloud.com",
                dsid="42",
                password_token="tok",
            )
            book.save_session(3, session)
            from delvek_boot import store_accounts

            store_accounts.AccountPool(root).upsert(
                email="me@icloud.com",
                country="US",
                session=session,
            )
            _seed_mint(root / "ipadecrypt", "42")
            out: list[Outgoing] = []

            def download(session, adam, dest, progress, chat_id=None, account_id=None, version_id="", platform=""):
                dest.write_bytes(b"PK\x03\x04" + b"e" * 64)
                return dest

            def decrypt(encrypted, dest, *, data_root, progress=None, timeout=900):
                dest.write_bytes(b"PK\x03\x04" + b"d" * 80)
                return dest

            with mock.patch.dict(
                os.environ,
                {
                    "STORE_BOT_DECRYPT": "auto",
                    "STORE_BOT_AS_CODE": "",
                    "AS_CODE": "",
                    "DELVEK_BOOT_AS_CODE": "",
                    "STORE_BOT_REQUIRE_PROXY": "0",
                },
                clear=False,
            ):
                with mock.patch.object(ipadecrypt_fetch, "should_decrypt", return_value=True):
                    with mock.patch.object(ipadecrypt_fetch, "decrypt_local", side_effect=decrypt):
                        with mock.patch.object(phone_decrypt, "available", return_value=False):
                            # Empty version history → download latest immediately (no picker).
                            with mock.patch(
                                "delvek_boot.tgstore.lookup_app_card",
                                return_value={"trackName": "Example", "versions": []},
                            ):
                                with mock.patch(
                                    "delvek_boot.tgstore.lookup_app_versions",
                                    return_value=[],
                                ):
                                    bot = StoreBot(
                                        book,
                                        out.append,
                                        download_fn=download,
                                        spawn=False,
                                        data_root=root,
                                        out_dir=root / "out",
                                    )
                                    bot.handle(Incoming(
                                        3,
                                        4,
                                        "https://apps.apple.com/us/app/example/id389801252",
                                    ))
            docs = [m for m in out if m.document]
            self.assertEqual(len(docs), 1)
            self.assertTrue(str(docs[0].document).endswith(".decrypted.ipa"))


if __name__ == "__main__":
    unittest.main()
