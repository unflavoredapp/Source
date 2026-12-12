"""On-device FairPlay folder (iOS 27+) — not executed inside a-Shell.

FairPlay (`mremap_encrypted` / JIT) lives in a **folder on the device**:

    Documents/Delvek/fairplay/
      manifest.json   ← dependency record (min iOS 27, host = DELvEK)
      README.txt
      inbox/          ← Apple ID jobs written by this shell
      out/            ← decrypted IPA notes from native DELvEK

a-Shell only:
  1. Ensures that folder exists
  2. Collects Apple ID + password + 2FA
  3. Drops a job into ``inbox/`` and wakes native DELvEK

DELvEK (signed, iOS 27+) reads the job and runs FairPlayedCore. Nothing
FairPlay-related executes inside the a-Shell sandbox.
"""

from __future__ import annotations

import json
import os
import subprocess
import time
from pathlib import Path
from typing import Any

from . import config, device

MIN_IOS = 27
JOB_KIND = "fairplay-decrypt"
CLIP_MARKER = "DELVEK_FAIRPLAY_JOB_V1"
HANDOFF_URLS = (
    "delvek://fairplay",
    "airshare://fairplay",
    "bambooapp://fairplay",
)


class FairPlayError(RuntimeError):
    pass


def fairplay_dir() -> Path:
    """On-device FairPlay home — Documents/Delvek/fairplay."""
    d = config.delvek_dir() / "fairplay"
    d.mkdir(parents=True, exist_ok=True)
    (d / "inbox").mkdir(parents=True, exist_ok=True)
    (d / "out").mkdir(parents=True, exist_ok=True)
    return d


def dependency_info() -> dict[str, Any]:
    return {
        "name": "fairplay-on-device",
        "path": "Documents/Delvek/fairplay",
        "minIOS": MIN_IOS,
        "runsIn": "native-DELvEK",
        "runsInShell": False,
        "engine": "FairPlayedCore / mremap_encrypted",
        "auth": "Apple ID + password + 2FA",
        "note": (
            "FairPlay does not run in a-Shell. The shell writes jobs into this "
            f"folder; DELvEK on iOS {MIN_IOS}+ performs Store auth + decrypt."
        ),
    }


def ensure_folder() -> Path:
    """Create the on-device FairPlay folder + manifest (install dependency)."""
    root = fairplay_dir()
    manifest = root / "manifest.json"
    manifest.write_text(json.dumps(dependency_info(), indent=2) + "\n", encoding="utf-8")
    readme = root / "README.txt"
    if not readme.is_file():
        readme.write_text(
            "\n".join(
                [
                    "DELvEK FairPlay (on-device)",
                    "==========================",
                    "",
                    f"Requires iOS {MIN_IOS}+.",
                    "This folder holds FairPlay decrypt jobs for native DELvEK.",
                    "Nothing here runs inside a-Shell.",
                    "",
                    "inbox/  — jobs from `delvek` (Apple ID + password + 2FA)",
                    "out/    — results written by DELvEK after FairPlay",
                    "",
                    "Flow: delvek → Decrypt → Apple ID → 2FA → DELvEK opens → FairPlay",
                    "",
                ]
            ),
            encoding="utf-8",
        )
    return root


# Back-compat name used by install/update.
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
        "folder": "Documents/Delvek/fairplay",
        "runsInShell": False,
        "appleId": email,
        "password": password,
        "code": (code or "").strip(),
        "adamId": str(adam_id),
        "versionId": str(version_id),
        "versionString": version_string or "",
        "bundleId": bundle_id or "",
        "trackName": track_name or "",
        "asCode": config.get_as_code() or "",
    }


def inbox_dir() -> Path:
    return ensure_folder() / "inbox"


def save_job(job: dict[str, Any]) -> Path:
    """Write job into the on-device FairPlay inbox (not executed here)."""
    root = ensure_folder()
    stamp = int(time.time())
    path = root / "inbox" / f"job-{stamp}.json"
    path.write_text(json.dumps(job), encoding="utf-8")
    # Latest pointer for DELvEK / pasteboard consumers.
    latest = root / "inbox" / "latest.json"
    latest.write_text(json.dumps(job), encoding="utf-8")
    for p in (path, latest):
        try:
            os.chmod(p, 0o600)
        except OSError:
            pass
    return path


def clear_latest_secrets() -> None:
    latest = fairplay_dir() / "inbox" / "latest.json"
    try:
        if latest.is_file():
            data = json.loads(latest.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                data["password"] = ""
                data["code"] = ""
                latest.write_text(json.dumps(data), encoding="utf-8")
    except (OSError, json.JSONDecodeError):
        pass


def _set_pasteboard(text: str) -> bool:
    payload = f"{CLIP_MARKER}\n{text}"
    for argv in (
        ["pbcopy"],
        ["clipboard", "set"],
    ):
        try:
            subprocess.run(
                argv,
                input=payload,
                text=True,
                check=True,
                timeout=8,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            return True
        except (FileNotFoundError, OSError, subprocess.SubprocessError):
            continue
    return False


def handoff(job: dict[str, Any]) -> tuple[Path, str | None]:
    """Drop job into Documents/Delvek/fairplay/inbox and wake DELvEK."""
    path = save_job(job)
    clipped = _set_pasteboard(json.dumps(job))
    opened = None
    from . import ota

    for url in HANDOFF_URLS:
        if ota.try_open(url):
            opened = url
            break
    if not clipped and opened is None:
        raise FairPlayError(
            "FairPlay job is in Documents/Delvek/fairplay/inbox — open DELvEK "
            f"on this iOS {MIN_IOS}+ device to run it ({path.name}). "
            "FairPlay does not run in the shell."
        )
    return path, opened
