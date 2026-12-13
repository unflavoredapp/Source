"""Queue FairPlay decrypt to an armed on-device phone worker (no JB mint).

Uses the same ``/v1/web/decrypt`` path as decrypt.team / delvek.bot website:
the phone's RemoteDecryptWorker claims the job, Store-fetches + mremap-decrypts,
then the bot downloads the artifact.
"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Callable

from . import api
from .storefetch import StoreFetchError

ProgressFn = Callable[[str], None]


def as_code() -> str:
    for key in (
        "STORE_BOT_AS_CODE",
        "STORE_BOT_LICENSE",
        "DELVEK_BOOT_AS_CODE",
        "AS_CODE",
    ):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            return raw.upper()
    return ""


def decrypt_api_base() -> str:
    for key in ("STORE_BOT_DECRYPT_API", "UNL_DECRYPT_API", "DELVEK_BOOT_DECRYPT_API"):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            return raw.rstrip("/")
    return "https://delvek.bot"


def available() -> bool:
    return bool(as_code())


def _with_api_env(fn: Callable[[], object]) -> object:
    """Point delvek-boot api/config at the store-bot decrypt host + license."""
    code = as_code()
    base = decrypt_api_base()
    prev = {
        "AS_CODE": os.environ.get("AS_CODE"),
        "DELVEK_BOOT_AS_CODE": os.environ.get("DELVEK_BOOT_AS_CODE"),
        "UNL_DECRYPT_API": os.environ.get("UNL_DECRYPT_API"),
        "DELVEK_BOOT_DECRYPT_API": os.environ.get("DELVEK_BOOT_DECRYPT_API"),
    }
    os.environ["AS_CODE"] = code
    os.environ["DELVEK_BOOT_AS_CODE"] = code
    os.environ["UNL_DECRYPT_API"] = base
    os.environ["DELVEK_BOOT_DECRYPT_API"] = base
    try:
        return fn()
    finally:
        for key, val in prev.items():
            if val is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = val


def latest_version(adam_id: str) -> tuple[str, str]:
    """Return (versionId/evid, versionString) for the newest known build."""
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    if not adam:
        raise StoreFetchError("missing adam id")

    def _lookup() -> dict:
        return api.store_versions(adam)

    try:
        payload = _with_api_env(_lookup)  # type: ignore[arg-type]
    except api.APIError as e:
        raise StoreFetchError(f"version lookup failed: {e}") from e
    rows = []
    if isinstance(payload, dict):
        rows = payload.get("versions") or []
    if not isinstance(rows, list) or not rows:
        raise StoreFetchError(
            f"no App Store versions found for {adam}; cannot queue phone decrypt"
        )
    best = rows[0] if isinstance(rows[0], dict) else {}
    evid = str(
        best.get("versionId")
        or best.get("externalVersionId")
        or best.get("evid")
        or ""
    ).strip()
    vstr = str(
        best.get("versionString") or best.get("version") or best.get("bundleVersion") or ""
    ).strip()
    if not evid:
        raise StoreFetchError("version list missing evid/versionId")
    return evid, vstr


def decrypt(
    adam_id: str,
    dest: Path,
    *,
    progress: ProgressFn | None = None,
    track_name: str | None = None,
    timeout_s: float = 1800.0,
) -> Path:
    """Queue on-device decrypt for adam id and download the completed IPA."""
    if not available():
        raise StoreFetchError(
            "phone decrypt needs STORE_BOT_AS_CODE (DB-/MS-/AS- from Delvek Settings)"
        )
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    evid, vstr = latest_version(adam)
    if progress:
        progress(f"Queuing on-device decrypt {adam}" + (f" · {vstr}" if vstr else "") + f" · evid {evid}…")

    def _queue() -> dict:
        return api.web_decrypt(
            adam_id=adam,
            version_id=evid,
            track_name=track_name,
            version_string=vstr or None,
            as_code=as_code(),
        )

    try:
        queued = _with_api_env(_queue)  # type: ignore[arg-type]
    except api.APIError as e:
        raise StoreFetchError(f"queue failed: {e}") from e
    if not isinstance(queued, dict):
        raise StoreFetchError("queue failed: bad response")
    job = queued.get("job") or {}
    job_id = str(job.get("id") or "").strip()
    if not job_id:
        raise StoreFetchError(f"queue failed: {queued.get('error') or queued.get('message') or queued}")
    if progress:
        progress(f"Job {job_id} — waiting for phone worker…")

    def _poll() -> dict:
        return api.poll_decrypt(job_id, timeout_s=timeout_s, interval=2.5)

    try:
        done = _with_api_env(_poll)  # type: ignore[arg-type]
    except api.APIError as e:
        raise StoreFetchError(f"poll failed: {e}") from e
    if not isinstance(done, dict):
        raise StoreFetchError("poll failed: bad response")
    job = done.get("job") or {}
    status = str(job.get("status") or "")
    if status != "completed":
        phase = str(job.get("phase") or job.get("error") or status or "unknown")
        raise StoreFetchError(f"on-device decrypt {status}: {phase}")

    dest = Path(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)
    if progress:
        progress("Downloading decrypted IPA from phone worker…")

    def _download() -> Path:
        return api.download_decrypt_artifact(job_id, dest)

    try:
        path = _with_api_env(_download)  # type: ignore[arg-type]
    except Exception as e:
        raise StoreFetchError(f"artifact download failed: {e}") from e
    out = Path(path) if path else dest
    if not out.is_file() or out.stat().st_size < 64:
        raise StoreFetchError("decrypted artifact missing or empty")
    if progress:
        progress(f"On-device decrypt ready → {out.name} ({out.stat().st_size // (1024 * 1024)} MB)")
    return out
