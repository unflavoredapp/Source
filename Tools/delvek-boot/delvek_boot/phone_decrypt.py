"""On-device decrypt via armed phone worker — VPS owns IPA + delivery.

FairPlay flow (default):
  1. VPS (ipatool) downloads the encrypted IPA
  2. Bot queues ``/v1/web/decrypt`` and stages the encrypted IPA on the API
  3. Phone pulls encrypted IPA, FairPlay-decrypts only (no Store fetch)
  4. Phone returns decrypted bytes to VPS artifact store
  5. Bot fetches artifact (local disk when same host) and uploads to Telegram

AppStoreCTL flow (jailbreak — ``decrypt_via="appstorectl"``):
  1. Bot queues ``/v1/web/decrypt`` with ``decryptVia=appstorectl`` (no pool login)
  2. JB phone runs appstorectl install+export (device App Store account)
  3. Same Library ``request-pull`` → VPS artifact → Telegram
"""

from __future__ import annotations

import json
import os
import plistlib
import shutil
import urllib.error
import urllib.request
import zipfile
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


def resolve_code(code: str | None = None) -> str:
    """Prefer an explicit loreID (per-chat link), else the process env license."""
    explicit = (code or "").strip().upper()
    if explicit:
        return explicit
    return as_code()


def jb_as_code() -> str:
    """Second license for the jailbreak AppStoreCTL worker (optional)."""
    for key in ("STORE_BOT_JB_AS_CODE", "STORE_BOT_JB_LICENSE"):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            return raw.upper()
    return ""


def decrypt_api_base() -> str:
    for key in ("STORE_BOT_DECRYPT_API", "UNL_DECRYPT_API", "DELVEK_BOOT_DECRYPT_API"):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            return raw.rstrip("/")
    return "https://fairdump.com"


def artifacts_dir() -> Path:
    raw = (os.environ.get("STORE_BOT_ARTIFACTS_DIR") or "").strip()
    if raw:
        return Path(raw)
    return Path("/opt/unl-license-api/data/artifacts")


def available(code: str | None = None) -> bool:
    return bool(resolve_code(code))


def _license_headers(license_code: str) -> dict[str, str]:
    code = (license_code or "").strip().upper()
    headers = {
        "Accept": "application/json",
        "X-AS-Code": code,
        "X-DB-Code": code,
        "X-UnL-Code": code,
        "X-IL-Code": code,
        "X-lore-code": code,
        "X-loreID": code,
        "User-Agent": "delvek-store-bot",
    }
    return headers


def api_accepts_code(code: str) -> bool:
    """True when the decrypt API treats this loreID/license as valid."""
    license_code = (code or "").strip().upper()
    if not license_code:
        return False
    try:
        fetch_worker_status(license_code)
        return True
    except StoreFetchError as e:
        detail = str(e).lower()
        if "invalid_code" in detail:
            return False
        # Transport / 5xx — assume the code shape is fine; let decrypt try.
        return True


def resolve_working_code(preferred: str | None = None) -> tuple[str, str]:
    """Pick the decrypt loreID for this chat.

    Prefers a linked loreID from ``/linklore``, else ``STORE_BOT_AS_CODE``.
    Both must be accepted by the FairDump decrypt API (``IL-`` / ``DB-``).
    Returns ``(code, note)``.
    """
    primary = (preferred or "").strip().upper()
    fallback = as_code()
    if primary:
        return primary, ""
    return fallback, ""


def fetch_worker_status(code: str | None = None) -> dict:
    """GET ``/v1/worker/status`` for a license (online / armed / busy)."""
    license_code = (code or as_code() or "").strip().upper()
    if not license_code:
        raise StoreFetchError(
            "Set STORE_BOT_AS_CODE or /linklore an IL- loreID to check the phone worker"
        )
    base = decrypt_api_base()
    req = urllib.request.Request(
        f"{base}/v1/worker/status",
        headers=_license_headers(license_code),
        method="GET",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            raw = resp.read().decode("utf-8")
            payload = json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        detail = ""
        try:
            detail = e.read().decode("utf-8", errors="replace")
        except Exception:
            detail = e.reason or ""
        raise StoreFetchError(f"worker status HTTP {e.code}: {detail or e.reason}") from e
    except urllib.error.URLError as e:
        raise StoreFetchError(f"worker status failed: {e.reason}") from e
    except json.JSONDecodeError as e:
        raise StoreFetchError(f"worker status bad JSON: {e}") from e
    if not isinstance(payload, dict):
        raise StoreFetchError("worker status: bad response")
    return payload


def _worker_state_label(payload: dict | None, *, error: str | None = None) -> str:
    if error:
        return f"error · {error}"
    if not isinstance(payload, dict):
        return "unknown"
    worker = payload.get("worker") if isinstance(payload.get("worker"), dict) else {}
    online = bool(worker.get("online"))
    armed = bool(worker.get("armed"))
    busy = bool(worker.get("busy"))
    if online and armed and busy:
        return "ONLINE · armed · BUSY"
    if online and armed:
        return "ONLINE · armed · idle"
    if online:
        return "ONLINE · not armed"
    return "OFFLINE"


def format_worker_status(code: str | None = None) -> str:
    """Telegram ``/worker`` — phone worker status (JB line only if configured)."""
    phone_code = resolve_code(code)
    jb_code = jb_as_code()
    linked = bool((code or "").strip()) and phone_code == (code or "").strip().upper()

    if phone_code:
        try:
            phone_line = _worker_state_label(fetch_worker_status(phone_code))
        except StoreFetchError as e:
            phone_line = _worker_state_label(None, error=str(e))
        phone_line = f"{phone_line} · {phone_code}"
        if linked:
            phone_line += " (linked)"
    else:
        phone_line = "unset · link loreID (/linklore) or set STORE_BOT_AS_CODE"

    lines = [f"Phone worker: {phone_line}"]
    # Optional second license for a jailbreak AppStoreCTL phone — omit when unused.
    if jb_code:
        if phone_code and jb_code == phone_code:
            jb_line = "same license as phone · use a second DB- code"
        else:
            try:
                jb_line = _worker_state_label(fetch_worker_status(jb_code))
            except StoreFetchError as e:
                jb_line = _worker_state_label(None, error=str(e))
        lines.append(f"JB worker: {jb_line}")
    return "\n".join(lines)


def _with_api_env(fn: Callable[[], object], *, code: str | None = None) -> object:
    """Point delvek-boot api/config at the store-bot decrypt host + license."""
    license_code = resolve_code(code)
    base = decrypt_api_base()
    prev = {
        "AS_CODE": os.environ.get("AS_CODE"),
        "DELVEK_BOOT_AS_CODE": os.environ.get("DELVEK_BOOT_AS_CODE"),
        "STORE_BOT_DECRYPT_API": os.environ.get("STORE_BOT_DECRYPT_API"),
        "UNL_DECRYPT_API": os.environ.get("UNL_DECRYPT_API"),
        "DELVEK_BOOT_DECRYPT_API": os.environ.get("DELVEK_BOOT_DECRYPT_API"),
    }
    os.environ["AS_CODE"] = license_code
    os.environ["DELVEK_BOOT_AS_CODE"] = license_code
    # Keep config.decrypt_api_base() and phone_decrypt.decrypt_api_base() aligned.
    os.environ["STORE_BOT_DECRYPT_API"] = base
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


def _ipa_version(path: Path | None) -> str:
    if path is None or not Path(path).is_file():
        return ""
    try:
        with zipfile.ZipFile(path) as archive:
            names = [
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2
            ]
            if not names:
                return ""
            info = plistlib.loads(archive.read(names[0]))
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, KeyError):
        return ""
    if not isinstance(info, dict):
        return ""
    return str(info.get("CFBundleShortVersionString") or "").strip()


def latest_version(adam_id: str, *, code: str | None = None) -> tuple[str, str]:
    """Return (versionId/evid, versionString) for the newest known build."""
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    if not adam:
        raise StoreFetchError("missing adam id")

    def _lookup() -> dict:
        return api.store_versions(adam)

    try:
        payload = _with_api_env(_lookup, code=code)  # type: ignore[arg-type]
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


def stage_encrypted(job_id: str, encrypted: Path, *, progress: ProgressFn | None = None) -> None:
    """Stage encrypted IPA for the phone (local copy preferred, HTTP PUT fallback)."""
    job_id = str(job_id or "").strip()
    encrypted = Path(encrypted)
    if not job_id or not encrypted.is_file():
        raise StoreFetchError("cannot stage encrypted IPA")
    dest = artifacts_dir() / f"{job_id}.encrypted.ipa"
    try:
        dest.parent.mkdir(parents=True, exist_ok=True)
        if dest.exists():
            try:
                dest.unlink()
            except OSError:
                pass
        try:
            os.link(encrypted, dest)
        except OSError:
            shutil.copy2(encrypted, dest)
        if progress:
            progress(f"Staged encrypted IPA for phone ({dest.stat().st_size // (1024 * 1024)} MB)")
        return
    except OSError:
        pass
    # Fallback: HTTP PUT to the API (works when artifacts dir is not local).
    url = f"{decrypt_api_base()}/v1/jobs/{job_id}/encrypted"
    code = as_code()
    data = encrypted.read_bytes()
    req = urllib.request.Request(
        url,
        data=data,
        method="PUT",
        headers={
            "Content-Type": "application/octet-stream",
            "Content-Length": str(len(data)),
            "X-AS-Code": code,
            "X-DB-Code": code,
            "X-UnL-Code": code,
            "User-Agent": "delvek-store-bot",
        },
    )
    admin = (os.environ.get("UNL_ADMIN_TOKEN") or os.environ.get("STORE_BOT_ADMIN_TOKEN") or "").strip()
    if admin:
        req.add_header("X-Admin-Token", admin)
    try:
        with urllib.request.urlopen(req, timeout=600) as resp:
            resp.read()
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")[:300]
        raise StoreFetchError(f"stage encrypted failed: HTTP {e.code} {body}") from e
    except urllib.error.URLError as e:
        raise StoreFetchError(f"stage encrypted failed: {e.reason}") from e
    if progress:
        progress(f"Uploaded encrypted IPA to API ({len(data) // (1024 * 1024)} MB)")


def request_pull(job_id: str) -> dict:
    """Tell the phone the VPS wants the decrypted IPA now."""
    # _with_api_env sets AS_CODE to this chat's linked loreID. as_code() prefers
    # STORE_BOT_AS_CODE, which made every linked-phone request-pull return 403.
    code = (os.environ.get("AS_CODE") or as_code() or "").strip().upper()
    url = f"{decrypt_api_base()}/v1/jobs/{job_id}/request-pull"
    req = urllib.request.Request(
        url,
        data=b"{}",
        method="POST",
        headers={
            "Content-Type": "application/json",
            "Accept": "application/json",
            "X-AS-Code": code,
            "X-DB-Code": code,
            "X-UnL-Code": code,
            "User-Agent": "delvek-store-bot",
        },
    )
    admin = (os.environ.get("UNL_ADMIN_TOKEN") or os.environ.get("STORE_BOT_ADMIN_TOKEN") or "").strip()
    if admin:
        req.add_header("X-Admin-Token", admin)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            raw = resp.read().decode("utf-8")
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")[:300]
        raise StoreFetchError(f"request-pull failed: HTTP {e.code} {body}") from e
    except urllib.error.URLError as e:
        raise StoreFetchError(f"request-pull failed: {e.reason}") from e
    except json.JSONDecodeError as e:
        raise StoreFetchError(f"request-pull bad JSON: {e}") from e


def _artifact_ready(job: dict) -> bool:
    """True when the decrypted IPA is on the API (not merely verified on the phone).

    Phone sets ``fileBytes`` + ``verification=clean`` before ``ready_for_pull``.
    That must NOT count as VPS-ready — otherwise the bot bails and ships the
    encrypted IPA while Settings still says “waiting for VPS to grab…”.
    """
    status = str(job.get("status") or "")
    phase = str(job.get("phase") or "")
    meta = job.get("meta") or {}
    if status in ("failed", "cancelled"):
        return False
    if phase in ("ready_for_pull", "awaiting_vps_pull", "pulling", "verifying", "decrypting"):
        return False
    if meta.get("readyForPull") and not meta.get("artifactReady"):
        return False
    if status == "completed" or phase in ("uploaded", "completed"):
        return True
    if meta.get("artifactReady") is True:
        return True
    return False


def _poll_and_pull(
    job_id: str,
    *,
    timeout_s: float,
    progress: ProgressFn | None,
    interval: float = 2.5,
) -> dict:
    """Poll until ready_for_pull, then VPS-request the file, then wait for artifact."""
    import time

    deadline = time.time() + timeout_s
    last: dict = {}
    pull_sent = False
    last_pct_reported = -1
    # Phone self-arms request-pull after FairPlay; bot still arms ASAP as recovery.
    poll_every = min(interval, 0.25)
    while time.time() < deadline:
        last = api.get_decrypt_job(job_id)
        job = last.get("job") or {}
        status = str(job.get("status") or "")
        phase = str(job.get("phase") or "")
        if status in ("failed", "cancelled"):
            return last
        if _artifact_ready(job):
            return last
        # Same-host fast path: phone stream already landed in artifacts/.
        local = artifacts_dir() / f"{job_id}.ipa"
        try:
            if local.is_file() and local.stat().st_size > 64:
                if progress:
                    progress(
                        f"Decrypted IPA landed on VPS "
                        f"({local.stat().st_size // (1024 * 1024)} MB)"
                    )
                meta = dict(job.get("meta") or {})
                meta["artifactReady"] = True
                meta["fileBytes"] = local.stat().st_size
                job = {**job, "status": "completed", "phase": "uploaded", "meta": meta}
                last = {**last, "job": job}
                return last
        except OSError:
            pass
        meta = job.get("meta") or {}
        ready = phase in ("ready_for_pull", "awaiting_vps_pull", "pulling") or bool(
            meta.get("readyForPull")
        ) or bool(meta.get("pullRequestedAt"))
        if ready:
            if progress and not pull_sent:
                progress("VPS grabbing decrypted IPA from phone Library…")
            try:
                request_pull(job_id)
                pull_sent = True
                poll_every = 0.25
            except StoreFetchError as e:
                # Phone may not be awaiting yet; keep watching for the Library serve.
                if progress:
                    progress(f"VPS grab retry: {e}")
                pull_sent = False
                poll_every = 0.35
            if progress and pull_sent:
                pct_raw = meta.get("uploadPercent")
                try:
                    pct = int(float(pct_raw)) if pct_raw is not None else None
                except (TypeError, ValueError):
                    pct = None
                if pct is not None and pct != last_pct_reported and pct >= 0:
                    last_pct_reported = pct
                    progress(
                        f"VPS grabbing decrypted IPA from phone Library… {pct}%"
                    )
        time.sleep(poll_every)
    raise api.APIError(
        "decrypt timed out waiting for VPS Library pull",
        body=last,
    )


def take_local_artifact(job_id: str, dest: Path) -> Path | None:
    """If VPS shares the API artifacts dir, hard-link (or copy) without HTTP."""
    src = artifacts_dir() / f"{job_id}.ipa"
    try:
        if src.is_file() and src.stat().st_size > 64:
            dest.parent.mkdir(parents=True, exist_ok=True)
            if dest.exists():
                try:
                    dest.unlink()
                except OSError:
                    pass
            try:
                os.link(src, dest)
            except OSError:
                shutil.copy2(src, dest)
            return dest
    except OSError:
        return None
    return None


def recover_ready_pulls(*, progress: ProgressFn | None = None) -> list[str]:
    """Re-issue request-pull for jobs left at ready_for_pull after a bot/API restart."""
    code = as_code()
    if not code:
        return []
    recovered: list[str] = []
    try:
        req = urllib.request.Request(
            f"{decrypt_api_base()}/v1/jobs/pending",
            headers={
                "Accept": "application/json",
                "X-AS-Code": code,
                "X-DB-Code": code,
                "X-UnL-Code": code,
                "User-Agent": "delvek-store-bot",
            },
        )
        with urllib.request.urlopen(req, timeout=20) as resp:
            raw = resp.read().decode("utf-8")
            payload = json.loads(raw) if raw else {}
    except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError, TimeoutError):
        payload = {}

    art = artifacts_dir()
    candidates: set[str] = set()
    try:
        for path in art.glob("job_*.encrypted.ipa"):
            candidates.add(path.name.split(".", 1)[0])
        for path in art.glob("job_*.ipa"):
            name = path.name
            if ".encrypted." in name:
                continue
            if name.endswith(".ipa"):
                candidates.add(name[: -len(".ipa")])
    except OSError:
        pass
    for item in (payload.get("items") or []) if isinstance(payload, dict) else []:
        if isinstance(item, dict) and item.get("id"):
            candidates.add(str(item["id"]))

    def _scan() -> list[str]:
        out: list[str] = []
        for job_id in sorted(candidates):
            try:
                last = api.get_decrypt_job(job_id)
            except Exception:
                continue
            job = (last.get("job") or {}) if isinstance(last, dict) else {}
            if str(job.get("code") or "").upper() != code.upper():
                continue
            phase = str(job.get("phase") or "")
            meta = job.get("meta") or {}
            status = str(job.get("status") or "")
            if status in ("completed", "failed", "cancelled"):
                continue
            ready = phase in ("ready_for_pull", "awaiting_vps_pull", "pulling") or bool(
                meta.get("readyForPull")
            )
            if not ready:
                continue
            if meta.get("artifactReady") or _artifact_ready(job):
                continue
            try:
                request_pull(job_id)
                out.append(job_id)
                if progress:
                    progress(f"Recovered VPS pull for {job_id}")
            except StoreFetchError as e:
                if progress:
                    progress(f"Recover pull {job_id}: {e}")
        return out

    try:
        recovered = _with_api_env(_scan)  # type: ignore[arg-type]
    except Exception as e:
        if progress:
            progress(f"Recover scan failed: {e}")
        return []
    return list(recovered) if isinstance(recovered, list) else []


def decrypt(
    adam_id: str,
    dest: Path,
    *,
    progress: ProgressFn | None = None,
    track_name: str | None = None,
    timeout_s: float = 1800.0,
    encrypted_ipa: Path | None = None,
    version_id: str | None = None,
    version_string: str | None = None,
    bundle_id: str | None = None,
    decrypt_via: str | None = None,
    testflight_invite: str | None = None,
    platform: str | None = None,
    code: str | None = None,
    meta_out: dict | None = None,
) -> Path:
    """Queue on-device decrypt; when ``encrypted_ipa`` is set, VPS owns the IPA handoff.

    ``decrypt_via="appstorectl"`` skips the VPS encrypted IPA and asks a jailbroken
    phone worker to install+export via AppStoreCTL (device App Store account).
    ``code`` selects a linked loreID for this chat; otherwise ``STORE_BOT_AS_CODE``.
    """
    license_code = resolve_code(code)
    if not license_code:
        raise StoreFetchError(
            "phone decrypt needs a linked loreID (/linklore) or STORE_BOT_AS_CODE"
        )
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    via = (decrypt_via or "").strip().lower()
    if via in ("ctl", "jb", "jailbreak", "jbctl"):
        via = "appstorectl"
    if via in ("tf",):
        via = "testflight"
    ctl = via == "appstorectl"
    testflight = via == "testflight"
    invite = str(testflight_invite or "").strip()
    if testflight and "testflight.apple.com/join/" not in invite.lower():
        raise StoreFetchError("TestFlight decrypt needs the invite link")
    bid = str(bundle_id or "").strip()
    if ctl and not bid:
        raise StoreFetchError(
            "AppStoreCTL decrypt needs bundleId (catalog lookup returned none)"
        )
    evid = "".join(ch for ch in str(version_id or "") if ch.isdigit())
    vstr = str(version_string or "").strip()
    ipa_version = _ipa_version(encrypted_ipa) if encrypted_ipa is not None else ""
    if not vstr and ipa_version:
        # Keep the version inside the IPA. The iPhone catalog version is often different.
        vstr = ipa_version
    if testflight and not evid:
        evid = "testflight"
    if not evid and not ctl and not testflight and not ipa_version:
        evid, latest_label = latest_version(adam, code=license_code)
        if not vstr:
            vstr = latest_label
    if ctl and not evid:
        # API accepts a sentinel for CTL; phone installs catalog current / --evid when set.
        evid = "ctl"
    vps_owned = encrypted_ipa is not None and Path(encrypted_ipa).is_file()
    # CTL always delivers through the VPS Library pull (no phone-initiated upload).
    pull_delivery = vps_owned or ctl or testflight
    if progress:
        if testflight:
            kind = "TestFlight beta → phone decrypt"
        elif ctl:
            kind = "AppStoreCTL (JB) → VPS grab"
        elif vps_owned:
            kind = "VPS IPA → phone decrypt"
        else:
            kind = "on-device decrypt"
        progress(
            f"Queuing {kind} {adam}"
            + (f" · {bid}" if bid else "")
            + (f" · {vstr}" if vstr else "")
            + (f" · evid {evid}" if evid and evid != "ctl" else "")
            + "…"
        )

    def _queue() -> dict:
        return api.web_decrypt(
            adam_id=adam,
            version_id=evid or None,
            track_name=track_name,
            version_string=vstr or None,
            bundle_id=bid or None,
            as_code=license_code,
            encrypted_ipa_url=None,
            vps_owned=pull_delivery,
            decrypt_via=via or None,
            testflight_invite=invite or None,
            platform=(platform or "").strip() or None,
        )

    try:
        queued = _with_api_env(_queue, code=license_code)  # type: ignore[arg-type]
    except api.APIError as e:
        raise StoreFetchError(f"queue failed: {e}") from e
    if not isinstance(queued, dict):
        raise StoreFetchError("queue failed: bad response")
    job = queued.get("job") or {}
    job_id = str(job.get("id") or "").strip()
    if not job_id:
        raise StoreFetchError(f"queue failed: {queued.get('error') or queued.get('message') or queued}")
    if isinstance(meta_out, dict):
        meta_out["jobId"] = job_id
        meta_out["loreCode"] = license_code

    if vps_owned:
        assert encrypted_ipa is not None
        stage_encrypted(job_id, Path(encrypted_ipa), progress=progress)

    if progress:
        if testflight:
            progress(f"Job {job_id} — waiting for phone TestFlight download…")
        elif ctl:
            progress(f"Job {job_id} — waiting for JB AppStoreCTL…")
        elif vps_owned:
            progress(f"Job {job_id} — waiting for phone FairPlay…")
        else:
            progress(f"Job {job_id} — waiting for phone worker…")

    def _poll() -> dict:
        if pull_delivery:
            return _poll_and_pull(job_id, timeout_s=timeout_s, progress=progress)
        return api.poll_decrypt(job_id, timeout_s=timeout_s, interval=2.5)

    try:
        done = _with_api_env(_poll, code=license_code)  # type: ignore[arg-type]
    except api.APIError as e:
        raise StoreFetchError(f"poll failed: {e}") from e
    if not isinstance(done, dict):
        raise StoreFetchError("poll failed: bad response")
    job = done.get("job") or {}
    status = str(job.get("status") or "")
    dest = Path(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)

    local = take_local_artifact(job_id, dest)
    if local is not None:
        if progress:
            progress(
                f"VPS has decrypted IPA → {local.name} "
                f"({local.stat().st_size // (1024 * 1024)} MB)"
            )
        return local

    if status != "completed" and not _artifact_ready(job):
        detail = str(job.get("error") or job.get("phase") or status or "unknown")
        raise StoreFetchError(f"on-device decrypt {status}: {detail}")

    if progress:
        progress("VPS fetching decrypted IPA…" if vps_owned else "Downloading decrypted IPA…")

    local = take_local_artifact(job_id, dest)
    if local is not None:
        if progress:
            progress(
                f"VPS has decrypted IPA → {local.name} "
                f"({local.stat().st_size // (1024 * 1024)} MB)"
            )
        return local

    def _download() -> Path:
        return api.download_decrypt_artifact(job_id, dest)

    try:
        path = _with_api_env(_download, code=license_code)  # type: ignore[arg-type]
    except Exception as e:
        raise StoreFetchError(f"artifact download failed: {e}") from e
    out = Path(path) if path else dest
    if not out.is_file() or out.stat().st_size < 64:
        raise StoreFetchError("decrypted artifact missing or empty")
    if progress:
        progress(f"On-device decrypt ready → {out.name} ({out.stat().st_size // (1024 * 1024)} MB)")
    return out
