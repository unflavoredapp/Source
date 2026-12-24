"""HTTP client for FairDump license/decrypt API (and legacy hosts).

App Store search/versions prefer the license API proxy
(`/v1/store/search`, `/v1/store/versions`), then fall back to
iTunes + Agzy/Bilin/iosdump mirrors when the proxy is unreachable.
"""

from __future__ import annotations

import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any

from . import config

_ITUNES_UA = "iTunes/12.12.0 (Macintosh; OS X 10.15.7) AppleWebKit/605.1.15"
_MIRROR_UA = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
)

# Same mirrors as APP/Services/Store/VersionSources.swift (Agzy / Bilin / iosdump).
_VERSION_MIRRORS: tuple[tuple[str, str, str], ...] = (
    ("iosdump", "https://iosdump.apdoilaan.work/history/{id}", "data"),
    ("Agzy", "https://app.agzy.cn/searchVersion?appid={id}", "data"),
    ("Bilin", "https://apis.bilin.eu.org/history/{id}", "data"),
)

_ADAM_RE = re.compile(r"^\d{4,}$")
_BUNDLE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z0-9][A-Za-z0-9.-]*$")
_STORE_URL_ADAM_RE = re.compile(r"(?:/id|/app/id)(\d{5,})\b", re.I)
_STORE_URL_QUERY_RE = re.compile(r"[?&]id=(\d{5,})\b", re.I)
_STORE_URL_COUNTRY_RE = re.compile(
    r"(?:apps\.apple\.com|itunes\.apple\.com)/([a-z]{2})(?:/|$|\?)",
    re.I,
)
_STORE_URL_COUNTRY_QUERY_RE = re.compile(r"[?&](?:country|gl)=([a-z]{2})\b", re.I)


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
        h["X-IL-Code"] = code
        h["X-lore-code"] = code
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
    except TimeoutError as e:
        raise APIError(f"network: {e}") from e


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


def _itunes_get(url: str, *, timeout: float = 20.0) -> dict[str, Any]:
    headers = {
        "User-Agent": _ITUNES_UA,
        "Accept": "application/json",
    }
    return _request("GET", url, headers=headers, timeout=timeout)


def extract_adam_id(raw: str) -> str | None:
    """Normalize App Store URLs / bare ids to an adam id string."""
    text = (raw or "").strip()
    if not text:
        return None
    if _ADAM_RE.match(text):
        return text
    m = _STORE_URL_ADAM_RE.search(text) or _STORE_URL_QUERY_RE.search(text)
    return m.group(1) if m else None


def extract_country_code(raw: str) -> str | None:
    """ISO country from App Store / iTunes URLs (`/gb/app/…`, `?country=jp`)."""
    text = (raw or "").strip()
    if not text:
        return None
    m = _STORE_URL_COUNTRY_RE.search(text) or _STORE_URL_COUNTRY_QUERY_RE.search(text)
    if not m:
        return None
    cc = m.group(1).upper()
    if len(cc) == 2 and cc.isalpha():
        return cc
    return None


def looks_like_store_url(raw: str) -> bool:
    t = (raw or "").lower()
    return "apps.apple.com" in t or "itunes.apple.com" in t


def _normalize_store_query(query: str) -> str:
    q = (query or "").strip()
    if not q:
        return ""
    adam = extract_adam_id(q)
    if adam and (looks_like_store_url(q) or _ADAM_RE.match(q)):
        return adam
    return q


def _itunes_item(raw: dict[str, Any]) -> dict[str, Any] | None:
    track_id = raw.get("trackId")
    if track_id is None:
        track_id = raw.get("adamId")
    if track_id is None:
        return None
    # software results only (lookup can return artist wrappers)
    kind = str(raw.get("kind") or raw.get("wrapperType") or "")
    if kind and kind not in ("software", "mobileSoftware"):
        if not raw.get("bundleId"):
            return None
    return {
        "trackId": track_id,
        "trackName": raw.get("trackName") or raw.get("trackCensoredName") or "",
        "bundleId": raw.get("bundleId") or "",
        "version": raw.get("version") or "",
        "artistName": raw.get("artistName") or "",
        "artworkUrl60": raw.get("artworkUrl60") or "",
        "artworkUrl100": raw.get("artworkUrl100") or "",
        "artworkUrl512": raw.get("artworkUrl512") or "",
        "trackViewUrl": raw.get("trackViewUrl") or "",
        "primaryGenreName": raw.get("primaryGenreName") or "",
        "minimumOsVersion": raw.get("minimumOsVersion") or "",
        "formattedPrice": raw.get("formattedPrice") or "",
        "country": raw.get("country") or "",
    }


def _proxy_store_search(query: str, *, country: str, limit: int) -> dict[str, Any] | None:
    """GET license API /v1/store/search — returns None if proxy is down."""
    base = config.license_api_base()
    qs = urllib.parse.urlencode({"q": query, "country": country, "limit": limit})
    try:
        data = _request(
            "GET",
            f"{base}/v1/store/search?{qs}",
            headers=_headers(),
            timeout=25.0,
        )
    except APIError:
        return None
    if not isinstance(data, dict):
        return None
    items: list[dict[str, Any]] = []
    seen: set[str] = set()
    for raw in data.get("items") or []:
        if not isinstance(raw, dict):
            continue
        item = _itunes_item(raw)
        if not item:
            continue
        key = str(item["trackId"])
        if key in seen:
            continue
        seen.add(key)
        items.append(item)
        if len(items) >= limit:
            break
    return {"items": items}


def _itunes_store_search(query: str, *, country: str, limit: int) -> dict[str, Any]:
    q = query
    if _ADAM_RE.match(q):
        qs = urllib.parse.urlencode({"id": q, "country": country, "entity": "software"})
        data = _itunes_get(f"https://itunes.apple.com/lookup?{qs}")
    elif _BUNDLE_RE.match(q):
        qs = urllib.parse.urlencode({"bundleId": q, "country": country})
        data = _itunes_get(f"https://itunes.apple.com/lookup?{qs}")
    else:
        qs = urllib.parse.urlencode(
            {"term": q, "country": country, "entity": "software", "limit": limit}
        )
        data = _itunes_get(f"https://itunes.apple.com/search?{qs}")

    items: list[dict[str, Any]] = []
    seen: set[str] = set()
    for raw in data.get("results") or []:
        if not isinstance(raw, dict):
            continue
        item = _itunes_item(raw)
        if not item:
            continue
        key = str(item["trackId"])
        if key in seen:
            continue
        seen.add(key)
        items.append(item)
        if len(items) >= limit:
            break
    return {"items": items}


def store_search(query: str, *, country: str = "us", limit: int = 12) -> dict[str, Any]:
    """Search/lookup App Store; prefer license API proxy, else iTunes."""
    q = _normalize_store_query(query)
    if not q:
        return {"items": []}
    country = (country or "us").strip().lower() or "us"
    limit = max(1, min(int(limit or 12), 50))

    proxied = _proxy_store_search(q, country=country, limit=limit)
    if proxied is not None:
        return proxied
    return _itunes_store_search(q, country=country, limit=limit)


def _first_str(record: dict[str, Any], keys: tuple[str, ...]) -> str:
    for key in keys:
        val = record.get(key)
        if val is None:
            continue
        s = str(val).strip()
        if s:
            return s
    return ""


def _parse_version_records(payload: Any, container_key: str) -> list[dict[str, Any]]:
    value: Any = payload
    if container_key and isinstance(payload, dict):
        value = payload.get(container_key)
    if not isinstance(value, list):
        return []
    out: list[dict[str, Any]] = []
    for record in value:
        if not isinstance(record, dict):
            continue
        evid = _first_str(record, ("external_identifier", "versionid", "versionId", "evid"))
        if not evid or not evid.isdigit():
            continue
        version = _first_str(record, ("bundle_version", "version", "versionString"))
        created = _first_str(record, ("created_at", "createTime", "releaseDate"))
        size = record.get("size")
        out.append(
            {
                "versionId": evid,
                "evid": evid,
                "versionString": version or "unknown",
                "version": version or "unknown",
                "createdAt": created or None,
                "size": size,
            }
        )
    return out


def _fetch_version_mirror(adam_id: str, name: str, template: str, container_key: str) -> list[dict[str, Any]]:
    url = template.replace("{id}", urllib.parse.quote(str(adam_id), safe=""))
    headers = {
        "User-Agent": _MIRROR_UA,
        "Accept": "application/json, text/plain, */*",
        "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
    }
    try:
        payload = _request("GET", url, headers=headers, timeout=12.0)
    except APIError:
        return []
    rows = _parse_version_records(payload, container_key)
    for row in rows:
        row["source"] = name
    return rows


def _normalize_proxy_versions(payload: dict[str, Any]) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    for raw in payload.get("versions") or []:
        if not isinstance(raw, dict):
            continue
        evid = _first_str(raw, ("versionId", "evid", "externalId", "external_identifier", "id"))
        if evid and not evid.isdigit():
            evid = ""
        version = _first_str(raw, ("versionString", "version", "bundle_version"))
        if not evid and not version:
            continue
        created = _first_str(raw, ("releaseDate", "createdAt", "created_at", "createTime"))
        out.append(
            {
                "versionId": evid or None,
                "evid": evid or None,
                "versionString": version or (evid or "unknown"),
                "version": version or (evid or "unknown"),
                "createdAt": created or None,
                "releaseDate": created or None,
                "isCurrent": raw.get("isCurrent") is True,
                "source": "proxy",
            }
        )
    return out


def _proxy_store_versions(adam: str, *, country: str) -> dict[str, Any] | None:
    base = config.license_api_base()
    qs = urllib.parse.urlencode({"id": adam, "country": country})
    try:
        data = _request(
            "GET",
            f"{base}/v1/store/versions?{qs}",
            headers=_headers(),
            timeout=25.0,
        )
    except APIError:
        return None
    if not isinstance(data, dict):
        return None
    rows = _normalize_proxy_versions(data)
    # Prefer evid-backed rows; empty/AMP-only shells should fall through to mirrors.
    if not any(r.get("versionId") for r in rows):
        return None
    return {"versions": rows}


def _mirror_store_versions(adam: str) -> dict[str, Any]:
    merged: list[dict[str, Any]] = []
    seen: set[str] = set()
    with ThreadPoolExecutor(max_workers=len(_VERSION_MIRRORS)) as pool:
        futures = [
            pool.submit(_fetch_version_mirror, adam, name, template, key)
            for name, template, key in _VERSION_MIRRORS
        ]
        for fut in as_completed(futures):
            try:
                rows = fut.result()
            except Exception:
                continue
            for row in rows:
                dedupe = f"{row.get('versionString')}|{row.get('versionId')}"
                if dedupe in seen:
                    continue
                seen.add(dedupe)
                merged.append(row)

    # Newest-looking first: prefer rows whose versionId is larger (evid grows).
    merged.sort(key=lambda r: int(str(r.get("versionId") or "0")), reverse=True)
    return {"versions": merged}


def store_versions(adam_id: str, *, country: str = "us") -> dict[str, Any]:
    """Fetch evid history via license API proxy, else Agzy/Bilin/iosdump."""
    adam = extract_adam_id(str(adam_id or "")) or str(adam_id or "").strip()
    if not adam or not adam.isdigit():
        return {"versions": []}
    country = (country or "us").strip().lower() or "us"

    proxied = _proxy_store_versions(adam, country=country)
    if proxied is not None:
        return proxied
    return _mirror_store_versions(adam)


def web_decrypt(
    *,
    adam_id: str,
    version_id: str | None = None,
    track_name: str | None = None,
    version_string: str | None = None,
    bundle_id: str | None = None,
    artwork_url: str | None = None,
    as_code: str | None = None,
    encrypted_ipa_url: str | None = None,
    vps_owned: bool = False,
    decrypt_via: str | None = None,
    testflight_invite: str | None = None,
    platform: str | None = None,
) -> dict[str, Any]:
    code = (as_code or config.get_as_code() or "").strip()
    if not code:
        raise APIError("DB Identity required for decrypt")
    base = config.decrypt_api_base()
    via = (decrypt_via or "").strip().lower()
    body: dict[str, Any] = {
        "code": code,
        "adamId": adam_id,
        "versionId": version_id,
        "trackName": track_name,
        "versionString": version_string,
        "bundleId": bundle_id,
        "artworkUrl": artwork_url,
    }
    if via:
        body["decryptVia"] = via
    invite = (testflight_invite or "").strip()
    if invite:
        body["testflightInvite"] = invite
    plat = (platform or "").strip().lower()
    if plat:
        body["platform"] = plat
    if encrypted_ipa_url:
        body["encryptedIpaUrl"] = encrypted_ipa_url
    # AppStoreCTL, TestFlight, and FairPlay phone paths deliver via VPS Library pull.
    if vps_owned or encrypted_ipa_url or via in ("appstorectl", "ctl", "jb", "testflight", "tf"):
        body["vpsOwned"] = True
        body["delivery"] = "vps"
    data = json.dumps(body).encode("utf-8")
    headers = _headers(code, {"Content-Type": "application/json"})
    return _request("POST", f"{base}/v1/web/decrypt", headers=headers, data=data, timeout=60.0)


def get_decrypt_job(job_id: str) -> dict[str, Any]:
    """Single status fetch for a web decrypt job."""
    base = config.decrypt_api_base()
    return _request("GET", f"{base}/v1/web/decrypt/{job_id}", headers=_headers())


def poll_decrypt(job_id: str, *, timeout_s: float = 1800.0, interval: float = 2.5) -> dict[str, Any]:
    base = config.decrypt_api_base()
    deadline = time.time() + timeout_s
    last: dict[str, Any] = {}
    while time.time() < deadline:
        last = get_decrypt_job(job_id)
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
