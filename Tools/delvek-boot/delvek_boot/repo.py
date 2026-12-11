"""Port of APP/Services/Repo/RepoModels.swift RepoParser dialect."""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from typing import Any

from . import config


@dataclass
class SourceApp:
    id: str
    name: str
    bundle: str
    subtitle: str
    version: str
    size_mb: str
    updated: str
    downloads: str
    description: str
    icon_url: str | None = None
    download_url: str | None = None
    screenshots: list[str] = field(default_factory=list)
    featured: bool = False
    beta: bool = False
    category: str | None = None


@dataclass
class ParsedRepo:
    name: str
    icon_url: str | None
    description: str | None
    author: str | None
    apps: list[SourceApp]
    news: list[dict[str, Any]] = field(default_factory=list)
    staff_picks: list[str] = field(default_factory=list)


def _first_url(d: dict[str, Any], keys: list[str]) -> str | None:
    for k in keys:
        v = d.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return None


def _map_app(a: dict[str, Any]) -> SourceApp | None:
    name = a.get("name") or a.get("displayName") or a.get("title")
    if not isinstance(name, str) or not name.strip():
        return None
    bundle = (
        a.get("bundleIdentifier")
        or a.get("bundleID")
        or a.get("bundle")
        or a.get("identifier")
        or "unknown.bundle"
    )
    bundle = str(bundle)
    subtitle = (
        a.get("subtitle")
        or a.get("developer")
        or a.get("developerName")
        or a.get("author")
        or a.get("category")
        or ""
    )
    desc = (
        a.get("localizedDescription")
        or a.get("description")
        or a.get("versionDescription")
        or a.get("summary")
        or ""
    )
    versions = a.get("versions") if isinstance(a.get("versions"), list) else []
    v0 = versions[0] if versions and isinstance(versions[0], dict) else {}

    version = (
        a.get("version")
        or v0.get("version")
        or a.get("versionString")
        or a.get("latestVersion")
        or "—"
    )
    version = str(version)

    size_mb = "—"
    for src in (a, v0):
        size = src.get("size")
        if isinstance(size, str) and size.strip():
            size_mb = size.strip()
            break
        if isinstance(size, (int, float)):
            size_mb = f"{float(size) / 1_048_576:.1f} MB"
            break
    if size_mb == "—" and isinstance(a.get("sizeMB"), str):
        size_mb = a["sizeMB"]

    updated = (
        a.get("versionDate")
        or v0.get("date")
        or a.get("updated")
        or a.get("lastUpdated")
        or "—"
    )
    updated = str(updated)

    downloads = "0"
    if isinstance(a.get("downloads"), int):
        downloads = str(a["downloads"])
    elif isinstance(a.get("downloadCount"), int):
        downloads = str(a["downloadCount"])
    elif isinstance(a.get("downloads"), str):
        downloads = a["downloads"]

    icon = _first_url(a, ["iconURL", "iconUrl", "icon"])
    dl = _first_url(v0, ["downloadURL", "url"]) or _first_url(
        a, ["downloadURL", "downloadUrl", "url", "ipa", "ipaURL", "ipa_url"]
    )

    shots: list[str] = []
    raw_shots = a.get("screenshots")
    if isinstance(raw_shots, list):
        for item in raw_shots:
            if isinstance(item, str):
                shots.append(item)
            elif isinstance(item, dict):
                u = item.get("imageURL") or item.get("url")
                if isinstance(u, str):
                    shots.append(u)
    elif isinstance(raw_shots, dict):
        for v in raw_shots.values():
            if isinstance(v, list):
                for item in v:
                    if isinstance(item, str):
                        shots.append(item)
                break
    elif isinstance(a.get("screenshotURLs"), list):
        shots = [s for s in a["screenshotURLs"] if isinstance(s, str)]

    return SourceApp(
        id=f"{bundle}@{version}",
        name=name.strip(),
        bundle=bundle,
        subtitle=str(subtitle),
        version=version,
        size_mb=size_mb,
        updated=updated,
        downloads=downloads,
        description=str(desc),
        icon_url=icon,
        download_url=dl,
        screenshots=shots,
        featured=bool(a.get("featured")),
        beta=bool(a.get("beta")),
        category=(a.get("category") or a.get("genre") or a.get("type")),
    )


def parse(data: Any, fallback_name: str = "Source") -> ParsedRepo:
    if isinstance(data, list):
        apps = [app for row in data if isinstance(row, dict) for app in [_map_app(row)] if app]
        return ParsedRepo(name=fallback_name, icon_url=None, description=None, author=None, apps=apps)

    if not isinstance(data, dict):
        raise ValueError("repo root must be object or array")

    name = (
        data.get("name")
        or data.get("repoName")
        or data.get("title")
        or data.get("sourceName")
        or fallback_name
    )
    name = str(name)
    if name.lower().endswith(" repo"):
        name = name[:-5]

    meta = data.get("META") if isinstance(data.get("META"), dict) else {}
    icon = _first_url(data, ["iconURL", "iconUrl", "icon", "repoIcon", "sourceIcon", "sourceicon"])
    if not icon:
        icon = _first_url(meta, ["repoIcon", "iconURL"])
    desc = data.get("description") or data.get("subtitle") or data.get("caption")
    author = data.get("author") or data.get("developer") or data.get("identifier")

    arr = (
        data.get("apps")
        or data.get("Applications")
        or data.get("items")
        or data.get("packages")
        or ((data.get("repo") or {}).get("apps") if isinstance(data.get("repo"), dict) else None)
        or []
    )
    if not isinstance(arr, list):
        arr = []
    apps = [app for row in arr if isinstance(row, dict) for app in [_map_app(row)] if app]

    news_raw = data.get("news") if isinstance(data.get("news"), list) else []
    news: list[dict[str, Any]] = []
    for i, n in enumerate(news_raw):
        if not isinstance(n, dict) or not n.get("title"):
            continue
        news.append(
            {
                "id": n.get("identifier") or f"news-{i}",
                "title": n["title"],
                "caption": n.get("caption") or "",
            }
        )

    picks: list[str] = []
    seen: set[str] = set()
    for e in data.get("staffPicks") or []:
        b = e if isinstance(e, str) else (e.get("bundleIdentifier") if isinstance(e, dict) else None)
        if isinstance(b, str) and b not in seen:
            seen.add(b)
            picks.append(b)

    return ParsedRepo(
        name=name,
        icon_url=icon,
        description=str(desc) if desc else None,
        author=str(author) if author else None,
        apps=apps,
        news=news,
        staff_picks=picks,
    )


def fetch_repo(url: str, timeout: float = 45.0) -> ParsedRepo:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": config.USER_AGENT,
            "Accept": "application/json",
        },
        method="GET",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read()
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"repo HTTP {e.code} for {url}") from e
    except urllib.error.URLError as e:
        raise RuntimeError(f"repo fetch failed: {e.reason}") from e

    cache = config.cache_dir() / "last-repo.json"
    try:
        cache.write_bytes(raw)
    except OSError:
        pass

    data = json.loads(raw.decode("utf-8"))
    host = url.split("//", 1)[-1].split("/", 1)[0]
    return parse(data, fallback_name=host)


def group_by_bundle(apps: list[SourceApp]) -> list[tuple[str, list[SourceApp]]]:
    """Newest-first groups keyed by bundle id (mirrors AppGroup)."""
    buckets: dict[str, list[SourceApp]] = {}
    order: list[str] = []
    for app in apps:
        if app.bundle not in buckets:
            buckets[app.bundle] = []
            order.append(app.bundle)
        buckets[app.bundle].append(app)
    return [(b, buckets[b]) for b in order]
