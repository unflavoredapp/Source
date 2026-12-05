#!/usr/bin/env bash
# Copy the playable web build into the iOS app bundle resources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/web"
DST="$ROOT/ios/Depthkeep/web"
rm -rf "$DST"
mkdir -p "$DST"
# Prefer rsync when present; fall back to cp for minimal environments.
if command -v rsync >/dev/null 2>&1; then
  rsync -a --delete --exclude node_modules --exclude package.json "$SRC/" "$DST/"
else
  cp -a "$SRC"/. "$DST"/
  rm -rf "$DST/node_modules" "$DST/package.json"
fi
echo "Synced web -> ios/Depthkeep/web"
