#!/usr/bin/env python3
"""Decrypt logs should become browseable page diagnostics."""

from __future__ import annotations

import json
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

import app_server


SAMPLE = """
app:4DGB
version:TestFlight beta
requester:no Telegram account stored
ip:203.0.113.10
DECRYPT
4DGB
slice[0] cpu=0x100000c/0x0 cryptoff=0x4000 cryptsize=0x314000 cryptid=1 cs=0x399c10+0xa9f0
slice[0] [DECRYPTED] R/cryptid2: sig=- mmap=ok mremap=0(errno 0 ok) pages=197/197 firstfail=kr0@0x0 changed=1 code-words 0->5795 entropy 8.000->6.846 (130 ms) verdict new=pass/legacy=pass
slice[0] ledger: won R/cryptid2 · pages 197/197 · 130ms · entropy 8.00->6.85 · this-slice attempted 1 · fallbacks 0 · skipped 0
binary: 4DGB · status ok
"""


class DecryptDiagnosticsTests(unittest.TestCase):
    def test_page_counts_and_offsets(self) -> None:
        parsed = app_server.parse_decrypt_diagnostics(SAMPLE)
        self.assertEqual(parsed["binaryCount"], 1)
        self.assertEqual(parsed["pagesOk"], 197)
        self.assertEqual(parsed["pagesTotal"], 197)
        slice_row = parsed["binaries"][0]["slices"][0]
        self.assertEqual(parsed["binaries"][0]["name"], "4DGB")
        self.assertEqual(slice_row["cryptoff"], 0x4000)
        self.assertEqual(slice_row["pageSize"], 16384)
        self.assertEqual(slice_row["firstFailKr"], 0)
        self.assertEqual(slice_row["cpu"], "0x100000c")
        self.assertEqual(slice_row["cryptid"], 1)
        self.assertEqual(slice_row["mode"], "R/cryptid2")
        self.assertEqual(slice_row["mmap"], "ok")
        self.assertEqual(slice_row["codeWordsAfter"], "5795")
        self.assertEqual(slice_row["attempted"], "1")
        self.assertNotIn("203.0.113.10", str(parsed))

    def test_failed_page_keeps_the_first_failure(self) -> None:
        text = SAMPLE.replace("pages=197/197 firstfail=kr0@0x0", "pages=196/197 firstfail=kr1@0x8000")
        slice_row = app_server.parse_decrypt_diagnostics(text)["binaries"][0]["slices"][0]
        self.assertEqual(slice_row["pagesOk"], 196)
        self.assertEqual(slice_row["firstFailKr"], 1)
        self.assertEqual(slice_row["firstFailOff"], 0x8000)

    def test_missing_slice_lines_are_read_from_the_ipa(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            logs = root / "logs"
            files = root / "files"
            logs.mkdir()
            files.mkdir()
            token = "abc123def4567890"
            (logs / f"{token}.txt").write_text(
                "job:job_demo\nbinary: Demo · status plain\n",
                encoding="utf-8",
            )
            ipa = files / "-100_145_Demo.ipa"
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/Demo.app/Demo", _encrypted_macho())
            cache = root / "channel_cache.json"
            cache.write_text(
                '{"items":{"k":{"logId":"%s","messageId":145,"trackName":"Demo App","displayName":"Demo.ipa","version":"1.2.3"}}}'
                % token,
                encoding="utf-8",
            )
            licenses = root / "licenses.json"
            licenses.write_text(
                json.dumps({
                    "jobs": {
                        "job_demo": {
                            "updatedAt": "2026-12-23T21:09:06.773Z",
                            "meta": {
                                "verification": "clean",
                                "verificationSummary": "summary: 1 plain, 0 encrypted, 1 Mach-O",
                            },
                            "history": [
                                {"at": "2026-12-23T21:07:56.567Z", "message": "verify: Mach-O 1, decrypted 1, encrypted remaining 0 · entropy 6.67/6.68/6.68"},
                                {"at": "2026-12-23T21:09:06.216Z", "message": "VPS fetched Demo.ipa · 12 bytes"},
                                {"at": "2026-12-23T21:09:06.773Z", "message": "uploaded · completed"},
                            ],
                        }
                    }
                }),
                encoding="utf-8",
            )
            (logs / f"{token}.txt").write_text(
                "job:job_demo\n"
                "binary: Demo · status plain\n"
                "verify: Mach-O 1, decrypted 1, encrypted remaining 0 · entropy 6.67/6.68/6.68\n",
                encoding="utf-8",
            )
            old = (
                app_server.DECRYPT_LOG_DIR,
                app_server.FILES_DIR,
                app_server.CHANNEL_CACHE_FILE,
                app_server.LICENSE_DB,
            )
            app_server.DECRYPT_LOG_DIR = logs
            app_server.FILES_DIR = files
            app_server.CHANNEL_CACHE_FILE = cache
            app_server.LICENSE_DB = licenses
            try:
                status, payload = app_server.decrypt_diagnostics(log_id=token)
            finally:
                (
                    app_server.DECRYPT_LOG_DIR,
                    app_server.FILES_DIR,
                    app_server.CHANNEL_CACHE_FILE,
                    app_server.LICENSE_DB,
                ) = old
        self.assertEqual(status, 200)
        self.assertEqual(payload["title"], "Demo App")
        self.assertEqual(payload["version"], "1.2.3")
        self.assertEqual(payload["pagesOk"], 2)
        self.assertEqual(payload["pagesTotal"], 2)
        binary = payload["binaries"][0]
        self.assertEqual(binary["name"], "Demo")
        self.assertEqual(binary["status"], "ok")
        self.assertEqual(binary["slices"][0]["cryptsize"], 0x8000)
        self.assertEqual(binary["slices"][0]["cryptid"], 0)
        self.assertEqual(payload["phoneValidation"]["status"], "clean")
        self.assertEqual(payload["phoneValidation"]["machO"], 1)
        self.assertEqual(payload["hostValidation"]["plain"], 1)
        self.assertEqual(payload["acceptance"]["status"], "usable")
        self.assertEqual(payload["timeline"][0]["label"], "Phone check")


def _encrypted_macho() -> bytes:
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 24, 0, 0)
    crypt = struct.pack("<IIIIII", 0x2C, 24, 0x4000, 0x8000, 0, 0)
    return header + crypt


if __name__ == "__main__":
    unittest.main()
