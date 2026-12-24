"""Operator Apple ID pool for the Telegram Store bot.

Telegram users only paste an App Store URL. Downloads use Apple IDs the
operator added (one or more per storefront). Catalog country comes from the
URL; the matching pool account owns the Store download.
"""

from __future__ import annotations

import json
import os
import re
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

from .storefetch import StoreSession

_EMAIL_SLUG_RE = re.compile(r"[^a-z0-9]+")

# Default cool-downs after a failed Store attempt (shared VPS IP pressure).
_DEFAULT_FAIL_COOLDOWN_S = 30 * 60
_DEFAULT_LOCK_COOLDOWN_S = 6 * 60 * 60

_LOCK_HINTS = (
    "locked",
    "disabled",
    "too many",
    "try again later",
    "account is not active",
    "has been locked",
    "has been disabled",
    "rate limit",
    "429",
    "(-5000)",
    "5000",
    "auth/locked",
    "itunes account",
)


@dataclass(frozen=True)
class PoolAccount:
    email: str
    country: str
    store_front: str
    account_id: str
    dsid: str = "ipatool"
    cooldown_until: float = 0.0
    proxy: str = ""

    def as_session(self) -> StoreSession:
        raw = {
            "backend": "ipatool",
            "account_id": self.account_id,
            "country": self.country,
        }
        if self.proxy:
            raw["proxy"] = self.proxy
        return StoreSession(
            email=self.email,
            dsid=self.dsid,
            password_token="ipatool-session",
            store_front=self.store_front,
            guid=f"ipatool-account:{self.account_id}",
            raw=raw,
        )

    @property
    def cooling_down(self) -> bool:
        return float(self.cooldown_until or 0) > time.time()


def normalize_proxy_url(raw: str | None) -> str:
    """Accept ``socks5://`` / ``http(s)://`` proxy URLs; empty clears."""
    text = (raw or "").strip()
    if not text or text.lower() in ("clear", "none", "off", "-"):
        return ""
    lower = text.lower()
    if "://" not in text:
        # Bare host:port → socks5 (common residential format).
        text = "socks5://" + text
        lower = text.lower()
    if not lower.startswith(("socks5://", "socks5h://", "http://", "https://")):
        return ""
    return text


def redact_proxy_url(proxy: str) -> str:
    """Hide credentials in operator-facing messages."""
    text = (proxy or "").strip()
    if not text:
        return "(direct / VPS IP)"
    try:
        # scheme://user:pass@host:port → scheme://***@host:port
        if "://" not in text:
            return text
        scheme, rest = text.split("://", 1)
        if "@" in rest:
            creds, host = rest.rsplit("@", 1)
            return f"{scheme}://***@{host}"
        return f"{scheme}://{rest}"
    except ValueError:
        return "(proxy)"


def load_proxy_pool(root: Path | None = None) -> list[str]:
    """Proxy list from ``STORE_BOT_PROXIES`` and/or ``<data>/proxies.txt``."""
    out: list[str] = []
    seen: set[str] = set()

    def _add(raw: str) -> None:
        for part in raw.replace(";", "\n").replace(",", "\n").splitlines():
            url = normalize_proxy_url(part.strip())
            if url and url not in seen:
                seen.add(url)
                out.append(url)

    _add(os.environ.get("STORE_BOT_PROXIES") or "")
    if root is not None:
        path = Path(root) / "proxies.txt"
        try:
            _add(path.read_text(encoding="utf-8"))
        except OSError:
            pass
    return out


def is_apple_lock_error(exc: BaseException | str | None) -> bool:
    """True when Apple signals lock / disable / rate-limit — stop cascading."""
    text = str(exc or "").strip().lower()
    if not text:
        return False
    return any(hint in text for hint in _LOCK_HINTS)


def fail_cooldown_seconds(*, locked: bool) -> float:
    if locked:
        raw = (os.environ.get("STORE_BOT_LOCK_COOLDOWN_S") or "").strip()
        default = _DEFAULT_LOCK_COOLDOWN_S
    else:
        raw = (os.environ.get("STORE_BOT_ACCOUNT_COOLDOWN_S") or "").strip()
        default = _DEFAULT_FAIL_COOLDOWN_S
    try:
        return max(0.0, float(raw)) if raw else float(default)
    except ValueError:
        return float(default)


def cross_storefront_fallback_enabled() -> bool:
    """When false, only same-country pool accounts are tried for a URL."""
    raw = (os.environ.get("STORE_BOT_CROSS_STOREFRONT") or "0").strip().lower()
    return raw in ("1", "true", "yes", "on")


# Subset of Apple.storeFrontCodeMap used for bot storefront routing.
STOREFRONT_CODES: dict[str, str] = {
    "AE": "143481", "AG": "143540", "AI": "143538", "AL": "143575", "AM": "143524",
    "AO": "143564", "AR": "143505", "AT": "143445", "AU": "143460", "AZ": "143568",
    "BB": "143541", "BD": "143490", "BE": "143446", "BG": "143526", "BH": "143559",
    "BM": "143542", "BN": "143560", "BO": "143556", "BR": "143503", "BS": "143539",
    "BW": "143525", "BY": "143565", "BZ": "143555", "CA": "143455", "CH": "143459",
    "CI": "143527", "CL": "143483", "CN": "143465", "CO": "143501", "CR": "143495",
    "CY": "143557", "CZ": "143489", "DE": "143443", "DK": "143458", "DM": "143545",
    "DO": "143508", "DZ": "143563", "EC": "143509", "EE": "143518", "EG": "143516",
    "ES": "143454", "FI": "143447", "FR": "143442", "GB": "143444", "GD": "143546",
    "GE": "143615", "GH": "143573", "GR": "143448", "GT": "143504", "GY": "143553",
    "HK": "143463", "HN": "143510", "HR": "143494", "HU": "143482", "ID": "143476",
    "IE": "143449", "IL": "143491", "IN": "143467", "IS": "143558", "IT": "143450",
    "JM": "143511", "JO": "143528", "JP": "143462", "KE": "143529", "KN": "143548",
    "KR": "143466", "KW": "143493", "KY": "143544", "KZ": "143517", "LB": "143497",
    "LC": "143549", "LI": "143522", "LK": "143486", "LT": "143520", "LU": "143451",
    "LV": "143519", "MD": "143523", "MG": "143531", "MK": "143530", "ML": "143532",
    "MN": "143592", "MO": "143515", "MS": "143547", "MT": "143521", "MU": "143533",
    "MV": "143488", "MX": "143468", "MY": "143473", "NE": "143534", "NG": "143561",
    "NI": "143512", "NL": "143452", "NO": "143457", "NP": "143484", "NZ": "143461",
    "OM": "143562", "PA": "143485", "PE": "143507", "PH": "143474", "PK": "143477",
    "PL": "143478", "PT": "143453", "PY": "143513", "QA": "143498", "RO": "143487",
    "RS": "143500", "RU": "143469", "SA": "143479", "SE": "143456", "SG": "143464",
    "SI": "143499", "SK": "143496", "SN": "143535", "SR": "143554", "SV": "143506",
    "TC": "143552", "TH": "143475", "TN": "143536", "TR": "143480", "TT": "143551",
    "TW": "143470", "TZ": "143572", "UA": "143492", "UG": "143537", "US": "143441",
    "UY": "143514", "UZ": "143566", "VC": "143550", "VE": "143502", "VG": "143543",
    "VN": "143471", "YE": "143571", "ZA": "143472",
}


def normalize_country(raw: str | None) -> str:
    cc = (raw or "").strip().upper()
    if len(cc) == 2 and cc.isalpha() and cc in STOREFRONT_CODES:
        return cc
    return ""


# Reverse of STOREFRONT_CODES (numeric Apple storefront → ISO country).
STOREFRONT_COUNTRIES: dict[str, str] = {code: cc for cc, code in STOREFRONT_CODES.items()}


def store_front_for(country: str) -> str:
    cc = normalize_country(country) or "US"
    return f"{STOREFRONT_CODES.get(cc, '143441')}-1,34"


def country_for_store_front(store_front: str | None) -> str:
    """Map ``143442-2,34`` / ``143442`` → ``FR`` (empty when unknown)."""
    raw = (store_front or "").strip()
    if not raw:
        return ""
    code = raw.split("-", 1)[0].split(",", 1)[0].strip()
    return STOREFRONT_COUNTRIES.get(code, "")


def resolve_account_country(
    *,
    explicit: str | None = None,
    store_front: str | None = None,
    fallback: str = "US",
) -> str:
    """Prefer an operator-supplied CC, else Apple's storefront header/map."""
    cc = normalize_country(explicit)
    if cc:
        return cc
    detected = country_for_store_front(store_front)
    if detected:
        return detected
    return normalize_country(fallback) or "US"


def account_slug(email: str) -> str:
    base = _EMAIL_SLUG_RE.sub("-", (email or "").strip().lower()).strip("-")
    return base or "account"


def sync_pool_storefronts_from_ipatool(root: Path) -> list[str]:
    """Re-label pool rows from Apple storeFront in each ipatool keychain.

    Returns emails whose country/storeFront were updated. Safe no-op when the
    keychain cannot be read.
    """
    from . import ipatool_fetch

    pool = AccountPool(root)
    changed: list[str] = []
    for acc in pool.list_accounts():
        saved = ipatool_fetch.read_saved_account(root, account_id=acc.account_id)
        sf = str(saved.get("storeFront") or "").strip()
        if not sf:
            continue
        cc = country_for_store_front(sf) or acc.country
        if cc == acc.country and sf == acc.store_front:
            continue
        pool.upsert(
            email=acc.email,
            country=cc,
            session=StoreSession(
                email=acc.email,
                dsid=acc.dsid,
                password_token="ipatool-session",
                store_front=sf,
                guid=f"ipatool-account:{acc.account_id}",
                raw={"backend": "ipatool", "account_id": acc.account_id, "country": cc},
            ),
        )
        changed.append(acc.email)
    return changed


# Primary operator Telegram user id (always allowed; env can add more).
DEFAULT_ADMIN_CHAT_IDS = frozenset({8488643900})

_SETTINGS_LOCK = threading.Lock()


def admin_chat_ids() -> set[int]:
    out: set[int] = set(DEFAULT_ADMIN_CHAT_IDS)
    raw = (os.environ.get("STORE_BOT_ADMIN_CHATS") or "").strip()
    for part in raw.replace(";", ",").split(","):
        part = part.strip()
        if not part:
            continue
        try:
            out.add(int(part))
        except ValueError:
            continue
    return out


def is_admin_chat(chat_id: int) -> bool:
    return int(chat_id) in admin_chat_ids()


def _bot_settings_path(root: Path) -> Path:
    return Path(root) / "xip" / "bot_settings.json"


def load_bot_settings(root: Path) -> dict:
    path = _bot_settings_path(root)
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, TypeError):
        return {}
    return raw if isinstance(raw, dict) else {}


def save_bot_settings(root: Path, settings: dict) -> None:
    path = _bot_settings_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    payload = json.dumps(settings, indent=2, sort_keys=True) + "\n"
    with _SETTINGS_LOCK:
        tmp.write_text(payload, encoding="utf-8")
        tmp.replace(path)


def welcome_commands_enabled(root: Path) -> bool:
    """Whether /start includes the operator slash list for admins (default off)."""
    settings = load_bot_settings(root)
    return bool(settings.get("welcomeCommands"))


def set_welcome_commands_enabled(root: Path, enabled: bool) -> bool:
    settings = load_bot_settings(root)
    settings["welcomeCommands"] = bool(enabled)
    save_bot_settings(root, settings)
    return bool(enabled)


_LORE_CODE_RE = re.compile(
    r"^(?:(?:FD|IL|DB)-[0-9A-Z]{6}-[0-9A-Z]{2}|(?:AS|UNL)-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2})$",
    re.IGNORECASE,
)


def normalize_lore_payload(raw: str) -> str:
    """Turn a Telegram ``/start`` payload or pasted FairiD into ``FD-XXXXXX-XX``.

    Telegram start parameters cannot contain ``-``, so the app deep-links with
    underscores (``IL_AD7B1E_8A``). Dashes, spaces, and case are normalized.
    """
    text = (raw or "").strip().upper()
    if not text:
        return ""
    # Strip accidental URL wrappers / bot command prefixes.
    if "START=" in text:
        text = text.split("START=", 1)[-1]
    text = text.split("?", 1)[0].split("&", 1)[0]
    text = text.replace("%2D", "-").replace("%5F", "_")
    text = text.replace("_", "-")
    text = re.sub(r"[^A-Z0-9-]", "", text)
    if _LORE_CODE_RE.match(text):
        brand = re.fullmatch(r"(?:FD|IL|DB)-([0-9A-Z]{6})-([0-9A-Z]{2})", text)
        if brand:
            return f"FD-{brand.group(1)}-{brand.group(2)}"
        return text
    return ""


def _lore_links(settings: dict) -> dict[str, str]:
    raw = settings.get("loreLinks")
    if not isinstance(raw, dict):
        return {}
    out: dict[str, str] = {}
    for key, value in raw.items():
        chat_key = str(key).strip()
        code = normalize_lore_payload(str(value or ""))
        if chat_key and code:
            out[chat_key] = code
    return out


def get_lore_link(root: Path, chat_id: int) -> str:
    """Return the loreID linked to this Telegram chat, or empty."""
    settings = load_bot_settings(root)
    return _lore_links(settings).get(str(int(chat_id)), "")


def set_lore_link(root: Path, chat_id: int, code: str) -> str:
    """Persist a chat → loreID mapping used for phone FairPlay decrypt."""
    normalized = normalize_lore_payload(code)
    if not normalized:
        raise ValueError("invalid loreID")
    settings = load_bot_settings(root)
    links = _lore_links(settings)
    links[str(int(chat_id))] = normalized
    settings["loreLinks"] = links
    save_bot_settings(root, settings)
    return normalized


def clear_lore_link(root: Path, chat_id: int) -> bool:
    """Remove a chat → loreID mapping. Returns True when something was cleared."""
    settings = load_bot_settings(root)
    links = _lore_links(settings)
    removed = links.pop(str(int(chat_id)), None) is not None
    if removed:
        settings["loreLinks"] = links
        save_bot_settings(root, settings)
    return removed


def _env_int(name: str, default: int) -> int:
    raw = (os.environ.get(name) or "").strip()
    if not raw:
        return default
    try:
        return max(0, int(raw))
    except ValueError:
        return default


def login_safety_enabled() -> bool:
    raw = (os.environ.get("STORE_BOT_LOGIN_SAFETY") or "1").strip().lower()
    return raw not in ("0", "false", "no", "off")


def require_proxy_for_login(root: Path) -> bool:
    """Block Apple ID login when no egress proxy pool is configured."""
    raw = (os.environ.get("STORE_BOT_REQUIRE_PROXY") or "1").strip().lower()
    if raw in ("0", "false", "no", "off"):
        return False
    if raw in ("1", "true", "yes", "on"):
        return True
    # auto: require only when a proxy list exists
    return bool(load_proxy_pool(root))


def login_safety_limits() -> dict[str, int]:
    return {
        # Partner guidance: 1–2 accounts, not 8 in a burst.
        "min_gap_s": _env_int("STORE_BOT_LOGIN_MIN_GAP_S", 20 * 60),
        "max_per_hour": _env_int("STORE_BOT_LOGIN_MAX_PER_HOUR", 2),
        "max_per_day": _env_int("STORE_BOT_LOGIN_MAX_PER_DAY", 4),
    }


def _login_attempt_times(root: Path) -> list[float]:
    settings = load_bot_settings(root)
    raw = settings.get("loginAttempts")
    if not isinstance(raw, list):
        return []
    out: list[float] = []
    for item in raw:
        try:
            out.append(float(item))
        except (TypeError, ValueError):
            continue
    return out


def record_login_attempt(root: Path) -> None:
    """Stamp a Store login attempt (success or Apple challenge counts)."""
    now = time.time()
    keep_after = now - (48 * 3600)
    times = [t for t in _login_attempt_times(root) if t >= keep_after]
    times.append(now)
    settings = load_bot_settings(root)
    settings["loginAttempts"] = times
    save_bot_settings(root, settings)


def check_login_safety(root: Path) -> str | None:
    """Return a human block reason, or None if login may proceed."""
    root = Path(root)
    if not login_safety_enabled():
        return None
    if require_proxy_for_login(root) and not load_proxy_pool(root):
        return (
            "Safety lock: no SOCKS5/HTTP proxies configured. "
            "Add them to proxies.txt (or STORE_BOT_PROXIES), then /proxies assign. "
            "Override with STORE_BOT_REQUIRE_PROXY=0 only if you accept VPS-IP lock risk."
        )
    limits = login_safety_limits()
    times = _login_attempt_times(root)
    now = time.time()
    if times and limits["min_gap_s"] > 0:
        gap = now - max(times)
        if gap < limits["min_gap_s"]:
            wait = int(limits["min_gap_s"] - gap)
            mins = max(1, (wait + 59) // 60)
            return (
                f"Safety lock: wait ~{mins}m between Apple ID logins "
                f"(min gap {limits['min_gap_s'] // 60}m). "
                "This is what burned the pool on one IP."
            )
    hour_ago = now - 3600
    day_ago = now - 86400
    per_hour = sum(1 for t in times if t >= hour_ago)
    per_day = sum(1 for t in times if t >= day_ago)
    if limits["max_per_hour"] and per_hour >= limits["max_per_hour"]:
        return (
            f"Safety lock: max {limits['max_per_hour']} Apple ID login(s) per hour "
            f"(already {per_hour}). Slow down."
        )
    if limits["max_per_day"] and per_day >= limits["max_per_day"]:
        return (
            f"Safety lock: max {limits['max_per_day']} Apple ID login(s) per day "
            f"(already {per_day}). Try again tomorrow."
        )
    return None


def format_login_safety(root: Path) -> str:
    limits = login_safety_limits()
    times = _login_attempt_times(root)
    now = time.time()
    per_hour = sum(1 for t in times if t >= now - 3600)
    per_day = sum(1 for t in times if t >= now - 86400)
    proxy_n = len(load_proxy_pool(root))
    lines = [
        f"Login safety: {'ON' if login_safety_enabled() else 'OFF'}",
        f"Require proxy: {'ON' if require_proxy_for_login(root) else 'OFF'} "
        f"({proxy_n} configured)",
        f"Min gap: {limits['min_gap_s'] // 60}m",
        f"Max / hour: {per_hour}/{limits['max_per_hour']}",
        f"Max / day: {per_day}/{limits['max_per_day']}",
    ]
    block = check_login_safety(root)
    if block:
        lines.append(f"Blocked now: {block}")
    else:
        lines.append("Status: login allowed")
    return "\n".join(lines)


class AccountPool:
    """JSON index + per-account ipatool state under the bot data root."""

    def __init__(self, root: Path):
        self.root = Path(root)
        self.dir = self.root / "accounts"
        self.dir.mkdir(parents=True, exist_ok=True)
        try:
            os.chmod(self.dir, 0o700)
        except OSError:
            pass
        self._lock = threading.Lock()
        self.index_path = self.dir / "index.json"

    def _read_index(self) -> list[dict]:
        try:
            raw = json.loads(self.index_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return []
        if not isinstance(raw, list):
            return []
        return [row for row in raw if isinstance(row, dict)]

    def _write_index(self, rows: list[dict]) -> None:
        tmp = self.index_path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(rows, indent=2) + "\n", encoding="utf-8")
        try:
            os.chmod(tmp, 0o600)
        except OSError:
            pass
        tmp.replace(self.index_path)
        try:
            os.chmod(self.index_path, 0o600)
        except OSError:
            pass

    def list_accounts(self) -> list[PoolAccount]:
        with self._lock:
            rows = self._read_index()
        out: list[PoolAccount] = []
        for row in rows:
            email = str(row.get("email") or "").strip()
            account_id = str(row.get("accountId") or account_slug(email)).strip()
            country = normalize_country(str(row.get("country") or "US")) or "US"
            if not email or "@" not in email:
                continue
            try:
                cool = float(row.get("cooldownUntil") or 0)
            except (TypeError, ValueError):
                cool = 0.0
            out.append(
                PoolAccount(
                    email=email,
                    country=country,
                    store_front=str(row.get("storeFront") or store_front_for(country)),
                    account_id=account_id,
                    dsid=str(row.get("dsid") or "ipatool"),
                    cooldown_until=cool,
                    proxy=str(row.get("proxy") or "").strip(),
                )
            )
        return out

    def get(self, email: str) -> PoolAccount | None:
        want = (email or "").strip().lower()
        for acc in self.list_accounts():
            if acc.email.lower() == want:
                return acc
        return None

    def get_by_id(self, account_id: str) -> PoolAccount | None:
        want = (account_id or "").strip()
        if not want:
            return None
        for acc in self.list_accounts():
            if acc.account_id == want:
                return acc
        return None

    def upsert(
        self,
        *,
        email: str,
        country: str,
        session: StoreSession | None = None,
    ) -> PoolAccount:
        email = (email or "").strip()
        if "@" not in email:
            raise ValueError("Apple ID email required")
        cc = normalize_country(country) or "US"
        account_id = account_slug(email)
        sf = store_front_for(cc)
        if session is not None and session.store_front:
            sf = session.store_front
        row = {
            "email": email,
            "country": cc,
            "storeFront": sf,
            "accountId": account_id,
            "dsid": (session.dsid if session else "ipatool"),
        }
        with self._lock:
            rows = self._read_index()
            replaced = False
            for i, existing in enumerate(rows):
                if str(existing.get("email") or "").strip().lower() == email.lower():
                    # Keep failure cool-down + sticky proxy across re-add / sync.
                    for keep in (
                        "cooldownUntil",
                        "lastFailureAt",
                        "lastFailure",
                        "proxy",
                    ):
                        if keep in existing and keep not in row:
                            row[keep] = existing[keep]
                    rows[i] = row
                    replaced = True
                    break
            if not replaced:
                # Sticky proxy: prefer least-used from the configured pool.
                assigned = self._pick_sticky_proxy_locked(rows)
                if assigned:
                    row["proxy"] = assigned
                rows.append(row)
            self._write_index(rows)
        try:
            cool = float(row.get("cooldownUntil") or 0)
        except (TypeError, ValueError):
            cool = 0.0
        return PoolAccount(
            email=email,
            country=cc,
            store_front=sf,
            account_id=account_id,
            dsid=str(row["dsid"]),
            cooldown_until=cool,
            proxy=str(row.get("proxy") or "").strip(),
        )

    def _pick_sticky_proxy_locked(self, rows: list[dict]) -> str:
        pool = load_proxy_pool(self.root)
        if not pool:
            return ""
        counts: dict[str, int] = {p: 0 for p in pool}
        for row in rows:
            px = str(row.get("proxy") or "").strip()
            if px in counts:
                counts[px] += 1
        return min(pool, key=lambda p: (counts.get(p, 0), pool.index(p)))

    def set_proxy(self, email: str, proxy: str) -> PoolAccount | None:
        want = (email or "").strip().lower()
        url = normalize_proxy_url(proxy)
        # empty string is valid (clear)
        if proxy.strip() and not url and proxy.strip().lower() not in (
            "clear",
            "none",
            "off",
            "-",
        ):
            raise ValueError(
                "Proxy must be socks5://… or http://… (or 'clear')"
            )
        with self._lock:
            rows = self._read_index()
            for row in rows:
                if str(row.get("email") or "").strip().lower() != want:
                    continue
                if url:
                    row["proxy"] = url
                else:
                    row.pop("proxy", None)
                self._write_index(rows)
                break
            else:
                return None
        return self.get(email)

    def ensure_proxies_assigned(self) -> int:
        """Assign sticky proxies to pool rows that lack one. Returns # updated."""
        pool = load_proxy_pool(self.root)
        if not pool:
            return 0
        changed = 0
        with self._lock:
            rows = self._read_index()
            for row in rows:
                if str(row.get("proxy") or "").strip():
                    continue
                row["proxy"] = self._pick_sticky_proxy_locked(rows)
                if row.get("proxy"):
                    changed += 1
            if changed:
                self._write_index(rows)
        return changed

    def rotate_proxy(self, email: str) -> PoolAccount | None:
        """Move an account to the least-used different proxy (after a lock)."""
        want = (email or "").strip().lower()
        pool = load_proxy_pool(self.root)
        if len(pool) < 2:
            return self.get(email)
        with self._lock:
            rows = self._read_index()
            target = None
            for row in rows:
                if str(row.get("email") or "").strip().lower() == want:
                    target = row
                    break
            if target is None:
                return None
            current = str(target.get("proxy") or "").strip()
            counts: dict[str, int] = {p: 0 for p in pool}
            for row in rows:
                px = str(row.get("proxy") or "").strip()
                if px in counts:
                    counts[px] += 1
            candidates = [p for p in pool if p != current] or pool
            nxt = min(candidates, key=lambda p: (counts.get(p, 0), pool.index(p)))
            target["proxy"] = nxt
            self._write_index(rows)
        return self.get(email)

    def mark_failure(
        self,
        email: str,
        *,
        reason: str = "",
        locked: bool = False,
    ) -> float:
        """Stamp a cool-down so the next jobs skip this Apple ID for a while."""
        want = (email or "").strip().lower()
        seconds = fail_cooldown_seconds(locked=locked)
        until = time.time() + seconds if seconds > 0 else 0.0
        with self._lock:
            rows = self._read_index()
            for row in rows:
                if str(row.get("email") or "").strip().lower() != want:
                    continue
                row["lastFailureAt"] = time.time()
                if reason:
                    row["lastFailure"] = str(reason)[:240]
                if until > float(row.get("cooldownUntil") or 0):
                    row["cooldownUntil"] = until
                self._write_index(rows)
                return float(row.get("cooldownUntil") or 0)
        return until

    def mark_success(self, email: str) -> None:
        want = (email or "").strip().lower()
        with self._lock:
            rows = self._read_index()
            changed = False
            for row in rows:
                if str(row.get("email") or "").strip().lower() != want:
                    continue
                for key in ("cooldownUntil", "lastFailureAt", "lastFailure"):
                    if key in row:
                        row.pop(key, None)
                        changed = True
                break
            if changed:
                self._write_index(rows)

    def remove(self, email: str) -> bool:
        want = (email or "").strip().lower()
        with self._lock:
            rows = self._read_index()
            next_rows = [
                row
                for row in rows
                if str(row.get("email") or "").strip().lower() != want
            ]
            if len(next_rows) == len(rows):
                return False
            self._write_index(next_rows)
            return True

    def pick_for_country(self, country: str | None) -> list[PoolAccount]:
        """Prefer matching storefront; skip cool-downs; optional cross-SF fallback."""
        accounts = [a for a in self.list_accounts() if not a.cooling_down]
        if not accounts:
            return []
        want = normalize_country(country)
        matched = [a for a in accounts if a.country == want] if want else []
        if matched:
            if not cross_storefront_fallback_enabled():
                return matched
            rest = [a for a in accounts if a not in matched]
            rest.sort(key=lambda a: (0 if a.country == "US" else 1, a.email.lower()))
            return matched + rest
        # No same-country account: only fall back across storefronts when enabled.
        if want and not cross_storefront_fallback_enabled():
            return []
        rest = list(accounts)
        rest.sort(key=lambda a: (0 if a.country == "US" else 1, a.email.lower()))
        return rest

    def import_legacy_session(
        self,
        session_path: Path,
        *,
        country: str = "US",
        chat_state: Path | None = None,
        account_state: Path | None = None,
    ) -> PoolAccount | None:
        """One-shot migrate a per-chat session into the operator pool."""
        try:
            raw = json.loads(session_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return None
        if not isinstance(raw, dict):
            return None
        email = str(raw.get("email") or "").strip()
        if "@" not in email:
            return None
        if self.get(email):
            return self.get(email)
        cc = normalize_country(country) or "US"
        acc = self.upsert(
            email=email,
            country=cc,
            session=StoreSession(
                email=email,
                dsid=str(raw.get("dsid") or "ipatool"),
                password_token=str(raw.get("passwordToken") or "ipatool-session"),
                store_front=str(raw.get("storeFront") or store_front_for(cc)),
            ),
        )
        if chat_state and account_state and chat_state.is_dir():
            if not account_state.exists():
                try:
                    # Copy tree so ipatool auth stays usable under account id.
                    import shutil

                    shutil.copytree(chat_state, account_state)
                except OSError:
                    pass
        return acc


def migrate_legacy_chat_sessions(root: Path) -> list[PoolAccount]:
    """Import `$STORE_BOT_DIR/sessions/*.json` into the account pool when empty."""
    pool = AccountPool(root)
    if pool.list_accounts():
        return pool.list_accounts()
    sessions = root / "sessions"
    imported: list[PoolAccount] = []
    if not sessions.is_dir():
        return imported
    for path in sorted(sessions.glob("*.json")):
        chat_id = path.stem
        chat_state = root / "ipatool-state" / chat_id
        account_id = None
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
            email = str(raw.get("email") or "")
            account_id = account_slug(email)
        except (OSError, json.JSONDecodeError):
            continue
        account_state = root / "ipatool-state" / f"account-{account_id}"
        acc = pool.import_legacy_session(
            path,
            country="US",
            chat_state=chat_state if chat_state.is_dir() else None,
            account_state=account_state,
        )
        if acc:
            imported.append(acc)
    return imported


def format_account_list(accounts: Iterable[PoolAccount]) -> str:
    rows = list(accounts)
    if not rows:
        return "No Apple IDs in the pool yet. Use /addaccount <CC> <email>."
    lines = ["Storefront Apple IDs:"]
    now = time.time()
    for acc in rows:
        bits: list[str] = []
        if acc.cooling_down:
            mins = max(1, int((float(acc.cooldown_until) - now) / 60))
            bits.append(f"cooling ~{mins}m")
        bits.append(redact_proxy_url(acc.proxy))
        extra = f" ({', '.join(bits)})" if bits else ""
        lines.append(f"· {acc.country} — {acc.email}{extra}")
    lines.append("")
    lines.append("Tap an account below to delete it, or /removeaccount email@…")
    return "\n".join(lines)


def remove_account_keyboard(accounts: Iterable[PoolAccount]) -> dict | None:
    """Inline keyboard: one button per pool Apple ID (delete picker)."""
    rows: list[list[dict[str, str]]] = []
    for acc in accounts:
        label = f"{acc.country} · {acc.email}"
        if len(label) > 60:
            label = f"{acc.country} · {acc.email[:44]}…"
        # ra: = remove-account pick (confirm next). account_id is email slug.
        cb = f"ra:{acc.account_id}"
        if len(cb) > 64:
            cb = f"ra:{acc.account_id[:61]}"
        rows.append([{"text": label, "callback_data": cb}])
    if not rows:
        return None
    return {"inline_keyboard": rows}


def confirm_remove_account_keyboard(account_id: str) -> dict:
    """Yes / Cancel after picking an account from the delete dropdown."""
    aid = (account_id or "").strip()
    yes = f"rad:{aid}"
    if len(yes) > 64:
        yes = f"rad:{aid[:60]}"
    return {
        "inline_keyboard": [
            [
                {"text": "Yes, delete", "callback_data": yes},
                {"text": "Cancel", "callback_data": "ra:cancel"},
            ]
        ]
    }


def format_proxy_status(root: Path, accounts: Iterable[PoolAccount]) -> str:
    pool = load_proxy_pool(root)
    rows = list(accounts)
    lines = [
        f"Proxy pool: {len(pool)} configured "
        f"({'STORE_BOT_PROXIES and/or proxies.txt' if pool else 'none — using VPS IP'})",
    ]
    if pool:
        for i, px in enumerate(pool, 1):
            used = sum(1 for a in rows if a.proxy == px)
            lines.append(f"  {i}. {redact_proxy_url(px)} — {used} account(s)")
    lines.append("Sticky per Apple ID (same account → same egress IP).")
    lines.append("Set: /setproxy email@… socks5://user:pass@host:port")
    lines.append("Clear: /setproxy email@… clear")
    lines.append("Assign missing: /proxies assign")
    return "\n".join(lines)
