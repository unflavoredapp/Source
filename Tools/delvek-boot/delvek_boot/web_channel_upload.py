"""Upload finished website decrypts to the same Telegram channel the bot uses."""

from __future__ import annotations

import json
import os
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

from . import channel_cache
from . import tg_user_send
from .tgstore import (
    branded_ipa_name,
    fetch_app_icon,
    ipa_platform_label,
    lookup_app_card,
    build_result_caption,
    result_card_keyboard,
)

_LOCK = threading.Lock()
_STARTED = False


def _license_db() -> Path:
    raw = (os.environ.get("IPALORE_LICENSE_DB") or "").strip()
    if raw:
        return Path(raw)
    data_dir = (os.environ.get("UNL_DATA_DIR") or "").strip()
    if data_dir:
        return Path(data_dir) / "licenses.json"
    return Path("/opt/unl-license-api/data/licenses.json")


def _artifacts_dir() -> Path:
    raw = (os.environ.get("IPALORE_ARTIFACTS") or "").strip()
    if raw:
        return Path(raw)
    return _license_db().parent / "artifacts"


def state_path(root: Path) -> Path:
    return Path(root) / "xip" / "web_channel_uploads.json"


def _load_state(root: Path) -> dict:
    path = state_path(root)
    if not path.is_file():
        return {"jobs": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {"jobs": {}}
    jobs = data.get("jobs") if isinstance(data, dict) else {}
    return {"jobs": jobs if isinstance(jobs, dict) else {}}


def _save_state(root: Path, data: dict) -> None:
    path = state_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(path)


def _ipa_bundle(artifact: Path) -> str:
    try:
        import plistlib
        import zipfile

        with zipfile.ZipFile(artifact) as archive:
            names = [
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2
            ]
            if not names:
                return ""
            info = plistlib.loads(archive.read(names[0]))
    except Exception:
        return ""
    if not isinstance(info, dict):
        return ""
    return str(info.get("CFBundleIdentifier") or "").strip()


def _platform_label(meta: dict, artifact: Path) -> str:
    labeled = ipa_platform_label(artifact)
    if labeled:
        return labeled
    platform = str(meta.get("platform") or "").strip().lower()
    return {
        "appletv": "tvOS",
        "tvos": "tvOS",
        "visionos": "visionOS",
        "ipad": "iPadOS",
        "ipados": "iPadOS",
        "watchos": "watchOS",
        "watch": "watchOS",
        "testflight": "TestFlight",
    }.get(platform, "")


def _elapsed_s(job: dict) -> float | None:
    def parse(value: object) -> float | None:
        text = str(value or "").strip()
        if not text:
            return None
        try:
            return datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
        except ValueError:
            return None

    start = parse(job.get("createdAt"))
    end = parse(job.get("updatedAt"))
    if start is None or end is None or end < start:
        return None
    return end - start


def pending_web_jobs(license_db: Path | None = None, artifacts: Path | None = None) -> list[dict]:
    """Completed website decrypts that still have an IPA on disk."""
    db_path = license_db or _license_db()
    artifact_dir = artifacts or _artifacts_dir()
    try:
        raw = json.loads(db_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return []
    jobs = raw.get("jobs") if isinstance(raw, dict) else {}
    if not isinstance(jobs, dict):
        return []
    rows = []
    for job in jobs.values():
        if not isinstance(job, dict):
            continue
        meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
        if str(job.get("source") or "") != "web" and not meta.get("web"):
            continue
        if str(job.get("status") or "") != "completed":
            continue
        job_id = str(job.get("id") or "").strip()
        artifact = artifact_dir / f"{job_id}.ipa"
        if not job_id or not artifact.is_file():
            continue
        rows.append(job)
    rows.sort(key=lambda job: str(job.get("updatedAt") or job.get("createdAt") or ""))
    return rows


def log_token(job_id: str) -> str:
    return "".join(ch for ch in str(job_id or "") if ch.isalnum())[:24]


def save_web_decrypt_log(root: Path, job: dict) -> str:
    """Save the job history under the same token the channel Logs button uses."""
    job_id = str(job.get("id") or "")
    token = log_token(job_id)
    if not token:
        return ""
    meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
    requester = meta.get("requester") if isinstance(meta.get("requester"), dict) else {}
    lines = [
        f"job:{job_id}",
        f"app:{meta.get('trackName') or ''}",
        f"version:{meta.get('versionString') or ''}",
        f"requester:{requester.get('username') or requester.get('userId') or 'no Telegram account stored'}",
        f"ip:{requester.get('ip') or ''}",
    ]
    for row in job.get("history") or []:
        if isinstance(row, dict) and row.get("message"):
            lines.append(str(row.get("message")))
    path = Path(root) / "decrypt-logs" / f"{token}.txt"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines).strip() + "\n", encoding="utf-8")
    return token


def _artwork_url(meta: dict) -> str:
    url = str(meta.get("artworkUrl") or "").strip()
    if url.startswith("http"):
        return url
    adam = "".join(ch for ch in str(meta.get("adamId") or "") if ch.isdigit())
    if not adam:
        return ""
    card = lookup_app_card(adam, "us")
    return str(card.get("artworkUrl") or "").strip()


def _paint(token: str, channel_id, message_id: int, caption: str, keyboard: dict) -> None:
    if not token or not message_id:
        return
    payload = {
        "chat_id": channel_id,
        "message_id": int(message_id),
        "caption": caption,
        "parse_mode": "HTML",
        "reply_markup": keyboard,
    }
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/editMessageCaption",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        resp.read()


def upload_one(job: dict, *, root: Path, token: str = "") -> dict:
    """Upload one completed web decrypt, or reuse the channel copy already stored."""
    meta = job.get("meta") if isinstance(job.get("meta"), dict) else {}
    job_id = str(job.get("id") or "")
    artifact = _artifacts_dir() / f"{job_id}.ipa"
    size = artifact.stat().st_size
    adam = str(meta.get("adamId") or "").strip()
    if not adam.lower().startswith("tf-"):
        adam = "".join(ch for ch in adam if ch.isdigit())
    version = str(meta.get("versionString") or "").strip()
    if not version and str(meta.get("decryptVia") or "").strip().lower() == "testflight":
        version = "TestFlight beta"
    lock = channel_cache.upload_lock(adam, version, root=root) if adam and version else None
    if lock:
        lock.acquire()
    try:
        cached = tg_user_send.posted_channel_cache(adam, version, root=root) if adam and version else None
        if cached:
            return {
                "status": "cached",
                "channelId": cached.get("channelId"),
                "messageId": cached.get("messageId"),
            }
        if not tg_user_send.available(root):
            raise RuntimeError("Telegram channel upload is not configured")
        if size > tg_user_send.max_attach_bytes(root):
            return {"status": "too_large", "bytes": size}
        app_name = str(meta.get("trackName") or "").strip()
        platform = _platform_label(meta, artifact)
        display = branded_ipa_name(
            app_name=app_name,
            version=version,
            fallback=str(meta.get("fileName") or artifact.name),
            platform=platform,
        )
        bundle_id = str(meta.get("bundleId") or "").strip() or _ipa_bundle(artifact)
        store_url = str(meta.get("storeUrl") or "").strip()
        invite = str(meta.get("testflightInvite") or "").strip()
        if invite and not store_url:
            store_url = invite if invite.lower().startswith("http") else "https://" + invite
        elif adam and not adam.lower().startswith("tf-") and not store_url:
            store_url = f"https://apps.apple.com/app/id{adam}"
        caption = build_result_caption(
            bundle_id=bundle_id,
            version=version,
            min_os=str(meta.get("minimumOsVersion") or meta.get("minOs") or "").strip(),
            store_url=store_url,
            elapsed_s=_elapsed_s(job),
            platform=platform,
            ipa=artifact,
            adam=adam,
            evid=str(meta.get("versionId") or meta.get("evid") or ""),
        )
        log_id = save_web_decrypt_log(root, job)
        keyboard = result_card_keyboard(store_url=store_url, log_id=log_id or job_id)
        icon = fetch_app_icon(_artwork_url(meta), Path(root) / "out" / "icons" / f"{adam or job_id}.jpg")
        if icon is None:
            from .tgstore import ipa_icon_file

            icon = ipa_icon_file(artifact, Path(root) / "out" / "icons" / f"{adam or job_id}.png")
        channel_id, message_id = tg_user_send.upload_to_channel(
            artifact,
            display_name=display,
            thumb=icon,
            root=root,
            caption=caption,
        )
        try:
            from .channel_site import publish_file

            publish_file(
                chat_id=str(channel_id),
                message_id=int(message_id),
                file_name=display,
                source=artifact,
                caption=caption,
                title=app_name,
                version=version,
                bundle_id=bundle_id,
                track_id=adam,
            )
        except Exception as exc:  # noqa: BLE001 — channel upload already succeeded
            print(f"website publish failed for {job_id}: {exc}", flush=True)
        keyboard = result_card_keyboard(
            store_url=store_url,
            log_id=log_id or job_id,
            patch_message_id=int(message_id),
        )
        try:
            _paint(token, channel_id, int(message_id), caption, keyboard)
        except Exception as exc:  # noqa: BLE001 — the file is already in the channel
            print(f"web channel caption failed for {job_id}: {exc}", flush=True)
        if adam and version:
            channel_cache.store(
                adam=adam,
                version=version,
                channel_id=channel_id,
                message_id=int(message_id),
                display_name=display,
                file_size=size,
                track_name=app_name,
                bundle_id=bundle_id,
                store_url=store_url,
                log_id=log_id or job_id,
                root=root,
            )
        return {"status": "uploaded", "channelId": channel_id, "messageId": int(message_id)}
    finally:
        if lock:
            lock.release()


def pump_once(*, root: Path, token: str = "") -> dict | None:
    """Upload the oldest website decrypt that is not in the channel yet."""
    with _LOCK:
        state = _load_state(root)
        done = state["jobs"]
        for job in pending_web_jobs():
            job_id = str(job.get("id") or "")
            previous = done.get(job_id) if isinstance(done.get(job_id), dict) else {}
            if previous.get("status") in ("uploaded", "cached", "too_large"):
                continue
            retry_at = float(previous.get("retryAt") or 0)
            if retry_at and time.time() < retry_at:
                continue
            try:
                result = upload_one(job, root=root, token=token)
            except Exception as exc:  # noqa: BLE001 — keep the bot polling
                attempts = int(previous.get("attempts") or 0) + 1
                done[job_id] = {
                    "status": "failed",
                    "attempts": attempts,
                    "error": str(exc)[:240],
                    "retryAt": time.time() + min(900, 30 * attempts),
                }
                _save_state(root, state)
                print(f"web channel upload failed for {job_id}: {exc}", flush=True)
                return done[job_id]
            done[job_id] = {**result, "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
            _save_state(root, state)
            print(
                f"web channel {result.get('status')} {job_id} message {result.get('messageId')}",
                flush=True,
            )
            if result.get("status") == "cached":
                continue
            return done[job_id]
    return None


def start_background(*, root: Path, token: str) -> None:
    global _STARTED
    if _STARTED:
        return
    _STARTED = True

    def loop() -> None:
        while True:
            try:
                pump_once(root=root, token=token)
            except Exception as exc:  # noqa: BLE001
                print(f"web channel upload loop: {exc}", flush=True)
            time.sleep(8)

    threading.Thread(target=loop, name="web-channel-upload", daemon=True).start()
