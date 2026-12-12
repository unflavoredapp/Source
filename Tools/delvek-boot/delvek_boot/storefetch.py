"""iTunes Store login + IPA download for FairPlayedWork (no DELvEK app).

Uses Mac-ADI anisette headers from ``storeauth`` and Apple's native/fast
auth endpoint, then thin ``buyProduct`` + ``volumeStoreDownloadProduct``
for the IPA CDN URL (POST redirects keep method/body for Apple pods).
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
BUY_PRODUCT = "/WebObjects/MZFinance.woa/wa/buyProduct"
DOWNLOAD_DISPATCH = (
    "https://downloaddispatch.itunes.apple.com"
    "/WebObjects/DownloadDispatch.woa/wa/ent/download"
)
BAG_URL = "https://init.itunes.apple.com/bag.xml"
USER_AGENT = "Configurator/2.15 (Macintosh; OS X 15.0; 24A335) AppleWebKit/605.1.15"
_REDIRECT_CODES = frozenset({301, 302, 307, 308})
_MAX_REDIRECTS = 5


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


class _KeepPostRedirect(urllib.request.HTTPRedirectHandler):
    """Preserve POST method + body on 301/302/307/308 (Apple Store pods).

    Stock urllib turns POST→GET on 301/302 and drops the body, which yields
    empty ``songList`` bags from pod redirects. 307/308 raise instead of
    following; keep the original method and payload for all four codes.
    """

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        method = req.get_method()
        if code not in _REDIRECT_CODES:
            return super().redirect_request(req, fp, code, msg, headers, newurl)
        if method in ("GET", "HEAD"):
            return super().redirect_request(req, fp, code, msg, headers, newurl)
        newurl = newurl.replace(" ", "%20")
        # Drop Content-Length so urllib recalculates; keep Content-Type + body.
        newheaders = {
            k: v
            for k, v in req.headers.items()
            if k.lower() != "content-length"
        }
        return urllib.request.Request(
            newurl,
            data=req.data,
            headers=newheaders,
            origin_req_host=req.origin_req_host,
            unverifiable=True,
            method=method,
        )


def _tls() -> ssl.SSLContext:
    # Same as storeauth: a-Shell CA store often fails Apple chains.
    return ssl._create_unverified_context()


def _opener() -> urllib.request.OpenerDirector:
    return urllib.request.build_opener(
        _KeepPostRedirect(),
        urllib.request.HTTPSHandler(context=_tls()),
    )


def _http(
    method: str,
    url: str,
    *,
    headers: dict[str, str] | None = None,
    body: bytes | None = None,
    timeout: float = 90.0,
    _hops: int = 0,
) -> tuple[int, dict[str, str], bytes]:
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https":
        raise StoreFetchError(f"refusing non-HTTPS URL: {u.scheme}")
    hdrs = dict(headers or {})
    req = urllib.request.Request(
        url,
        data=body,
        method=method.upper(),
        headers=hdrs,
    )
    try:
        with _opener().open(req, timeout=timeout) as resp:
            raw_headers = {k: v for k, v in resp.headers.items()}
            return int(resp.status), raw_headers, resp.read()
    except urllib.error.HTTPError as e:
        raw = e.read() if hasattr(e, "read") else b""
        hdrs_out = {k: v for k, v in (e.headers.items() if e.headers else [])}
        code = int(e.code)
        # Redirect handler may still raise (e.g. hop limit); follow Location
        # manually while preserving method + body for Apple pods.
        if code in _REDIRECT_CODES and _hops < _MAX_REDIRECTS:
            loc = _header(hdrs_out, "Location")
            if loc:
                next_url = urllib.parse.urljoin(url, loc)
                nxt = urllib.parse.urlsplit(next_url)
                if nxt.scheme == "https" and nxt.hostname:
                    return _http(
                        method,
                        next_url,
                        headers=hdrs,
                        body=body,
                        timeout=timeout,
                        _hops=_hops + 1,
                    )
        return code, hdrs_out, raw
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


def _login_refuse_detail(
    status: int, plist: dict[str, Any], resp_headers: dict[str, str]
) -> str:
    customer = str(plist.get("customerMessage") or "").strip()
    failure = str(plist.get("failureType") or "").strip()
    amd = _header(resp_headers, "X-Apple-AMD-Action")
    parts = [p for p in (customer, failure and f"failure {failure}", amd and f"AMD {amd}") if p]
    if parts:
        return "; ".join(parts)
    return f"HTTP {status}"


def login(
    email: str,
    password: str,
    code: str = "",
    *,
    progress: ProgressFn | None = None,
) -> StoreSession:
    """iTunes native/fast login with anisette proofs.

    Attempt 1 is always password-only. A GrandSlam / SMS OTP must not be
    concatenated onto the password until Apple returns the Configurator 2FA
    challenge — stuffing a stale code there yields HTTP 500 and looks like a
    login loop across auth/buy hosts.
    """
    email = (email or "").strip()
    if not email or "@" not in email:
        raise StoreFetchError("Apple ID email looks empty")
    if not password:
        raise StoreFetchError("Apple ID password required")
    digits = "".join(ch for ch in (code or "") if ch.isascii() and ch.isdigit())

    if progress:
        progress("Store anisette…")
    try:
        ani = storeauth.anisette_pairs(progress=progress)
    except storeauth.AuthError as e:
        raise StoreFetchError(f"anisette: {e}") from e
    except Exception as e:
        # Never let raw socket timeouts crash the CLI.
        raise StoreFetchError(f"anisette: {e}") from e

    guid = device_guid()
    # native/fast is the commerce login. buy authenticate is a legacy fallback
    # only — trying it on every failure with a bad password+OTP looks like a loop.
    endpoints = [NATIVE_FAST]
    try:
        bag_ep = _login_endpoint(guid)
        if bag_ep.startswith("https://") and bag_ep not in endpoints:
            # Prefer bag authenticateAccount when it points at native/fast-style auth.
            if "native/fast" in bag_ep or "authenticate" in bag_ep:
                endpoints = [bag_ep] if "native/fast" in bag_ep else [NATIVE_FAST, bag_ep]
    except StoreFetchError:
        pass

    last = StoreFetchError("Store login failed")
    amd_refreshed = False
    needs_2fa = False

    def _post(endpoint: str, attempt: int, otp: str) -> StoreSession | None:
        nonlocal last, ani, amd_refreshed, needs_2fa
        if progress:
            host = urllib.parse.urlsplit(endpoint).hostname or endpoint
            progress(f"Store login {host}…")
        body = _auth_body(email, password, otp, guid, attempt)
        headers = _store_headers(ani)
        status, resp_headers, raw = _http(
            "POST", endpoint, headers=headers, body=body, timeout=60
        )
        plist = _loads_plist(raw)
        customer = str(plist.get("customerMessage") or "")
        failure = str(plist.get("failureType") or "")

        if customer == "MZFinance.BadLogin.Configurator_message":
            needs_2fa = True
            last = StoreFetchError(
                "Apple needs a 2FA code for Store login "
                "(trusted-device / SMS code — not the GrandSlam one from Apple ID setup)"
            )
            return None

        if status == 200 and (plist.get("passwordToken") or plist.get("dsPersonId")):
            return _parse_session(email, guid, plist, resp_headers)

        action = _header(resp_headers, "X-Apple-AMD-Action").upper()
        if action in ("SP", "RP") or customer.startswith("AMD-Action"):
            if amd_refreshed:
                last = StoreFetchError(
                    "Apple asked for Store device verification (AMD) twice; "
                    "anisette could not satisfy it"
                )
                return None
            if progress:
                progress("Store AMD — refreshing anisette…")
            try:
                ani = storeauth.anisette_pairs(progress=progress)
            except (storeauth.AuthError, Exception) as e:
                raise StoreFetchError(f"anisette: {e}") from e
            amd_refreshed = True
            # One immediate retry on the same endpoint with fresh anisette.
            return _post(endpoint, attempt, otp)

        if failure == "-5000" and attempt == 1 and not otp:
            # Soft miss without Configurator message — treat like credentials/2FA.
            needs_2fa = True
            last = StoreFetchError(
                "Store login soft-failed (-5000); a fresh 2FA code may be required"
            )
            return None

        last = StoreFetchError(
            f"Store login refused: {_login_refuse_detail(status, plist, resp_headers)}"
        )
        return None

    # --- Attempt 1: password only (ignore any stale OTP on the job) ---
    for endpoint in endpoints:
        try:
            session = _post(endpoint, 1, "")
        except StoreFetchError as e:
            last = e
            continue
        if session is not None:
            return session
        if needs_2fa:
            break

    if needs_2fa:
        if not digits:
            raise last
        # --- Attempt 2: password + Store 2FA code (only after Apple asked) ---
        if progress:
            progress("Store login with 2FA code…")
        for endpoint in endpoints:
            try:
                session = _post(endpoint, 2, digits)
            except StoreFetchError as e:
                last = e
                continue
            if session is not None:
                return session
            if (
                "2FA code was wrong" in str(last)
                or "Configurator" in str(last)
                or "needs a 2FA" in str(last)
            ):
                last = StoreFetchError("That Store 2FA code was wrong")
        raise last

    # Last resort: legacy buy authenticate once (password only).
    if AUTHENTICATE not in endpoints:
        if progress:
            progress("Store login buy.itunes.apple.com (legacy)…")
        try:
            session = _post(AUTHENTICATE, 1, "")
        except StoreFetchError as e:
            last = e
            session = None
        if session is not None:
            return session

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


def _buy_urls(session: StoreSession) -> list[str]:
    urls = [f"https://buy.itunes.apple.com{BUY_PRODUCT}"]
    if session.pod and session.pod.isdigit():
        urls.insert(
            0,
            f"https://p{session.pod}-buy.itunes.apple.com{BUY_PRODUCT}",
        )
    seen: set[str] = set()
    out: list[str] = []
    for u in urls:
        if u not in seen:
            seen.add(u)
            out.append(u)
    return out


def _purchase_free(
    session: StoreSession,
    adam_id: str,
    *,
    progress: ProgressFn | None = None,
) -> None:
    """Thin buyProduct (legacy phone path) so free titles land in songList.

    Mirrors APP StoreRequest.performLegacyPhonePurchase — no kbsync / serial
    enrichment. Already-owned (failureType 5002 + already purchased) is OK.
    """
    guid = session.guid or device_guid()
    body = {
        "appExtVrsId": "0",
        "buyWithoutAuthorization": "true",
        "guid": guid,
        "hasAskedToFulfillPreorder": "true",
        "hasDoneAgeCheck": "true",
        "price": "0",
        "pricingParameters": "STDQ",
        "productType": "C",
        "salableAdamId": adam_id,
    }
    payload = _plist_body(body)
    last = StoreFetchError("buyProduct did not answer")
    for url in _buy_urls(session):
        if progress:
            host = urllib.parse.urlsplit(url).hostname or url
            progress(f"Store buyProduct {host}…")
        try:
            ani = storeauth.anisette_pairs(progress=progress)
        except (storeauth.AuthError, Exception) as e:
            raise StoreFetchError(f"anisette: {e}") from e
        headers = _session_headers(session, ani)
        headers["Content-Type"] = "application/x-apple-plist"
        status, _, raw = _http("POST", url, headers=headers, body=payload, timeout=60)
        plist = _loads_plist(raw)
        failure = str(plist.get("failureType") or "")
        customer = str(plist.get("customerMessage") or "")
        lower = customer.lower()
        if failure in ("2034", "2042"):
            last = StoreFetchError("Store session expired — sign in again")
            continue
        if failure == "5002":
            if "already purchased" in lower or "已购买" in customer or not customer:
                return
            last = StoreFetchError(customer or "buyProduct soft miss (5002)")
            continue
        if failure:
            last = StoreFetchError(customer or f"buyProduct failure {failure}")
            continue
        if status >= 400:
            last = StoreFetchError(f"buyProduct HTTP {status}")
            continue
        # Success / purchaseSuccess / empty failure → proceed to download.
        return
    # Soft-fail: volumeStore may still resolve ownership for already-owned apps.
    if progress:
        progress(f"buyProduct skipped ({last})")


def request_download(
    session: StoreSession,
    adam_id: str,
    version_id: str = "",
    *,
    progress: ProgressFn | None = None,
) -> tuple[str, dict[str, Any]]:
    """buyProduct (free) then volumeStoreDownloadProduct / DownloadDispatch."""
    adam = str(adam_id).strip()
    if not adam.isdigit():
        raise StoreFetchError("adamId must be numeric")
    _purchase_free(session, adam, progress=progress)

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
            ani = storeauth.anisette_pairs(progress=progress)
        except (storeauth.AuthError, Exception) as e:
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
        last = StoreFetchError(
            customer
            or "empty songList after buyProduct "
            "(not owned / wrong storefront / paid app / version mismatch)"
        )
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
