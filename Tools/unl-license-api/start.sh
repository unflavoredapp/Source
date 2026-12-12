#!/bin/bash
# Load .env into the process. Prefer unquoted values:
#   UNL_ADMIN_TOKEN=hexhere
# Quoted values also work under bash `source`; PM2 env_file may keep the quotes —
# server.js strips wrapping quotes as a backstop.
set -euo pipefail
set -a
# shellcheck disable=SC1091
. /opt/unl-license-api/.env
set +a
exec node /opt/unl-license-api/server.js
