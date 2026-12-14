#!/usr/bin/env python3
"""Unit tests for ipatool JSON parsing / 2FA detection (no live Apple calls)."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import ipatool_fetch  # noqa: E402
from delvek_boot.storefetch import StoreFetchError  # noqa: E402


class IpatoolFetchTests(unittest.TestCase):
    def test_needs_2fa_message(self) -> None:
        blob = json.dumps({
            "level": "info",
            "message": "2FA code is required; run the command again and supply a code using the `--auth-code` flag",
        })
        rows = ipatool_fetch._json_lines(blob)
        self.assertTrue(ipatool_fetch._needs_2fa(blob, rows))

    def test_success_account(self) -> None:
        blob = "\n".join([
            json.dumps({"level": "info", "message": "preparing authentication"}),
            json.dumps({"name": "Test User", "email": "a@b.co", "success": True}),
        ])
        rows = ipatool_fetch._json_lines(blob)
        acc = ipatool_fetch._success_account(rows)
        self.assertIsNotNone(acc)
        assert acc is not None
        self.assertEqual(acc["email"], "a@b.co")

    def test_login_prompts_for_2fa_then_succeeds(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            calls: list[list[str]] = []

            def fake_run(args, *, root, chat_id=None, account_id=None, proxy=None, timeout=600):
                calls.append(list(args))
                self.assertEqual(account_id, "ada-icloud-com")
                if "--auth-code" not in args:
                    blob = json.dumps({
                        "level": "info",
                        "message": "2FA code is required; run the command again "
                        "and supply a code using the `--auth-code` flag",
                    })
                    return 0, blob
                blob = json.dumps({
                    "name": "Ada",
                    "email": "ada@icloud.com",
                    "success": True,
                })
                return 0, blob

            with mock.patch.object(ipatool_fetch, "ipatool_bin", return_value="/bin/ipatool"), \
                 mock.patch.object(ipatool_fetch, "_run", side_effect=fake_run):
                session = ipatool_fetch.login(
                    "ada@icloud.com",
                    "secret",
                    root=root,
                    chat_id=42,
                    otp_prompt=lambda: "123456",
                )
            self.assertEqual(session.email, "ada@icloud.com")
            self.assertEqual(session.password_token, ipatool_fetch.IPATOOL_SESSION_TOKEN)
            self.assertTrue(ipatool_fetch.is_ipatool_session(session))
            self.assertEqual(len(calls), 2)
            self.assertIn("--auth-code", calls[1])
            self.assertIn("123456", calls[1])

    def test_login_failure_surfaces_apple_error(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            def fake_run(args, *, root, chat_id=None, account_id=None, proxy=None, timeout=600):
                return 1, json.dumps({
                    "level": "error",
                    "error": "Your account is disabled.",
                    "success": False,
                })

            with mock.patch.object(ipatool_fetch, "ipatool_bin", return_value="/bin/ipatool"), \
                 mock.patch.object(ipatool_fetch, "_run", side_effect=fake_run):
                with self.assertRaises(StoreFetchError) as ctx:
                    ipatool_fetch.login(
                        "x@y.co",
                        "pw",
                        root=Path(td),
                        chat_id=1,
                    )
            self.assertIn("disabled", str(ctx.exception).lower())

    def test_read_saved_account_storefront_fr(self) -> None:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
        from cryptography.hazmat.primitives import hashes
        from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC
        from cryptography.hazmat.primitives.keywrap import aes_key_wrap
        import base64
        import os

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            passphrase = "unit-test-pass"
            (root / "ipatool-keychain.pass").write_text(passphrase + "\n", encoding="utf-8")
            account = {
                "email": "fr@example.com",
                "passwordToken": "tok",
                "directoryServicesIdentifier": "99",
                "name": "France User",
                "storeFront": "143442-2,34",
                "password": "SECRET-DO-NOT-LEAK",
                "pod": "24",
            }
            inner = base64.b64encode(json.dumps(account).encode()).decode()
            outer = json.dumps({
                "Key": "account",
                "Data": inner,
                "Label": "ipatool-auth.service",
            }).encode()
            header = {
                "alg": "PBES2-HS256+A128KW",
                "enc": "A256GCM",
                "p2c": 1000,
                "p2s": base64.urlsafe_b64encode(os.urandom(16)).decode().rstrip("="),
            }
            protected = base64.urlsafe_b64encode(
                json.dumps(header, separators=(",", ":")).encode()
            ).decode().rstrip("=")
            salt = b"PBES2-HS256+A128KW\x00" + base64.urlsafe_b64decode(
                header["p2s"] + "=" * ((4 - len(header["p2s"]) % 4) % 4)
            )
            kek = PBKDF2HMAC(
                algorithm=hashes.SHA256(), length=16, salt=salt, iterations=1000
            ).derive(passphrase.encode())
            cek = os.urandom(32)
            enc_key = base64.urlsafe_b64encode(aes_key_wrap(kek, cek)).decode().rstrip("=")
            iv = os.urandom(12)
            ct = AESGCM(cek).encrypt(iv, outer, protected.encode("ascii"))
            ciphertext, tag = ct[:-16], ct[-16:]
            token = ".".join([
                protected,
                enc_key,
                base64.urlsafe_b64encode(iv).decode().rstrip("="),
                base64.urlsafe_b64encode(ciphertext).decode().rstrip("="),
                base64.urlsafe_b64encode(tag).decode().rstrip("="),
            ])
            dest = root / "ipatool-state" / "account-fr-example-com" / "ipatool"
            dest.mkdir(parents=True)
            (dest / "account").write_text(token + "\n", encoding="utf-8")

            saved = ipatool_fetch.read_saved_account(
                root, account_id="fr-example-com"
            )
            self.assertEqual(saved.get("storeFront"), "143442-2,34")
            self.assertEqual(saved.get("email"), "fr@example.com")
            self.assertNotIn("password", saved)


if __name__ == "__main__":
    unittest.main()
