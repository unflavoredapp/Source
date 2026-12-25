#!/usr/bin/env python3
"""Tweak it repackages a decrypted IPA with the acquired dylibs for that app."""
from __future__ import annotations

import json
import os
import plistlib
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")
os.environ["IPALORE_DYLIB_LIBRARY"] = str(TMP_PATH / "dylib-library")
os.environ["IPALORE_PATCH_HELP"] = str(TMP_PATH / "patch-help")

import app_server  # noqa: E402


def _macho_with_slack() -> bytes:
    seg = struct.pack("<II16sQQQQIIII", 0x19, 72 + 80, b"__TEXT\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", 0, 0x4000, 0, 0x4000, 7, 5, 1, 0)
    sect = struct.pack("<16s16sQQIIIIIIII", b"__text\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", b"__TEXT\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", 0x400, 16, 0x400, 2, 0, 0, 0, 0, 0, 0)
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 1, len(seg) + len(sect), 0, 0)
    blob = bytearray(0x400 + 16)
    blob[: len(header) + len(seg) + len(sect)] = header + seg + sect
    return bytes(blob)


APP = {
    "id": "job_audio",
    "title": "Audiomack - Play Music Offline",
    "version": "8.12.1",
    "bundleId": "com.audiomack.iphone",
    "icon": "https://example.com/icon.png",
    "file": "/files/audiomack.ipa",
}


class TweakAppTest(unittest.TestCase):
    def setUp(self) -> None:
        self.library = TMP_PATH / "dylib-library"
        self.files = TMP_PATH / "files"
        self.library.mkdir(exist_ok=True)
        self.files.mkdir(exist_ok=True)
        app_server.DYLIB_LIBRARY_DIR = self.library
        app_server.FILES_DIR = self.files
        folder = self.library / "AudioMack (com.audiomack.iphone)"
        folder.mkdir(exist_ok=True)
        (folder / "app.json").write_text(
            json.dumps({"name": "AudioMack+", "bundleId": "com.audiomack.iphone"}) + "\n",
            encoding="utf-8",
        )
        (folder / "CrashFix.dylib").write_bytes(b"crash")
        (folder / "PREMiUM.dylib").write_bytes(b"premium")
        other = self.library / "Other App (com.example.other)"
        other.mkdir(exist_ok=True)
        (other / "app.json").write_text(
            json.dumps({"name": "Other App", "bundleId": "com.example.other"}) + "\n",
            encoding="utf-8",
        )
        (other / "Skip.dylib").write_bytes(b"skip")
        ipa = self.files / "audiomack.ipa"
        info = plistlib.dumps({"CFBundleExecutable": "App"})
        with zipfile.ZipFile(ipa, "w") as zout:
            zout.writestr("Payload/App.app/Info.plist", info)
            zout.writestr("Payload/App.app/App", _macho_with_slack())

    def test_page_shows_tweak_sets_in_the_side_card(self) -> None:
        script = Path(__file__).with_name("store.js").read_text(encoding="utf-8")
        css = Path(__file__).with_name("store.css").read_text(encoding="utf-8")
        self.assertIn('id=\\"tweakAsk\\"', script)
        self.assertIn("<span>Tweak it</span>", script)
        self.assertIn("/api/app/tweak", script)
        self.assertIn("Tweak selected", script)
        self.assertIn("Download tweaked IPA", script)
        self.assertIn("tweak-set-icon", script)
        self.assertIn("tweak-drop", script)
        self.assertIn("checkbox", script)
        self.assertIn("set.name", script)
        self.assertIn("if (openSet && openSet !== set.id) return;", script)
        self.assertIn(".tweak-set-art", css)
        self.assertIn(".patch-card img.tweak-set-icon", css)
        self.assertIn(".tweak-panel", css)
        self.assertNotIn("openTweakModal", script)
        tweak_fn = script.split("function requestTweak(app)", 1)[1].split("function paintVersionAction", 1)[0]
        self.assertIn('$("patchCard")', tweak_fn)

    def test_matches_acquired_dylibs_by_bundle_id_or_app_name(self) -> None:
        by_bundle = app_server.acquired_dylibs_for_app("Audiomack - Play Music Offline", "com.audiomack.iphone")
        self.assertEqual([path.name for path in by_bundle], ["CrashFix.dylib", "PREMiUM.dylib"])
        by_name = app_server.acquired_dylibs_for_app("AudioMack+", "")
        self.assertEqual([path.name for path in by_name], ["CrashFix.dylib", "PREMiUM.dylib"])
        self.assertEqual(app_server.acquired_dylibs_for_app("Missing", "com.missing.app"), [])

    def test_tweak_repackages_the_decrypted_ipa(self) -> None:
        versions = {
            "versions": [{
                "versionString": "8.12.1",
                "versionId": "cur",
                "decrypted": True,
                "file": "/files/audiomack.ipa",
                "icon": APP["icon"],
            }]
        }
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "app_versions_payload", return_value=(200, versions)
        ):
            status, payload = app_server.tweak_app_version("job_audio", "8.12.1")
        self.assertEqual(status, 200)
        self.assertEqual(payload["dylibs"], ["CrashFix.dylib", "PREMiUM.dylib"])
        self.assertTrue(payload["file"].endswith("-tweaked.ipa"))
        dest = self.files / "Audiomack_-_Play_Music_Offline_v8.12.1-tweaked.ipa"
        self.assertTrue(dest.is_file())
        with zipfile.ZipFile(dest) as zin:
            self.assertEqual(zin.read("Payload/App.app/Frameworks/CrashFix.dylib"), b"crash")
            self.assertEqual(zin.read("Payload/App.app/Frameworks/PREMiUM.dylib"), b"premium")
            self.assertNotIn("Payload/App.app/Frameworks/Skip.dylib", zin.namelist())

    def test_tweak_can_keep_only_the_marked_dylibs(self) -> None:
        versions = {
            "versions": [{
                "versionString": "8.12.1",
                "versionId": "cur",
                "decrypted": True,
                "file": "/files/audiomack.ipa",
                "icon": APP["icon"],
            }]
        }
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "app_versions_payload", return_value=(200, versions)
        ):
            status, payload = app_server.tweak_app_version("job_audio", "8.12.1", selected=["PREMiUM.dylib"])
        self.assertEqual(status, 200)
        self.assertEqual(payload["dylibs"], ["PREMiUM.dylib"])
        dest = self.files / "Audiomack_-_Play_Music_Offline_v8.12.1-tweaked.ipa"
        with zipfile.ZipFile(dest) as zin:
            self.assertEqual(zin.read("Payload/App.app/Frameworks/PREMiUM.dylib"), b"premium")
            self.assertNotIn("Payload/App.app/Frameworks/CrashFix.dylib", zin.namelist())

    def test_tweak_asks_which_repo_set_to_use(self) -> None:
        folder = self.library / "AudioMack (com.audiomack.iphone)"
        for set_id, name, payload in (("aaaa1111bbbb2222", "Repo One", b"one"), ("cccc3333dddd4444", "Repo Two", b"two")):
            dest = folder / set_id
            dest.mkdir()
            (dest / "set.json").write_text(json.dumps({"repo": "https://" + name.replace(" ", "").lower() + ".example/repo.json", "name": name}) + "\n", encoding="utf-8")
            (dest / "Repo.dylib").write_bytes(payload)
        versions = {
            "versions": [{
                "versionString": "8.12.1",
                "versionId": "cur",
                "decrypted": True,
                "file": "/files/audiomack.ipa",
                "icon": APP["icon"],
            }]
        }
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "app_versions_payload", return_value=(200, versions)
        ):
            status, payload = app_server.tweak_app_version("job_audio", "8.12.1")
            self.assertEqual(status, 409)
            self.assertEqual(sorted(row["name"] for row in payload["sets"]), ["AudioMack+", "AudioMack+", "Saved library"])
            self.assertEqual(sorted(row["repoName"] for row in payload["sets"]), ["Repo One", "Repo Two", "Saved library"])
            self.assertEqual(len({row["id"] for row in payload["sets"]}), 3)
            self.assertTrue(all("icon" in row for row in payload["sets"]))
            status, payload = app_server.tweak_app_version("job_audio", "8.12.1", list_only=True)
            self.assertEqual(status, 200)
            self.assertEqual(len(payload["sets"]), 3)
            status, payload = app_server.tweak_app_version(
                "job_audio",
                "8.12.1",
                repo_set="AudioMack (com.audiomack.iphone)/aaaa1111bbbb2222",
                selected=["Repo.dylib"],
            )
        self.assertEqual(status, 200)
        self.assertEqual(payload["dylibs"], ["Repo.dylib"])
        dest = self.files / "Audiomack_-_Play_Music_Offline_v8.12.1-tweaked.ipa"
        with zipfile.ZipFile(dest) as zin:
            self.assertEqual(zin.read("Payload/App.app/Frameworks/Repo.dylib"), b"one")
            self.assertNotIn("Payload/App.app/Frameworks/CrashFix.dylib", zin.namelist())
        for set_id in ("aaaa1111bbbb2222", "cccc3333dddd4444"):
            dest_dir = folder / set_id
            (dest_dir / "Repo.dylib").unlink()
            (dest_dir / "set.json").unlink()
            dest_dir.rmdir()

    def test_tweak_requires_a_decrypted_version(self) -> None:
        versions = {"versions": [{"versionString": "8.12.1", "versionId": "cur", "decrypted": False, "file": ""}]}
        with mock.patch.object(app_server, "_library_row", return_value=APP), mock.patch.object(
            app_server, "app_versions_payload", return_value=(200, versions)
        ):
            status, payload = app_server.tweak_app_version("job_audio", "8.12.1")
        self.assertEqual(status, 409)
        self.assertIn("not decrypted", payload["error"])


if __name__ == "__main__":
    unittest.main()
