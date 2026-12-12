#!/usr/bin/env bash
# Grant Administration (operator) to one or more AS License codes.
# Usage:
#   export UNL_ADMIN_TOKEN=…   # from /opt/unl-license-api/.env
#   ./scripts/grant-operator.sh AS-A914F-5A4-51
set -euo pipefail

if [[ -z "${UNL_ADMIN_TOKEN:-}" ]]; then
  echo "Set UNL_ADMIN_TOKEN (same token as the web panel)." >&2
  exit 1
fi

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 AS-XXXXX-XXX-XX [more codes…]" >&2
  exit 1
fi

BASE="${UNL_API_BASE:-https://airshare.lol}"

for code in "$@"; do
  code="$(printf '%s' "$code" | tr '[:lower:]' '[:upper:]')"
  echo "→ operator for $code"
  curl -fsS -X PUT "$BASE/admin/licenses/$code" \
    -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
    -H "Content-Type: application/json" \
    -H "Accept: application/json" \
    -d '{"role":"operator","note":"Granted Administration","notifyMail":true,"notifyPopup":true}'
  echo
done
