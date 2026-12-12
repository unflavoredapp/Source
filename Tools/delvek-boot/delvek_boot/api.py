"""HTTP client for airshare.lol boot stage + decrypt.team store/decrypt."""

from __future__ import annotations

import json
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

from . import config


class APIError(RuntimeError):
    def __init__(self, message: str, status: int | None = None, body: Any = None):
        super().__init__(message)
        self.status = status
        self.body = body


def _headers(as_code: str | None = None, extra: dict[str, str] | None = None) -> dict[str, str]:
    h = {
        "User-Agent": config.USER_AGENT,
        "Accept": "application/json",
    }
    code = (as_code or config.get_as_code() or "").strip()
    if code:
        h["X-DB-Code"] = code
        h["X-AS-Code"] = code  # legacy alias
        h["X-UnL-Code"] = code
    if extra:
        h.update(extra)
    return h


def _request(
    method: str,
    url: str,
    *,
    headers: dict[str, str] | None = None,
    data: bytes | None = None,
    timeout: float = 120.0,
    expect_json: bool = True,
) -> Any:
    req = urllib.request.Request(url, data=data, headers=headers or {}, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read()
            if not expect_json:
                return raw
            if not raw:
                return {}
            return json.loads(raw.decode("utf-8"))
    except urllib.error.HTTPError as e:
        body: Any
        try:
            body = json.loads(e.read().decode("utf-8"))
        except Exception:
            body = None
        msg = None
        if isinstance(body, dict):
            msg = body.get("message") or body.get("error")
        raise APIError(str(msg or f"HTTP {e.code}"), status=e.code, body=body) from e
    except urllib.error.URLError as e:
        raise APIError(f"network: {e.reason}") from e


def download_file(url: str, dest: Path, *, timeout: float = 600.0, progress=None) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(
        url,
        headers={"User-Agent": config.USER_AGENT, "Accept": "*/*"},
        method="GET",
    )
    tmp = dest.with_suffix(dest.suffix + ".partial")
    with urllib.request.urlopen(req, timeout=timeout) as resp, open(tmp, "wb") as out:
        total = int(resp.headers.get("Content-Length") or 0)
        done = 0
        while True:
            chunk = resp.read(1024 * 256)
            if not chunk:
                break
            out.write(chunk)
            done += len(chunk)
            if progress:
                progress(done, total)
    tmp.replace(dest)
    return dest


def license_lookup(as_code: str | None = None) -> dict[str, Any]:
    """GET /license/:code on the VPS — confirms the DB Identity exists."""
    code = (as_code or config.get_as_code() or "").strip().upper()
    if not code:
        raise APIError("DB Identity required")
    base = config.license_api_base()
    return _request("GET", f"{base}/license/{urllib.parse.quote(code)}", headers=_headers(code))


def list_certificates(as_code: str | None = None) -> dict[str, Any]:
    code = (as_code or config.get_as_code() or "").strip()
    if not code:
        raise APIError("DB Identity required")
    base = config.license_api_base()
    return _request("GET", f"{base}/v1/certificates", headers=_headers(code))


def attach_certificate(body: dict[str, Any], as_code: str | None = None) -> dict[str, Any]:
    code = (as_code or config.get_as_code() or "").strip()
    if not code:
        raise APIError("DB Identity required")
    base = config.license_api_base()
    data = json.dumps(body).encode("utf-8")
    return _request(
        "PUT",
        f"{base}/v1/certificates",
        headers=_headers(code, {"Content-Type": "application/json"}),
        data=data,
        timeout=120.0,
    )


def delete_certificate(cert_id: str, as_code: str | None = None) -> dict[str, Any]:
    code = (as_code or config.get_as_code() or "").strip()
    if not code:
        raise APIError("DB Identity required")
    base = config.license_api_base()
    return _request(
        "DELETE",
        f"{base}/v1/certificates/{urllib.parse.quote(cert_id)}",
        headers=_headers(code),
    )


def stage_ipa(
    ipa_path: Path,
    *,
    bundle_id: str,
    version: str,
    name: str,
    as_code: str | None = None,
) -> dict[str, Any]:
    code = (as_code or config.get_as_code() or "").strip()
    if not code:
        raise APIError("DB Identity required — set it in Documents/Delvek/config.json")

    data = ipa_path.read_bytes()
    if data[:4] != b"PK\x03\x04":
        raise APIError("file is not a ZIP/IPA (missing PK header)")

    base = config.license_api_base()
    url = f"{base}/v1/boot/stage"
    headers = _headers(
        code,
        {
            "Content-Type": "application/octet-stream",
            "X-AS-Filename": ipa_path.name,
            "X-AS-Bundle-Id": bundle_id,
            "X-AS-Version": version,
            "X-AS-Name": name,
        },
    )
    return _request("PUT", url, headers=headers, data=data, timeout=600.0)


def store_search(query: str, *, country: str = "us", limit: int = 12) -> dict[str, Any]:
    base = config.decrypt_api_base()
    qs = urllib.parse.urlencode({"q": query, "country": country, "limit": limit})
    return _request("GET", f"{base}/v1/store/search?{qs}", headers=_headers())


def store_versions(adam_id: str, *, country: str = "us") -> dict[str, Any]:
    base = config.decrypt_api_base()
    qs = urllib.parse.urlencode({"id": adam_id, "country": country})
    return _request("GET", f"{base}/v1/store/versions?{qs}", headers=_headers())


def web_decrypt(
    *,
    adam_id: str,
    version_id: str,
    track_name: str | None = None,
    version_string: str | None = None,
    bundle_id: str | None = None,
    artwork_url: str | None = None,
    as_code: str | None = None,
) -> dict[str, Any]:
    code = (as_code or config.get_as_code() or "").strip()
    if not code:
        raise APIError("DB Identity required for decrypt")
    base = config.decrypt_api_base()
    body = {
        "code": code,
        "adamId": adam_id,
        "versionId": version_id,
        "trackName": track_name,
        "versionString": version_string,
        "bundleId": bundle_id,
        "artworkUrl": artwork_url,
    }
    data = json.dumps(body).encode("utf-8")
    headers = _headers(code, {"Content-Type": "application/json"})
    return _request("POST", f"{base}/v1/web/decrypt", headers=headers, data=data, timeout=60.0)


def poll_decrypt(job_id: str, *, timeout_s: float = 1800.0, interval: float = 2.5) -> dict[str, Any]:
    base = config.decrypt_api_base()
    deadline = time.time() + timeout_s
    last: dict[str, Any] = {}
    while time.time() < deadline:
        last = _request("GET", f"{base}/v1/web/decrypt/{job_id}", headers=_headers())
        job = last.get("job") or {}
        status = str(job.get("status") or "")
        if status in ("completed", "failed", "cancelled"):
            return last
        time.sleep(interval)
    raise APIError("decrypt timed out", body=last)


def download_decrypt_artifact(job_id: str, dest: Path) -> Path:
    base = config.decrypt_api_base()
    url = f"{base}/v1/web/decrypt/{job_id}/download"
    return download_file(url, dest, timeout=600.0)
