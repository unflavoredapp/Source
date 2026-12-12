#!/bin/sh
# Build FairPlayedWork/deps/fp-run from FairPlayedCore sources (a-Shell clang).
#
# Usage:
#   ./build.sh [outPath]
#
# Default outPath: ./fp-run (cwd). fprun.py passes FairPlayedWork/deps/fp-run.

set -eu

HERE="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
cd "$HERE"
OUT="${1:-$HERE/fp-run}"
OUTDIR="$(dirname "$OUT")"
mkdir -p "$OUTDIR"

CC="${CC:-clang}"
CFLAGS="${CFLAGS:--O2 -fPIC}"
# a-Shell / iOS: FairPlayedCore needs Darwin headers already on device.
EXTRA="${EXTRA_CFLAGS:-}"

SOURCES="main.c fpcore.c FPBridge.c zipio.c"

echo "fp-run: compiling with $CC → $OUT"
# shellcheck disable=SC2086
"$CC" $CFLAGS $EXTRA \
  -I"$HERE" \
  -o "$OUT" \
  $SOURCES \
  -lm -ldl

chmod 755 "$OUT" 2>/dev/null || true
echo "fp-run: ok $($OUT 2>/dev/null | head -1 || true)"
ls -la "$OUT"
