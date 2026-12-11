#!/usr/bin/env python3
"""Build bin/delvek-boot.zip for a-Shell install.sh distribution."""

from __future__ import annotations

import hashlib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
# Repo-root bin/ so install.sh can use FILE=bin/delvek-boot.zip
OUT = ROOT.parents[1] / "bin" / "delvek-boot.zip"
# Also mirror under Tools/delvek-boot/bin for local inspection
MIRROR = ROOT / "bin" / "delvek-boot.zip"

INCLUDE = [
    "boot.py",
    "delvek_boot/__init__.py",
    "delvek_boot/config.py",
    "delvek_boot/repo.py",
    "delvek_boot/api.py",
    "delvek_boot/ota.py",
    "delvek_boot/cli.py",
]


def build() -> Path:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    MIRROR.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(OUT, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for rel in INCLUDE:
            path = ROOT / rel
            if not path.is_file():
                raise SystemExit(f"missing {rel}")
            zf.write(path, arcname=rel)
    MIRROR.write_bytes(OUT.read_bytes())
    digest = hashlib.sha256(OUT.read_bytes()).hexdigest()
    print(OUT)
    print(f"SHA256={digest}")
    print(f"bytes={OUT.stat().st_size}")
    return OUT


if __name__ == "__main__":
    build()
