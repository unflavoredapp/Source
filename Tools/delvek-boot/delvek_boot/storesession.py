"""Import SAP-signed Store sessions exported by the DELvEK app.

The a-Shell client cannot run WebKit ``SAPSigner``. The app exports
``store-session.json`` (passwordToken + cookies + device GUID + kbsync);
Decrypt loads that file and skips unsigned anisette login.
"""

from __future__ import annotations

import json
import os
import time
from pathlib import Path
from typing import Any

from . import config
from .storefetch import StoreSession

FLOW_VERSION = "delvek-boot-store-v1"
FILE_NAME = "store-session.json"
# Tokens go stale; still try — Store answers 2034/2042 when expired.
MAX_AGE_SECONDS = 14 * 24 * 60 * 60


class StoreSessionImportError(RuntimeError):
    """store-session.json missing / invalid."""


def candidate_paths() -> list[Path]:
    """Likely drop locations after Files → a-Shell share."""
    docs = config.documents_dir()
    return [
        config.delvek_dir() / FILE_NAME,
        docs / "FairPlayedWork" / FILE_NAME,
        docs / FILE_NAME,
        config.cache_dir() / FILE_NAME,
    ]


def find_session_file() -> Path | None:
    for path in candidate_paths():
        if path.is_file():
            return path
    return None


def _cookie_header(cookies: Any) -> str:
    if isinstance(cookies, str):
        return cookies.strip()
    if isinstance(cookies, list):
        parts: list[str] = []
        for item in cookies:
            s = str(item or "").strip()
            if not s:
                continue
            parts.append(s)
        # App may store full "a=b; c=d" rows or single pairs.
        if len(parts) == 1:
            return parts[0]
        return "; ".join(parts)
    return ""


def load_payload(path: Path | None = None) -> dict[str, Any]:
    target = path or find_session_file()
    if target is None:
        raise StoreSessionImportError(
            f"No {FILE_NAME} — in DELvEK app: Account → Export for a-Shell "
            f"Decrypt, then save into Documents/Delvek/{FILE_NAME}"
        )
    try:
        raw = json.loads(target.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as e:
        raise StoreSessionImportError(f"Could not read {target.name}: {e}") from e
    if not isinstance(raw, dict):
        raise StoreSessionImportError(f"{target.name} is not a JSON object")
    flow = str(raw.get("flowVersion") or "").strip()
    if flow != FLOW_VERSION:
        raise StoreSessionImportError(
            f"{target.name} flowVersion {flow!r} ≠ {FLOW_VERSION!r} — re-export from the app"
        )
    return raw


def payload_to_session(raw: dict[str, Any]) -> StoreSession:
    email = str(raw.get("email") or "").strip()
    token = str(raw.get("passwordToken") or "").strip()
    dsid = str(raw.get("dsPersonId") or "").strip()
    if not email or "@" not in email:
        raise StoreSessionImportError("store-session missing email")
    if not token:
        raise StoreSessionImportError("store-session missing passwordToken")
    if not dsid:
        raise StoreSessionImportError("store-session missing dsPersonId")
    store_front = str(raw.get("storeFront") or "143441-1,34").strip()
    guid = str(raw.get("deviceGUID") or "").strip().upper()
    session = StoreSession(
        email=email,
        dsid=dsid,
        password_token=token,
        store_front=store_front or "143441-1,34",
        cookies=_cookie_header(raw.get("cookies")),
        pod=str(raw.get("pod") or "").strip(),
        guid=guid,
        kbsync=str(raw.get("kbsync") or "").strip(),
    )
    return session


def load_session(path: Path | None = None) -> tuple[StoreSession, Path, dict[str, Any]]:
    target = path or find_session_file()
    raw = load_payload(target)
    session = payload_to_session(raw)
    assert target is not None
    return session, target, raw


def describe_session() -> str:
    """Short home-menu label when a session file is present."""
    try:
        session, path, raw = load_session()
    except StoreSessionImportError:
        return ""
    age = ""
    try:
        exported = float(raw.get("exportedAt") or 0)
        if exported > 0:
            hours = max(0, int((time.time() - exported) / 3600))
            if hours < 48:
                age = f", {hours}h old"
            else:
                age = f", {hours // 24}d old"
    except (TypeError, ValueError):
        pass
    has_kb = " +kbsync" if session.kbsync else ""
    return f"{session.email}{has_kb}{age} ← {path.name}"


def save_session_copy(session: StoreSession, *, dest: Path | None = None) -> Path:
    """Persist a StoreSession as store-session.json under Documents/Delvek."""
    path = dest or (config.delvek_dir() / FILE_NAME)
    path.parent.mkdir(parents=True, exist_ok=True)
    blob = {
        "flowVersion": FLOW_VERSION,
        "exportedAt": time.time(),
        "email": session.email,
        "passwordToken": session.password_token,
        "dsPersonId": session.dsid,
        "directoryServicesIdentifier": session.dsid,
        "storeFront": session.store_front,
        "cookies": [session.cookies] if session.cookies else [],
        "pod": session.pod,
        "deviceGUID": session.guid,
        "kbsync": session.kbsync or None,
        "countryCode": "",
        "firstName": "",
        "lastName": "",
    }
    path.write_text(json.dumps(blob, indent=2) + "\n", encoding="utf-8")
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return path


def clear_session_files() -> bool:
    removed = False
    for path in candidate_paths():
        if not path.is_file():
            continue
        try:
            path.unlink()
            removed = True
        except OSError:
            pass
    return removed
