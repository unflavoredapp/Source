#!/usr/bin/env python3
"""The dylib library lists same-site patch files from a dylibs.json manifest."""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import tempfile
import threading
import unittest
from unittest import mock
import urllib.error
import urllib.request
import zipfile
from http.server import ThreadingHTTPServer
from pathlib import Path

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
PATCH = TMP_PATH / "patch-help"
PATCH.mkdir()
os.environ["IPALORE_PATCH_HELP"] = str(PATCH)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_WEB_LOGIN_SECRET"] = str(TMP_PATH / "web-login-secret")
os.environ["IPALORE_APPROVALS"] = str(TMP_PATH / "decrypt-approvals.json")
os.environ["IPALORE_LICENSE_DB"] = str(TMP_PATH / "licenses.json")
os.environ["IPALORE_ARTIFACTS"] = str(TMP_PATH / "artifacts")
os.environ["IPALORE_DYLIB_INSPECT"] = str(TMP_PATH / "dylib-inspect")
os.environ["IPALORE_DYLIB_LIBRARY"] = str(TMP_PATH / "dylib-library")

import app_server  # noqa: E402


class DylibLibraryTest(unittest.TestCase):
    def test_manifest_lists_stored_dylib_with_checksum_and_path(self) -> None:
        payload = b"patch-bytes"
        stored = PATCH / "FairDumpPatch 2.dylib"
        stored.write_bytes(payload)
        (PATCH / "notes.txt").write_text("ignore", encoding="utf-8")
        manifest = app_server.dylib_library_manifest()
        self.assertEqual(len(manifest["dylibs"]), 1)
        row = manifest["dylibs"][0]
        self.assertEqual(row["name"], "FairDumpPatch 2.dylib")
        self.assertEqual(row["app"], "FairDumpPatch")
        self.assertEqual(row["size"], len(payload))
        self.assertEqual(row["sha256"], hashlib.sha256(payload).hexdigest())
        self.assertEqual(row["url"], "/dylibs/FairDumpPatch%202.dylib")
        self.assertTrue(row["url"].endswith(".dylib"))
        self.assertEqual(app_server._dylib_library_file("FairDumpPatch 2.dylib"), stored)
        self.assertEqual(app_server._dylib_library_file("FairDumpPatch%202.dylib"), stored)
        self.assertIsNone(app_server._dylib_library_file("../FairDumpPatch 2.dylib"))
        self.assertIsNone(app_server._dylib_library_file("notes.txt"))

    def test_page_loads_the_library_script(self) -> None:
        html = Path(__file__).with_name("dylibs.html").read_text(encoding="utf-8")
        script = Path(__file__).with_name("dylib-library.js").read_text(encoding="utf-8")
        self.assertIn('src="/dylib-library.js?v=2"', html)
        self.assertIn("Dylib library is locked", script)
        self.assertIn("Tweak it on the app page", script)
        self.assertIn('class="top"', html)
        self.assertIn('id="footer"', html)
        self.assertIn('data-page="dylibs"', html)
        self.assertIn('src="/store.js?v=116"', html)
        store = Path(__file__).with_name("store.js").read_text(encoding="utf-8")
        self.assertIn('page === "dylibs"', store)
        self.assertIn('value="dylibs.json"', script)
        self.assertIn('id="file"', script)
        self.assertIn('type="file"', script)
        self.assertIn("/api/dylibs/import", script)
        self.assertIn("Use an https JSON URL", script)
        self.assertIn("url.pathname.toLowerCase().endsWith('.dylib')", script)
        self.assertIn("show(data, location.href, false);", script)
        self.assertIn("loadUrl();", script)
        self.assertIn("/api/dylibs/inspect", script)
        self.assertIn("Open IPA", script)
        self.assertIn("function renderGroups()", script)
        self.assertIn('id="rail"', script)
        self.assertIn("Filter apps...", script)
        self.assertIn("openGroup = group.key", script)
        self.assertIn("repo: inspectRepo", script)
        self.assertIn("function librarySets(group)", script)
        self.assertIn("dylib-card", script)
        self.assertNotIn("el('div', '', 'card')", script)
        self.assertIn("function sourceSetName(item)", script)
        self.assertIn("Filter sets...", script)
        self.assertIn("aria-expanded", script)
        self.assertIn("const q = openGroup ? '' : $('filter').value.toLowerCase();", script)
        self.assertNotIn("choose a repo", script)
        self.assertNotIn("function dylibCategory(item)", script)

    def test_same_repo_keeps_differently_named_sets_apart(self) -> None:
        script = Path(__file__).with_name("dylib-library.js").read_text(encoding="utf-8")
        start = script.index("function repoSetKey")
        end = script.index("function groups()")
        program = (
            "function repoSetName(item) { return String(item.repoName || item.repo || 'Saved library'); }\n"
            + script[start:end]
            + """
const sets = librarySets({rows: [
  {name: 'Shaders.dylib', app: 'Spotify', folder: 'Spotify (com.spotify.client)', bundleId: 'com.spotify.client', repo: 'https://repo.example/a.json', repoName: 'Alan', set: 'abc'},
  {name: 'zxPluginsInject.dylib', app: 'Vitrine (v1.0.0 Beta 27 - Patched) IPAVault', folder: 'Vitrine (com.spotify.client)', bundleId: 'com.spotify.client', repo: 'https://repo.example/a.json', repoName: 'Alan', set: 'abc'},
  {name: 'Other.dylib', app: 'Spotify', folder: 'Spotify (com.spotify.client)', bundleId: 'com.spotify.client', repo: 'https://repo.example/b.json', repoName: 'Other Repo', set: 'def'}
]});
if (sets.length !== 3) throw new Error(JSON.stringify(sets.map(set => set.name)));
if (sets.map(set => set.name + ' / ' + set.repoName).join('|') !== 'Spotify / Alan|Vitrine (v1.0.0 Beta 27 - Patched) IPAVault / Alan|Spotify / Other Repo') {
  throw new Error(JSON.stringify(sets.map(set => set.name + ' / ' + set.repoName)));
}
"""
        )
        result = subprocess.run(["node", "-e", program], check=False, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr or result.stdout)

    def test_reads_dylibs_from_inside_an_ipa(self) -> None:
        ipa = TMP_PATH / "sample.ipa"
        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/App.app/App", b"binary")
            archive.writestr("Payload/App.app/Frameworks/Patch.dylib", b"dylib-bytes")
            archive.writestr("../escape.dylib", b"nope")
        dest = TMP_PATH / "extracted"
        rows = app_server.extract_ipa_dylibs(ipa, dest)
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["name"], "Patch.dylib")
        self.assertEqual(rows[0]["path"], "Payload/App.app/Frameworks/Patch.dylib")
        self.assertEqual((dest / "Patch.dylib").read_bytes(), b"dylib-bytes")
        self.assertFalse((TMP_PATH / "escape.dylib").exists())

    def test_adds_checked_dylibs_then_deletes_the_download(self) -> None:
        token = "a" * 24
        folder = Path(os.environ["IPALORE_DYLIB_INSPECT"]) / token
        folder.mkdir(parents=True)
        (folder / "download.ipa").write_bytes(b"ipa")
        (folder / "Keep.dylib").write_bytes(b"keep-me")
        (folder / "Skip.dylib").write_bytes(b"skip-me")
        app_server.DYLIB_INSPECT_DIR = Path(os.environ["IPALORE_DYLIB_INSPECT"])
        result = app_server.add_inspected_dylibs(token, ["Keep.dylib"], "Sample App", "com.example.sample")
        folder_name = "Sample App (com.example.sample)"
        self.assertEqual(result["added"], [f"{folder_name}/Keep.dylib"])
        self.assertEqual(result["folder"], folder_name)
        self.assertTrue(result["deleted"])
        library = Path(os.environ["IPALORE_DYLIB_LIBRARY"])
        stored = library / folder_name / "Keep.dylib"
        self.assertEqual(stored.read_bytes(), b"keep-me")
        self.assertFalse((library / folder_name / "Skip.dylib").exists())
        self.assertFalse(folder.exists())
        manifest = app_server.dylib_library_manifest()
        match = next(row for row in manifest["dylibs"] if row["name"] == "Keep.dylib")
        self.assertEqual(match["folder"], folder_name)
        self.assertEqual(match["bundleId"], "com.example.sample")
        self.assertEqual(match["url"], "/dylibs/Sample%20App%20%28com.example.sample%29/Keep.dylib")
        self.assertEqual(app_server._dylib_library_file("Sample App (com.example.sample)/Keep.dylib"), stored)
        stored.unlink()
        (library / folder_name / "app.json").unlink()
        (library / folder_name).rmdir()

    def test_same_app_keeps_each_repo_set_separate(self) -> None:
        library = Path(os.environ["IPALORE_DYLIB_LIBRARY"])
        folder_name = "Sample App (com.example.sample)"
        for repo, name, payload in (
            ("https://repo-one.example/repo.json", "One", b"one"),
            ("https://repo-two.example/repo.json", "Two", b"two"),
        ):
            token = ("b" if name == "One" else "c") * 24
            folder = Path(os.environ["IPALORE_DYLIB_INSPECT"]) / token
            folder.mkdir(parents=True)
            (folder / "download.ipa").write_bytes(b"ipa")
            (folder / "Patch.dylib").write_bytes(payload)
            app_server.DYLIB_INSPECT_DIR = Path(os.environ["IPALORE_DYLIB_INSPECT"])
            result = app_server.add_inspected_dylibs(
                token, ["Patch.dylib"], "Sample App", "com.example.sample", repo, name
            )
            self.assertTrue(result["set"])
        sets = [row for row in app_server.acquired_dylib_sets_for_app("Sample App", "com.example.sample") if row.get("repo")]
        self.assertEqual(sorted(row["name"] for row in sets), ["Sample App", "Sample App"])
        self.assertEqual(sorted(row["repoName"] for row in sets), ["One", "Two"])
        self.assertEqual(len({row["id"] for row in sets}), 2)
        manifest = app_server.dylib_library_manifest()
        repos = sorted({row["repoName"] for row in manifest["dylibs"] if row.get("bundleId") == "com.example.sample"})
        self.assertEqual(repos, ["One", "Two"])
        for row in sets:
            for path in row["dylibs"]:
                path.unlink()
            set_dir = path.parent
            (set_dir / "set.json").unlink()
            set_dir.rmdir()
        (library / folder_name / "app.json").unlink()
        (library / folder_name).rmdir()


class DylibLibraryHTTPTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        payload = b"http-patch-bytes"
        (PATCH / "FairDumpPatch 2.dylib").write_bytes(payload)
        cls.payload = payload
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), app_server.Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.server.server_address[1]}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def test_guest_cannot_open_the_dylib_library(self) -> None:
        with self.assertRaises(urllib.error.HTTPError) as blocked:
            urllib.request.urlopen(self.base + "/dylibs.json")
        self.assertEqual(blocked.exception.code, 403)
        with self.assertRaises(urllib.error.HTTPError) as download:
            urllib.request.urlopen(self.base + "/dylibs/FairDumpPatch%202.dylib")
        self.assertEqual(download.exception.code, 403)

    def test_manifest_and_download_stay_on_this_site(self) -> None:
        with mock.patch.object(app_server, "dylib_library_allowed", return_value=True):
            with urllib.request.urlopen(self.base + "/dylibs.json") as res:
                manifest = json.loads(res.read().decode())
            self.assertEqual(manifest["dylibs"][0]["url"], "/dylibs/FairDumpPatch%202.dylib")
            with urllib.request.urlopen(self.base + "/dylibs/FairDumpPatch%202.dylib") as res:
                self.assertEqual(res.read(), self.payload)
                self.assertIn("FairDumpPatch 2.dylib", res.headers.get("Content-Disposition", ""))
            with self.assertRaises(urllib.error.HTTPError) as raised:
                urllib.request.urlopen(self.base + "/dylibs/../FairDumpPatch%202.dylib")
            self.assertEqual(raised.exception.code, 404)
            req = urllib.request.Request(
                self.base + "/api/dylibs/import",
                data=b'{"url":"http://example.com/dylibs.json"}',
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with self.assertRaises(urllib.error.HTTPError) as blocked:
                urllib.request.urlopen(req)
            self.assertEqual(blocked.exception.code, 400)


if __name__ == "__main__":
    unittest.main()
