"""FairPlayedWork folder runner — Store download + FairPlayedCore ``fp-run``.

After ``fairplay.queue``, delvek invokes ``process_job``:

  1. iTunes Store login/download (``storefetch``) → work/*.ipa
  2. Materialize bundled FairPlayedCore sources → deps/fpcore/
  3. Build ``deps/fp-run`` via ``build.sh`` (a-Shell clang)
  4. ``fp-run run`` unpack → decrypt → pack → out/*.ipa

Runs from the FairPlayedWork folder (not the DELvEK app). ``runsInShell`` is
true because delvek launches ``fp-run`` after queueing.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any, Callable

from . import VERSION, fairplay, storefetch

ProgressFn = Callable[[str], None]

FP_RUN = "fp-run"
FPCORE_ASSET = "fpcore"


class FPRunError(RuntimeError):
    """FairPlayedWork runner failure."""


def _progress(fn: ProgressFn | None, msg: str) -> None:
    if fn:
        fn(msg)


def materialize_fpcore(dest: Path) -> Path:
    """Copy bundled FairPlayedCore sources (importlib.resources) into ``dest``."""
    dest.mkdir(parents=True, exist_ok=True)
    names = (
        "main.c",
        "build.sh",
        "fpcore.c",
        "fpcore.h",
        "fp_page.h",
        "FPBridge.c",
        "FPBridge.h",
        "zipio.c",
        "zipio.h",
    )
    written = 0
    try:
        import importlib.resources as resources

        root = resources.files(__package__)
        asset = root.joinpath("assets", FPCORE_ASSET)
        for name in names:
            ref = asset.joinpath(name)
            try:
                data = ref.read_bytes()
            except (FileNotFoundError, IsADirectoryError, OSError, AttributeError):
                continue
            if not data and name != "build.sh":
                continue
            out = dest / name
            out.write_bytes(data)
            if name == "build.sh":
                try:
                    os.chmod(out, 0o755)
                except OSError:
                    pass
            written += 1
    except Exception:
        written = 0

    if written < 4:
        # Filesystem fallback (editable checkout / unzipped package).
        fallback = Path(__file__).resolve().parent / "assets" / FPCORE_ASSET
        if not fallback.is_dir():
            raise FPRunError("bundled FairPlayedCore sources missing")
        for name in names:
            src = fallback / name
            if not src.is_file():
                continue
            shutil.copy2(src, dest / name)
            if name == "build.sh":
                try:
                    os.chmod(dest / name, 0o755)
                except OSError:
                    pass
            written += 1

    if not (dest / "main.c").is_file() or not (dest / "fpcore.c").is_file():
        raise FPRunError("fpcore materialize incomplete (main.c / fpcore.c)")
    if not (dest / "build.sh").is_file():
        raise FPRunError("fpcore materialize incomplete (build.sh)")
    return dest


def ensure_fp_run(*, progress: ProgressFn | None = None, force: bool = False) -> Path:
    """Build or reuse ``FairPlayedWork/deps/fp-run`` from bundled sources."""
    root = fairplay.ensure_folder()
    deps = root / "deps"
    deps.mkdir(parents=True, exist_ok=True)
    binary = deps / FP_RUN
    src_dir = deps / FPCORE_ASSET

    if binary.is_file() and os.access(binary, os.X_OK) and not force:
        # Rebuild when sources are newer than the binary.
        try:
            bin_mtime = binary.stat().st_mtime
            need = False
            if src_dir.is_dir():
                for p in src_dir.iterdir():
                    if p.is_file() and p.stat().st_mtime > bin_mtime:
                        need = True
                        break
            if not need:
                return binary
        except OSError:
            pass

    _progress(progress, "materialize FairPlayedCore…")
    materialize_fpcore(src_dir)
    build_sh = src_dir / "build.sh"
    try:
        os.chmod(build_sh, 0o755)
    except OSError:
        pass

    _progress(progress, f"build {FP_RUN}…")
    env = {**os.environ}
    try:
        proc = subprocess.run(
            ["/bin/sh", str(build_sh), str(binary)],
            cwd=str(src_dir),
            env=env,
            capture_output=True,
            text=True,
            timeout=300,
        )
    except FileNotFoundError as e:
        raise FPRunError("sh/clang not available to build fp-run") from e
    except subprocess.TimeoutExpired as e:
        raise FPRunError("fp-run build timed out") from e

    if proc.returncode != 0 or not binary.is_file():
        detail = (proc.stderr or proc.stdout or "").strip()
        raise FPRunError(
            f"fp-run build failed (exit {proc.returncode}): "
            f"{detail[-400:] or 'no compiler output'}"
        )
    try:
        os.chmod(binary, 0o755)
    except OSError:
        pass
    return binary


def _safe_name(job: dict[str, Any]) -> str:
    bundle = str(job.get("bundleId") or "").strip() or "app"
    evid = str(job.get("versionId") or job.get("adamId") or "0").strip()
    stamp = int(job.get("createdAt") or time.time())
    raw = f"{bundle}_{evid}_{stamp}".replace("/", "_").replace(" ", "_")
    return "".join(ch for ch in raw if ch.isalnum() or ch in "._-")[:120] or "app"


def _scrub_inbox_secrets(root: Path) -> None:
    inbox = root / "inbox"
    if not inbox.is_dir():
        return
    for path in inbox.glob("*.json"):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        if not isinstance(data, dict):
            continue
        changed = False
        for key in ("password", "code"):
            if data.get(key):
                data[key] = ""
                changed = True
        if changed:
            try:
                path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
                os.chmod(path, 0o600)
            except OSError:
                pass


def _run_fp(
    binary: Path,
    args: list[str],
    *,
    progress: ProgressFn | None = None,
) -> None:
    _progress(progress, " ".join([binary.name, *args[:2]]))
    try:
        proc = subprocess.run(
            [str(binary), *args],
            capture_output=True,
            text=True,
            timeout=60 * 60,
        )
    except subprocess.TimeoutExpired as e:
        raise FPRunError("fp-run timed out") from e
    except OSError as e:
        raise FPRunError(f"fp-run exec failed: {e}") from e
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise FPRunError(
            f"fp-run failed (exit {proc.returncode}): "
            f"{detail[-500:] or 'no output'}"
        )
    # Surface decrypt progress lines when present.
    err = (proc.stderr or "").strip()
    if err and progress:
        for line in err.splitlines()[-8:]:
            progress(line)


def process_job(
    job: dict[str, Any],
    *,
    progress: ProgressFn | None = None,
    otp_prompt: Callable[[], str] | None = None,
) -> Path:
    """Store login/download → build fp-run → unpack/decrypt/pack → out/*.ipa."""
    email = str(job.get("appleId") or "").strip()
    password = str(job.get("password") or "")
    code = str(job.get("code") or "").strip()
    adam = str(job.get("adamId") or "").strip()
    evid = str(job.get("versionId") or "").strip()
    if not email or not password:
        raise FPRunError("job missing Apple ID / password")
    if not adam or not evid:
        raise FPRunError("job missing adamId / versionId")

    root = fairplay.ensure_folder()
    work = root / "work"
    out_dir = root / "out"
    work.mkdir(parents=True, exist_ok=True)
    out_dir.mkdir(parents=True, exist_ok=True)

    # Ensure inject dylib + anisette gateway dep are present (best-effort).
    try:
        fairplay.ensure_iap_dylib(progress=progress)
    except fairplay.FairPlayError as e:
        _progress(progress, f"inject warn: {e}")
    try:
        fairplay.ensure_anisette(progress=progress)
    except fairplay.FairPlayError as e:
        _progress(progress, f"anisette dep warn: {e}")

    name = _safe_name(job)
    enc_ipa = work / f"{name}.encrypted.ipa"
    stage = work / f"{name}.stage"
    out_ipa = out_dir / f"{name}.ipa"

    if stage.exists():
        shutil.rmtree(stage, ignore_errors=True)
    stage.mkdir(parents=True, exist_ok=True)

    _progress(progress, f"boot v{VERSION} · anisette → delvek.bot/anisette")
    _progress(progress, "Store login / download…")
    try:
        # When otp_prompt is live, never forward job["code"] (often a GrandSlam
        # leftover) — Store OTP must come from the mid-login prompt.
        store_code = "" if otp_prompt is not None else code
        storefetch.fetch_ipa(
            email=email,
            password=password,
            code=store_code,
            adam_id=adam,
            version_id=evid,
            dest=enc_ipa,
            progress=progress,
            otp_prompt=otp_prompt,
        )
    except storefetch.StoreFetchError:
        raise
    finally:
        _scrub_inbox_secrets(root)

    binary = ensure_fp_run(progress=progress)
    if out_ipa.exists():
        try:
            out_ipa.unlink()
        except OSError:
            pass

    _run_fp(
        binary,
        ["run", str(enc_ipa), str(stage), str(out_ipa)],
        progress=progress,
    )

    if not out_ipa.is_file() or out_ipa.stat().st_size < 64:
        raise FPRunError("fp-run did not produce out IPA")

    note = out_dir / "last-run.txt"
    try:
        note.write_text(
            "\n".join(
                [
                    f"ok {out_ipa.name}",
                    f"adam={adam} evid={evid}",
                    f"appleId={email}",
                    f"encrypted={enc_ipa.name}",
                    f"bytes={out_ipa.stat().st_size}",
                    f"at={int(time.time())}",
                    "engine=FairPlayedWork/deps/fp-run",
                    "app=none (not DELvEK)",
                ]
            )
            + "\n",
            encoding="utf-8",
        )
    except OSError:
        pass

    # Drop encrypted staging when decrypt succeeded (keep stage for debug via env).
    if not os.environ.get("DELVEK_FP_KEEP_WORK"):
        try:
            enc_ipa.unlink(missing_ok=True)
        except OSError:
            pass
        shutil.rmtree(stage, ignore_errors=True)

    return out_ipa
