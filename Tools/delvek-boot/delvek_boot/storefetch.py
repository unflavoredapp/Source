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
# Legacy authenticate mirrors — buy.itunes sometimes answers 301 with no Location
# after a poisoned cookie jar; pods and itunes.apple.com still speak the same API.
AUTHENTICATE_MIRRORS: tuple[str, ...] = (
    AUTHENTICATE,
    "https://p25-buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate",
    "https://p27-buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate",
    "https://itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate",
)
VOLUME_DOWNLOAD = (
    "/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct"
)
BUY_PRODUCT = "/WebObjects/MZFinance.woa/wa/buyProduct"
DOWNLOAD_DISPATCH = (
    "https://downloaddispatch.itunes.apple.com"
    "/WebObjects/DownloadDispatch.woa/wa/ent/download"
)
BAG_URL = "https://init.itunes.apple.com/bag.xml?ix=6"
USER_AGENT = "Configurator/2.17 (Macintosh; OS X 15.0; 24A335) AppleWebKit/605.1.15"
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
    anisette: dict[str, str] | None,
    *,
    store_front: str = "143441-1,34",
    extra: dict[str, str] | None = None,
    use_anisette: bool = True,
) -> dict[str, str]:
    """Build Store headers. Anisette is optional — burned public OTPs often 403."""
    headers = {
        "Content-Type": "application/x-apple-plist",
        "Accept": "*/*",
        "User-Agent": USER_AGENT,
        "X-Apple-Store-Front": store_front,
    }
    if use_anisette and anisette:
        md = anisette.get("X-Apple-I-MD") or anisette.get("X-Apple-AMD") or ""
        mdm = anisette.get("X-Apple-I-MD-M") or anisette.get("X-Apple-AMD-M") or ""
        headers["X-Apple-I-MD"] = md
        headers["X-Apple-I-MD-M"] = mdm
        headers["X-Apple-AMD"] = md
        headers["X-Apple-AMD-M"] = mdm
        headers["X-Mme-Device-Id"] = anisette.get("X-Mme-Device-Id") or ""
        rinfo = anisette.get("X-Apple-I-MD-RINFO") or ""
        if rinfo:
            headers["X-Apple-I-MD-RINFO"] = rinfo
    if extra:
        headers.update({k: v for k, v in extra.items() if v})
    return {k: v for k, v in headers.items() if v}


def _auth_body(email: str, password: str, code: str, guid: str, attempt: int) -> bytes:
    return _plist_body(
        {
            "appleId": email,
            "attempt": str(attempt),
            "createSession": "true",
            "guid": guid,
            "password": password + (code or ""),
            "rmp": "0",
            "why": "signIn",
        }
    )


def _normalize_login_url(url: str) -> str:
    """Ensure native/fast keeps its trailing slash (Apple 301/404 without it)."""
    u = (url or "").strip()
    if not u.startswith("https://"):
        return u
    if "native/fast" in u and not u.rstrip("/").endswith("native/fast"):
        return u
    if u.rstrip("/").endswith("auth/v1/native/fast"):
        return u.rstrip("/") + "/"
    return u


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


def _merge_cookies(existing: str, headers: dict[str, str]) -> str:
    """Merge Set-Cookie into a Cookie header (last write wins per name)."""
    jar: dict[str, str] = {}
    for part in (existing or "").split(";"):
        part = part.strip()
        if "=" in part:
            n, _, v = part.partition("=")
            jar[n.strip()] = v.strip()
    for part in _cookie_jar(headers).split(";"):
        part = part.strip()
        if "=" in part:
            n, _, v = part.partition("=")
            jar[n.strip()] = v.strip()
    return "; ".join(f"{k}={v}" for k, v in jar.items() if k)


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
    # Prefer merged Cookie if caller already accumulated a jar on the session path.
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
    sep = "&" if "?" in BAG_URL else "?"
    status, _, raw = _http(
        "GET",
        f"{BAG_URL}{sep}guid={urllib.parse.quote(guid)}",
        headers={"Accept": "application/xml", "User-Agent": USER_AGENT},
        timeout=30,
    )
    if status >= 400:
        return NATIVE_FAST
    bag = _loads_plist(raw)
    addr = ""
    if isinstance(bag, dict):
        # Newer bags put authenticateAccount at the root; older under urlBag.
        addr = str(bag.get("authenticateAccount") or "")
        if not addr.startswith("https://"):
            url_bag = bag.get("urlBag") if isinstance(bag.get("urlBag"), dict) else {}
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
    otp_prompt: Callable[[], str] | None = None,
) -> StoreSession:
    """iTunes Store login with anisette proofs.

    Flow:
      1. POST attempt=1 with password only (never a stale GrandSlam OTP).
      2. On Configurator / -5000 → prompt Store 2FA **inside this login**
         (same host + cookies). A second login() burns the pushed code.
      3. attempt=2 with password+StoreOTP on that same endpoint.
      4. Empty 204/403 escalates to delvek.bot/anisette; burned OTPs fall bare.
    """
    email = (email or "").strip()
    if not email or "@" not in email:
        raise StoreFetchError("Apple ID email looks empty")
    if not password:
        raise StoreFetchError("Apple ID password required")
    digits = "".join(ch for ch in (code or "") if ch.isascii() and ch.isdigit())

    # Start bare Configurator; escalate to delvek.bot/anisette on AMD or empty
    # 204/403/404 (common without device headers). Burned OTPs fall back to bare.
    ani: dict[str, str] = {}
    cookies = ""
    if progress:
        progress("Store login (Configurator; escalate to delvek.bot/anisette)…")

    guid = device_guid()
    endpoints: list[str] = []
    # Prefer native/fast first; then legacy authenticate (+ pod mirrors).
    for ep in (NATIVE_FAST, *AUTHENTICATE_MIRRORS):
        ep = _normalize_login_url(ep)
        if ep not in endpoints:
            endpoints.append(ep)
    try:
        bag_ep = _normalize_login_url(_login_endpoint(guid))
        if bag_ep.startswith("https://") and bag_ep not in endpoints:
            endpoints.append(bag_ep)
    except StoreFetchError:
        pass

    last = StoreFetchError("Store login failed")
    amd_refreshed = False
    gateway_minted = False
    reminted = False

    def _mint_gateway(*, why: str) -> bool:
        nonlocal ani, gateway_minted
        if progress:
            progress(f"Store {why} — minting delvek.bot/anisette…")
        try:
            try:
                from . import fairplay as _fp

                _fp.ensure_anisette(progress=progress)
            except Exception:
                pass
            ani = storeauth.anisette_pairs(progress=progress)
            gateway_minted = bool(ani)
            return gateway_minted
        except (storeauth.AuthError, Exception) as e:
            if progress:
                progress(f"  anisette mint failed ({e})")
            ani = {}
            return False

    def _post(
        endpoint: str,
        attempt: int,
        otp: str,
        *,
        use_anisette: bool = False,
        allow_bare: bool = True,
        allow_anisette: bool = True,
    ) -> tuple[str, StoreSession | None]:
        """Returns (kind, session) where kind is ok|needs_2fa|reject|wrong_2fa."""
        nonlocal last, ani, amd_refreshed, cookies
        endpoint = _normalize_login_url(endpoint)
        if progress:
            host = urllib.parse.urlsplit(endpoint).hostname or endpoint
            kind = "native" if "native/fast" in endpoint else "legacy"
            mode = "anisette" if (use_anisette and ani) else "bare"
            progress(f"Store login {host} ({kind}, {mode}, attempt {attempt})…")
        body = _auth_body(email, password, otp, guid, attempt)
        extra = {"Cookie": cookies} if cookies else None
        headers = _store_headers(
            ani, use_anisette=use_anisette and bool(ani), extra=extra
        )
        status, resp_headers, raw = _http(
            "POST", endpoint, headers=headers, body=body, timeout=60
        )
        plist = _loads_plist(raw)
        customer = str(plist.get("customerMessage") or "")
        failure = str(plist.get("failureType") or "")
        # Only keep cookies from useful answers — empty 204/301 jars poison
        # the next mode switch into "HTTP 301 (no Location)".
        if status == 200 or customer or failure or plist:
            cookies = _merge_cookies(cookies, resp_headers)

        if customer == "MZFinance.BadLogin.Configurator_message":
            last = StoreFetchError(
                "Apple needs a 2FA code for Store login "
                "(trusted-device / SMS code — not the GrandSlam one from Apple ID setup)"
            )
            return ("wrong_2fa" if otp else "needs_2fa", None)

        if status == 200 and (plist.get("passwordToken") or plist.get("dsPersonId")):
            try:
                session = _parse_session(email, guid, plist, resp_headers)
                if cookies:
                    session.cookies = cookies
                return ("ok", session)
            except StoreFetchError as e:
                last = e
                return ("reject", None)

        action = _header(resp_headers, "X-Apple-AMD-Action").upper()
        if action in ("SP", "RP") or customer.startswith("AMD-Action"):
            if not amd_refreshed:
                amd_refreshed = True
                cookies = ""
                if _mint_gateway(why="AMD"):
                    return _post(
                        endpoint,
                        attempt,
                        otp,
                        use_anisette=True,
                        allow_bare=False,
                        allow_anisette=False,
                    )
            last = StoreFetchError(
                "Apple asked for Store device verification (AMD); "
                "anisette gateway could not satisfy it"
            )

        if failure == "-5000" and attempt == 1 and not otp:
            last = StoreFetchError(
                "Store login soft-failed (-5000); a fresh 2FA code may be required"
            )
            return ("needs_2fa", None)

        # Bare empty 204/403/404 → escalate to gateway anisette on this host.
        if (
            status in (204, 403, 404)
            and not plist
            and not use_anisette
            and allow_anisette
        ):
            cookies = ""
            if not ani and not _mint_gateway(why=f"HTTP {status}"):
                pass
            elif ani:
                return _post(
                    endpoint,
                    attempt,
                    otp,
                    use_anisette=True,
                    allow_bare=allow_bare,
                    allow_anisette=False,
                )

        # Instant 403/204 with anisette — remint once via gateway, then bare.
        if status in (204, 403) and use_anisette and ani:
            nonlocal reminted
            if not reminted:
                reminted = True
                cookies = ""
                ani = {}
                if _mint_gateway(why=f"HTTP {status} remint"):
                    return _post(
                        endpoint,
                        attempt,
                        otp,
                        use_anisette=True,
                        allow_bare=allow_bare,
                        allow_anisette=False,
                    )
            if allow_bare:
                if progress:
                    progress(
                        f"Store login HTTP {status} — retrying without anisette…"
                    )
                cookies = ""
                return _post(
                    endpoint,
                    attempt,
                    otp,
                    use_anisette=False,
                    allow_bare=False,
                    allow_anisette=False,
                )

        # Unfollowed 301/302 — hop Location, else clear jar + try authenticate mirrors.
        if status in (301, 302, 303, 307, 308) and not plist:
            loc = _header(resp_headers, "Location")
            if loc and loc.rstrip("/") != endpoint.rstrip("/"):
                if progress:
                    progress(f"Store login redirect → {urllib.parse.urlsplit(loc).hostname}…")
                return _post(
                    loc,
                    attempt,
                    otp,
                    use_anisette=use_anisette,
                    allow_bare=allow_bare,
                    allow_anisette=allow_anisette,
                )
            # 301 with no Location is often a poisoned cookie / dead buy front.
            if "authenticate" in endpoint and allow_bare:
                cookies = ""
                for mirror in AUTHENTICATE_MIRRORS:
                    if mirror.rstrip("/") == endpoint.rstrip("/"):
                        continue
                    if progress:
                        progress(
                            f"Store login 301 (no Location) → "
                            f"{urllib.parse.urlsplit(mirror).hostname}…"
                        )
                    kind, session = _post(
                        mirror,
                        attempt,
                        otp,
                        use_anisette=use_anisette,
                        allow_bare=False,
                        allow_anisette=allow_anisette,
                    )
                    if kind == "ok" and session is not None:
                        return kind, session
                    if kind in ("needs_2fa", "wrong_2fa"):
                        return kind, session
            last = StoreFetchError(
                f"Store login refused: HTTP {status} on "
                f"{urllib.parse.urlsplit(endpoint).path or endpoint}"
                + (f" → {loc}" if loc else " (no Location)")
            )
            return ("reject", None)

        # native/fast often 404/204 after Apple patches — caller tries legacy.
        if status in (204, 403, 404, 503) and not plist:
            last = StoreFetchError(
                f"Store login refused: HTTP {status} on "
                f"{urllib.parse.urlsplit(endpoint).path or endpoint}"
            )
            return ("reject", None)

        last = StoreFetchError(
            f"Store login refused: {_login_refuse_detail(status, plist, resp_headers)}"
        )
        return ("reject", None)

    def _finish_with_otp(
        endpoint: str,
        otp: str,
        *,
        use_anisette: bool,
    ) -> tuple[str, StoreSession | None]:
        """attempt=2 only — never attempt=1 once Apple has pushed a code."""
        if progress:
            progress("Store login with 2FA code (attempt 2, same session)…")
        kind, session = _post(
            endpoint,
            2,
            otp,
            use_anisette=use_anisette and bool(ani),
            allow_bare=not use_anisette,
            allow_anisette=not use_anisette,
        )
        if kind in ("needs_2fa", "wrong_2fa"):
            return ("wrong_2fa", None)
        return kind, session

    def _try_endpoint(endpoint: str) -> tuple[str, StoreSession | None]:
        """Password-only attempt=1; on 2FA challenge, prompt and attempt=2 here."""
        nonlocal digits
        # Pre-supplied OTP (legacy retry path): attempt=2 only, never re-push.
        if digits:
            if not ani:
                _mint_gateway(why="2FA resume")
            return _finish_with_otp(endpoint, digits, use_anisette=True)

        kind, session = _post(endpoint, 1, "")
        if kind == "ok" and session is not None:
            return kind, session
        if kind != "needs_2fa":
            return kind, session

        # Apple pushed a Store code on THIS host — stay here with cookies.
        otp = digits
        if not otp and otp_prompt is not None:
            if progress:
                progress(
                    "Apple needs a Store 2FA code "
                    "(trusted-device / SMS — not the GrandSlam setup code)…"
                )
            raw = otp_prompt() or ""
            otp = "".join(ch for ch in raw if ch.isascii() and ch.isdigit())
            digits = otp
        if not otp:
            return ("needs_2fa", None)
        if not ani:
            _mint_gateway(why="2FA")
        return _finish_with_otp(endpoint, otp, use_anisette=True)

    # With a pre-typed OTP prefer legacy authenticate (Configurator challenge host).
    order = list(endpoints)
    if digits:
        legacy = _normalize_login_url(AUTHENTICATE)
        order = [legacy] + [e for e in endpoints if e != legacy]

    for endpoint in order:
        try:
            kind, session = _try_endpoint(endpoint)
        except StoreFetchError as e:
            last = e
            continue
        if kind == "ok" and session is not None:
            return session
        if kind == "wrong_2fa":
            raise StoreFetchError("That Store 2FA code was wrong")
        if kind == "needs_2fa":
            # No prompt available / empty code — stop hopping (don't push two codes).
            raise last
        # reject → try next endpoint (native 404 → legacy authenticate + 302 pod)

    if not digits and "2FA" in str(last):
        raise last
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
    otp_prompt: Callable[[], str] | None = None,
) -> Path:
    """Convenience: Store login + download into ``dest``."""
    session = login(
        email, password, code, progress=progress, otp_prompt=otp_prompt
    )
    return download_ipa(
        session, adam_id, version_id, dest, progress=progress
    )


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()
