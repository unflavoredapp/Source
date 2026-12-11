"""OTA install helpers — palera genPlist + itms-services / VPS stage."""

from __future__ import annotations

import os
import subprocess
import urllib.parse
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

from . import api, config
from .repo import SourceApp


@dataclass
class InstallPlan:
    mode: str  # "https-direct" | "staged"
    ipa_url: str
    manifest_url: str
    itms: str
    local_ipa: Path | None = None
    stage: dict | None = None


def gen_plist_url(*, bundle_id: str, name: str, version: str, fetch_url: str) -> str:
    qs = urllib.parse.urlencode(
        {
            "bundleid": bundle_id,
            "name": name,
            "version": version,
            "fetchurl": fetch_url,
        }
    )
    return f"https://api.palera.in/genPlist?{qs}"


def itms_url(manifest_https: str) -> str:
    return "itms-services://?action=download-manifest&url=" + urllib.parse.quote(
        manifest_https, safe=""
    )


def is_https(url: str | None) -> bool:
    return bool(url) and url.lower().startswith("https://")


def safe_filename(app: SourceApp) -> str:
    base = f"{app.bundle}-{app.version}".replace("/", "_").replace(" ", "_")
    return f"{base}.ipa"


Progress = Callable[[str], None]


def prepare_install(app: SourceApp, *, progress: Progress | None = None) -> InstallPlan:
    """HTTPS downloadURL → genPlist; otherwise download + VPS stage."""
    log = progress or (lambda _m: None)
    dl = app.download_url

    if is_https(dl):
        log(f"HTTPS IPA in feed — wrapping with palera genPlist")
        manifest = gen_plist_url(
            bundle_id=app.bundle,
            name=app.name,
            version=app.version,
            fetch_url=dl or "",
        )
        return InstallPlan(
            mode="https-direct",
            ipa_url=dl or "",
            manifest_url=manifest,
            itms=itms_url(manifest),
        )

    if not dl:
        raise RuntimeError("This app has no downloadURL in the feed")

    dest = config.out_dir() / safe_filename(app)
    log(f"Downloading IPA → {dest.name}")
    api.download_file(
        dl,
        dest,
        progress=lambda done, total: log(
            f"  … {done // (1024 * 1024)} MiB"
            + (f" / {total // (1024 * 1024)} MiB" if total else "")
        )
        if done % (1024 * 1024 * 4) < 256 * 1024
        else None,
    )
    log("Staging IPA on VPS (HTTPS)…")
    stage = api.stage_ipa(
        dest,
        bundle_id=app.bundle,
        version=app.version,
        name=app.name,
    )
    ipa_url = str(stage.get("ipaUrl") or stage.get("ipa_url") or "")
    manifest = str(
        stage.get("manifestUrl")
        or stage.get("manifest_url")
        or ""
    )
    if not manifest and ipa_url:
        manifest = gen_plist_url(
            bundle_id=app.bundle,
            name=app.name,
            version=app.version,
            fetch_url=ipa_url,
        )
    itms = str(stage.get("itms") or "") or (itms_url(manifest) if manifest else "")
    if not ipa_url or not itms:
        raise RuntimeError(f"stage response incomplete: {stage}")
    return InstallPlan(
        mode="staged",
        ipa_url=ipa_url,
        manifest_url=manifest,
        itms=itms,
        local_ipa=dest,
        stage=stage,
    )


def prepare_local_ipa_install(
    ipa_path: Path,
    *,
    bundle_id: str,
    version: str,
    name: str,
    progress: Progress | None = None,
) -> InstallPlan:
    log = progress or (lambda _m: None)
    log("Staging local IPA on VPS…")
    stage = api.stage_ipa(
        ipa_path,
        bundle_id=bundle_id,
        version=version,
        name=name,
    )
    ipa_url = str(stage.get("ipaUrl") or stage.get("ipa_url") or "")
    manifest = str(stage.get("manifestUrl") or stage.get("manifest_url") or "")
    if not manifest and ipa_url:
        manifest = gen_plist_url(
            bundle_id=bundle_id, name=name, version=version, fetch_url=ipa_url
        )
    itms = str(stage.get("itms") or "") or itms_url(manifest)
    return InstallPlan(
        mode="staged",
        ipa_url=ipa_url,
        manifest_url=manifest,
        itms=itms,
        local_ipa=ipa_path,
        stage=stage,
    )


def try_open(url: str) -> bool:
    """Best-effort open in a-Shell / Safari."""
    for argv in (
        ["open", url],
        ["xdg-open", url],
    ):
        try:
            subprocess.run(argv, check=False, timeout=15)
            return True
        except (FileNotFoundError, OSError, subprocess.TimeoutExpired):
            continue
    # a-Shell sometimes exposes open via os.system
    try:
        rc = os.system(f"open '{url}'")
        return rc == 0
    except OSError:
        return False
