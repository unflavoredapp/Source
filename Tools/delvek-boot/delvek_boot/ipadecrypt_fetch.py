"""Offline FairPlay decrypt via ``londek/ipadecrypt`` after ``ipatool`` download.

Linux/VPS cannot call ``mremap_encrypted``. ipadecrypt mints a reusable
16-byte account credential once on a jailbroken device (``bootstrap``), then
decrypts App Store IPAs offline on the VPS.

Layout under the bot data root (override with ``STORE_BOT_IPADECRYPT_ROOT``):

  $STORE_BOT_DIR/ipadecrypt/
    config.json          # Apple account from bootstrap
    credentials/<dsid>.bin
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from pathlib import Path
from typing import Callable

from .storefetch import StoreFetchError

ProgressFn = Callable[[str], None]


def ipadecrypt_bin() -> str | None:
    """Resolve ``ipadecrypt``: ``STORE_BOT_IPADECRYPT`` / ``IPADECRYPT``, then PATH."""
    for key in ("STORE_BOT_IPADECRYPT", "IPADECRYPT"):
        raw = (os.environ.get(key) or "").strip()
        if raw and Path(raw).is_file() and os.access(raw, os.X_OK):
            return raw
    return shutil.which("ipadecrypt")


def available() -> bool:
    return ipadecrypt_bin() is not None


def decrypt_root(data_root: Path) -> Path:
    env = (os.environ.get("STORE_BOT_IPADECRYPT_ROOT") or "").strip()
    if env:
        return Path(env)
    return Path(data_root) / "ipadecrypt"


def decrypt_mode() -> str:
    """``off`` | ``phone`` | ``appstorectl`` | ``ipadecrypt`` | ``auto`` (default)."""
    raw = (os.environ.get("STORE_BOT_DECRYPT") or "auto").strip().lower()
    if raw in ("0", "false", "no", "none", "off"):
        return "off"
    if raw in ("phone", "worker", "ondevice", "on-device", "remote"):
        return "phone"
    if raw in ("appstorectl", "ctl", "jb", "jailbreak", "jbctl"):
        return "appstorectl"
    if raw in ("ipadecrypt", "offline", "mint"):
        return "ipadecrypt"
    if raw in ("1", "true", "yes", "on"):
        return "phone"
    return "auto"


def _read_config_dsid(root: Path) -> str:
    cfg = root / "config.json"
    try:
        raw = json.loads(cfg.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return ""
    if not isinstance(raw, dict):
        return ""
    apple = raw.get("apple") or raw.get("Apple") or {}
    if not isinstance(apple, dict):
        return ""
    for key in (
        "directoryServicesIdentifier",
        "DirectoryServicesIdentifier",
        "dsid",
        "DSID",
    ):
        val = str(apple.get(key) or "").strip()
        if val:
            return val
    return ""


def _sanitize_dsid(dsid: str) -> str:
    return "".join(
        ch for ch in str(dsid)
        if ch.isalnum() or ch in "-_"
    )


def credential_path(root: Path, dsid: str, *, arcade: bool = False) -> Path:
    token = _sanitize_dsid(dsid)
    name = f"{token}.arcade.bin" if arcade else f"{token}.bin"
    return root / "credentials" / name


def credentials_ready(data_root: Path, *, dsid: str | None = None) -> bool:
    """True when bootstrap mint exists (optionally matching ``dsid``)."""
    root = decrypt_root(data_root)
    cfg_dsid = _read_config_dsid(root)
    if not cfg_dsid:
        return False
    if dsid and _sanitize_dsid(dsid) != _sanitize_dsid(cfg_dsid):
        return False
    path = credential_path(root, cfg_dsid)
    try:
        return path.is_file() and path.stat().st_size >= 16
    except OSError:
        return False


def should_decrypt(data_root: Path, *, dsid: str | None = None) -> bool:
    mode = decrypt_mode()
    if mode == "off":
        return False
    if not available():
        if mode == "ipadecrypt":
            raise StoreFetchError(
                "STORE_BOT_DECRYPT=ipadecrypt but ipadecrypt is missing. "
                "Run Tools/delvek-boot/scripts/install_ipadecrypt.sh and set "
                "STORE_BOT_IPADECRYPT."
            )
        return False
    if not credentials_ready(data_root, dsid=dsid):
        if mode == "ipadecrypt":
            root = decrypt_root(data_root)
            raise StoreFetchError(
                "ipadecrypt credentials missing. On the VPS run once:\n"
                f"  {ipadecrypt_bin()} bootstrap --root-dir {root}\n"
                "(jailbroken device required only for that mint; then decrypt is offline). "
                "The minted Apple ID must match the bot /login account."
            )
        return False
    return True


def decrypt_local(
    encrypted: Path,
    dest: Path,
    *,
    data_root: Path,
    progress: ProgressFn | None = None,
    timeout: float = 900,
) -> Path:
    """Decrypt a local App Store IPA offline. Never falls back to a device."""
    binary = ipadecrypt_bin()
    if not binary:
        raise StoreFetchError("ipadecrypt binary not found")
    if not encrypted.is_file():
        raise StoreFetchError(f"encrypted IPA missing: {encrypted}")
    root = decrypt_root(data_root)
    root.mkdir(parents=True, exist_ok=True)
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists():
        try:
            dest.unlink()
        except OSError:
            pass
    if progress:
        progress("Decrypting FairPlay offline (ipadecrypt)…")
    cmd = [
        binary,
        "--root-dir",
        str(root),
        "decrypt",
        str(encrypted),
        "--no-on-device",
        "-o",
        str(dest),
    ]
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired as e:
        raise StoreFetchError(f"ipadecrypt timed out after {timeout:.0f}s") from e
    except OSError as e:
        raise StoreFetchError(f"ipadecrypt failed to start: {e}") from e
    out = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
    if proc.returncode != 0 or not dest.is_file() or dest.stat().st_size < 64:
        hint = _friendly_error(out) or (out[-800:] if out else f"exit {proc.returncode}")
        raise StoreFetchError(f"ipadecrypt decrypt failed: {hint}")
    if progress:
        progress(f"Decrypted → {dest.name} ({dest.stat().st_size // (1024 * 1024)} MB)")
    return dest


def _friendly_error(blob: str) -> str:
    text = blob or ""
    patterns = (
        r"no decryption credential[^\n]*",
        r"no Apple account configured[^\n]*",
        r"run `ipadecrypt bootstrap`[^\n]*",
        r"unsupported[^\n]*SC_Info[^\n]*",
        r"offline decryption[^\n]*",
    )
    for pat in patterns:
        m = re.search(pat, text, re.IGNORECASE)
        if m:
            return m.group(0).strip()
    return ""
