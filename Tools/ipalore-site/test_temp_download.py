#!/usr/bin/env python3
"""Discord IPAs that are too large to attach get a temporary download link."""
from __future__ import annotations

import json
import os
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
SOURCE = TMP_PATH / "source"
DOWNLOADS = TMP_PATH / "downloads"
SOURCE.mkdir()
DOWNLOADS.mkdir()
os.environ["IPALORE_TEMP_DOWNLOADS"] = str(DOWNLOADS)
os.environ["IPALORE_TEMP_DOWNLOAD_TTL"] = "1"
os.environ["IPALORE_TEMP_DOWNLOAD_ROOTS"] = str(SOURCE)
os.environ["IPALORE_PUBLIC_BASE"] = "https://fairdump.com"
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")

import app_server  # noqa: E402


class TempDownloadTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), app_server.Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.server.server_address[1]}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def test_published_ipa_downloads_then_expires(self) -> None:
        ipa = SOURCE / "Spotify.ipa"
        ipa.write_bytes(b"spotify-ipa")
        published = app_server.publish_temp_download(ipa)
        self.assertTrue(published["url"].startswith("https://fairdump.com/t/"))
        self.assertEqual(published["expiresIn"], 1)
        token = published["token"]
        with urllib.request.urlopen(self.base + f"/t/{token}/Spotify.ipa") as res:
            self.assertEqual(res.read(), b"spotify-ipa")
            self.assertIn("Spotify.ipa", res.headers.get("Content-Disposition", ""))
            self.assertEqual(res.headers.get("Accept-Ranges"), "bytes")
        self.assertEqual(ipa.stat().st_ino, (DOWNLOADS / token / "Spotify.ipa").stat().st_ino)
        ranged = urllib.request.Request(
            self.base + f"/t/{token}/Spotify.ipa",
            headers={"Range": "bytes=0-3"},
        )
        with urllib.request.urlopen(ranged) as res:
            self.assertEqual(res.status, 206)
            self.assertEqual(res.read(), b"spot")
            self.assertEqual(res.headers.get("Content-Range"), "bytes 0-3/11")
        time.sleep(1.1)
        app_server.sweep_temp_downloads()
        with self.assertRaises(urllib.error.HTTPError) as raised:
            urllib.request.urlopen(self.base + f"/t/{token}/Spotify.ipa")
        self.assertEqual(raised.exception.code, 410)
        self.assertFalse((DOWNLOADS / token).exists())

    def test_publish_rejects_a_file_outside_the_allowed_folders(self) -> None:
        outside = TMP_PATH / "secret.ipa"
        outside.write_bytes(b"nope")
        with self.assertRaises(ValueError):
            app_server.publish_temp_download(outside)


if __name__ == "__main__":
    unittest.main()
