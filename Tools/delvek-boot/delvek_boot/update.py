"""Install / update: place a SHA-checked zip under Documents/Delvek/app
and write the `delvek` / `delvek-boot` commands into Documents/bin.

Python imports the package straight from the zip (sys.path entry) — no
extract — so a-Shell never fights sticky cwd or half-written trees.
"""

from __future__ import annotations

import hashlib
import os
import re
import zipfile
from pathlib import Path

from . import BRANCH, REPOSITORY, VERSION, config


def zip_urls() -> list[str]:
    if os.environ.get("DELVEK_BOOT_ZIPS"):
        return os.environ["DELVEK_BOOT_ZIPS"].split()
    if os.environ.get("DELVEK_BOOT_BASE"):
        # Legacy: base + /bin/delvek-boot.zip
        return [b.rstrip("/") + "/bin/delvek-boot.zip" for b in os.environ["DELVEK_BOOT_BASE"].split()]
    return [
        "https://delvek.bot/boot/delvek-boot.zip",
        "https://delvek.net/boot/delvek-boot.zip",
        "https://airshare.lol/boot/delvek-boot.zip",
        f"https://raw.githubusercontent.com/{REPOSITORY}/{BRANCH}/bin/delvek-boot.zip",
        f"https://cdn.jsdelivr.net/gh/{REPOSITORY}@{BRANCH}/bin/delvek-boot.zip",
        f"https://fastly.jsdelivr.net/gh/{REPOSITORY}@{BRANCH}/bin/delvek-boot.zip",
    ]


def bases() -> list[str]:
    """Directory bases derived from zip_urls (for update checks)."""
    out: list[str] = []
    for url in zip_urls():
        if url.endswith("/delvek-boot.zip"):
            out.append(url[: -len("/delvek-boot.zip")])
        elif url.endswith("/bin/delvek-boot.zip"):
            out.append(url[: -len("/bin/delvek-boot.zip")])
        else:
            out.append(url.rsplit("/", 1)[0])
    return out


def app_dir() -> Path:
    return config.app_dir()


def current() -> Path | None:
    name = ""
    try:
        name = (app_dir() / "current").read_text(encoding="utf-8").strip()
    except OSError:
        return None
    if not (name.startswith("delvek-boot-") and name.endswith(".zip")):
        return None
    path = app_dir() / name
    return path if path.is_file() else None


def version_in(zip_path: str | Path) -> str | None:
    try:
        with zipfile.ZipFile(zip_path) as zf:
            text = zf.read("delvek_boot/__init__.py").decode("utf-8")
    except (OSError, KeyError, zipfile.BadZipFile, UnicodeDecodeError):
        return None
    m = re.search(r'^VERSION = "([^"]+)"', text, re.M)
    return m.group(1) if m else None


def sha256_of(path: str | Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            piece = f.read(1 << 20)
            if not piece:
                return digest.hexdigest()
            digest.update(piece)


def bin_dir() -> Path:
    return config.documents_dir() / "bin"


def command_paths() -> list[Path]:
    """Primary `delvek` plus `delvek-boot` alias (older docs / muscle memory)."""
    b = bin_dir()
    return [b / "delvek", b / "delvek-boot"]


def _write_private(target: Path, data: bytes) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(target.suffix + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(target)


def place(zip_path: str | Path, sha256: str) -> str:
    """Checked build → Documents/Delvek/app/delvek-boot-<sha16>.zip + commands."""
    zip_path = Path(zip_path)
    version = version_in(zip_path)
    if not version:
        raise RuntimeError("the download holds no DELvEK boot")
    app = app_dir()
    name = f"delvek-boot-{sha256[:16]}.zip"
    target = app / name
    if zip_path.resolve() != target.resolve():
        _write_private(target, zip_path.read_bytes())
    with zipfile.ZipFile(target) as zf:
        command = zf.read("delvek_boot/command.py")
    bin_dir().mkdir(parents=True, exist_ok=True)
    for cmd in command_paths():
        tmp = Path(str(cmd) + ".new")
        tmp.write_bytes(command)
        try:
            os.chmod(tmp, 0o755)
        except OSError:
            pass
        tmp.replace(cmd)
    _write_private(app / "current", (name + "\n").encode())
    try:
        from . import fairplay as _fairplay

        _fairplay.write_dependency_marker()
    except Exception:
        pass
    try:
        from . import certs as _certs

        _certs.ensure_certificates_folder()
    except Exception:
        pass
    for other in app.iterdir():
        if (
            other.name.startswith("delvek-boot-")
            and other.name.endswith(".zip")
            and other.name != name
        ):
            try:
                other.unlink()
            except OSError:
                pass
    return version


def published_sha256(install_sh: str) -> str | None:
    m = re.search(r"^SHA256=([0-9a-fA-F]{64})\s*$", install_sh, re.M)
    return m.group(1).lower() if m else None


def published_version(install_sh: str) -> str | None:
    m = re.search(r"^VERSION=(\S+)\s*$", install_sh, re.M)
    return m.group(1) if m else None
