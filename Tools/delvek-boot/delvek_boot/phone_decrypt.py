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
import shutil
import urllib.error
import urllib.request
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


def artifacts_dir() -> Path:
    raw = (os.environ.get("STORE_BOT_ARTIFACTS_DIR") or "").strip()
    if raw:
        return Path(raw)
    return Path("/opt/unl-license-api/data/artifacts")


def available() -> bool:
    return bool(as_code())


def fetch_worker_status() -> dict:
    """GET ``/v1/worker/status`` for ``STORE_BOT_AS_CODE`` (online / armed / busy)."""
    code = as_code()
    if not code:
        raise StoreFetchError(
            "Set STORE_BOT_AS_CODE to check the phone worker (DB-/MS-/AS- from Delvek)"
        )
    base = decrypt_api_base()
    req = urllib.request.Request(
        f"{base}/v1/worker/status",
        headers={
            "Accept": "application/json",
            "X-AS-Code": code,
            "X-DB-Code": code,
            "X-UnL-Code": code,
            "User-Agent": "delvek-store-bot",
        },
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


def fetch_worker_online_summary() -> dict:
    """GET ``/v1/worker/online`` — fleet counts (no license codes)."""
    base = decrypt_api_base()
    req = urllib.request.Request(
        f"{base}/v1/worker/online",
        headers={"Accept": "application/json", "User-Agent": "delvek-store-bot"},
        method="GET",
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            raw = resp.read().decode("utf-8")
            payload = json.loads(raw) if raw else {}
    except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError, TimeoutError):
        return {}
    return payload if isinstance(payload, dict) else {}


def format_worker_status() -> str:
    """Human status for Telegram ``/worker`` (operator)."""
    from . import ipadecrypt_fetch

    code = as_code()
    mode = ipadecrypt_fetch.decrypt_mode()
    lines = [
        f"Decrypt mode: {mode}",
        f"API: {decrypt_api_base()}",
        f"License: {code or '(unset — STORE_BOT_AS_CODE)'}",
    ]
    if not code:
        lines.append(
            "Status: cannot query — set STORE_BOT_AS_CODE to your Delvek DB-/MS-/AS- code"
        )
        return "\n".join(lines)

    try:
        payload = fetch_worker_status()
    except StoreFetchError as e:
        lines.append(f"Status: query failed — {e}")
        return "\n".join(lines)

    worker = payload.get("worker") if isinstance(payload.get("worker"), dict) else {}
    online = bool(worker.get("online"))
    armed = bool(worker.get("armed"))
    busy = bool(worker.get("busy"))
    pending = payload.get("pendingCount")
    next_job = payload.get("nextJobId")
    status = str(worker.get("status") or "").strip()
    beat = str(worker.get("lastBeatAt") or "").strip()
    ios = str(worker.get("systemVersion") or "").strip()
    app_ver = str(worker.get("version") or "").strip()
    job_id = str(worker.get("jobId") or "").strip()

    if online and armed and not busy:
        state = "ONLINE · armed · idle"
    elif online and armed and busy:
        state = "ONLINE · armed · BUSY"
    elif online and not armed:
        state = "ONLINE · not armed (turn on Website Decrypt Worker)"
    else:
        state = "OFFLINE (open Delvek, arm Website Decrypt Worker, keep app foreground/Wi‑Fi)"

    lines.append(f"Status: {state}")
    # Heartbeat "status" string can lag (Connecting… while already ONLINE, or
    # Synced… after going OFFLINE). Only show when it agrees with online/busy.
    status_l = status.lower()
    show_phone = False
    if status:
        if online and busy:
            show_phone = True
        elif online and not busy and ("synced" in status_l or "armed" in status_l):
            show_phone = True
        elif (not online) and ("not synced" in status_l or "off" in status_l):
            show_phone = True
        elif online and "connecting" in status_l:
            # Mid-arm race — omit; Status line already says ONLINE.
            show_phone = False
        elif (not online) and "synced" in status_l:
            show_phone = False
    if show_phone:
        lines.append(f"Phone: {status}")
    if beat:
        lines.append(f"Last beat: {_format_beat_local(beat)}")
    if ios or app_ver:
        lines.append(
            "Device: "
            + " · ".join(p for p in (f"iOS {ios}" if ios else "", f"app {app_ver}" if app_ver else "") if p)
        )
    if pending is not None:
        lines.append(f"Pending jobs: {pending}")
    if next_job:
        lines.append(f"Next job: {next_job}")
    # Only surface Active job while busy — idle + leftover jobId is a stale beat field.
    if job_id and busy:
        lines.append(f"Active job: {job_id}")
    elif job_id and not busy:
        lines.append(f"Stale job id (ignored): {job_id}")

    fleet = fetch_worker_online_summary()
    if fleet.get("ok"):
        lines.append(
            "Fleet: "
            f"{fleet.get('online', 0)} online · "
            f"{fleet.get('armed', 0)} armed · "
            f"{fleet.get('busy', 0)} busy · "
            f"{fleet.get('idle', 0)} idle"
        )
    lines.append(
        "Note: one license = one worker slot. Phone + JB with the same DB- code "
        "overwrite each other — arm only one, or use a second license."
    )
    if mode != "appstorectl":
        lines.append(
            "Tip: JB AppStoreCTL path needs STORE_BOT_DECRYPT=appstorectl "
            "+ Prefer AppStoreCTL (free apps)."
        )
    else:
        lines.append("Tip: AppStoreCTL mode on — Prefer AppStoreCTL on the JB phone (free apps).")
    return "\n".join(lines)


def _format_beat_local(iso: str) -> str:
    """Show last beat in America/New_York when parseable."""
    text = (iso or "").strip()
    if not text:
        return text
    try:
        from datetime import datetime, timezone
        from zoneinfo import ZoneInfo

        raw = text.replace("Z", "+00:00")
        dt = datetime.fromisoformat(raw)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        local = dt.astimezone(ZoneInfo("America/New_York"))
        return f"{local.strftime('%Y-%m-%d %I:%M:%S %p')} ET ({text})"
    except Exception:
        return text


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
    code = as_code()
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
) -> Path:
    """Queue on-device decrypt; when ``encrypted_ipa`` is set, VPS owns the IPA handoff.

    ``decrypt_via="appstorectl"`` skips the VPS encrypted IPA and asks a jailbroken
    phone worker to install+export via AppStoreCTL (device App Store account).
    """
    if not available():
        raise StoreFetchError(
            "phone decrypt needs STORE_BOT_AS_CODE (DB-/MS-/AS- from Delvek Settings)"
        )
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    via = (decrypt_via or "").strip().lower()
    if via in ("ctl", "jb", "jailbreak", "jbctl"):
        via = "appstorectl"
    ctl = via == "appstorectl"
    bid = str(bundle_id or "").strip()
    if ctl and not bid:
        raise StoreFetchError(
            "AppStoreCTL decrypt needs bundleId (catalog lookup returned none)"
        )
    evid = "".join(ch for ch in str(version_id or "") if ch.isdigit())
    vstr = str(version_string or "").strip()
    if not evid and not ctl:
        evid, latest_label = latest_version(adam)
        if not vstr:
            vstr = latest_label
    if ctl and not evid:
        # API accepts a sentinel for CTL; phone installs catalog current / --evid when set.
        evid = "ctl"
    vps_owned = encrypted_ipa is not None and Path(encrypted_ipa).is_file()
    # CTL always delivers through the VPS Library pull (no phone-initiated upload).
    pull_delivery = vps_owned or ctl
    if progress:
        if ctl:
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
            as_code=as_code(),
            encrypted_ipa_url=None,
            vps_owned=pull_delivery,
            decrypt_via=via or None,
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

    if vps_owned:
        assert encrypted_ipa is not None
        stage_encrypted(job_id, Path(encrypted_ipa), progress=progress)

    if progress:
        if ctl:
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
        done = _with_api_env(_poll)  # type: ignore[arg-type]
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
        phase = str(job.get("phase") or job.get("error") or status or "unknown")
        raise StoreFetchError(f"on-device decrypt {status}: {phase}")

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
        path = _with_api_env(_download)  # type: ignore[arg-type]
    except Exception as e:
        raise StoreFetchError(f"artifact download failed: {e}") from e
    out = Path(path) if path else dest
    if not out.is_file() or out.stat().st_size < 64:
        raise StoreFetchError("decrypted artifact missing or empty")
    if progress:
        progress(f"On-device decrypt ready → {out.name} ({out.stat().st_size // (1024 * 1024)} MB)")
    return out
