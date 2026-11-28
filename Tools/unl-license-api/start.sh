#!/bin/bash
set -a
. /opt/unl-license-api/.env
set +a
exec node /opt/unl-license-api/server.js
