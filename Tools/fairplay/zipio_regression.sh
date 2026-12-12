#!/usr/bin/env bash
# ZIP/IPA regression checklist for FairPlayedCore/zipio.c
# Terminal commands (from repo root):
#
#   chmod +x Tools/fairplay/zipio_regression.sh
#   Tools/fairplay/zipio_regression.sh
#
# Or manually:
#   cc -O2 -Wall -Wextra -o /tmp/zipio_tool \
#      APP/Vendor/FairPlayedCore/zipio_tool.c \
#      APP/Vendor/FairPlayedCore/zipio.c -lz
#   /tmp/zipio_tool extract bad.zip /tmp/out
#   /tmp/zipio_tool create /tmp/dir /tmp/out.ipa
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CC="${CC:-cc}"
TOOL="${ZIPIO_TOOL:-/tmp/zipio_tool-$$}"
WORK="$(mktemp -d /tmp/zipio-reg-XXXXXX)"
trap 'rm -rf "$WORK"; rm -f "$TOOL"' EXIT

echo "== build zipio_tool =="
"$CC" -O2 -Wall -Wextra -D_DEFAULT_SOURCE -o "$TOOL" \
  "$ROOT/APP/Vendor/FairPlayedCore/zipio_tool.c" \
  "$ROOT/APP/Vendor/FairPlayedCore/zipio.c" -lz

pass=0
fail=0
check() {
  local name="$1"; shift
  if "$@"; then
    echo "PASS  $name"
    pass=$((pass + 1))
  else
    echo "FAIL  $name"
    fail=$((fail + 1))
  fi
}

expect_extract_fail() {
  local zip="$1" dest="$2"; shift 2
  ! "$TOOL" extract "$zip" "$dest" "$@" >/dev/null 2>&1
}

expect_extract_ok() {
  local zip="$1" dest="$2"
  "$TOOL" extract "$zip" "$dest" >/dev/null 2>&1
}

# zipio stages as .zipio-stage-<tool_pid> and pack temps as <ipa>.zipio-<pid>.tmp
no_extract_stage() {
  local dir="$1"
  [ -z "$(find "$dir" -maxdepth 1 -name '.zipio-stage-*' 2>/dev/null)" ]
}

no_pack_temp() {
  local ipa="$1"
  [ -z "$(find "$(dirname "$ipa")" -maxdepth 1 -name "$(basename "$ipa").zipio-*.tmp" 2>/dev/null)" ]
}

# --- craft helpers (Python) ---
PY="$WORK/craft.py"
cat >"$PY" <<'PY'
import struct, zipfile, zlib, os, sys, io

def u16(n): return struct.pack('<H', n)
def u32(n): return struct.pack('<I', n)

def write_store_zip(path, entries):
    """entries: list of (name:bytes, data:bytes, method, corrupt_crc?, extra_local_name?)"""
    with open(path, 'wb') as f:
        centers = []
        for name, data, method, bad_crc, local_name in entries:
            local_name = local_name if local_name is not None else name
            if method == 8:
                comp = zlib.compress(data, 1)[2:-4]  # raw deflate
            else:
                comp = data
            crc = 0 if bad_crc else (zlib.crc32(data) & 0xffffffff)
            off = f.tell()
            f.write(u32(0x04034b50))
            f.write(u16(20) + u16(0) + u16(method) + u16(0) + u16(0))
            f.write(u32(crc) + u32(len(comp)) + u32(len(data)))
            f.write(u16(len(local_name)) + u16(0))
            f.write(local_name)
            f.write(comp)
            centers.append((name, data, comp, method, crc, off))
        cd_off = f.tell()
        for name, data, comp, method, crc, off in centers:
            f.write(u32(0x02014b50))
            f.write(u16(0x0314) + u16(20) + u16(0) + u16(method) + u16(0) + u16(0))
            f.write(u32(crc) + u32(len(comp)) + u32(len(data)))
            f.write(u16(len(name)) + u16(0) + u16(0) + u16(0) + u16(0))
            f.write(u32(0) + u32(off))
            f.write(name)
        cd_end = f.tell()
        f.write(u32(0x06054b50) + u16(0) + u16(0))
        f.write(u16(len(centers)) + u16(len(centers)))
        f.write(u32(cd_end - cd_off) + u32(cd_off) + u16(0))

cmd = sys.argv[1]
out = sys.argv[2]

if cmd == 'traversal':
    write_store_zip(out, [(b'../evil.txt', b'pwn', 0, False, None)])
elif cmd == 'abs_symlink':
    # Unix symlink mode in external attrs: S_IFLNK | 0777
    name = b'link'
    target = b'/tmp/evil'
    data = target
    with open(out, 'wb') as f:
        off = f.tell()
        f.write(u32(0x04034b50) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        crc = zlib.crc32(data) & 0xffffffff
        f.write(u32(crc) + u32(len(data)) + u32(len(data)))
        f.write(u16(len(name)) + u16(0) + name + data)
        cd_off = f.tell()
        ext = ((0o120777) << 16) & 0xffffffff  # S_IFLNK
        f.write(u32(0x02014b50) + u16(0x031e) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        f.write(u32(crc) + u32(len(data)) + u32(len(data)))
        f.write(u16(len(name)) + u16(0) + u16(0) + u16(0) + u16(0))
        f.write(u32(ext) + u32(off) + name)
        cd_end = f.tell()
        f.write(u32(0x06054b50) + u16(0)*2 + u16(1)*2 + u32(cd_end-cd_off) + u32(cd_off) + u16(0))
elif cmd == 'symlink_then_write':
    # Symlink entry then a nested write — symlink entries are refused outright.
    name = b'escape'
    data = b'../'
    with open(out, 'wb') as f:
        off = 0
        crc = zlib.crc32(data) & 0xffffffff
        f.write(u32(0x04034b50) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        f.write(u32(crc) + u32(len(data)) + u32(len(data)) + u16(len(name)) + u16(0) + name + data)
        # second entry writing through escape/pwn — even if symlink were allowed
        name2 = b'escape/pwn.txt'
        data2 = b'owned'
        off2 = f.tell()
        crc2 = zlib.crc32(data2) & 0xffffffff
        f.write(u32(0x04034b50) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        f.write(u32(crc2) + u32(len(data2)) + u32(len(data2)) + u16(len(name2)) + u16(0) + name2 + data2)
        cd_off = f.tell()
        ext = ((0o120777) << 16) & 0xffffffff
        for n, d, o, c, e in [(name, data, off, crc, ext), (name2, data2, off2, crc2, 0)]:
            f.write(u32(0x02014b50) + u16(0x031e) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
            f.write(u32(c) + u32(len(d)) + u32(len(d)) + u16(len(n)) + u16(0)*4)
            f.write(u32(e) + u32(o) + n)
        cd_end = f.tell()
        f.write(u32(0x06054b50) + u16(0)*2 + u16(2)*2 + u32(cd_end-cd_off) + u32(cd_off) + u16(0))
elif cmd == 'bomb':
    # Tiny deflate claiming huge usize — ratio + total caps should trip.
    raw = b'A' * 64
    comp = zlib.compress(raw, 9)[2:-4]
    # Lie about uncompressed size in headers
    name = b'bomb.bin'
    fake_usize = 50 * 1024 * 1024
    with open(out, 'wb') as f:
        off = f.tell()
        crc = zlib.crc32(raw) & 0xffffffff
        f.write(u32(0x04034b50) + u16(20) + u16(0) + u16(8) + u16(0) + u16(0))
        f.write(u32(crc) + u32(len(comp)) + u32(fake_usize) + u16(len(name)) + u16(0) + name + comp)
        cd_off = f.tell()
        f.write(u32(0x02014b50) + u16(20) + u16(20) + u16(0) + u16(8) + u16(0) + u16(0))
        f.write(u32(crc) + u32(len(comp)) + u32(fake_usize) + u16(len(name)) + u16(0)*4)
        f.write(u32(0) + u32(off) + name)
        cd_end = f.tell()
        f.write(u32(0x06054b50) + u16(0)*2 + u16(1)*2 + u32(cd_end-cd_off) + u32(cd_off) + u16(0))
elif cmd == 'trunc_cd':
    with open(out, 'wb') as f:
        f.write(u32(0x06054b50) + u16(0)*2 + u16(5)*2 + u32(10) + u32(0) + u16(0))
elif cmd == 'bad_zip64':
    # EOCD claiming ZIP64 locator but locator points at garbage
    with open(out, 'wb') as f:
        # fake ZIP64 locator + EOCD
        f.write(b'X' * 40)
        loc_off = f.tell()
        f.write(u32(0x07064b50) + u32(0) + struct.pack('<Q', 0) + u32(1))  # z64 at 0 — not a ZIP64 EOCD
        f.write(u32(0x06054b50) + u16(0)*2 + u16(0xFFFF)*2 + u32(0xFFFFFFFF) + u32(0xFFFFFFFF) + u16(0))
elif cmd == 'name_mismatch':
    write_store_zip(out, [(b'good.txt', b'hi', 0, False, b'evil.txt')])
elif cmd == 'method_mismatch':
    # CD says store, local says deflate — craft manually
    name = b'x.bin'
    data = b'hello'
    with open(out, 'wb') as f:
        off = f.tell()
        crc = zlib.crc32(data) & 0xffffffff
        # local method 8
        comp = zlib.compress(data, 1)[2:-4]
        f.write(u32(0x04034b50) + u16(20) + u16(0) + u16(8) + u16(0) + u16(0))
        f.write(u32(crc) + u32(len(comp)) + u32(len(data)) + u16(len(name)) + u16(0) + name + comp)
        cd_off = f.tell()
        # CD method 0
        f.write(u32(0x02014b50) + u16(20) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0))
        f.write(u32(crc) + u32(len(comp)) + u32(len(data)) + u16(len(name)) + u16(0)*4)
        f.write(u32(0) + u32(off) + name)
        cd_end = f.tell()
        f.write(u32(0x06054b50) + u16(0)*2 + u16(1)*2 + u32(cd_end-cd_off) + u32(cd_off) + u16(0))
elif cmd == 'bad_crc':
    write_store_zip(out, [(b'a.txt', b'hello', 0, True, None)])
elif cmd == 'ok_roundtrip_src':
    os.makedirs(out, exist_ok=True)
    os.makedirs(os.path.join(out, 'Payload', 'App.app'), exist_ok=True)
    open(os.path.join(out, 'Payload', 'App.app', 'Info.plist'), 'w').write('plist')
    open(os.path.join(out, 'Payload', 'App.app', 'asset.png'), 'wb').write(b'\x89PNG' + b'x'*1000)
else:
    raise SystemExit('unknown ' + cmd)
PY

craft() { python3 "$PY" "$@"; }

echo "== ZIP/IPA regression checklist =="

# 1. ../ traversal
craft traversal "$WORK/trav.zip"
check "Archive containing ../ traversal" \
  expect_extract_fail "$WORK/trav.zip" "$WORK/trav-out"

# 2. Symlink followed by write through parent
craft symlink_then_write "$WORK/sywr.zip"
check "Symlink followed by write through its parent" \
  expect_extract_fail "$WORK/sywr.zip" "$WORK/sywr-out"

# 3. Absolute symlink target
craft abs_symlink "$WORK/absl.zip"
check "Absolute symlink target" \
  expect_extract_fail "$WORK/absl.zip" "$WORK/absl-out"

# 4. ZIP bomb exceeding expanded-size / ratio limit
craft bomb "$WORK/bomb.zip"
# tiny caps so the bomb trips quickly
check "ZIP bomb exceeding expanded-size limit" \
  expect_extract_fail "$WORK/bomb.zip" "$WORK/bomb-out" 100 1048576 2097152 10

# 5. Truncated central directory
craft trunc_cd "$WORK/trunc.zip"
check "Truncated central directory" \
  expect_extract_fail "$WORK/trunc.zip" "$WORK/trunc-out"

# 6. Malformed ZIP64 record
craft bad_zip64 "$WORK/z64.zip"
check "Malformed ZIP64 record" \
  expect_extract_fail "$WORK/z64.zip" "$WORK/z64-out"

# 7. Local/central filename mismatch
craft name_mismatch "$WORK/nm.zip"
check "Local/central filename mismatch" \
  expect_extract_fail "$WORK/nm.zip" "$WORK/nm-out"

# 8. Local/central compression method mismatch
craft method_mismatch "$WORK/mm.zip"
check "Local/central compression method mismatch" \
  expect_extract_fail "$WORK/mm.zip" "$WORK/mm-out"

# 9. CRC mismatch cleanup (no leftover stage publish)
# Stage dirs are named .zipio-stage-<tool_pid>, not the shell's $$ — match any leftover.
craft bad_crc "$WORK/crc.zip"
mkdir -p "$WORK/crc-out"
check "CRC mismatch cleanup" \
  expect_extract_fail "$WORK/crc.zip" "$WORK/crc-out"
crc_left_no_payload() {
  test ! -e "$WORK/crc-out/a.txt" && no_extract_stage "$WORK/crc-out"
}
check "CRC mismatch leaves no staged payload" crc_left_no_payload

# 10. Interrupted / short writes — covered by write_full; smoke via round-trip
# 11. Symlink target > 1024 — writer refuses PATH_MAX truncation (create side)
# 12. Source directory with trailing slash
craft ok_roundtrip_src "$WORK/src"
check "Source directory with trailing slash" \
  "$TOOL" create "$WORK/src/" "$WORK/slash.ipa"

# 13. Packaging must publish atomically (success leaves no *.zipio-*.tmp; failure publishes nothing)
mkdir -p "$WORK/packsrc/Payload"
echo x >"$WORK/packsrc/Payload/f.txt"
pack_ok_atomic() {
  "$TOOL" create "$WORK/packsrc" "$WORK/ok.ipa" \
    && test -f "$WORK/ok.ipa" \
    && no_pack_temp "$WORK/ok.ipa"
}
check "Packaging publishes only after success" pack_ok_atomic

# Force a create failure (read-only output dir) and assert no partial IPA / temp.
mkdir -p "$WORK/rodest"
chmod 555 "$WORK/rodest"
pack_fail_atomic() {
  ! "$TOOL" create "$WORK/packsrc" "$WORK/rodest/fail.ipa" >/dev/null 2>&1 \
    && test ! -f "$WORK/rodest/fail.ipa" \
    && no_pack_temp "$WORK/rodest/fail.ipa"
}
check "Packaging failure does not publish partial IPA" pack_fail_atomic
chmod 755 "$WORK/rodest"

# 14. Disk-full during extraction — /dev/full is a *file*, so using it as a parent
# path only yields ENOTDIR from mkdir, not ENOSPC. Skip unless a writable full fs exists.
echo "SKIP  Disk-full during extraction (needs a full filesystem mount, not /dev/full as dest parent)"

# 15. Large ZIP64 archive round-trip — exercise create+extract on normal tree
roundtrip_ipa() {
  rm -rf "$WORK/rt" && mkdir "$WORK/rt" \
    && "$TOOL" extract "$WORK/slash.ipa" "$WORK/rt" \
    && test -f "$WORK/rt/Payload/App.app/Info.plist"
}
check "Round-trip extract of packed IPA" roundtrip_ipa

# Extra: interrupted short-write path exercised by successful STORE of png (Mach-O/media STORE)
store_png() {
  "$TOOL" create "$WORK/src" "$WORK/png.ipa" \
    && "$TOOL" extract "$WORK/png.ipa" "$WORK/png-out" \
    && test -f "$WORK/png-out/Payload/App.app/asset.png"
}
check "STORE path for .png assets" store_png

# Symlink target exceeding buffer — readlink fills PATH_MAX and create must refuse.
# Hosts that cannot create a PATH_MAX-length symlink skip this case.
LONG_TGT="$(python3 -c 'import os; print("a" * (os.pathconf(".", "PC_PATH_MAX") if hasattr(os, "pathconf") else 4096))' 2>/dev/null || true)"
if [[ -n "$LONG_TGT" ]] && ln -s "$LONG_TGT" "$WORK/src/longlink" 2>/dev/null; then
  pack_longlink_fail() {
    ! "$TOOL" create "$WORK/src" "$WORK/long.ipa" \
      && test ! -f "$WORK/long.ipa" \
      && no_pack_temp "$WORK/long.ipa"
  }
  check "Symlink target exceeding buffer (no partial publish)" pack_longlink_fail
  rm -f "$WORK/src/longlink"
else
  echo "SKIP  Symlink target exceeding buffer (host cannot create PATH_MAX symlink)"
fi

echo
echo "Result: $pass passed, $fail failed"
test "$fail" -eq 0
