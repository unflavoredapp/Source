#!/bin/sh
# DELvEK boot for a-Shell or a-Shell mini (App Store). Paste into either and press Return:
#   curl -fsSL https://raw.githubusercontent.com/unflavoredapp/Source/cursor/delvek-boot-install-1017/Tools/delvek-boot/install.sh | sh
#
# Installs the delvek-boot CLI into Documents/bin (where a-Shell looks for commands)
# and Documents/.delvek-boot/app. Re-run to update. DELVEK_BOOT_NO_START=1 installs
# without launching.
#
# Until a pinned release zip exists, this pulls demo.py from the branch below and
# wraps it as the `delvek-boot` command. SHA256 is of that file; bump both when
# you ship a real package.
#
# a-Shell's sh without -c is dash — no exit (closes the window), no cd (sticky),
# no python3 -c (args get re-split). Start the app on the last line only.

SHA256=b80d73b55225ef53b9c8ab12eba80e3fa620f39472deadde975cfddc7804fb5d
VERSION=0.1.0
BRANCH="${DELVEK_BOOT_BRANCH:-cursor/delvek-boot-install-1017}"
FILE=Tools/delvek-boot/demo.py
BASES="${DELVEK_BOOT_BASE:-https://raw.githubusercontent.com/unflavoredapp/Source/$BRANCH https://cdn.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH https://fastly.jsdelivr.net/gh/unflavoredapp/Source@$BRANCH}"

DOCS="$HOME/Documents"
APP="$DOCS/.delvek-boot/app"
BIN="$DOCS/bin"
WORK="$DOCS/.delvek-boot/install"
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
  if ! mkdir -p "$WORK" "$APP" "$BIN" 2>/dev/null; then
    echo "DELvEK boot can't write in $DOCS."
    ok=0
  fi
fi

if [ "$ok" = 1 ]; then
  # check.py written with dash printf — heredoc+cat hung a-Shell before.
  printf '%s\n' \
    'import hashlib' \
    'import os' \
    'import shutil' \
    'import sys' \
    '' \
    'path, want, done, app, bin_dir, version = sys.argv[1:7]' \
    'host = (sys.argv[7] if len(sys.argv) > 7 else "").split("://")[-1].split("/")[0]' \
    'try:' \
    '    with open(path, "rb") as f:' \
    '        data = f.read()' \
    'except OSError:' \
    '    data = b""' \
    'if not data:' \
    '    print("No answer from %s; trying the next." % (host or "mirror"))' \
    'elif hashlib.sha256(data).hexdigest() != want:' \
    '    print("The copy from %s is not the build this install line carries." % (host or "mirror"))' \
    'else:' \
    '    os.makedirs(app, exist_ok=True)' \
    '    os.makedirs(bin_dir, exist_ok=True)' \
    '    dest = os.path.join(app, "demo.py")' \
    '    with open(dest, "wb") as f:' \
    '        f.write(data)' \
    '    wrapper = os.path.join(bin_dir, "delvek-boot")' \
    '    with open(wrapper, "w") as f:' \
    '        f.write("#!/bin/sh\\n")' \
    '        f.write("exec python3 %s \"$@\"\\n" % dest)' \
    '    try:' \
    '        os.chmod(wrapper, 0o755)' \
    '        os.chmod(dest, 0o644)' \
    '    except OSError:' \
    '        pass' \
    '    with open(done, "w") as f:' \
    '        f.write(version)' \
    '    print("DELvEK boot %s is installed." % version)' \
    > "$WORK/check.py"

  echo "Downloading DELvEK boot $VERSION…"
  for base in $BASES; do
    if [ ! -f "$WORK/done" ]; then
      rm -f "$WORK/demo.py"
      curl -fsSL --connect-timeout 20 -o "$WORK/demo.py" "$base/$FILE"
      python3 "$WORK/check.py" "$WORK/demo.py" "$SHA256" "$WORK/done" "$APP" "$BIN" "$VERSION" "$base"
    fi
  done

  if [ -f "$WORK/done" ]; then
    installed=1
    echo "Next time, just type:  delvek-boot"
    echo ""
    echo "Flow: sources → apps → metadata → choose"
    echo "  Install · Decrypt · Versions"
    echo ""
  else
    echo "Couldn't download DELvEK boot. Check the internet"
    echo "connection, wait a few minutes, and paste the line again."
  fi
  rm -rf "$WORK"
fi

if [ "$installed" = 1 ] && [ -z "$DELVEK_BOOT_NO_START" ]; then
  python3 "$APP/demo.py"
fi
