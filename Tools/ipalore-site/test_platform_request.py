#!/usr/bin/env python3
"""Website requests can list tvOS, visionOS, and TestFlight apps."""
from __future__ import annotations

import json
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


YOUTUBE = {
    "trackId": 544007664,
    "bundleId": "com.google.ios.youtube",
    "trackName": "YouTube",
    "artworkUrl512": "https://example.com/youtube.png",
    "price": 0,
}


class PlatformRequestTest(unittest.TestCase):
    def test_platform_names(self) -> None:
        self.assertEqual(app_server._download_platform("tvOS"), "appletv")
        self.assertEqual(app_server._download_platform("vision"), "visionos")
        self.assertEqual(app_server._download_platform("testflight"), "iphone")
        self.assertEqual(app_server._platform_label("appletv"), "tvOS")

    def test_tvos_lookup_uses_platform_versions(self) -> None:
        versions = [
            {"versionString": "4.54.01", "versionId": "882130306"},
            {"versionString": "4.51.01", "versionId": "870000001"},
        ]
        with mock.patch.object(app_server, "_itunes_result_by_id", return_value=YOUTUBE), mock.patch.object(
            app_server, "_store_versions", return_value=versions
        ) as listed:
            app = app_server.resolve_request_app("544007664", "appletv")
        listed.assert_called_once_with("544007664", "appletv")
        self.assertEqual(app["platform"], "appletv")
        self.assertEqual(app["versions"][0]["versionString"], "4.54.01")
        self.assertTrue(app["versions"][0]["isCurrent"])

    def test_testflight_invite_ignores_the_testflight_store_id(self) -> None:
        html = (
            '<meta property="og:title" content="Join the Google Gemini beta" />'
            '<a href="https://apps.apple.com/us/app/testflight/id899247664">TestFlight</a>'
        )

        class Resp:
            def read(self):
                return html.encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        search = {
            "results": [
                {"trackId": 899247664, "trackName": "TestFlight", "bundleId": "com.apple.TestFlight"},
                {"trackId": 6477489729, "trackName": "Google Gemini", "bundleId": "com.google.gemini"},
            ]
        }

        class SearchResp:
            def read(self):
                return json.dumps(search).encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        def fake_open(req, timeout=0):
            url = req.full_url if hasattr(req, "full_url") else str(req)
            if "itunes.apple.com/search" in url:
                return SearchResp()
            return Resp()

        with mock.patch.object(app_server.urllib.request, "urlopen", side_effect=fake_open):
            adam = app_server._adam_from_testflight("https://testflight.apple.com/join/T5SHW9VQ")
        self.assertEqual(adam, "6477489729")

    def test_delisted_app_id_resolves_without_itunes(self) -> None:
        versions = [{"versionString": "1.3.18", "versionId": "888154622", "isCurrent": True}]
        meta = {
            "trackId": "6503940939",
            "trackName": "Forward",
            "bundleId": "flux.inchmade.app",
            "version": "1.3.18",
            "artworkUrl": "",
        }
        with mock.patch.object(app_server, "_itunes_result_by_id", return_value={}), mock.patch(
            "delisted_apps.metadata_for_adam", return_value=meta
        ), mock.patch.object(app_server, "_store_versions", return_value=versions):
            app = app_server.resolve_request_app("6503940939")
        self.assertEqual(app["adamId"], "6503940939")
        self.assertEqual(app["trackName"], "Forward")
        self.assertEqual(app["bundleId"], "flux.inchmade.app")

    def test_delisted_url_without_history_offers_the_latest_build(self) -> None:
        meta = {
            "trackId": "6838265385",
            "trackName": "",
            "bundleId": "",
            "version": "",
            "artworkUrl": "",
            "delisted": True,
        }
        with mock.patch.object(app_server, "_itunes_result_by_id", return_value={}), mock.patch(
            "delisted_apps.metadata_for_adam", return_value=meta
        ), mock.patch.object(app_server, "_store_versions", return_value=[]):
            app = app_server.resolve_request_app("https://apps.apple.com/us/app/id6838265385")
        self.assertEqual(app["adamId"], "6838265385")
        self.assertEqual(app["trackName"], "6838265385")
        self.assertEqual(app["versions"][0]["versionId"], "latest")

    def test_testflight_link_resolves_before_versions(self) -> None:
        html = '<meta property="og:title" content="Join the Aeyo beta" />'

        class Resp:
            def read(self):
                return html.encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        with mock.patch.object(app_server.urllib.request, "urlopen", return_value=Resp()), mock.patch.object(
            app_server, "_store_versions"
        ) as listed:
            app = app_server.resolve_request_app("https://testflight.apple.com/join/abcd1234", "iphone")
        listed.assert_not_called()
        self.assertEqual(app["trackName"], "Aeyo")
        self.assertEqual(app["testflightInvite"], "https://testflight.apple.com/join/abcd1234")
        self.assertEqual(app["versions"][0]["versionId"], "testflight")
        self.assertEqual(app["platform"], "iphone")

    def test_testflight_tvos_uses_appletv_versions(self) -> None:
        html = '<meta property="og:title" content="Join the CoreView for IP Cameras beta" />'

        class Resp:
            def read(self):
                return html.encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        with mock.patch.object(app_server.urllib.request, "urlopen", return_value=Resp()), mock.patch.object(
            app_server, "_store_versions"
        ) as listed:
            app = app_server.resolve_request_app("https://testflight.apple.com/join/abcd1234", "appletv")
        listed.assert_not_called()
        self.assertEqual(app["platform"], "appletv")
        self.assertEqual(app["versions"][0]["versionString"], "TestFlight beta")

    def test_testflight_falls_back_to_tvos_when_ios_history_is_empty(self) -> None:
        html = '<title>Join the TV Beta beta - TestFlight</title>'

        class Resp:
            def read(self):
                return html.encode()

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

        with mock.patch.object(app_server.urllib.request, "urlopen", return_value=Resp()):
            app = app_server.resolve_request_app("https://testflight.apple.com/join/tvbeta", "appletv")
        self.assertEqual(app["trackName"], "TV Beta")
        self.assertIn("tvbeta", app["testflightInvite"])

    def test_queue_sends_platform(self) -> None:
        captured = {}

        class Resp:
            def read(self):
                return b'{"job":{"id":"job_tv"}}'

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        def fake_open(req, timeout=20):
            captured["body"] = req.data
            return Resp()

        with mock.patch.object(app_server, "_owner_worker_code", return_value="OWNER"), mock.patch(
            "urllib.request.urlopen", side_effect=fake_open
        ):
            queued = app_server.queue_owner_decrypt({
                "adamId": "544007664",
                "versionId": "882130306",
                "versionString": "4.54.01",
                "platform": "appletv",
            })
        self.assertEqual(queued["jobId"], "job_tv")
        self.assertIn(b'"platform": "appletv"', captured["body"])

    def test_queue_sends_testflight_invite(self) -> None:
        captured = {}

        class Resp:
            def read(self):
                return b'{"job":{"id":"job_tf"}}'

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        def fake_open(req, timeout=20):
            captured["body"] = req.data
            return Resp()

        with mock.patch.object(app_server, "_owner_worker_code", return_value="OWNER"), mock.patch(
            "urllib.request.urlopen", side_effect=fake_open
        ):
            queued = app_server.queue_owner_decrypt({
                "adamId": "abcd1234",
                "versionId": "testflight",
                "versionString": "TestFlight beta",
                "platform": "appletv",
                "testflightInvite": "https://testflight.apple.com/join/abcd1234",
            })
        self.assertEqual(queued["jobId"], "job_tf")
        self.assertIn(b'"decryptVia": "testflight"', captured["body"])
        self.assertIn(b"testflight.apple.com/join/abcd1234", captured["body"])
        self.assertNotIn(b'"decryptVia": null', captured["body"])

    def test_tvos_presentation_uses_apple_tv_screenshots(self) -> None:
        def fake_lookup(adam_id, entity="software"):
            if entity == "tvSoftware":
                return {
                    "minimumOsVersion": "13.0",
                    "appletvScreenshotUrls": ["https://example.com/tv.png"],
                    "supportedDevices": ["AppleTV4-AppleTV4"],
                }
            return {
                "minimumOsVersion": "17.0",
                "screenshotUrls": ["https://example.com/phone.png"],
                "supportedDevices": ["iPhone15-iPhone15", "iPadAir-iPadAir"],
            }

        app_server._PRESENTATION_CACHE.clear()
        with mock.patch.object(app_server, "_itunes_result_by_id", side_effect=fake_lookup):
            tv = app_server._platform_presentation("544007664", "appletv")
            phone = app_server._platform_presentation("544007664", "iphone")
            flight = app_server._platform_presentation("544007664", "iphone", True)
        self.assertEqual(tv["devices"], ["Apple TV"])
        self.assertEqual(tv["screenshots"], ["https://example.com/tv.png"])
        self.assertEqual(tv["compat"], "tvOS 13.0+")
        self.assertEqual(phone["devices"], ["iPhone", "iPad"])
        self.assertEqual(phone["screenshots"], ["https://example.com/phone.png"])
        self.assertEqual(flight["devices"][0], "TestFlight")
        self.assertIn("TestFlight", flight["compat"])

    def test_ios_versions_reuse_the_first_hit(self) -> None:
        app_server._PLATFORM_VERSION_CACHE.clear()
        calls = {"n": 0}

        class Resp:
            def read(self):
                return b'{"versions":[{"versionString":"1.0","versionId":"9"}]}'

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        def fake_open(url, timeout=12):
            calls["n"] += 1
            return Resp()

        with mock.patch("urllib.request.urlopen", side_effect=fake_open):
            first = app_server._store_versions("544007664")
            second = app_server._store_versions("544007664")
        self.assertEqual(calls["n"], 1)
        self.assertEqual(first, second)
        self.assertEqual(first[0]["versionString"], "1.0")

    def test_tvos_library_versions_ignore_ios_decrypts(self) -> None:
        app = {
            "id": "job_youtube",
            "title": "YouTube",
            "name": "YouTube.ipa",
            "version": "21.50.4",
            "bundleId": "com.google.ios.youtube",
            "trackId": 544007664,
            "icon": "https://example.com/youtube.png",
        }
        versions = [{"versionString": "4.54.01", "versionId": "882130306"}]
        with mock.patch.object(app_server, "_library_row", return_value=app), mock.patch.object(
            app_server, "_store_versions", return_value=versions
        ), mock.patch.object(
            app_server,
            "_decrypted_versions",
            return_value={},
        ) as decrypted:
            status, payload = app_server.app_versions_payload("job_youtube", None, "appletv")
        self.assertEqual(status, 200)
        decrypted.assert_called_once()
        self.assertEqual(decrypted.call_args.args[1], "appletv")
        self.assertEqual(payload["platform"], "appletv")
        self.assertEqual(payload["versions"][0]["versionString"], "4.54.01")
        self.assertFalse(payload["versions"][0]["decrypted"])


if __name__ == "__main__":
    unittest.main()
