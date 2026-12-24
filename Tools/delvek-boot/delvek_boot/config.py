"""Paths and DB Identity for delvek-boot.

a-Shell's $HOME is not writable; Documents is. Everything lives under
Documents/Delvek for Files-app visibility and branding compatibility:
  Documents/Delvek/app/     importable build zips + `current`
  Documents/Delvek/config.json
  Documents/Delvek/cache/
  Documents/Delvek/out/
"""

from __future__ import annotations

import json
import os
import shutil
from pathlib import Path
from typing import Any

from . import VERSION

DEFAULT_REPO_URL = "https://delvek.net/repo.json"
# Prefer live env on each call (see decrypt_api_base) — import-time defaults
# miss STORE_BOT_DECRYPT_API and stick to stale hosts after _with_api_env.
DEFAULT_LICENSE_API = "https://fairdump.com"
DEFAULT_DECRYPT_API = "https://fairdump.com"
DEFAULT_BOOT_PUBLIC = os.environ.get("UNL_BOOT_PUBLIC_BASE", "https://fairdump.com")
USER_AGENT = f"delvek-boot/{VERSION} (a-Shell)"


def documents_dir() -> Path:
    home = Path(os.environ.get("HOME") or Path.home())
    docs = home / "Documents"
    return docs if docs.is_dir() else home


def delvek_dir() -> Path:
    """Branded home: Documents/Delvek (or $DELVEK_HOME)."""
    env = (os.environ.get("DELVEK_HOME") or os.environ.get("DELVEK_BOOT_HOME") or "").strip()
    if env:
        d = Path(env)
    else:
        d = documents_dir() / "Delvek"
    d.mkdir(parents=True, exist_ok=True)
    _migrate_legacy(d)
    return d


# Back-compat alias used elsewhere in the package.
def boot_dir() -> Path:
    return delvek_dir()


def app_dir() -> Path:
    d = delvek_dir() / "app"
    d.mkdir(parents=True, exist_ok=True)
    return d


def cache_dir() -> Path:
    d = delvek_dir() / "cache"
    d.mkdir(parents=True, exist_ok=True)
    return d


def out_dir() -> Path:
    d = delvek_dir() / "out"
    d.mkdir(parents=True, exist_ok=True)
    return d


def config_path() -> Path:
    return delvek_dir() / "config.json"


def _migrate_legacy(target: Path) -> None:
    """Pull config/sources from older Documents/delvek-boot if Delvek is empty."""
    cfg = target / "config.json"
    if cfg.is_file():
        return
    docs = documents_dir()
    for old in (docs / "delvek-boot" / "config.json", docs / ".delvek-boot" / "config.json"):
        if old.is_file():
            try:
                shutil.copy2(old, cfg)
            except OSError:
                pass
            return


def load_config() -> dict[str, Any]:
    path = config_path()
    if not path.is_file():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def save_config(data: dict[str, Any]) -> None:
    path = config_path()
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(path)


def get_as_code() -> str:
    env = (os.environ.get("DELVEK_BOOT_AS_CODE") or os.environ.get("AS_CODE") or "").strip()
    if env:
        return env.upper()
    cfg = load_config()
    code = str(cfg.get("as_code") or cfg.get("code") or cfg.get("license") or "").strip()
    return code.upper()


def set_as_code(code: str) -> None:
    cfg = load_config()
    cfg["as_code"] = code.strip().upper()
    cfg["mode"] = "login"
    save_config(cfg)


def clear_as_code() -> None:
    cfg = load_config()
    cfg.pop("as_code", None)
    cfg.pop("code", None)
    cfg.pop("license", None)
    cfg["mode"] = "guest"
    save_config(cfg)


def get_mode() -> str:
    """Session mode: login | guest."""
    cfg = load_config()
    mode = str(cfg.get("mode") or "").strip().lower()
    if mode in ("login", "guest"):
        return mode
    return "login" if get_as_code() else "guest"


def set_mode(mode: str) -> None:
    cfg = load_config()
    cfg["mode"] = "login" if mode == "login" else "guest"
    save_config(cfg)


def is_guest() -> bool:
    return get_mode() != "login" or not get_as_code()


def is_logged_in() -> bool:
    return get_mode() == "login" and bool(get_as_code())


def license_api_base() -> str:
    for key in (
        "STORE_BOT_LICENSE_API",
        "UNL_API_BASE",
        "DELVEK_BOOT_LICENSE_API",
    ):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            return raw.rstrip("/")
    cfg = load_config()
    return str(cfg.get("license_api") or DEFAULT_LICENSE_API).rstrip("/")


def decrypt_api_base() -> str:
    """Decrypt / FairPlay API host.

    Honors store-bot env (``STORE_BOT_DECRYPT_API``) and runtime overrides from
    ``phone_decrypt._with_api_env``. Must not freeze ``decrypt.team`` at import
    time — that host rejects ``IL-`` loreIDs and breaks phone FairPlay queue.
    """
    for key in (
        "STORE_BOT_DECRYPT_API",
        "UNL_DECRYPT_API",
        "DELVEK_BOOT_DECRYPT_API",
    ):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            return raw.rstrip("/")
    cfg = load_config()
    return str(cfg.get("decrypt_api") or DEFAULT_DECRYPT_API).rstrip("/")


def boot_public_base() -> str:
    cfg = load_config()
    return str(cfg.get("boot_public") or DEFAULT_BOOT_PUBLIC).rstrip("/")


def extra_sources() -> list[dict[str, str]]:
    cfg = load_config()
    raw = cfg.get("sources") or []
    out: list[dict[str, str]] = []
    if isinstance(raw, list):
        for item in raw:
            if isinstance(item, dict) and item.get("url"):
                out.append(
                    {
                        "id": str(item.get("id") or item["url"]),
                        "name": str(item.get("name") or item["url"]),
                        "url": str(item["url"]),
                    }
                )
            elif isinstance(item, str) and item.strip():
                url = item.strip()
                out.append({"id": url, "name": url, "url": url})
    return out


def add_source(url: str, name: str | None = None) -> None:
    cfg = load_config()
    sources = list(cfg.get("sources") or [])
    url = url.strip()
    entry = {"id": url, "name": (name or url).strip(), "url": url}
    sources = [s for s in sources if not (isinstance(s, dict) and s.get("url") == url)]
    sources.append(entry)
    cfg["sources"] = sources
    save_config(cfg)
