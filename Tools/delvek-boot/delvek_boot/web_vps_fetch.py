#!/usr/bin/env python3
"""Download a web-decrypt IPA on the VPS, then stage it for the phone.

Same Store path as the Telegram bot: operator Apple ID pool + ipatool.
The phone only FairPlay-decrypts the staged package.
"""
from __future__ import annotations

import fcntl
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from delvek_boot import ipatool_fetch, store_accounts  # noqa: E402
from delvek_boot.storefetch import StoreFetchError  # noqa: E402


def _load_env_file(path: Path) -> None:
    if not path.is_file():
        return
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        raw = line.strip()
        if not raw or raw.startswith("#") or "=" not in raw:
            continue
        key, value = raw.split("=", 1)
        key = key.strip()
        if key and key not in os.environ:
            os.environ[key] = value.strip().strip('"').strip("'")


def _api_base() -> str:
    return (
        os.environ.get("UNL_API_BASE")
        or os.environ.get("STORE_BOT_DECRYPT_API")
        or "http://127.0.0.1:3010"
    ).rstrip("/")


def _admin_token() -> str:
    return (
        os.environ.get("UNL_ADMIN_TOKEN")
        or os.environ.get("STORE_BOT_ADMIN_TOKEN")
        or ""
    ).strip()


def _request(method: str, url: str, data: bytes | None = None, headers: dict | None = None) -> None:
    req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=600) as resp:
            resp.read()
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")[:300]
        raise StoreFetchError(f"{method} {url} failed: HTTP {exc.code} {body}") from exc
    except urllib.error.URLError as exc:
        raise StoreFetchError(f"{method} {url} failed: {exc.reason}") from exc


def _fail_job(job_id: str, message: str) -> None:
    token = _admin_token()
    payload = json.dumps({"error": message[:400]}).encode()
    headers = {"Content-Type": "application/json"}
    if token:
        headers["X-UNL-Admin-Token"] = token
        headers["Authorization"] = "Bearer " + token
    try:
        _request("POST", f"{_api_base()}/v1/jobs/{job_id}/vps-fail", payload, headers)
    except StoreFetchError as exc:
        print(f"could not mark job failed: {exc}", file=sys.stderr)


def _stage(job_id: str, ipa: Path) -> None:
    token = _admin_token()
    data = ipa.read_bytes()
    headers = {
        "Content-Type": "application/octet-stream",
        "Content-Length": str(len(data)),
    }
    if token:
        headers["X-UNL-Admin-Token"] = token
        headers["Authorization"] = "Bearer " + token
    _request("PUT", f"{_api_base()}/v1/jobs/{job_id}/encrypted", data, headers)


def _download(adam: str, evid: str, dest: Path, platform: str = "iphone") -> None:
    data_root = Path(
        os.environ.get("STORE_BOT_DIR") or "/var/lib/ipalore-store-bot"
    )
    pool = store_accounts.AccountPool(data_root)
    accounts = [acc for acc in pool.list_accounts() if not acc.cooling_down]
    if not accounts:
        accounts = pool.list_accounts()
    if not accounts:
        raise StoreFetchError("no Store Apple ID is configured on the VPS")
    last_error: Exception | None = None
    for acc in accounts:
        try:
            plat = str(platform or "iphone").strip().lower() or "iphone"
            if plat not in ("iphone", "ios"):
                ipatool_fetch.purchase_license(
                    adam,
                    root=data_root,
                    account_id=acc.account_id,
                    platform=plat,
                )
            ipatool_fetch.download(
                acc.as_session(),
                adam,
                dest,
                root=data_root,
                account_id=acc.account_id,
                external_version_id=evid,
                platform=plat,
            )
            pool.mark_success(acc.email)
            return
        except StoreFetchError as exc:
            last_error = exc
            pool.mark_failure(
                acc.email,
                reason=str(exc),
                locked=store_accounts.is_apple_lock_error(exc),
            )
    raise StoreFetchError(str(last_error or "VPS Store download failed"))


def main(argv: list[str]) -> int:
    _load_env_file(Path("/opt/ipalore/secrets/store-bot.env"))
    _load_env_file(Path("/opt/unl-license-api/.env"))
    if len(argv) < 4:
        print("usage: web_vps_fetch.py JOB_ID ADAM_ID VERSION_ID [PLATFORM]", file=sys.stderr)
        return 2
    job_id, adam, evid = argv[1].strip(), argv[2].strip(), argv[3].strip()
    platform = argv[4].strip().lower() if len(argv) > 4 else "iphone"
    if evid.lower() == "latest":
        evid = ""
    if platform in ("tv", "tvos", "appletvos"):
        platform = "appletv"
    elif platform in ("vision", "xros"):
        platform = "visionos"
    elif platform in ("ipad", "ipados"):
        platform = "ipad"
    elif platform in ("watch", "watchos"):
        platform = "watchos"
    elif platform not in ("iphone", "appletv", "visionos", "ipad", "watchos"):
        platform = "iphone"
    if not job_id or not adam:
        print("job and adam id are required", file=sys.stderr)
        return 2

    data_root = Path(os.environ.get("STORE_BOT_DIR") or "/var/lib/ipalore-store-bot")
    lock_path = data_root / "web-vps-fetch.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    dest = data_root / "web-decrypt" / f"{job_id}.ipa"
    dest.parent.mkdir(parents=True, exist_ok=True)

    with lock_path.open("a+") as lock_file:
        fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
        try:
            print(f"VPS downloading {adam} evid {evid} ({platform}) for {job_id}", flush=True)
            _download(adam, evid, dest, platform)
            if not dest.is_file() or dest.stat().st_size < 64:
                raise StoreFetchError("VPS download produced no IPA")
            _stage(job_id, dest)
            print(f"staged {dest.stat().st_size} bytes for {job_id}", flush=True)
            return 0
        except Exception as exc:
            message = str(exc) or "VPS Store download failed"
            print(message, file=sys.stderr)
            _fail_job(job_id, message)
            return 1
        finally:
            try:
                dest.unlink(missing_ok=True)
            except OSError:
                pass
            time.sleep(0.05)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
