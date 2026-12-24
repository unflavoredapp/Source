#!/usr/bin/env python3
"""Repo import accepts only public https catalog URLs."""
from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")

import app_server  # noqa: E402


class RepoImportTest(unittest.TestCase):
    def test_rejects_non_https_and_private_hosts(self) -> None:
        with self.assertRaises(ValueError):
            app_server._public_https_url("http://example.com/repo.json")
        with self.assertRaises(ValueError):
            app_server._public_https_url("https://127.0.0.1/repo.json")
        with self.assertRaises(ValueError):
            app_server._public_https_url("https://user:pass@example.com/repo.json")


if __name__ == "__main__":
    unittest.main()
