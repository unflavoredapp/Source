#!/usr/bin/env python3
"""Decrypted library lists completed web decrypts that still have an IPA."""
from __future__ import annotations

import json
import os
import tempfile
import unittest
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
LICENSES = TMP_PATH / "licenses.json"
ARTIFACTS = TMP_PATH / "artifacts"
ARTIFACTS.mkdir()
(ARTIFACTS / "job_ready1.ipa").write_bytes(b"PK" + b"\0" * 80)
LICENSES.write_text(json.dumps({
    "jobs": {
        "job_ready1": {
            "id": "job_ready1",
            "type": "decrypt",
            "status": "completed",
            "updatedAt": "2026-12-20T01:24:36Z",
            "meta": {
                "trackName": "YouTube",
                "versionString": "21.50.4",
                "fileName": "uNYouTube21.50.4.ipa",
                "artworkUrl": "https://example.com/icon.png",
                "bundleId": "com.google.ios.youtube",
            },
        },
        "job_failed": {
            "id": "job_failed",
            "type": "decrypt",
            "status": "failed",
            "meta": {"trackName": "Nope"},
        },
        "job_missing": {
            "id": "job_missing",
            "type": "decrypt",
            "status": "completed",
            "meta": {"trackName": "Missing"},
        },
    }
}))

os.environ["IPALORE_LICENSE_DB"] = str(LICENSES)
os.environ["IPALORE_ARTIFACTS"] = str(ARTIFACTS)

import app_server  # noqa: E402


class LibraryAppsTest(unittest.TestCase):
    def test_completed_web_decrypt_is_listed(self) -> None:
        apps = app_server.web_decrypt_apps()
        self.assertEqual(len(apps), 1)
        row = apps[0]
        self.assertEqual(row["title"], "YouTube")
        self.assertEqual(row["version"], "21.50.4")
        self.assertEqual(row["file"], "/v1/web/decrypt/job_ready1/download")
        self.assertEqual(row["source"], "web")
        self.assertGreater(row["date"], 0)
        self.assertTrue(app_server._request_ready({"jobId": "job_ready1"}, app_server._decrypt_jobs()))
        self.assertFalse(app_server._request_ready({"jobId": "job_failed"}, app_server._decrypt_jobs()))
        self.assertFalse(app_server._request_ready({"jobId": "job_missing"}, app_server._decrypt_jobs()))
        jobs = app_server._decrypt_jobs()
        self.assertFalse(app_server._request_can_retry({
            "jobId": "job_ready1",
            "versionId": "1",
            "query": "YouTube",
        }, jobs))
        self.assertTrue(app_server._request_can_retry({
            "jobId": "job_failed",
            "versionString": "1.0",
            "query": "YouTube",
        }, jobs))
        self.assertTrue(app_server._request_can_retry({
            "jobId": "job_gone",
            "versionId": "9",
            "adamId": "544007664",
        }, jobs))

    def test_channel_filename_becomes_a_clean_title(self) -> None:
        self.assertEqual(
            app_server._display_title("TestFlight_v3.4.4-[ipaLore]", "TestFlight_v3.4.4-[ipaLore].ipa"),
            "TestFlight",
        )
        self.assertEqual(app_server._version_from_name("TestFlight_v3.4.4-[ipaLore].ipa"), "3.4.4")
        self.assertEqual(
            app_server._display_title("YouTube", "YouTube21.50.4[iFetch_Bot].ipa"),
            "YouTube",
        )
        self.assertNotIn("ipaLore", app_server._display_title("", "uNYouTube[ipaLore].ipa"))
        self.assertNotIn("uN", app_server._display_title("", "uNYouTube[ipaLore].ipa"))
        self.assertEqual(
            app_server._display_title(
                "com.apple.TestFlight 4.4.1-decrypted",
                "com.apple.TestFlight_4.4.1-decrypted.ipa",
            ),
            "TestFlight",
        )

    def test_store_record_keeps_genre_rating_and_screenshots(self) -> None:
        record = app_server._store_record({
            "trackId": 544007664,
            "bundleId": "com.google.ios.youtube",
            "artistName": "Google",
            "primaryGenreName": "Photo & Video",
            "averageUserRating": 4.7,
            "userRatingCount": 50326146,
            "minimumOsVersion": "16.0",
            "fileSizeBytes": "410000000",
            "artworkUrl512": "https://example.com/icon.png",
            "trackViewUrl": "https://apps.apple.com/us/app/youtube/id544007664",
            "screenshotUrls": ["https://example.com/shot.png", "http://example.com/nope.png"],
        })
        self.assertEqual(record["genre"], "Photo & Video")
        self.assertEqual(record["seller"], "Google")
        self.assertEqual(record["trackId"], 544007664)
        self.assertEqual(record["ratingCount"], 50326146)
        self.assertEqual(record["screenshots"], ["https://example.com/shot.png"])
        self.assertEqual(record["minOs"], "16.0")


if __name__ == "__main__":
    unittest.main()
