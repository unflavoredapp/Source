#!/usr/bin/env python3
"""Local smoke tests for grab_site_files.py."""

from __future__ import annotations

import json
import os
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import grab_site_files as g


SITE = {
    "/": (
        "text/html; charset=utf-8",
        b"""<!doctype html>
<html><body>
  <a href="/docs/">docs</a>
  <a href="/files/readme.txt">readme</a>
  <img src="/files/logo.png">
  <a href="https://example.invalid/offsite.pdf">offsite</a>
  <a href="mailto:nobody@example.com">mail</a>
</body></html>
""",
    ),
    "/docs/": (
        "text/html; charset=utf-8",
        b"""<!doctype html>
<html><body>
  <a href="/files/guide.pdf">guide</a>
  <a href="/docs/deep.html">deep</a>
</body></html>
""",
    ),
    "/docs/deep.html": (
        "text/html; charset=utf-8",
        b"""<!doctype html>
<html><body>
  <a href="/files/secret.zip">secret</a>
</body></html>
""",
    ),
    "/files/readme.txt": ("text/plain", b"hello from the site\n"),
    "/files/logo.png": ("image/png", b"\x89PNG\r\n\x1a\nfake"),
    "/files/guide.pdf": ("application/pdf", b"%PDF-fake"),
    "/files/secret.zip": ("application/zip", b"PK\x03\x04fake"),
    "/files/notes.txt": ("text/plain", b"direct file\n"),
    "/robots.txt": ("text/plain", b"User-agent: *\nDisallow: /private/\n"),
    "/private/hidden.txt": ("text/plain", b"nope\n"),
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args) -> None:  # noqa: A003
        return

    def do_GET(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if path not in SITE:
            self.send_error(404)
            return
        ctype, body = SITE[path]
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class GrabSiteFilesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        host, port = cls.server.server_address
        cls.base = f"http://{host}:{port}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def test_normalize_rejects_non_http(self) -> None:
        with self.assertRaises(ValueError):
            g.normalize_url("file:///etc/passwd")

    def test_safe_relpath_strips_parents(self) -> None:
        rel = g.safe_relpath("https://example.com/../../etc/passwd")
        self.assertNotIn("..", rel.split(os.sep))
        self.assertTrue(rel.endswith("passwd"))

    def test_parse_exts(self) -> None:
        self.assertEqual(g.parse_exts("pdf,ZIP"), {".pdf", ".zip"})
        self.assertIsNone(g.parse_exts("all"))

    def test_downloads_linked_files_from_index(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            code = g.main(
                [
                    self.base + "/",
                    "-o",
                    tmp,
                    "--ext",
                    "txt,png,pdf,zip",
                    "--depth",
                    "1",
                    "--delay",
                    "0",
                    "--ignore-robots",
                ]
            )
            self.assertEqual(code, 0)
            host = g.host_of(self.base).replace(":", "_")
            readme = os.path.join(tmp, host, "files", "readme.txt")
            logo = os.path.join(tmp, host, "files", "logo.png")
            guide = os.path.join(tmp, host, "files", "guide.pdf")
            secret = os.path.join(tmp, host, "files", "secret.zip")
            self.assertTrue(os.path.isfile(readme))
            self.assertTrue(os.path.isfile(logo))
            self.assertTrue(os.path.isfile(guide))
            self.assertFalse(os.path.exists(secret), "depth 1 should not reach deep.html")
            with open(readme, encoding="utf-8") as fh:
                self.assertEqual(fh.read(), "hello from the site\n")
            with open(os.path.join(tmp, "manifest.json"), encoding="utf-8") as fh:
                manifest = json.load(fh)
            self.assertGreaterEqual(manifest["saved"], 3)

    def test_depth_two_reaches_nested_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            code = g.main(
                [
                    self.base + "/",
                    "-o",
                    tmp,
                    "--ext",
                    "zip",
                    "--depth",
                    "2",
                    "--delay",
                    "0",
                    "--ignore-robots",
                ]
            )
            self.assertEqual(code, 0)
            host = g.host_of(self.base).replace(":", "_")
            secret = os.path.join(tmp, host, "files", "secret.zip")
            self.assertTrue(os.path.isfile(secret))

    def test_direct_file_url(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            code = g.main(
                [
                    self.base + "/files/notes.txt",
                    "-o",
                    tmp,
                    "--delay",
                    "0",
                    "--ignore-robots",
                ]
            )
            self.assertEqual(code, 0)
            host = g.host_of(self.base).replace(":", "_")
            notes = os.path.join(tmp, host, "files", "notes.txt")
            with open(notes, encoding="utf-8") as fh:
                self.assertEqual(fh.read(), "direct file\n")

    def test_robots_blocks_private_path(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            code = g.main(
                [
                    self.base + "/private/hidden.txt",
                    "-o",
                    tmp,
                    "--delay",
                    "0",
                ]
            )
            self.assertEqual(code, 1)
            host = g.host_of(self.base).replace(":", "_")
            hidden = os.path.join(tmp, host, "private", "hidden.txt")
            self.assertFalse(os.path.exists(hidden))

    def test_dry_run_writes_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = os.path.join(tmp, "out")
            code = g.main(
                [
                    self.base + "/",
                    "-o",
                    out,
                    "--ext",
                    "txt",
                    "--depth",
                    "0",
                    "--delay",
                    "0",
                    "--ignore-robots",
                    "--dry-run",
                ]
            )
            self.assertEqual(code, 0)
            self.assertFalse(os.path.exists(out))


if __name__ == "__main__":
    unittest.main()
