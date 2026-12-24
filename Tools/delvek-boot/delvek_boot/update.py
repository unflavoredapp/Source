"""Install / update: place a SHA-checked zip under Documents/Delvek/app
and write the `delvek` / `delvek-boot` commands into Documents/bin.

Python imports the package straight from the zip (sys.path entry) — no
extract — so a-Shell never fights sticky cwd or half-written trees.

Self-update reads latest.json mirrors, downloads the zip, requires a
SHA-256 match, then calls place() — so curl|sh is one-time bootstrap;
afterwards use `delvek --update`.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import urllib.error
import urllib.request
import zipfile
from pathlib import Path
from typing import Any, Callable

from . import BRANCH, REPOSITORY, VERSION, config


def zip_urls() -> list[str]:
    if os.environ.get("DELVEK_BOOT_ZIPS"):
        return os.environ["DELVEK_BOOT_ZIPS"].split()
    if os.environ.get("DELVEK_BOOT_BASE"):
        # Legacy: base + /bin/delvek-boot.zip
        return [b.rstrip("/") + "/bin/delvek-boot.zip" for b in os.environ["DELVEK_BOOT_BASE"].split()]
    return [
        "https://fairdump.com/boot/delvek-boot.zip",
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


def latest_urls() -> list[str]:
    """latest.json mirrors (site /boot first; skip GitHub raw /bin bases)."""
    if os.environ.get("DELVEK_BOOT_LATEST"):
        return os.environ["DELVEK_BOOT_LATEST"].split()
    out: list[str] = []
    seen: set[str] = set()
    for base in bases():
        # GitHub / jsDelivr paths end at repo root or @branch — no latest.json.
        if "githubusercontent.com" in base or "jsdelivr.net" in base:
            continue
        url = base.rstrip("/") + "/latest.json"
        if url not in seen:
            seen.add(url)
            out.append(url)
    if not out:
        out = [
            "https://fairdump.com/boot/latest.json",
            "https://delvek.bot/boot/latest.json",
            "https://delvek.net/boot/latest.json",
            "https://airshare.lol/boot/latest.json",
        ]
    return out


def _version_key(ver: str) -> tuple[int, ...]:
    parts = [int(p) for p in re.findall(r"\d+", ver or "")]
    return tuple(parts) if parts else (0,)


def fetch_latest(*, timeout: float = 20.0) -> dict[str, Any]:
    """Fetch the first readable latest.json from the mirror list."""
    errors: list[str] = []
    for url in latest_urls():
        req = urllib.request.Request(
            url,
            headers={
                "User-Agent": config.USER_AGENT,
                "Accept": "application/json",
            },
            method="GET",
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read()
            data = json.loads(raw.decode("utf-8"))
        except (urllib.error.URLError, urllib.error.HTTPError, OSError, ValueError, UnicodeDecodeError) as e:
            host = url.split("://", 1)[-1].split("/", 1)[0]
            errors.append(f"{host}: {e}")
            continue
        if not isinstance(data, dict):
            errors.append(f"{url}: not an object")
            continue
        sha = str(data.get("sha256") or "").strip().lower()
        ver = str(data.get("version") or "").strip()
        if len(sha) != 64 or not ver:
            errors.append(f"{url}: missing version/sha256")
            continue
        data["sha256"] = sha
        data["version"] = ver
        data["_source"] = url
        return data
    detail = "; ".join(errors[:3]) if errors else "no mirrors"
    raise RuntimeError(f"could not fetch latest.json ({detail})")


def local_sha256() -> str | None:
    """SHA-256 of the currently installed zip, or None if missing."""
    path = current()
    if path is None:
        return None
    try:
        return sha256_of(path)
    except OSError:
        return None


def needs_update(latest: dict[str, Any] | None = None) -> bool:
    """True when published version is newer, or the zip SHA differs.

    Matches install.sh’s verified-package rule: same version with a new
    zip hash still updates.
    """
    info = latest if latest is not None else fetch_latest()
    remote = str(info.get("version") or "")
    if _version_key(remote) > _version_key(VERSION):
        return True
    want = str(info.get("sha256") or "").strip().lower()
    got = local_sha256()
    if not got:
        return True
    if want and got != want:
        return True
    return False


def _download_urls(latest: dict[str, Any]) -> list[str]:
    urls: list[str] = []
    seen: set[str] = set()
    for candidate in [latest.get("zip"), *(latest.get("mirrors") or []), *zip_urls()]:
        if not candidate:
            continue
        u = str(candidate).strip()
        if u and u not in seen:
            seen.add(u)
            urls.append(u)
    return urls


def self_update(
    *,
    force: bool = False,
    timeout: float = 120.0,
    progress: Callable[[str], None] | None = None,
) -> str:
    """Download the published zip, require SHA-256 match, then place().

    Returns the installed version string. Raises RuntimeError on failure.
    When force is False and the install is current, returns VERSION without
    downloading.
    """
    def note(msg: str) -> None:
        if progress:
            progress(msg)

    latest = fetch_latest()
    remote = str(latest.get("version") or "")
    want = str(latest.get("sha256") or "").lower()
    if len(want) != 64:
        raise RuntimeError("latest.json has no usable sha256")

    if not force and not needs_update(latest):
        note(f"already on {VERSION}")
        return VERSION

    note(f"updating {VERSION} → {remote}")
    work = config.cache_dir() / "update"
    work.mkdir(parents=True, exist_ok=True)
    dest = work / "delvek-boot.zip"
    last_err = "no mirrors answered"
    for url in _download_urls(latest):
        host = url.split("://", 1)[-1].split("/", 1)[0]
        note(f"downloading from {host}…")
        try:
            req = urllib.request.Request(
                url,
                headers={"User-Agent": config.USER_AGENT, "Accept": "*/*"},
                method="GET",
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = resp.read()
        except (urllib.error.URLError, urllib.error.HTTPError, OSError) as e:
            last_err = f"{host}: {e}"
            note(f"  skip {host}")
            continue
        if not data:
            last_err = f"{host}: empty body"
            continue
        got = hashlib.sha256(data).hexdigest()
        if got != want:
            last_err = f"{host}: sha256 mismatch"
            note(f"  bad checksum from {host}")
            continue
        dest.write_bytes(data)
        note("checksum ok — placing build")
        return place(dest, want)

    raise RuntimeError(f"could not download a matching zip ({last_err})")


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
