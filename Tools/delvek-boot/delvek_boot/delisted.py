"""Find App Store apps that Apple no longer lists.

Name search uses the same Agzy catalog and curated name directory as the
iOS Delisted Apps sheet. A hit is kept only when iTunes lookup succeeds and
returns no store listing.
"""

from __future__ import annotations

import json
import re
import urllib.parse
import urllib.request
from pathlib import Path

_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15"
_DIRECTORY_PATHS = (
    Path(__file__).resolve().parent / "app-name-directory.json",
    Path(__file__).resolve().parents[3] / "APP" / "Resources" / "app-name-directory.json",
)


def normalize(text: str) -> str:
    folded = str(text or "").casefold()
    return "".join(ch for ch in folded if ch.isalnum())


def _directory() -> list[dict]:
    for path in _DIRECTORY_PATHS:
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        if isinstance(data, list):
            return [row for row in data if isinstance(row, dict)]
    return []


def directory_matches(term: str) -> list[dict]:
    needle = normalize(term)
    if not needle:
        return []
    hits = []
    for entry in _directory():
        names = [str(entry.get("name") or "")]
        aliases = entry.get("aliases")
        if isinstance(aliases, list):
            names.extend(str(alias) for alias in aliases)
        if any(
            normalize(name) and (needle in normalize(name) or normalize(name) in needle)
            for name in names
        ):
            hits.append(entry)
    return hits


def _get_json(url: str, *, timeout: float = 12.0) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": _UA, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        payload = json.loads(resp.read().decode("utf-8") or "{}")
    return payload if isinstance(payload, dict) else {}


def itunes_listed(adam_id: str, *, country: str = "us") -> bool | None:
    """True if the store still lists the app, False if lookup is empty, None if unknown."""
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    if not adam:
        return None
    url = (
        "https://itunes.apple.com/lookup?country="
        + urllib.parse.quote((country or "us").lower())
        + "&id="
        + urllib.parse.quote(adam)
    )
    try:
        payload = _get_json(url, timeout=8)
    except Exception:
        return None
    results = payload.get("results")
    if not isinstance(results, list):
        return None
    return bool(results)


def agzy_metadata(adam_id: str) -> dict:
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    if not adam:
        return {}
    try:
        payload = _get_json(
            "https://app.agzy.cn/searchVersion?appid=" + urllib.parse.quote(adam),
            timeout=12,
        )
    except Exception:
        return {}
    if int(payload.get("code") or 0) not in (0, 200) and not payload.get("name"):
        return {}
    name = str(payload.get("name") or "").strip()
    bundle = str(payload.get("bundleId") or "").strip()
    if not name and not bundle:
        return {}
    return {
        "trackId": adam,
        "trackName": name,
        "bundleId": bundle,
        "version": str(payload.get("version") or "").strip(),
        "artworkUrl": "",
        "price": None,
        "delisted": True,
    }


def agzy_search(term: str, *, country: str = "us", limit: int = 15) -> list[dict]:
    query = str(term or "").strip()
    if len(query) < 2:
        return []
    url = (
        "https://app.agzy.cn/searchApp?country="
        + urllib.parse.quote((country or "us").lower())
        + "&name="
        + urllib.parse.quote(query)
        + "&limit="
        + str(max(1, min(int(limit or 15), 15)))
    )
    try:
        payload = _get_json(url, timeout=12)
    except Exception:
        return []
    rows = payload.get("data") if isinstance(payload.get("data"), list) else []
    out = []
    for item in rows:
        if not isinstance(item, dict):
            continue
        adam = str(item.get("appId") or "").strip()
        name = str(item.get("name") or "").strip()
        if not adam.isdigit() or not name:
            continue
        price = item.get("price")
        out.append({
            "trackId": adam,
            "trackName": name,
            "bundleId": str(item.get("bundleId") or "").strip(),
            "version": str(item.get("version") or "").strip(),
            "artworkUrl": str(item.get("pic") or "").strip(),
            "price": price,
            "delisted": True,
        })
    return out


def _paid(price) -> bool:
    text = str(price or "").strip()
    if not text or text.lower() == "free":
        return False
    digits = re.sub(r"[^0-9.]", "", text)
    try:
        return float(digits) > 0
    except ValueError:
        return False


def search_delisted(term: str, *, country: str = "us") -> list[dict]:
    """Delisted apps whose name matches ``term``, directory hits first."""
    query = str(term or "").strip()
    if len(query) < 2:
        return []
    found: list[dict] = []
    seen: set[str] = set()

    def add(row: dict) -> None:
        adam = str(row.get("trackId") or "").strip()
        if not adam or adam in seen:
            return
        listed = itunes_listed(adam, country=country)
        if listed is not False:
            return
        meta = agzy_metadata(adam)
        merged = dict(row)
        if meta:
            for key in ("trackName", "bundleId", "version"):
                if meta.get(key) and not merged.get(key):
                    merged[key] = meta[key]
            if meta.get("trackName"):
                merged["trackName"] = str(row.get("trackName") or meta.get("trackName") or "")
        if _paid(merged.get("price")):
            return
        seen.add(adam)
        found.append(merged)

    for entry in directory_matches(query):
        add({
            "trackId": str(entry.get("id") or "").strip(),
            "trackName": str(entry.get("name") or "").strip(),
            "bundleId": "",
            "version": "",
            "artworkUrl": "",
            "price": None,
            "delisted": True,
        })
    for item in agzy_search(query, country=country):
        add(item)
    return found


def metadata_for_adam(adam_id: str, *, country: str = "us") -> dict:
    """Catalog card for an id iTunes no longer returns. Empty if still listed or unknown."""
    if itunes_listed(adam_id, country=country) is not False:
        return {}
    meta = agzy_metadata(adam_id)
    if meta:
        return meta
    for entry in _directory():
        if str(entry.get("id") or "") == "".join(ch for ch in str(adam_id or "") if ch.isdigit()):
            return {
                "trackId": str(entry.get("id") or ""),
                "trackName": str(entry.get("name") or ""),
                "bundleId": "",
                "version": "",
                "artworkUrl": "",
                "price": None,
                "delisted": True,
            }
    adam = "".join(ch for ch in str(adam_id or "") if ch.isdigit())
    if not adam:
        return {}
    # iTunes no longer lists this id. Keep the id even when mirrors have no card.
    return {
        "trackId": adam,
        "trackName": "",
        "bundleId": "",
        "version": "",
        "artworkUrl": "",
        "price": 0,
        "delisted": True,
    }


def explain_download_error(adam_id: str, message: str) -> str:
    """Replace Apple's purchase refusal with the delisted-app reason."""
    text = str(message or "").strip()
    low = text.lower()
    if not any(
        hint in low
        for hint in (
            "temporarily unavailable",
            "param 'game'",
            "license is required",
            "license not found",
        )
    ):
        return text
    if itunes_listed(adam_id) is not False:
        return text
    return (
        "This app is no longer on the App Store. "
        "Apple only provides the download to an account that already acquired it."
    )


def adam_for_bundle(bundle_id: str, *, country: str = "us") -> str:
    bundle = str(bundle_id or "").strip()
    if not bundle or "." not in bundle:
        return ""
    for row in search_delisted(bundle, country=country):
        if str(row.get("bundleId") or "").strip().lower() == bundle.lower():
            return str(row.get("trackId") or "")
    # Directory names are not bundle ids. Resolve each curated delisted app.
    for entry in _directory():
        adam = str(entry.get("id") or "").strip()
        meta = metadata_for_adam(adam, country=country)
        if str(meta.get("bundleId") or "").strip().lower() == bundle.lower():
            return adam
    return ""
