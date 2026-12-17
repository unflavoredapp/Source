#!/usr/bin/env bash
# AppStoreCTL grab for a jailbroken iPhone — install (free) + export decrypted IPA.
#
# Run ON the device (SSH / NewTerm / Dopamine shell), not on the VPS.
# The VPS then pulls the IPA the same way as the FairPlay phone worker:
#   Library / Decrypted folder → request-pull → artifacts/<job>.ipa
#
# Usage:
#   bash appstorectl-grab.sh <bundleId> [--adam <id>] [--evid <evid>] [-o /path/out.ipa]
#   bash appstorectl-grab.sh com.apple.Pages --adam 361309726
#
# Env:
#   APPSTORECTL          absolute path to appstorectl (optional)
#   APPSTORECTL_EXPORT   export dir (default /var/jb/tmp/appstorectl-exports)
#
# Requires: appstorectl + appstorectl-decrypt + zip (Sileo/apt), device App Store signed in.
set -euo pipefail

usage() {
  cat <<'EOF' >&2
Usage: appstorectl-grab.sh <bundleId> [--adam ID] [--evid EVID] [-o OUT.ipa] [--export-only]

  Installs a free App Store app via appstorectl (device account), decrypts, and
  writes a decrypted IPA under /var/jb/tmp/appstorectl-exports/ (or -o).

  --export-only   skip install; export an already-installed bundle
EOF
  exit 2
}

BUNDLE=""
ADAM=""
EVID=""
OUT=""
EXPORT_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage ;;
    --adam) ADAM="${2:-}"; shift 2 ;;
    --evid) EVID="${2:-}"; shift 2 ;;
    -o|--output) OUT="${2:-}"; shift 2 ;;
    --export-only) EXPORT_ONLY=1; shift ;;
    -*)
      echo "unknown flag: $1" >&2
      usage
      ;;
    *)
      if [[ -z "$BUNDLE" ]]; then
        BUNDLE="$1"
        shift
      else
        echo "unexpected arg: $1" >&2
        usage
      fi
      ;;
  esac
done

[[ -n "$BUNDLE" ]] || usage

export PATH="/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/local/bin:/usr/bin:/bin:${PATH:-}"
export HOME="${HOME:-/var/mobile}"
export TMPDIR="${TMPDIR:-/var/jb/tmp}"
export TMP="$TMPDIR"
export TEMP="$TMPDIR"

EXPORT_DIR="${APPSTORECTL_EXPORT:-/var/jb/tmp/appstorectl-exports}"
mkdir -p "$EXPORT_DIR" /var/jb/tmp 2>/dev/null || true

resolve_ctl() {
  if [[ -n "${APPSTORECTL:-}" && -x "$APPSTORECTL" ]]; then
    echo "$APPSTORECTL"
    return
  fi
  local c
  for c in \
    /var/jb/usr/bin/appstorectl \
    /var/jb/bin/appstorectl \
    /var/jb/usr/local/bin/appstorectl \
    /usr/bin/appstorectl \
    /usr/local/bin/appstorectl \
    /var/bin/appstorectl \
    /opt/bin/appstorectl \
    /jb/usr/bin/appstorectl \
    /var/LIY/usr/bin/appstorectl
  do
    if [[ -x "$c" ]]; then
      echo "$c"
      return
    fi
  done
  if command -v appstorectl >/dev/null 2>&1; then
    command -v appstorectl
    return
  fi
  return 1
}

CTL="$(resolve_ctl)" || {
  echo "appstorectl not found — install github.com/appknox/appstorectl .deb on this jailbreak" >&2
  exit 1
}

if ! command -v zip >/dev/null 2>&1; then
  echo "zip missing — apt install zip" >&2
  exit 1
fi

SAFE_NAME="${BUNDLE//\//_}"
DEFAULT_OUT="${EXPORT_DIR}/${SAFE_NAME}_appstorectl-decrypted.ipa"
JB_OUT="${OUT:-$DEFAULT_OUT}"
mkdir -p "$(dirname "$JB_OUT")"
rm -f "$JB_OUT" 2>/dev/null || true

echo "binary  $CTL" >&2
echo "bundle  $BUNDLE" >&2
"$CTL" version 2>/dev/null | head -1 | sed 's/^/cli     /' >&2 || true

run_ctl() {
  # Prefer login-shell PATH parity with NewTerm; fall back to absolute binary.
  if command -v appstorectl >/dev/null 2>&1; then
    appstorectl "$@"
  else
    "$CTL" "$@"
  fi
}

if [[ "$EXPORT_ONLY" -eq 1 ]]; then
  echo "\$ appstorectl export $BUNDLE -o $JB_OUT" >&2
  run_ctl export "$BUNDLE" -o "$JB_OUT"
else
  ARGS=(install "$BUNDLE" -o "$JB_OUT" --accept)
  [[ -n "$ADAM" ]] && ARGS+=(--adam "$ADAM")
  [[ -n "$EVID" ]] && ARGS+=(--evid "$EVID")
  echo "\$ appstorectl ${ARGS[*]}" >&2
  if ! run_ctl "${ARGS[@]}"; then
    echo "note   install failed — trying export of installed app" >&2
    run_ctl export "$BUNDLE" -o "$JB_OUT"
  fi
fi

if [[ ! -f "$JB_OUT" ]] || [[ ! -s "$JB_OUT" ]]; then
  # CLI may have written a different name under the export dir.
  CAND="$(ls -t "$EXPORT_DIR"/"${SAFE_NAME}"*.ipa 2>/dev/null | head -1 || true)"
  if [[ -n "$CAND" && -f "$CAND" ]]; then
    JB_OUT="$CAND"
  fi
fi

if [[ ! -f "$JB_OUT" ]] || [[ "$(wc -c < "$JB_OUT" | tr -d ' ')" -lt 65536 ]]; then
  echo "AppStoreCTL finished but IPA missing/empty under $EXPORT_DIR" >&2
  exit 1
fi

# World-readable so the Delvek app / VPS pull path can import without root.
chmod 644 "$JB_OUT" 2>/dev/null || true

SIZE="$(wc -c < "$JB_OUT" | tr -d ' ')"
echo "wrote   $JB_OUT  ($(( SIZE / 1024 / 1024 )) MB)" >&2
# Machine-readable path on stdout for VPS / SSH wrappers.
printf '%s\n' "$JB_OUT"
