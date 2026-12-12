#!/usr/bin/env python3
"""Build bin/delvek-boot.zip for a-Shell install.sh.

The zip is the `delvek_boot` package only — Python imports dependencies
straight from it (sys.path entry). Reproducible bytes, then stamp SHA-256
and VERSION into install.sh and publish site copies:

  bin/delvek-boot.zip
  Tools/unl-license-api/public/boot/{install.sh,delvek-boot.zip,latest.json}
  Tools/delvek-boot/site/boot/   ← drop onto Hostinger DELvEK.net /boot/

    python3 Tools/delvek-boot/build_zip.py
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
PACKAGE = HERE / "delvek_boot"
OUT = REPO / "bin" / "delvek-boot.zip"
MIRROR = HERE / "bin" / "delvek-boot.zip"
INSTALL = HERE / "install.sh"
VPS_BOOT = REPO / "Tools" / "unl-license-api" / "public" / "boot"
SITE_BOOT = HERE / "site" / "boot"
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


def git_ref() -> str:
    """Ref whose bin/delvek-boot.zip must match the stamped SHA256.

    Prefer DELVEK_BOOT_BRANCH, else the current branch name (so GitHub /
    jsDelivr fallbacks serve this build after push). Detached HEAD → full SHA.
    """
    env = (os.environ.get("DELVEK_BOOT_BRANCH") or "").strip()
    if env:
        return env
    got = subprocess.run(
        ["git", "rev-parse", "--abbrev-ref", "HEAD"],
        cwd=REPO,
        capture_output=True,
        text=True,
    )
    ref = (got.stdout or "").strip()
    if got.returncode == 0 and ref and ref != "HEAD":
        return ref
    got = subprocess.run(
        ["git", "rev-parse", "HEAD"],
        cwd=REPO,
        capture_output=True,
        text=True,
    )
    ref = (got.stdout or "").strip()
    if got.returncode != 0 or not ref:
        sys.exit("cannot resolve git ref to stamp as BRANCH")
    return ref


def stamp_package_branch(ref: str) -> None:
    """Write BRANCH into the package *before* zipping so updates use the same ref."""
    init = PACKAGE / "__init__.py"
    text = init.read_text(encoding="utf-8")
    text, n = re.subn(r'^BRANCH = "[^"]*"$', f'BRANCH = "{ref}"', text, count=1, flags=re.M)
    if n != 1:
        sys.exit("delvek_boot/__init__.py has no BRANCH = \"…\" line to stamp")
    init.write_text(text, encoding="utf-8")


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


def stamp(sha: str, ver: str, ref: str) -> None:
    text = INSTALL.read_text(encoding="utf-8")
    text, n = re.subn(r"^SHA256=[0-9a-fA-F]{64}$", "SHA256=" + sha, text, flags=re.M)
    text, m = re.subn(r"^VERSION=\S+$", "VERSION=" + ver, text, flags=re.M)
    text, b = re.subn(
        r'^BRANCH="\$\{DELVEK_BOOT_BRANCH:-[^}]+\}"$',
        f'BRANCH="${{DELVEK_BOOT_BRANCH:-{ref}}}"',
        text,
        flags=re.M,
    )
    if n != 1 or m != 1 or b != 1:
        sys.exit("install.sh has no SHA256=, VERSION=, or BRANCH= line to stamp")
    INSTALL.write_text(text, encoding="utf-8")


IAP_NAME = "InAppPurchase.dylib"
IAP_SHA256 = "74e6ea78541858bccc84a8742286bba57b78e1820ca5110f03fe04cc5afb4b2a"


def publish_site(sha: str, ver: str, size: int) -> None:
    """Mirror installer + zip onto VPS public/boot and Hostinger site/boot."""
    iap_src = PACKAGE / "assets" / IAP_NAME
    if not iap_src.is_file():
        sys.exit(f"missing bundled {iap_src.relative_to(REPO)}")
    iap_digest = hashlib.sha256(iap_src.read_bytes()).hexdigest()
    if iap_digest != IAP_SHA256:
        sys.exit(f"{IAP_NAME} sha256 {iap_digest} != {IAP_SHA256}")
    latest = {
        "name": "delvek-boot",
        "version": ver,
        "sha256": sha,
        "bytes": size,
        "install": "https://delvek.bot/boot/install.sh",
        "zip": "https://delvek.bot/boot/delvek-boot.zip",
        "mirrors": [
            "https://delvek.bot/boot/delvek-boot.zip",
            "https://delvek.net/boot/delvek-boot.zip",
            "https://airshare.lol/boot/delvek-boot.zip",
        ],
        "deps": {
            IAP_NAME: {
                "sha256": IAP_SHA256,
                "bytes": iap_src.stat().st_size,
                "path": f"deps/{IAP_NAME}",
                "mirrors": [
                    f"https://delvek.bot/boot/deps/{IAP_NAME}",
                    f"https://delvek.net/boot/deps/{IAP_NAME}",
                    f"https://airshare.lol/boot/deps/{IAP_NAME}",
                ],
            },
            "anisette.json": {
                "path": "deps/anisette.json",
                "base": "https://delvek.bot/anisette",
                "gateways": [
                    "https://delvek.bot/anisette",
                    "https://airshare.lol/anisette",
                    "https://delvek.net/anisette",
                ],
                "mirrors": [
                    "https://delvek.bot/boot/deps/anisette.json",
                    "https://airshare.lol/boot/deps/anisette.json",
                    "https://delvek.net/boot/deps/anisette.json",
                ],
            },
        },
    }
    anisette_blob = {
        "name": "delvek-anisette",
        "protocol": "anisette-v3",
        "base": "https://delvek.bot/anisette",
        "servers": [
            "https://delvek.bot/anisette",
            "https://airshare.lol/anisette",
            "https://delvek.net/anisette",
        ],
        "gateways": [
            "https://delvek.bot/anisette",
            "https://airshare.lol/anisette",
            "https://delvek.net/anisette",
        ],
        "note": "DELvEK VPS Mac-ADI failover gateway for FairPlayedWork.",
    }
    for dest in (VPS_BOOT, SITE_BOOT):
        dest.mkdir(parents=True, exist_ok=True)
        shutil.copy2(OUT, dest / "delvek-boot.zip")
        shutil.copy2(INSTALL, dest / "install.sh")
        deps_dir = dest / "deps"
        deps_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(iap_src, deps_dir / IAP_NAME)
        (deps_dir / "anisette.json").write_text(
            json.dumps(anisette_blob, indent=2) + "\n", encoding="utf-8"
        )
        (dest / "latest.json").write_text(json.dumps(latest, indent=2) + "\n", encoding="utf-8")
        index_src = VPS_BOOT / "index.html"
        if dest is SITE_BOOT and index_src.is_file():
            shutil.copy2(index_src, dest / "index.html")
        elif dest is VPS_BOOT and not (dest / "index.html").is_file():
            pass  # keep committed index.html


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

    with __import__("tempfile").TemporaryDirectory() as td:
        place = (
            "import sys; "
            "sys.path[:0]=[sys.argv[1]]; "
            "from delvek_boot import update; "
            "print(update.place(sys.argv[1], sys.argv[2]))"
        )
        docs = Path(td) / "Documents"
        docs.mkdir()
        (docs / "Delvek").mkdir()
        env = {**os.environ, "HOME": td, "DELVEK_HOME": str(docs / "Delvek")}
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
    ref = git_ref()
    stamp_package_branch(ref)
    sha, size = build()
    ver = version()
    stamp(sha, ver, ref)
    publish_site(sha, ver, size)
    check(sha, ver)
    print(f"DELvEK boot {ver}: {OUT.relative_to(REPO)}, {size} bytes")
    print(f"SHA-256 {sha} (stamped into install.sh)")
    print(f"BRANCH {ref} (install.sh + package fallbacks)")
    print(f"Published → {VPS_BOOT.relative_to(REPO)} and {SITE_BOOT.relative_to(REPO)}")
