"""Interactive Browse → Choose CLI for a-Shell."""

from __future__ import annotations

import argparse
import re
import sys
from typing import Callable

from . import __version__, api, config, ota, repo
from .repo import SourceApp

GREEN = "\033[38;2;56;242;89m"
CYAN = "\033[38;2;90;200;250m"
DIM = "\033[38;2;140;140;150m"
WHITE = "\033[97m"
RESET = "\033[0m"
BOLD = "\033[1m"
RED = "\033[38;2;255;90;90m"

ASCII = [
    "      /========\\      ========\\  ==\\       (==)     (==)      ========\\     ==\\      ,==\\",
    "     |==----===\\    |==----==/  |==|      |==|     |==|     |==----==/    |==|    /==/ ",
    "     |==|    \\==|   |==|---     |==|      |==|    /==/      |==|---       |==|  ,==/'  ",
    "     |==|     |==|  |==|----    |==|       \\==\\  /==/       |==|----      |==| ===='   ",
    "    /==|    ,/==/   |==|____\\   |==|        \\==\\/==/        |==|____\\     |==|  \\==\\   ",
    "   /==|____/==/     |==|____/   |==|____\\    \\====/         |==|____/     |==|   \\==\\  ",
]


def out(msg: str = "") -> None:
    print(msg, flush=True)


def banner() -> None:
    out(GREEN + BOLD)
    for line in ASCII:
        out(line)
    out(RESET)
    out(f"  {WHITE}{BOLD}DELvEK boot{RESET}  {DIM}v{__version__} · Browse → OTA · Decrypt{RESET}")
    out()


def prompt(label: str, script: list[str] | None) -> str:
    if script is not None and script:
        choice = script.pop(0)
        out(f"{label}{choice}")
        return choice
    try:
        return input(label).strip()
    except EOFError:
        return ""


def pick_index(label: str, n: int, script: list[str] | None) -> int | None:
    raw = prompt(label, script)
    if not raw or raw.lower() in ("q", "quit", "b", "back"):
        return None
    if not raw.isdigit():
        out(f"{RED}Enter a number 1–{n}{RESET}")
        return None
    i = int(raw)
    if i < 1 or i > n:
        out(f"{RED}Out of range{RESET}")
        return None
    return i - 1


def ensure_as_code(script: list[str] | None) -> str:
    code = config.get_as_code()
    if code:
        return code
    out(f"{CYAN}AS License{RESET} is stored in Documents/delvek-boot/config.json")
    out(f"{DIM}Needed for VPS IPA stage and decrypt.team jobs.{RESET}")
    raw = prompt("Paste AS-… code (or Enter to skip): ", script)
    if raw:
        config.set_as_code(raw)
        return config.get_as_code()
    return ""


def list_sources() -> list[dict]:
    sources = [
        {
            "id": "delvek",
            "name": "DELvEK.net",
            "url": config.DEFAULT_REPO_URL,
            "locked": True,
        }
    ]
    for extra in config.extra_sources():
        sources.append({**extra, "locked": False})
    return sources


def screen_sources(script: list[str] | None) -> dict | None:
    while True:
        out(f"{BOLD}Sources{RESET}  {DIM}(locked DELvEK.net + extras){RESET}")
        sources = list_sources()
        for i, s in enumerate(sources, 1):
            lock = " 🔒" if s.get("locked") else ""
            out(f"  {CYAN}[{i}]{RESET}  {s['name']}{lock}")
            out(f"       {DIM}{s['url']}{RESET}")
        out(f"  {CYAN}[a]{RESET}  Add repo.json URL")
        out(f"  {CYAN}[c]{RESET}  Set / show AS License")
        out(f"  {CYAN}[q]{RESET}  Quit")
        raw = prompt("> ", script)
        if not raw or raw.lower() in ("q", "quit"):
            return None
        if raw.lower() == "a":
            url = prompt("repo.json URL: ", script)
            if url:
                config.add_source(url)
            continue
        if raw.lower() == "c":
            current = config.get_as_code()
            out(f"Current: {current or '(none)'}")
            nxt = prompt("New AS-… code (Enter keeps): ", script)
            if nxt:
                config.set_as_code(nxt)
            continue
        if raw.isdigit():
            i = int(raw)
            if 1 <= i <= len(sources):
                return sources[i - 1]
        out(f"{RED}Pick a source number{RESET}")


def screen_apps(source: dict, script: list[str] | None) -> SourceApp | None:
    out(f"Fetching {source['url']} …")
    try:
        parsed = repo.fetch_repo(source["url"])
    except Exception as e:
        out(f"{RED}Fetch failed: {e}{RESET}")
        return None
    groups = repo.group_by_bundle(parsed.apps)
    out(f"{BOLD}{parsed.name}{RESET}  {DIM}{len(groups)} apps · {len(parsed.apps)} versions{RESET}")
    # Cap list for terminal usability
    shown = groups[:80]
    for i, (_bundle, versions) in enumerate(shown, 1):
        app = versions[0]
        dl = "↓" if app.download_url else "·"
        out(
            f"  {CYAN}[{i}]{RESET}  {dl} {app.name}  "
            f"{DIM}{app.version} · {app.size_mb} · {app.bundle}{RESET}"
        )
    if len(groups) > len(shown):
        out(f"  {DIM}… {len(groups) - len(shown)} more not shown{RESET}")
    out(f"  {CYAN}[b]{RESET}  Back")
    idx = pick_index("> ", len(shown), script)
    if idx is None:
        return None
    return shown[idx][1][0]


def screen_meta(app: SourceApp) -> None:
    out(f"{BOLD}{app.name}{RESET}")
    out(f"  Bundle   {app.bundle}")
    out(f"  Version  {app.version}")
    out(f"  Size     {app.size_mb}")
    out(f"  Updated  {app.updated}")
    if app.subtitle:
        out(f"  Subtitle {app.subtitle}")
    if app.download_url:
        out(f"  IPA      {DIM}{app.download_url}{RESET}")
    else:
        out(f"  IPA      {RED}(none in feed){RESET}")
    if app.description:
        desc = app.description.strip().replace("\n", " ")
        if len(desc) > 280:
            desc = desc[:277] + "…"
        out(f"  {DIM}{desc}{RESET}")
    out()


def do_install(app: SourceApp, script: list[str] | None) -> None:
    ensure_as_code(script)
    try:
        plan = ota.prepare_install(app, progress=lambda m: out(f"  {DIM}{m}{RESET}") if m else None)
    except Exception as e:
        out(f"{RED}Install prep failed: {e}{RESET}")
        return
    out(f"{GREEN}Ready ({plan.mode}){RESET}")
    out(f"  IPA      {plan.ipa_url}")
    out(f"  Manifest {plan.manifest_url}")
    out(f"  itms     {plan.itms}")
    out()
    out("Opening Safari install prompt (itms-services)…")
    if not ota.try_open(plan.itms):
        out(f"{CYAN}Copy this into Safari:{RESET}")
        out(plan.itms)


def do_decrypt(app: SourceApp, script: list[str] | None, *, then_stage: bool) -> None:
    code = ensure_as_code(script)
    if not code:
        out(f"{RED}Decrypt needs an AS License{RESET}")
        return
    q = prompt(f"App Store search [{app.name} / {app.bundle}]: ", script) or app.bundle or app.name
    out("Searching decrypt.team store…")
    try:
        found = api.store_search(q)
    except api.APIError as e:
        out(f"{RED}Search failed: {e}{RESET}")
        return
    items = found.get("items") or []
    if not items:
        out(f"{RED}No App Store hits{RESET}")
        return
    for i, item in enumerate(items[:12], 1):
        out(
            f"  {CYAN}[{i}]{RESET}  {item.get('trackName')}  "
            f"{DIM}{item.get('bundleId')} · id {item.get('trackId')}{RESET}"
        )
    idx = pick_index("Pick app> ", min(12, len(items)), script)
    if idx is None:
        return
    hit = items[idx]
    adam = str(hit.get("trackId") or "")
    out("Loading versions…")
    try:
        vers = api.store_versions(adam)
    except api.APIError as e:
        out(f"{RED}Versions failed: {e}{RESET}")
        return
    versions = vers.get("versions") or []
    if not versions:
        out(f"{RED}No version history{RESET}")
        return
    for i, v in enumerate(versions[:20], 1):
        evid = v.get("versionId") or v.get("evid") or v.get("externalId") or v.get("id") or "?"
        label = v.get("versionString") or v.get("version") or "?"
        out(f"  {CYAN}[{i}]{RESET}  {label}  {DIM}evid {evid}{RESET}")
    vidx = pick_index("Pick version> ", min(20, len(versions)), script)
    if vidx is None:
        return
    chosen = versions[vidx]
    evid = str(
        chosen.get("versionId")
        or chosen.get("evid")
        or chosen.get("externalId")
        or chosen.get("id")
        or ""
    )
    vstr = str(chosen.get("versionString") or chosen.get("version") or "")
    out("Queuing web decrypt…")
    try:
        queued = api.web_decrypt(
            adam_id=adam,
            version_id=evid,
            track_name=str(hit.get("trackName") or app.name),
            version_string=vstr,
            bundle_id=str(hit.get("bundleId") or app.bundle),
            artwork_url=str(hit.get("artworkUrl512") or "") or None,
        )
    except api.APIError as e:
        out(f"{RED}Queue failed: {e}{RESET}")
        return
    job = queued.get("job") or {}
    job_id = str(job.get("id") or "")
    if not job_id:
        out(f"{RED}No job id in response{RESET}")
        return
    out(f"Job {job_id} — waiting for phone worker…")
    try:
        done = api.poll_decrypt(job_id)
    except api.APIError as e:
        out(f"{RED}Poll failed: {e}{RESET}")
        return
    status = str((done.get("job") or {}).get("status") or "")
    if status != "completed":
        out(f"{RED}Decrypt {status}: {(done.get('job') or {}).get('phase')}{RESET}")
        return
    dest = config.out_dir() / f"{hit.get('bundleId') or app.bundle}-{vstr or 'decrypted'}.ipa"
    out(f"Downloading artifact → {dest.name}")
    try:
        api.download_decrypt_artifact(job_id, dest)
    except Exception as e:
        out(f"{RED}Download failed: {e}{RESET}")
        return
    out(f"{GREEN}IPA ready{RESET}  {dest}")
    if then_stage:
        try:
            plan = ota.prepare_local_ipa_install(
                dest,
                bundle_id=str(hit.get("bundleId") or app.bundle),
                version=vstr or "0",
                name=str(hit.get("trackName") or app.name),
                progress=lambda m: out(f"  {DIM}{m}{RESET}"),
            )
        except Exception as e:
            out(f"{RED}Stage failed: {e}{RESET}")
            return
        out(plan.itms)
        ota.try_open(plan.itms)


def screen_choose(app: SourceApp, script: list[str] | None) -> None:
    while True:
        screen_meta(app)
        out(f"{BOLD}Choose{RESET}")
        out(f"  {CYAN}[1]{RESET}  Install (HTTPS genPlist / VPS stage → itms-services)")
        out(f"  {CYAN}[2]{RESET}  Decrypt latest via decrypt.team (poll + download)")
        out(f"  {CYAN}[3]{RESET}  Decrypt + stage OTA")
        out(f"  {CYAN}[b]{RESET}  Back")
        raw = prompt("> ", script)
        if not raw or raw.lower() in ("b", "back"):
            return
        if raw == "1":
            do_install(app, script)
        elif raw == "2":
            do_decrypt(app, script, then_stage=False)
        elif raw == "3":
            do_decrypt(app, script, then_stage=True)
        else:
            out(f"{RED}Unknown option{RESET}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="delvek-boot", description="DELvEK Browse / OTA / decrypt client")
    parser.add_argument("--version", action="store_true")
    parser.add_argument(
        "--script",
        help="Comma-separated non-interactive choices",
    )
    parser.add_argument("--set-code", metavar="AS-…", help="Write AS License to config.json and exit")
    args = parser.parse_args(argv)

    if args.version:
        out(__version__)
        return 0
    if args.set_code:
        if not re.match(r"^(AS|UNL)-[0-9A-Fa-f]{5}-[0-9A-Fa-f]{3}-[0-9A-Fa-f]{2}$", args.set_code):
            out(f"{RED}Code shape looks wrong (expected AS-XXXXX-XXX-XX){RESET}")
            return 2
        config.set_as_code(args.set_code)
        out(f"Saved AS License to {config.config_path()}")
        return 0

    script = [p for p in (args.script or "").split(",") if p] or None
    banner()
    code = config.get_as_code()
    if code:
        out(f"  AS License  {DIM}{code}{RESET}")
    else:
        out(f"  AS License  {DIM}not set · Documents/delvek-boot/config.json{RESET}")
    out()

    while True:
        source = screen_sources(script)
        if source is None:
            break
        while True:
            app = screen_apps(source, script)
            if app is None:
                break
            screen_choose(app, script)
            if script is not None and not script:
                return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
