#!/usr/bin/env bash
# Install majd/ipatool (SAP-signed App Store CLI) for the Telegram store bot.
set -euo pipefail

RELEASE="${IPATOOL_VERSION:-2.8.1}"
DEST="${1:-${STORE_BOT_DIR:-$HOME/.delvek-store-bot}/bin}"
mkdir -p "$DEST"

arch="$(uname -m)"
os="$(uname -s)"
case "$os-$arch" in
  Linux-x86_64|Linux-amd64) asset="ipatool-${RELEASE}-linux-amd64" ;;
  Linux-aarch64|Linux-arm64) asset="ipatool-${RELEASE}-linux-arm64" ;;
  Darwin-arm64) asset="ipatool-${RELEASE}-macos-arm64" ;;
  Darwin-x86_64) asset="ipatool-${RELEASE}-macos-amd64" ;;
  *)
    echo "Unsupported platform: $os $arch" >&2
    exit 1
    ;;
esac

url="https://github.com/majd/ipatool/releases/download/v${RELEASE}/${asset}.tar.gz"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading $url"
curl -fsSL "$url" -o "$tmp/ipatool.tgz"
tar -xzf "$tmp/ipatool.tgz" -C "$tmp"
bin="$(
  find "$tmp" -type f \( -name 'ipatool' -o -name 'ipatool-*' \) \
    ! -name '*.sha256sum' ! -name '*.tar.gz' ! -name '*.tgz' ! -name '*.gz' \
    | head -1
)"
if [[ -z "$bin" || ! -f "$bin" ]]; then
  echo "ipatool binary missing from archive" >&2
  exit 1
fi
# Reject archives / scripts accidentally matched by the glob.
if ! file "$bin" | grep -Eq 'ELF|Mach-O|executable'; then
  echo "expected an executable, got: $(file "$bin")" >&2
  exit 1
fi
install -m 755 "$bin" "$DEST/ipatool"
echo "Installed $DEST/ipatool"
echo "Export: STORE_BOT_IPATOOL=$DEST/ipatool"
"$DEST/ipatool" --help >/dev/null
echo "OK — first login may download ~50 MB of SAP assets under \$HOME/.cache/ipatool"
