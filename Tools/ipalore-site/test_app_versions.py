#!/usr/bin/env python3
"""App pages list store versions and gate decrypts by quota."""
from __future__ import annotations

import os
import tempfile
import unittest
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


APP = {
    "id": "job_audio",
    "title": "Audiomack",
    "name": "Audiomack.ipa",
    "version": "8.4.0",
    "bundleId": "com.audiomack.iphone",
    "trackId": 921765888,
    "icon": "https://example.com/icon.png",
    "file": "/v1/web/decrypt/job_audio/download",
}


class AppVersionTest(unittest.TestCase):
    def test_versions_mark_the_decrypted_build(self) -> None:
        versions = [
            {"versionString": "8.12.1", "versionId": "new", "releaseDate": "2026-11-23", "isCurrent": True},
            {"versionString": "8.4.0", "versionId": "old", "releaseDate": "2026-01-01", "isCurrent": False},
        ]
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_store_versions", return_value=versions
        ), mock.patch.object(
            app_server,
            "_decrypted_versions",
            return_value={"8.4.0": {"jobId": "job_audio", "file": APP["file"]}},
        ):
            status, payload = app_server.app_versions_payload("job_audio", None)
        self.assertEqual(status, 200)
        by_version = {row["versionString"]: row for row in payload["versions"]}
        self.assertTrue(by_version["8.4.0"]["decrypted"])
        self.assertEqual(by_version["8.4.0"]["file"], APP["file"])
        self.assertFalse(by_version["8.12.1"]["decrypted"])
        self.assertFalse(payload["signedIn"])

    def test_versions_drop_builds_without_a_store_id(self) -> None:
        versions = [
            {"versionString": "8.12.1", "versionId": "new", "releaseDate": "2026-11-23", "isCurrent": True},
        ]
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_store_versions", return_value=versions
        ), mock.patch.object(
            app_server,
            "_decrypted_versions",
            return_value={"4.54.01": {"jobId": "job_old", "file": APP["file"]}},
        ):
            status, payload = app_server.app_versions_payload("job_audio", None)
        self.assertEqual(status, 200)
        self.assertEqual([row["versionString"] for row in payload["versions"]], ["8.12.1"])

    def test_versions_keep_a_decrypted_testflight_beta(self) -> None:
        versions = [
            {"versionString": "2026.12.21", "versionId": "897500267", "releaseDate": "", "isCurrent": True},
        ]
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_store_versions", return_value=versions
        ), mock.patch.object(
            app_server,
            "_decrypted_versions",
            return_value={"TestFlight beta": {"jobId": "job_tf", "file": "/v1/web/decrypt/job_tf/download"}},
        ):
            status, payload = app_server.app_versions_payload("job_audio", None, platform="appletv")
        self.assertEqual(status, 200)
        by_version = {row["versionString"]: row for row in payload["versions"]}
        self.assertTrue(by_version["TestFlight beta"]["decrypted"])
        self.assertEqual(by_version["TestFlight beta"]["file"], "/v1/web/decrypt/job_tf/download")
        self.assertEqual(by_version["TestFlight beta"]["versionId"], "testflight")

    def test_cached_version_counts_as_a_decrypt(self) -> None:
        user = {"id": 31, "username": "cached", "firstName": "Cache"}
        chosen = {
            "adamId": "921765888",
            "bundleId": "com.audiomack.iphone",
            "trackName": "Audiomack",
            "artworkUrl": "https://example.com/icon.png",
            "versionId": "old",
            "versionString": "8.4.0",
            "appId": "job_audio",
        }
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_chosen_store_version", return_value=chosen
        ), mock.patch.object(
            app_server,
            "_decrypted_versions",
            return_value={"8.4.0": {"jobId": "job_audio", "file": APP["file"], "size": 1200}},
        ), mock.patch.object(app_server, "_user_app_requests", return_value=[]):
            status, payload = app_server.act_on_app_version(user, "job_audio", "old")
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "download")
        self.assertEqual(payload["file"], APP["file"])
        self.assertEqual(app_server.free_decrypts_left(user), 24)
        saved = app_server.account_snapshot(user)["requests"][0]
        self.assertEqual(saved["file"], APP["file"])
        self.assertTrue(saved["ready"])

    def test_user_without_decrypts_waits_for_staff(self) -> None:
        user = {"id": 22, "username": "listener", "firstName": "Lis"}
        for _ in range(25):
            app_server.add_decrypt_request(user, "YouTube", consume=True)
        chosen = {
            "adamId": "921765888",
            "bundleId": "com.audiomack.iphone",
            "trackName": "Audiomack",
            "artworkUrl": "https://example.com/icon.png",
            "versionId": "new",
            "versionString": "8.12.1",
            "appId": "job_audio",
        }
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_chosen_store_version", return_value=chosen
        ), mock.patch.object(app_server, "_decrypted_versions", return_value={}), mock.patch.object(
            app_server, "_user_app_requests", return_value=[]
        ):
            status, payload = app_server.act_on_app_version(user, "job_audio", "new")
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "waiting")
        waiting = app_server.list_decrypt_approvals()
        self.assertEqual(len(waiting), 1)
        self.assertEqual(waiting[0]["versionString"], "8.12.1")
        denied = app_server.decide_decrypt_approval(waiting[0]["id"], False)
        self.assertEqual(denied[0], 200)
        self.assertEqual(app_server.list_decrypt_approvals(), [])

    def test_guest_gets_ten_decrypts_a_day(self) -> None:
        chosen = {
            "adamId": "921765888",
            "bundleId": "com.audiomack.iphone",
            "trackName": "Audiomack",
            "artworkUrl": "https://example.com/icon.png",
            "versionId": "guest-new",
            "versionString": "8.12.1",
            "platform": "iphone",
            "appId": "job_audio",
            "testflightInvite": "",
        }
        other = dict(chosen)
        other["versionId"] = "guest-other"
        other["versionString"] = "8.11.0"
        guest_id = "a" * 32
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_chosen_store_version", side_effect=lambda app, version_id, platform="iphone": chosen if version_id == "guest-new" else dict(other, versionId=version_id)
        ), mock.patch.object(app_server, "_decrypted_versions", return_value={}), mock.patch.object(
            app_server, "bot_capacity", return_value={"available": True}
        ), mock.patch.object(app_server, "queue_owner_decrypt", return_value={"jobId": "job_guest1"}):
            status, payload = app_server.guest_request_version(guest_id, "203.0.113.10", app_id="job_audio", version_id="guest-new")
            self.assertEqual(status, 200)
            self.assertEqual(payload["status"], "queued")
            self.assertEqual(payload["jobId"], "job_guest1")
            self.assertEqual(payload["freeDecryptsLeft"], 9)
            for index in range(9):
                version_id = "guest-more-" + str(index)
                extra, extra_payload = app_server.guest_request_version(guest_id, "203.0.113.10", app_id="job_audio", version_id=version_id)
                self.assertEqual(extra, 200, extra_payload)
            self.assertEqual(app_server.guest_decrypts_left(guest_id, "203.0.113.10"), 0)
            blocked_ip, blocked_payload = app_server.guest_request_version("b" * 32, "203.0.113.10", app_id="job_audio", version_id="guest-other")
            self.assertEqual(blocked_ip, 429)
            self.assertIn("25 decrypts", blocked_payload["error"])
            blocked_guest, _blocked = app_server.guest_request_version(guest_id, "198.51.100.20", app_id="job_audio", version_id="guest-other")
            self.assertEqual(blocked_guest, 429)
        self.assertEqual(app_server.guest_decrypts_left("c" * 32, "203.0.113.99"), 10)

    def test_guest_download_of_a_ready_ipa_does_not_use_the_daily_decrypt(self) -> None:
        chosen = {
            "adamId": "921765888",
            "bundleId": "com.audiomack.iphone",
            "trackName": "Audiomack",
            "artworkUrl": "https://example.com/icon.png",
            "versionId": "old",
            "versionString": "8.4.0",
            "platform": "iphone",
            "appId": "job_audio",
            "testflightInvite": "",
        }
        guest_id = "d" * 32
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "_chosen_store_version", return_value=chosen
        ), mock.patch.object(
            app_server,
            "_decrypted_versions",
            return_value={"8.4.0": {"jobId": "job_audio", "file": APP["file"]}},
        ):
            status, payload = app_server.guest_request_version(guest_id, "203.0.113.40", app_id="job_audio", version_id="old")
        self.assertEqual(status, 200)
        self.assertEqual(payload["status"], "download")
        self.assertEqual(app_server.guest_decrypts_left(guest_id, "203.0.113.40"), 10)


if __name__ == "__main__":
    unittest.main()
