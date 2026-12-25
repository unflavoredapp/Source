"""Acquired dylib sets the Telegram bot can add with Tweak it."""

from __future__ import annotations

import json
import os
import re
from pathlib import Path


def library_dir() -> Path:
    raw = (os.environ.get("IPALORE_DYLIB_LIBRARY") or "").strip()
    if raw:
        return Path(raw)
    return Path("/var/lib/ipalore/dylib-library")


def _folder_identity(folder: Path) -> tuple[str, str]:
    name = ""
    bundle = ""
    meta_path = folder / "app.json"
    if meta_path.is_file():
        try:
            loaded = json.loads(meta_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            loaded = {}
        if isinstance(loaded, dict):
            name = str(loaded.get("name") or "").strip()
            bundle = str(loaded.get("bundleId") or "").strip()
    if not name or not bundle:
        match = re.fullmatch(r"(.+) \(([^)]+)\)", folder.name)
        if match:
            name = name or match.group(1).strip()
            bundle = bundle or match.group(2).strip()
    return name, bundle


def _folder_matches_app(folder: Path, title: str, bundle_id: str) -> bool:
    folder_name, folder_bundle = _folder_identity(folder)
    want_title = str(title or "").strip().lower()
    want_bundle = str(bundle_id or "").strip().lower()
    if want_bundle and folder_bundle.lower() == want_bundle:
        return True
    if want_title and folder_name.lower() == want_title:
        return True
    return False


def _dylib_files(folder: Path) -> list[Path]:
    if not folder.is_dir():
        return []
    return [
        child
        for child in sorted(folder.iterdir(), key=lambda item: item.name.lower())
        if child.is_file() and child.name.lower().endswith(".dylib")
    ]


def _repo_label(repo: str, name: str = "") -> str:
    label = str(name or "").strip()
    if label:
        return label
    raw = str(repo or "").strip()
    return raw or "Saved library"


def sets_for_app(title: str, bundle_id: str, *, library: Path | None = None) -> list[dict]:
    """Return the same acquired sets the website Tweak it card lists."""
    if not str(title or "").strip() and not str(bundle_id or "").strip():
        return []
    root = Path(library) if library is not None else library_dir()
    if not root.is_dir():
        return []
    sets: list[dict] = []
    for folder in sorted(root.iterdir(), key=lambda item: item.name.lower()):
        if not folder.is_dir() or not _folder_matches_app(folder, title, bundle_id):
            continue
        set_name, _bundle = _folder_identity(folder)
        set_name = set_name or folder.name
        legacy = _dylib_files(folder)
        if legacy:
            sets.append({
                "id": folder.name + "/saved",
                "repo": "",
                "name": "Saved library",
                "repoName": "Saved library",
                "dylibs": legacy,
            })
        for child in sorted(folder.iterdir(), key=lambda item: item.name.lower()):
            if not child.is_dir():
                continue
            files = _dylib_files(child)
            if not files:
                continue
            meta = {}
            meta_path = child / "set.json"
            if meta_path.is_file():
                try:
                    loaded = json.loads(meta_path.read_text(encoding="utf-8"))
                    if isinstance(loaded, dict):
                        meta = loaded
                except (OSError, json.JSONDecodeError):
                    meta = {}
            repo = str(meta.get("repo") or "")
            sets.append({
                "id": folder.name + "/" + child.name,
                "repo": repo,
                "name": set_name,
                "repoName": _repo_label(repo, str(meta.get("name") or "")),
                "dylibs": files,
            })
    return sets


def set_label(row: dict) -> str:
    """Website Tweak it labels each row with the set name."""
    return str(row.get("name") or "Set").strip() or "Set"
