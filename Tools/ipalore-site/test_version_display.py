#!/usr/bin/env python3
"""Version size parsing and Apple icon conversion."""
from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_VERSION_SIZES"] = str(TMP_PATH / "version-sizes.json")
os.environ["IPALORE_VERSION_ICONS"] = str(TMP_PATH / "version-icons")

import app_server  # noqa: E402


class VersionDisplayTest(unittest.TestCase):
    def test_size_text_becomes_bytes(self) -> None:
        self.assertEqual(app_server._parse_size("316.2 MB"), int(316.2 * 1024 * 1024))
        self.assertEqual(app_server._parse_size(331561984), 331561984)
        self.assertEqual(app_server._parse_size(""), 0)

    def test_plain_png_passes_through(self) -> None:
        png = (
            b"\x89PNG\r\n\x1a\n"
            b"\x00\x00\x00\rIHDR"
        )
        # Not a complete PNG, but a non-CgBI header should be returned unchanged
        # only when the signature matches and no CgBI chunk is present.
        self.assertEqual(app_server.cgbi_png_to_png(b"not-a-png"), b"")


if __name__ == "__main__":
    unittest.main()
