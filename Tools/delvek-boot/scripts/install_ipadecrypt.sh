#!/usr/bin/env bash
# Install londek/ipadecrypt (offline FairPlay decrypt after one-time JB mint).
set -euo pipefail

RELEASE="${IPADECRYPT_VERSION:-0.9.0}"
DEST="${1:-${STORE_BOT_DIR:-$HOME/.delvek-store-bot}/bin}"
mkdir -p "$DEST"

arch="$(uname -m)"
os="$(uname -s)"
case "$os-$arch" in
  Linux-x86_64|Linux-amd64) asset="ipadecrypt_${RELEASE}_linux_amd64" ;;
  Linux-aarch64|Linux-arm64) asset="ipadecrypt_${RELEASE}_linux_arm64" ;;
  Darwin-arm64) asset="ipadecrypt_${RELEASE}_darwin_arm64" ;;
  Darwin-x86_64) asset="ipadecrypt_${RELEASE}_darwin_amd64" ;;
  *)
    echo "Unsupported platform: $os $arch" >&2
    exit 1
    ;;
esac

url="https://github.com/londek/ipadecrypt/releases/download/v${RELEASE}/${asset}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading $url"
curl -fsSL "$url" -o "$tmp/ipadecrypt"
# Reject non-executables when `file` is available (some VPS images omit it).
if command -v file >/dev/null 2>&1; then
  if ! file "$tmp/ipadecrypt" | grep -Eq 'ELF|Mach-O|executable'; then
    echo "expected an executable, got: $(file "$tmp/ipadecrypt")" >&2
    exit 1
  fi
fi
install -m 755 "$tmp/ipadecrypt" "$DEST/ipadecrypt"
echo "Installed $DEST/ipadecrypt"
echo "Export: STORE_BOT_IPADECRYPT=$DEST/ipadecrypt"
if ! "$DEST/ipadecrypt" --help >/dev/null 2>&1; then
  echo "installed binary is not runnable on this host: $DEST/ipadecrypt" >&2
  exit 1
fi
echo "OK — one-time mint: \$STORE_BOT_IPADECRYPT bootstrap --root-dir \$STORE_BOT_DIR/ipadecrypt"
echo "    (needs a jailbroken device once per Apple ID; then VPS decrypt is offline)"
