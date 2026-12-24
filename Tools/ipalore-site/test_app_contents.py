#!/usr/bin/env python3
"""App contents lists file names inside a stored IPA."""
from __future__ import annotations

import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")

import app_server  # noqa: E402


class AppContentsTest(unittest.TestCase):
    def test_lists_files_inside_a_stored_ipa(self) -> None:
        ipa = TMP_PATH / "Sample.ipa"
        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/Sample.app/Info.plist", b"plist")
            archive.writestr("Payload/Sample.app/Frameworks/Sample.dylib", b"dylib")
            archive.writestr("Payload/Sample.app/", b"")
        app = {
            "id": "sample",
            "title": "Sample",
            "version": "1.0",
            "file": "/files/Sample.ipa",
        }
        with mock.patch.object(app_server, "_library_row", return_value=app), mock.patch.object(
            app_server, "_ipa_path_for_file", return_value=ipa
        ):
            status, payload = app_server.app_contents("sample")
        self.assertEqual(status, 200)
        paths = [row["path"] for row in payload["files"]]
        self.assertEqual(paths, [
            "Payload/Sample.app/Frameworks/Sample.dylib",
            "Payload/Sample.app/Info.plist",
        ])
        self.assertEqual(payload["count"], 2)
        self.assertFalse(payload["truncated"])

    def test_missing_app_returns_not_found(self) -> None:
        with mock.patch.object(app_server, "_library_row", return_value={}):
            status, payload = app_server.app_contents("missing")
        self.assertEqual(status, 404)
        self.assertIn("library", payload["error"])


if __name__ == "__main__":
    unittest.main()
