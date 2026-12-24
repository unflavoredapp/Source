#!/usr/bin/env python3
"""The dylib library lists FairDump patch files already stored on disk."""
from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
PATCH = TMP_PATH / "patch-help"
PATCH.mkdir()
os.environ["IPALORE_PATCH_HELP"] = str(PATCH)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")

import app_server  # noqa: E402


class DylibLibraryTest(unittest.TestCase):
    def test_lists_the_stored_patch_dylib(self) -> None:
        stored = PATCH / "FairDumpPatch 2.dylib"
        stored.write_bytes(b"patch-bytes")
        (PATCH / "current.json").write_text(
            '{"fileName":"FairDumpPatch 2.dylib","storedName":"FairDumpPatch 2.dylib"}',
            encoding="utf-8",
        )
        rows = app_server.dylib_library()
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["name"], "FairDumpPatch 2.dylib")
        self.assertEqual(rows[0]["size"], len(b"patch-bytes"))
        self.assertTrue(rows[0]["current"])
        self.assertEqual(app_server._dylib_library_file("FairDumpPatch 2.dylib"), stored)
        self.assertIsNone(app_server._dylib_library_file("../FairDumpPatch 2.dylib"))
        self.assertIsNone(app_server._dylib_library_file("notes.txt"))


if __name__ == "__main__":
    unittest.main()
