"""SAP-signed App Store login/download via the official ``ipatool`` CLI.

Apple rejects unsigned Configurator authenticate with an empty HTTP 403.
``ipatool`` (v2.4+) signs login with ``X-Apple-ActionSignature``. The Telegram
store bot prefers this path on a VPS when the binary is available.

Per-chat isolation uses ``XDG_STATE_HOME`` under the bot data dir. SAP/unicorn
caches stay under a shared ``HOME`` so the ~50 MB first-run download is reused.
"""

from __future__ import annotations

import base64
import json
import os
import platform
import re
import shutil
import subprocess
import time
from pathlib import Path
from typing import Callable

from .storefetch import StoreFetchError, StoreSession

ProgressFn = Callable[[str], None]
OtpPromptFn = Callable[[], str]

IPATOOL_SESSION_TOKEN = "ipatool-session"
_DEFAULT_KEYCHAIN = "delvek-store-bot-ipatool"
_RELEASE = "2.8.1"
_ASSET = {
    ("Linux", "x86_64"): f"ipatool-{_RELEASE}-linux-amd64",
    ("Linux", "aarch64"): f"ipatool-{_RELEASE}-linux-arm64",
    ("Linux", "arm64"): f"ipatool-{_RELEASE}-linux-arm64",
}


def ipatool_bin() -> str | None:
    """Resolve ``ipatool``: ``STORE_BOT_IPATOOL`` / ``IPATOOL``, then PATH."""
    for key in ("STORE_BOT_IPATOOL", "IPATOOL"):
        raw = (os.environ.get(key) or "").strip()
        if raw and Path(raw).is_file() and os.access(raw, os.X_OK):
            return raw
    found = shutil.which("ipatool")
    return found


def available() -> bool:
    return ipatool_bin() is not None


def keychain_passphrase(root: Path) -> str:
    """Stable file-backend passphrase for headless Linux (not the Apple ID)."""
    env = (os.environ.get("STORE_BOT_KEYCHAIN_PASS") or "").strip()
    if env:
        return env
    path = root / "ipatool-keychain.pass"
    if path.is_file():
        text = path.read_text(encoding="utf-8").strip()
        if text:
            return text
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(_DEFAULT_KEYCHAIN + "\n", encoding="utf-8")
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return _DEFAULT_KEYCHAIN


def shared_home(root: Path) -> Path:
    home = root / "ipatool-home"
    home.mkdir(parents=True, exist_ok=True)
    (home / ".cache").mkdir(parents=True, exist_ok=True)
    return home


def chat_state_home(root: Path, chat_id: int) -> Path:
    state = root / "ipatool-state" / str(int(chat_id))
    state.mkdir(parents=True, exist_ok=True)
    return state


def account_state_home(root: Path, account_id: str) -> Path:
    """Shared operator-account keychain (not per Telegram chat)."""
    slug = re.sub(r"[^a-zA-Z0-9._-]+", "-", (account_id or "").strip()) or "account"
    state = root / "ipatool-state" / f"account-{slug}"
    state.mkdir(parents=True, exist_ok=True)
    return state


def state_home(
    root: Path,
    *,
    chat_id: int | None = None,
    account_id: str | None = None,
) -> Path:
    if account_id:
        return account_state_home(root, account_id)
    if chat_id is None:
        raise StoreFetchError("ipatool needs account_id or chat_id for keychain state")
    return chat_state_home(root, chat_id)


def _apply_proxy_env(env: dict[str, str], proxy: str | None) -> None:
    """Route ipatool's Go HTTP client through a sticky egress proxy."""
    url = (proxy or "").strip()
    # Always clear inherited proxy env so accounts without a proxy stay on VPS IP.
    for key in (
        "ALL_PROXY",
        "all_proxy",
        "HTTP_PROXY",
        "http_proxy",
        "HTTPS_PROXY",
        "https_proxy",
        "SOCKS_PROXY",
        "socks_proxy",
    ):
        env.pop(key, None)
    if not url:
        return
    env["ALL_PROXY"] = url
    env["all_proxy"] = url
    # http(s) schemes also set the classic vars; socks uses ALL_PROXY only.
    if url.lower().startswith(("http://", "https://")):
        env["HTTP_PROXY"] = url
        env["HTTPS_PROXY"] = url
        env["http_proxy"] = url
        env["https_proxy"] = url


def _run(
    args: list[str],
    *,
    root: Path,
    chat_id: int | None = None,
    account_id: str | None = None,
    proxy: str | None = None,
    timeout: float = 600,
) -> tuple[int, str]:
    binary = ipatool_bin()
    if not binary:
        raise StoreFetchError(
            "ipatool not found. Install the linux binary and set STORE_BOT_IPATOOL, "
            "or put ipatool on PATH (see Tools/delvek-boot/scripts/install_ipatool.sh)."
        )
    env = os.environ.copy()
    env["HOME"] = str(shared_home(root))
    env["XDG_STATE_HOME"] = str(
        state_home(root, chat_id=chat_id, account_id=account_id)
    )
    env["XDG_CACHE_HOME"] = str(shared_home(root) / ".cache")
    # Avoid leaking a desktop keyring into the bot process.
    env.pop("GNOME_KEYRING_CONTROL", None)
    _apply_proxy_env(env, proxy)
    cmd = [
        binary,
        "--format",
        "json",
        "--non-interactive",
        "--keychain-passphrase",
        keychain_passphrase(root),
        *args,
    ]
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            env=env,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired as e:
        raise StoreFetchError(f"ipatool timed out after {int(timeout)}s") from e
    out = (proc.stdout or "") + ("\n" + proc.stderr if proc.stderr else "")
    return proc.returncode, out


def _json_lines(blob: str) -> list[dict]:
    rows: list[dict] = []
    for line in blob.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(row, dict):
            rows.append(row)
    return rows


def _needs_2fa(blob: str, rows: list[dict]) -> bool:
    if "2FA code is required" in blob or "auth-code" in blob and "2FA" in blob:
        return True
    for row in rows:
        msg = str(row.get("message") or "")
        err = str(row.get("error") or "")
        if "2FA code is required" in msg or "2FA code is required" in err:
            return True
        if "auth code" in msg.lower() or "auth code" in err.lower():
            return True
    return False


def _success_account(rows: list[dict]) -> dict | None:
    for row in reversed(rows):
        if row.get("success") is True and (
            row.get("email") or row.get("name") is not None
        ):
            return row
    return None


def _b64url_decode(data: str) -> bytes:
    pad = "=" * ((4 - len(data) % 4) % 4)
    return base64.urlsafe_b64decode(data + pad)


def _decrypt_keychain_jwe(token: str, passphrase: str) -> bytes:
    """Decrypt 99designs/keyring file-backend JWE (PBES2-HS256+A128KW + A256GCM)."""
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC
    from cryptography.hazmat.primitives.keywrap import aes_key_unwrap

    parts = (token or "").strip().split(".")
    if len(parts) != 5:
        raise StoreFetchError("ipatool keychain blob is not a compact JWE")
    protected_b64, encrypted_key_b64, iv_b64, ciphertext_b64, tag_b64 = parts
    try:
        header = json.loads(_b64url_decode(protected_b64))
    except (json.JSONDecodeError, ValueError) as e:
        raise StoreFetchError("ipatool keychain header is invalid") from e
    if header.get("alg") != "PBES2-HS256+A128KW" or header.get("enc") != "A256GCM":
        raise StoreFetchError("unsupported ipatool keychain encryption")
    try:
        p2c = int(header.get("p2c") or 0)
        p2s = _b64url_decode(str(header.get("p2s") or ""))
    except (TypeError, ValueError) as e:
        raise StoreFetchError("ipatool keychain PBES2 params are invalid") from e
    if p2c < 1 or not p2s:
        raise StoreFetchError("ipatool keychain PBES2 params are invalid")
    salt = str(header.get("alg")).encode("ascii") + b"\x00" + p2s
    kdf = PBKDF2HMAC(algorithm=hashes.SHA256(), length=16, salt=salt, iterations=p2c)
    kek = kdf.derive((passphrase or "").encode("utf-8"))
    try:
        cek = aes_key_unwrap(kek, _b64url_decode(encrypted_key_b64))
        plain = AESGCM(cek).decrypt(
            _b64url_decode(iv_b64),
            _b64url_decode(ciphertext_b64) + _b64url_decode(tag_b64),
            protected_b64.encode("ascii"),
        )
    except Exception as e:  # noqa: BLE001 — crypto libs raise varied errors
        raise StoreFetchError("failed to unlock ipatool keychain account") from e
    return plain


def read_saved_account(
    root: Path,
    *,
    account_id: str | None = None,
    chat_id: int | None = None,
) -> dict[str, str]:
    """Read Apple storeFront/email from the ipatool keychain (never returns password)."""
    state = state_home(Path(root), chat_id=chat_id, account_id=account_id)
    path = state / "ipatool" / "account"
    if not path.is_file():
        return {}
    try:
        token = path.read_text(encoding="utf-8").strip()
    except OSError:
        return {}
    if not token:
        return {}
    try:
        plain = _decrypt_keychain_jwe(token, keychain_passphrase(Path(root)))
        outer = json.loads(plain)
        raw_data = outer.get("Data") if isinstance(outer, dict) else None
        if isinstance(raw_data, str) and raw_data:
            inner = json.loads(base64.b64decode(raw_data))
        elif isinstance(outer, dict) and "storeFront" in outer:
            inner = outer
        else:
            return {}
    except (StoreFetchError, json.JSONDecodeError, ValueError, TypeError, OSError):
        return {}
    if not isinstance(inner, dict):
        return {}
    out: dict[str, str] = {}
    for key in (
        "email",
        "storeFront",
        "name",
        "directoryServicesIdentifier",
        "pod",
        "passwordToken",
    ):
        val = str(inner.get(key) or "").strip()
        if val:
            out[key] = val
    return out


def apply_saved_storefront(session: StoreSession, *, root: Path) -> StoreSession:
    """Stamp ``session.store_front`` from the ipatool keychain after login."""
    from . import store_accounts

    account_id = ""
    chat_id = None
    if isinstance(session.raw, dict):
        account_id = str(session.raw.get("account_id") or "").strip()
        raw_chat = session.raw.get("chat_id")
        try:
            chat_id = int(raw_chat) if raw_chat is not None else None
        except (TypeError, ValueError):
            chat_id = None
    saved = read_saved_account(root, account_id=account_id or None, chat_id=chat_id)
    sf = str(saved.get("storeFront") or "").strip()
    if not sf:
        return session
    raw = dict(session.raw) if isinstance(session.raw, dict) else {}
    detected = store_accounts.country_for_store_front(sf)
    if detected:
        raw["country"] = detected
    raw["storeFront"] = sf
    if saved.get("directoryServicesIdentifier"):
        raw["dsid"] = saved["directoryServicesIdentifier"]
    return StoreSession(
        email=session.email,
        dsid=saved.get("directoryServicesIdentifier") or session.dsid,
        password_token=session.password_token,
        store_front=sf,
        cookies=session.cookies,
        pod=saved.get("pod") or session.pod,
        guid=session.guid,
        raw=raw,
    )


def _failure_message(rows: list[dict], blob: str) -> str:
    for row in reversed(rows):
        if row.get("success") is False:
            err = str(row.get("error") or "").strip()
            if err:
                return err
        err = str(row.get("error") or "").strip()
        if err and row.get("level") == "error":
            return err
    text = blob.strip()
    if text:
        return text[-500:]
    return "ipatool login failed"


def login(
    email: str,
    password: str,
    code: str = "",
    *,
    root: Path,
    chat_id: int | None = None,
    account_id: str | None = None,
    country: str = "US",
    store_front: str | None = None,
    proxy: str | None = None,
    progress: ProgressFn | None = None,
    otp_prompt: OtpPromptFn | None = None,
) -> StoreSession:
    """SAP-signed Store login. Prompts for 2FA via ``otp_prompt`` when needed."""
    email = (email or "").strip()
    if not email or "@" not in email:
        raise StoreFetchError("Apple ID email looks empty")
    if not password:
        raise StoreFetchError("Apple ID password required")
    from . import store_accounts

    slug = (account_id or store_accounts.account_slug(email)).strip()
    cc = store_accounts.normalize_country(country) or "US"
    sf = (store_front or store_accounts.store_front_for(cc)).strip()
    egress = (proxy or "").strip()
    if not egress:
        try:
            existing = store_accounts.AccountPool(root).get(email)
            if existing and existing.proxy:
                egress = existing.proxy
        except OSError:
            egress = ""

    def _attempt(auth_code: str) -> StoreSession | str:
        if progress:
            via = " via proxy" if egress else ""
            progress(
                "Store login via ipatool (SAP-signed; first run may download ~50 MB)"
                f"{via}…"
            )
        args = ["auth", "login", "--email", email, "--password", password]
        if auth_code:
            args.extend(["--auth-code", auth_code])
        code_rc, blob = _run(
            args,
            root=root,
            chat_id=chat_id,
            account_id=slug,
            proxy=egress or None,
            timeout=900,
        )
        rows = _json_lines(blob)
        if _needs_2fa(blob, rows) and not auth_code:
            return "need_2fa"
        account = _success_account(rows)
        if account is not None and code_rc == 0:
            got_email = str(account.get("email") or email).strip() or email
            raw: dict = {"backend": "ipatool", "account_id": slug, "country": cc}
            if chat_id is not None:
                raw["chat_id"] = int(chat_id)
            if egress:
                raw["proxy"] = egress
            session = StoreSession(
                email=got_email,
                dsid="ipatool",
                password_token=IPATOOL_SESSION_TOKEN,
                store_front=sf,
                guid=f"ipatool-account:{slug}",
                raw=raw,
            )
            return apply_saved_storefront(session, root=root)
        # Non-interactive 2FA path returns exit 0 with a message and no success.
        if code_rc == 0 and _needs_2fa(blob, rows):
            return "need_2fa"
        raise StoreFetchError(_failure_message(rows, blob))

    preset = "".join(ch for ch in (code or "") if ch.isdigit())
    if len(preset) == 6:
        result = _attempt(preset)
        if isinstance(result, StoreSession):
            return result
        raise StoreFetchError("That Store 2FA code was wrong or expired")

    result = _attempt("")
    if isinstance(result, StoreSession):
        return result
    if result != "need_2fa":
        raise StoreFetchError(str(result))

    if otp_prompt is None:
        raise StoreFetchError(
            "Apple needs a 2FA code; supply one via the bot prompt"
        )
    if progress:
        progress("Apple needs a Store 2FA code…")
    digits = "".join(ch for ch in (otp_prompt() or "") if ch.isdigit())
    if len(digits) != 6:
        raise StoreFetchError("No 6-digit Store 2FA code received")
    # Brief pause so Apple accepts the challenged session + code.
    time.sleep(0.4)
    result2 = _attempt(digits)
    if isinstance(result2, StoreSession):
        return result2
    raise StoreFetchError("That Store 2FA code was wrong or expired")


def download(
    session: StoreSession,
    adam_id: str,
    dest: Path,
    *,
    root: Path,
    chat_id: int | None = None,
    account_id: str | None = None,
    progress: ProgressFn | None = None,
    purchase: bool = True,
    external_version_id: str = "",
    platform: str = "",
) -> Path:
    """Download an IPA with the operator (or legacy per-chat) ipatool keychain."""
    adam = re.sub(r"\D", "", str(adam_id or ""))
    if not adam:
        raise StoreFetchError("missing adam id")
    raw = session.raw if isinstance(session.raw, dict) else {}
    aid = (account_id or str(raw.get("account_id") or "")).strip() or None
    if not aid and str(session.guid).startswith("ipatool-account:"):
        aid = str(session.guid).split(":", 1)[1].strip() or None
    cid = chat_id
    if cid is None:
        try:
            cid = int(raw.get("chat_id") or 0) or None
        except (TypeError, ValueError):
            cid = None
        if cid is None and str(session.guid).startswith("ipatool:"):
            try:
                cid = int(str(session.guid).split(":", 1)[1])
            except ValueError:
                cid = None
    if not aid and not cid:
        raise StoreFetchError("ipatool download needs an account_id or chat id")

    dest = Path(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)
    evid = str(external_version_id or "").strip()
    egress = str(raw.get("proxy") or "").strip()
    if progress:
        who = aid or f"chat:{cid}"
        progress(
            f"ipatool download {adam} ({who})"
            + (f" evid {evid}" if evid else "")
            + (" via proxy" if egress else "")
            + "…"
        )
    args = [
        "download",
        "--app-id",
        adam,
        "--output",
        str(dest),
    ]
    if evid:
        args.extend(["--external-version-id", evid])
    plat = str(platform or "iphone").strip().lower() or "iphone"
    if plat in ("ios",):
        plat = "iphone"
    args.extend(["--platform", plat])
    if purchase:
        args.append("--purchase")
    code_rc, blob = _run(
        args,
        root=root,
        chat_id=cid,
        account_id=aid,
        proxy=egress or None,
        timeout=1800,
    )
    rows = _json_lines(blob)
    if code_rc == 0 and dest.is_file() and dest.stat().st_size > 0:
        return dest
    # ipatool may write beside dest with a different name.
    if code_rc == 0:
        for row in reversed(rows):
            out = str(row.get("output") or "").strip()
            if out and Path(out).is_file():
                path = Path(out)
                if path.resolve() != dest.resolve():
                    shutil.copy2(path, dest)
                return dest
        matches = sorted(dest.parent.glob(f"*{adam}*.ipa"))
        if matches:
            shutil.copy2(matches[-1], dest)
            return dest
    message = _failure_message(rows, blob)
    from . import delisted

    raise StoreFetchError(delisted.explain_download_error(adam, message))


def purchase_license(
    adam_id: str,
    *,
    root: Path,
    account_id: str,
    platform: str = "iphone",
) -> None:
    adam = re.sub(r"\D", "", str(adam_id or ""))
    if not adam or not account_id:
        return
    plat = str(platform or "iphone").strip().lower() or "iphone"
    args = ["purchase", "--app-id", adam]
    if plat not in ("iphone", "ios"):
        args.extend(["--platform", plat])
    _run(args, root=root, account_id=account_id, timeout=90)


def list_versions(
    adam_id: str,
    *,
    root: Path,
    account_id: str,
    platform: str = "iphone",
) -> list[dict]:
    """Version history for one platform. Empty when ipatool cannot list it."""
    adam = re.sub(r"\D", "", str(adam_id or ""))
    if not adam or not account_id:
        return []
    plat = str(platform or "iphone").strip().lower() or "iphone"
    code_rc, blob = _run(
        ["list-versions", "--app-id", adam, "--platform", plat],
        root=root,
        account_id=account_id,
        timeout=90,
    )
    if code_rc != 0:
        return []
    rows = _json_lines(blob)
    found: list = []
    for row in rows:
        raw = row.get("versions") or row.get("externalVersionIdentifiers") or row.get("items")
        if isinstance(raw, list):
            found = raw
            break
    out: list[dict] = []
    for item in found:
        if isinstance(item, dict):
            evid = str(
                item.get("externalVersionId")
                or item.get("externalVersionID")
                or item.get("versionId")
                or item.get("id")
                or ""
            ).strip()
            label = str(
                item.get("version")
                or item.get("versionString")
                or item.get("displayVersion")
                or evid
            ).strip()
        else:
            evid = str(item or "").strip()
            label = evid
        if evid:
            out.append({"versionString": label or evid, "versionId": evid})
    # ipatool lists newest last. Show newest first, and fill display versions
    # for the builds the picker can offer.
    out.reverse()
    for row in out[:12]:
        if row["versionString"] != row["versionId"]:
            continue
        meta_rc, meta_blob = _run(
            [
                "get-version-metadata",
                "--app-id",
                adam,
                "--external-version-id",
                row["versionId"],
                "--platform",
                plat,
            ],
            root=root,
            account_id=account_id,
            timeout=45,
        )
        if meta_rc != 0:
            continue
        for meta in _json_lines(meta_blob):
            label = str(
                meta.get("displayVersion")
                or meta.get("version")
                or meta.get("bundleShortVersionString")
                or ""
            ).strip()
            if label:
                row["versionString"] = label
                break
    return out


def is_ipatool_session(session: StoreSession | None) -> bool:
    if session is None:
        return False
    if session.password_token == IPATOOL_SESSION_TOKEN:
        return True
    raw = session.raw if isinstance(session.raw, dict) else {}
    return str(raw.get("backend") or "") == "ipatool"


def suggested_asset_name() -> str | None:
    key = (platform.system(), platform.machine())
    return _ASSET.get(key)
