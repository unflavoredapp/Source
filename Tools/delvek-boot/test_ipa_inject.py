#!/usr/bin/env python3
"""Patch Help injection puts the dylib in the IPA and loads it."""

from __future__ import annotations

import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import ipa_inject  # noqa: E402


def _macho_with_slack() -> bytes:
    # One LC_SEGMENT_64, first section at 0x400, plenty of header slack.
    seg = struct.pack("<II16sQQQQIIII", 0x19, 72 + 80, b"__TEXT\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", 0, 0x4000, 0, 0x4000, 7, 5, 1, 0)
    sect = struct.pack("<16s16sQQIIIIIIII", b"__text\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", b"__TEXT\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", 0x400, 16, 0x400, 2, 0, 0, 0, 0, 0, 0)
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 1, len(seg) + len(sect), 0, 0)
    blob = bytearray(0x400 + 16)
    blob[: len(header) + len(seg) + len(sect)] = header + seg + sect
    return bytes(blob)


class IpaInjectTests(unittest.TestCase):
    def test_inject_adds_rpath_load_and_dylib_file(self) -> None:
        patched = ipa_inject.inject_macho(_macho_with_slack())
        self.assertTrue(ipa_inject.macho_loads_patch(patched))
        again = ipa_inject.inject_macho(patched)
        self.assertEqual(again, patched)

    def test_inject_ipa_places_dylib_in_frameworks(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ipa = root / "App.ipa"
            dylib = root / "FairDumpPatch.dylib"
            dylib.write_bytes(b"dylib")
            info = plistlib.dumps({"CFBundleExecutable": "App"})
            with zipfile.ZipFile(ipa, "w") as zout:
                zout.writestr("Payload/App.app/Info.plist", info)
                zout.writestr("Payload/App.app/App", _macho_with_slack())
            dest = root / "App-patched.ipa"
            ipa_inject.inject_ipa(ipa, dylib, dest)
            with zipfile.ZipFile(dest) as zin:
                self.assertEqual(zin.read("Payload/App.app/Frameworks/FairDumpPatch.dylib"), b"dylib")
                self.assertTrue(ipa_inject.macho_loads_patch(zin.read("Payload/App.app/App")))

    def test_inject_ipa_also_attaches_premium_dylib(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ipa = root / "App.ipa"
            dylib = root / "FairDumpPatch.dylib"
            premium = root / "PREMiUM_a4e0.dylib"
            dylib.write_bytes(b"dylib")
            premium.write_bytes(b"premium")
            info = plistlib.dumps({"CFBundleExecutable": "App"})
            with zipfile.ZipFile(ipa, "w") as zout:
                zout.writestr("Payload/App.app/Info.plist", info)
                zout.writestr("Payload/App.app/App", _macho_with_slack())
            dest = root / "App-patched.ipa"
            ipa_inject.inject_ipa(ipa, dylib, dest, [premium])
            with zipfile.ZipFile(dest) as zin:
                self.assertEqual(zin.read("Payload/App.app/Frameworks/FairDumpPatch.dylib"), b"dylib")
                self.assertEqual(zin.read("Payload/App.app/Frameworks/PREMiUM_a4e0.dylib"), b"premium")
                app = zin.read("Payload/App.app/App")
                self.assertTrue(ipa_inject.macho_loads_patch(app))
                self.assertTrue(ipa_inject.macho_loads_patch(app, "@rpath/PREMiUM_a4e0.dylib"))

    def test_inject_ipa_dylibs_keeps_each_acquired_name(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ipa = root / "App.ipa"
            first = root / "CrashFix.dylib"
            second = root / "PREMiUM.dylib"
            first.write_bytes(b"crash")
            second.write_bytes(b"premium")
            info = plistlib.dumps({"CFBundleExecutable": "App"})
            with zipfile.ZipFile(ipa, "w") as zout:
                zout.writestr("Payload/App.app/Info.plist", info)
                zout.writestr("Payload/App.app/App", _macho_with_slack())
            dest = root / "App-tweaked.ipa"
            ipa_inject.inject_ipa_dylibs(ipa, [first, second], dest)
            with zipfile.ZipFile(dest) as zin:
                self.assertEqual(zin.read("Payload/App.app/Frameworks/CrashFix.dylib"), b"crash")
                self.assertEqual(zin.read("Payload/App.app/Frameworks/PREMiUM.dylib"), b"premium")
                macho = zin.read("Payload/App.app/App")
                self.assertTrue(ipa_inject.macho_loads_patch(macho, "@rpath/CrashFix.dylib"))
                self.assertTrue(ipa_inject.macho_loads_patch(macho, "@rpath/PREMiUM.dylib"))


if __name__ == "__main__":
    unittest.main()
