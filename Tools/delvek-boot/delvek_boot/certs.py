"""Signing certificates for delvek-boot.

Login  — certs live on the AS account (VPS /v1/certificates); attach persists.
Guest  — certs live in this process only (session); never written to disk/account.

Drop folder (no typing paths/passwords):
  Documents/Delvek/certificates/
    drop a .zip  OR  .p12 + .mobileprovision/.mp + password .txt
    then Refresh in the Certificates screen
"""

from __future__ import annotations

import base64
import shutil
import tempfile
import uuid
import zipfile
from pathlib import Path
from typing import Any

from . import api, config

# Guest / in-process only — cleared on Guest entry and never saved to config/VPS.
_SESSION: list[dict[str, Any]] = []
_ACTIVE_ID: str | None = None

FOLDER_NAME = "certificates"
PASSWORD_NAMES = ("password.txt", "pass.txt", "p12password.txt", "secret.txt")
PROFILE_SUFFIXES = (".mobileprovision", ".mp", ".provisionprofile")


def clear_session() -> None:
    global _ACTIVE_ID
    _SESSION.clear()
    _ACTIVE_ID = None


def certificates_dir() -> Path:
    d = config.delvek_dir() / FOLDER_NAME
    d.mkdir(parents=True, exist_ok=True)
    (d / "imported").mkdir(parents=True, exist_ok=True)
    return d


def ensure_certificates_folder() -> Path:
    root = certificates_dir()
    readme = root / "README.txt"
    if not readme.is_file():
        readme.write_text(
            "\n".join(
                [
                    "DELvEK certificates drop folder",
                    "================================",
                    "",
                    f"Path: Documents/Delvek/{FOLDER_NAME}",
                    "",
                    "Drop either:",
                    "  1) a .zip containing .p12 + .mobileprovision + password.txt",
                    "  2) loose files:  something.p12",
                    "                  something.mobileprovision  (or .mp)",
                    "                  password.txt  (or something.txt / pass.txt)",
                    "",
                    "Then in delvek → Certificates → [r] Refresh.",
                    "Imported material moves to imported/.",
                    "",
                    "Login  — refresh also pulls account certs; drops save to the account.",
                    "Guest  — drops attach for this session only.",
                    "",
                ]
            )
            + "\n",
            encoding="utf-8",
        )
    tip = root / "DROP_HERE.txt"
    if not tip.is_file():
        tip.write_text(
            "Drop .zip or .p12 + .mp/.mobileprovision + password.txt here, then Refresh in delvek.\n",
            encoding="utf-8",
        )
    return root


def _read_password(folder: Path, p12: Path) -> str:
    candidates = [
        folder / name for name in PASSWORD_NAMES
    ] + [
        p12.with_suffix(".txt"),
        p12.with_name(p12.stem + "-password.txt"),
        p12.with_name(p12.stem + "_password.txt"),
    ]
    for path in candidates:
        if path.is_file():
            try:
                text = path.read_text(encoding="utf-8", errors="replace").strip()
            except OSError:
                continue
            # First non-empty line
            for line in text.splitlines():
                line = line.strip()
                if line and not line.startswith("#"):
                    return line
            if text:
                return text
    return ""


def _find_profile(folder: Path, p12: Path) -> Path | None:
    stem = p12.stem.lower()
    files = [p for p in folder.iterdir() if p.is_file()]
    # Prefer matching stem
    for suf in PROFILE_SUFFIXES:
        for p in files:
            if p.suffix.lower() == suf and p.stem.lower() == stem:
                return p
    for suf in PROFILE_SUFFIXES:
        hits = [p for p in files if p.suffix.lower() == suf]
        if len(hits) == 1:
            return hits[0]
        if hits:
            return sorted(hits)[0]
    return None


def _bundles_in_dir(folder: Path) -> list[tuple[Path, Path | None, str, str]]:
    """Return (p12, profile, password, display_name) for each .p12 in folder."""
    out: list[tuple[Path, Path | None, str, str]] = []
    for p12 in sorted(folder.glob("*.p12")) + sorted(folder.glob("*.P12")):
        if not p12.is_file():
            continue
        profile = _find_profile(folder, p12)
        password = _read_password(folder, p12)
        out.append((p12, profile, password, p12.stem))
    return out


def _extract_zip(zip_path: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path) as zf:
        for info in zf.infolist():
            name = Path(info.filename).name
            if not name or name.startswith("."):
                continue
            lower = name.lower()
            if not (
                lower.endswith(".p12")
                or any(lower.endswith(s) for s in PROFILE_SUFFIXES)
                or lower.endswith(".txt")
            ):
                continue
            target = dest / name
            with zf.open(info) as src, open(target, "wb") as out:
                shutil.copyfileobj(src, out)


def discover_drop_bundles() -> list[tuple[Path, Path | None, str, str, Path | None]]:
    """Scan drop folder (+ zips). Returns tuples + optional source zip to archive."""
    root = ensure_certificates_folder()
    found: list[tuple[Path, Path | None, str, str, Path | None]] = []

    # Loose files in the drop root
    for p12, profile, password, name in _bundles_in_dir(root):
        found.append((p12, profile, password, name, None))

    # Zips in the drop root
    for zpath in sorted(root.glob("*.zip")) + sorted(root.glob("*.ZIP")):
        if not zpath.is_file():
            continue
        tmp = Path(tempfile.mkdtemp(prefix="delvek-cert-"))
        try:
            _extract_zip(zpath, tmp)
            bundles = _bundles_in_dir(tmp)
            if not bundles:
                shutil.rmtree(tmp, ignore_errors=True)
                continue
            for p12, profile, password, name in bundles:
                found.append((p12, profile, password, name or zpath.stem, zpath))
        except (OSError, zipfile.BadZipFile):
            shutil.rmtree(tmp, ignore_errors=True)
            continue

    return found


def _archive_sources(p12: Path, profile: Path | None, zip_src: Path | None) -> None:
    root = certificates_dir()
    imported = root / "imported"
    imported.mkdir(parents=True, exist_ok=True)
    stamp = uuid.uuid4().hex[:8]

    def _move(src: Path | None) -> None:
        if src is None or not src.is_file():
            return
        # Only archive files that lived in the drop folder (not temp extract trees
        # unless they came from a zip — then archive the zip once).
        try:
            if src.resolve().parent.resolve() != root.resolve():
                return
        except OSError:
            return
        dest = imported / f"{src.stem}-{stamp}{src.suffix}"
        try:
            src.replace(dest)
        except OSError:
            try:
                shutil.copy2(src, dest)
                src.unlink()
            except OSError:
                pass

    if zip_src and zip_src.is_file():
        dest = imported / f"{zip_src.stem}-{stamp}.zip"
        try:
            zip_src.replace(dest)
        except OSError:
            pass
        return

    _move(p12)
    _move(profile)
    for name in PASSWORD_NAMES:
        _move(root / name)
    if p12:
        _move(p12.with_suffix(".txt"))


def import_from_drop(*, login: bool) -> list[dict[str, Any]]:
    """Import every drop-folder bundle. Login → account; Guest → session."""
    ensure_certificates_folder()
    results: list[dict[str, Any]] = []
    seen_zips: set[Path] = set()

    for p12, profile, password, name, zip_src in discover_drop_bundles():
        try:
            if login:
                data = attach_account_cert(
                    p12_path=p12,
                    profile_path=profile,
                    password=password,
                    display_name=name,
                )
                cert = data.get("certificate") if isinstance(data, dict) else {}
                entry = {
                    "ok": True,
                    "login": True,
                    "displayName": (cert or {}).get("displayName") or name,
                    "id": (cert or {}).get("id"),
                }
            else:
                entry_cert = add_session_cert(
                    p12_path=p12,
                    profile_path=profile,
                    password=password,
                    display_name=name,
                )
                entry = {
                    "ok": True,
                    "login": False,
                    "displayName": entry_cert.get("displayName") or name,
                    "id": entry_cert.get("id"),
                }
            results.append(entry)
            if zip_src:
                if zip_src not in seen_zips:
                    _archive_sources(p12, profile, zip_src)
                    seen_zips.add(zip_src)
                # clean temp extract parent
                try:
                    shutil.rmtree(p12.parent, ignore_errors=True)
                except OSError:
                    pass
            else:
                _archive_sources(p12, profile, None)
        except (api.APIError, OSError, ValueError) as e:
            results.append({"ok": False, "displayName": name, "error": str(e)})
    return results


def session_certs() -> list[dict[str, Any]]:
    return list(_SESSION)


def active_id() -> str | None:
    return _ACTIVE_ID


def set_active(cert_id: str | None) -> None:
    global _ACTIVE_ID
    _ACTIVE_ID = cert_id


def _b64_file(path: Path) -> str:
    data = path.read_bytes()
    if not data:
        raise ValueError(f"empty file: {path}")
    return base64.b64encode(data).decode("ascii")


def add_session_cert(
    *,
    p12_path: Path,
    profile_path: Path | None = None,
    password: str = "",
    display_name: str | None = None,
) -> dict[str, Any]:
    """Guest attach — memory only."""
    entry = {
        "id": str(uuid.uuid4()),
        "displayName": display_name or p12_path.name,
        "p12Base64": _b64_file(p12_path),
        "profileBase64": _b64_file(profile_path) if profile_path else None,
        "password": password or "",
        "locked": False,
        "source": "session",
        "attachedAt": None,
        "persistent": False,
    }
    _SESSION.append(entry)
    set_active(entry["id"])
    return entry


def remove_session_cert(cert_id: str) -> bool:
    global _ACTIVE_ID
    before = len(_SESSION)
    _SESSION[:] = [c for c in _SESSION if c.get("id") != cert_id]
    if _ACTIVE_ID == cert_id:
        _ACTIVE_ID = _SESSION[0]["id"] if _SESSION else None
    return len(_SESSION) < before


def list_account_certs() -> list[dict[str, Any]]:
    """Login — pull attached certs from the VPS account."""
    if not config.is_logged_in():
        return []
    try:
        data = api.list_certificates()
    except api.APIError:
        return []
    items = data.get("certificates") or []
    out: list[dict[str, Any]] = []
    for c in items:
        if not isinstance(c, dict):
            continue
        out.append({**c, "persistent": True, "source": c.get("source") or "account"})
    return out


def attach_account_cert(
    *,
    p12_path: Path,
    profile_path: Path | None = None,
    password: str = "",
    display_name: str | None = None,
) -> dict[str, Any]:
    """Login — persist cert on the AS account via PUT /v1/certificates."""
    if not config.is_logged_in():
        raise api.APIError("Login required to save a certificate on the account")
    body = {
        "displayName": display_name or p12_path.name,
        "p12Base64": _b64_file(p12_path),
        "profileBase64": _b64_file(profile_path) if profile_path else None,
        "password": password or "",
        "locked": True,
    }
    data = api.attach_certificate(body)
    cert = data.get("certificate") or {}
    if isinstance(cert, dict) and cert.get("id"):
        set_active(str(cert["id"]))
    return data


def delete_account_cert(cert_id: str) -> dict[str, Any]:
    if not config.is_logged_in():
        raise api.APIError("Login required")
    return api.delete_certificate(cert_id)


def resolve_path(raw: str) -> Path | None:
    """Resolve a path the user typed; prefer Documents/Delvek and Documents."""
    raw = (raw or "").strip().strip("'\"")
    if not raw:
        return None
    p = Path(raw).expanduser()
    if p.is_file():
        return p
    for base in (
        certificates_dir(),
        config.delvek_dir(),
        config.documents_dir(),
        config.out_dir(),
    ):
        cand = base / raw
        if cand.is_file():
            return cand
        cand = base / Path(raw).name
        if cand.is_file():
            return cand
    return None


def active_cert() -> dict[str, Any] | None:
    cid = active_id()
    pool = list_account_certs() if config.is_logged_in() else session_certs()
    if cid:
        for c in pool:
            if c.get("id") == cid:
                return c
    return pool[0] if pool else None
