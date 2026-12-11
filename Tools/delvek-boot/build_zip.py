#!/usr/bin/env python3
"""Build bin/delvek-boot.zip for a-Shell install.sh.

The zip is the `delvek_boot` package only — Python imports dependencies
straight from it (sys.path entry). Reproducible bytes, then stamp SHA-256
and VERSION into Tools/delvek-boot/install.sh.

    python3 Tools/delvek-boot/build_zip.py
"""

from __future__ import annotations

import hashlib
import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKAGE = HERE / "delvek_boot"
OUT = HERE.parents[1] / "bin" / "delvek-boot.zip"
MIRROR = HERE / "bin" / "delvek-boot.zip"
INSTALL = HERE / "install.sh"
DATE = (2026, 1, 1, 0, 0, 0)


def files() -> list[tuple[str, Path]]:
    out: list[tuple[str, Path]] = []
    for root, dirs, names in os.walk(PACKAGE):
        dirs[:] = sorted(d for d in dirs if d != "__pycache__")
        for name in sorted(names):
            if name.endswith(".pyc") or name.startswith("."):
                continue
            path = Path(root) / name
            rel = path.relative_to(HERE).as_posix()
            out.append((rel, path))
    return sorted(out)


def version() -> str:
    text = (PACKAGE / "__init__.py").read_text(encoding="utf-8")
    m = re.search(r'^VERSION = "([^"]+)"', text, re.M)
    if not m:
        sys.exit("delvek_boot/__init__.py has no VERSION")
    return m.group(1)


def build() -> tuple[str, int]:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    MIRROR.parent.mkdir(parents=True, exist_ok=True)
    tmp = OUT.with_suffix(".zip.tmp")
    with zipfile.ZipFile(tmp, "w") as zf:
        for name, path in files():
            info = zipfile.ZipInfo(name, DATE)
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            zf.writestr(info, path.read_bytes(), compresslevel=9)
    tmp.replace(OUT)
    MIRROR.write_bytes(OUT.read_bytes())
    data = OUT.read_bytes()
    return hashlib.sha256(data).hexdigest(), len(data)


def stamp(sha: str, ver: str) -> None:
    text = INSTALL.read_text(encoding="utf-8")
    text, n = re.subn(r"^SHA256=[0-9a-fA-F]{64}$", "SHA256=" + sha, text, flags=re.M)
    text, m = re.subn(r"^VERSION=\S+$", "VERSION=" + ver, text, flags=re.M)
    if n != 1 or m != 1:
        sys.exit("install.sh has no SHA256= or VERSION= line to stamp")
    INSTALL.write_text(text, encoding="utf-8")


def check(sha: str, ver: str) -> None:
    """Zip alone on the path imports and reports VERSION."""
    probe = (
        "import sys; sys.path[:0]=[sys.argv[1]]; "
        "import delvek_boot, delvek_boot.update, delvek_boot.cli; "
        "print(delvek_boot.VERSION)"
    )
    got = subprocess.run(
        [sys.executable, "-I", "-c", probe, str(OUT)],
        capture_output=True,
        text=True,
        cwd=str(OUT.parent),
    )
    if got.returncode != 0:
        sys.exit("the zip doesn't import:\n" + got.stderr)
    if got.stdout.strip() != ver:
        sys.exit(f"zip version {got.stdout.strip()!r} != {ver!r}")
    # Smoke place() into a temp Delvek home
    import tempfile

    with tempfile.TemporaryDirectory() as td:
        env = {**os.environ, "DELVEK_HOME": td, "HOME": td}
        place = (
            "import sys, os; "
            "sys.path[:0]=[sys.argv[1]]; "
            "from delvek_boot import update; "
            "print(update.place(sys.argv[1], sys.argv[2]))"
        )
        # Documents/bin expected under HOME/Documents
        docs = Path(td) / "Documents"
        docs.mkdir()
        (docs / "Delvek").mkdir()
        env["HOME"] = td
        env["DELVEK_HOME"] = str(docs / "Delvek")
        r = subprocess.run(
            [sys.executable, "-I", "-c", place, str(OUT), sha],
            capture_output=True,
            text=True,
            env=env,
        )
        if r.returncode != 0:
            sys.exit("place() failed:\n" + r.stderr)
        if r.stdout.strip() != ver:
            sys.exit(f"place() returned {r.stdout.strip()!r}")


if __name__ == "__main__":
    sha, size = build()
    ver = version()
    stamp(sha, ver)
    check(sha, ver)
    print(f"DELvEK boot {ver}: {OUT.relative_to(HERE.parents[1])}, {size} bytes")
    print(f"SHA-256 {sha} (stamped into install.sh)")
