#!/usr/bin/env python3
"""Decrypt logs should become browseable page diagnostics."""

from __future__ import annotations

import unittest

import app_server


SAMPLE = """
job:job_4dgbtest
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
VERIFY
verify: Mach-O 1, decrypted 1, encrypted remaining 0 · entropy 6.85
PACK
DONE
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
        phone = parsed["phoneValidation"]
        self.assertEqual(phone["status"], "clean")
        self.assertEqual(phone["encryptedRemaining"], 0)
        self.assertEqual(phone["machO"], 1)
        self.assertEqual(phone["raw"], "verify: Mach-O 1, decrypted 1, encrypted remaining 0 · entropy 6.85")

    def test_failed_page_keeps_the_first_failure(self) -> None:
        text = SAMPLE.replace("pages=197/197 firstfail=kr0@0x0", "pages=196/197 firstfail=kr1@0x8000")
        slice_row = app_server.parse_decrypt_diagnostics(text)["binaries"][0]["slices"][0]
        self.assertEqual(slice_row["pagesOk"], 196)
        self.assertEqual(slice_row["firstFailKr"], 1)
        self.assertEqual(slice_row["firstFailOff"], 0x8000)

    def test_phone_verify_failure_is_not_a_slice_total(self) -> None:
        text = SAMPLE.replace(
            "verify: Mach-O 1, decrypted 1, encrypted remaining 0 · entropy 6.85",
            "verify: Mach-O 1, decrypted 0, encrypted remaining 1 · entropy 8.00\nverify failed: 4DGB still encrypted",
        )
        phone = app_server.parse_decrypt_diagnostics(text)["phoneValidation"]
        self.assertEqual(phone["status"], "failed")
        self.assertEqual(phone["encryptedRemaining"], 1)
        self.assertEqual(phone["failures"], ["4DGB still encrypted"])

    def test_host_check_decides_usability(self) -> None:
        phone = {"status": "clean"}
        host = {"status": "clean"}
        accepted = app_server.package_acceptance(phone, host)
        self.assertTrue(accepted["usable"])
        self.assertEqual(accepted["status"], "usable")
        missing = app_server.package_acceptance(phone, {"status": "not recorded"})
        self.assertFalse(missing["usable"])
        self.assertEqual(missing["status"], "not established")
        failed = app_server.package_acceptance(phone, {"status": "failed"})
        self.assertEqual(failed["status"], "not usable")

    def test_host_summary_ignores_phone_status_text(self) -> None:
        import json
        import tempfile
        from pathlib import Path

        with tempfile.TemporaryDirectory() as folder:
            db = Path(folder) / "licenses.json"
            db.write_text(json.dumps({
                "jobs": {
                    "job_4dgbtest": {
                        "status": "completed",
                        "meta": {
                            "artifactReady": True,
                            "verification": "clean",
                            "verificationSummary": "summary: 1 plain, 0 encrypted, 1 Mach-O",
                        },
                        "history": [
                            {"at": "2026-12-23T01:36:56.501Z", "message": "verify: Mach-O 1, decrypted 1, encrypted remaining 0 · entropy 6.85"},
                            {"at": "2026-12-23T01:36:56.830Z", "message": "VPS fetching 4DGB.ipa from the phone"},
                            {"at": "2026-12-23T01:37:00.114Z", "message": "VPS fetched 4DGB.ipa · 10834142 bytes"},
                            {"at": "2026-12-23T01:37:00.206Z", "message": "uploaded · completed"},
                            {"at": "2026-12-23T01:37:00.250Z", "message": "VPS pull 3.5s"},
                        ],
                    },
                    "job_phoneonly": {
                        "meta": {
                            "verification": "clean",
                            "verificationSummary": "Phone verify passed",
                        }
                    },
                }
            }), encoding="utf-8")
            previous = app_server.LICENSE_DB
            app_server.LICENSE_DB = db
            try:
                host = app_server.host_ipa_validation("job_4dgbtest")
                phone_only = app_server.host_ipa_validation("job_phoneonly")
                phone_at = app_server._phone_checked_at(app_server._job_for_validation("job_4dgbtest"))
                timeline = app_server.validation_timeline("job_4dgbtest")
            finally:
                app_server.LICENSE_DB = previous
        self.assertEqual(host["status"], "clean")
        self.assertEqual(host["encrypted"], 0)
        self.assertEqual(host["raw"], "summary: 1 plain, 0 encrypted, 1 Mach-O")
        self.assertEqual(host["checkedAt"], "2026-12-23T01:37:00.114Z")
        self.assertEqual(phone_at, "2026-12-23T01:36:56.501Z")
        self.assertEqual([stage["at"] for stage in timeline], [
            "2026-12-23T01:36:56.501Z",
            "2026-12-23T01:37:00.114Z",
            "2026-12-23T01:37:00.114Z",
            "2026-12-23T01:37:00.206Z",
        ])
        self.assertFalse(phone_only["recorded"])
        self.assertEqual(phone_only["status"], "not recorded")


if __name__ == "__main__":
    unittest.main()
