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

            def fake_run(args, *, root, chat_id=None, account_id=None, timeout=600):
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
            def fake_run(args, *, root, chat_id=None, account_id=None, timeout=600):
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


if __name__ == "__main__":
    unittest.main()
