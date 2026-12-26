"""Telegram App Store download via the operator Apple ID pool.

Users only paste an App Store URL. Regional catalog country comes from the
URL; Store download uses an operator Apple ID added with /addaccount for that
storefront. Per-chat /login is not required.
"""

from __future__ import annotations

import fcntl
import json
import os
import plistlib
import queue
import re
import secrets
import shutil
import struct
import subprocess
import tempfile
import zipfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

from .api import extract_adam_id, extract_country_code
from . import bot_stats
from . import channel_cache
from . import ipadecrypt_fetch
from . import ipatool_fetch
from . import phone_decrypt
from . import store_accounts
from . import tg_status
from . import tg_user_send
from .storefetch import StoreFetchError, StoreSession, download_ipa, login as store_login

LoginFn = Callable[..., StoreSession]
DownloadFn = Callable[..., Path]
EmitFn = Callable[["Outgoing"], int | None]

_LOGIN_CODE_RE = re.compile(r"^[a-f0-9]{32}$")
_BUNDLE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]+\.[A-Za-z0-9][A-Za-z0-9.-]+$")
_TESTFLIGHT_RE = re.compile(r"(?:https?://)?testflight\.apple\.com/join/[A-Za-z0-9]+", re.I)
_VERSION_TOKEN_RE = re.compile(r"^\d+(?:\.\d+){0,4}[A-Za-z0-9._-]*$")
_PLATFORM_LABEL = {
    "iphone": "iOS",
    "appletv": "tvOS",
    "visionos": "visionOS",
}


def join_channel_id() -> str:
    return (
        os.environ.get("STORE_BOT_JOIN_CHANNEL")
        or os.environ.get("STORE_BOT_TG_CHANNEL")
        or "-1004317220426"
    ).strip()


def join_required() -> bool:
    flag = (os.environ.get("STORE_BOT_JOIN_REQUIRED") or "").strip().lower()
    if flag in ("0", "false", "no", "off"):
        return False
    return bool(join_channel_id() and (os.environ.get("STORE_BOT_TOKEN") or "").strip())


def _telegram_bot_call(method: str, payload: dict) -> dict:
    token = (os.environ.get("STORE_BOT_TOKEN") or "").strip()
    if not token:
        raise RuntimeError("STORE_BOT_TOKEN is not set")
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/{method}",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=20) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    if not isinstance(data, dict) or not data.get("ok"):
        raise RuntimeError(f"telegram {method} failed")
    return data


def channel_invite_url() -> str:
    override = (os.environ.get("STORE_BOT_JOIN_URL") or "").strip()
    if override:
        return override
    return "https://t.me/+e3BiOpG8QEw5MTEx"
    channel = join_channel_id()
    if not channel:
        return ""
    try:
        data = _telegram_bot_call("getChat", {"chat_id": channel})
    except Exception:
        return ""
    result = data.get("result") if isinstance(data.get("result"), dict) else {}
    username = str(result.get("username") or "").strip()
    if username:
        return f"https://t.me/{username}"
    return str(result.get("invite_link") or "").strip()


def user_in_channel(user_id: int) -> bool:
    channel = join_channel_id()
    if not channel:
        return True
    try:
        data = _telegram_bot_call(
            "getChatMember",
            {"chat_id": channel, "user_id": int(user_id)},
        )
    except Exception:
        return False
    result = data.get("result") if isinstance(data.get("result"), dict) else {}
    status = str(result.get("status") or "")
    if status in ("creator", "administrator", "member"):
        return True
    return status == "restricted" and bool(result.get("is_member"))


def resolve_store_adam(text: str) -> str:
    """App Store id from a URL, bare id, bundle id, or TestFlight invite page."""
    raw = str(text or "").strip()
    if not raw:
        return ""
    adam = extract_adam_id(raw) or ""
    if adam:
        return adam
    tf = _TESTFLIGHT_RE.search(raw)
    if tf:
        return _adam_from_testflight(tf.group(0))
    if _BUNDLE_RE.match(raw):
        adam = _adam_from_bundle(raw)
        if adam:
            return adam
        from . import delisted

        return delisted.adam_for_bundle(raw)
    return ""


def _adam_from_bundle(bundle_id: str) -> str:
    from . import api

    try:
        data = api.store_search(bundle_id, country="us", limit=1)
    except Exception:
        return ""
    items = data.get("items") if isinstance(data, dict) else None
    if not isinstance(items, list):
        return ""
    want = bundle_id.strip().lower()
    for item in items:
        if not isinstance(item, dict):
            continue
        if str(item.get("bundleId") or "").strip().lower() == want:
            return str(item.get("trackId") or "").strip()
    try:
        data = api._itunes_store_search(bundle_id, country="us", limit=1)
    except Exception:
        return ""
    items = data.get("items") if isinstance(data, dict) else None
    if isinstance(items, list):
        for item in items:
            if isinstance(item, dict) and str(item.get("bundleId") or "").strip().lower() == want:
                return str(item.get("trackId") or "").strip()
    return ""


_TESTFLIGHT_APP_ID = "899247664"


def _beta_name_from_testflight_html(html: str) -> str:
    title = ""
    meta = re.search(r'property="og:title"\s+content="([^"]+)"', html, re.I)
    if not meta:
        meta = re.search(r"<title>([^<]+)</title>", html, re.I)
    if meta:
        title = meta.group(1)
    title = re.sub(r"\s*[-|]\s*TestFlight.*$", "", title, flags=re.I).strip()
    title = re.sub(r"^Join the\s+", "", title, flags=re.I).strip()
    title = re.sub(r"\s+beta$", "", title, flags=re.I).strip()
    return title


def _adam_from_beta_name(name: str) -> str:
    query = " ".join(str(name or "").split())
    if not query:
        return ""
    # Invite pages never publish the beta app id. Look the beta name up on
    # iTunes directly so a stalled license-API search cannot hide the match.
    qs = urllib.parse.urlencode(
        {"term": query, "country": "us", "entity": "software", "limit": 8}
    )
    try:
        req = urllib.request.Request(
            f"https://itunes.apple.com/search?{qs}",
            headers={"User-Agent": "iTunes/12.12.0", "Accept": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=12) as resp:
            data = json.loads(resp.read().decode("utf-8") or "{}")
    except Exception:
        return ""
    items = data.get("results") if isinstance(data, dict) else None
    if not isinstance(items, list):
        return ""
    want = query.lower()
    fallback = ""
    for item in items:
        if not isinstance(item, dict):
            continue
        adam = str(item.get("trackId") or "").strip()
        title = str(item.get("trackName") or "").strip()
        bundle = str(item.get("bundleId") or "").strip().lower()
        if not adam or adam == _TESTFLIGHT_APP_ID or bundle == "com.apple.testflight":
            continue
        if title.lower() == want:
            return adam
        if not fallback and want in title.lower():
            fallback = adam
    return fallback


def _adam_from_testflight(url: str) -> str:
    match = _TESTFLIGHT_RE.search(str(url or ""))
    if not match:
        return ""
    url = match.group(0)
    if not url.lower().startswith("http"):
        url = "https://" + url
    try:
        req = urllib.request.Request(
            url,
            headers={"User-Agent": "Mozilla/5.0", "Accept": "text/html"},
        )
        with urllib.request.urlopen(req, timeout=20) as resp:
            html = resp.read().decode("utf-8", errors="replace")
    except Exception:
        return ""
    for match in re.finditer(r"(?:/id|adamId(?:\"|')?\s*[:=]\s*(?:\"|')?)(\d{5,})", html):
        adam = match.group(1)
        if adam != _TESTFLIGHT_APP_ID:
            return adam
    return _adam_from_beta_name(_beta_name_from_testflight_html(html))


def split_query_version(text: str) -> tuple[str, str]:
    raw = str(text or "").strip()
    if not raw:
        return "", ""
    head, _, tail = raw.rpartition(" ")
    if head and _VERSION_TOKEN_RE.match(tail) and not tail.isdigit():
        return head.strip(), tail.strip()
    if head and re.fullmatch(r"\d+(?:\.\d+)+", tail or ""):
        return head.strip(), tail.strip()
    return raw, ""


def confirm_site_login(code: str, user: dict) -> bool:
    """Mark a website login code confirmed after the user opens the bot."""
    code = str(code or "").strip().lower()
    if not _LOGIN_CODE_RE.fullmatch(code):
        return False
    path = Path(os.environ.get("IPALORE_WEB_LOGIN") or "/var/www/ipalore/data/web-login.json")
    now = int(time.time())
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        lock_path = path.with_suffix(".lock")
        with open(lock_path, "a+") as handle:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
            try:
                data = json.loads(path.read_text()) if path.exists() else {}
            except (OSError, json.JSONDecodeError):
                data = {}
            if not isinstance(data, dict):
                data = {}
            pending = data.get("pending") if isinstance(data.get("pending"), dict) else {}
            row = pending.get(code)
            if not isinstance(row, dict) or int(row.get("expires") or 0) <= now:
                return False
            if row.get("status") not in ("pending", "confirmed"):
                return False
            row["status"] = "confirmed"
            row["user"] = {
                "id": int(user.get("id") or 0),
                "username": str(user.get("username") or ""),
                "firstName": str(user.get("firstName") or user.get("first_name") or ""),
            }
            row["confirmedAt"] = now
            pending[code] = row
            data["pending"] = pending
            data.setdefault("sessions", {})
            tmp = path.with_suffix(".tmp")
            tmp.write_text(json.dumps(data, indent=2))
            tmp.replace(path)
            return True
    except OSError:
        return False


@dataclass
class Incoming:
    chat_id: int
    message_id: int
    text: str
    username: str = ""
    first_name: str = ""
    last_name: str = ""
    callback_query_id: str = ""
    callback_data: str = ""
    user_id: int = 0


@dataclass
class Outgoing:
    chat_id: int
    text: str = ""
    delete_message_id: int | None = None
    document: Path | None = None
    photo: Path | None = None
    thumb: Path | None = None
    # Channel staging → bot copyMessage (Premium large IPA card).
    copy_from_chat_id: int | str | None = None
    copy_message_id: int | None = None
    parse_mode: str | None = None
    reply_markup: dict | None = None
    # Edit an existing status bubble in place (dynamic progress).
    edit_message_id: int | None = None
    edit_caption: bool = False
    sticker: str = ""
    callback_query_id: str = ""
    callback_alert: str = ""


def brand_tag() -> str:
    # Override per deploy: STORE_BOT_BRAND=FairDumpBot on the FairDump VPS copy;
    # existing XIPAgent hosts keep STORE_BOT_BRAND=XIPAgent (or this default).
    return (os.environ.get("STORE_BOT_BRAND") or "XIPAgent").strip() or "XIPAgent"


def _button_text(text: str, limit: int = 60) -> str:
    label = str(text or "").strip() or "Dylib"
    if len(label) <= limit:
        return label
    return label[: max(1, limit - 1)] + "…"


def _tweaked_ipa_name(card: dict, source: Path) -> str:
    patched = _patched_ipa_name(card, source)
    if patched.lower().endswith("-patched.ipa"):
        return patched[: -len("-patched.ipa")] + "-tweaked.ipa"
    if patched.lower().endswith(".ipa"):
        return patched[:-4] + "-tweaked.ipa"
    return patched + "-tweaked.ipa"


def _patched_ipa_name(card: dict, source: Path) -> str:
    """Name the patched IPA after the app, not the stored channel filename."""
    display = str(card.get("displayName") or "").strip()
    if display.lower().endswith(".ipa"):
        return display[:-4] + "-patched.ipa"
    app_name = str(card.get("trackName") or "").strip()
    version = str(card.get("version") or "").strip()
    branded = branded_ipa_name(
        app_name=app_name,
        version=version,
        fallback=source.name,
        platform="",
    )
    if branded.lower().endswith(".ipa"):
        return branded[:-4] + "-patched.ipa"
    return branded + "-patched.ipa"


def branded_ipa_name(*, app_name: str, version: str, fallback: str, platform: str = "") -> str:
    stem = "".join(ch for ch in (app_name or "") if ch.isalnum() or ch in (" ", "-", "_"))
    stem = "_".join(stem.split()) or Path(fallback).stem
    ver = (version or "").strip()
    tag = brand_tag()
    plat = str(platform or "").strip()
    if plat in ("tvOS", "visionOS", "iPadOS", "watchOS", "TestFlight"):
        if ver:
            return f"{stem}_({plat})_{ver}.ipa"
        return f"{stem}_({plat}).ipa"
    if plat:
        stem = f"{stem}_{plat}"
    if ver:
        return f"{stem}_v{ver}-[{tag}].ipa"
    return f"{stem}-[{tag}].ipa"


def platform_from_text(text: str) -> str:
    """tvOS or visionOS when the link or inline query asks for that build."""
    raw = normalize_bot_command(text).lower()
    if (
        raw.startswith("tv ")
        or raw.startswith("/tv ")
        or raw.startswith("/tf tv")
        or raw.startswith("tf tv")
        or "platform=tv" in raw
        or "platform=appletv" in raw
    ):
        return "appletv"
    if (
        raw.startswith("vision ")
        or raw.startswith("/vision ")
        or raw.startswith("/tf vision")
        or raw.startswith("tf vision")
        or "platform=vision" in raw
    ):
        return "visionos"
    if raw.startswith("ipad ") or raw.startswith("/ipad ") or "platform=ipad" in raw:
        return "ipad"
    if raw.startswith("watch ") or raw.startswith("/watch ") or "platform=watch" in raw:
        return "watchos"
    return "iphone"


def strip_bot_mention(text: str) -> str:
    raw = str(text or "").strip()
    lowered = raw.lower()
    if lowered.startswith("@fairdumpbot") or lowered.startswith("@ifetch_bot"):
        return raw.split(None, 1)[1].strip() if " " in raw else ""
    return raw


def normalize_bot_command(text: str) -> str:
    """Accept `/ tf tv` the same way as `/tf tv`."""
    raw = str(text or "").strip()
    if raw.startswith("/"):
        return "/" + raw[1:].lstrip()
    return raw


def inline_start_payload(adam: str, platform: str) -> str:
    adam_digits = "".join(ch for ch in str(adam or "") if ch.isdigit())
    if platform == "appletv":
        return f"tv_{adam_digits}"
    if platform == "visionos":
        return f"vision_{adam_digits}"
    return f"app_{adam_digits}"


def ipa_cryptid(path: Path) -> int | None:
    """FairPlay cryptid of the main binary. 0 means decrypted. None if unreadable."""
    try:
        with zipfile.ZipFile(path) as archive:
            plist_name = next(
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2
            )
            info = plistlib.loads(archive.read(plist_name))
            exe = str((info or {}).get("CFBundleExecutable") or "").strip()
            if not exe:
                return None
            data = archive.read(plist_name.rsplit("/", 1)[0] + "/" + exe)
    except (OSError, StopIteration, zipfile.BadZipFile, plistlib.InvalidFileException, KeyError):
        return None
    if len(data) < 32:
        return None
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic in (0xFEEDFACF, 0xCFFAEDFE):
        header = 32
    elif magic in (0xFEEDFACE, 0xCEFAEDFE):
        header = 28
    else:
        return None
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset = header
    for _ in range(ncmds):
        if offset + 8 > len(data):
            return None
        cmd, cmdsize = struct.unpack_from("<II", data, offset)
        if cmdsize < 8:
            return None
        if cmd in (0x21, 0x2C) and offset + 20 <= len(data):
            return struct.unpack_from("<I", data, offset + 16)[0]
        offset += cmdsize
    return 0


def _ipa_bundle_id(path: Path) -> str:
    try:
        with zipfile.ZipFile(path) as archive:
            names = [
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2
            ]
            if not names:
                return ""
            info = plistlib.loads(archive.read(names[0]))
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, KeyError):
        return ""
    if not isinstance(info, dict):
        return ""
    return str(info.get("CFBundleIdentifier") or "").strip()


def ipa_platform_label(path: Path) -> str:
    """tvOS or visionOS when the IPA itself is not an iPhone build."""
    try:
        with zipfile.ZipFile(path) as archive:
            names = [
                name for name in archive.namelist()
                if name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2
            ]
            if not names:
                return ""
            info = plistlib.loads(archive.read(names[0]))
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, KeyError):
        return ""
    if not isinstance(info, dict):
        return ""
    platform = str(info.get("DTPlatformName") or "").strip().lower()
    family = info.get("UIDeviceFamily") if isinstance(info.get("UIDeviceFamily"), list) else []
    if platform in ("appletvos", "tvos") or family == [3]:
        return "tvOS"
    if platform in ("xros", "visionos") or 7 in family:
        return "visionOS"
    if platform in ("watchos",) or family == [4]:
        return "watchOS"
    if family == [2]:
        return "iPadOS"
    return ""


def _caption_date(value: object) -> str:
    if hasattr(value, "strftime"):
        try:
            return value.strftime("%Y-%m-%d")
        except Exception:
            return ""
    text = str(value or "").strip()
    if len(text) >= 10 and text[4] == "-" and text[7] == "-":
        return text[:10]
    return ""


def _caption_id(value: object) -> str:
    text = str(value or "").strip()
    if text.isdigit() and text != "0":
        return text
    return ""


def ipa_caption_fields(ipa: Path | None) -> dict[str, str]:
    """Read flat card fields from a decrypted IPA."""
    fields = {
        "bundle_id": "",
        "version": "",
        "build_number": "",
        "build_id": "",
        "adam_id": "",
        "expiration_date": "",
    }
    if ipa is None or not Path(ipa).is_file():
        return fields
    try:
        with zipfile.ZipFile(ipa) as archive:
            names = archive.namelist()
            plist_name = next(
                (
                    name for name in names
                    if name.startswith("Payload/")
                    and name.count("/") == 2
                    and name.endswith(".app/Info.plist")
                ),
                "",
            )
            if plist_name:
                info = plistlib.loads(archive.read(plist_name))
                if isinstance(info, dict):
                    fields["bundle_id"] = str(info.get("CFBundleIdentifier") or "").strip()
                    fields["version"] = str(info.get("CFBundleShortVersionString") or "").strip()
                    fields["build_number"] = str(info.get("CFBundleVersion") or "").strip()
            if "iTunesMetadata.plist" in names:
                meta = plistlib.loads(archive.read("iTunesMetadata.plist"))
                if isinstance(meta, dict):
                    fields["bundle_id"] = fields["bundle_id"] or str(
                        meta.get("softwareVersionBundleId") or meta.get("bundleId") or ""
                    ).strip()
                    fields["version"] = fields["version"] or str(
                        meta.get("bundleShortVersionString") or ""
                    ).strip()
                    fields["build_number"] = fields["build_number"] or str(
                        meta.get("bundleVersion") or ""
                    ).strip()
                    fields["build_id"] = _caption_id(meta.get("softwareVersionExternalIdentifier"))
                    fields["adam_id"] = _caption_id(meta.get("itemId"))
            provision = next((name for name in names if name.endswith("embedded.mobileprovision")), "")
            if provision:
                raw = archive.read(provision)
                start = raw.find(b"<?xml")
                end = raw.find(b"</plist>")
                if start >= 0 and end > start:
                    profile = plistlib.loads(raw[start : end + len(b"</plist>")])
                    if isinstance(profile, dict):
                        fields["expiration_date"] = _caption_date(profile.get("ExpirationDate"))
    except (OSError, zipfile.BadZipFile, ValueError, plistlib.InvalidFileException, StopIteration):
        return fields
    return fields


_STORE_CAPTION_CACHE: dict[tuple[str, str, str], tuple[float, dict[str, str]]] = {}


def store_caption_fields(adam: str, version: str, evid: str = "") -> dict[str, str]:
    """Build ID and release date for the posted App Store version."""
    fields = {"build_id": _caption_id(evid), "release_date": ""}
    adam_digits = _caption_id(adam)
    if not adam_digits:
        return fields
    cache_key = (adam_digits, str(version or "").strip(), fields["build_id"])
    cached = _STORE_CAPTION_CACHE.get(cache_key)
    if cached and time.time() - cached[0] < 600:
        return dict(cached[1])

    want_version = str(version or "").strip()
    want_evid = fields["build_id"]
    matched: dict | None = None
    try:
        from . import api

        payload = api.store_versions(adam_digits, country="us")
    except Exception:
        payload = {}
    rows = payload.get("versions") if isinstance(payload, dict) else None
    if isinstance(rows, list):
        for raw in rows:
            if not isinstance(raw, dict):
                continue
            row_evid = _caption_id(raw.get("versionId") or raw.get("evid") or raw.get("externalId"))
            row_version = str(
                raw.get("versionString") or raw.get("version") or raw.get("bundleVersion") or ""
            ).strip()
            if want_evid and row_evid == want_evid:
                matched = raw
                break
            if not want_evid and want_version and versions_match(row_version, want_version) and matched is None:
                matched = raw
        if matched is None and want_version:
            for raw in rows:
                if not isinstance(raw, dict):
                    continue
                row_version = str(
                    raw.get("versionString") or raw.get("version") or raw.get("bundleVersion") or ""
                ).strip()
                if versions_match(row_version, want_version):
                    matched = raw
                    break
    if isinstance(matched, dict):
        fields["build_id"] = fields["build_id"] or _caption_id(
            matched.get("versionId") or matched.get("evid") or matched.get("externalId")
        )
        fields["release_date"] = _caption_date(
            matched.get("releaseDate") or matched.get("createdAt") or matched.get("created_at")
        )

    if not fields["release_date"]:
        row = None
        try:
            url = f"https://itunes.apple.com/lookup?id={adam_digits}&country=us"
            with urllib.request.urlopen(url, timeout=15) as resp:
                blob = json.loads(resp.read().decode("utf-8"))
            results = blob.get("results") if isinstance(blob, dict) else None
            if isinstance(results, list) and results and isinstance(results[0], dict):
                row = results[0]
        except Exception:
            row = None
        if isinstance(row, dict):
            store_version = str(row.get("version") or "").strip()
            if not want_version or not store_version or versions_match(store_version, want_version):
                fields["release_date"] = _caption_date(
                    row.get("currentVersionReleaseDate") or row.get("releaseDate")
                )

    _STORE_CAPTION_CACHE[cache_key] = (time.time(), dict(fields))
    return fields


def local_ipa_for_message(message_id: int) -> Path | None:
    """Return the saved channel IPA for a message, if the website copy is present."""
    try:
        mid = int(message_id)
    except (TypeError, ValueError):
        return None
    if mid <= 0:
        return None
    try:
        from .channel_site import ingest_root

        root = ingest_root()
    except Exception:
        root = None
    if root is None:
        root = Path("/var/www/ipalore")
    files = Path(root) / "files"
    if not files.is_dir():
        return None
    matches = sorted(files.glob(f"*_{mid}_*.ipa"))
    return matches[0] if matches else None


def card_caption_fields(
    *,
    ipa: Path | None = None,
    bundle_id: str = "",
    version: str = "",
    adam: str = "",
    evid: str = "",
) -> dict[str, str]:
    """Merge IPA metadata with App Store version history."""
    ipa_fields = ipa_caption_fields(ipa)
    ipa_version = ipa_fields.get("version") or ""
    shown_version = ipa_version or str(version or "").strip()
    if shown_version == "TestFlight beta" and ipa_version:
        shown_version = ipa_version
    build_id = ipa_fields.get("build_id") or _caption_id(evid)
    adam_id = ipa_fields.get("adam_id") or _caption_id(adam)
    store = store_caption_fields(adam_id, shown_version, evid=build_id)
    return {
        "bundle_id": ipa_fields.get("bundle_id") or str(bundle_id or "").strip(),
        "version": shown_version if shown_version != "TestFlight beta" else (ipa_version or shown_version),
        "build_number": ipa_fields.get("build_number") or "",
        "build_id": build_id or store.get("build_id") or "",
        "release_date": store.get("release_date") or "",
        "expiration_date": ipa_fields.get("expiration_date") or "",
    }


def result_card_caption(
    *,
    bundle_id: str,
    version: str,
    min_os: str,
    store_url: str,
    elapsed_s: float | None = None,
    platform: str = "",
    premium: bool = False,
    patched: bool = False,
    build_number: str = "",
    build_id: str = "",
    release_date: str = "",
    expiration_date: str = "",
    added: list[str] | None = None,
) -> str:
    """Flat English IPA card. No emoji and no markup."""
    del min_os, store_url, platform, premium
    lines: list[str] = []
    if bundle_id:
        lines.append(f"Bundle ID: {bundle_id}")
    if version:
        lines.append(f"Version: {version}")
    if build_number:
        lines.append(f"Build number: {build_number}")
    if build_id:
        lines.append(f"Build ID: {build_id}")
    if release_date:
        lines.append(f"Release date: {release_date}")
    if expiration_date:
        lines.append(f"Expiration date: {expiration_date}")
    if elapsed_s is not None:
        lines.append(f"Time: {format_duration(elapsed_s)}")
    lines.append("Patched: yes" if patched else "Patched: no")
    if patched:
        for name in added or []:
            clean = str(name or "").strip()
            if clean:
                lines.append(clean)
    return "\n".join(lines)


def build_result_caption(
    *,
    bundle_id: str = "",
    version: str = "",
    min_os: str = "",
    store_url: str = "",
    elapsed_s: float | None = None,
    platform: str = "",
    premium: bool = False,
    patched: bool = False,
    ipa: Path | None = None,
    adam: str = "",
    evid: str = "",
    added: list[str] | None = None,
) -> str:
    """Caption for a delivered IPA, filled from the package when it is available."""
    fields = card_caption_fields(
        ipa=ipa,
        bundle_id=bundle_id,
        version=version,
        adam=adam,
        evid=evid,
    )
    return result_card_caption(
        bundle_id=fields["bundle_id"],
        version=fields["version"],
        min_os=min_os,
        store_url=store_url,
        elapsed_s=elapsed_s,
        platform=platform,
        premium=premium,
        patched=patched,
        build_number=fields["build_number"],
        build_id=fields["build_id"],
        release_date=fields["release_date"],
        expiration_date=fields["expiration_date"],
        added=added,
    )


def open_decrypt_mode() -> bool:
    """When set, skip VIP upsell. Decrypt quotas still apply."""
    raw = (os.environ.get("STORE_BOT_OPEN") or "").strip().lower()
    return raw in ("1", "true", "yes", "on")


def tweak_it_url(message_id: int = 0) -> str:
    """Open the bot so it can add acquired dylibs to this app post's IPA."""
    mid = int(message_id or 0)
    if mid <= 0:
        return ""
    patch = patch_help_url(mid)
    if "t.me/" in patch:
        base = patch.split("?", 1)[0].rstrip("/")
        return f"{base}?start=tw_{mid}"
    return f"https://t.me/FairDumpBot?start=tw_{mid}"


def patch_help_url(message_id: int = 0) -> str:
    """Open the bot so it can put the patch dylib into this app post's IPA."""
    raw = (os.environ.get("STORE_BOT_PATCH_HELP_URL") or "").strip()
    if raw.lower() in ("0", "off", "false", "none"):
        return ""
    bare = raw.rstrip("/")
    if not raw or bare in ("https://t.me/FairDumpBot", "http://t.me/FairDumpBot"):
        mid = int(message_id or 0)
        if mid > 0:
            return f"https://t.me/FairDumpBot?start=ph_{mid}"
        return "https://t.me/FairDumpBot?start=patchhelp"
    return raw


def _channel_app_identity(message_id: int, root: Path | None = None) -> tuple[str, str]:
    """App name and bundle id for a channel post, from the cache or the IPA."""
    if root is None:
        raw = (os.environ.get("STORE_BOT_DIR") or "").strip()
        root = Path(raw) if raw else None
    card = channel_cache.row_for_message(int(message_id or 0), root=root) or {}
    title = str(card.get("trackName") or "").strip()
    bundle_id = str(card.get("bundleId") or "").strip()
    if bundle_id:
        return title, bundle_id
    if root is None:
        return title, bundle_id
    source = _local_channel_ipa(int(message_id), Path(root))
    if source is None:
        return title, bundle_id
    fields = ipa_caption_fields(source)
    bundle_id = str(fields.get("bundle_id") or "").strip()
    return title, bundle_id


def _local_channel_ipa(message_id: int, root: Path) -> Path | None:
    from .channel_site import ingest_root

    mid = int(message_id)
    ingest = ingest_root()
    if ingest is not None:
        files = ingest / "files"
        if files.is_dir():
            matches = sorted(files.glob(f"*_{mid}_*.ipa"))
            if matches:
                return matches[0]
    dest = Path(root) / "patch-help" / "ipas" / f"{mid}.ipa"
    return dest if dest.is_file() else None


def message_has_tweak_sets(message_id: int, root: Path | None = None) -> bool:
    """True when the dylib library has acquired sets for this channel post's app."""
    from . import tweak_sets

    title, bundle_id = _channel_app_identity(message_id, root)
    if not title and not bundle_id:
        return False
    return bool(tweak_sets.sets_for_app(title, bundle_id))


def result_card_keyboard(
    *,
    store_url: str = "",
    log_id: str = "",
    premium: bool = False,
    patch_message_id: int = 0,
    show_tweak: bool | None = None,
    data_root: Path | None = None,
) -> dict:
    patch = patch_help_url(patch_message_id)
    if show_tweak is None:
        show_tweak = bool(patch_message_id) and message_has_tweak_sets(patch_message_id, data_root)
    tweak = tweak_it_url(patch_message_id) if show_tweak else ""
    row: list[dict] = []
    if patch:
        if premium:
            row.append(tg_status.premium_button("Patch Help", emoji="spark", style="primary", url=patch))
        else:
            row.append({"text": "✨ Patch Help", "url": patch, "style": "primary"})
    if tweak:
        if premium:
            row.append(tg_status.premium_button("Tweak it", emoji="spark", style="primary", url=tweak))
        else:
            row.append({"text": "✨ Tweak it", "url": tweak, "style": "primary"})
    token = "".join(ch for ch in str(log_id or "") if ch.isalnum())[:24] or "none"
    diagnostics = f"https://fairdump.com/diagnostics?log={token}" if token != "none" else ""
    logs: dict
    if diagnostics:
        if premium:
            logs = tg_status.premium_button("Logs", emoji="note", style="success", url=diagnostics)
        else:
            logs = {"text": "Logs", "url": diagnostics, "style": "success"}
    elif premium:
        logs = tg_status.premium_button("Logs", emoji="note", style="success", callback_data="log:none")
    else:
        logs = {"text": "Logs", "callback_data": "log:none", "style": "success"}
    if tweak:
        return {"inline_keyboard": [row, [logs]] if row else [[logs]]}
    row.append(logs)
    return {"inline_keyboard": [row]}


def _decrypt_log_path(root: Path, log_id: str) -> Path:
    token = "".join(ch for ch in str(log_id or "") if ch.isalnum())[:24]
    return Path(root) / "decrypt-logs" / f"{token}.txt"


def fetch_device_decrypt_log(job_id: str) -> str:
    """Phone FairPlay lines stored on the decrypt job."""
    job_id = str(job_id or "").strip()
    if not job_id.startswith("job_"):
        return ""
    from . import api

    try:
        payload = api.get_decrypt_job(job_id)
    except Exception:
        return ""
    job = payload.get("job") if isinstance(payload, dict) else None
    if not isinstance(job, dict):
        return ""
    lines = []
    for row in job.get("logs") or []:
        if not isinstance(row, dict):
            continue
        message = str(row.get("message") or "").strip()
        if message:
            lines.append(message)
    return "\n".join(lines)


_LOG_JOB = re.compile(r"job_[A-Za-z0-9]+")
_LOG_DEVICE = re.compile(r"\b(?:FD|IL|DB|AS|UNL)-[A-Z0-9]+(?:-[A-Z0-9]+)+\b", re.I)
_LOG_CONTAINER = re.compile(r"(?:/private)?/var/mobile/Containers/\S+|/var/containers/Bundle/Application/\S+", re.I)
_LOG_DIAG = re.compile(r"^(?:📈|🐢|📄|🧬|🧾|📱)\s")
_LOG_SYMBOLS = re.compile(r"[\U0001F300-\U0001FAFF\u2300-\u23FF\u2600-\u27BF\uFE0F▸]+")
_LOG_SUMMARY = re.compile(
    r"(?: · Total )|(?:^\d+ decrypted\b)|(?: of (?:decrypt|job) total\b)|"
    r"(?:^(?:Store|Extract|SINF|FairPlay|Verify|Pack|Upload|VPS pull) \d)|"
    r"(?:^\S+ (?:MB|KB|GB) (?:->|→) )"
)


def redact_decrypt_log(text: str) -> str:
    """Drop job ids, device ids, container paths, and the old diagnostics footer."""
    out = []
    seen = set()
    for raw in str(text or "").splitlines():
        line = raw.strip()
        if not line or line.startswith("job:") or line == "— diagnostics —" or _LOG_DIAG.match(line):
            continue
        line = _LOG_JOB.sub("[job]", line)
        line = _LOG_DEVICE.sub("[device]", line)
        line = _LOG_CONTAINER.sub("[container]", line)
        line = _LOG_SYMBOLS.sub("", line)
        line = line.replace("→", "->")
        line = re.sub(r"\s+", " ", line).strip()
        if not line:
            continue
        if _LOG_SUMMARY.search(line) and line in seen:
            continue
        if _LOG_SUMMARY.search(line):
            seen.add(line)
        out.append(line)
    return "\n".join(out)


def save_decrypt_log(root: Path, text: str, job_id: str = "") -> str:
    log_id = secrets.token_hex(8)
    path = _decrypt_log_path(root, log_id)
    path.parent.mkdir(parents=True, exist_ok=True)
    device = fetch_device_decrypt_log(job_id)
    body = device or str(text or "").strip()
    header = f"job:{job_id}\n" if str(job_id or "").startswith("job_") else ""
    path.write_text(header + body + "\n", encoding="utf-8")
    return log_id


def load_decrypt_log(root: Path, log_id: str) -> str:
    path = _decrypt_log_path(root, log_id)
    try:
        raw = path.read_text(encoding="utf-8").strip()
    except OSError:
        return ""
    job_id = ""
    body = raw
    if raw.startswith("job:"):
        first, _, rest = raw.partition("\n")
        job_id = first.split(":", 1)[1].strip()
        body = rest.strip()
    fresh = fetch_device_decrypt_log(job_id) if job_id else ""
    return redact_decrypt_log(fresh or body)


def normalize_version(value: str) -> str:
    """Drop a leading v so catalog labels like v3.1.8 match the IPA version."""
    text = str(value or "").strip()
    if len(text) > 1 and text[0] in "vV" and (text[1].isdigit() or text[1] == "."):
        return text[1:]
    return text


def versions_match(left: str, right: str) -> bool:
    return bool(normalize_version(left)) and normalize_version(left) == normalize_version(right)


def packed_store_version(value: str) -> str:
    """Encode a dotted store version the way some apps write CFBundleShortVersionString.

    Tripo AI lists 2.11.0 on the App Store and ships 21100 inside the IPA.
    """
    parts = normalize_version(value).split(".")
    if len(parts) < 2 or not all(part.isdigit() for part in parts):
        return ""
    return parts[0] + "".join(part.zfill(2) for part in parts[1:])


def versions_compatible(left: str, right: str) -> bool:
    """True when two labels name the same build, including a packed short version."""
    if versions_match(left, right):
        return True
    got = normalize_version(left)
    wanted = normalize_version(right)
    if not got or not wanted:
        return False
    if got.isdigit() and got == packed_store_version(wanted):
        return True
    if wanted.isdigit() and wanted == packed_store_version(got):
        return True
    return False


def downloaded_ipa_matches(path: Path, version: str, version_id: str = "") -> bool:
    """Accept the IPA when its store build id or marketing version matches the request."""
    fields = ipa_caption_fields(path)
    want_evid = "".join(ch for ch in str(version_id or "") if ch.isdigit())
    got_evid = str(fields.get("build_id") or "").strip()
    if want_evid and got_evid and want_evid == got_evid:
        return True
    ipa_version = str(fields.get("version") or "").strip() or phone_decrypt._ipa_version(path)
    wanted = str(version or "").strip()
    if not ipa_version or not wanted:
        return True
    return versions_compatible(ipa_version, wanted)


def format_duration(seconds: float) -> str:
    """Human total elapsed time for the final Telegram summary."""
    total = max(0, int(round(float(seconds or 0))))
    if total < 60:
        return f"{total}s"
    minutes, secs = divmod(total, 60)
    if minutes < 60:
        return f"{minutes}m {secs}s"
    hours, minutes = divmod(minutes, 60)
    return f"{hours}h {minutes}m {secs}s"


def _format_quota_bytes(size_bytes: int) -> str:
    n = max(0, int(size_bytes or 0))
    if n >= 1024 * 1024 * 1024:
        gb = n / (1024 * 1024 * 1024)
        label = f"{gb:.1f}".rstrip("0").rstrip(".")
        return f"{label} GB"
    if n >= 1024 * 1024:
        return f"{n / (1024 * 1024):.0f} MB"
    if n >= 1024:
        return f"{n / 1024:.0f} KB"
    return f"{n} B"


def lookup_app_versions(adam: str, *, country: str = "us", limit: int = 40) -> list[dict]:
    """App Store version history (same source as the in-app version picker)."""
    from . import api

    adam_digits = "".join(ch for ch in str(adam or "") if ch.isdigit())
    if not adam_digits:
        return []
    try:
        payload = api.store_versions(adam_digits, country=(country or "us").lower())
    except Exception:
        return []
    rows = payload.get("versions") if isinstance(payload, dict) else None
    if not isinstance(rows, list):
        return []
    out: list[dict] = []
    seen: set[str] = set()
    for raw in rows:
        if not isinstance(raw, dict):
            continue
        label = str(
            raw.get("versionString") or raw.get("version") or raw.get("bundleVersion") or ""
        ).strip()
        evid = str(
            raw.get("versionId")
            or raw.get("evid")
            or raw.get("externalId")
            or raw.get("id")
            or ""
        ).strip()
        key = f"{label}|{evid}"
        if not label or key in seen:
            continue
        seen.add(key)
        out.append({"versionString": label, "versionId": evid})
        if len(out) >= max(1, int(limit)):
            break
    return out


def format_versions_block(
    versions: list[dict],
    *,
    delivered: str = "",
    limit: int = 12,
) -> str:
    """Match the app’s “N Versions Available” list for Telegram captions."""
    rows = [v for v in versions if isinstance(v, dict) and v.get("versionString")]
    if not rows:
        return ""
    delivered_s = str(delivered or "").strip()
    lines = [f"{len(rows)} Versions Available"]
    for idx, row in enumerate(rows[: max(1, int(limit))]):
        label = str(row.get("versionString") or "").strip()
        is_delivered = bool(delivered_s) and label == delivered_s
        is_current = (not delivered_s and idx == 0) or is_delivered
        lines.append(f"• v{label}{' ★' if is_current else ''}")
    leftover = len(rows) - min(len(rows), max(1, int(limit)))
    if leftover > 0:
        lines.append(f"• … +{leftover} more")
    return "\n".join(lines)


VERSION_PAGE_SIZE = 6


def _platform_callback_code(platform: str) -> str:
    plat = str(platform or "iphone").strip().lower()
    if plat == "appletv":
        return "t"
    if plat == "visionos":
        return "x"
    if plat == "ipad":
        return "d"
    if plat == "watchos":
        return "w"
    return ""


def _platform_from_callback_code(code: str) -> str:
    if code == "t":
        return "appletv"
    if code == "x":
        return "visionos"
    if code == "d":
        return "ipad"
    if code == "w":
        return "watchos"
    return "iphone"


def version_pick_callback_data(
    *,
    adam: str,
    country: str,
    version_id: str,
    platform: str = "iphone",
) -> str:
    """Compact callback_data for a version button (Telegram ≤64 bytes)."""
    adam_digits = "".join(ch for ch in str(adam or "") if ch.isdigit())
    cc = (store_accounts.normalize_country(country) or "US").upper()
    evid = "".join(ch for ch in str(version_id or "") if ch.isdigit())
    data = f"v:{adam_digits}:{cc}:{evid}"
    code = _platform_callback_code(platform)
    if code:
        data = f"{data}:{code}"
    return data[:64]


def version_page_callback_data(
    *,
    adam: str,
    country: str,
    page: int,
    platform: str = "iphone",
) -> str:
    """Compact callback_data for version-list pagination."""
    adam_digits = "".join(ch for ch in str(adam or "") if ch.isdigit())
    cc = (store_accounts.normalize_country(country) or "US").upper()
    page_n = max(0, int(page))
    data = f"p:{adam_digits}:{cc}:{page_n}"
    code = _platform_callback_code(platform)
    if code:
        data = f"{data}:{code}"
    return data[:64]


def parse_version_pick_callback(data: str) -> tuple[str, str, str, str] | None:
    """Parse ``v:{adam}:{CC}:{evid}`` callback payloads."""
    raw = str(data or "").strip()
    if not raw.startswith("v:"):
        return None
    parts = raw.split(":")
    if len(parts) not in (4, 5):
        return None
    _, adam, country, evid = parts[:4]
    adam_digits = "".join(ch for ch in adam if ch.isdigit())
    evid_digits = "".join(ch for ch in evid if ch.isdigit())
    cc = store_accounts.normalize_country(country) or ""
    if not adam_digits or not evid_digits or not cc:
        return None
    platform = _platform_from_callback_code(parts[4] if len(parts) == 5 else "")
    return adam_digits, cc, evid_digits, platform


def parse_version_page_callback(data: str) -> tuple[str, str, int, str] | None:
    """Parse ``p:{adam}:{CC}:{page}`` callback payloads."""
    raw = str(data or "").strip()
    if not raw.startswith("p:"):
        return None
    parts = raw.split(":")
    if len(parts) not in (4, 5):
        return None
    _, adam, country, page_s = parts[:4]
    adam_digits = "".join(ch for ch in adam if ch.isdigit())
    cc = store_accounts.normalize_country(country) or ""
    if not adam_digits or not cc or not str(page_s).isdigit():
        return None
    platform = _platform_from_callback_code(parts[4] if len(parts) == 5 else "")
    return adam_digits, cc, int(page_s), platform


def version_picker_keyboard(
    versions: list[dict],
    *,
    adam: str,
    country: str,
    page: int = 0,
    page_size: int = VERSION_PAGE_SIZE,
    platform: str = "iphone",
) -> dict:
    """Inline keyboard: up to ``page_size`` versions + Next/Prev when needed."""
    clean: list[dict] = []
    for row in versions:
        if not isinstance(row, dict):
            continue
        label = str(row.get("versionString") or "").strip()
        evid = str(row.get("versionId") or "").strip()
        if label and evid:
            clean.append({"versionString": label, "versionId": evid})
    size = max(1, int(page_size))
    total = len(clean)
    pages = max(1, (total + size - 1) // size) if total else 1
    page_n = max(0, min(int(page), pages - 1))
    start = page_n * size
    chunk = clean[start : start + size]

    rows: list[list[dict]] = []
    for offset, row in enumerate(chunk):
        global_idx = start + offset
        label = str(row["versionString"])
        evid = str(row["versionId"])
        star = " ★" if global_idx == 0 else ""
        text = f"v{label}{star}"
        if len(text) > 64:
            text = text[:61] + "…"
        rows.append([
            {
                "text": text,
                "callback_data": version_pick_callback_data(
                    adam=adam,
                    country=country,
                    version_id=evid,
                    platform=platform,
                ),
            }
        ])

    if pages > 1:
        nav: list[dict] = []
        if page_n > 0:
            nav.append({
                "text": "‹ Prev",
                "callback_data": version_page_callback_data(
                    adam=adam, country=country, page=page_n - 1, platform=platform
                ),
            })
        nav.append({"text": f"{page_n + 1}/{pages}", "callback_data": "p:noop"})
        if page_n < pages - 1:
            nav.append({
                "text": "Next ›",
                "callback_data": version_page_callback_data(
                    adam=adam, country=country, page=page_n + 1, platform=platform
                ),
            })
        rows.append(nav)
    return {"inline_keyboard": rows}


def version_picker_caption(
    *,
    title: str,
    versions: list[dict],
    page: int = 0,
    page_size: int = VERSION_PAGE_SIZE,
) -> str:
    total = len([v for v in versions if isinstance(v, dict) and v.get("versionString")])
    size = max(1, int(page_size))
    pages = max(1, (total + size - 1) // size) if total else 1
    page_n = max(0, min(int(page), pages - 1))
    latest = ""
    for row in versions:
        if isinstance(row, dict) and row.get("versionString"):
            latest = str(row.get("versionString") or "").strip()
            break
    lines = [
        (title or "").strip() or "App",
        f"Pick a version ({total} available"
        + (f", latest v{latest}" if latest else "")
        + "):",
    ]
    if pages > 1:
        lines.append(f"Page {page_n + 1}/{pages}")
    return "\n".join(lines)


def lookup_app_card(adam: str, country: str) -> dict:
    """Best-effort App Store card (name + artwork + version history)."""
    from . import api

    try:
        data = api.store_search(adam, country=(country or "us").lower(), limit=1)
    except Exception:
        data = {}
    items = data.get("items") if isinstance(data, dict) else None
    want = "".join(ch for ch in str(adam or "") if ch.isdigit())
    matched = []
    if isinstance(items, list):
        for item in items:
            if isinstance(item, dict) and str(item.get("trackId") or "").strip() == want:
                matched.append(item)
    if not matched:
        from . import delisted

        meta = delisted.metadata_for_adam(adam, country=country)
        if not meta:
            return {}
        versions = lookup_app_versions(adam, country=country)
        current = str(meta.get("version") or "").strip()
        if not current and versions:
            current = str(versions[0].get("versionString") or "").strip()
        return {
            "trackName": str(meta.get("trackName") or adam).strip(),
            "bundleId": str(meta.get("bundleId") or "").strip(),
            "version": current,
            "minimumOsVersion": "",
            "trackViewUrl": f"https://apps.apple.com/app/id{adam}",
            "versions": versions,
            "artworkUrl": str(meta.get("artworkUrl") or "").strip(),
        }
    row = matched[0]
    versions = lookup_app_versions(adam, country=country)
    current = str(row.get("version") or "").strip()
    if not current and versions:
        current = str(versions[0].get("versionString") or "").strip()
    return {
        "trackName": str(row.get("trackName") or "").strip(),
        "bundleId": str(row.get("bundleId") or "").strip(),
        "version": current,
        "minimumOsVersion": str(row.get("minimumOsVersion") or "").strip(),
        "trackViewUrl": str(row.get("trackViewUrl") or "").strip(),
        "versions": versions,
        "artworkUrl": str(
            row.get("artworkUrl512")
            or row.get("artworkUrl100")
            or row.get("artworkUrl60")
            or ""
        ).strip(),
    }


def _png_chunks(data: bytes):
    pos = 8
    while pos + 8 <= len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        yield kind, body
        pos += 12 + length
        if kind == b"IEND":
            break


def cgbi_png_to_png(data: bytes) -> bytes:
    """Turn an iOS CgBI icon into a normal PNG Telegram can show."""
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        return b""
    parts = list(_png_chunks(data))
    if not any(kind == b"CgBI" for kind, _body in parts):
        return data
    ihdr = next((body for kind, body in parts if kind == b"IHDR"), b"")
    if len(ihdr) < 10:
        return b""
    width, height, bit_depth, color_type = struct.unpack(">IIBB", ihdr[:10])
    if bit_depth != 8 or color_type not in (2, 6) or width <= 0 or height <= 0:
        return b""
    try:
        raw = zlib.decompress(b"".join(body for kind, body in parts if kind == b"IDAT"), -15)
    except zlib.error:
        return b""
    bpp = 4 if color_type == 6 else 3
    stride = width * bpp
    if len(raw) < height * (stride + 1):
        return b""
    rows = []
    prev = bytearray(stride)
    offset = 0
    for _ in range(height):
        filt = raw[offset]
        scan = bytearray(raw[offset + 1:offset + 1 + stride])
        offset += stride + 1
        for i in range(stride):
            left = scan[i - bpp] if i >= bpp else 0
            up = prev[i]
            up_left = prev[i - bpp] if i >= bpp else 0
            if filt == 1:
                scan[i] = (scan[i] + left) & 255
            elif filt == 2:
                scan[i] = (scan[i] + up) & 255
            elif filt == 3:
                scan[i] = (scan[i] + ((left + up) // 2)) & 255
            elif filt == 4:
                estimate = left + up - up_left
                pa, pb, pc = abs(estimate - left), abs(estimate - up), abs(estimate - up_left)
                nearest = left if pa <= pb and pa <= pc else (up if pb <= pc else up_left)
                scan[i] = (scan[i] + nearest) & 255
            elif filt != 0:
                return b""
        if bpp == 4:
            for i in range(0, stride, 4):
                blue, green, red, alpha = scan[i:i + 4]
                if alpha and alpha != 255:
                    red = min(255, (red * 255) // alpha)
                    green = min(255, (green * 255) // alpha)
                    blue = min(255, (blue * 255) // alpha)
                scan[i:i + 4] = bytes((red, green, blue, alpha))
        else:
            for i in range(0, stride, 3):
                blue, green, red = scan[i:i + 3]
                scan[i:i + 3] = bytes((red, green, blue))
        rows.append(b"\x00" + bytes(scan))
        prev = scan

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")


def _primary_icon_pngs(archive: zipfile.ZipFile) -> list[str]:
    """Find the primary icon PNGs when the app does not ship an AppIcon file name."""
    stems = []
    for name in archive.namelist():
        if not (name.startswith("Payload/") and name.endswith(".app/Info.plist") and name.count("/") == 2):
            continue
        try:
            info = plistlib.loads(archive.read(name))
        except Exception:
            continue
        icons = info.get("CFBundleIcons") if isinstance(info, dict) else None
        primary = icons.get("CFBundlePrimaryIcon") if isinstance(icons, dict) else None
        files = primary.get("CFBundleIconFiles") if isinstance(primary, dict) else None
        if isinstance(files, list):
            stems.extend(str(item).strip() for item in files if str(item).strip())
        legacy = info.get("CFBundleIconFiles") if isinstance(info, dict) else None
        if isinstance(legacy, list):
            stems.extend(str(item).strip() for item in legacy if str(item).strip())
    if not stems:
        return []
    wanted = []
    for name in archive.namelist():
        if not (name.startswith("Payload/") and name.count("/") == 2 and name.lower().endswith(".png")):
            continue
        base = name.rsplit("/", 1)[-1]
        stem = base[:-4]
        if any(stem == item or stem.startswith(item + "@") or stem.startswith(item + "~") for item in stems):
            wanted.append(name)
    return wanted


def _lzfse_decompress(data: bytes) -> bytes:
    tool = shutil.which("lzfse") or "/usr/local/bin/lzfse"
    if not Path(tool).is_file() or not data:
        return b""
    with tempfile.TemporaryDirectory() as td:
        src = Path(td) / "in.bvx"
        dest = Path(td) / "out.raw"
        src.write_bytes(data)
        try:
            subprocess.run(
                [tool, "-decode", "-i", str(src), "-o", str(dest)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=20,
            )
        except (OSError, subprocess.SubprocessError):
            return b""
        try:
            return dest.read_bytes()
        except OSError:
            return b""


def _decode_car_chunk(compression: int, data: bytes) -> bytes:
    if compression == 0:
        return data
    if compression == 2:
        try:
            return zlib.decompress(data)
        except zlib.error:
            return b""
    if compression == 4:
        return _lzfse_decompress(data)
    return b""


def _car_payload_pixels(payload: bytes) -> tuple[int, bytes]:
    if len(payload) < 16 or payload[:4] != b"MLEC":
        return 0, b""
    version, compression, raw_len = struct.unpack_from("<3I", payload, 4)
    chunks: list[tuple[int, bytes]] = []
    pos = 16
    if version in (0, 2):
        decoded = _decode_car_chunk(compression, payload[pos:pos + raw_len])
        return (-1 if decoded else 0), decoded
    elif version in (1, 3):
        for _ in range(raw_len):
            if pos + 20 > len(payload):
                return 0, b""
            _tag, _a, _b, height, chunk_len = struct.unpack_from("<5I", payload, pos)
            pos += 20
            chunks.append((height, payload[pos:pos + chunk_len]))
            pos += chunk_len
    else:
        return 0, b""
    pixels = bytearray()
    rows = 0
    for height, chunk in chunks:
        decoded = _decode_car_chunk(compression, chunk)
        if not decoded:
            return 0, b""
        pixels.extend(decoded)
        rows += height
    return rows, bytes(pixels)


def _rgba_png(width: int, height: int, pixels: bytes, stride: int, encoding: bytes) -> bytes:
    if width <= 0 or height <= 0 or stride < width * 4 or len(pixels) < stride * height:
        return b""
    rows = []
    for y in range(height):
        row = bytearray(b"\x00")
        base = y * stride
        for x in range(width):
            sample = pixels[base + x * 4:base + x * 4 + 4]
            if encoding == b"ARGB":
                a, r, g, b = sample
            else:
                b, g, r, a = sample
            row.extend((r, g, b, a))
        rows.append(bytes(row))

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")


def car_icon_png(car: bytes) -> bytes:
    """Read the flattened app icon from a compiled Assets.car catalog."""
    if not car.startswith(b"BOMStore"):
        return b""
    best: tuple[int, bytes] | None = None
    idx = 0
    while True:
        pos = car.find(b"ISTC", idx)
        if pos < 0 or pos + 184 > len(car):
            break
        idx = pos + 4
        width, height, _scale = struct.unpack_from("<3I", car, pos + 12)
        encoding = car[pos + 24:pos + 28]
        name = car[pos + 40:pos + 168].split(b"\x00", 1)[0].decode("utf-8", "replace")
        tvl, _count, _zero, rendition_len = struct.unpack_from("<4I", car, pos + 168)
        if width < 40 or height < 40 or width != height or encoding not in (b"BGRA", b"ARGB"):
            continue
        tlv_blob = car[pos + 184:pos + 184 + tvl]
        stride = width * 4
        tlv_at = 0
        while tlv_at + 8 <= len(tlv_blob):
            tag, length = struct.unpack_from("<II", tlv_blob, tlv_at)
            body = tlv_blob[tlv_at + 8:tlv_at + 8 + length]
            if tag == 1007 and len(body) >= 4:
                stride = struct.unpack_from("<I", body, 0)[0] or stride
            tlv_at += 8 + length
        payload = car[pos + 184 + tvl:pos + 184 + tvl + rendition_len]
        rows, pixels = _car_payload_pixels(payload)
        if rows < 0 and stride:
            rows = len(pixels) // stride
        if rows != height:
            continue
        png = _rgba_png(width, height, pixels, stride, encoding)
        if len(png) < 64:
            continue
        score = width
        if name.startswith("ZZZZFlattenedImage"):
            score += 100000
        elif "appicon" in name.lower():
            score += 10000
        if best is None or score > best[0]:
            best = (score, png)
    return best[1] if best else b""


def _ipa_catalog_icon(archive: zipfile.ZipFile) -> bytes:
    names = [
        name for name in archive.namelist()
        if name.startswith("Payload/")
        and name.endswith(".app/Assets.car")
        and name.count("/") == 2
        and "__MACOSX" not in name
    ]
    for name in names:
        try:
            png = car_icon_png(archive.read(name))
        except (OSError, KeyError, struct.error, ValueError):
            png = b""
        if png:
            return png
    return b""


def ipa_icon_file(ipa: Path, dest: Path) -> Path | None:
    """Write the app icon from an IPA when the App Store card has no artwork."""
    try:
        with zipfile.ZipFile(ipa) as archive:
            names = [
                name for name in archive.namelist()
                if name.startswith("Payload/")
                and name.count("/") == 2
                and name.lower().endswith(".png")
                and "appicon" in name.rsplit("/", 1)[-1].lower()
                and "__MACOSX" not in name
            ]
            if not names:
                names = _primary_icon_pngs(archive)
            png = b""
            if names:
                names.sort(key=lambda name: archive.getinfo(name).file_size, reverse=True)
                png = cgbi_png_to_png(archive.read(names[0]))
            if len(png) < 64:
                png = _ipa_catalog_icon(archive)
    except (OSError, zipfile.BadZipFile, KeyError):
        return None
    if len(png) < 64:
        return None
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(png)
    return dest


def fetch_app_icon(url: str, dest: Path) -> Path | None:
    """Download artwork into ``dest``; return path on success."""
    raw = (url or "").strip()
    if not raw.startswith("http"):
        return None
    try:
        dest.parent.mkdir(parents=True, exist_ok=True)
        request = urllib.request.Request(
            raw,
            headers={"User-Agent": "delvek-store-bot", "Accept": "image/*"},
            method="GET",
        )
        with urllib.request.urlopen(request, timeout=20) as resp:
            data = resp.read()
        if len(data) < 64:
            return None
        dest.write_bytes(data)
        return dest
    except (urllib.error.URLError, TimeoutError, OSError):
        return None


def _chmod(path: Path, mode: int) -> None:
    try:
        os.chmod(path, mode)
    except OSError:
        pass


class SessionBook:
    """Per-chat UX state for adding operator Apple IDs. Never writes a password."""

    def __init__(self, root: Path):
        self.root = root
        self.root.mkdir(parents=True, exist_ok=True)
        _chmod(self.root, 0o700)
        self._lock = threading.Lock()
        self._step: dict[int, str] = {}
        self._email: dict[int, str] = {}
        self._country: dict[int, str] = {}
        self._otp: dict[int, queue.Queue[str]] = {}

    def path_for(self, chat_id: int) -> Path:
        return self.root / f"{int(chat_id)}.json"

    def save_session(self, chat_id: int, session: StoreSession) -> None:
        backend = ""
        if isinstance(session.raw, dict):
            backend = str(session.raw.get("backend") or "")
        if session.password_token == ipatool_fetch.IPATOOL_SESSION_TOKEN:
            backend = "ipatool"
        payload = {
            "email": session.email,
            "dsid": session.dsid,
            "passwordToken": session.password_token,
            "storeFront": session.store_front,
            "cookies": session.cookies,
            "pod": session.pod,
            "guid": session.guid,
            "backend": backend,
            "chatId": int(chat_id),
        }
        if any(k.lower() in ("password", "passwd") for k in payload):
            raise RuntimeError("refusing to store a password")
        dest = self.path_for(chat_id)
        tmp = dest.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload) + "\n", encoding="utf-8")
        _chmod(tmp, 0o600)
        tmp.replace(dest)
        _chmod(dest, 0o600)

    def load_session(self, chat_id: int) -> StoreSession | None:
        dest = self.path_for(chat_id)
        try:
            raw = json.loads(dest.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return None
        if not isinstance(raw, dict):
            return None
        email = str(raw.get("email") or "").strip()
        token = str(raw.get("passwordToken") or "").strip()
        dsid = str(raw.get("dsid") or "").strip()
        if not email or not token or not dsid:
            return None
        backend = str(raw.get("backend") or "")
        return StoreSession(
            email=email,
            dsid=dsid,
            password_token=token,
            store_front=str(raw.get("storeFront") or "143441-1,34"),
            cookies=str(raw.get("cookies") or ""),
            pod=str(raw.get("pod") or ""),
            guid=str(raw.get("guid") or ""),
            raw={
                "backend": backend,
                "chat_id": int(raw.get("chatId") or chat_id),
            },
        )

    def clear_session(self, chat_id: int) -> None:
        try:
            self.path_for(chat_id).unlink()
        except OSError:
            pass

    def step(self, chat_id: int) -> str:
        with self._lock:
            return self._step.get(chat_id, "")

    def set_step(
        self,
        chat_id: int,
        step: str,
        email: str | None = None,
        country: str | None = None,
    ) -> None:
        with self._lock:
            if step:
                self._step[chat_id] = step
            else:
                self._step.pop(chat_id, None)
            if email is not None:
                self._email[chat_id] = email
            if country is not None:
                self._country[chat_id] = country

    def take_email(self, chat_id: int) -> str:
        with self._lock:
            return self._email.get(chat_id, "")

    def take_country(self, chat_id: int) -> str:
        """Operator storefront override. Empty means auto-detect after Apple sign-in."""
        with self._lock:
            return self._country.get(chat_id, "")

    def arm_otp(self, chat_id: int) -> queue.Queue[str]:
        q: queue.Queue[str] = queue.Queue(maxsize=1)
        with self._lock:
            self._otp[chat_id] = q
            self._step[chat_id] = "otp"
        return q

    def submit_otp(self, chat_id: int, code: str) -> bool:
        with self._lock:
            q = self._otp.get(chat_id)
        if q is None:
            return False
        try:
            q.put_nowait(code)
        except queue.Full:
            return False
        return True

    def clear_otp(self, chat_id: int) -> None:
        with self._lock:
            self._otp.pop(chat_id, None)
            if self._step.get(chat_id) == "otp":
                self._step.pop(chat_id, None)


_DOWNLOAD_GATE: threading.Semaphore | None = None
_DOWNLOAD_GATE_LOCK = threading.Lock()


def _download_concurrency() -> int:
    raw = (os.environ.get("STORE_BOT_DOWNLOAD_CONCURRENCY") or "1").strip()
    try:
        return max(1, int(raw))
    except ValueError:
        return 1


def download_gate() -> threading.Semaphore:
    """Serialize App Store downloads so one VPS IP does not stampede Apple."""
    global _DOWNLOAD_GATE
    with _DOWNLOAD_GATE_LOCK:
        if _DOWNLOAD_GATE is None:
            _DOWNLOAD_GATE = threading.Semaphore(_download_concurrency())
        return _DOWNLOAD_GATE


def make_store_backend(data_root: Path) -> tuple[LoginFn, DownloadFn]:
    """Build account-pool login/download callables (ipatool SAP by default)."""
    root = Path(data_root)

    def login_fn(
        email: str,
        password: str,
        code: str = "",
        *,
        progress: Callable[[str], None] | None = None,
        otp_prompt: Callable[[], str] | None = None,
        chat_id: int | None = None,
        account_id: str | None = None,
        country: str = "US",
    ) -> StoreSession:
        prefer = (os.environ.get("STORE_BOT_STORE_BACKEND") or "ipatool").strip().lower()
        if prefer == "legacy":
            return store_login(
                email,
                password,
                code,
                progress=progress,
                otp_prompt=otp_prompt,
            )
        if not ipatool_fetch.available():
            raise StoreFetchError(
                "ipatool is required for VPS Store login (Apple rejects unsigned "
                "authenticate with HTTP 403). Install it with "
                "Tools/delvek-boot/scripts/install_ipatool.sh and set STORE_BOT_IPATOOL."
            )
        slug = account_id or store_accounts.account_slug(email)
        return ipatool_fetch.login(
            email,
            password,
            code,
            root=root,
            chat_id=chat_id,
            account_id=slug,
            country=country,
            progress=progress,
            otp_prompt=otp_prompt,
        )

    def download_fn(
        session: StoreSession,
        adam_id: str,
        dest: Path,
        progress: Callable[[str], None] | None,
        *,
        chat_id: int | None = None,
        account_id: str | None = None,
        version_id: str = "",
        platform: str = "",
    ) -> Path:
        evid = str(version_id or "").strip()
        gate = download_gate()
        gate.acquire()
        try:
            if ipatool_fetch.is_ipatool_session(session) and ipatool_fetch.available():
                return ipatool_fetch.download(
                    session,
                    adam_id,
                    dest,
                    root=root,
                    chat_id=chat_id,
                    account_id=account_id,
                    progress=progress,
                    external_version_id=evid,
                    platform=platform,
                )
            return download_ipa(session, adam_id, evid, dest, progress=progress)
        finally:
            gate.release()

    return login_fn, download_fn


class StoreBot:
    def __init__(
        self,
        book: SessionBook,
        emit: EmitFn | Callable[[Outgoing], None],
        *,
        login_fn: LoginFn | None = None,
        download_fn: DownloadFn | None = None,
        out_dir: Path | None = None,
        public_base: str = "",
        spawn: bool = True,
        data_root: Path | None = None,
    ):
        self.book = book
        self.emit = emit  # type: ignore[assignment]
        self.data_root = Path(
            data_root
            or os.environ.get("STORE_BOT_DIR")
            or (Path.home() / ".delvek-store-bot")
        )
        default_login, default_download = make_store_backend(self.data_root)
        self.login_fn = login_fn or default_login
        self.download_fn = download_fn or default_download
        self.out_dir = out_dir or (self.data_root / "out")
        self.out_dir.mkdir(parents=True, exist_ok=True)
        self.public_base = (public_base or "").rstrip("/")
        self.spawn = spawn
        self.pool = store_accounts.AccountPool(self.data_root)
        store_accounts.migrate_legacy_chat_sessions(self.data_root)
        self._picker_platform: dict[int, str] = {}
        self._lang: dict[int, str] = {}
        self._tweak_pick: dict[int, dict] = {}
        self._member_cache: dict[int, tuple[float, bool]] = {}
        self._version_cache: dict[tuple[str, str, str], tuple[float, list[dict]]] = {}
        self._load_version_cache()
        self.welcome_sticker = ""

    def _status_steps(self, chat: int) -> list[str]:
        if int(chat) & (1 << 62):
            return ["Download app", "Decrypt", "Send link"]
        return ["Download app", "Decrypt", "Upload"]

    def _deliver_detail(self, chat: int) -> str:
        if int(chat) & (1 << 62):
            return "Sending link…"
        return "Uploading…"

    def _operator_help_text(self) -> str:
        flow = (
            "Paste an apps.apple.com URL → pick a version → VPS downloads via "
            "our storefront Apple ID → phone FairPlay decrypts → VPS uploads.\n"
            if phone_decrypt.available()
            else "Paste an apps.apple.com URL → pick a version (no per-user /login).\n"
        )
        return (
            flow
            + "/accounts — list storefront Apple IDs (tap to delete)\n"
            + "/addaccount <CC> <email> — add an Apple ID (operator)\n"
            + "/removeaccount — delete via dropdown (or /removeaccount email)\n"
            + "/proxies — proxy pool status (sticky egress per Apple ID)\n"
            + "/setproxy <email> socks5://…|clear — bind egress IP\n"
            + "/worker — phone Website Decrypt Worker online/armed/busy\n"
            + "/fairid Fd-XXXXXX-XX — bind this chat to a phone FairiD\n"
            + "/unlinkfairid — clear this chat’s FairiD link\n"
            + "/safetylock — Apple ID login rate limits (anti-lock)\n"
            + "/cancel — abort add-account\n"
            + "/welcomehelp on|off — show operator commands on /start\n"
            + "/joingate — show channel membership, or /joingate on|off to preview the join screen"
        )

    def _lang_for(self, chat: int) -> str:
        return self._lang.get(chat) or "en"

    def _quota_usage(self, chat: int) -> tuple[int, int, int, int, int]:
        limit, window = bot_stats.decrypt_limit_config()
        used = bot_stats.decrypt_count_for_chat(
            chat, root=self.data_root, window_s=window or None
        )
        used_bytes = bot_stats.decrypt_bytes_for_chat(
            chat, root=self.data_root, window_s=window or None
        )
        return used, limit, used_bytes, bot_stats.decrypt_byte_limit(), window

    def _quota_line(self, chat: int, *, lang: str) -> str:
        used, limit, used_bytes, byte_limit, window = self._quota_usage(chat)
        hours = max(1, int(round(window / 3600))) if window else 24
        mark = tg_status.custom_emoji("quota")
        used_label = _format_quota_bytes(used_bytes)
        byte_label = _format_quota_bytes(byte_limit) if byte_limit else ""
        admin = store_accounts.is_admin_chat(chat)
        if lang == "zh":
            count = f"已用 {used}/{limit} 次解密" if limit > 0 else f"已解密 {used} 次"
            size = f"{used_label} / {byte_label}" if byte_limit else used_label
            extra = "管理员不限额。" if admin else f"每 {hours} 小时重置。"
            return f"{mark} {count}\n{size} · {extra}"
        count = f"Used {used}/{limit} decrypts" if limit > 0 else f"Used {used} decrypts"
        size = f"{used_label} / {byte_label}" if byte_limit else used_label
        extra = "Admin accounts are not capped." if admin else f"Resets every {hours} hours."
        return f"{mark} {count}\n{size} · {extra}"

    def _device_lines(self, *, lang: str) -> list[str]:
        heading = "设备" if lang == "zh" else "Devices"
        rows = (
            ("iphone", "iPhone"),
            ("ipad", "iPad"),
            ("tv", "Apple TV"),
            ("watch", "Apple Watch"),
            ("vision", "Vision Pro"),
        )
        lines = [heading]
        for key, label in rows:
            lines.append(f"{tg_status.custom_emoji(key)} {label}")
        return lines

    def _public_welcome_text(self, chat: int, *, joined: bool) -> str:
        lang = self._lang_for(chat)
        language = "中文" if lang == "zh" else "English"
        usa = "兼容 USA" if lang == "zh" else "Compatible with USA"
        brand = (os.environ.get("STORE_BOT_BRAND") or "FairDumpBot").lstrip("@").replace("_", " ")
        lines = [
            f"{tg_status.custom_emoji('spark')} {brand}",
            "",
            f"{tg_status.custom_emoji('language')} {language}",
            "",
        ]
        if self._join_debug_on(chat):
            lines.extend([
                "Join gate debug is on. Send /joingate off when finished.",
                "",
            ])
        if not joined:
            lines.extend([
                "⚠️ 使用前需要先加入频道" if lang == "zh" else "⚠️ You need to join the channel before using",
                "",
            ])
        lines.extend(self._device_lines(lang=lang))
        lines.extend([
            "",
            f"{tg_status.custom_emoji('usa')} {usa}",
            "",
        ])
        if lang == "zh":
            lines.extend([
                "• 发送 App Store 链接、App ID 或 Bundle ID",
                "",
                "这里只解密应用，不会破解；付费应用无法使用。",
            ])
            return "\n".join(lines)
        lines.extend([
            "• Send an App Store link, App ID or Bundle ID, then pick a version",
            "",
            "This only decrypts apps, it doesn't crack them; paid apps won't work.",
        ])
        return "\n".join(lines)

    def _welcome_keyboard(self, chat: int, *, joined: bool) -> dict:
        lang = self._lang_for(chat)
        quota = "我的额度" if lang == "zh" else "My quota"
        language = "Change language"
        rows = [[
            tg_status.premium_button(language, emoji="language", callback_data="m:lang"),
            tg_status.premium_button(quota, emoji="quota", style="primary", callback_data="m:quota"),
        ]]
        if not joined:
            invite = channel_invite_url()
            join_row = []
            if invite:
                join_row.append(tg_status.premium_button("Join channel", emoji="spark", style="success", url=invite))
            join_row.append(tg_status.premium_button("I've joined", emoji="done", callback_data="m:joined"))
            rows.append(join_row)
        return {"inline_keyboard": rows}

    def _join_debug_path(self) -> Path:
        return self.data_root / "join-gate-debug.json"

    def _join_debug_ids(self) -> set[int]:
        try:
            raw = json.loads(self._join_debug_path().read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return set()
        ids = raw.get("ids") if isinstance(raw, dict) else raw
        out: set[int] = set()
        if isinstance(ids, list):
            for item in ids:
                try:
                    out.add(int(item))
                except (TypeError, ValueError):
                    continue
        return out

    def _join_debug_on(self, chat: int) -> bool:
        return int(chat) in self._join_debug_ids()

    def _set_join_debug(self, chat: int, on: bool) -> None:
        ids = self._join_debug_ids()
        if on:
            ids.add(int(chat))
        else:
            ids.discard(int(chat))
        path = self._join_debug_path()
        path.write_text(json.dumps({"ids": sorted(ids)}) + "\n", encoding="utf-8")
        self._member_cache.pop(int(chat), None)

    def _emit_join_gate(self, chat: int, arg: str) -> None:
        if not store_accounts.is_admin_chat(chat):
            self.emit(Outgoing(chat, "Send an App Store link, App ID, or Bundle ID."))
            return
        choice = (arg or "").strip().lower()
        if choice in ("on", "1"):
            self._set_join_debug(chat, True)
            self.emit(Outgoing(
                chat,
                "Join gate debug is on. The bot will treat you as outside the channel. Send /joingate off to stop.",
            ))
            self._emit_welcome(chat, for_start=True)
            return
        if choice in ("off", "0"):
            self._set_join_debug(chat, False)
            self.emit(Outgoing(chat, "Join gate debug is off."))
            self._emit_welcome(chat, for_start=True)
            return
        inside = user_in_channel(chat) if join_required() else True
        debug = "on" if self._join_debug_on(chat) else "off"
        seen = "in the channel" if inside else "not in the channel"
        self.emit(Outgoing(
            chat,
            f"Channel check: {seen}. Join gate debug: {debug}.\n"
            "Send /joingate on to preview the join screen without leaving the channel.",
        ))

    def _member_ok(self, chat: int, *, refresh: bool = False, user_id: int = 0) -> bool:
        who = int(user_id or chat)
        if self._join_debug_on(who) or self._join_debug_on(chat):
            return False
        if not join_required():
            return True
        now = time.time()
        cached = self._member_cache.get(who)
        if not refresh and cached and now - cached[0] < 45:
            return cached[1]
        ok = user_in_channel(who)
        self._member_cache[who] = (now, ok)
        return ok

    def _require_channel(self, chat: int, user_id: int = 0) -> bool:
        if self._member_ok(chat, user_id=user_id):
            return True
        self._emit_welcome(chat, for_start=True)
        return False

    def _emit_welcome(self, chat: int, *, for_start: bool, sticker: bool = False) -> None:
        # Telegram /help lists operator commands for admins.
        # Discord /help stays on the public welcome, including for admins.
        # /start only lists operator commands when /welcomehelp on (default off).
        discord_chat = bool(int(chat) & (1 << 62))
        use_ops = (not discord_chat) and store_accounts.is_admin_chat(chat) and (
            (not for_start) or store_accounts.welcome_commands_enabled(self.data_root)
        )
        if use_ops:
            self.emit(Outgoing(chat, self._operator_help_text()))
            return
        if sticker and self.welcome_sticker and int(chat) > 0:
            self.emit(Outgoing(chat, sticker=self.welcome_sticker))
        joined = self._member_ok(chat)
        self.emit(Outgoing(
            chat,
            self._public_welcome_text(chat, joined=joined),
            parse_mode="HTML",
            reply_markup=self._welcome_keyboard(chat, joined=joined),
        ))

    def handle(self, msg: Incoming) -> None:
        text = normalize_bot_command(strip_bot_mention(msg.text or ""))
        chat = msg.chat_id
        who = int(msg.user_id or chat)
        if not text:
            return
        try:
            bot_stats.record_message(
                chat_id=chat,
                text=text,
                username=msg.username,
                first_name=msg.first_name,
                last_name=msg.last_name,
                root=self.data_root,
            )
        except Exception:
            pass
        step = self.book.step(chat)
        if step == "otp":
            self._on_otp(msg, text)
            return
        if step == "password":
            self._on_password(msg, text)
            return
        if step == "email":
            self._on_email(msg, text)
            return
        if step == "country":
            self._on_country(msg, text)
            return
        if step == "busy":
            cmd_now = text.split(" ", 1)[0].split("@", 1)[0].lower()
            if cmd_now not in ("/quota", "/myquota", "/start", "/help", "/joingate") and text not in (
                "I've joined",
                "My quota",
                "我的额度",
            ):
                self.emit(Outgoing(chat, "Still working on the last request."))
                return
        cmd, _, arg = text.partition(" ")
        cmd = cmd.split("@", 1)[0].lower()
        if cmd == "/start":
            # Deep-link from FairDump Settings: t.me/FairDumpBot?start=IL_XXXXXX_XX
            # Website Login: t.me/FairDumpBot?start=login_<code>
            payload = arg.strip()
            if not self._member_ok(chat, user_id=who):
                self._emit_welcome(chat, for_start=True)
                if payload.startswith("login_"):
                    self.emit(Outgoing(chat, "Join the channel, tap I've joined, then open the login link again."))
                return
            if payload.startswith("login_"):
                self._confirm_site_login(msg, payload[6:])
                return
            if payload.startswith("app_") and payload[4:].isdigit():
                self._offer_versions(chat, payload[4:], country="US", source_url=payload)
                return
            if payload.startswith("tv_") and payload[3:].isdigit():
                self._offer_versions(chat, payload[3:], country="US", source_url=payload, platform="appletv")
                return
            if payload.startswith("vision_") and payload[7:].isdigit():
                self._offer_versions(chat, payload[7:], country="US", source_url=payload, platform="visionos")
                return
            if payload == "patchhelp" or payload.startswith("ph_"):
                message_id = payload[3:] if payload.startswith("ph_") else ""
                self._run(lambda mid=message_id: self._patch_help_ipa(chat, mid))
                return
            if payload == "tweak" or payload.startswith("tw_"):
                message_id = payload[3:] if payload.startswith("tw_") else ""
                self._offer_tweak_sets(chat, message_id)
                return
            if payload:
                self._link_lore_from_payload(chat, payload)
            # Clean welcome by default. Admins can opt into listing operator
            # slash commands on /start via /welcomehelp on (or use /help).
            self._emit_welcome(chat, for_start=True, sticker=True)
            return
        if cmd == "/joingate":
            self._emit_join_gate(chat, arg)
            return
        if text in ("I've joined", "我已加入"):
            if self._member_ok(chat, refresh=True, user_id=who):
                self.emit(Outgoing(chat, "You're in. Send an App Store link, App ID, or Bundle ID."))
                self._emit_welcome(chat, for_start=True)
            else:
                self.emit(Outgoing(chat, "I still don't see you in the channel. Join, then tap I've joined."))
                self._emit_welcome(chat, for_start=True)
            return
        if not self._member_ok(chat, user_id=who):
            self._emit_welcome(chat, for_start=True)
            return
        if text in ("My quota", "我的额度"):
            self._emit_quota(chat)
            return
        if self.book.step(chat) == "version" and not cmd.startswith("/"):
            self.book.set_step(chat, "")
            query, version = split_query_version(text)
            self._start_named_version(chat, query, version, platform="iphone")
            return
        if cmd == "/help":
            self._emit_welcome(chat, for_start=False)
            return
        if cmd in ("/quota", "/myquota"):
            self._emit_quota(chat)
            return
        if cmd in ("/tv", "/vision", "/ipad", "/watch", "/tf"):
            platform = {"/tv": "appletv", "/vision": "visionos", "/ipad": "ipad", "/watch": "watchos", "/tf": "iphone"}[cmd]
            query, version = split_query_version(arg)
            if not query:
                self.emit(Outgoing(chat, f"Usage: {cmd} <App Store link, App ID, Bundle ID, or TestFlight link>"))
                return
            tf_platform = platform
            if cmd == "/tf" and re.search(r"(?:^|\s)(?:tv|tvos|appletv)(?:\s|$)", query, re.I):
                tf_platform = "appletv"
                query = re.sub(r"(?:^|\s)(?:tv|tvos|appletv)(?:\s|$)", " ", query, flags=re.I).strip()
            elif cmd == "/tf" and re.search(r"(?:^|\s)(?:vision|visionos)(?:\s|$)", query, re.I):
                tf_platform = "visionos"
                query = re.sub(r"(?:^|\s)(?:vision|visionos)(?:\s|$)", " ", query, flags=re.I).strip()
            invite = _TESTFLIGHT_RE.search(query)
            if cmd == "/tf" or invite:
                if not invite:
                    self.emit(Outgoing(chat, "Send a TestFlight invite link."))
                    return
                self._start_testflight(
                    chat,
                    invite.group(0),
                    platform=tf_platform,
                )
                return
            adam = resolve_store_adam(query)
            if not adam:
                self.emit(Outgoing(chat, "Could not find that app. Send an App Store link, App ID, Bundle ID, or TestFlight link."))
                return
            label = {"appletv": "tvOS", "visionos": "visionOS", "ipad": "iPadOS", "watchos": "watchOS"}.get(platform, "iOS")
            self.emit(Outgoing(chat, f"Listing {label} versions…"))
            self._offer_versions(
                chat,
                adam,
                country=extract_country_code(query),
                source_url=query,
                platform=platform,
            )
            return
        if cmd in ("/fairid", "/linkfairid", "/linklore", "/link", "/lore"):
            payload = arg.strip()
            if not payload:
                linked = store_accounts.get_lore_link(self.data_root, chat)
                if linked:
                    self.emit(Outgoing(
                        chat,
                        f"Linked FairiD: <code>{linked}</code>\n"
                        "Usage: /fairid Fd-XXXXXX-XX — or open the deep link from FairDump Settings.",
                        parse_mode="HTML",
                    ))
                else:
                    self.emit(Outgoing(
                        chat,
                        "No FairiD linked yet.\n"
                        "Usage: /fairid Fd-XXXXXX-XX — or tap Open bot in FairDump › Website decrypt.",
                    ))
                return
            self._link_lore_from_payload(chat, payload)
            return
        if cmd in ("/unlinkfairid", "/unlinklore", "/unlink"):
            if store_accounts.clear_lore_link(self.data_root, chat):
                self.emit(Outgoing(chat, "Cleared FairiD link for this chat."))
            else:
                self.emit(Outgoing(chat, "No FairiD was linked to this chat."))
            return
        if cmd == "/welcomehelp":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            flag = arg.strip().lower()
            if flag in ("on", "1", "true", "yes"):
                store_accounts.set_welcome_commands_enabled(self.data_root, True)
                self.emit(Outgoing(chat, "Welcome will list operator commands. /start to preview."))
            elif flag in ("off", "0", "false", "no"):
                store_accounts.set_welcome_commands_enabled(self.data_root, False)
                self.emit(Outgoing(chat, "Welcome commands hidden. Use /help when you need them."))
            else:
                on = store_accounts.welcome_commands_enabled(self.data_root)
                self.emit(Outgoing(
                    chat,
                    f"Welcome commands are {'on' if on else 'off'}. "
                    "Usage: /welcomehelp on|off",
                ))
            return
        if cmd == "/cancel":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            self.book.set_step(chat, "")
            self.book.clear_otp(chat)
            self.emit(Outgoing(chat, "Cancelled."))
            return
        if cmd in ("/accounts", "/whoami"):
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            accounts = self.pool.list_accounts()
            self.emit(Outgoing(
                chat,
                store_accounts.format_account_list(accounts),
                reply_markup=store_accounts.remove_account_keyboard(accounts),
            ))
            return
        if cmd == "/proxies":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            if arg.strip().lower() == "assign":
                n = self.pool.ensure_proxies_assigned()
                self.emit(Outgoing(
                    chat,
                    f"Assigned sticky proxies to {n} account(s).\n"
                    + store_accounts.format_proxy_status(
                        self.data_root, self.pool.list_accounts()
                    ),
                ))
                return
            self.emit(Outgoing(
                chat,
                store_accounts.format_proxy_status(
                    self.data_root, self.pool.list_accounts()
                ),
            ))
            return
        if cmd == "/setproxy":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            parts = [p for p in arg.split() if p]
            if len(parts) < 2 or "@" not in parts[0]:
                self.emit(Outgoing(
                    chat,
                    "Usage: /setproxy email@… socks5://user:pass@host:port\n"
                    "Or: /setproxy email@… clear",
                ))
                return
            email, proxy_arg = parts[0], parts[1]
            try:
                acc = self.pool.set_proxy(email, proxy_arg)
            except ValueError as e:
                self.emit(Outgoing(chat, str(e)))
                return
            if acc is None:
                self.emit(Outgoing(chat, f"No pool entry for {email}."))
                return
            self.emit(Outgoing(
                chat,
                f"Proxy for {acc.email}: {store_accounts.redact_proxy_url(acc.proxy)}",
            ))
            return
        if cmd == "/safetylock":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            self.emit(Outgoing(
                chat,
                store_accounts.format_login_safety(self.data_root)
                + "\n\nEnv: STORE_BOT_LOGIN_SAFETY, STORE_BOT_REQUIRE_PROXY, "
                "STORE_BOT_LOGIN_MIN_GAP_S, STORE_BOT_LOGIN_MAX_PER_HOUR, "
                "STORE_BOT_LOGIN_MAX_PER_DAY",
            ))
            return
        if cmd in ("/worker", "/workers", "/phone"):
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            linked = store_accounts.get_lore_link(self.data_root, chat)
            self.emit(Outgoing(chat, phone_decrypt.format_worker_status(linked or None)))
            return
        if cmd == "/removeaccount":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            email = arg.strip()
            if "@" in email:
                if self.pool.remove(email):
                    self.emit(Outgoing(chat, f"Removed {email} from the pool."))
                else:
                    self.emit(Outgoing(chat, f"No pool entry for {email}."))
                return
            accounts = self.pool.list_accounts()
            if not accounts:
                self.emit(Outgoing(chat, "No Apple IDs in the pool yet."))
                return
            self.emit(Outgoing(
                chat,
                "Delete which storefront Apple ID?",
                reply_markup=store_accounts.remove_account_keyboard(accounts),
            ))
            return
        if cmd in ("/addaccount", "/login"):
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            self._begin_add_account(chat, arg.strip())
            return
        # Legacy no-op: per-chat logout is unused with the shared pool.
        if cmd == "/logout":
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            self.book.clear_session(chat)
            self.book.set_step(chat, "")
            self.emit(Outgoing(
                chat,
                "Per-chat sessions are unused. Use /removeaccount to drop a pool Apple ID.",
            ))
            return
        invite = _TESTFLIGHT_RE.search(text)
        if invite:
            self._start_testflight(chat, invite.group(0), platform=platform_from_text(text))
            return
        adam = resolve_store_adam(text)
        if adam and (
            text.isdigit()
            or "apple.com" in text.lower()
            or _BUNDLE_RE.match(text)
        ):
            country = extract_country_code(text)
            self._offer_versions(
                chat,
                adam,
                country=country,
                source_url=text,
                platform=platform_from_text(text),
            )
            return
        if text and not text.startswith("/"):
            if self._offer_delisted(chat, text):
                return
        self.emit(Outgoing(chat, "Send an App Store link, App ID, Bundle ID, or delisted app name."))

    def handle_callback(self, msg: Incoming) -> None:
        """Handle inline version-picker taps and pagination."""
        chat = msg.chat_id
        who = int(msg.user_id or chat)
        data = str(msg.callback_data or "").strip()
        if data == "p:noop":
            return
        if data.startswith("log:"):
            self._send_decrypt_log(chat, who, data.split(":", 1)[1])
            return
        if data.startswith("tw:"):
            if not self._require_channel(chat, who):
                return
            self._on_tweak_callback(chat, data, msg.message_id)
            return
        if data == "m:joined":
            if self._member_ok(chat, refresh=True, user_id=who):
                self.emit(Outgoing(chat, "You're in. Send an App Store link, App ID, or Bundle ID."))
                self._emit_welcome(chat, for_start=True)
            else:
                self.emit(Outgoing(chat, "I still don't see you in the channel. Join, then tap I've joined."))
            return
        if data == "m:lang":
            self._lang[chat] = "en" if self._lang_for(chat) == "zh" else "zh"
            self._emit_welcome(chat, for_start=True)
            return
        if not self._require_channel(chat, who):
            return
        if data == "m:quota":
            self._emit_quota(chat, callback_query_id=msg.callback_query_id)
            return

        # Admin: delete pool Apple ID via /accounts or /removeaccount dropdown.
        if data == "ra:cancel":
            if msg.message_id:
                self.emit(Outgoing(chat, delete_message_id=msg.message_id))
            self.emit(Outgoing(chat, "Delete cancelled."))
            return
        if data.startswith("ra:") or data.startswith("rad:"):
            if not store_accounts.is_admin_chat(chat):
                self.emit(Outgoing(chat, "Send an App Store URL (no login needed)."))
                return
            if data.startswith("ra:") and not data.startswith("rad:"):
                account_id = data[3:].strip()
                acc = self.pool.get_by_id(account_id)
                if acc is None:
                    self.emit(Outgoing(chat, "That account is already gone."))
                    return
                self.emit(Outgoing(
                    chat,
                    f"Delete {acc.country} — {acc.email} from the pool?",
                    reply_markup=store_accounts.confirm_remove_account_keyboard(
                        acc.account_id
                    ),
                ))
                return
            account_id = data[4:].strip()
            acc = self.pool.get_by_id(account_id)
            if acc is None:
                self.emit(Outgoing(chat, "That account is already gone."))
                return
            if self.pool.remove(acc.email):
                if msg.message_id:
                    self.emit(Outgoing(chat, delete_message_id=msg.message_id))
                self.emit(Outgoing(
                    chat,
                    f"Removed {acc.email} ({acc.country}) from the pool.",
                ))
            else:
                self.emit(Outgoing(chat, f"No pool entry for {acc.email}."))
            return

        page_parsed = parse_version_page_callback(data)
        if page_parsed:
            adam, country, page, platform = page_parsed
            self._picker_platform[chat] = platform
            self._show_version_page(
                chat,
                adam,
                country=country,
                page=page,
                edit_message_id=msg.message_id or None,
                platform=platform,
            )
            return

        parsed = parse_version_pick_callback(data)
        if not parsed:
            self.emit(Outgoing(chat, "That version button expired — send the App Store URL again."))
            return
        if self.book.step(chat) == "busy":
            self.emit(Outgoing(chat, "Still working on the last request."))
            return
        adam, country, evid, platform = parsed
        self._picker_platform[chat] = platform
        # Picker goes away as soon as a version is chosen.
        if msg.message_id:
            self.emit(Outgoing(chat, delete_message_id=msg.message_id))
        # Resolve human version label from catalog when possible.
        versions = self._versions_for(adam, country=country, platform=platform)
        if not versions:
            versions = lookup_app_versions(adam, country=country)
        label = ""
        for row in versions:
            if str(row.get("versionId") or "") == evid:
                label = str(row.get("versionString") or "").strip()
                break
        self._start_download(
            chat,
            adam,
            country=country,
            version_id=evid,
            version_string=label,
            source_url="",
            platform=platform,
        )

    def _quota_popup(self, chat: int) -> str:
        used, limit, used_bytes, byte_limit, _window = self._quota_usage(chat)
        lang = self._lang_for(chat)
        if store_accounts.is_admin_chat(chat) or limit <= 0:
            left = "unlimited" if lang != "zh" else "不限"
            if lang == "zh":
                return f"今日剩余：{left}"
            return "Remaining today: unlimited."
        left = max(0, limit - used)
        if byte_limit > 0 and used_bytes >= byte_limit:
            left = 0
        if lang == "zh":
            return f"今日剩余：{left}/{limit} 个应用。"
        noun = "app" if left == 1 else "apps"
        return f"Remaining today: {left}/{limit} {noun}."

    def _emit_quota(self, chat: int, *, callback_query_id: str = "") -> None:
        if callback_query_id:
            self.emit(Outgoing(
                chat,
                callback_query_id=callback_query_id,
                callback_alert=self._quota_popup(chat),
            ))
            return
        lang = self._lang_for(chat)
        self.emit(Outgoing(chat, self._quota_line(chat, lang=lang), parse_mode="HTML"))

    def _version_cache_path(self) -> Path:
        return self.data_root / "version-cache.json"

    def _load_version_cache(self) -> None:
        try:
            raw = json.loads(self._version_cache_path().read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return
        if not isinstance(raw, dict):
            return
        now = time.time()
        for key, row in raw.items():
            if not isinstance(row, dict):
                continue
            parts = str(key).split("|")
            versions = row.get("versions")
            try:
                saved = float(row.get("at") or 0)
            except (TypeError, ValueError):
                continue
            if len(parts) != 3 or not isinstance(versions, list) or now - saved >= 15 * 60:
                continue
            self._version_cache[(parts[0], parts[1], parts[2])] = (saved, [item for item in versions if isinstance(item, dict)])

    def _remember_versions(self, cache_key: tuple[str, str, str], rows: list[dict]) -> None:
        if not rows:
            return
        self._version_cache[cache_key] = (time.time(), list(rows))
        payload = {
            "|".join(key): {"at": saved, "versions": versions}
            for key, (saved, versions) in self._version_cache.items()
            if time.time() - saved < 15 * 60
        }
        path = self._version_cache_path()
        try:
            path.write_text(json.dumps(payload) + "\n", encoding="utf-8")
        except OSError:
            pass

    def _versions_for(self, adam: str, *, country: str, platform: str) -> list[dict]:
        plat = platform or "iphone"
        cache_key = (str(adam), str(country or "us").lower(), plat)
        cached = self._version_cache.get(cache_key)
        if cached and time.time() - cached[0] < 15 * 60:
            return list(cached[1])
        if plat in ("", "iphone", "ios"):
            rows = lookup_app_versions(adam, country=country)
            if not rows:
                # Delisted apps drop out of the public history mirrors. An account
                # that already owns the app can still list its Store versions.
                accounts = self.pool.list_accounts()
                if accounts and ipatool_fetch.available():
                    rows = ipatool_fetch.list_versions(
                        adam,
                        root=self.data_root,
                        account_id=accounts[0].account_id,
                        platform="iphone",
                    )
            self._remember_versions(cache_key, rows)
            return rows
        accounts = self.pool.list_accounts()
        if not accounts or not ipatool_fetch.available():
            return []
        try:
            ipatool_fetch.purchase_license(
                adam,
                root=self.data_root,
                account_id=accounts[0].account_id,
                platform=plat,
            )
            rows = ipatool_fetch.list_versions(
                adam,
                root=self.data_root,
                account_id=accounts[0].account_id,
                platform=plat,
            )
            self._remember_versions(cache_key, rows)
            return rows
        except Exception:
            return []

    def _start_named_version(self, chat: int, query: str, version: str, *, platform: str) -> None:
        adam = resolve_store_adam(query)
        if not adam:
            self.emit(Outgoing(chat, "Could not find that app. Send an App Store link, App ID, or Bundle ID."))
            return
        if not version:
            self.emit(Outgoing(chat, "Send the App Store link, then pick a version."))
            return
        country = extract_country_code(query) or "US"
        versions = self._versions_for(adam, country=country, platform=platform)
        evid = ""
        label = version
        want = version.lstrip("vV")
        for row in versions:
            shown = str(row.get("versionString") or "").strip()
            if shown.lstrip("vV") == want or str(row.get("versionId") or "") == version:
                evid = str(row.get("versionId") or "").strip()
                label = shown or version
                break
        if versions and not evid:
            self.emit(Outgoing(chat, f"Version {version} was not found for that app."))
            return
        self._start_download(
            chat,
            adam,
            country=country,
            source_url=query,
            version_id=evid,
            version_string=label,
            platform=platform,
        )

    def _offer_delisted(self, chat: int, query: str) -> bool:
        from . import delisted

        matches = delisted.search_delisted(query)
        if not matches:
            return False
        if len(matches) == 1:
            adam = str(matches[0].get("trackId") or "")
            if not adam:
                return False
            self._offer_versions(chat, adam, country="US", source_url=query, platform="iphone")
            return True
        lines = ["Delisted apps:"]
        for row in matches[:8]:
            name = str(row.get("trackName") or "App")
            adam = str(row.get("trackId") or "")
            lines.append(f"{name} · {adam}")
        lines.append("Send the App ID to pick one.")
        self.emit(Outgoing(chat, "\n".join(lines)))
        return True

    def _offer_versions(
        self,
        chat: int,
        adam: str,
        *,
        country: str | None = None,
        source_url: str = "",
        platform: str = "iphone",
    ) -> None:
        candidates = self.pool.pick_for_country(country)
        # AppStoreCTL uses the device App Store account — no VPS pool required.
        if not candidates and ipadecrypt_fetch.decrypt_mode() != "appstorectl":
            self.emit(Outgoing(chat, self._no_pool_account_message(chat, country)))
            return
        cc = store_accounts.normalize_country(country) or (
            candidates[0].country if candidates else "US"
        )
        self._picker_platform[chat] = platform or "iphone"
        self._show_version_page(
            chat,
            adam,
            country=cc,
            page=0,
            source_url=source_url,
            platform=platform or "iphone",
        )

    def _show_version_page(
        self,
        chat: int,
        adam: str,
        *,
        country: str,
        page: int = 0,
        edit_message_id: int | None = None,
        source_url: str = "",
        platform: str = "iphone",
    ) -> None:
        cc = store_accounts.normalize_country(country) or "US"
        platform = platform or self._picker_platform.get(chat) or "iphone"
        card = lookup_app_card(adam, cc)
        versions = self._versions_for(adam, country=cc, platform=platform)
        if not versions and (platform or "iphone") in ("", "iphone", "ios"):
            versions = card.get("versions") if isinstance(card.get("versions"), list) else []
        if not versions and (platform or "iphone") in ("", "iphone", "ios"):
            versions = lookup_app_versions(adam, country=cc)
        if not versions:
            # No history — fall through to latest download.
            if not edit_message_id:
                self._start_download(chat, adam, country=cc, source_url=source_url, platform=platform)
            return
        title = str(card.get("trackName") or adam).strip() or adam
        label = _PLATFORM_LABEL.get(platform or "iphone")
        if label and platform not in ("", "iphone"):
            title = f"{title} · {label}"
        caption = version_picker_caption(
            title=title,
            versions=versions,
            page=page,
            page_size=VERSION_PAGE_SIZE,
        )
        keyboard = version_picker_keyboard(
            versions,
            adam=adam,
            country=cc,
            page=page,
            page_size=VERSION_PAGE_SIZE,
            platform=platform,
        )
        if not keyboard.get("inline_keyboard"):
            self._start_download(chat, adam, country=cc, source_url=source_url, platform=platform)
            return
        self.emit(Outgoing(
            chat,
            caption,
            reply_markup=keyboard,
            edit_message_id=edit_message_id,
        ))

    def _begin_add_account(self, chat: int, arg: str) -> None:
        blocked = store_accounts.check_login_safety(self.data_root)
        if blocked:
            self.emit(Outgoing(chat, blocked))
            return
        parts = [p for p in arg.split() if p]
        country = ""
        email = ""
        if len(parts) >= 2 and store_accounts.normalize_country(parts[0]):
            country = store_accounts.normalize_country(parts[0])
            email = parts[1]
        elif len(parts) == 1 and "@" in parts[0]:
            email = parts[0]
        elif len(parts) == 1 and store_accounts.normalize_country(parts[0]):
            country = store_accounts.normalize_country(parts[0])
        if email and "@" in email and " " not in email:
            self.book.set_step(chat, "password", email=email, country=country)
            if country:
                prompt = (
                    f"Send the password for {email} ({country}). "
                    "That message is deleted after sign-in."
                )
            else:
                prompt = (
                    f"Send the password for {email}. "
                    "Storefront is detected after sign-in. "
                    "That message is deleted after sign-in."
                )
            self.emit(Outgoing(chat, prompt))
            return
        if country and not email:
            self.book.set_step(chat, "email", country=country)
            self.emit(Outgoing(chat, f"Send the Apple ID email for storefront {country}."))
            return
        self.book.set_step(chat, "email", country="")
        self.emit(Outgoing(
            chat,
            "Send the Apple ID email (or /addaccount <CC> email@…). "
            "Storefront is detected after sign-in unless you pass <CC>.",
        ))

    def _on_email(self, msg: Incoming, text: str) -> None:
        email = text.strip()
        if "@" not in email or " " in email:
            self.emit(Outgoing(msg.chat_id, "That email doesn't look right. Send it again."))
            return
        country = self.book.take_country(msg.chat_id)
        self.book.set_step(msg.chat_id, "password", email=email, country=country)
        if country:
            prompt = (
                f"Send the password for {email} ({country}). "
                "That message is deleted after sign-in."
            )
        else:
            prompt = (
                f"Send the password for {email}. "
                "Storefront is detected after sign-in. "
                "That message is deleted after sign-in."
            )
        self.emit(Outgoing(msg.chat_id, prompt))

    def _on_country(self, msg: Incoming, text: str) -> None:
        cc = store_accounts.normalize_country(text)
        if not cc:
            self.emit(Outgoing(msg.chat_id, "Send a 2-letter country code (e.g. US, GB, JP)."))
            return
        email = self.book.take_email(msg.chat_id)
        self.book.set_step(msg.chat_id, "password", email=email, country=cc)
        self.emit(Outgoing(
            msg.chat_id,
            f"Send the password for {email} ({cc}). "
            "That message is deleted after sign-in.",
        ))

    def _on_password(self, msg: Incoming, password: str) -> None:
        chat = msg.chat_id
        email = self.book.take_email(chat)
        country = self.book.take_country(chat)
        blocked = store_accounts.check_login_safety(self.data_root)
        if blocked:
            self.book.set_step(chat, "")
            self.emit(Outgoing(
                chat,
                blocked,
                delete_message_id=msg.message_id,
            ))
            return
        self.book.set_step(chat, "busy")
        if country:
            signing = f"Signing in {email} for storefront {country}…"
        else:
            signing = f"Signing in {email} (detecting storefront)…"
        self.emit(Outgoing(
            chat,
            signing,
            delete_message_id=msg.message_id,
        ))
        if not email or not password:
            self.book.set_step(chat, "")
            self.emit(Outgoing(chat, "Missing Apple ID or password. Use /addaccount."))
            return
        self._run(lambda: self._add_account_worker(chat, email, password, country))

    def _on_otp(self, msg: Incoming, text: str) -> None:
        digits = "".join(ch for ch in text if ch.isdigit())
        self.emit(Outgoing(msg.chat_id, delete_message_id=msg.message_id))
        if len(digits) != 6:
            self.emit(Outgoing(msg.chat_id, "Send the 6-digit code."))
            return
        if not self.book.submit_otp(msg.chat_id, digits):
            self.emit(Outgoing(
                msg.chat_id,
                "No sign-in is waiting for a code. Use /addaccount.",
            ))

    def _add_account_worker(
        self,
        chat: int,
        email: str,
        password: str,
        country: str,
    ) -> None:
        def otp_prompt() -> str:
            q = self.book.arm_otp(chat)
            self.emit(Outgoing(
                chat,
                "Apple sent a code. Reply with the 6 digits.",
            ))
            try:
                return q.get(timeout=180)
            except queue.Empty:
                return ""

        try:
            blocked = store_accounts.check_login_safety(self.data_root)
            if blocked:
                self.emit(Outgoing(chat, blocked))
                return
            # Count the attempt before hitting Apple so a crash mid-2FA still
            # consumes the safety budget.
            store_accounts.record_login_attempt(self.data_root)
            slug = store_accounts.account_slug(email)
            login_country = store_accounts.normalize_country(country) or "US"
            try:
                session = self.login_fn(
                    email,
                    password,
                    "",
                    progress=None,
                    otp_prompt=otp_prompt,
                    chat_id=chat,
                    account_id=slug,
                    country=login_country,
                )
            except TypeError:
                session = self.login_fn(
                    email,
                    password,
                    "",
                    progress=None,
                    otp_prompt=otp_prompt,
                )
            final_country = store_accounts.resolve_account_country(
                explicit=country,
                store_front=session.store_front,
                fallback="US",
            )
            acc = self.pool.upsert(
                email=session.email,
                country=final_country,
                session=session,
            )
            self.emit(Outgoing(
                chat,
                f"Added {acc.email} for storefront {acc.country}. "
                "Paste an App Store URL anytime — no /login needed.",
            ))
        except Exception as e:
            self.emit(Outgoing(chat, f"Add account failed: {e}"))
        finally:
            self.book.clear_otp(chat)
            self.book.set_step(chat, "")

    def _phone_code_for(self, chat: int) -> str:
        """Working decrypt license for this chat (linked loreID, with API fallback)."""
        linked = store_accounts.get_lore_link(self.data_root, chat)
        code, _note = phone_decrypt.resolve_working_code(linked or None)
        return code

    def _linked_lore(self, chat: int) -> str:
        return store_accounts.get_lore_link(self.data_root, chat)

    def _note_download(
        self,
        chat: int,
        *,
        adam: str,
        ok: bool,
        started_at: float,
        detail: str = "",
        version: str = "",
        country: str = "",
        path: str = "",
        deliver: Path | None = None,
        size_bytes: int | None = None,
        lore_code: str = "",
        job_id: str = "",
        sha256: str = "",
        fail_reason: str = "",
        timeline: list | None = None,
    ) -> None:
        """Write a rich admin-console download event (duration, size, path, job)."""
        bytes_out = size_bytes
        if bytes_out is None and deliver is not None:
            try:
                if deliver.is_file():
                    bytes_out = int(deliver.stat().st_size)
            except OSError:
                bytes_out = None
        digest = (sha256 or "").strip().lower()
        if not digest and ok and deliver is not None:
            try:
                if deliver.is_file():
                    from .storefetch import sha256_file

                    digest = sha256_file(deliver)
            except Exception:
                digest = ""
        bot_stats.record_download(
            chat_id=chat,
            adam=adam,
            ok=ok,
            detail=detail,
            root=self.data_root,
            duration_s=max(0.0, time.time() - started_at),
            version=version,
            country=country,
            size_bytes=bytes_out,
            path=path,
            lore_code=lore_code,
            job_id=job_id,
            sha256=digest,
            fail_reason=fail_reason,
            timeline=timeline,
        )

    def _timeline_step(
        self,
        timeline: list,
        step: str,
        *,
        detail: str = "",
        ok: bool | None = None,
    ) -> None:
        row: dict = {
            "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "step": step,
            "detail": detail,
        }
        if ok is not None:
            row["ok"] = bool(ok)
        timeline.append(row)

    def _check_decrypt_quota(self, chat: int) -> bool:
        """Reject suspended / rate-limited chats. Admins bypass quota (not suspend)."""
        if bot_stats.is_suspended(chat, root=self.data_root):
            self.emit(Outgoing(
                chat,
                "This chat is suspended from Store downloads. Contact an operator.",
            ))
            return False
        if store_accounts.is_admin_chat(chat):
            return True
        allowed, used, limit = bot_stats.check_decrypt_limit(chat, root=self.data_root)
        if allowed:
            return True
        used_n, limit_n, used_bytes, byte_limit, window = self._quota_usage(chat)
        hours = max(1, int(round(window / 3600))) if window else 24
        lang = self._lang_for(chat)
        if byte_limit > 0 and used_bytes >= byte_limit and (limit_n <= 0 or used_n < limit_n):
            if lang == "zh":
                text = (
                    f"已用 {_format_quota_bytes(used_bytes)} / {_format_quota_bytes(byte_limit)}，"
                    f"{hours} 小时内不能再解密。"
                )
            else:
                text = (
                    f"Download limit reached ({_format_quota_bytes(used_bytes)} / "
                    f"{_format_quota_bytes(byte_limit)} in {hours} hours)."
                )
        elif lang == "zh":
            text = f"解密次数已用完（{used}/{limit}，{hours} 小时内）。请稍后再试。"
        else:
            text = f"Decrypt limit reached ({used}/{limit} in {hours} hours). Try again later."
        self.emit(Outgoing(chat, text))
        return False

    def _confirm_site_login(self, msg: Incoming, code: str) -> None:
        if not self._member_ok(msg.chat_id, refresh=True, user_id=msg.user_id or msg.chat_id):
            self._emit_welcome(msg.chat_id, for_start=True)
            self.emit(Outgoing(
                msg.chat_id,
                "Join the channel, tap I've joined, then open the login link again.",
            ))
            return
        ok = confirm_site_login(code, {
            "id": msg.chat_id,
            "username": msg.username,
            "first_name": msg.first_name,
        })
        if ok:
            who = ("@" + msg.username) if msg.username else (msg.first_name or "there")
            self.emit(Outgoing(
                msg.chat_id,
                f"Signed in to FairDump as {who}.\nReturn to the website — this page will finish login.",
            ))
            return
        self.emit(Outgoing(
            msg.chat_id,
            "That login link expired. Open Login on fairdump.com and try again.",
        ))

    def _link_lore_from_payload(self, chat: int, payload: str) -> None:
        try:
            code = store_accounts.set_lore_link(self.data_root, chat, payload)
        except ValueError:
            self.emit(Outgoing(
                chat,
                "Could not parse FairiD. Use Fd-XXXXXX-XX "
                "(or the deep link from FairDump › Website decrypt).",
            ))
            return
        note = (
            f"Linked FairiD <code>{code}</code> to this chat.\n"
            "Store downloads will FairPlay-decrypt on that phone when the "
            "Website decrypt worker is armed in FairDump."
        )
        if not phone_decrypt.api_accepts_code(code):
            note += (
                "\n\n⚠ Decrypt API did not accept this FairiD yet — "
                "open FairDump once so it can check in, then /worker."
            )
        self.emit(Outgoing(chat, note, parse_mode="HTML"))

    def _wants_phone_decrypt(self, chat: int | None = None) -> bool:
        mode = ipadecrypt_fetch.decrypt_mode()
        if mode == "off":
            return False
        if mode in ("phone", "auto", "appstorectl"):
            code = self._phone_code_for(chat) if chat is not None else phone_decrypt.as_code()
            return phone_decrypt.available(code)
        return False

    def _no_pool_account_message(self, chat: int, country: str | None) -> str:
        if not store_accounts.is_admin_chat(chat):
            return "Bot is warming up — try again shortly."
        accounts = self.pool.list_accounts()
        if not accounts:
            return "No storefront Apple IDs yet. Operator: /addaccount <CC> email@…"
        cooling = [a for a in accounts if a.cooling_down]
        if cooling and len(cooling) == len(accounts):
            return (
                "All pool Apple IDs are cooling down after Store failures "
                "(shared IP lock risk). Try again later, or /accounts."
            )
        cc = store_accounts.normalize_country(country) or "?"
        return (
            f"No ready Apple ID for storefront {cc} "
            "(others may be cooling down). Add one with /addaccount or wait."
        )

    def _start_testflight(self, chat: int, invite: str, *, platform: str = "iphone") -> None:
        """Join the invite on the phone and decrypt that TestFlight build."""
        if not self._check_decrypt_quota(chat):
            return
        phone_code = self._phone_code_for(chat)
        if not phone_decrypt.available(phone_code):
            self.emit(Outgoing(chat, "The decrypt phone is offline. TestFlight betas download on that phone."))
            return
        self.book.set_step(chat, "busy")
        self._run(lambda: self._testflight_worker(chat, invite, platform=platform, phone_code=phone_code))

    def _testflight_worker(self, chat: int, invite: str, *, platform: str, phone_code: str) -> None:
        started_at = time.time()
        name = "TestFlight beta"
        adam = ""
        invite_url = invite if invite.lower().startswith("http") else "https://" + invite
        try:
            req = urllib.request.Request(
                invite_url,
                headers={"User-Agent": "Mozilla/5.0", "Accept": "text/html"},
            )
            with urllib.request.urlopen(req, timeout=20) as resp:
                html = resp.read().decode("utf-8", errors="replace")
            name = _beta_name_from_testflight_html(html) or name
            for match in re.finditer(r"(?:/id|adamId(?:\"|')?\s*[:=]\s*(?:\"|')?)(\d{5,})", html):
                if match.group(1) != _TESTFLIGHT_APP_ID:
                    adam = match.group(1)
                    break
            if not adam:
                adam = _adam_from_beta_name(name)
        except Exception:
            adam = _adam_from_testflight(invite_url)
        if not str(adam or "").isdigit():
            code = re.search(r"join/([A-Za-z0-9]+)", invite_url, re.I)
            if code:
                adam = "tf-" + code.group(1)
        dest = self.out_dir / f"tf-{chat}-{int(started_at)}.ipa"
        status = tg_status.StatusPanel(chat, self.emit, steps=self._status_steps(chat))
        status.start(name)
        log_lines: list[str] = []

        def progress(line: str) -> None:
            text = str(line or "").strip()
            if text:
                log_lines.append(text)
            step, detail = tg_status.map_progress_to_step(line)
            if step is not None:
                status.set_step(step, detail=detail)
            elif detail:
                status.set_detail(detail)

        try:
            decrypt_meta: dict = {}
            deliver = phone_decrypt.decrypt(
                "",
                dest,
                progress=progress,
                track_name=name,
                version_id="testflight",
                version_string="TestFlight beta",
                decrypt_via="testflight",
                testflight_invite=invite if invite.lower().startswith("http") else "https://" + invite,
                platform=platform,
                code=phone_code or None,
                meta_out=decrypt_meta,
            )
            fp_job = str(decrypt_meta.get("jobId") or "")
            status.set_step(2, detail=self._deliver_detail(chat))
            card = lookup_app_card(adam, "US") if adam else {}
            if not card:
                card = {"trackName": name, "bundleId": "", "platform": platform}
            else:
                card["platform"] = platform
                if not str(card.get("trackName") or "").strip():
                    card["trackName"] = name
            card["testflightInvite"] = invite_url
            card["version"] = "TestFlight beta"
            if not str(card.get("bundleId") or "").strip():
                card["bundleId"] = _ipa_bundle_id(deliver)
            self._deliver(
                chat,
                deliver,
                started_at=started_at,
                adam=adam,
                country="US",
                card=card,
                log_id=save_decrypt_log(self.data_root, "\n".join(log_lines), fp_job),
            )
            status.finish(delete=True)
        except Exception as exc:
            status.fail(f"TestFlight decrypt failed: {exc}")
        finally:
            self.book.set_step(chat, "")

    def _start_download(
        self,
        chat: int,
        adam: str,
        *,
        country: str | None = None,
        source_url: str = "",
        version_id: str = "",
        version_string: str = "",
        platform: str = "iphone",
    ) -> None:
        if not self._check_decrypt_quota(chat):
            return
        candidates = self.pool.pick_for_country(country)
        if not candidates and ipadecrypt_fetch.decrypt_mode() != "appstorectl":
            self.emit(Outgoing(chat, self._no_pool_account_message(chat, country)))
            return
        self.book.set_step(chat, "busy")
        cc = store_accounts.normalize_country(country) or (
            candidates[0].country if candidates else "US"
        )
        evid = str(version_id or "").strip()
        vstr = str(version_string or "").strip()
        self._run(
            lambda: self._download_worker(
                chat,
                adam,
                country=cc,
                candidates=candidates,
                source_url=source_url,
                version_id=evid,
                version_string=vstr,
                platform=platform or "iphone",
            )
        )

    def _result_caption(
        self,
        *,
        deliver: Path,
        size: int,
        elapsed_s: float,
        app_name: str,
        version: str,
        link: str,
        too_large: bool,
        bundle_id: str = "",
        versions: list[dict] | None = None,
        platform: str = "",
    ) -> str:
        title = app_name or deliver.stem
        lines = [title]
        if platform:
            lines.append(platform)
        if bundle_id:
            lines.append(bundle_id)
        if version:
            lines.append(f"v{version}")
        versions_block = format_versions_block(
            versions or [],
            delivered=version,
            limit=12,
        )
        if versions_block:
            lines.append(versions_block)
        lines.append(f"{deliver.name} · {max(1, size // (1024 * 1024))} MB")
        lines.append(f"⏱ {format_duration(elapsed_s)}")
        if too_large:
            lines.append("File too large for Telegram attach — download link below.")
        if link:
            lines.append(link)
        caption = "\n".join(lines)
        # Telegram photo captions cap at 1024 characters.
        if len(caption) <= 1024:
            return caption
        versions_block = format_versions_block(
            versions or [],
            delivered=version,
            limit=6,
        )
        lines = [title]
        if platform:
            lines.append(platform)
        if bundle_id:
            lines.append(bundle_id)
        if version:
            lines.append(f"v{version}")
        if versions_block:
            lines.append(versions_block)
        lines.append(f"{deliver.name} · {max(1, size // (1024 * 1024))} MB")
        lines.append(f"⏱ {format_duration(elapsed_s)}")
        if too_large:
            lines.append("File too large for Telegram attach — download link below.")
        if link:
            lines.append(link)
        caption = "\n".join(lines)
        return caption[:1024]

    def _tweak_sets_keyboard(self, state: dict) -> dict:
        rows: list[list[dict]] = []
        open_index = int(state.get("open", -1))
        sets = state.get("sets") or []
        marked = state.get("marked") or set()
        from . import tweak_sets

        for index, row in enumerate(sets):
            if open_index >= 0 and open_index != index:
                continue
            rows.append([{"text": _button_text(tweak_sets.set_label(row)), "callback_data": f"tw:s:{index}"}])
            if open_index != index:
                continue
            for dylib_index, path in enumerate(row.get("dylibs") or []):
                mark = "☑" if dylib_index in marked else "☐"
                rows.append([{
                    "text": _button_text(f"{mark} {path.name}"),
                    "callback_data": f"tw:d:{dylib_index}",
                }])
            rows.append([{"text": "Tweak selected", "callback_data": "tw:go"}])
            rows.append([{"text": "Back", "callback_data": "tw:back"}])
        return {"inline_keyboard": rows}

    def _tweak_sets_text(self, state: dict) -> str:
        title = str(state.get("title") or "this app")
        open_index = int(state.get("open", -1))
        sets = state.get("sets") or []
        if open_index < 0 or open_index >= len(sets):
            return f"Choose a dylib set for {title}."
        from . import tweak_sets

        chosen = sets[open_index]
        return f"{tweak_sets.set_label(chosen)}\nMark the dylibs to add, then tap Tweak selected."

    def _offer_tweak_sets(self, chat: int, message_id: str, *, edit_message_id: int | None = None) -> None:
        from . import tweak_sets

        if not str(message_id or "").isdigit():
            self.emit(Outgoing(chat, "Tap Tweak it on the app message to choose dylibs for that IPA."))
            return
        mid = int(message_id)
        card = channel_cache.row_for_message(mid, root=self.data_root) or {}
        title = str(card.get("trackName") or "").strip()
        bundle_id = str(card.get("bundleId") or "").strip()
        if not title and not bundle_id:
            try:
                from . import patch_help

                source = patch_help.channel_ipa(mid, self.data_root)
                fields = ipa_caption_fields(source)
                bundle_id = str(fields.get("bundle_id") or "").strip()
            except Exception:
                bundle_id = ""
        sets = tweak_sets.sets_for_app(title, bundle_id)
        if not sets:
            self.emit(Outgoing(chat, "No acquired dylibs for this app name or bundle ID."))
            return
        state = {
            "message_id": mid,
            "title": title or bundle_id or "this app",
            "sets": sets,
            "open": -1,
            "marked": set(),
            "card": card,
        }
        self._tweak_pick[chat] = state
        self.emit(Outgoing(
            chat,
            self._tweak_sets_text(state),
            reply_markup=self._tweak_sets_keyboard(state),
            edit_message_id=edit_message_id,
        ))

    def _on_tweak_callback(self, chat: int, data: str, message_id: int) -> None:
        state = self._tweak_pick.get(chat)
        if not state:
            self.emit(Outgoing(chat, "Tap Tweak it on the app message to choose dylibs for that IPA."))
            return
        parts = data.split(":")
        action = parts[1] if len(parts) > 1 else ""
        sets = state.get("sets") or []
        if action == "back":
            state["open"] = -1
            state["marked"] = set()
            self.emit(Outgoing(
                chat,
                self._tweak_sets_text(state),
                reply_markup=self._tweak_sets_keyboard(state),
                edit_message_id=message_id or None,
            ))
            return
        if action == "s" and len(parts) > 2 and parts[2].isdigit():
            index = int(parts[2])
            if index < 0 or index >= len(sets):
                return
            if int(state.get("open", -1)) == index:
                state["open"] = -1
                state["marked"] = set()
            else:
                state["open"] = index
                state["marked"] = set()
            self.emit(Outgoing(
                chat,
                self._tweak_sets_text(state),
                reply_markup=self._tweak_sets_keyboard(state),
                edit_message_id=message_id or None,
            ))
            return
        if action == "d" and len(parts) > 2 and parts[2].isdigit():
            open_index = int(state.get("open", -1))
            if open_index < 0 or open_index >= len(sets):
                return
            dylibs = sets[open_index].get("dylibs") or []
            index = int(parts[2])
            if index < 0 or index >= len(dylibs):
                return
            marked = set(state.get("marked") or set())
            if index in marked:
                marked.remove(index)
            else:
                marked.add(index)
            state["marked"] = marked
            self.emit(Outgoing(
                chat,
                self._tweak_sets_text(state),
                reply_markup=self._tweak_sets_keyboard(state),
                edit_message_id=message_id or None,
            ))
            return
        if action == "go":
            open_index = int(state.get("open", -1))
            marked = set(state.get("marked") or set())
            if open_index < 0 or open_index >= len(sets) or not marked:
                self.emit(Outgoing(
                    chat,
                    "Mark at least one dylib.",
                    reply_markup=self._tweak_sets_keyboard(state),
                    edit_message_id=message_id or None,
                ))
                return
            chosen = []
            dylibs = sets[open_index].get("dylibs") or []
            for index in sorted(marked):
                if 0 <= index < len(dylibs):
                    chosen.append(dylibs[index])
            self._run(lambda picks=chosen, mid=int(state.get("message_id") or 0), card=dict(state.get("card") or {}): self._tweak_ipa(chat, mid, picks, card))
            return
        self.emit(Outgoing(chat, "Tap Tweak it on the app message to choose dylibs for that IPA."))

    def _tweak_ipa(self, chat: int, message_id: int, dylibs: list, card: dict) -> None:
        from . import ipa_inject
        from . import patch_help

        if message_id <= 0 or not dylibs:
            self.emit(Outgoing(chat, "Mark at least one dylib."))
            return
        names = ", ".join(path.name for path in dylibs)
        self.emit(Outgoing(chat, f"Adding {names}."))
        try:
            source = patch_help.channel_ipa(int(message_id), self.data_root)
            out_dir = self.out_dir / "tweak"
            out_dir.mkdir(parents=True, exist_ok=True)
            dest = out_dir / _tweaked_ipa_name(card, source)
            ipa_inject.inject_ipa_dylibs(source, list(dylibs), dest)
        except Exception as exc:  # noqa: BLE001 — tell the user and keep the bot up
            self.emit(Outgoing(chat, f"Could not tweak this IPA: {exc}"))
            return
        self._send_patched_ipa(chat, dest, card, int(message_id), added=[path.name for path in dylibs])

    def _patch_help_ipa(self, chat: int, message_id: str) -> None:
        from . import ipa_inject
        from . import patch_help

        if not str(message_id or "").isdigit():
            self.emit(Outgoing(chat, "Tap Patch Help on the app message to put the patch into that IPA."))
            return
        dylib = patch_help.current_file(self.data_root)
        if dylib is None:
            self.emit(Outgoing(chat, "No Patch Help file has been uploaded to the channel yet."))
            return
        self.emit(Outgoing(chat, "Putting the patch into this IPA."))
        try:
            source = patch_help.channel_ipa(int(message_id), self.data_root)
            out_dir = self.out_dir / "patch-help"
            out_dir.mkdir(parents=True, exist_ok=True)
            card = channel_cache.row_for_message(int(message_id), root=self.data_root) or {}
            display = _patched_ipa_name(card, source)
            dest = out_dir / display
            extras = patch_help.extra_dylibs(self.data_root, dylib)
            ipa_inject.inject_ipa(source, dylib, dest, extras or None)
        except Exception as exc:  # noqa: BLE001 — tell the user and keep the bot up
            self.emit(Outgoing(chat, f"Could not put the patch into this IPA: {exc}"))
            return
        added = [ipa_inject.DYLIB_NAME] + [path.name for path in extras]
        self._send_patched_ipa(chat, dest, card, int(message_id), added=added)

    def _send_patched_ipa(
        self,
        chat: int,
        dest: Path,
        card: dict,
        source_message_id: int,
        added: list[str] | None = None,
    ) -> None:
        size = dest.stat().st_size if dest.is_file() else 0
        if size <= 0:
            self.emit(Outgoing(chat, "Patched IPA is missing."))
            return
        icon_path = self.out_dir / "icons" / f"patch-{source_message_id}.jpg"
        try:
            tg_user_send.download_channel_thumb(source_message_id, icon_path, root=self.data_root)
        except Exception:
            icon_path = ipa_icon_file(dest, self.out_dir / "icons" / f"patch-{dest.stem}.png")
        bundle_id = str(card.get("bundleId") or "").strip()
        version = str(card.get("version") or "").strip()
        store_url = str(card.get("trackViewUrl") or "").strip()
        min_os = str(card.get("minimumOsVersion") or "").strip()
        display_name = str(card.get("displayName") or "")
        platform = "tvOS" if "(tvOS)" in display_name else ("visionOS" if "(visionOS)" in display_name else "")
        channel_caption = build_result_caption(
            bundle_id=bundle_id,
            version=version,
            min_os=min_os,
            store_url=store_url,
            platform=platform,
            patched=True,
            ipa=dest,
            adam=str(card.get("adamId") or ""),
            evid=str(card.get("evid") or ""),
            added=added,
        )
        user_caption = build_result_caption(
            bundle_id=bundle_id,
            version=version,
            min_os=min_os,
            store_url=store_url,
            platform=platform,
            premium=True,
            patched=True,
            ipa=dest,
            adam=str(card.get("adamId") or ""),
            evid=str(card.get("evid") or ""),
            added=added,
        )
        if size <= 49 * 1024 * 1024 or not tg_user_send.available(self.data_root):
            if size > 49 * 1024 * 1024:
                self.emit(Outgoing(chat, "Patched IPA is too large to send."))
                return
            thumb = icon_path if icon_path and icon_path.is_file() else None
            self.emit(Outgoing(
                chat,
                user_caption or dest.name,
                document=dest,
                thumb=thumb,
                parse_mode="HTML",
            ))
            return
        try:
            channel_id, posted_id = tg_user_send.upload_to_channel(
                dest,
                display_name=dest.name,
                thumb=icon_path,
                root=self.data_root,
                caption=channel_caption,
            )
            if channel_caption:
                self._paint_channel_post(channel_id, posted_id, channel_caption, {"inline_keyboard": []})
            self.emit(Outgoing(
                chat,
                user_caption or dest.name,
                copy_from_chat_id=channel_id,
                copy_message_id=int(posted_id),
                parse_mode="HTML",
            ))
            try:
                tg_user_send.delete_channel_message(int(posted_id), root=self.data_root)
            except Exception as exc:  # noqa: BLE001 — the user already has the IPA
                print(f"channel staging delete {posted_id}: {exc}", flush=True)
        except Exception as exc:  # noqa: BLE001
            print(f"patched IPA send failed: {exc}", flush=True)
            self.emit(Outgoing(chat, f"Could not send the patched IPA: {exc}"))

    def _send_decrypt_log(self, chat: int, user_id: int, log_id: str) -> None:
        text = load_decrypt_log(self.data_root, log_id)
        dest = int(user_id or chat) if int(chat) < 0 else int(chat)
        if not text:
            self.emit(Outgoing(dest, "No decryption log is saved for this post."))
            return
        if len(text) <= 3500:
            safe = (
                text.replace("&", "&amp;")
                .replace("<", "&lt;")
                .replace(">", "&gt;")
            )
            self.emit(Outgoing(dest, f"<pre>{safe}</pre>", parse_mode="HTML"))
            return
        path = self.out_dir / f"decrypt-log-{log_id}.txt"
        path.write_text(text + "\n", encoding="utf-8")
        self.emit(Outgoing(dest, "Decryption log", document=path))

    def _paint_channel_post(self, channel_id, message_id, caption: str, keyboard: dict) -> None:
        try:
            chat_id = int(channel_id)
            mid = int(message_id or 0)
        except (TypeError, ValueError):
            return
        if not chat_id or mid <= 0:
            return
        self.emit(Outgoing(
            chat_id,
            caption,
            edit_message_id=mid,
            edit_caption=True,
            parse_mode="HTML",
            reply_markup=keyboard,
        ))

    def _deliver_channel_cache_hit(
        self,
        chat: int,
        *,
        adam: str,
        version: str,
        card: dict,
        started_at: float,
        country: str = "",
    ) -> bool:
        """If this adam+version is already on the channel, copy it and return True."""
        cached = tg_user_send.posted_channel_cache(adam, version, root=self.data_root)
        if not cached:
            return False
        app_name = str(card.get("trackName") or cached.get("trackName") or "").strip()
        bundle_id = str(card.get("bundleId") or cached.get("bundleId") or "").strip()
        min_os = str(card.get("minimumOsVersion") or cached.get("minimumOsVersion") or "").strip()
        store_url = str(card.get("trackViewUrl") or cached.get("trackViewUrl") or "").strip()
        if adam and not store_url:
            store_url = f"https://apps.apple.com/app/id{adam}"
        elapsed = max(0.0, time.time() - started_at)
        display_name = str(cached.get("displayName") or "")
        platform = "tvOS" if "(tvOS)" in display_name else ("visionOS" if "(visionOS)" in display_name else "")
        cached_mid = int(cached.get("messageId") or 0)
        cached_ipa = local_ipa_for_message(cached_mid)
        caption = build_result_caption(
            bundle_id=bundle_id,
            version=version,
            min_os=min_os,
            store_url=store_url,
            elapsed_s=elapsed,
            platform=platform,
            ipa=cached_ipa,
            adam=adam or str(cached.get("adamId") or ""),
            evid=str(cached.get("evid") or ""),
        )
        keyboard = result_card_keyboard(
            store_url=store_url,
            log_id=str(cached.get("logId") or ""),
            patch_message_id=cached_mid,
        )
        self._paint_channel_post(cached.get("channelId"), cached.get("messageId"), caption, keyboard)
        user_caption = build_result_caption(
            bundle_id=bundle_id,
            version=version,
            min_os=min_os,
            store_url=store_url,
            elapsed_s=elapsed,
            platform=platform,
            premium=True,
            ipa=cached_ipa,
            adam=adam or str(cached.get("adamId") or ""),
            evid=str(cached.get("evid") or ""),
        )
        user_keyboard = result_card_keyboard(
            store_url=store_url,
            log_id=str(cached.get("logId") or ""),
            premium=True,
            patch_message_id=cached_mid,
        )
        try:
            channel_cache.bump_hit(adam, version, root=self.data_root)
            self.emit(Outgoing(
                chat,
                user_caption,
                copy_from_chat_id=cached.get("channelId"),
                copy_message_id=int(cached.get("messageId") or 0),
                parse_mode="HTML",
                reply_markup=user_keyboard,
            ))
            cached_size = cached.get("fileSize") or cached.get("sizeBytes")
            try:
                size_n = int(cached_size) if cached_size is not None else None
            except (TypeError, ValueError):
                size_n = None
            job_id = f"cache-{adam}-{version}-{chat}"
            bot_stats.record_decrypt(
                chat_id=chat,
                adam=adam,
                ok=True,
                detail=app_name or adam,
                job_id=job_id,
                path="cache",
                root=self.data_root,
            )
            bot_stats.record_transfer(
                chat_id=chat,
                detail=app_name or adam,
                adam=adam,
                version=version,
                size_bytes=size_n,
                path="cache",
                job_id=job_id,
                root=self.data_root,
            )
            self._note_download(
                chat,
                adam=adam,
                ok=True,
                started_at=started_at,
                detail=app_name or adam,
                version=version,
                country=country,
                path="cache",
                size_bytes=size_n,
                job_id=job_id,
                timeline=[
                    {
                        "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                        "step": "Delivered",
                        "detail": "IPA sent",
                        "ok": True,
                    }
                ],
            )
            return True
        except Exception as e:
            # Transient Telegram blips (connection reset) should not spam the user —
            # fall through to a fresh download/decrypt quietly.
            print(f"channel cache copy failed for {adam} v{version}: {e}", flush=True)
            return False

    def _deliver(
        self,
        chat: int,
        deliver: Path,
        *,
        started_at: float,
        adam: str = "",
        country: str = "US",
        card: dict | None = None,
        log_id: str = "",
    ) -> None:
        size = deliver.stat().st_size if deliver.is_file() else 0
        elapsed = max(0.0, time.time() - started_at)
        link = ""
        if self.public_base:
            link = f"{self.public_base}/{deliver.name}"
        info = card if isinstance(card, dict) else {}
        if not info and adam:
            info = lookup_app_card(adam, country)
        app_name = str(info.get("trackName") or "").strip()
        version = str(info.get("version") or "").strip()
        bundle_id = str(info.get("bundleId") or "").strip()
        platform = ipa_platform_label(deliver)
        min_os = str(info.get("minimumOsVersion") or "").strip()
        invite_url = str(info.get("testflightInvite") or "").strip()
        store_url = invite_url or str(info.get("trackViewUrl") or "").strip()
        if adam and not store_url and not invite_url:
            store_url = f"https://apps.apple.com/app/id{adam}"
        versions = info.get("versions") if isinstance(info.get("versions"), list) else []
        if adam and not versions:
            versions = lookup_app_versions(adam, country=country)
        if not str(log_id or "").strip():
            log_id = save_decrypt_log(self.data_root, f"{app_name or deliver.name}\nDecrypt finished")
        icon_path: Path | None = None
        art = str(info.get("artworkUrl") or "").strip()
        icon_key = adam or bundle_id or deliver.stem
        icon_key = "".join(ch for ch in icon_key if ch.isalnum() or ch in "-_.") or "app"
        if art:
            icon_path = fetch_app_icon(
                art,
                self.out_dir / "icons" / f"{icon_key}.jpg",
            )
        if icon_path is None or not icon_path.is_file():
            icon_path = ipa_icon_file(deliver, self.out_dir / "icons" / f"{icon_key}.png")

        # Discord cannot take a large attachment. The VPS already has the IPA,
        # so publish it on the website and send that link. No Telegram upload.
        if int(chat) & (1 << 62):
            display = branded_ipa_name(
                app_name=app_name,
                version=version,
                fallback=deliver.name,
                platform=platform,
            )
            user_caption = build_result_caption(
                bundle_id=bundle_id,
                version=version,
                min_os=min_os,
                store_url=store_url,
                elapsed_s=elapsed,
                platform=platform,
                premium=True,
                ipa=deliver,
                adam=adam,
                evid=str(info.get("versionId") or info.get("evid") or ""),
            )
            user_keyboard = result_card_keyboard(store_url=store_url, log_id=log_id, premium=True)
            link = ""
            try:
                from .channel_site import publish_local_ipa

                published = publish_local_ipa(
                    deliver,
                    file_name=display,
                    title=app_name,
                    version=version,
                    bundle_id=bundle_id,
                    track_id=adam if str(adam).isdigit() else "",
                    caption=user_caption,
                )
                if published is not None:
                    link = "https://fairdump.com/files/" + urllib.parse.quote(published.name)
            except Exception as exc:  # noqa: BLE001 — fall back to the short-lived link
                print(f"discord website publish failed: {exc}", flush=True)
            text = user_caption
            if link:
                text = (text + "\n" if text else "") + f"Download:\n{link}"
            self.emit(Outgoing(
                chat,
                text,
                document=None if link else deliver,
                parse_mode="HTML",
                reply_markup=user_keyboard,
            ))
            return

        # Preferred: Premium account uploads to staging channel → bot copies card.
        # Same adam+version is reused from channel storage (no re-upload).
        if tg_user_send.available(self.data_root) and size > 0 and not (size > tg_user_send.max_attach_bytes(self.data_root)):
            display = branded_ipa_name(
                app_name=app_name,
                version=version,
                fallback=deliver.name,
                platform=platform,
            )
            card_caption = build_result_caption(
                bundle_id=bundle_id,
                version=version,
                min_os=min_os,
                store_url=store_url,
                elapsed_s=elapsed,
                platform=platform,
                ipa=deliver,
                adam=adam,
                evid=str(info.get("versionId") or info.get("evid") or ""),
            )
            keyboard = result_card_keyboard(store_url=store_url, log_id=log_id)
            user_caption = build_result_caption(
                bundle_id=bundle_id,
                version=version,
                min_os=min_os,
                store_url=store_url,
                elapsed_s=elapsed,
                platform=platform,
                premium=True,
                ipa=deliver,
                adam=adam,
                evid=str(info.get("versionId") or info.get("evid") or ""),
            )
            user_keyboard = result_card_keyboard(store_url=store_url, log_id=log_id, premium=True)
            try:
                upload_guard = channel_cache.upload_lock(adam, version, root=self.data_root) if adam and version else None
                if upload_guard:
                    upload_guard.acquire()
                try:
                    cached = tg_user_send.posted_channel_cache(adam, version, root=self.data_root) if adam and version else None
                    if cached:
                        channel_cache.bump_hit(adam, version, root=self.data_root)
                        cached_mid = int(cached.get("messageId") or 0)
                        keyboard = result_card_keyboard(
                            store_url=store_url,
                            log_id=log_id,
                            patch_message_id=cached_mid,
                        )
                        user_keyboard = result_card_keyboard(
                            store_url=store_url,
                            log_id=log_id,
                            premium=True,
                            patch_message_id=cached_mid,
                        )
                        self._paint_channel_post(cached.get("channelId"), cached.get("messageId"), card_caption, keyboard)
                        self.emit(Outgoing(
                            chat,
                            user_caption,
                            copy_from_chat_id=cached.get("channelId"),
                            copy_message_id=cached_mid,
                            parse_mode="HTML",
                            reply_markup=user_keyboard,
                        ))
                        return
                    channel_id, message_id = tg_user_send.upload_to_channel(
                        deliver,
                        display_name=display,
                        thumb=icon_path,
                        root=self.data_root,
                        caption=card_caption,
                    )
                    try:
                        from .channel_site import publish_file

                        publish_file(
                            chat_id=str(channel_id),
                            message_id=int(message_id),
                            file_name=display,
                            source=deliver,
                            caption=card_caption,
                            title=app_name,
                            version=version,
                            bundle_id=bundle_id,
                            track_id=adam if str(adam).isdigit() else "",
                        )
                    except Exception as exc:  # noqa: BLE001 — the channel upload already succeeded
                        print(f"website publish failed: {exc}", flush=True)
                    keyboard = result_card_keyboard(
                        store_url=store_url,
                        log_id=log_id,
                        patch_message_id=int(message_id),
                    )
                    user_keyboard = result_card_keyboard(
                        store_url=store_url,
                        log_id=log_id,
                        premium=True,
                        patch_message_id=int(message_id),
                    )
                    self._paint_channel_post(channel_id, message_id, card_caption, keyboard)
                    if adam and version:
                        channel_cache.store(
                            adam=adam,
                            version=version,
                            channel_id=channel_id,
                            message_id=message_id,
                            display_name=display,
                            file_size=size,
                            track_name=app_name,
                            bundle_id=bundle_id,
                            min_os=min_os,
                            store_url=store_url,
                            log_id=log_id,
                            root=self.data_root,
                        )
                finally:
                    if upload_guard:
                        upload_guard.release()
                self.emit(Outgoing(
                    chat,
                    user_caption,
                    copy_from_chat_id=channel_id,
                    copy_message_id=message_id,
                    parse_mode="HTML",
                    reply_markup=user_keyboard,
                ))
                return
            except Exception as e:
                self.emit(Outgoing(chat, f"Channel upload failed: {e}"))

        attach_limit = tg_user_send.max_attach_bytes(self.data_root)
        too_large = size > attach_limit
        caption = self._result_caption(
            deliver=deliver,
            size=size,
            elapsed_s=elapsed,
            app_name=app_name,
            version=version,
            link=link,
            too_large=too_large,
            bundle_id=bundle_id,
            versions=versions,
            platform=platform,
        )
        card_caption = build_result_caption(
            bundle_id=bundle_id,
            version=version,
            min_os=min_os,
            store_url=store_url,
            elapsed_s=elapsed,
            platform=platform,
            premium=True,
            ipa=deliver,
            adam=adam,
            evid=str(info.get("versionId") or info.get("evid") or ""),
        )
        keyboard = result_card_keyboard(store_url=store_url, log_id=log_id, premium=True)
        if icon_path and icon_path.is_file():
            self.emit(Outgoing(chat, caption, photo=icon_path))
            if too_large:
                return
            self.emit(Outgoing(
                chat,
                card_caption,
                document=deliver,
                parse_mode="HTML",
                reply_markup=keyboard,
            ))
            return
        if too_large:
            self.emit(Outgoing(chat, card_caption, parse_mode="HTML", reply_markup=keyboard))
            return
        self.emit(Outgoing(
            chat,
            card_caption,
            document=deliver,
            parse_mode="HTML",
            reply_markup=keyboard,
        ))

    def _download_worker(
        self,
        chat: int,
        adam: str,
        *,
        country: str,
        candidates: list[store_accounts.PoolAccount],
        source_url: str = "",
        version_id: str = "",
        version_string: str = "",
        platform: str = "iphone",
    ) -> None:
        stamp = int(time.time())
        started_at = time.time()
        job_id = f"{adam}-{chat}-{stamp}"
        timeline: list[dict] = []
        card = lookup_app_card(adam, country)
        phone_code = self._phone_code_for(chat)
        phone_path = self._wants_phone_decrypt(chat)
        steps = self._status_steps(chat)
        status = tg_status.StatusPanel(chat, self.emit, steps=steps)
        try:
            self._timeline_step(
                timeline,
                "Request accepted",
                detail=source_url or f"adam {adam}",
                ok=True,
            )
            title = str(card.get("trackName") or adam).strip() or adam
            status.start(title)
            versions = self._versions_for(adam, country=country, platform=platform)
            if not versions and (platform or "iphone") in ("", "iphone", "ios"):
                versions = card.get("versions") if isinstance(card.get("versions"), list) else []
            if not versions and (platform or "iphone") in ("", "iphone", "ios"):
                versions = lookup_app_versions(adam, country=country)
                if versions:
                    card["versions"] = versions
            evid = str(version_id or "").strip()
            version = str(version_string or "").strip()
            if evid and not version:
                for row in versions:
                    if str(row.get("versionId") or "") == evid:
                        version = str(row.get("versionString") or "").strip()
                        break
            if not evid and versions:
                evid = str(versions[0].get("versionId") or "").strip()
                if not version:
                    version = str(versions[0].get("versionString") or "").strip()
            if version:
                card["version"] = version
            self._timeline_step(
                timeline,
                "Catalog resolved",
                detail=title,
                ok=True,
            )

            log_lines: list[str] = []

            def progress(line: str) -> None:
                text = str(line or "").strip()
                if text:
                    log_lines.append(text)
                step, detail = tg_status.map_progress_to_step(line)
                if step is not None:
                    status.set_step(step, detail=detail)
                elif detail:
                    status.set_detail(detail)

            def saved_log() -> str:
                steps = []
                for row in timeline:
                    bit = str(row.get("step") or "").strip()
                    detail = str(row.get("detail") or "").strip()
                    if bit and detail:
                        steps.append(f"{bit}: {detail}")
                    elif bit:
                        steps.append(bit)
                return "\n".join(steps + log_lines)

            # Channel host cache: same adam+version → copy existing channel IPA.
            if (
                version
                and (platform or "iphone") in ("", "iphone", "ios")
                and tg_user_send.available(self.data_root)
                and self._deliver_channel_cache_hit(
                    chat,
                    adam=adam,
                    version=version,
                    card=card,
                    started_at=started_at,
                    country=country,
                )
            ):
                status.finish(delete=True)
                return

            mode = ipadecrypt_fetch.decrypt_mode()
            dest = self.out_dir / f"{adam}-{chat}-{stamp}.ipa"
            last_error: Exception | None = None
            used: store_accounts.PoolAccount | None = None

            # Jailbreak AppStoreCTL: device App Store account installs + exports.
            # Skips VPS pool login entirely (no sticky-proxy Apple ID lock risk).
            if mode == "appstorectl" and phone_decrypt.available(phone_code):
                bundle_id = str(card.get("bundleId") or "").strip()
                if not bundle_id:
                    raise StoreFetchError(
                        "AppStoreCTL needs bundleId from the App Store catalog"
                    )
                decrypted = self.out_dir / f"{adam}-{chat}-{stamp}.decrypted.ipa"
                status.set_step(0, detail="AppStoreCTL…")
                try:
                    decrypt_meta: dict = {}
                    deliver = phone_decrypt.decrypt(
                        adam,
                        decrypted,
                        progress=progress,
                        track_name=str(card.get("trackName") or "") or None,
                        version_id=evid or None,
                        version_string=version or None,
                        bundle_id=bundle_id,
                        decrypt_via="appstorectl",
                        code=phone_code or None,
                        meta_out=decrypt_meta,
                    )
                    fp_job = str(decrypt_meta.get("jobId") or job_id)
                    self._timeline_step(
                        timeline, "AppStoreCTL", detail=fp_job, ok=True
                    )
                    bot_stats.record_decrypt(
                        chat_id=chat,
                        adam=adam,
                        ok=True,
                        detail=str(card.get("trackName") or adam),
                        job_id=fp_job,
                        lore_code=phone_code,
                        path="appstorectl",
                        duration_s=max(0.0, time.time() - started_at),
                        root=self.data_root,
                    )
                    status.set_step(2, detail=self._deliver_detail(chat))
                    self._deliver(
                        chat,
                        deliver,
                        started_at=started_at,
                        adam=adam,
                        country=country,
                        card=card,
                        log_id=save_decrypt_log(self.data_root, saved_log(), fp_job),
                    )
                    self._timeline_step(timeline, "Delivered", ok=True)
                    status.finish(delete=True)
                    self._note_download(
                        chat,
                        adam=adam,
                        ok=True,
                        started_at=started_at,
                        detail=str(card.get("trackName") or adam),
                        version=version,
                        country=country,
                        path="appstorectl",
                        deliver=deliver,
                        lore_code=phone_code,
                        job_id=fp_job,
                        timeline=timeline,
                    )
                    return
                except StoreFetchError as e:
                    err = str(e)
                    status.fail(
                        "AppStoreCTL / VPS grab failed. "
                        "Arm Website Decrypt Worker on a jailbroken phone with "
                        "Prefer AppStoreCTL, keep Delvek open, then retry.\n"
                        f"{err}"
                    )
                    reason = bot_stats.classify_fail_reason(err, path="appstorectl")
                    bot_stats.record_decrypt(
                        chat_id=chat,
                        adam=adam,
                        ok=False,
                        detail=err,
                        job_id=job_id,
                        lore_code=phone_code,
                        path="appstorectl",
                        fail_reason=reason,
                        root=self.data_root,
                    )
                    self._timeline_step(
                        timeline, "AppStoreCTL failed", detail=reason, ok=False
                    )
                    self._note_download(
                        chat,
                        adam=adam,
                        ok=False,
                        started_at=started_at,
                        detail=err,
                        version=version,
                        country=country,
                        path="appstorectl",
                        lore_code=phone_code,
                        job_id=job_id,
                        fail_reason=reason,
                        timeline=timeline,
                    )
                    return

            status.set_step(0, detail="App Store…")
            for acc in candidates:
                session = acc.as_session()
                try:
                    status.set_detail(f"{acc.country} storefront…")
                    try:
                        self.download_fn(
                            session,
                            adam,
                            dest,
                            progress,
                            chat_id=chat,
                            account_id=acc.account_id,
                            version_id=evid,
                            platform=platform,
                        )
                    except TypeError:
                        # Retry with the same version and platform. Dropping the
                        # platform makes ipatool validate a tvOS package as iPhone.
                        self.download_fn(
                            session,
                            adam,
                            dest,
                            progress,
                            chat_id=chat,
                            account_id=acc.account_id,
                            version_id=evid,
                            platform=platform,
                        )
                    used = acc
                    self.pool.mark_success(acc.email)
                    self._timeline_step(
                        timeline,
                        "IPA download",
                        detail=f"{acc.country} storefront",
                        ok=True,
                    )
                    break
                except StoreFetchError as e:
                    last_error = e
                    locked = store_accounts.is_apple_lock_error(e)
                    self.pool.mark_failure(
                        acc.email,
                        reason=str(e),
                        locked=locked,
                    )
                    if locked:
                        # Optional: move sticky egress so a recovered account
                        # is not stuck on the burned IP.
                        rotate = (
                            os.environ.get("STORE_BOT_PROXY_ROTATE_ON_LOCK") or "1"
                        ).strip().lower()
                        if rotate in ("1", "true", "yes", "on"):
                            rotated = self.pool.rotate_proxy(acc.email)
                            if rotated and rotated.proxy != acc.proxy:
                                bot_stats.record_proxy_retry(
                                    chat_id=chat,
                                    adam=adam,
                                    job_id=job_id,
                                    detail=f"{acc.country} locked — rotated sticky proxy",
                                    from_path="direct",
                                    to_path="bag_proxy",
                                    root=self.data_root,
                                )
                                self._timeline_step(
                                    timeline,
                                    "Proxy retry",
                                    detail="sticky egress rotated",
                                    ok=True,
                                )
                                status.set_detail(
                                    f"{acc.country} locked — rotated proxy, stopping"
                                )
                            else:
                                status.set_detail(
                                    f"{acc.country} locked/rate-limited — stopping"
                                )
                        else:
                            status.set_detail(
                                f"{acc.country} locked/rate-limited — stopping"
                            )
                        break
                    bot_stats.record_proxy_retry(
                        chat_id=chat,
                        adam=adam,
                        job_id=job_id,
                        detail=f"{acc.country} failed — trying next storefront",
                        from_path="direct",
                        to_path="pool",
                        root=self.data_root,
                    )
                    self._timeline_step(
                        timeline,
                        "Storefront retry",
                        detail=f"{acc.country} → next",
                        ok=True,
                    )
                    status.set_detail(f"{acc.country} failed — trying next…")
                    continue
            if used is None:
                raise last_error or StoreFetchError("no storefront Apple ID could download")
            ipa_version = phone_decrypt._ipa_version(dest)
            if version and not downloaded_ipa_matches(dest, version, evid):
                raise StoreFetchError(
                    f"Downloaded {ipa_version or 'unknown'} but requested {version}."
                )
            if ipa_version and not version:
                version = ipa_version
                card["version"] = ipa_version
            got_platform = ipa_platform_label(dest)
            want_platform = {"appletv": "tvOS", "visionos": "visionOS", "ipad": "iPadOS", "watchos": "watchOS"}.get(platform or "iphone", "")
            if want_platform and got_platform and got_platform != want_platform:
                raise StoreFetchError(
                    f"Downloaded a {got_platform} build, but {want_platform} was requested."
                )
            if not want_platform and got_platform in ("tvOS", "visionOS", "watchOS"):
                raise StoreFetchError(
                    f"Downloaded a {got_platform} build. Send /tv, /vision, or /watch for that platform."
                )

            # Prefer: VPS IPA → phone FairPlay → VPS fetch/upload to Telegram.
            if mode != "off" and mode in ("phone", "auto") and phone_decrypt.available(phone_code):
                decrypted = self.out_dir / f"{adam}-{chat}-{stamp}.decrypted.ipa"
                try:
                    status.set_step(1, detail="FairPlay…")
                    decrypt_meta = {}
                    decrypt_started = time.time()
                    deliver = phone_decrypt.decrypt(
                        adam,
                        decrypted,
                        progress=progress,
                        track_name=str(card.get("trackName") or "") or None,
                        encrypted_ipa=dest,
                        version_id=evid or None,
                        version_string=version or None,
                        code=phone_code or None,
                        meta_out=decrypt_meta,
                    )
                    fp_job = str(decrypt_meta.get("jobId") or job_id)
                    if ipa_cryptid(deliver) not in (0, None):
                        raise StoreFetchError("Decrypt finished but the IPA is still encrypted.")
                    self._timeline_step(
                        timeline,
                        "FairPlay processing",
                        detail=fp_job,
                        ok=True,
                    )
                    bot_stats.record_decrypt(
                        chat_id=chat,
                        adam=adam,
                        ok=True,
                        detail=str(card.get("trackName") or adam),
                        job_id=fp_job,
                        lore_code=phone_code,
                        path="phone",
                        duration_s=max(0.0, time.time() - decrypt_started),
                        root=self.data_root,
                    )
                    status.set_step(2, detail=self._deliver_detail(chat))
                    self._deliver(
                        chat,
                        deliver,
                        started_at=started_at,
                        adam=adam,
                        country=country,
                        card=card,
                        log_id=save_decrypt_log(self.data_root, saved_log(), fp_job),
                    )
                    self._timeline_step(timeline, "DOWNLOAD OK", ok=True)
                    status.finish(delete=True)
                    self._note_download(
                        chat,
                        adam=adam,
                        ok=True,
                        started_at=started_at,
                        detail=str(card.get("trackName") or adam),
                        version=version,
                        country=country,
                        path="phone",
                        deliver=deliver,
                        lore_code=phone_code,
                        job_id=fp_job,
                        timeline=timeline,
                    )
                    return
                except StoreFetchError as e:
                    err = str(e)
                    # Phone already decrypted — never ship encrypted as a "success".
                    waiting_pull = "ready_for_pull" in err or "Library pull" in err
                    linked = self._linked_lore(chat)
                    reason = bot_stats.classify_fail_reason(err, path="phone")
                    bot_stats.record_decrypt(
                        chat_id=chat,
                        adam=adam,
                        ok=False,
                        detail=err,
                        job_id=job_id,
                        lore_code=phone_code or linked,
                        path="phone",
                        fail_reason=reason,
                        root=self.data_root,
                    )
                    self._timeline_step(
                        timeline, "FairPlay failed", detail=reason, ok=False
                    )
                    # Linked loreID / forced phone mode → fail closed (no encrypted IPA).
                    if mode == "phone" or waiting_pull or linked:
                        status.fail(
                            "Phone FairPlay did not finish. "
                            "Open FairDump, arm Website decrypt worker, keep Wi‑Fi on, then retry.\n"
                            f"{err}"
                        )
                        self._note_download(
                            chat,
                            adam=adam,
                            ok=False,
                            started_at=started_at,
                            detail=err,
                            version=version,
                            country=country,
                            path="phone",
                            lore_code=phone_code or linked,
                            job_id=job_id,
                            fail_reason=reason,
                            timeline=timeline,
                        )
                        return
                    bot_stats.record_proxy_retry(
                        chat_id=chat,
                        adam=adam,
                        job_id=job_id,
                        detail="Phone FairPlay unavailable — falling back to encrypted IPA",
                        from_path="phone",
                        to_path="encrypted",
                        root=self.data_root,
                    )
                    status.set_detail("Phone decrypt unavailable — encrypted IPA…")

            deliver = dest
            deliver_step = 2
            deliver_path = "encrypted"
            status.set_step(1, detail="Decrypt…")
            try:
                if ipadecrypt_fetch.should_decrypt(self.data_root, dsid=used.dsid):
                    decrypted = self.out_dir / f"{adam}-{chat}-{stamp}.decrypted.ipa"
                    deliver = ipadecrypt_fetch.decrypt_local(
                        dest,
                        decrypted,
                        data_root=self.data_root,
                        progress=progress,
                    )
                    deliver_path = "local"
                    self._timeline_step(timeline, "Local decrypt", ok=True)
            except StoreFetchError as e:
                status.set_detail(f"Offline decrypt skipped: {e}")
            status.set_step(deliver_step, detail=self._deliver_detail(chat))
            self._deliver(
                chat,
                deliver,
                started_at=started_at,
                adam=adam,
                country=country,
                card=card,
                log_id=save_decrypt_log(self.data_root, saved_log()),
            )
            self._timeline_step(timeline, "DOWNLOAD OK", ok=True)
            status.finish(delete=True)
            self._note_download(
                chat,
                adam=adam,
                ok=True,
                started_at=started_at,
                detail=str(card.get("trackName") or adam),
                version=version,
                country=country,
                path=deliver_path,
                deliver=deliver,
                job_id=job_id,
                timeline=timeline,
            )
        except StoreFetchError as e:
            status.fail(str(e))
            reason = bot_stats.classify_fail_reason(str(e), path="pool")
            self._timeline_step(
                timeline if "timeline" in locals() else [],
                "Failed",
                detail=reason,
                ok=False,
            )
            self._note_download(
                chat,
                adam=adam,
                ok=False,
                started_at=started_at,
                detail=str(e),
                version=version if "version" in locals() else "",
                country=country,
                path="pool",
                job_id=job_id if "job_id" in locals() else "",
                fail_reason=reason,
                timeline=timeline if "timeline" in locals() else None,
            )
        except Exception as e:
            status.fail(str(e))
            reason = bot_stats.classify_fail_reason(str(e), path="pool")
            self._note_download(
                chat,
                adam=adam,
                ok=False,
                started_at=started_at,
                detail=str(e),
                version=version if "version" in locals() else "",
                country=country,
                path="pool",
                job_id=job_id if "job_id" in locals() else "",
                fail_reason=reason,
                timeline=timeline if "timeline" in locals() else None,
            )
        finally:
            self.book.set_step(chat, "")

    def _run(self, fn: Callable[[], None]) -> None:
        if not self.spawn:
            fn()
            return

        def _guarded() -> None:
            try:
                fn()
            except Exception as exc:  # noqa: BLE001 — keep the bot polling
                print(f"bot job failed: {exc}", flush=True)

        threading.Thread(target=_guarded, daemon=True).start()

