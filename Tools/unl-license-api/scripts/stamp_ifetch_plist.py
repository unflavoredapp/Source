#!/usr/bin/env python3
"""Write decrypted-by credit into a decrypted IPA's main Info.plist."""
from __future__ import annotations

import os
import plistlib
import sys
import zipfile
from pathlib import Path

NOTE = "decrypted by iFetch_bot"


def main_plist_name(names: list[str]) -> str:
    for name in names:
        if "__MACOSX" in name:
            continue
        parts = name.split("/")
        if len(parts) == 3 and parts[0] == "Payload" and parts[1].endswith(".app") and parts[2] == "Info.plist":
            return name
    return ""


def stamp(path: Path) -> None:
    with zipfile.ZipFile(path) as archive:
        target = main_plist_name(archive.namelist())
        if not target:
            raise SystemExit("IPA is missing Payload/*.app/Info.plist")
        raw = archive.read(target)
        info = plistlib.loads(raw)
        if not isinstance(info, dict):
            raise SystemExit("Info.plist is not a dictionary")
        if info.get("DecryptedBy") == NOTE:
            return
        info["DecryptedBy"] = NOTE
        fmt = plistlib.FMT_BINARY if raw.startswith(b"bplist00") else plistlib.FMT_XML
        updated = plistlib.dumps(info, fmt=fmt)
        tmp = path.with_name(path.name + ".stamp")
        with zipfile.ZipFile(tmp, "w") as out:
            for item in archive.infolist():
                data = updated if item.filename == target else archive.read(item.filename)
                out.writestr(item, data)
    os.replace(tmp, path)


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: stamp_ifetch_plist.py IPA")
    stamp(Path(sys.argv[1]))


if __name__ == "__main__":
    main()
