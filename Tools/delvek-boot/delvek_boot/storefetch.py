"""iTunes Store login + IPA download for FairPlayedWork (no DELvEK app).

Uses Mac-ADI anisette headers from ``storeauth`` and Apple's native/fast
auth endpoint, then ``volumeStoreDownloadProduct`` for the IPA CDN URL.
"""

from __future__ import annotations

import hashlib
import os
import plistlib
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

from . import config, storeauth

ProgressFn = Callable[[str], None]

NATIVE_FAST = "https://auth.itunes.apple.com/auth/v1/native/fast/"
AUTHENTICATE = (
    "https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate"
)
VOLUME_DOWNLOAD = (
    "/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct"
)
DOWNLOAD_DISPATCH = (
    "https://downloaddispatch.itunes.apple.com"
    "/WebObjects/DownloadDispatch.woa/wa/ent/download"
)
BAG_URL = "https://init.itunes.apple.com/bag.xml"
USER_AGENT = "Configurator/2.15 (Macintosh; OS X 15.0; 24A335) AppleWebKit/605.1.15"


class StoreFetchError(RuntimeError):
    """iTunes Store login / download failure."""


@dataclass
class StoreSession:
    email: str
    dsid: str
    password_token: str
    store_front: str = "143441-1,34"
    cookies: str = ""
    pod: str = ""
    guid: str = ""
    raw: dict[str, Any] = field(default_factory=dict, repr=False)


def _tls() -> ssl.SSLContext:
    # Same as storeauth: a-Shell CA store often fails Apple chains.
    return ssl._create_unverified_context()


def _http(
    method: str,
    url: str,
    *,
    headers: dict[str, str] | None = None,
    body: bytes | None = None,
    timeout: float = 90.0,
) -> tuple[int, dict[str, str], bytes]:
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https":
        raise StoreFetchError(f"refusing non-HTTPS URL: {u.scheme}")
    req = urllib.request.Request(
        url,
        data=body,
        method=method.upper(),
        headers=headers or {},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout, context=_tls()) as resp:
            raw_headers = {k: v for k, v in resp.headers.items()}
            return int(resp.status), raw_headers, resp.read()
    except urllib.error.HTTPError as e:
        raw = e.read() if hasattr(e, "read") else b""
        hdrs = {k: v for k, v in (e.headers.items() if e.headers else [])}
        return int(e.code), hdrs, raw
    except urllib.error.URLError as e:
        raise StoreFetchError(f"network: {e.reason}") from e


def _plist_body(data: dict[str, Any]) -> bytes:
    return plistlib.dumps(data, fmt=plistlib.FMT_XML)


def _loads_plist(raw: bytes) -> dict[str, Any]:
    if not raw:
        return {}
    try:
        obj = plistlib.loads(raw)
    except Exception:
        return {}
    return obj if isinstance(obj, dict) else {}


def _header(headers: dict[str, str], name: str) -> str:
    want = name.lower()
    for k, v in headers.items():
        if k.lower() == want:
            return str(v).strip()
    return ""


def device_guid() -> str:
    """Stable 32-hex GUID (ipatool-style machine id) under FairPlayedWork."""
    path = config.documents_dir() / "FairPlayedWork" / "device-guid.txt"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.is_file():
            existing = path.read_text(encoding="utf-8").strip().upper()
            if len(existing) >= 12 and all(c in "0123456789ABCDEF" for c in existing):
                return existing[:32]
    except OSError:
        pass
    guid = uuid.uuid4().hex.upper()
    try:
        path.write_text(guid + "\n", encoding="utf-8")
        os.chmod(path, 0o600)
    except OSError:
        pass
    return guid


def _store_headers(
    anisette: dict[str, str],
    *,
    store_front: str = "143441-1,34",
    extra: dict[str, str] | None = None,
) -> dict[str, str]:
    """Map GrandSlam anisette pairs onto iTunes AMD / MD headers."""
    md = anisette.get("X-Apple-I-MD") or anisette.get("X-Apple-AMD") or ""
    mdm = anisette.get("X-Apple-I-MD-M") or anisette.get("X-Apple-AMD-M") or ""
    headers = {
        "Content-Type": "application/x-apple-plist",
        "Accept": "*/*",
        "User-Agent": USER_AGENT,
        "X-Apple-Store-Front": store_front,
        "X-Apple-I-MD": md,
        "X-Apple-I-MD-M": mdm,
        "X-Apple-AMD": md,
        "X-Apple-AMD-M": mdm,
        "X-Mme-Device-Id": anisette.get("X-Mme-Device-Id") or "",
    }
    if extra:
        headers.update({k: v for k, v in extra.items() if v})
    return {k: v for k, v in headers.items() if v}


def _auth_body(email: str, password: str, code: str, guid: str, attempt: int) -> bytes:
    return _plist_body(
        {
            "appleId": email,
            "attempt": str(attempt),
            "guid": guid,
            "password": password + (code or ""),
            "rmp": "0",
            "why": "signIn",
        }
    )


def _cookie_jar(headers: dict[str, str]) -> str:
    parts: list[str] = []
    for k, v in headers.items():
        if k.lower() != "set-cookie":
            continue
        # One Set-Cookie value; take name=value before first ';'
        chunk = v.split(";", 1)[0].strip()
        if chunk and "=" in chunk:
            parts.append(chunk)
    # urllib may collapse multiple Set-Cookie; also try Cookie already present.
    return "; ".join(parts)


def _parse_session(
    email: str,
    guid: str,
    plist: dict[str, Any],
    headers: dict[str, str],
) -> StoreSession:
    dsid = str(plist.get("dsPersonId") or "").strip()
    if not dsid:
        dsid = _header(headers, "X-Dsid")
    token = str(plist.get("passwordToken") or "").strip()
    if not dsid or not token:
        msg = str(plist.get("customerMessage") or plist.get("failureType") or "")
        raise StoreFetchError(
            f"Store login incomplete ({msg or 'missing dsid/token'})"
        )
    info = plist.get("accountInfo") if isinstance(plist.get("accountInfo"), dict) else {}
    apple_id = str(info.get("appleId") or email).strip() or email
    store_front = (
        _header(headers, "X-Set-Apple-Store-Front")
        or _header(headers, "X-Apple-Store-Front")
        or "143441-1,34"
    )
    cookies = _cookie_jar(headers)
    pod = _header(headers, "X-Apple-Pod")
    return StoreSession(
        email=apple_id,
        dsid=dsid,
        password_token=token,
        store_front=store_front,
        cookies=cookies,
        pod=pod,
        guid=guid,
        raw=plist,
    )


def _login_endpoint(guid: str) -> str:
    status, _, raw = _http(
        "GET",
        f"{BAG_URL}?guid={urllib.parse.quote(guid)}",
        headers={"Accept": "application/xml", "User-Agent": USER_AGENT},
        timeout=30,
    )
    if status >= 400:
        return NATIVE_FAST
    bag = _loads_plist(raw)
    url_bag = bag.get("urlBag") if isinstance(bag.get("urlBag"), dict) else bag
    addr = ""
    if isinstance(url_bag, dict):
        addr = str(url_bag.get("authenticateAccount") or "")
    if addr.startswith("https://"):
        return addr
    return NATIVE_FAST


def login(
    email: str,
    password: str,
    code: str = "",
    *,
    progress: ProgressFn | None = None,
) -> StoreSession:
    """iTunes native/fast (or bag authenticate) login with anisette proofs."""
    email = (email or "").strip()
    if not email or "@" not in email:
        raise StoreFetchError("Apple ID email looks empty")
    if not password:
        raise StoreFetchError("Apple ID password required")
    digits = "".join(ch for ch in (code or "") if ch.isascii() and ch.isdigit())

    if progress:
        progress("Store anisette…")
    try:
        ani = storeauth.anisette_pairs()
    except storeauth.AuthError as e:
        raise StoreFetchError(f"anisette: {e}") from e

    guid = device_guid()
    endpoints = [NATIVE_FAST]
    try:
        bag_ep = _login_endpoint(guid)
        if bag_ep not in endpoints:
            endpoints.append(bag_ep)
    except StoreFetchError:
        pass
    if AUTHENTICATE not in endpoints:
        endpoints.append(AUTHENTICATE)

    last = StoreFetchError("Store login failed")
    for attempt in (1, 2):
        body = _auth_body(email, password, digits, guid, attempt)
        headers = _store_headers(ani)
        for endpoint in endpoints:
            if progress:
                host = urllib.parse.urlsplit(endpoint).hostname or endpoint
                progress(f"Store login {host}…")
            try:
                # Refresh anisette between attempts (OTP rotates).
                ani = storeauth.anisette_pairs()
                headers = _store_headers(ani)
            except storeauth.AuthError:
                pass
            status, resp_headers, raw = _http(
                "POST", endpoint, headers=headers, body=body, timeout=60
            )
            plist = _loads_plist(raw)
            customer = str(plist.get("customerMessage") or "")
            failure = str(plist.get("failureType") or "")

            if customer == "MZFinance.BadLogin.Configurator_message":
                if not digits:
                    raise StoreFetchError(
                        "Apple needs a 2FA code for Store login "
                        "(re-enter the code from trusted devices)"
                    )
                last = StoreFetchError("That Store 2FA code was wrong")
                continue

            if status == 200 and (plist.get("passwordToken") or plist.get("dsPersonId")):
                try:
                    return _parse_session(email, guid, plist, resp_headers)
                except StoreFetchError as e:
                    last = e
                    continue

            # AMD challenge — ask anisette again and retry once.
            action = _header(resp_headers, "X-Apple-AMD-Action").upper()
            if action in ("SP", "RP") or customer.startswith("AMD-Action"):
                last = StoreFetchError(
                    "Apple asked for Store device verification (AMD); "
                    "retry after anisette refreshes"
                )
                try:
                    ani = storeauth.anisette_pairs()
                except storeauth.AuthError as e:
                    raise StoreFetchError(f"anisette: {e}") from e
                continue

            if failure == "-5000" and attempt == 1:
                last = StoreFetchError("bad Store credentials (retrying)")
                continue

            detail = customer or failure or f"HTTP {status}"
            last = StoreFetchError(f"Store login refused: {detail}")
        if digits:
            break
    raise last


def _session_headers(session: StoreSession, anisette: dict[str, str]) -> dict[str, str]:
    extra = {
        "X-Dsid": session.dsid,
        "iCloud-DSID": session.dsid,
        "X-Token": session.password_token,
        "Content-Type": "application/x-www-form-urlencoded",
    }
    if session.cookies:
        extra["Cookie"] = session.cookies
    if session.pod:
        extra["X-Apple-Pod"] = session.pod
    return _store_headers(anisette, store_front=session.store_front, extra=extra)


def _download_urls(session: StoreSession) -> list[str]:
    guid = session.guid or device_guid()
    q = f"?guid={urllib.parse.quote(guid)}"
    urls = [
        f"{DOWNLOAD_DISPATCH}{q}",
        f"https://buy.itunes.apple.com{VOLUME_DOWNLOAD}{q}",
        f"https://p25-buy.itunes.apple.com{VOLUME_DOWNLOAD}{q}",
    ]
    if session.pod and session.pod.isdigit():
        urls.insert(
            1,
            f"https://p{session.pod}-buy.itunes.apple.com{VOLUME_DOWNLOAD}{q}",
        )
    # de-dupe
    seen: set[str] = set()
    out: list[str] = []
    for u in urls:
        if u not in seen:
            seen.add(u)
            out.append(u)
    return out


def _song_url(plist: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    songs = plist.get("songList")
    if not isinstance(songs, list) or not songs:
        return "", {}
    item = songs[0] if isinstance(songs[0], dict) else {}
    url = str(item.get("URL") or item.get("url") or "").strip()
    meta = item.get("metadata") if isinstance(item.get("metadata"), dict) else {}
    return url, meta if isinstance(meta, dict) else {}


def request_download(
    session: StoreSession,
    adam_id: str,
    version_id: str = "",
    *,
    progress: ProgressFn | None = None,
) -> tuple[str, dict[str, Any]]:
    """Resolve CDN IPA URL via volumeStoreDownloadProduct / DownloadDispatch."""
    adam = str(adam_id).strip()
    if not adam.isdigit():
        raise StoreFetchError("adamId must be numeric")
    guid = session.guid or device_guid()
    body: dict[str, Any] = {
        "guid": guid,
        "salableAdamId": adam,
        "serialNumber": "0",
    }
    evid = str(version_id or "").strip()
    if evid:
        body["externalVersionId"] = evid

    last = StoreFetchError("no download endpoint answered")
    for url in _download_urls(session):
        if progress:
            host = urllib.parse.urlsplit(url).hostname or url
            progress(f"Store download bag {host}…")
        try:
            ani = storeauth.anisette_pairs()
        except storeauth.AuthError as e:
            raise StoreFetchError(f"anisette: {e}") from e
        headers = _session_headers(session, ani)
        # volumeStore prefers apple-plist; classic dispatch uses form-urlencoded.
        if "volumeStoreDownloadProduct" in url:
            headers["Content-Type"] = "application/x-apple-plist"
            payload = _plist_body(body)
        else:
            headers["Content-Type"] = "application/x-www-form-urlencoded"
            payload = _plist_body(body)
        status, _, raw = _http("POST", url, headers=headers, body=payload, timeout=90)
        plist = _loads_plist(raw)
        failure = str(plist.get("failureType") or "")
        customer = str(plist.get("customerMessage") or "")
        if failure in ("2034", "2042"):
            last = StoreFetchError("Store session expired — sign in again")
            continue
        if failure in ("5002", "2059"):
            last = StoreFetchError(customer or f"Store soft miss ({failure})")
            continue
        if failure:
            last = StoreFetchError(customer or f"Store failure {failure}")
            continue
        if status >= 400:
            last = StoreFetchError(f"Store download HTTP {status}")
            continue
        cdn, meta = _song_url(plist)
        if cdn:
            return cdn, meta
        last = StoreFetchError(customer or "empty songList (not owned / wrong version)")
    raise last


def _stream_download(
    url: str,
    dest: Path,
    *,
    progress: ProgressFn | None = None,
    timeout: float = 600.0,
) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".partial")
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "*/*",
            "Accept-Encoding": "identity",
        },
        method="GET",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout, context=_tls()) as resp:
            total = int(resp.headers.get("Content-Length") or 0)
            done = 0
            last_pct = -1
            with tmp.open("wb") as f:
                while True:
                    chunk = resp.read(1024 * 256)
                    if not chunk:
                        break
                    f.write(chunk)
                    done += len(chunk)
                    if progress and total > 0:
                        pct = int(done * 100 / total)
                        if pct != last_pct and (pct % 5 == 0 or pct == 100):
                            last_pct = pct
                            progress(f"IPA {pct}% ({done // (1024 * 1024)} MiB)")
    except urllib.error.URLError as e:
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass
        raise StoreFetchError(f"IPA download failed: {e.reason}") from e
    tmp.replace(dest)
    return dest


def download_ipa(
    session: StoreSession,
    adam_id: str,
    version_id: str,
    dest: Path,
    *,
    progress: ProgressFn | None = None,
) -> Path:
    """Login bag → CDN URL → write ``dest`` IPA."""
    cdn, meta = request_download(
        session, adam_id, version_id, progress=progress
    )
    if progress:
        name = str(meta.get("bundleDisplayName") or meta.get("itemName") or adam_id)
        progress(f"Downloading {name}…")
    return _stream_download(cdn, dest, progress=progress)


def fetch_ipa(
    *,
    email: str,
    password: str,
    code: str,
    adam_id: str,
    version_id: str,
    dest: Path,
    progress: ProgressFn | None = None,
) -> Path:
    """Convenience: Store login + download into ``dest``."""
    session = login(email, password, code, progress=progress)
    return download_ipa(
        session, adam_id, version_id, dest, progress=progress
    )


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()
