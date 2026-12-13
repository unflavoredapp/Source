#!/usr/bin/env bash
# pm2 launcher for the Telegram Store bot on the VPS.
set -euo pipefail
cd "$(dirname "$0")"
set -a
# shellcheck disable=SC1091
source .env
set +a
exec python3 telegram_store_bot.py
