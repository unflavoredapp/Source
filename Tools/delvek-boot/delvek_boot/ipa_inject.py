"""Put a dylib inside a decrypted IPA and load it from the main app."""

from __future__ import annotations

import plistlib
import shutil
import struct
import tempfile
import zipfile
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_RPATH = 0x8000001C
DYLIB_NAME = "FairDumpPatch.dylib"
LOAD_PATH = "@rpath/FairDumpPatch.dylib"
RPATH = "@executable_path/Frameworks"


def _align8(n: int) -> int:
    return (n + 7) & ~7


def _load_name(data: bytes, cmd_off: int, cmdsize: int) -> str:
    name_off = struct.unpack_from("<I", data, cmd_off + 8)[0]
    raw = data[cmd_off + name_off : cmd_off + cmdsize]
    return raw.split(b"\x00", 1)[0].decode("utf-8", "replace")


def _rpath_name(data: bytes, cmd_off: int, cmdsize: int) -> str:
    path_off = struct.unpack_from("<I", data, cmd_off + 8)[0]
    raw = data[cmd_off + path_off : cmd_off + cmdsize]
    return raw.split(b"\x00", 1)[0].decode("utf-8", "replace")


def _dylib_command(path: str) -> bytes:
    encoded = path.encode("utf-8") + b"\x00"
    cmdsize = _align8(24 + len(encoded))
    body = struct.pack("<IIIIII", LC_LOAD_DYLIB, cmdsize, 24, 0, 0, 0) + encoded
    return body + b"\x00" * (cmdsize - len(body))


def _rpath_command(path: str) -> bytes:
    encoded = path.encode("utf-8") + b"\x00"
    cmdsize = _align8(12 + len(encoded))
    body = struct.pack("<III", LC_RPATH, cmdsize, 12) + encoded
    return body + b"\x00" * (cmdsize - len(body))


def _thin_slice(data: bytes) -> tuple[int, int]:
    magic_be = struct.unpack_from(">I", data, 0)[0]
    magic_le = struct.unpack_from("<I", data, 0)[0]
    if magic_le == MH_MAGIC_64:
        return 0, len(data)
    if magic_be in (FAT_MAGIC, FAT_CIGAM) or magic_le in (FAT_MAGIC, FAT_CIGAM):
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            cpu, _sub, offset, size, _align = struct.unpack_from(">5I", data, 8 + i * 20)
            if cpu == 0x0100000C and offset + size <= len(data):
                return offset, size
        raise RuntimeError("IPA executable has no arm64 slice")
    raise RuntimeError("IPA executable is not a 64-bit Mach-O")


def inject_macho(data: bytes, load_path: str = LOAD_PATH, rpath: str = RPATH) -> bytes:
    """Add an arm64 load command. Uses header slack and leaves file offsets unchanged."""
    offset, size = _thin_slice(data)
    thin = bytearray(data[offset : offset + size])
    magic = struct.unpack_from("<I", thin, 0)[0]
    if magic != MH_MAGIC_64:
        raise RuntimeError("arm64 slice is not a little-endian Mach-O")
    ncmds, sizeofcmds = struct.unpack_from("<II", thin, 16)
    header_end = 32 + sizeofcmds
    cursor = 32
    has_load = False
    has_rpath = False
    min_section = len(thin)
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", thin, cursor)
        if cmdsize < 8 or cursor + cmdsize > len(thin):
            raise RuntimeError("Mach-O load commands are truncated")
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB) and _load_name(thin, cursor, cmdsize) == load_path:
            has_load = True
        if cmd == LC_RPATH and _rpath_name(thin, cursor, cmdsize) == rpath:
            has_rpath = True
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", thin, cursor + 64)[0]
            sect = cursor + 72
            for _s in range(nsects):
                sect_off = struct.unpack_from("<I", thin, sect + 48)[0]
                if sect_off:
                    min_section = min(min_section, sect_off)
                sect += 80
        cursor += cmdsize
    extra = b""
    if not has_rpath:
        extra += _rpath_command(rpath)
    if not has_load:
        extra += _dylib_command(load_path)
    if not extra:
        return data
    if header_end + len(extra) > min_section:
        raise RuntimeError("Mach-O header has no room for the patch dylib")
    thin[header_end : header_end + len(extra)] = extra
    added = 0 if has_rpath else 1
    if not has_load:
        added += 1
    struct.pack_into("<II", thin, 16, ncmds + added, sizeofcmds + len(extra))
    out = bytearray(data)
    out[offset : offset + size] = thin
    return bytes(out)


def _app_dirs(payload: Path) -> list[Path]:
    apps = [p for p in payload.glob("*.app") if p.is_dir()]
    if not apps:
        raise RuntimeError("IPA has no Payload app")
    found = [apps[0]]
    plugins = apps[0] / "PlugIns"
    if plugins.is_dir():
        found.extend(sorted(p for p in plugins.glob("*.appex") if p.is_dir()))
    return found


def _executable(bundle: Path) -> Path:
    info = bundle / "Info.plist"
    if not info.is_file():
        raise RuntimeError(f"{bundle.name} has no Info.plist")
    plist = plistlib.loads(info.read_bytes())
    name = str(plist.get("CFBundleExecutable") or "").strip()
    exe = bundle / name
    if not name or not exe.is_file():
        raise RuntimeError(f"{bundle.name} executable is missing")
    return exe


def _chosen_dylibs(dylibs: list[Path]) -> list[Path]:
    chosen: list[Path] = []
    seen: set[str] = set()
    for dylib in dylibs:
        if not dylib.is_file():
            raise RuntimeError("tweak dylib is missing")
        name = dylib.name
        if not name.lower().endswith(".dylib") or "/" in name or "\\" in name or name in (".", ".."):
            raise RuntimeError("tweak dylib name is not allowed")
        key = name.lower()
        if key in seen:
            continue
        seen.add(key)
        chosen.append(dylib)
    if not chosen:
        raise RuntimeError("no tweak dylibs")
    return chosen


def inject_ipa(ipa: Path, dylib: Path, dest: Path, extras: list[Path] | None = None) -> Path:
    """Write a new IPA with the dylib inside the app and its extensions."""
    if not ipa.is_file():
        raise RuntimeError("decrypted IPA is missing")
    if not dylib.is_file():
        raise RuntimeError("patch dylib is missing")
    files = [(dylib, DYLIB_NAME, LOAD_PATH)]
    if extras:
        for extra in _chosen_dylibs(extras):
            files.append((extra, extra.name, "@rpath/" + extra.name))
    return _inject_ipa_files(ipa, files, dest)


def inject_ipa_dylibs(ipa: Path, dylibs: list[Path], dest: Path) -> Path:
    """Write a new IPA with each acquired dylib loaded from the app and its extensions."""
    if not ipa.is_file():
        raise RuntimeError("decrypted IPA is missing")
    chosen = _chosen_dylibs(dylibs)
    files = [(dylib, dylib.name, "@rpath/" + dylib.name) for dylib in chosen]
    return _inject_ipa_files(ipa, files, dest)


def _inject_ipa_files(ipa: Path, files: list[tuple[Path, str, str]], dest: Path) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="patch-help-") as tmp:
        root = Path(tmp)
        with zipfile.ZipFile(ipa) as zin:
            zin.extractall(root)
        payload = root / "Payload"
        if not payload.is_dir():
            raise RuntimeError("IPA has no Payload folder")
        for bundle in _app_dirs(payload):
            frameworks = bundle / "Frameworks"
            frameworks.mkdir(exist_ok=True)
            exe = _executable(bundle)
            data = exe.read_bytes()
            for source, stored_name, load_path in files:
                shutil.copy2(source, frameworks / stored_name)
                data = inject_macho(data, load_path=load_path)
            exe.write_bytes(data)
            signature = bundle / "_CodeSignature"
            if signature.is_dir():
                shutil.rmtree(signature)
        if dest.exists():
            dest.unlink()
        with zipfile.ZipFile(dest, "w", compression=zipfile.ZIP_DEFLATED) as zout:
            for path in sorted(root.rglob("*")):
                if path.is_file():
                    zout.write(path, path.relative_to(root).as_posix())
    return dest


def macho_loads_patch(data: bytes, load_path: str = LOAD_PATH) -> bool:
    offset, size = _thin_slice(data)
    thin = data[offset : offset + size]
    ncmds, _sizeofcmds = struct.unpack_from("<II", thin, 16)
    cursor = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", thin, cursor)
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB) and _load_name(thin, cursor, cmdsize) == load_path:
            return True
        cursor += cmdsize
    return False
