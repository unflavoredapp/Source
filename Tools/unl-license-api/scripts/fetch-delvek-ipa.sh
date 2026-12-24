#!/usr/bin/env bash
#
# Fetch a DELvEK IPA from a public GitHub Release and (optionally) stage it
# under Apache DocumentRoot + republish the updates feed.
#
# Usage (on the VPS, as root — no sudo needed):
#   ./fetch-delvek-ipa.sh                 # latest app-* release
#   ./fetch-delvek-ipa.sh 3.8.9           # specific version
#   DEST_DIR=/var/www/fairdump.com/releases ./fetch-delvek-ipa.sh 3.8.9
#   PUBLISH=1 ./fetch-delvek-ipa.sh 3.8.9 # also PUT /admin/updates
#
# Or skip the VPS mirror entirely and point the feed at GitHub:
#   ipa=https://github.com/unflavoredapp/Source/releases/download/app-3.8.9/delvek-3.8.9.ipa
#
set -euo pipefail

REPO="${REPO:-unflavoredapp/Source}"
VERSION="${1:-}"
DEST_DIR="${DEST_DIR:-/var/www/fairdump.com/releases}"
API_BASE="${UNL_API_BASE:-https://fairdump.com}"
PUBLISH="${PUBLISH:-0}"

if [[ -z "$VERSION" ]]; then
  TAG=$(gh release list -R "$REPO" --limit 20 --json tagName,isLatest \
    --jq '[.[] | select(.tagName|startswith("app-"))] | (map(select(.isLatest)) + .)[0].tagName // empty')
  if [[ -z "$TAG" ]]; then
    echo "ERROR: no app-* GitHub Release found on $REPO" >&2
    exit 1
  fi
  VERSION="${TAG#app-}"
else
  VERSION="${VERSION#v}"
  VERSION="${VERSION#app-}"
  TAG="app-$VERSION"
fi

ASSET="delvek-${VERSION}.ipa"
URL="https://github.com/${REPO}/releases/download/${TAG}/${ASSET}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "→ $URL"
HTTP=$(curl -sL -o "$TMP/$ASSET" -w '%{http_code}' "$URL")
if [[ "$HTTP" != "200" ]]; then
  echo "ERROR: download HTTP $HTTP for $URL" >&2
  exit 1
fi
# IPA is a zip (PK…)
MAGIC=$(od -An -tx1 -N2 "$TMP/$ASSET" | tr -d ' \n')
if [[ "$MAGIC" != "504b" ]]; then
  echo "ERROR: downloaded file is not a zip/IPA (magic=$MAGIC)" >&2
  exit 1
fi

SIZE=$(stat -c%s "$TMP/$ASSET" 2>/dev/null || stat -f%z "$TMP/$ASSET")
mkdir -p "$DEST_DIR"
cp -f "$TMP/$ASSET" "$DEST_DIR/$ASSET"
chmod 644 "$DEST_DIR/$ASSET"
echo "staged $DEST_DIR/$ASSET ($SIZE bytes)"

if [[ "$PUBLISH" == "1" ]]; then
  if [[ -z "${UNL_ADMIN_TOKEN:-}" && -f /opt/unl-license-api/.env ]]; then
    # shellcheck disable=SC1091
    UNL_ADMIN_TOKEN=$(grep ^UNL_ADMIN_TOKEN= /opt/unl-license-api/.env | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
    export UNL_ADMIN_TOKEN
  fi
  if [[ -z "${UNL_ADMIN_TOKEN:-}" ]]; then
    echo "ERROR: set UNL_ADMIN_TOKEN to publish the feed" >&2
    exit 1
  fi
  BUILD="${BUILD:-}"
  if [[ -z "$BUILD" ]]; then
    # 3.8.9 → 389 when build omitted
    BUILD=$(printf '%s' "$VERSION" | tr -d '.')
  fi
  curl -fsS -X PUT "$API_BASE/admin/updates" \
    -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
    -H "Content-Type: application/json" \
    -d "$(jq -nc \
      --arg version "$VERSION" \
      --arg build "$BUILD" \
      --arg ipa "$URL" \
      --argjson size "$SIZE" \
      '{version:$version,build:$build,name:"DELvEK",bundle_id:"bot.delvek.app",ipa:$ipa,size:$size}')"
  echo
  curl -fsS "$API_BASE/updates"
  echo
fi

echo "OK  feed ipa URL (GitHub): $URL"
echo "    local mirror:          $DEST_DIR/$ASSET"
