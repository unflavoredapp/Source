"""Non-interactive Telegram Premium login for the in-app Settings connect page."""

from __future__ import annotations

import asyncio
import json
import os
import time
from pathlib import Path
from typing import Any


def store_root() -> Path:
    return Path(os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot"))


def config_path(root: Path | None = None) -> Path:
    base = Path(root) if root is not None else store_root()
    return base / "tg-config.json"


def pending_path(root: Path | None = None) -> Path:
    base = Path(root) if root is not None else store_root()
    return base / "tg-login-pending.json"


def session_path(root: Path | None = None) -> Path:
    env = (os.environ.get("STORE_BOT_TG_SESSION_PATH") or "").strip()
    if env:
        return Path(env)
    base = Path(root) if root is not None else store_root()
    return base / "tg-user.session"


def _now() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def _read_json(path: Path) -> dict[str, Any]:
    if not path.is_file():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    return data if isinstance(data, dict) else {}


def _write_json(path: Path, data: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(path)


def load_config(root: Path | None = None) -> dict[str, Any]:
    return _read_json(config_path(root))


def save_config(data: dict[str, Any], root: Path | None = None) -> None:
    payload = dict(data)
    payload["updatedAt"] = _now()
    _write_json(config_path(root), payload)


def _mask_phone(phone: str) -> str:
    digits = "".join(ch for ch in str(phone or "") if ch.isdigit() or ch == "+")
    if len(digits) < 4:
        return "***"
    return digits[:3] + "***" + digits[-2:]


def normalize_phone(phone: str) -> str:
    """Normalize to E.164-ish (+digits). Bare 10-digit NA numbers get +1."""
    raw = str(phone or "").strip()
    if not raw:
        return ""
    cleaned = "".join(ch for ch in raw if ch.isdigit() or ch == "+")
    if cleaned.startswith("00"):
        cleaned = "+" + cleaned[2:]
    digits = "".join(ch for ch in cleaned if ch.isdigit())
    if cleaned.startswith("+"):
        return "+" + digits if digits else ""
    if len(digits) == 10:
        return "+1" + digits
    if len(digits) == 11 and digits.startswith("1"):
        return "+" + digits
    if digits:
        return "+" + digits
    return ""


def _code_type_name(sent) -> str | None:
    typ = getattr(sent, "type", None)
    if typ is None:
        return None
    name = typ.__class__.__name__
    if name.startswith("SentCodeType"):
        return name[len("SentCodeType") :].lower()
    return name


def _code_hint(code_type: str | None) -> str:
    # Third-party API logins deliver to the Telegram app, not SMS.
    if code_type in (None, "app"):
        return (
            "Open Telegram on your phone — the login code is a service message "
            "from Telegram (not an SMS)."
        )
    if code_type in ("sms", "firebase_sms", "smsword", "smsphrase"):
        return "Check SMS for the login code."
    if code_type in ("call", "flashcall", "missedcall"):
        return "Check for a phone call with the login code."
    if code_type in ("emailcode", "setupemailrequired"):
        return "Check the login email Telegram has on file for this account."
    if code_type == "fragmentsms":
        return "Open the Fragment link Telegram returned to read the code."
    return f"Login code sent via {code_type}."


def _client(api_id: int, api_hash: str, root: Path | None):
    from telethon import TelegramClient

    return TelegramClient(str(session_path(root)), api_id, api_hash)


async def _status_async(root: Path | None = None) -> dict[str, Any]:
    cfg = load_config(root)
    pending = _read_json(pending_path(root))
    api_id = cfg.get("apiId")
    api_hash = str(cfg.get("apiHash") or "")
    channel = str(cfg.get("channel") or "")
    phone = str(cfg.get("phone") or "")
    out: dict[str, Any] = {
        "ok": True,
        "authorized": False,
        "status": "disconnected",
        "apiId": int(api_id) if api_id else None,
        "apiIdSet": bool(api_id),
        "apiHashSet": bool(api_hash),
        "channel": channel or None,
        "phoneMasked": _mask_phone(phone) if phone else None,
        "premium": None,
        "username": None,
        "userId": None,
        "pendingCode": bool(pending.get("phoneCodeHash")),
        "sessionPath": str(session_path(root)),
    }
    if not api_id or not api_hash:
        return out
    try:
        client = _client(int(api_id), api_hash, root)
        await client.connect()
        authorized = await client.is_user_authorized()
        out["authorized"] = bool(authorized)
        if authorized:
            me = await client.get_me()
            out["status"] = "authorized"
            out["premium"] = bool(getattr(me, "premium", False))
            out["username"] = getattr(me, "username", None)
            out["userId"] = int(getattr(me, "id", 0) or 0) or None
            out["phoneMasked"] = _mask_phone(getattr(me, "phone", None) or phone)
        elif pending.get("phoneCodeHash"):
            out["status"] = "code_sent"
        else:
            out["status"] = "configured"
        await client.disconnect()
    except Exception as e:
        out["status"] = "error"
        out["error"] = str(e)
    return out


def status(root: Path | None = None) -> dict[str, Any]:
    return asyncio.run(_status_async(root))


async def _send_code_async(
    *,
    api_id: int,
    api_hash: str,
    phone: str,
    channel: str = "",
    root: Path | None = None,
) -> dict[str, Any]:
    phone_n = normalize_phone(phone)
    if not phone_n or len("".join(ch for ch in phone_n if ch.isdigit())) < 8:
        return {
            "ok": False,
            "error": "phone_required",
            "message": "Use full international format, e.g. +15674039432",
        }
    cfg = load_config(root)
    resolved_id = int(api_id or cfg.get("apiId") or 0)
    resolved_hash = str(api_hash or cfg.get("apiHash") or "").strip()
    if not resolved_id or not resolved_hash:
        return {"ok": False, "error": "api_credentials_required"}
    try:
        from .tg_user_send import normalize_channel_ref
    except Exception:  # noqa: BLE001
        def normalize_channel_ref(value: str) -> str:  # type: ignore[misc]
            return str(value or "").strip()

    channel_n = normalize_channel_ref(str(channel or cfg.get("channel") or "").strip())

    save_config(
        {
            "apiId": resolved_id,
            "apiHash": resolved_hash,
            "phone": phone_n,
            "channel": channel_n,
        },
        root,
    )
    api_id = resolved_id
    api_hash = resolved_hash

    client = _client(int(api_id), str(api_hash), root)
    await client.connect()
    try:
        if await client.is_user_authorized():
            me = await client.get_me()
            _write_json(pending_path(root), {})
            return {
                "ok": True,
                "status": "authorized",
                "phoneMasked": _mask_phone(getattr(me, "phone", None) or phone_n),
                "username": getattr(me, "username", None),
                "premium": bool(getattr(me, "premium", False)),
                "userId": int(getattr(me, "id", 0) or 0) or None,
            }
        result = await client.send_code_request(phone_n)
        phone_code_hash = getattr(result, "phone_code_hash", None)
        if not phone_code_hash:
            return {"ok": False, "error": "send_code_failed"}
        code_type = _code_type_name(result)
        hint = _code_hint(code_type)
        _write_json(
            pending_path(root),
            {
                "phone": phone_n,
                "phoneCodeHash": phone_code_hash,
                "apiId": int(api_id),
                "codeType": code_type,
                "sentAt": _now(),
            },
        )
        return {
            "ok": True,
            "status": "code_sent",
            "phoneMasked": _mask_phone(phone_n),
            "phone": phone_n,
            "codeType": code_type,
            "message": hint,
        }
    finally:
        await client.disconnect()


def send_code(
    *,
    api_id: int,
    api_hash: str,
    phone: str,
    channel: str = "",
    root: Path | None = None,
) -> dict[str, Any]:
    return asyncio.run(
        _send_code_async(
            api_id=api_id,
            api_hash=api_hash,
            phone=phone,
            channel=channel,
            root=root,
        )
    )


async def _sign_in_async(
    *,
    code: str = "",
    password: str = "",
    root: Path | None = None,
) -> dict[str, Any]:
    pending = _read_json(pending_path(root))
    cfg = load_config(root)
    api_id = pending.get("apiId") or cfg.get("apiId")
    api_hash = str(cfg.get("apiHash") or "")
    phone = str(pending.get("phone") or cfg.get("phone") or "")
    phone_code_hash = str(pending.get("phoneCodeHash") or "")
    if not api_id or not api_hash or not phone:
        return {"ok": False, "error": "connect_first"}

    client = _client(int(api_id), api_hash, root)
    await client.connect()
    try:
        if await client.is_user_authorized():
            me = await client.get_me()
            _write_json(pending_path(root), {})
            return {
                "ok": True,
                "status": "authorized",
                "phoneMasked": _mask_phone(getattr(me, "phone", None) or phone),
                "username": getattr(me, "username", None),
                "premium": bool(getattr(me, "premium", False)),
                "userId": int(getattr(me, "id", 0) or 0) or None,
            }

        from telethon.errors import SessionPasswordNeededError

        try:
            if password and not code:
                await client.sign_in(password=password)
            else:
                if not code or not phone_code_hash:
                    return {"ok": False, "error": "code_required"}
                await client.sign_in(phone=phone, code=str(code).strip(), phone_code_hash=phone_code_hash)
        except SessionPasswordNeededError:
            return {"ok": True, "status": "need_2fa", "phoneMasked": _mask_phone(phone)}

        if not await client.is_user_authorized():
            return {"ok": False, "error": "sign_in_failed"}
        me = await client.get_me()
        _write_json(pending_path(root), {})
        return {
            "ok": True,
            "status": "authorized",
            "phoneMasked": _mask_phone(getattr(me, "phone", None) or phone),
            "username": getattr(me, "username", None),
            "premium": bool(getattr(me, "premium", False)),
            "userId": int(getattr(me, "id", 0) or 0) or None,
        }
    finally:
        await client.disconnect()


def sign_in(*, code: str = "", password: str = "", root: Path | None = None) -> dict[str, Any]:
    return asyncio.run(_sign_in_async(code=code, password=password, root=root))


def disconnect(root: Path | None = None) -> dict[str, Any]:
    path = session_path(root)
    for candidate in (path, Path(str(path) + ".session")):
        try:
            if candidate.is_file():
                candidate.unlink()
        except OSError:
            pass
    _write_json(pending_path(root), {})
    cfg = load_config(root)
    cfg["disconnectedAt"] = _now()
    save_config(cfg, root)
    return {"ok": True, "status": "disconnected"}
