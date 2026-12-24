#!/usr/bin/env python3
"""Decrypted library lists completed web decrypts that still have an IPA."""
from __future__ import annotations

import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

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
            app_server._display_title("TestFlight_v3.4.4-[FairDump]", "TestFlight_v3.4.4-[FairDump].ipa"),
            "TestFlight",
        )
        self.assertEqual(app_server._version_from_name("TestFlight_v3.4.4-[FairDump].ipa"), "3.4.4")
        self.assertEqual(
            app_server._display_title("YouTube", "YouTube21.50.4[FairDumpBot].ipa"),
            "YouTube",
        )
        self.assertNotIn("FairDump", app_server._display_title("", "uNYouTube[FairDump].ipa"))
        self.assertNotIn("uN", app_server._display_title("", "uNYouTube[FairDump].ipa"))
        self.assertEqual(
            app_server._display_title(
                "com.apple.TestFlight 4.4.1-decrypted",
                "com.apple.TestFlight_4.4.1-decrypted.ipa",
            ),
            "TestFlight",
        )
        self.assertEqual(
            app_server._display_title(
                "CoreView_for_IP_Cameras_(tvOS)_TestFlight beta",
                "CoreView_for_IP_Cameras_(tvOS)_TestFlight beta.ipa",
            ),
            "CoreView for IP Cameras (tvOS)",
        )
        self.assertEqual(
            app_server._display_title(
                "Bundle ID: com.textmeinc.textme2",
                "Text_Me_-_Phone_Call_Texting_v3.58.0-[FairDumpBot].ipa",
            ),
            "Text Me - Phone Call Texting",
        )

    def test_testflight_beta_row_uses_the_ipa_bundle(self) -> None:
        info = {"bundleId": "com.acgao.CoreView", "version": "2026.12.14", "platform": "appletv"}
        with mock.patch.object(app_server, "_library_ipa_info", return_value=info):
            row = app_server._prepare_library_row({
                "title": "CoreView_for_IP_Cameras_(tvOS)_TestFlight beta",
                "name": "CoreView_for_IP_Cameras_(tvOS)_TestFlight beta.ipa",
                "bundleId": "com.apple.TestFlight",
                "trackId": 899247664,
                "file": "/files/coreview-beta.ipa",
            })
        self.assertEqual(row["bundleId"], "com.acgao.CoreView")
        self.assertEqual(row["version"], "TestFlight beta")
        self.assertEqual(row["title"], "CoreView for IP Cameras (tvOS)")
        self.assertEqual(int(row.get("trackId") or 0), 0)
        self.assertEqual(row["platform"], "appletv")

    def test_filename_version_yields_to_the_ipa_version(self) -> None:
        info = {"bundleId": "com.acgao.CoreView", "version": "2026.12.14", "platform": "appletv"}
        with mock.patch.object(app_server, "_library_ipa_info", return_value=info):
            row = app_server._prepare_library_row({
                "title": "CoreView_for_IP_Cameras_(tvOS)_2026.11.01",
                "name": "CoreView_for_IP_Cameras_(tvOS)_2026.11.01.ipa",
                "file": "/files/coreview-mislabeled.ipa",
            })
        self.assertEqual(row["version"], "2026.12.14")
        self.assertEqual(row["title"], "CoreView for IP Cameras (tvOS)")

    def test_decrypted_versions_attach_a_testflight_beta(self) -> None:
        channel = [{
            "id": "-100_118",
            "title": "CoreView_for_IP_Cameras_(tvOS)_TestFlight beta",
            "name": "CoreView_for_IP_Cameras_(tvOS)_TestFlight beta.ipa",
            "file": "/files/coreview-beta.ipa",
            "size": 48026840,
        }, {
            "id": "-100_119",
            "title": "CoreView_for_IP_Cameras_(tvOS)_2026.11.01",
            "name": "CoreView_for_IP_Cameras_(tvOS)_2026.11.01.ipa",
            "file": "/files/coreview-mislabeled.ipa",
            "size": 48026837,
        }]
        info = {"bundleId": "com.acgao.CoreView", "version": "2026.12.14", "platform": "appletv"}
        app = {
            "title": "CoreView for IP Cameras (tvOS)",
            "name": "CoreView for IP Cameras (tvOS)",
            "bundleId": "com.acgao.CoreView",
            "platform": "appletv",
        }
        with mock.patch.object(app_server, "load_apps", return_value=channel), mock.patch.object(
            app_server, "web_decrypt_apps", return_value=[]
        ), mock.patch.object(app_server, "_library_ipa_info", return_value=info):
            found = app_server._decrypted_versions(app, "appletv")
        self.assertEqual(found["TestFlight beta"]["file"], "/files/coreview-beta.ipa")
        self.assertNotIn("2026.11.01", found)
        self.assertEqual(found["2026.12.14"]["file"], "/files/coreview-mislabeled.ipa")

    def test_channel_upload_without_a_beta_name_still_lists_the_testflight_job(self) -> None:
        info = {"bundleId": "com.zerodivide.iris", "version": "1.0.0", "platform": "iphone"}
        with mock.patch.object(app_server, "_library_ipa_info", return_value=info), mock.patch.object(
            app_server, "_testflight_job_matches", return_value=True
        ):
            row = app_server._prepare_library_row({
                "title": "Iris_for_YouTube-[FairDumpBot]",
                "name": "Iris_for_YouTube-[FairDumpBot].ipa",
                "size": 165992421,
                "file": "/files/iris.ipa",
            })
        self.assertEqual(row["bundleId"], "com.zerodivide.iris")
        self.assertEqual(row["version"], "TestFlight beta")
        self.assertEqual(row["platform"], "iphone")
        self.assertTrue(row["testflight"])
        self.assertEqual(app_server._library_platform(row), "iphone")

    def test_testflight_row_uses_the_invite_link(self) -> None:
        licenses = {
            "jobs": {
                "job_irisbeta": {
                    "id": "job_irisbeta",
                    "status": "completed",
                    "meta": {
                        "decryptVia": "testflight",
                        "fileSize": 92,
                        "testflightInvite": "https://testflight.apple.com/join/CY6uMBDF",
                    },
                }
            }
        }
        artifact = ARTIFACTS / "job_irisbeta.ipa"
        artifact.write_bytes(b"PK" + b"\0" * 90)
        previous = app_server.LICENSE_DB
        previous_text = LICENSES.read_text()
        app_server.LICENSE_DB = LICENSES
        LICENSES.write_text(json.dumps(licenses))
        try:
            invite = app_server._testflight_invite_for_row({
                "bundleId": "com.zerodivide.iris",
                "size": artifact.stat().st_size,
                "testflight": True,
            })
        finally:
            app_server.LICENSE_DB = previous
            LICENSES.write_text(previous_text)
        self.assertEqual(invite, "https://testflight.apple.com/join/CY6uMBDF")

    def test_missing_store_lookup_is_not_repeated(self) -> None:
        cache = {}
        row = {"title": "Iris for YouTube", "bundleId": "com.zerodivide.iris", "trackId": 0}
        with mock.patch.object(app_server, "_itunes_result", return_value={}) as lookup:
            self.assertEqual(app_server._store_for(row, cache), {})
            self.assertEqual(app_server._store_for(row, cache), {})
        self.assertEqual(lookup.call_count, 1)
        self.assertTrue(cache["com.zerodivide.iris"]["miss"])

    def test_title_search_skips_apple_testflight_for_a_beta(self) -> None:
        payload = {
            "results": [
                {"trackId": 899247664, "trackName": "TestFlight", "bundleId": "com.apple.TestFlight"},
                {"trackId": 6767356494, "trackName": "CoreView for IP Cameras", "bundleId": "com.acgao.CoreView"},
            ]
        }

        class Resp:
            def read(self):
                return json.dumps(payload).encode()

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        with mock.patch.object(app_server.urllib.request, "urlopen", return_value=Resp()):
            hit = app_server._itunes_result("", "CoreView for IP Cameras (tvOS) TestFlight beta")
        self.assertEqual(hit.get("bundleId"), "com.acgao.CoreView")

    def test_library_bridges_title_only_channel_to_store_id(self) -> None:
        original_licenses = LICENSES.read_text()
        LICENSES.write_text(json.dumps({
            "jobs": {
                "job_ready1": {
                    "id": "job_ready1",
                    "type": "decrypt",
                    "status": "completed",
                    "updatedAt": "2026-12-20T01:24:36Z",
                    "meta": {
                        "trackName": "LocalDevVPN",
                        "versionString": "1.3.0",
                        "fileName": "LocalDevVPN.ipa",
                        "artworkUrl": "https://example.com/vpn.png",
                        "adamId": "6755608044",
                    },
                },
            }
        }))
        channel = [{
            "id": "channel_vpn",
            "title": "LocalDevVPN",
            "name": "LocalDevVPN_v1.3.0-[FairDumpBot].ipa",
            "version": "1.3.0",
            "date": 300,
            "file": "/files/channel-vpn.ipa",
            "icon": "",
            "size": 100,
        }]
        original_load = app_server.load_apps
        original_apply = app_server._apply_store
        app_server.load_apps = lambda: channel
        app_server._apply_store = lambda row, cache: None
        try:
            rows = app_server.library_apps()
        finally:
            app_server.load_apps = original_load
            app_server._apply_store = original_apply
            LICENSES.write_text(original_licenses)
        matching = [row for row in rows if "localdevvpn" in str(row.get("title") or "").lower()]
        self.assertEqual(len(matching), 1)
        self.assertEqual(int(matching[0].get("trackId") or 0), 6755608044)

    def test_library_keeps_ios_and_tvos_separate(self) -> None:
        original_licenses = LICENSES.read_text()
        LICENSES.write_text(json.dumps({"jobs": {}}))
        channel = [
            {
                "id": "ios_yt",
                "title": "YouTube",
                "name": "YouTube_v21.50.4-[FairDumpBot].ipa",
                "version": "21.50.4",
                "bundleId": "com.google.ios.youtube",
                "trackId": 544007664,
                "date": 200,
                "file": "/files/yt-ios.ipa",
                "icon": "https://example.com/yt.png",
                "size": 100,
            },
            {
                "id": "tv_yt",
                "title": "YouTube",
                "name": "YouTube_(tvOS)_4.51.08.ipa",
                "version": "4.51.08",
                "bundleId": "com.google.ios.youtube",
                "trackId": 544007664,
                "date": 190,
                "file": "/files/yt-tv.ipa",
                "icon": "https://example.com/yt.png",
                "size": 100,
            },
        ]
        original_load = app_server.load_apps
        original_apply = app_server._apply_store
        app_server.load_apps = lambda: channel
        app_server._apply_store = lambda row, cache: None
        try:
            rows = app_server.library_apps()
        finally:
            app_server.load_apps = original_load
            app_server._apply_store = original_apply
            LICENSES.write_text(original_licenses)
        youtube = [row for row in rows if str(row.get("trackId") or "") == "544007664" or "youtube" in str(row.get("title") or "").lower()]
        platforms = sorted(str(row.get("platform") or "") for row in youtube)
        self.assertEqual(len(youtube), 2)
        self.assertEqual(platforms, ["appletv", "iphone"])

    def test_dedupe_key_prefers_store_and_bundle_identity(self) -> None:
        self.assertEqual(
            app_server._dedupe_key({"trackId": 6780954353, "bundleId": "com.nanny-network.ios", "title": "A"}),
            "id:6780954353|iphone",
        )
        self.assertEqual(
            app_server._dedupe_key({"adamId": "6781202026", "title": "tipme: Collect Tips", "version": "1.0.68"}),
            "id:6781202026|iphone",
        )
        self.assertEqual(
            app_server._dedupe_key({"bundleId": "com.tipme-app", "title": "tipme Collect Tips", "version": "1.0.68"}),
            "bundle:com.tipme-app|iphone",
        )
        self.assertEqual(
            app_server._dedupe_key({"title": "Solo App", "name": "Solo_1.2.3.ipa", "version": "1.2.3"}),
            "title:solo app|1.2.3|iphone",
        )
        self.assertEqual(
            app_server._dedupe_key({
                "trackId": 544007664,
                "title": "YouTube",
                "name": "YouTube_(tvOS)_4.51.08.ipa",
                "platform": "appletv",
            }),
            "id:544007664|appletv",
        )

    def test_library_collapses_channel_and_web_same_bundle(self) -> None:
        original_licenses = LICENSES.read_text()
        LICENSES.write_text(json.dumps({
            "jobs": {
                "job_ready1": {
                    "id": "job_ready1",
                    "type": "decrypt",
                    "status": "completed",
                    "updatedAt": "2026-12-20T01:24:36Z",
                    "meta": {
                        "trackName": "Nanny Network: Child Care Jobs",
                        "versionString": "1.0.15",
                        "fileName": "Nanny.ipa",
                        "artworkUrl": "https://example.com/icon.png",
                        "bundleId": "com.nanny-network.ios",
                        "adamId": "6780954353",
                    },
                },
            }
        }))
        # Channel ingest often stores only a caption filename — no store ids yet.
        channel = [{
            "id": "channel_1",
            "title": "Nanny_Network_Child_Care_Jobs_v1.0.15-[FairDumpBot]",
            "name": "Nanny_Network_Child_Care_Jobs_v1.0.15-[FairDumpBot].ipa",
            "date": 200,
            "file": "/files/channel.ipa",
            "icon": "",
            "size": 100,
        }]

        def fake_apply(row, cache):
            title = str(row.get("title") or "").lower()
            if "nanny" in title or str(row.get("adamId") or row.get("trackId") or "") == "6780954353":
                row["bundleId"] = "com.nanny-network.ios"
                row["trackId"] = 6780954353
                if not row.get("icon"):
                    row["icon"] = "https://example.com/icon.png"

        original_load = app_server.load_apps
        original_apply = app_server._apply_store
        app_server.load_apps = lambda: channel
        app_server._apply_store = fake_apply
        try:
            rows = app_server.library_apps()
        finally:
            app_server.load_apps = original_load
            app_server._apply_store = original_apply
            LICENSES.write_text(original_licenses)
        matching = [
            row for row in rows
            if str(row.get("bundleId") or "") == "com.nanny-network.ios"
            or int(row.get("trackId") or 0) == 6780954353
        ]
        self.assertEqual(len(matching), 1)
        self.assertEqual(int(matching[0].get("trackId") or 0), 6780954353)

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
