#!/bin/sh
# DELvEK boot for a-Shell or a-Shell mini (App Store). Paste into either and press Return:
#   curl -fsSL https://fairdump.com/boot/install.sh | sh
#
# One-time bootstrap only. After install, update in place with:
#   delvek --update
# (Sources → [u] Update, or delvek --force-update to reinstall.)
#
# Hosted on fairdump.com (mirrored on delvek.bot / airshare.lol / GitHub). Advanced
# installer: SHA-256 checks the zip, Python *imports* the package from it,
# and places the build under Documents/Delvek:
#
#   Documents/Delvek/app/delvek-boot-<sha>.zip   ← importable package + deps
#   Documents/Delvek/config.json · cache/ · out/
#   Documents/bin/delvek  (+ delvek-boot alias)
#
# a-Shell's sh without -c is dash — no exit (closes the window), no cd
# (sticky), no python3 -c (args get re-split). Start the app on the last
# line only. DELVEK_BOOT_NO_START=1 installs without launching.

SHA256=f3266c3a73995d80a446fab740e457c6819f6d3b361663252c212ecccabaf031
VERSION=0.3.47
BRANCH="${DELVEK_BOOT_BRANCH:-cursor/boot-sap-session-bridge-5882}"
# Full zip URLs — site first, then VPS, then GitHub / jsDelivr.
ZIPS="${DELVEK_BOOT_ZIPS:-https://fairdump.com/boot/delvek-boot.zip https://ipalore.com/boot/delvek-boot.zip https://delvek.bot/boot/delvek-boot.zip https://delvek.net/boot/delvek-boot.zip https://airshare.lol/boot/delvek-boot.zip https://raw.githubusercontent.com/unflavoredapp/Source/$BRANCH/bin/delvek-boot.zip https://cdn.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH/bin/delvek-boot.zip https://fastly.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH/bin/delvek-boot.zip}"
INSTALL_HINT="https://fairdump.com/boot/install.sh"

DOCS="$HOME/Documents"
ROOT="$DOCS/Delvek"
WORK="$ROOT/install"
ok=1
installed=0

if [ "$TERM_PROGRAM" != "a-Shell" ]; then
  echo "DELvEK boot runs in a-Shell or a-Shell mini, free on the"
  echo "App Store. Open one of them and paste this line there:"
  echo "  curl -fsSL $INSTALL_HINT | sh"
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
    'path, want, done, url = sys.argv[1:5]' \
    'host = url.split("://")[-1].split("/")[0]' \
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
  for url in $ZIPS; do
    if [ ! -f "$WORK/done" ]; then
      rm -f "$WORK/delvek-boot.zip"
      # curl -f leaves a partial/empty -o file on some hosts; only verify when fetch ok.
      if curl -fsSL --connect-timeout 20 -o "$WORK/delvek-boot.zip" "$url"; then
        python3 "$WORK/check.py" "$WORK/delvek-boot.zip" "$SHA256" "$WORK/done" "$url"
      else
        host=$(printf '%s' "$url" | sed -e 's|^[a-zA-Z][a-zA-Z0-9+.-]*://||' -e 's|/.*||')
        echo "No answer from ${host:-download}; trying the next."
      fi
    fi
  done

  if [ -f "$WORK/done" ]; then
    installed=1
    echo "Next time, just type:  delvek"
    echo "  (alias: delvek-boot)"
    echo "Later updates:  delvek --update"
    echo ""
    echo "Home: Documents/Delvek  ·  commands: Documents/bin"
    echo "Hosted at: https://fairdump.com/boot/"
    echo "Flow: sources → apps → metadata → Install / Decrypt"
    echo "DB Identity: Documents/Delvek/config.json"
    echo ""
  else
    echo "Couldn't download DELvEK boot. Check the internet"
    echo "connection, wait a few minutes, and paste the line again:"
    echo "  curl -fsSL $INSTALL_HINT | sh"
  fi
  rm -rf "$WORK"
fi

# stdin is the curl pipe when this file is run as `curl … | sh`. Reopen the
# console so Welcome [1]/[2] can read the keyboard. Fall back to telling
# the user to type `delvek` if /dev/tty is missing.
if [ "$installed" = 1 ] && [ -z "$DELVEK_BOOT_NO_START" ]; then
  if [ -r /dev/tty ]; then
    python3 "$DOCS/bin/delvek" </dev/tty
  else
    echo "Installed. Type:  delvek"
  fi
fi
