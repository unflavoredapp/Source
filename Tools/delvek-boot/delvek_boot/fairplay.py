"""On-device FairPlay **folder** (iOS 27+) — separate from this script.

Same idea as the app’s ``Documents/FairPlayedWork`` work area:

    Documents/FairPlayedWork/
      manifest.json
      README.txt
      account.json     ← Apple ID + GrandSlam session (adsid/GsIdmsToken keychain;
                          password never stored here)
      credentials.json ← Apple ID email + password (chmod 600; home Apple ID screen)
      deps/            ← InAppPurchase.dylib + fp-run + anisette.json
      inbox/           ← decrypt jobs (adam / version / Apple ID + 2FA)
      work/            ← unpack / mremap staging (like in-app FairPlay)
      out/             ← decrypted IPAs

This folder is **not** the DELvEK app. After ``delvek`` queues a job, it runs
``fprun.process_job`` which Store-downloads the IPA and builds/launches
``deps/fp-run`` from bundled FairPlayedCore (``runsInShell`` True). Decrypt
never opens DELvEK and never uses decrypt.team on iOS 27+.
"""

from __future__ import annotations

import hashlib
import json
import os
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from . import config, device

MIN_IOS = 27
JOB_KIND = "fairplay-decrypt"
# Match the native app’s FairPlay work directory name.
FOLDER_NAME = "FairPlayedWork"
ACCOUNT_NAME = "account.json"
CREDENTIALS_NAME = "credentials.json"

IAP_DYLIB = "InAppPurchase.dylib"
IAP_SHA256 = "74e6ea78541858bccc84a8742286bba57b78e1820ca5110f03fe04cc5afb4b2a"
ANISETTE_JSON = "anisette.json"
ANISETTE_GATEWAYS = (
    "https://fairdump.com/anisette",
    "https://delvek.bot/anisette",
    "https://airshare.lol/anisette",
    "https://delvek.net/anisette",
)


class FairPlayError(RuntimeError):
    pass


def fairplay_dir() -> Path:
    """Standalone on-device FairPlay folder (sibling under Documents — not the script)."""
    d = config.documents_dir() / FOLDER_NAME
    d.mkdir(parents=True, exist_ok=True)
    for sub in ("inbox", "work", "out", "deps"):
        (d / sub).mkdir(parents=True, exist_ok=True)
    return d


def deps_dir() -> Path:
    d = fairplay_dir() / "deps"
    d.mkdir(parents=True, exist_ok=True)
    return d


def iap_dylib_path() -> Path:
    return deps_dir() / IAP_DYLIB


def iap_cdn_urls() -> list[str]:
    if os.environ.get("DELVEK_IAP_URLS"):
        return os.environ["DELVEK_IAP_URLS"].split()
    return [
        "https://fairdump.com/boot/deps/InAppPurchase.dylib",
        "https://delvek.bot/boot/deps/InAppPurchase.dylib",
        "https://delvek.net/boot/deps/InAppPurchase.dylib",
        "https://airshare.lol/boot/deps/InAppPurchase.dylib",
    ]


def _sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _read_bundled_iap() -> bytes | None:
    """Load InAppPurchase.dylib from the package assets (zip or filesystem)."""
    try:
        import importlib.resources as resources

        root = resources.files(__package__)
        ref = root.joinpath("assets", IAP_DYLIB)
        data = ref.read_bytes()
        if data:
            return data
    except Exception:
        pass
    try:
        path = Path(__file__).resolve().parent / "assets" / IAP_DYLIB
        if path.is_file():
            return path.read_bytes()
    except OSError:
        pass
    return None


def _write_iap(dest: Path, data: bytes) -> Path:
    if _sha256_bytes(data) != IAP_SHA256:
        raise FairPlayError(
            f"{IAP_DYLIB} sha256 mismatch (expected {IAP_SHA256[:12]}…)"
        )
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(dest)
    try:
        os.chmod(dest, 0o644)
    except OSError:
        pass
    return dest


def ensure_iap_dylib(*, progress=None) -> Path:
    """Install InAppPurchase.dylib into FairPlayedWork/deps (bundled asset or CDN)."""
    dest = iap_dylib_path()
    if dest.is_file():
        try:
            if _sha256_bytes(dest.read_bytes()) == IAP_SHA256:
                return dest
        except OSError:
            pass

    bundled = _read_bundled_iap()
    if bundled is not None:
        try:
            return _write_iap(dest, bundled)
        except FairPlayError:
            if progress:
                progress(f"bundled {IAP_DYLIB} hash mismatch — trying CDN")

    errors: list[str] = []
    for url in iap_cdn_urls():
        if progress:
            progress(f"fetch {url.rsplit('/', 1)[-1]}")
        req = urllib.request.Request(
            url,
            headers={"User-Agent": config.USER_AGENT, "Accept": "*/*"},
            method="GET",
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = resp.read()
            return _write_iap(dest, data)
        except (urllib.error.URLError, urllib.error.HTTPError, OSError, FairPlayError) as e:
            host = url.split("://", 1)[-1].split("/", 1)[0]
            errors.append(f"{host}: {e}")
            continue

    detail = "; ".join(errors[:3]) if errors else "no mirrors"
    raise FairPlayError(f"could not install {IAP_DYLIB} ({detail})")


def inject_spec(*, path: Path | None = None) -> dict[str, Any]:
    p = path or iap_dylib_path()
    return {
        "name": IAP_DYLIB,
        "path": f"Documents/{FOLDER_NAME}/deps/{IAP_DYLIB}",
        "localPath": str(p),
        "sha256": IAP_SHA256,
        "weak": True,
        "targets": ["."],
        "builtin": True,
    }


def anisette_dep_path() -> Path:
    return deps_dir() / ANISETTE_JSON


def anisette_cdn_urls() -> list[str]:
    if os.environ.get("DELVEK_ANISETTE_JSON_URLS"):
        return os.environ["DELVEK_ANISETTE_JSON_URLS"].split()
    return [
        "https://fairdump.com/boot/deps/anisette.json",
        "https://delvek.bot/boot/deps/anisette.json",
        "https://airshare.lol/boot/deps/anisette.json",
        "https://delvek.net/boot/deps/anisette.json",
    ]


def anisette_dep_blob() -> dict[str, Any]:
    """Canonical FairPlay anisette dependency descriptor."""
    return {
        "name": "ipalore-anisette",
        "protocol": "anisette-v3",
        "base": ANISETTE_GATEWAYS[0],
        "servers": list(ANISETTE_GATEWAYS),
        "gateways": list(ANISETTE_GATEWAYS),
        "note": (
            "FairDump VPS Mac-ADI failover gateway. Prefer these before public "
            "mirrors; storeauth also merges SideStore servers.json."
        ),
    }


def ensure_anisette(*, progress=None) -> Path:
    """Install deps/anisette.json (bundled blob or CDN) pointing at VPS gateway."""
    dest = anisette_dep_path()
    blob = anisette_dep_blob()
    text = json.dumps(blob, indent=2) + "\n"
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        if dest.is_file() and dest.read_text(encoding="utf-8") == text:
            return dest
    except OSError:
        pass
    # Prefer writing the known-good gateway list locally; CDN is optional sync.
    try:
        dest.write_text(text, encoding="utf-8")
        try:
            os.chmod(dest, 0o644)
        except OSError:
            pass
        if progress:
            progress(f"anisette dep → {ANISETTE_GATEWAYS[0]}")
        return dest
    except OSError as e:
        raise FairPlayError(f"could not write {ANISETTE_JSON}: {e}") from e


def dependency_info() -> dict[str, Any]:
    return {
        "name": "fairplay-on-device",
        "path": f"Documents/{FOLDER_NAME}",
        "minIOS": MIN_IOS,
        "separateFrom": ["DELvEK app", "decrypt.team"],
        "runsInShell": True,
        "runsInDelvekApp": False,
        "engine": "FairPlayedCore / mremap_encrypted via deps/fp-run",
        "auth": (
            "Prefer DELvEK app SAP export (store-session.json + kbsync); "
            "fallback GrandSlam + Mac-ADI anisette"
        ),
        "store": (
            "App SAP session → DownloadDispatch/volumeStore; "
            "else unsigned native/fast + anisette"
        ),
        "inject": [inject_spec()],
        "deps": {
            IAP_DYLIB: {
                "sha256": IAP_SHA256,
                "path": f"Documents/{FOLDER_NAME}/deps/{IAP_DYLIB}",
                "mirrors": iap_cdn_urls(),
            },
            "fp-run": {
                "path": f"Documents/{FOLDER_NAME}/deps/fp-run",
                "builtFrom": f"Documents/{FOLDER_NAME}/deps/fpcore",
                "bundledAsset": "delvek_boot/assets/fpcore",
            },
            ANISETTE_JSON: {
                "path": f"Documents/{FOLDER_NAME}/deps/{ANISETTE_JSON}",
                "base": ANISETTE_GATEWAYS[0],
                "gateways": list(ANISETTE_GATEWAYS),
                "mirrors": anisette_cdn_urls(),
            },
        },
        "note": (
            f"FairPlay lives in Documents/{FOLDER_NAME} on the device. "
            "delvek signs in via GrandSlam, queues the inbox job, then runs "
            f"fprun (Store download + build/launch deps/fp-run). Anisette uses "
            f"the DELvEK VPS gateway ({ANISETTE_GATEWAYS[0]}). Not the "
            f"DELvEK app and not decrypt.team. Requires iOS {MIN_IOS}+."
        ),
    }


def ensure_folder() -> Path:
    """Install / refresh the on-device FairPlay folder dependency."""
    root = fairplay_dir()
    try:
        ensure_iap_dylib()
    except FairPlayError:
        # Folder still usable; inject may be filled later when queuing.
        pass
    try:
        ensure_anisette()
    except FairPlayError:
        pass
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
                "  account.json      — Apple ID + GrandSlam session tokens",
                "                     (adsid / GsIdmsToken — mini keychain;",
                "                      password never stored here)",
                "  credentials.json  — Apple ID email + password (chmod 600)",
                "                     from home → Apple ID; reused by Decrypt",
                "  ../Delvek/store-session.json — SAP export from DELvEK app",
                "                     (passwordToken + kbsync; preferred Store path)",
                f"  deps/             — {IAP_DYLIB} + fp-run (FairPlayedCore)",
                "  inbox/            — decrypt jobs from `delvek`",
                "  work/             — Store IPA + unpack / decrypt staging",
                "  out/              — decrypted IPAs",
                "",
                "Preferred: DELvEK app → Account → Export for a-Shell Decrypt",
                "      → save store-session.json into Documents/Delvek/",
                "      → Decrypt uses SAP token + kbsync (same as the app)",
                "",
                "Fallback: home → Apple ID → credentials.json →",
                "      GrandSlam + unsigned anisette Store login →",
                "      storefetch → fp-run → out/*.ipa",
                "",
                "FairPlay runs from this folder via deps/fp-run (runsInShell).",
                "delvek does not call decrypt.team or open DELvEK after queue.",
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
            f"FairPlay is not the DELvEK app.\n"
            f"On-device folder: Documents/{FOLDER_NAME}\n"
            f"iOS {MIN_IOS}+ — after queue, delvek runs deps/fp-run here\n"
            f"(Store download + FairPlayedCore; no decrypt.team / no DELvEK).\n"
            f"Inject: Documents/{FOLDER_NAME}/deps/{IAP_DYLIB}\n"
            f"Runner: Documents/{FOLDER_NAME}/deps/fp-run\n",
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


def account_path() -> Path:
    return config.documents_dir() / FOLDER_NAME / ACCOUNT_NAME


def credentials_path() -> Path:
    return config.documents_dir() / FOLDER_NAME / CREDENTIALS_NAME


def load_account() -> dict[str, Any] | None:
    """Load FairPlayedWork/account.json when present."""
    path = account_path()
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    return data if isinstance(data, dict) else None


def saved_apple_id() -> str:
    """Return the Apple ID email from credentials.json or account.json (or empty)."""
    creds = load_credentials() or {}
    email = str(creds.get("appleId") or creds.get("email") or "").strip()
    if email:
        return email
    data = load_account() or {}
    return str(data.get("appleId") or data.get("email") or "").strip()


def save_account(
    *,
    apple_id: str,
    password: str = "",
    code: str = "",
    session: dict[str, Any] | None = None,
) -> Path:
    """Remember Apple ID + optional GrandSlam session (password never in this file)."""
    root = ensure_folder()
    path = root / ACCOUNT_NAME
    prev: dict[str, Any] = {}
    if path.is_file():
        try:
            prev = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            prev = {}
    # Strip password/code if a caller accidentally put them in the session dict.
    clean_session: dict[str, Any] | None = None
    raw_session = session if session is not None else prev.get("session")
    if isinstance(raw_session, dict):
        clean_session = {
            k: v
            for k, v in raw_session.items()
            if str(k).lower() not in ("password", "passwd", "pass", "code", "2fa")
        }
    data: dict[str, Any] = {
        "appleId": apple_id.strip(),
        "updatedAt": int(time.time()),
        "minIOS": MIN_IOS,
        "hasPasswordSession": bool(password),
        "has2FA": bool(code),
        "hasGrandSlamSession": bool(clean_session),
        # Password lives in credentials.json (chmod 600). session = GrandSlam
        # keychain (adsid / GsIdmsToken). Decrypt runs via deps/fp-run here.
        "note": (
            "Password is stored in credentials.json (chmod 600), not here. "
            "session holds GrandSlam tokens (adsid/GsIdmsToken) like a mini "
            "keychain. FairPlay decrypt runs via Documents/"
            f"{FOLDER_NAME}/deps/fp-run."
        ),
        **{k: v for k, v in prev.items() if k in ("createdAt",)},
    }
    if clean_session is not None:
        data["session"] = clean_session
    if "createdAt" not in data:
        data["createdAt"] = data["updatedAt"]
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return path


def load_credentials() -> dict[str, Any] | None:
    """Load FairPlayedWork/credentials.json (email + password) when present."""
    path = credentials_path()
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    return data if isinstance(data, dict) else None


def save_credentials(*, apple_id: str, password: str) -> Path:
    """Persist Apple ID email + password under FairPlayedWork (chmod 600)."""
    email = apple_id.strip()
    if not email or "@" not in email:
        raise FairPlayError("Apple ID email looks empty")
    if not password:
        raise FairPlayError("Apple ID password required")
    root = ensure_folder()
    path = root / CREDENTIALS_NAME
    data = {
        "appleId": email,
        "email": email,
        "password": password,
        "updatedAt": int(time.time()),
    }
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return path


def clear_credentials() -> bool:
    """Remove credentials.json if present. Returns True when a file was removed."""
    path = credentials_path()
    if not path.is_file():
        return False
    try:
        path.unlink()
    except OSError as e:
        raise FairPlayError(f"Could not remove credentials: {e}") from e
    return True


def clear_account() -> bool:
    """Remove account.json + credentials.json. Returns True if anything removed."""
    removed = False
    for path in (account_path(), credentials_path()):
        if not path.is_file():
            continue
        try:
            path.unlink()
            removed = True
        except OSError as e:
            raise FairPlayError(f"Could not remove {path.name}: {e}") from e
    return removed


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
    iap = ensure_iap_dylib()
    inject = [inject_spec(path=iap)]
    return {
        "v": 1,
        "kind": JOB_KIND,
        "minIOS": MIN_IOS,
        "createdAt": int(time.time()),
        "folder": f"Documents/{FOLDER_NAME}",
        "runsInShell": True,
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
        "inject": inject,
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
    """Write Apple ID job into the FairPlay folder — no DELvEK app launch."""
    email = str(job.get("appleId") or "")
    password = str(job.get("password") or "")
    save_account(
        apple_id=email,
        password=password,
        code=str(job.get("code") or ""),
    )
    if email and password:
        try:
            save_credentials(apple_id=email, password=password)
        except FairPlayError:
            pass
    return save_job(job)
