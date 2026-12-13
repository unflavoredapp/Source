#!/usr/bin/env python3
"""JSON RPC for Telegram Premium login (called by unl-license-api).

Usage:
  echo '{"op":"status"}' | python3 scripts/tg_login_rpc.py
  echo '{"op":"send_code","apiId":123,"apiHash":"...","phone":"+1...","channel":"-100..."}' | python3 ...
  echo '{"op":"sign_in","code":"12345"}' | python3 ...
  echo '{"op":"sign_in","password":"..."}' | python3 ...
  echo '{"op":"disconnect"}' | python3 ...
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

_HERE = Path(__file__).resolve().parents[1]
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import tg_login_service  # noqa: E402


def main() -> int:
    raw = sys.stdin.read()
    try:
        req = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError:
        print(json.dumps({"ok": False, "error": "invalid_json"}))
        return 1
    if not isinstance(req, dict):
        print(json.dumps({"ok": False, "error": "invalid_request"}))
        return 1

    root = Path(os.environ.get("STORE_BOT_DIR") or "/var/lib/store-bot")
    op = str(req.get("op") or "").strip()
    try:
        if op == "status":
            out = tg_login_service.status(root)
        elif op == "send_code":
            out = tg_login_service.send_code(
                api_id=int(req.get("apiId") or 0),
                api_hash=str(req.get("apiHash") or ""),
                phone=str(req.get("phone") or ""),
                channel=str(req.get("channel") or ""),
                root=root,
            )
        elif op == "sign_in":
            out = tg_login_service.sign_in(
                code=str(req.get("code") or ""),
                password=str(req.get("password") or ""),
                root=root,
            )
        elif op == "disconnect":
            out = tg_login_service.disconnect(root)
        else:
            out = {"ok": False, "error": "unknown_op"}
    except Exception as e:
        out = {"ok": False, "error": str(e)}
    print(json.dumps(out))
    return 0 if out.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
