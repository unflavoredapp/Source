"""On-device FairPlay **folder** (iOS 27+) — separate from this script.

Same idea as the app’s ``Documents/FairPlayedWork`` work area:

    Documents/FairPlayedWork/
      manifest.json
      README.txt
      account.json     ← Apple ID session (email; password kept session-only in job)
      inbox/           ← decrypt jobs (adam / version / Apple ID + 2FA)
      work/            ← unpack / mremap staging (like in-app FairPlay)
      out/             ← decrypted IPAs

This folder is **not** the DELvEK app and **not** the a-Shell script.
The script only installs the folder layout and writes Apple ID + jobs into it.
FairPlay decrypt itself runs from that on-device folder on iOS 27+ — never
inside a-Shell, and not by opening the DELvEK app.
"""

from __future__ import annotations

import json
import os
import time
from pathlib import Path
from typing import Any

from . import config, device

MIN_IOS = 27
JOB_KIND = "fairplay-decrypt"
# Match the native app’s FairPlay work directory name.
FOLDER_NAME = "FairPlayedWork"


class FairPlayError(RuntimeError):
    pass


def fairplay_dir() -> Path:
    """Standalone on-device FairPlay folder (sibling under Documents — not the script)."""
    d = config.documents_dir() / FOLDER_NAME
    d.mkdir(parents=True, exist_ok=True)
    for sub in ("inbox", "work", "out"):
        (d / sub).mkdir(parents=True, exist_ok=True)
    return d


def dependency_info() -> dict[str, Any]:
    return {
        "name": "fairplay-on-device",
        "path": f"Documents/{FOLDER_NAME}",
        "minIOS": MIN_IOS,
        "separateFrom": ["a-Shell delvek script", "DELvEK app"],
        "runsInShell": False,
        "runsInDelvekApp": False,
        "engine": "FairPlayedCore / mremap_encrypted (on-device folder)",
        "auth": "GrandSlam SRP + Mac-ADI anisette (trusted-device/SMS 2FA on demand)",
        "note": (
            f"FairPlay lives in Documents/{FOLDER_NAME} on the device. "
            "The boot script signs in via GrandSlam (password only to Apple), "
            "requests a 2FA code when Apple asks, then queues the job. "
            f"Requires iOS {MIN_IOS}+."
        ),
    }


def ensure_folder() -> Path:
    """Install / refresh the on-device FairPlay folder dependency."""
    root = fairplay_dir()
    (root / "manifest.json").write_text(
        json.dumps(dependency_info(), indent=2) + "\n", encoding="utf-8"
    )
    readme = root / "README.txt"
    readme.write_text(
        "\n".join(
            [
                "FairPlay (on-device folder)",
                "==========================",
                "",
                f"Path: Documents/{FOLDER_NAME}",
                f"Requires iOS {MIN_IOS}+.",
                "",
                "This folder is separate from:",
                "  • the a-Shell delvek script",
                "  • the DELvEK / AirShare app",
                "",
                "Layout (same role as in-app FairPlayedWork):",
                "  account.json  — Apple ID used for Store pulls",
                "  inbox/        — decrypt jobs from `delvek`",
                "  work/         — unpack / decrypt staging",
                "  out/          — decrypted IPAs",
                "",
                "Flow: delvek → Decrypt → Apple ID → password →",
                "      GrandSlam sign-in → request 2FA (if needed) → submit code →",
                "      job in inbox/",
                "",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    # Soft-link note under Documents/Delvek so Files users find it from Delvek home.
    try:
        tip = config.delvek_dir() / "fairplay-folder.txt"
        tip.write_text(
            f"FairPlay is not inside Delvek or the script.\n"
            f"On-device folder: Documents/{FOLDER_NAME}\n"
            f"iOS {MIN_IOS}+ only.\n",
            encoding="utf-8",
        )
    except OSError:
        pass
    return root


def write_dependency_marker() -> Path:
    return ensure_folder() / "manifest.json"


def require_ios27(*, known_major: int | None = None) -> int:
    maj = known_major if known_major is not None else device.ios_major()
    if maj is None:
        raise FairPlayError(
            f"On-device FairPlay needs iOS {MIN_IOS}+. "
            "Could not read this device’s iOS version."
        )
    if maj < MIN_IOS:
        raise FairPlayError(
            f"On-device FairPlay is iOS {MIN_IOS}+ only "
            f"(this device reports iOS {maj})."
        )
    return maj


def save_account(*, apple_id: str, password: str, code: str = "") -> Path:
    """Remember Apple ID on the FairPlay folder (password only in the active job)."""
    root = ensure_folder()
    path = root / "account.json"
    prev: dict[str, Any] = {}
    if path.is_file():
        try:
            prev = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            prev = {}
    data = {
        "appleId": apple_id.strip(),
        "updatedAt": int(time.time()),
        "minIOS": MIN_IOS,
        "hasPasswordSession": bool(password),
        "has2FA": bool(code),
        # Do not persist password/code in account.json — only on the job in inbox.
        "note": "Password/2FA ride on inbox jobs only, not this file.",
        **{k: v for k, v in prev.items() if k in ("createdAt",)},
    }
    if "createdAt" not in data:
        data["createdAt"] = data["updatedAt"]
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return path


def build_job(
    *,
    apple_id: str,
    password: str,
    code: str,
    adam_id: str,
    version_id: str,
    version_string: str = "",
    bundle_id: str = "",
    track_name: str = "",
) -> dict[str, Any]:
    email = apple_id.strip()
    if not email or "@" not in email:
        raise FairPlayError("Apple ID email looks empty")
    if not password:
        raise FairPlayError("Apple ID password required")
    if not adam_id or not version_id:
        raise FairPlayError("adamId / versionId required")
    return {
        "v": 1,
        "kind": JOB_KIND,
        "minIOS": MIN_IOS,
        "createdAt": int(time.time()),
        "folder": f"Documents/{FOLDER_NAME}",
        "runsInShell": False,
        "runsInDelvekApp": False,
        "appleId": email,
        "password": password,
        "code": (code or "").strip(),
        "adamId": str(adam_id),
        "versionId": str(version_id),
        "versionString": version_string or "",
        "bundleId": bundle_id or "",
        "trackName": track_name or "",
        "asCode": config.get_as_code() or "",
        "work": f"Documents/{FOLDER_NAME}/work",
        "out": f"Documents/{FOLDER_NAME}/out",
    }


def save_job(job: dict[str, Any]) -> Path:
    root = ensure_folder()
    stamp = int(time.time())
    path = root / "inbox" / f"job-{stamp}.json"
    latest = root / "inbox" / "latest.json"
    blob = json.dumps(job, indent=2) + "\n"
    path.write_text(blob, encoding="utf-8")
    latest.write_text(blob, encoding="utf-8")
    for p in (path, latest):
        try:
            os.chmod(p, 0o600)
        except OSError:
            pass
    return path


def queue(job: dict[str, Any]) -> Path:
    """Write Apple ID job into the FairPlay folder — no app launch, no shell decrypt."""
    save_account(
        apple_id=str(job.get("appleId") or ""),
        password=str(job.get("password") or ""),
        code=str(job.get("code") or ""),
    )
    return save_job(job)
