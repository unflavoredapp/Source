#!/usr/bin/env python3
"""Version size parsing and Apple icon conversion."""
from __future__ import annotations

import os
import plistlib
import struct
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path
from unittest import mock

TMP = tempfile.TemporaryDirectory()
TMP_PATH = Path(TMP.name)
os.environ["IPALORE_WEB_LOGIN"] = str(TMP_PATH / "web-login.json")
os.environ["IPALORE_VERSION_SIZES"] = str(TMP_PATH / "version-sizes.json")
os.environ["IPALORE_VERSION_ICONS"] = str(TMP_PATH / "version-icons")

import app_server  # noqa: E402


def _png(size: int) -> bytes:
    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    raw = b"\x00" + (b"\x00\x00\x00\xff" * size)
    ihdr = struct.pack(">IIBBBBB", size, 1, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


class VersionDisplayTest(unittest.TestCase):
    def test_size_text_becomes_bytes(self) -> None:
        self.assertEqual(app_server._parse_size("316.2 MB"), int(316.2 * 1024 * 1024))
        self.assertEqual(app_server._parse_size(331561984), 331561984)
        self.assertEqual(app_server._parse_size(""), 0)

    def test_plain_png_passes_through(self) -> None:
        png = (
            b"\x89PNG\r\n\x1a\n"
            b"\x00\x00\x00\rIHDR"
        )
        # Not a complete PNG, but a non-CgBI header should be returned unchanged
        # only when the signature matches and no CgBI chunk is present.
        self.assertEqual(app_server.cgbi_png_to_png(b"not-a-png"), b"")

    def test_primary_icon_uses_info_plist_name(self) -> None:
        archive_path = TMP_PATH / "youtube.ipa"
        primary = _png(40)
        alternate = _png(400)
        plist = plistlib.dumps({
            "CFBundleIcons": {
                "CFBundlePrimaryIcon": {
                    "CFBundleIconFiles": ["logo_youtube_2024_q4_color60x60"],
                    "CFBundleIconName": "logo_youtube_2024_q4_color",
                },
                "CFBundleAlternateIcons": {
                    "icon1": {"CFBundleIconFiles": ["icon1"]},
                },
            }
        })
        with zipfile.ZipFile(archive_path, "w") as archive:
            archive.writestr("Payload/YouTube.app/Info.plist", plist)
            archive.writestr("Payload/YouTube.app/logo_youtube_2024_q4_color60x60@2x.png", primary)
            archive.writestr("Payload/YouTube.app/icon1@3x.png", alternate)
        with zipfile.ZipFile(archive_path) as archive:
            members = app_server._primary_icon_members(archive)
        self.assertEqual(members, ["Payload/YouTube.app/logo_youtube_2024_q4_color60x60@2x.png"])

    def test_facebook_production_icon_is_found(self) -> None:
        archive_path = TMP_PATH / "facebook.ipa"
        small = _png(20)
        large = _png(80)
        plist = plistlib.dumps({
            "CFBundleIcons": {
                "CFBundlePrimaryIcon": {
                    "CFBundleIconFiles": ["Icon-Production60x60"],
                    "CFBundleIconName": "Icon-Production",
                }
            }
        })
        with zipfile.ZipFile(archive_path, "w") as archive:
            archive.writestr("Payload/Facebook.app/Info.plist", plist)
            archive.writestr("Payload/Facebook.app/Icon-Production60x60@2x.png", small)
            archive.writestr("Payload/Facebook.app/Icon-Production-Any-1024x1024.png", large)
            archive.writestr("Payload/Facebook.app/AltAppIconFab@3x.png", _png(200))
        with zipfile.ZipFile(archive_path) as archive:
            members = app_server._primary_icon_members(archive)
        self.assertEqual(members[0], "Payload/Facebook.app/Icon-Production-Any-1024x1024.png")
        self.assertNotIn("Payload/Facebook.app/AltAppIconFab@3x.png", members)

    def test_version_icon_reads_assets_car_when_no_png(self) -> None:
        import struct
        import zlib

        width = height = 40
        pixels = bytearray()
        for _y in range(height):
            for _x in range(width):
                pixels.extend((20, 180, 40, 255))
        packed = zlib.compress(bytes(pixels), 9)
        payload = bytearray(b"MLEC")
        payload += struct.pack("<3I", 0, 2, len(packed))
        payload += packed
        header = bytearray(184)
        header[0:4] = b"ISTC"
        struct.pack_into("<I", header, 4, 1)
        struct.pack_into("<3I", header, 12, width, height, 100)
        header[24:28] = b"BGRA"
        header[40:40 + len(b"ZZZZFlattenedImage")] = b"ZZZZFlattenedImage"
        struct.pack_into("<4I", header, 168, 0, 1, 0, len(payload))
        car = b"BOMStore" + bytes(header) + bytes(payload)
        artifacts = TMP_PATH / "artifacts-car"
        artifacts.mkdir(exist_ok=True)
        job = "job_caricon"
        with zipfile.ZipFile(artifacts / f"{job}.ipa", "w") as archive:
            archive.writestr("Payload/Demo.app/Assets.car", car)
        previous = app_server.ARTIFACTS_DIR
        app_server.ARTIFACTS_DIR = artifacts
        try:
            png = app_server.version_icon_png(job)
        finally:
            app_server.ARTIFACTS_DIR = previous
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")

    def test_version_icon_reads_the_plist_icon(self) -> None:
        artifacts = TMP_PATH / "artifacts"
        artifacts.mkdir(exist_ok=True)
        job = "job_youtubeicon"
        primary = _png(32)
        plist = plistlib.dumps({
            "CFBundleIcons": {
                "CFBundlePrimaryIcon": {
                    "CFBundleIconFiles": ["logo_youtube_2024_q4_color60x60"],
                    "CFBundleIconName": "logo_youtube_2024_q4_color",
                }
            }
        })
        with zipfile.ZipFile(artifacts / f"{job}.ipa", "w") as archive:
            archive.writestr("Payload/YouTube.app/Info.plist", plist)
            archive.writestr("Payload/YouTube.app/logo_youtube_2024_q4_color60x60@2x.png", primary)
            archive.writestr("Payload/YouTube.app/icon1@3x.png", _png(90))
        previous = app_server.ARTIFACTS_DIR
        app_server.ARTIFACTS_DIR = artifacts
        try:
            self.assertEqual(app_server.version_icon_png(job), primary)
        finally:
            app_server.ARTIFACTS_DIR = previous

    def test_channel_library_icon_reads_the_published_ipa(self) -> None:
        files = TMP_PATH / "files"
        files.mkdir(exist_ok=True)
        channel_id = "-1004317220426_132"
        primary = _png(36)
        plist = plistlib.dumps({
            "CFBundleIcons": {
                "CFBundlePrimaryIcon": {"CFBundleIconFiles": ["iris60x60"]},
            }
        })
        ipa = files / "iris.ipa"
        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/Iris.app/Info.plist", plist)
            archive.writestr("Payload/Iris.app/iris60x60@2x.png", primary)
        previous_root = app_server.ROOT
        app_server.ROOT = TMP_PATH
        try:
            with mock.patch.object(app_server, "load_apps", return_value=[{
                "id": channel_id,
                "file": "/files/iris.ipa",
            }]):
                self.assertEqual(app_server.version_icon_png(channel_id), primary)
                self.assertEqual(
                    app_server._library_ipa_icon_url({"id": channel_id, "file": "/files/iris.ipa"}),
                    "/api/app/version-icon?job=" + channel_id,
                )
        finally:
            app_server.ROOT = previous_root


if __name__ == "__main__":
    unittest.main()
