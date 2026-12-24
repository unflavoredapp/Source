#!/usr/bin/env python3
"""Decrypt logs should become browseable page diagnostics."""

from __future__ import annotations

import unittest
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

    def test_page_marks_before_and_after_changes(self) -> None:
        script = Path(__file__).with_name("store.js").read_text(encoding="utf-8")
        css = Path(__file__).with_name("store.css").read_text(encoding="utf-8")
        self.assertIn("diag-before", script)
        self.assertIn("diag-after", script)
        self.assertIn("diag-changes", script)
        self.assertIn(".diag-before", css)
        self.assertIn(".diag-after", css)
        self.assertIn("grid-template-columns: minmax(0, 1fr)", css)


if __name__ == "__main__":
    unittest.main()
