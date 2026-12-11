#!/bin/sh
# DELvEK boot for a-Shell or a-Shell mini (App Store). Paste into either and press Return:
#   curl -fsSL https://raw.githubusercontent.com/unflavoredapp/Source/cursor/delvek-boot-real-1017/Tools/delvek-boot/install.sh | sh
#
# Advanced installer: downloads a versioned zip, SHA-256 checks it, then
# Python *imports* the package straight from that zip (sys.path) and places
# the build under Documents/Delvek for branding / a-Shell compatibility:
#
#   Documents/Delvek/app/delvek-boot-<sha>.zip   ← importable package + deps
#   Documents/Delvek/config.json · cache/ · out/
#   Documents/bin/delvek  (+ delvek-boot alias)
#
# a-Shell's sh without -c is dash — no exit (closes the window), no cd
# (sticky), no python3 -c (args get re-split). Start the app on the last
# line only. DELVEK_BOOT_NO_START=1 installs without launching.

SHA256=556b577dcfdb84450c081942d533979ff8926a2d24473429ffc49cc60f53fb06
VERSION=0.3.0
BRANCH="${DELVEK_BOOT_BRANCH:-cursor/delvek-boot-real-1017}"
FILE=bin/delvek-boot.zip
BASES="${DELVEK_BOOT_BASE:-https://raw.githubusercontent.com/unflavoredapp/Source/$BRANCH https://cdn.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH https://fastly.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH https://gcore.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH}"

DOCS="$HOME/Documents"
ROOT="$DOCS/Delvek"
WORK="$ROOT/install"
ok=1
installed=0

if [ "$TERM_PROGRAM" != "a-Shell" ]; then
  echo "DELvEK boot runs in a-Shell or a-Shell mini, free on the"
  echo "App Store. Open one of them and paste this line there:"
  echo "  curl -fsSL https://raw.githubusercontent.com/unflavoredapp/Source/$BRANCH/Tools/delvek-boot/install.sh | sh"
  ok=0
fi

if [ "$ok" = 1 ]; then
  rm -rf "$WORK"
  if ! mkdir -p "$WORK" "$ROOT/app" "$DOCS/bin" 2>/dev/null; then
    echo "DELvEK boot can't write in $DOCS."
    ok=0
  fi
fi

if [ "$ok" = 1 ]; then
  # check.py: SHA-256, then import delvek_boot.update from the zip itself and
  # place() under Documents/Delvek. Written with dash printf — heredoc+cat
  # hung a-Shell before. Drop any earlier delvek_boot modules first so a
  # stale extracted copy can't win the import.
  printf '%s\n' \
    'import hashlib' \
    'import sys' \
    '' \
    'path, want, done, base = sys.argv[1:5]' \
    'host = base.split("://")[-1].split("/")[0]' \
    'try:' \
    '    with open(path, "rb") as f:' \
    '        data = f.read()' \
    'except OSError:' \
    '    data = b""' \
    'if not data:' \
    '    print("No answer from %s; trying the next." % host)' \
    'elif hashlib.sha256(data).hexdigest() != want:' \
    '    print("The copy from %s is not the build this install line carries." % host)' \
    'else:' \
    '    for name in [m for m in list(sys.modules) if m == "delvek_boot" or m.startswith("delvek_boot.")]:' \
    '        del sys.modules[name]' \
    '    sys.path.insert(0, path)' \
    '    from delvek_boot import update' \
    '    version = update.place(path, want)' \
    '    with open(done, "w") as f:' \
    '        f.write(version)' \
    '    print("DELvEK boot %s is installed under Documents/Delvek." % version)' \
    > "$WORK/check.py"

  echo "Downloading DELvEK boot $VERSION into Documents/Delvek…"
  for base in $BASES; do
    if [ ! -f "$WORK/done" ]; then
      rm -f "$WORK/delvek-boot.zip"
      curl -fsSL --connect-timeout 20 -o "$WORK/delvek-boot.zip" "$base/$FILE"
      python3 "$WORK/check.py" "$WORK/delvek-boot.zip" "$SHA256" "$WORK/done" "$base"
    fi
  done

  if [ -f "$WORK/done" ]; then
    installed=1
    echo "Next time, just type:  delvek"
    echo "  (alias: delvek-boot)"
    echo ""
    echo "Home: Documents/Delvek  ·  commands: Documents/bin"
    echo "Flow: sources → apps → metadata → Install / Decrypt"
    echo "AS License: Documents/Delvek/config.json"
    echo ""
  else
    echo "Couldn't download DELvEK boot. Check the internet"
    echo "connection, wait a few minutes, and paste the line again."
  fi
  rm -rf "$WORK"
fi

if [ "$installed" = 1 ] && [ -z "$DELVEK_BOOT_NO_START" ]; then
  python3 "$DOCS/bin/delvek"
fi
