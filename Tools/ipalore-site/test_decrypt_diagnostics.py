#!/usr/bin/env python3
"""Decrypt logs should become browseable page diagnostics."""

from __future__ import annotations

import unittest

import app_server


SAMPLE = """
app:4DGB
version:TestFlight beta
requester:no Telegram account stored
ip:203.0.113.10
DECRYPT
4DGB
slice[0] cpu=0x100000c/0x0 cryptoff=0x4000 cryptsize=0x314000 cryptid=1
slice[0] [DECRYPTED] R/cryptid2: pages=197/197 firstfail=kr0@0x0 entropy 8.000->6.846 (130 ms) verdict new=pass/legacy=pass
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
        self.assertNotIn("203.0.113.10", str(parsed))

    def test_failed_page_keeps_the_first_failure(self) -> None:
        text = SAMPLE.replace("pages=197/197 firstfail=kr0@0x0", "pages=196/197 firstfail=kr1@0x8000")
        slice_row = app_server.parse_decrypt_diagnostics(text)["binaries"][0]["slices"][0]
        self.assertEqual(slice_row["pagesOk"], 196)
        self.assertEqual(slice_row["firstFailKr"], 1)
        self.assertEqual(slice_row["firstFailOff"], 0x8000)


if __name__ == "__main__":
    unittest.main()
