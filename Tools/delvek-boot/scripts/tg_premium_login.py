#!/usr/bin/env python3
"""One-time Telegram Premium user login for channel IPA staging.

Creates `$STORE_BOT_DIR/tg-user.session`. The Premium account uploads IPAs into
``STORE_BOT_TG_CHANNEL``; the store bot (admin there) copies them to users.

Requires https://my.telegram.org API credentials:

  export STORE_BOT_TG_API_ID=12345
  export STORE_BOT_TG_API_HASH=...
  export STORE_BOT_TG_CHANNEL=-100xxxxxxxxxx
  export STORE_BOT_DIR=/var/lib/store-bot
  python3 Tools/delvek-boot/scripts/tg_premium_login.py

You will be prompted for phone + login code (and 2FA if enabled).
"""

from __future__ import annotations

import asyncio
import os
import sys
from pathlib import Path

_HERE = Path(__file__).resolve().parents[1]
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from delvek_boot import tg_user_send  # noqa: E402


async def main() -> int:
    creds = tg_user_send.api_credentials()
    if creds is None:
        print("Set STORE_BOT_TG_API_ID and STORE_BOT_TG_API_HASH first.", file=sys.stderr)
        return 2
    api_id, api_hash = creds
    try:
        from telethon import TelegramClient
    except ImportError:
        print("Install telethon first: pip3 install telethon", file=sys.stderr)
        return 2

    root = Path(os.environ.get("STORE_BOT_DIR") or (Path.home() / ".delvek-store-bot"))
    root.mkdir(parents=True, exist_ok=True)
    path = tg_user_send.session_path(root)
    print(f"Session file: {path}")
    client = TelegramClient(str(path), api_id, api_hash)
    await client.start()
    me = await client.get_me()
    premium = bool(getattr(me, "premium", False))
    print(
        f"Logged in as {me.username or me.id}"
        f" · premium={'yes' if premium else 'no'}"
    )
    if not premium:
        print("Warning: this account is not Telegram Premium — large uploads may still fail.")
    await client.disconnect()
    print("OK — restart store-bot to use Premium attachments.")
    return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
