"""GrandSlam Apple ID auth for delvek-boot (siboot-style).

Signs in through Mac-ADI anisette mirrors + GrandSlam SRP-6a. The password
is only sent to Apple (as an SRP proof). When Apple needs a second factor,
``request_code`` pushes a trusted-device / SMS code, then ``submit_code``
checks it — so the CLI never asks for a code before Apple has sent one.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import http.client
import json
import os
import plistlib
import socket
import ssl
import struct
import threading
import time
import urllib.parse
import uuid
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

from . import config
from ._vendor import pysrp as srp

srp.rfc5054_enable()
srp.no_username_in_x()

# Bulk HTTPS anisette-v3 mirrors. Mac-ADI / iloader / SideStore preferred at
# the front; everything else is last-resort. HTTP-only hosts skipped (ATS).
# Live lists are merged at runtime from SideStore. Override / prepend with
# DELVEK_ANISETTE (comma-separated HTTPS URLs).
# First-party VPS gateway (Mac-ADI failover) — FairPlayedWork dependency.
DELVEK_ANISETTE_GATEWAY = "https://fairdump.com/anisette"
DELVEK_ANISETTE_GATEWAYS: tuple[str, ...] = (
    "https://fairdump.com/anisette",
    "https://delvek.bot/anisette",
    "https://airshare.lol/anisette",
    "https://delvek.net/anisette",
)

ANISETTE_SERVERS: tuple[str, ...] = (
    # --- DELvEK VPS gateway (preferred dependency) ---
    *DELVEK_ANISETTE_GATEWAYS,
    # --- Preferred Mac-ADI / current SideStore "new" ---
    "https://new.ani.sidestore.io",
    "https://mac-ani.jkcoxson.com",
    "https://ani.iloader.app",
    "https://ani2.iloader.app",
    "https://ani3.stikstore.app",
    "https://ani.stikstore.app",
    "https://anisette.lillq.me",
    # --- Windows-ADI ---
    "https://ani.jkcoxson.com",
    "https://ani2.stikstore.app",
    "https://win.ani.sidestore.io",
    # --- SideStore / community bulk ---
    "https://ani.sidestore.io",
    "https://ani.sidestore.app",
    "https://ani.sidestore.zip",
    "https://ani.846969.xyz",
    "https://ani.npeg.us",
    "https://anisette.wedotstud.io",
    "https://ani.idevicehacked.com",
    "https://ani.neoarz.com",
    "https://ani.neoarz.xyz",
    "https://ani.owoellen.rocks",
    "https://ani.xu30.top",
    "https://ani3server.fly.dev",
    "https://ani.jaydenha.uk",
    "https://anisette.crystall1ne.dev",
    "https://omni.ethxn.xyz",
    "https://ani.uwucloud.fun",
    "https://ani.sjwon0368.dpdns.org",
)

_ANISETTE_REMOTE_SOURCES: tuple[str, ...] = (
    "https://servers.sidestore.io/servers.json",
    "https://raw.githubusercontent.com/SideStore/anisette-servers/main/servers.json",
)

_remote_anisette_lock = threading.Lock()
_remote_anisette_cache: tuple[float, tuple[str, ...]] | None = None


def _normalize_anisette_url(url: str) -> str | None:
    u = (url or "").strip().rstrip("/")
    if not u.startswith("https://"):
        return None
    parts = urllib.parse.urlsplit(u)
    if not parts.hostname:
        return None
    origin = f"https://{parts.hostname}" + (f":{parts.port}" if parts.port else "")
    path = (parts.path or "").rstrip("/")
    # Drop accidental /v3/... suffixes from pasted lists; keep gateway bases
    # like https://delvek.bot/anisette.
    if path.endswith("/v3") or "/v3/" in path or path.endswith("/client_info"):
        path = path.split("/v3", 1)[0].rstrip("/")
    if path in ("", "/"):
        return origin
    return origin + path


def _parse_anisette_server_json(raw: bytes) -> list[str]:
    try:
        data = json.loads(raw.decode("utf-8"))
    except (ValueError, UnicodeDecodeError):
        return []
    rows: Any
    if isinstance(data, list):
        rows = data
    elif isinstance(data, dict):
        rows = data.get("servers") or data.get("anisette") or data.get("urls") or []
    else:
        return []
    out: list[str] = []
    if not isinstance(rows, list):
        return out
    for row in rows:
        if isinstance(row, str):
            addr = row
        elif isinstance(row, dict):
            addr = str(row.get("address") or row.get("url") or row.get("server") or "")
        else:
            continue
        norm = _normalize_anisette_url(addr)
        if norm and norm not in out:
            out.append(norm)
    return out


def _fetch_remote_anisette_servers() -> tuple[str, ...]:
    """Merge SideStore’s live servers.json (cached ~1h). Best-effort."""
    global _remote_anisette_cache
    now = time.time()
    with _remote_anisette_lock:
        if _remote_anisette_cache and now - _remote_anisette_cache[0] < 3600:
            return _remote_anisette_cache[1]
    found: list[str] = []
    for url in _ANISETTE_REMOTE_SOURCES:
        try:
            status, _, body = _http_request("GET", url, timeout=6.0)
        except Exception:
            continue
        if status >= 400 or not body:
            continue
        for u in _parse_anisette_server_json(body):
            if u not in found:
                found.append(u)
        if found:
            break  # one live source is enough
    result = tuple(found)
    with _remote_anisette_lock:
        _remote_anisette_cache = (now, result)
    return result


def _local_anisette_dep_servers() -> list[str]:
    """Read FairPlayedWork/deps/anisette.json when present."""
    try:
        from . import fairplay

        path = fairplay.deps_dir() / "anisette.json"
        if not path.is_file():
            return []
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []
    rows: Any
    if isinstance(data, dict):
        rows = data.get("servers") or data.get("gateways") or []
        if isinstance(data.get("base"), str):
            rows = [data["base"], *(rows if isinstance(rows, list) else [])]
    elif isinstance(data, list):
        rows = data
    else:
        return []
    out: list[str] = []
    if not isinstance(rows, list):
        return out
    for row in rows:
        addr = row if isinstance(row, str) else str(
            (row or {}).get("address") or (row or {}).get("url") or ""
        )
        norm = _normalize_anisette_url(addr)
        if norm and norm not in out:
            out.append(norm)
    return out


def anisette_server_list() -> tuple[str, ...]:
    """VPS gateway + FairPlay dep + bulk mirrors + SideStore JSON + env."""
    extra: list[str] = []
    raw = (os.environ.get("DELVEK_ANISETTE") or "").strip()
    if raw:
        for part in raw.replace(";", ",").split(","):
            norm = _normalize_anisette_url(part)
            if norm and norm not in extra:
                extra.append(norm)
    dep = _local_anisette_dep_servers()
    remote = list(_fetch_remote_anisette_servers())
    preferred = [u for u in ANISETTE_SERVERS if _normalize_anisette_url(u)]
    out: list[str] = []
    # Never rotate the VPS gateway off the front — it is the FairPlay dependency.
    gateways = [g for g in DELVEK_ANISETTE_GATEWAYS if _normalize_anisette_url(g)]
    for u in (*extra, *gateways, *dep, *preferred, *remote):
        norm = _normalize_anisette_url(u)
        if norm and norm not in out:
            out.append(norm)
    # Soft-rotate only among public mirrors after env overrides + gateways.
    gw_n = 0
    for u in out:
        if u in extra or u in gateways:
            gw_n += 1
        else:
            break
    rest = out[gw_n:]
    if len(rest) > 1:
        head = min(8, len(rest))
        off = int(time.time() // 300) % head
        rest = rest[off:head] + rest[:off] + rest[head:]
        out = out[:gw_n] + rest
    return tuple(out)

URL_BAG = "https://gsa.apple.com/grandslam/GsService2/lookup"
GSA_SERVICE = "https://gsa.apple.com/grandslam/GsService2"
AUTH_ROOT = "https://gsa.apple.com/auth"
VALIDATE = "https://gsa.apple.com/grandslam/GsService2/validate"
TRUSTED_DEVICE = "https://gsa.apple.com/auth/verify/trusteddevice"

# "Mac OS X", not "macOS" — Apple has answered <macOS;…> with HTTP 503.
CURRENT_MAC_CLIENT_INFO = (
    "<MacBookPro18,3> <Mac OS X;26.6;25F84> "
    "<com.apple.AuthKit/1 (com.apple.akd/1.0)>"
)
CURRENT_MAC_USER_AGENT = "AuthKit/1 (Macintosh; OS X 26.6) (com.apple.akd/1.0)"
AKD_USER_AGENT = "akd/1.0 CFNetwork/808.1.4"
STOCK_ANDROID_CLIENTS = (
    "<MacBookPro13,2> <macOS;13.1;22C65>",
    "<MacBookPro15,1> <Mac OS X;10.15.2;19C57>",
)

CLAIM_CURRENT = "current-mac"
CLAIM_ADVERTISED = "advertised"


class AuthError(RuntimeError):
    """Apple ID / GrandSlam failure."""


# ---------------------------------------------------------------------------
# Minimal HTTP + WebSocket (a-Shell stdlib; no requests)
# ---------------------------------------------------------------------------


class _HttpError(Exception):
    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


def _tls() -> ssl.SSLContext:
    # a-Shell's CA store rejects Apple/anisette chains (CERTIFICATE_VERIFY_FAILED).
    # Traffic is still TLS-encrypted; only certificate verification is skipped.
    return ssl._create_unverified_context()


def _http_request(
    method: str,
    url: str,
    *,
    headers: dict[str, str] | None = None,
    body: bytes | None = None,
    timeout: float = 60.0,
    fresh: bool = True,
) -> tuple[int, dict[str, str], bytes]:
    del fresh  # always fresh for GSA (reused conns have answered 5xx)
    u = urllib.parse.urlsplit(url)
    if u.scheme not in ("http", "https") or not u.hostname:
        raise _HttpError(f"bad url: {url[:80]}")
    port = u.port or (443 if u.scheme == "https" else 80)
    target = (u.path or "/") + (("?" + u.query) if u.query else "")
    hdrs = {k: str(v) for k, v in (headers or {}).items()}
    if body is not None and "Content-Length" not in {k.title(): k for k in hdrs}:
        hdrs["Content-Length"] = str(len(body))
    try:
        if u.scheme == "https":
            conn: http.client.HTTPConnection = http.client.HTTPSConnection(
                u.hostname, port, timeout=timeout, context=_tls()
            )
        else:
            conn = http.client.HTTPConnection(u.hostname, port, timeout=timeout)
        try:
            conn.request(method, target, body=body, headers=hdrs)
            resp = conn.getresponse()
            raw = resp.read()
            rh = {k: v for k, v in resp.getheaders()}
            return resp.status, rh, raw
        finally:
            conn.close()
    except (_HttpError, AuthError):
        raise
    except Exception as e:
        raise _HttpError(str(e) or type(e).__name__) from e


class _WebSocket:
    def __init__(self, sock: socket.socket, rest: bytes):
        self.sock = sock
        self.buf = bytearray(rest)

    def _read(self, n: int) -> bytes:
        while len(self.buf) < n:
            data = self.sock.recv(65536)
            if not data:
                raise _HttpError("WebSocket closed")
            self.buf += data
        out = bytes(self.buf[:n])
        del self.buf[:n]
        return out

    def _send(self, opcode: int, payload: bytes) -> None:
        mask = os.urandom(4)
        n = len(payload)
        head = bytes((0x80 | opcode,))
        if n < 126:
            head += bytes((0x80 | n,))
        elif n < 65536:
            head += bytes((0x80 | 126,)) + struct.pack(">H", n)
        else:
            head += bytes((0x80 | 127,)) + struct.pack(">Q", n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(head + mask + masked)

    def send_text(self, text: str) -> None:
        self._send(1, text.encode())

    def next_text(self, timeout: float) -> str | None:
        self.sock.settimeout(timeout)
        message: bytearray = bytearray()
        kind: int | None = None
        while True:
            b0, b1 = self._read(2)
            n = b1 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            mask = self._read(4) if b1 & 0x80 else None
            payload = self._read(n)
            if mask:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
            opcode = b0 & 0x0F
            if opcode == 8:
                return None
            if opcode == 9:
                self._send(10, payload)
                continue
            if opcode == 10:
                continue
            if opcode in (1, 2):
                kind = opcode
            message += payload
            if b0 & 0x80:
                if kind == 1:
                    return message.decode("utf-8", "replace")
                message, kind = bytearray(), None

    def close(self) -> None:
        try:
            self._send(8, b"\x03\xe8")
        except OSError:
            pass
        try:
            self.sock.close()
        except OSError:
            pass


def _websocket(url: str, timeout: float = 30.0) -> _WebSocket:
    u = urllib.parse.urlsplit(url)
    secure = u.scheme == "wss"
    port = u.port or (443 if secure else 80)
    raw = socket.create_connection((u.hostname, port), timeout=timeout)
    sock: socket.socket = (
        _tls().wrap_socket(raw, server_hostname=u.hostname) if secure else raw
    )
    key = base64.b64encode(os.urandom(16)).decode()
    target = (u.path or "/") + (("?" + u.query) if u.query else "")
    host = (
        u.hostname
        if u.port in (None, 443 if secure else 80)
        else f"{u.hostname}:{port}"
    )
    sock.sendall(
        (
            f"GET {target} HTTP/1.1\r\nHost: {host}\r\n"
            f"Upgrade: websocket\r\nConnection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        ).encode()
    )
    head = b""
    while b"\r\n\r\n" not in head:
        data = sock.recv(4096)
        if not data:
            raise _HttpError("WebSocket handshake closed")
        head += data
    end = head.index(b"\r\n\r\n") + 4
    status = head.split(b"\r\n", 1)[0]
    if b" 101" not in status:
        sock.close()
        raise _HttpError(f"no WebSocket: {status.decode('latin-1')}")
    return _WebSocket(sock, head[end:])


# ---------------------------------------------------------------------------
# AES-CBC (cryptography on a-Shell; stdlib fallback via openssl)
# ---------------------------------------------------------------------------


def _aes_cbc_decrypt(key: bytes, iv: bytes, data: bytes) -> bytes:
    try:
        from cryptography.hazmat.backends import default_backend
        from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

        dec = Cipher(
            algorithms.AES(key), modes.CBC(iv), backend=default_backend()
        ).decryptor()
        return dec.update(data) + dec.finalize()
    except ImportError:
        pass
    # Last resort: OpenSSL CLI (present on many a-Shell builds).
    import subprocess
    import tempfile

    with tempfile.TemporaryDirectory() as td:
        kpath = Path(td) / "k"
        ipath = Path(td) / "i"
        dpath = Path(td) / "d"
        kpath.write_bytes(key)
        ipath.write_bytes(iv)
        dpath.write_bytes(data)
        r = subprocess.run(
            [
                "openssl",
                "enc",
                "-aes-256-cbc",
                "-d",
                "-K",
                key.hex(),
                "-iv",
                iv.hex(),
                "-in",
                str(dpath),
                "-nopad",
            ],
            capture_output=True,
            check=False,
        )
        if r.returncode != 0:
            raise AuthError("AES decrypt failed (need cryptography or openssl)")
        return r.stdout


def _pkcs7_unpad(data: bytes) -> bytes:
    if not data:
        raise ValueError("empty")
    n = data[-1]
    if n < 1 or n > 16 or data[-n:] != bytes([n]) * n:
        raise ValueError("bad pkcs7")
    return data[:-n]


def _bare_plist(data: bytes) -> dict[str, Any] | None:
    try:
        text = data.decode("utf-8").strip()
        if text.startswith("<dict"):
            data = ("<plist version=\"1.0\">%s</plist>" % text).encode()
    except UnicodeDecodeError:
        pass
    try:
        d = plistlib.loads(data)
    except Exception:
        # Some Apple answers omit the XML header.
        try:
            d = plistlib.loads(
                b"<?xml version='1.0' encoding='UTF-8'?>"
                b"<!DOCTYPE plist PUBLIC '-//Apple//DTD PLIST 1.0//EN' "
                b"'http://www.apple.com/DTDs/PropertyList-1.0.dtd'>"
                + data
            )
        except Exception:
            return None
    return d if isinstance(d, dict) else None


# ---------------------------------------------------------------------------
# Anisette (Mac-ADI v3)
# ---------------------------------------------------------------------------


def _state_dir() -> Path:
    d = config.delvek_dir() / "storeauth"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _android_adi(client_info: str) -> bool:
    c = client_info.strip()
    return any(c.startswith(s) for s in STOCK_ANDROID_CLIENTS) or "<Android;" in c


def _mac_version(client_info: str) -> tuple[int, int] | None:
    for marker in ("<macOS;", "<Mac OS X;"):
        if marker in client_info:
            rest = client_info.split(marker, 1)[1]
            text = rest.replace(">", ";").split(";")[0].strip().split(".")
            try:
                return int(text[0]), int(text[1]) if len(text) > 1 and text[1].isdigit() else 0
            except ValueError:
                return None
    return None


def _claim_info(claim: str, advertised: dict[str, str]) -> dict[str, str]:
    if claim == CLAIM_ADVERTISED:
        ua = advertised["user_agent"].strip()
        return {
            "client_info": advertised["client_info"].strip(),
            "user_agent": ua or AKD_USER_AGENT,
        }
    return {
        "client_info": CURRENT_MAC_CLIENT_INFO,
        "user_agent": CURRENT_MAC_USER_AGENT,
    }


def _advertised(server: str, *, timeout: float = 12.0) -> dict[str, str]:
    try:
        status, _, raw = _http_request(
            "GET", server.rstrip("/") + "/v3/client_info", timeout=timeout
        )
    except _HttpError as e:
        raise AuthError(f"{server}: {e}") from e
    if status >= 400:
        raise AuthError(f"{server}: HTTP {status}")
    try:
        info = json.loads(raw.decode("utf-8"))
    except (ValueError, UnicodeDecodeError) as e:
        raise AuthError(f"{server}: bad client_info") from e
    if not isinstance(info, dict) or not isinstance(info.get("client_info"), str):
        raise AuthError(f"{server}: bad client_info")
    out = {
        "client_info": info["client_info"],
        "user_agent": str(info.get("user_agent") or ""),
    }
    if _android_adi(out["client_info"]) or not out["client_info"].strip():
        raise AuthError(f"{server} runs Apple's Android ADI library (-80046)")
    return out


@dataclass
class _AnisetteHeaders:
    machine_id: str
    otp: str
    routing_info: str
    device_id: str

    def pairs(self) -> dict[str, str]:
        return {
            "X-Mme-Device-Id": self.device_id,
            "X-Apple-I-MD": self.otp,
            "X-Apple-I-MD-M": self.machine_id,
        }

    def cpd(self) -> dict[str, Any]:
        d: dict[str, Any] = {
            "bootstrap": True,
            "icscrec": True,
            "pbe": False,
            "prkgen": True,
            "svct": "iCloud",
            "loc": "en_US",
        }
        d.update(self.pairs())
        return d


class _Anisette:
    def __init__(self, server: str, info: dict[str, str]):
        self.server = server.rstrip("/")
        self.info = info
        self.keychain_id = os.urandom(16)
        self.adi_pb: bytes | None = None
        path = self._state_path()
        try:
            with path.open("rb") as f:
                d = plistlib.load(f)
            kid = d.get("keychain_identifier")
            adi = d.get("adi_pb")
            if isinstance(kid, bytes) and len(kid) == 16 and isinstance(adi, bytes) and adi:
                self.keychain_id, self.adi_pb = kid, adi
        except Exception:
            pass

    @classmethod
    def for_claim(cls, server: str, adv: dict[str, str], claim: str) -> _Anisette | None:
        if claim == CLAIM_CURRENT and _mac_version(adv["client_info"]) is None:
            return None
        return cls(server, _claim_info(claim, adv))

    def _state_path(self) -> Path:
        host = self.server.removeprefix("https://").replace("/", "_").replace(":", "_")
        kind = hashlib.sha256(self.info["client_info"].encode()).hexdigest()[:8]
        return _state_dir() / f"anisette-{host}-{kind}.plist"

    def device_id(self) -> str:
        return str(uuid.UUID(bytes=self.keychain_id))

    def local_user(self) -> str:
        return hashlib.sha256(self.keychain_id).hexdigest()

    def forget(self) -> None:
        self.keychain_id, self.adi_pb = os.urandom(16), None
        try:
            self._state_path().unlink()
        except OSError:
            pass

    def _save(self) -> None:
        d: dict[str, Any] = {"keychain_identifier": self.keychain_id}
        if self.adi_pb:
            d["adi_pb"] = self.adi_pb
        try:
            path = self._state_path()
            path.write_bytes(plistlib.dumps(d, fmt=plistlib.FMT_XML))
            os.chmod(path, 0o600)
        except OSError:
            pass

    def headers(self, gs: _GrandSlam, sim: str | None = None) -> _AnisetteHeaders:
        for _ in range(3):
            if self.adi_pb is None:
                self._provision(gs)
            body: dict[str, Any] = {
                "identifier": base64.b64encode(self.keychain_id).decode(),
                "adi_pb": base64.b64encode(self.adi_pb or b"").decode(),
            }
            if sim is not None:
                body.update(
                    {
                        "sim": sim,
                        "device_id": self.device_id(),
                        "md_lu": self.local_user(),
                    }
                )
            reply = self._get_headers(body)
            if reply.get("result") == "Headers":
                return _AnisetteHeaders(
                    str(reply.get("X-Apple-I-MD-M") or ""),
                    str(reply.get("X-Apple-I-MD") or ""),
                    str(reply.get("X-Apple-I-MD-RINFO") or "17106176"),
                    self.device_id(),
                )
            message = str(reply.get("message") or json.dumps(reply))
            if "-45061" in message:
                self.forget()
                continue
            raise AuthError(f"anisette refused: {message}")
        raise AuthError("anisette provisioning kept failing")

    def _get_headers(self, body: dict[str, Any]) -> dict[str, Any]:
        for asked in range(1, 4):
            status, _, raw = _http_request(
                "POST",
                self.server + "/v3/get_headers",
                headers={"Content-Type": "application/json", "Accept": "application/json"},
                body=json.dumps(body).encode(),
                timeout=20,
            )
            if status >= 500 and asked < 3:
                time.sleep(1)
                continue
            if status >= 400:
                raise AuthError(f"{self.server}: HTTP {status}")
            try:
                reply = json.loads(raw.decode("utf-8") or "null")
            except ValueError as e:
                raise AuthError(f"{self.server}: bad JSON") from e
            return reply if isinstance(reply, dict) else {}
        raise AuthError(f"{self.server}: no answer")

    def _provision(self, gs: _GrandSlam) -> None:
        start, finish = gs.url("midStartProvisioning"), gs.url("midFinishProvisioning")
        ws_url = "ws" + self.server[len("http") :] + "/v3/provisioning_session"
        ws = _websocket(ws_url, timeout=30)
        extra = {
            "X-Apple-I-MD-LU": self.local_user(),
            "X-Mme-Device-Id": self.device_id(),
        }
        try:
            while True:
                text = ws.next_text(30)
                if text is None:
                    raise AuthError("anisette provisioning socket closed")
                m = json.loads(text)
                result = m.get("result")
                if result == "GiveIdentifier":
                    reply = {"identifier": base64.b64encode(self.keychain_id).decode()}
                elif result == "GiveStartProvisioningData":
                    r = gs.plist_post(start, {"Header": {}, "Request": {}}, extra)
                    reply = {"spim": str(r.get("spim") or "")}
                elif result == "GiveEndProvisioningData":
                    r = gs.plist_post(
                        finish,
                        {"Header": {}, "Request": {"cpim": str(m.get("cpim") or "")}},
                        extra,
                    )
                    reply = {"ptm": str(r.get("ptm") or ""), "tk": str(r.get("tk") or "")}
                elif result == "ProvisioningSuccess":
                    self.adi_pb = base64.b64decode(m.get("adi_pb") or "")
                    self._save()
                    return
                else:
                    raise AuthError(
                        f"anisette provisioning failed: {result} {m.get('message') or ''}"
                    )
                ws.send_text(json.dumps(reply))
        finally:
            ws.close()


# ---------------------------------------------------------------------------
# GrandSlam client
# ---------------------------------------------------------------------------


class _GrandSlam:
    def __init__(self, server: str, adv: dict[str, str], claim: str):
        a = _Anisette.for_claim(server, adv, claim)
        if a is None:
            raise AuthError(f"{server} cannot sign in as {claim}")
        self.anisette = a
        self.info = a.info
        self._lock = threading.Lock()
        self.bag = self._load_bag()

    def _base_headers(self, as_json: bool) -> dict[str, str]:
        kind = "application/json" if as_json else "text/x-xml-plist"
        return {
            "Content-Type": kind,
            "Accept": kind,
            "X-Mme-Client-Info": self.info["client_info"],
            "User-Agent": self.info["user_agent"],
            "X-Xcode-Version": "14.2 (14C18)",
            "X-Apple-App-Info": "com.apple.gs.xcode.auth",
        }

    def _load_bag(self) -> dict[str, str]:
        status, _, raw = _http_request(
            "GET", URL_BAG, headers=self._base_headers(False), timeout=60
        )
        if status >= 400:
            raise AuthError(f"gsa.apple.com URL bag HTTP {status}")
        bag = _bare_plist(raw) or {}
        urls = bag.get("urls")
        if not isinstance(urls, dict):
            raise AuthError("URL bag without urls")
        return {str(k): str(v) for k, v in urls.items() if isinstance(v, str)}

    def url(self, key: str) -> str:
        v = self.bag.get(key)
        if not v:
            # Fallbacks when bag is sparse.
            fallbacks = {
                "gsService": GSA_SERVICE,
                "trustedDeviceSecondaryAuth": TRUSTED_DEVICE,
                "validateCode": VALIDATE,
            }
            v = fallbacks.get(key)
        if not v:
            raise AuthError(f"Apple's URL bag has no {key}")
        return v

    def plist_post(
        self,
        url: str,
        body: dict[str, Any],
        extra: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        headers = self._base_headers(False)
        if extra:
            headers.update(extra)
        data = plistlib.dumps(body, fmt=plistlib.FMT_XML)
        last_status = 0
        text = b""
        for delay in (2, 5, None):
            status, _, text = _http_request(
                "POST", url, headers=headers, body=data, timeout=60
            )
            last_status = status
            if status == 429 and delay is not None:
                time.sleep(delay)
                continue
            break
        if last_status == 503:
            raise AuthError("HTTP 503")
        if last_status >= 400:
            d = _bare_plist(text)
            if d and isinstance(d.get("Response"), dict) and "Status" in d["Response"]:
                return d["Response"]  # type: ignore[return-value]
            raise AuthError(
                f"HTTP {last_status} from Apple: "
                f"{text[:200].decode('utf-8', 'replace')}"
            )
        d = _bare_plist(text)
        if d is None:
            raise AuthError("Apple answered with a non-plist body")
        return d["Response"] if isinstance(d.get("Response"), dict) else d

    def anisette_headers(self, sim: str | None = None) -> _AnisetteHeaders:
        with self._lock:
            return self.anisette.headers(self, sim)


def _check_status(response: dict[str, Any]) -> None:
    status = response.get("Status") if isinstance(response.get("Status"), dict) else {}
    code = status.get("ec", 0) if isinstance(status, dict) else 0
    if not isinstance(code, int):
        code = 0
    if code == 0:
        return
    what = f"{code} {status.get('em') or ''}".strip()
    if code in (-20101, -20970, -22406):
        raise AuthError(f"Apple rejected the email or password ({what})")
    if code in (-80045, -80046, -23782, -22410):
        raise AuthError(f"Apple refused the sign-in identity ({what})")
    if code == -20209:
        raise AuthError(f"Apple locked this Apple Account ({what})")
    raise AuthError(f"Apple error {what}")


def _request_body(request: dict[str, Any]) -> dict[str, Any]:
    return {"Header": {"Version": "1.0.1"}, "Request": request}


def _resync_sim(response: dict[str, Any]) -> str | None:
    status = response.get("Status")
    if not isinstance(status, dict) or status.get("hsc") != 434:
        return None
    v = status.get("X-Apple-I-MD-DATA")
    if isinstance(v, str):
        return v
    if isinstance(v, bytes):
        return base64.b64encode(v).decode()
    return None


def _encrypt_password(password: str, salt: bytes, iterations: int, protocol: str) -> bytes:
    digest = hashlib.sha256(password.encode("utf-8")).digest()
    pin = digest.hex().encode() if protocol == "s2k_fo" else digest
    return hashlib.pbkdf2_hmac("sha256", pin, salt, iterations, dklen=32)


def _session_hmac(key: bytes, label: str) -> bytes:
    return hmac.new(key, label.encode(), hashlib.sha256).digest()


def _decrypt_spd(usr: Any, sealed: bytes) -> dict[str, Any]:
    # pysrp keys on H(S); some Apple answers open with S itself.
    candidates: list[bytes] = []
    k = getattr(usr, "K", None)
    s_int = getattr(usr, "S", None)
    if isinstance(k, bytes):
        candidates.append(k)
    if isinstance(s_int, int):
        s_bytes = srp.long_to_bytes(s_int)
        candidates.append(s_bytes)
        candidates.append(hashlib.sha256(s_bytes).digest())
    last_err: Exception | None = None
    for base in candidates:
        try:
            key = _session_hmac(base, "extra data key:")
            iv = _session_hmac(base, "extra data iv:")[:16]
            plain = _pkcs7_unpad(_aes_cbc_decrypt(key, iv, sealed))
            spd = _bare_plist(plain)
            if spd is not None:
                return spd
        except Exception as e:
            last_err = e
            continue
    raise AuthError(f"cannot decrypt Apple's session data ({last_err})")


def _srp_login(
    gs: _GrandSlam, email: str, password: str
) -> tuple[str, dict[str, Any], bool]:
    """Returns (stage, spd, code_already_sent).

    stage is ``logged_in``, ``devices``, or ``phone``.
    """
    url = gs.url("gsService")
    ani = gs.anisette_headers()
    usr = srp.User(email, b"", hash_alg=srp.SHA256, ng_type=srp.NG_2048)
    _, a_pub = usr.start_authentication()

    def init(h: _AnisetteHeaders) -> dict[str, Any]:
        return _request_body(
            {
                "A2k": a_pub,
                "cpd": h.cpd(),
                "o": "init",
                "ps": ["s2k", "s2k_fo"],
                "u": email,
            }
        )

    r1 = gs.plist_post(url, init(ani))
    sim = _resync_sim(r1)
    if sim is not None:
        ani = gs.anisette_headers(sim)
        r1 = gs.plist_post(url, init(ani))
    _check_status(r1)

    salt, b_pub = r1.get("s"), r1.get("B")
    if not isinstance(salt, bytes) or not isinstance(b_pub, bytes):
        raise AuthError("Apple's SRP init lacked s/B")
    iterations = r1.get("i")
    c = r1.get("c")
    if not isinstance(iterations, int) or not isinstance(c, str):
        raise AuthError("Apple's SRP init lacked i/c")
    protocol = r1.get("sp") if isinstance(r1.get("sp"), str) else "s2k"
    if protocol not in ("s2k", "s2k_fo"):
        raise AuthError(f"unsupported SRP protocol {protocol}")

    usr.p = _encrypt_password(password, salt, iterations, protocol)
    m1 = usr.process_challenge(salt, b_pub)
    if m1 is None:
        raise AuthError("SRP challenge failed")

    r2 = gs.plist_post(
        url,
        _request_body(
            {
                "M1": m1,
                "c": c,
                "cpd": ani.cpd(),
                "o": "complete",
                "u": email,
            }
        ),
    )
    _check_status(r2)
    m2 = r2.get("M2")
    if not isinstance(m2, bytes):
        raise AuthError("Apple's SRP complete lacked M2")
    usr.verify_session(m2)
    if not usr.authenticated():
        raise AuthError("Apple's server proof did not verify")

    sealed = r2.get("spd")
    if not isinstance(sealed, bytes):
        raise AuthError("Apple's SRP complete lacked spd")
    spd = _decrypt_spd(usr, sealed)

    status = r2.get("Status") if isinstance(r2.get("Status"), dict) else {}
    au = status.get("au") if isinstance(status, dict) else None
    if au == "trustedDeviceSecondaryAuth":
        return "devices", spd, False
    if au == "secondaryAuth":
        return "phone", spd, False
    if au == "repair":
        return "logged_in", spd, False
    if isinstance(status, dict) and status.get("hsc") == 409:
        return "devices", spd, True
    return "logged_in", spd, False


def _second_factor_headers(
    gs: _GrandSlam, spd: dict[str, Any], *, as_json: bool
) -> dict[str, str]:
    ani = gs.anisette_headers()
    h = gs._base_headers(as_json)
    h.update(ani.pairs())
    adsid = spd.get("adsid") if isinstance(spd.get("adsid"), str) else ""
    token = spd.get("GsIdmsToken") if isinstance(spd.get("GsIdmsToken"), str) else ""
    h["X-Apple-Identity-Token"] = base64.b64encode(f"{adsid}:{token}".encode()).decode()
    h["X-Apple-I-MD-RINFO"] = ani.routing_info
    return h


def _account_phones(gs: _GrandSlam, spd: dict[str, Any]) -> list[tuple[int, str, bool]]:
    status, _, raw = _http_request(
        "GET",
        AUTH_ROOT,
        headers=_second_factor_headers(gs, spd, as_json=True),
        timeout=30,
    )
    del status
    try:
        reply = json.loads(raw.decode("utf-8") or "null")
    except ValueError:
        reply = {}
    numbers: list[tuple[int, str, bool]] = []
    listed = reply.get("trustedPhoneNumbers") if isinstance(reply, dict) else None
    for n in listed if isinstance(listed, list) else []:
        if isinstance(n, dict) and isinstance(n.get("id"), int) and n["id"] >= 0:
            shown = (
                n.get("numberWithDialCode")
                if isinstance(n.get("numberWithDialCode"), str)
                else "your trusted number"
            )
            numbers.append((n["id"], shown, n.get("pushMode") == "voice"))
    return numbers


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------


def dependency_info() -> dict[str, Any]:
    """Describe GrandSlam auth as a boot dependency (mirrors fairplay.dependency_info)."""
    return {
        "name": "storeauth-grandslam",
        "engine": "GrandSlam SRP-6a + Mac-ADI anisette",
        "passwordDestination": "Apple only (SRP proof)",
        "anisetteMirrors": list(anisette_server_list()),
        "flows": ["begin_login", "request_code", "submit_code", "anisette_pairs"],
        "note": (
            "Signs in through Mac-ADI anisette mirrors + GrandSlam SRP. "
            "2FA is requested only when Apple asks for it."
        ),
    }


def _probe_anisette_servers(
    servers: tuple[str, ...],
    *,
    progress: Callable[[str], None] | None = None,
    workers: int = 10,
    timeout: float = 5.0,
) -> list[tuple[str, dict[str, str]]]:
    """Parallel ``/v3/client_info`` probes. Mac-ADI answers sorted first."""
    if progress:
        progress(f"anisette probing {len(servers)} mirrors…")

    def _one(server: str) -> tuple[str, dict[str, str] | Exception]:
        try:
            return server, _advertised(server, timeout=timeout)
        except Exception as e:  # noqa: BLE001 — collect skip reasons
            return server, e

    mac: list[tuple[str, dict[str, str]]] = []
    other: list[tuple[str, dict[str, str]]] = []
    skips = 0
    with ThreadPoolExecutor(max_workers=max(2, min(workers, len(servers) or 1))) as pool:
        futs = [pool.submit(_one, s) for s in servers]
        for fut in as_completed(futs):
            server, result = fut.result()
            label = _anisette_label(server)
            if isinstance(result, Exception):
                skips += 1
                if progress and skips <= 6:
                    progress(f"  skip {label} ({result})")
                continue
            if _android_adi(result.get("client_info") or ""):
                other.append((server, result))
            else:
                mac.append((server, result))
                if progress:
                    progress(f"  live {label} (Mac-ADI)")
    if progress:
        progress(
            f"anisette alive {len(mac) + len(other)}/{len(servers)} "
            f"(Mac {len(mac)}, other {len(other)})"
        )
    return mac + other


_last_anisette_server: str | None = None
_last_anisette_claim: str | None = None


def _claim_order(server: str, adv: dict[str, str]) -> list[str]:
    """Prefer a claim that already has adi_pb on disk (same-ADI OTP refresh)."""
    claims = [CLAIM_CURRENT, CLAIM_ADVERTISED]
    if _last_anisette_claim in claims:
        claims = [_last_anisette_claim] + [c for c in claims if c != _last_anisette_claim]

    def _has_state(claim: str) -> bool:
        try:
            inst = _Anisette.for_claim(server, adv, claim)
        except Exception:
            return False
        return inst is not None and bool(inst.adi_pb)

    return sorted(claims, key=lambda c: 0 if _has_state(c) else 1)


def _headers_from_server(
    server: str, adv: dict[str, str]
) -> dict[str, str]:
    global _last_anisette_server, _last_anisette_claim
    last: Exception = AuthError("anisette identity refused")
    for claim in _claim_order(server, adv):
        try:
            gs = _GrandSlam(server, adv, claim)
        except (AuthError, _HttpError) as e:
            last = e if isinstance(e, AuthError) else AuthError(str(e))
            continue
        try:
            headers = gs.anisette_headers()
            out = headers.pairs()
            if headers.routing_info:
                out["X-Apple-I-MD-RINFO"] = headers.routing_info
            _last_anisette_server = server
            _last_anisette_claim = claim
            return out
        except AuthError as e:
            last = e
            if "refused the sign-in identity" in str(e) or "-45061" in str(e):
                gs.anisette.forget()
            continue
        except _HttpError as e:
            last = AuthError(str(e))
            continue
    raise last if isinstance(last, AuthError) else AuthError(str(last))


def _anisette_label(server: str) -> str:
    """Human label — keep ``/anisette`` so logs show our VPS gateway."""
    u = (server or "").removeprefix("https://").removeprefix("http://").rstrip("/")
    return u or server


def anisette_pairs(
    *,
    progress: Callable[[str], None] | None = None,
) -> dict[str, str]:
    """Fresh Mac-ADI anisette headers for iTunes Store (native/fast + downloads).

    Tries the DELvEK VPS gateway first (``https://delvek.bot/anisette``), then
    falls back to parallel public-mirror probes.
    """
    try:
        from . import fairplay as _fp

        _fp.ensure_anisette(progress=progress)
    except Exception:
        pass

    servers = anisette_server_list()
    last: Exception = AuthError("no anisette server answered")

    # --- Prefer our VPS gateway before any public mirror ---
    gateways: list[str] = []
    for g in (*DELVEK_ANISETTE_GATEWAYS, *_local_anisette_dep_servers()):
        norm = _normalize_anisette_url(g)
        if norm and norm not in gateways:
            gateways.append(norm)
    for server in gateways:
        label = _anisette_label(server)
        if progress:
            progress(f"anisette {label}…")
        try:
            # Cellular → VPS gateway often needs >8s for client_info + provision.
            adv = _advertised(server, timeout=20.0)
            if _android_adi(adv.get("client_info") or ""):
                if progress:
                    progress(f"  skip {label} (Android-ADI)")
                continue
            if progress:
                progress(f"anisette mint {label}…")
            return _headers_from_server(server, adv)
        except (AuthError, _HttpError, TimeoutError, OSError) as e:
            last = e if isinstance(e, AuthError) else AuthError(f"{label}: {e}")
            if progress:
                progress(f"  skip {label} ({e})")
            continue

    # --- Public mirrors (skip gateways already tried) ---
    rest = tuple(s for s in servers if s not in gateways)
    alive = _probe_anisette_servers(rest, progress=progress) if rest else []
    if not alive:
        for server in rest[:12]:
            label = _anisette_label(server)
            if progress:
                progress(f"anisette retry {label}…")
            try:
                adv = _advertised(server, timeout=10.0)
            except (AuthError, _HttpError) as e:
                last = e if isinstance(e, AuthError) else AuthError(f"{label}: {e}")
                continue
            alive.append((server, adv))
            break
    for server, adv in alive:
        label = _anisette_label(server)
        if progress:
            progress(f"anisette mint {label}…")
        try:
            return _headers_from_server(server, adv)
        except AuthError as e:
            last = e
            if progress:
                progress(f"  skip mint {label} ({e})")
            continue
    raise AuthError(str(last))


def anisette_refresh_otp(
    *,
    progress: Callable[[str], None] | None = None,
    expect_mdm: str = "",
) -> dict[str, str]:
    """Rotate only the short-lived OTP for the persisted ADI identity.

    Prefers the server/claim that last succeeded so Store login can keep the
    same ``X-Apple-I-MD-M`` across attempt=1 → 2 (ipatool). Falls back to
    gateway mint when nothing is pinned yet.
    """
    expect = (expect_mdm or "").strip()
    servers: list[str] = []
    if _last_anisette_server:
        servers.append(_last_anisette_server)
    for g in (*DELVEK_ANISETTE_GATEWAYS, *_local_anisette_dep_servers()):
        norm = _normalize_anisette_url(g)
        if norm and norm not in servers:
            servers.append(norm)
    last: Exception = AuthError("anisette OTP refresh failed")
    for server in servers:
        label = _anisette_label(server)
        if progress:
            progress(f"anisette OTP refresh {label}…")
        try:
            adv = _advertised(server, timeout=20.0)
            if _android_adi(adv.get("client_info") or ""):
                continue
            fresh = _headers_from_server(server, adv)
        except (AuthError, _HttpError, TimeoutError, OSError) as e:
            last = e if isinstance(e, AuthError) else AuthError(f"{label}: {e}")
            if progress:
                progress(f"  skip {label} ({e})")
            continue
        new_mdm = (fresh.get("X-Apple-I-MD-M") or fresh.get("X-Apple-AMD-M") or "").strip()
        if expect and new_mdm and new_mdm != expect:
            if progress:
                progress(f"  skip {label} (ADI identity changed)")
            continue
        return fresh
    if expect:
        raise AuthError("could not refresh OTP for the same ADI identity")
    raise last if isinstance(last, AuthError) else AuthError(str(last))


@dataclass
class LoginSession:
    """In-flight GrandSlam login. Password is not retained after begin_login."""

    email: str
    needs_2fa: bool
    channel: str = ""  # "devices" | "phone" | ""
    message: str = ""
    _gs: _GrandSlam | None = field(default=None, repr=False)
    _spd: dict[str, Any] = field(default_factory=dict, repr=False)
    _phone_id: int = 1
    _code_sent: bool = False
    _complete: bool = False


def begin_login(email: str, password: str) -> LoginSession:
    """SRP sign-in. Password is only used for the Apple SRP proof."""
    email = (email or "").strip().lower()
    if not email or "@" not in email:
        raise AuthError("Apple ID email looks empty")
    if not password:
        raise AuthError("Apple ID password required")

    last: Exception = AuthError("no anisette server answered")
    alive = _probe_anisette_servers(anisette_server_list())
    if not alive:
        # Last ditch: serial advertise on the preferred head.
        for server in anisette_server_list()[:8]:
            try:
                alive.append((server, _advertised(server, timeout=10.0)))
                break
            except (AuthError, _HttpError) as e:
                last = e if isinstance(e, AuthError) else AuthError(str(e))
    for server, adv in alive:
        claims = [CLAIM_CURRENT, CLAIM_ADVERTISED]
        for claim in claims:
            try:
                gs = _GrandSlam(server, adv, claim)
            except (AuthError, _HttpError) as e:
                last = e if isinstance(e, AuthError) else AuthError(str(e))
                continue
            try:
                stage, spd, already = _srp_login(gs, email, password)
            except AuthError as e:
                msg = str(e)
                # Wrong password / lock: stop (more tries risk a lockout).
                if "rejected the email or password" in msg or "locked" in msg:
                    raise
                # Identity / 503: try next claim or server.
                last = e
                if "refused the sign-in identity" in msg:
                    gs.anisette.forget()
                continue
            except _HttpError as e:
                last = AuthError(str(e))
                continue

            if stage == "logged_in":
                return LoginSession(
                    email=email,
                    needs_2fa=False,
                    message="Signed in",
                    _gs=gs,
                    _spd=spd,
                    _complete=True,
                )

            phones = _account_phones(gs, spd) if stage == "phone" else []
            phone_id = phones[0][0] if phones else 1
            channel = "phone" if stage == "phone" else "devices"
            if channel == "devices":
                msg = "Apple will send a code to your trusted devices"
            else:
                label = phones[0][1] if phones else "your trusted number"
                msg = f"Apple will text a code to {label}"
            return LoginSession(
                email=email,
                needs_2fa=True,
                channel=channel,
                message=msg,
                _gs=gs,
                _spd=spd,
                _phone_id=phone_id,
                _code_sent=already,
            )
    raise AuthError(str(last))


def request_code(session: LoginSession) -> None:
    """Ask Apple to push / text the 2FA code (trusted device or SMS)."""
    if not session.needs_2fa:
        return
    gs = session._gs
    spd = session._spd
    if gs is None or not spd:
        raise AuthError("login session is incomplete")
    if session._code_sent:
        return
    headers = _second_factor_headers(gs, spd, as_json=(session.channel == "phone"))
    if session.channel == "phone":
        body = json.dumps(
            {"phoneNumber": {"id": session._phone_id}, "mode": "sms"}
        ).encode()
        status, _, raw = _http_request(
            "PUT",
            "https://gsa.apple.com/auth/verify/phone",
            headers=headers,
            body=body,
            timeout=30,
        )
        # -22979/-22981: a code was sent recently and still holds.
        if status >= 400 and status != 412:
            try:
                reply = json.loads(raw.decode("utf-8") or "null")
            except ValueError:
                reply = {}
            errors = reply.get("serviceErrors") if isinstance(reply, dict) else None
            code = ""
            if isinstance(errors, list) and errors and isinstance(errors[0], dict):
                code = str(errors[0].get("code") or "")
            if code not in ("-22979", "-22981"):
                raise AuthError(f"Apple would not text a code (HTTP {status})")
    else:
        url = gs.url("trustedDeviceSecondaryAuth")
        status, _, _ = _http_request("GET", url, headers=headers, timeout=30)
        # A bare 403 can still mean Apple pushed a code.
        if status >= 500:
            raise AuthError(f"Apple would not send a device code (HTTP {status})")
    session._code_sent = True


def submit_code(session: LoginSession, code: str) -> None:
    """Submit the 6-digit code Apple sent."""
    digits = "".join(ch for ch in (code or "") if ch.isascii() and ch.isdigit())
    if len(digits) != 6:
        raise AuthError("The code has 6 digits")
    gs = session._gs
    spd = session._spd
    if gs is None or not spd:
        raise AuthError("login session is incomplete")

    if session.channel == "phone":
        headers = _second_factor_headers(gs, spd, as_json=True)
        body = json.dumps(
            {
                "securityCode": {"code": digits},
                "phoneNumber": {"id": session._phone_id},
                "mode": "sms",
            }
        ).encode()
        status, _, raw = _http_request(
            "POST",
            "https://gsa.apple.com/auth/verify/phone/securitycode",
            headers=headers,
            body=body,
            timeout=30,
        )
        if status >= 400:
            try:
                reply = json.loads(raw.decode("utf-8") or "null")
            except ValueError:
                reply = {}
            errors = reply.get("serviceErrors") if isinstance(reply, dict) else None
            err_code = ""
            if isinstance(errors, list) and errors and isinstance(errors[0], dict):
                err_code = str(errors[0].get("code") or "")
            if err_code == "-21669" or status in (400, 401, 403):
                raise AuthError("That code was wrong")
            raise AuthError(f"Apple refused the code (HTTP {status})")
    else:
        headers = _second_factor_headers(gs, spd, as_json=False)
        headers["security-code"] = digits
        status, _, raw = _http_request(
            "GET", gs.url("validateCode"), headers=headers, timeout=30
        )
        reply = _bare_plist(raw) or {}
        # validate sometimes wraps Status at the top level.
        try:
            _check_status(reply if "Status" in reply else {"Status": reply})
        except AuthError as e:
            if "-21669" in str(e):
                raise AuthError("That code was wrong") from e
            if status >= 400:
                raise AuthError("That code was wrong") from e
            raise
    session._complete = True
    session.needs_2fa = False


def _jsonable(value: Any) -> Any | None:
    """Convert spd values into JSON-safe forms (skip password-like keys upstream)."""
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if isinstance(value, bytes):
        return base64.b64encode(value).decode("ascii")
    if isinstance(value, list):
        out: list[Any] = []
        for item in value:
            converted = _jsonable(item)
            if converted is None and item is not None:
                return None
            out.append(converted)
        return out
    if isinstance(value, dict):
        nested: dict[str, Any] = {}
        for k, v in value.items():
            if str(k).lower() in ("password", "passwd", "pass", "code"):
                continue
            converted = _jsonable(v)
            if converted is None and v is not None:
                continue
            nested[str(k)] = converted
        return nested
    return None


def session_snapshot(session: LoginSession) -> dict[str, Any]:
    """GrandSlam session dict for account.json — adsid/GsIdmsToken etc, no password."""
    spd = session._spd if isinstance(session._spd, dict) else {}
    snap: dict[str, Any] = {
        "email": session.email,
        "complete": bool(session._complete) or not session.needs_2fa,
        "channel": session.channel or "",
    }
    # Prefer the identity tokens FairPlay / Store pulls need.
    for key in ("adsid", "GsIdmsToken", "acname", "fn", "ln", "primaryEmailAddress"):
        if key not in spd:
            continue
        converted = _jsonable(spd.get(key))
        if converted is not None and converted != "":
            snap[key] = converted
    # Carry other JSON-safe spd fields (cookies, tokens) without secrets.
    for key, value in spd.items():
        if key in snap:
            continue
        if str(key).lower() in ("password", "passwd", "pass", "code", "2fa"):
            continue
        converted = _jsonable(value)
        if converted is None and value is not None:
            continue
        if converted == "" or converted == {} or converted == []:
            continue
        snap[key] = converted
    return snap
