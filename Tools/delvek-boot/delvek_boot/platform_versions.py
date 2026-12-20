#!/usr/bin/env python3
"""Print tvOS or visionOS version history as JSON for the website."""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from delvek_boot import ipatool_fetch, store_accounts  # noqa: E402


def _load_env_file(path: Path) -> None:
    if not path.is_file():
        return
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        raw = line.strip()
        if not raw or raw.startswith("#") or "=" not in raw:
            continue
        key, value = raw.split("=", 1)
        key = key.strip()
        if key and key not in os.environ:
            os.environ[key] = value.strip().strip('"').strip("'")


def main(argv: list[str]) -> int:
    _load_env_file(Path("/opt/ipalore/secrets/store-bot.env"))
    if len(argv) < 3:
        print(json.dumps({"ok": False, "error": "usage: platform_versions.py ADAM PLATFORM"}))
        return 2
    adam = "".join(ch for ch in argv[1] if ch.isdigit())
    platform = str(argv[2] or "").strip().lower()
    if platform in ("tv", "tvos", "appletvos"):
        platform = "appletv"
    elif platform in ("vision", "xros"):
        platform = "visionos"
    if platform in ("ipad", "ipados"):
        platform = "ipad"
    elif platform in ("watch", "watchos"):
        platform = "watchos"
    if not adam or platform not in ("appletv", "visionos", "ipad", "watchos"):
        print(json.dumps({"ok": False, "error": "platform versions need an app id and tvOS, visionOS, iPadOS, or watchOS"}))
        return 2
    data_root = Path(os.environ.get("STORE_BOT_DIR") or "/var/lib/ipalore-store-bot")
    accounts = store_accounts.AccountPool(data_root).list_accounts()
    rows = []
    for acc in accounts:
        try:
            ipatool_fetch.purchase_license(
                adam,
                root=data_root,
                account_id=acc.account_id,
                platform=platform,
            )
            found = ipatool_fetch.list_versions(
                adam,
                root=data_root,
                account_id=acc.account_id,
                platform=platform,
            )
        except Exception:
            found = []
        rows = [
            row for row in found
            if isinstance(row, dict)
            and str(row.get("versionId") or "").strip()
            and str(row.get("versionString") or "").strip()
            and str(row.get("versionString") or "").strip() != str(row.get("versionId") or "").strip()
        ]
        if rows:
            break
    print(json.dumps({"ok": True, "adamId": adam, "platform": platform, "versions": rows}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
