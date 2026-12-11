"""Signing certificates for delvek-boot.

Login  — certs live on the AS account (VPS /v1/certificates); attach persists.
Guest  — certs live in this process only (session); never written to disk/account.
"""

from __future__ import annotations

import base64
import uuid
from pathlib import Path
from typing import Any

from . import api, config

# Guest / in-process only — cleared on Guest entry and never saved to config/VPS.
_SESSION: list[dict[str, Any]] = []
_ACTIVE_ID: str | None = None


def clear_session() -> None:
    global _ACTIVE_ID
    _SESSION.clear()
    _ACTIVE_ID = None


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
    for base in (config.delvek_dir(), config.documents_dir(), config.out_dir()):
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
