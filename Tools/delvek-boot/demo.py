#!/usr/bin/env python3
"""DELvEK boot — terminal UX mock for the iOS 27 a-Shell bootstrapper.

Flow mirrors in-app Browse (not “install DELvEK only”):
  sources → repo apps → app metadata → choose (sign lane + install)

Usage:
  python3 Tools/delvek-boot/demo.py
  python3 Tools/delvek-boot/demo.py --fast
  python3 Tools/delvek-boot/demo.py --script 1,3,1,1   # source, app, action, lane
"""

from __future__ import annotations

import argparse
import sys
import time

GREEN = "\033[38;2;56;242;89m"
CYAN = "\033[38;2;90;200;250m"
DIM = "\033[38;2;140;140;150m"
WHITE = "\033[97m"
RESET = "\033[0m"
BOLD = "\033[1m"

ASCII = [
    "      /========\\      ========\\  ==\\       (==)     (==)      ========\\     ==\\      ,==\\",
    "     |==----===\\    |==----==/  |==|      |==|     |==|     |==----==/    |==|    /==/ ",
    "     |==|    \\==|   |==|---     |==|      |==|    /==/      |==|---       |==|  ,==/'  ",
    "     |==|     |==|  |==|----    |==|       \\==\\  /==/       |==|----      |==| ===='   ",
    "    /==|    ,/==/   |==|____\\   |==|        \\==\\/==/        |==|____\\     |==|  \\==\\   ",
    "   /==|____/==/     |==|____/   |==|____\\    \\====/         |==|____/     |==|   \\==\\  ",
]

# Demo fixtures — shapes match SourceStore / SourceApp (not live fetch).
SOURCES = [
    {
        "id": "delvek",
        "name": "DELvEK.net",
        "url": "https://delvek.net/repo.json",
        "apps": 4607,
        "locked": True,
        "desc": "DELvEK.net repo",
    },
    {
        "id": "community",
        "name": "community.example",
        "url": "https://community.example/repo.json",
        "apps": 128,
        "locked": False,
        "desc": "Added source (demo)",
    },
]

APPS = {
    "delvek": [
        {
            "n": 1,
            "name": "Free Streaming¹",
            "bundle": "Tv.DELvEK.NET",
            "version": "9.9.9",
            "size": "84.2 MB",
            "updated": "2026-12-08",
            "subtitle": "IPTV · DELvEK",
            "desc": "Streaming client from the DELvEK.net feed.",
        },
        {
            "n": 2,
            "name": "iDELvEK (Downloads)",
            "bundle": "app.idelvek.net",
            "version": "2.0.1",
            "size": "12.1 MB",
            "updated": "2026-12-07",
            "subtitle": "Downloads helper",
            "desc": "Companion downloader listed on DELvEK.net.",
        },
        {
            "n": 3,
            "name": "DELvEK",
            "bundle": "bot.delvek.app",
            "version": "3.8.8",
            "size": "18.4 MB",
            "updated": "2026-12-10",
            "subtitle": "FairPlay · native install",
            "desc": "The DELvEK app itself — optional; not the only target.",
        },
        {
            "n": 4,
            "name": "AudioMack+",
            "bundle": "com.audiomack.iphone",
            "version": "8.12.1",
            "size": "96.0 MB",
            "updated": "2026-12-05",
            "subtitle": "Music",
            "desc": "Repo IPA with store-version metadata.",
        },
    ],
    "community": [
        {
            "n": 1,
            "name": "Example Tool",
            "bundle": "com.example.tool",
            "version": "1.0.0",
            "size": "4.2 MB",
            "updated": "2026-11-01",
            "subtitle": "Demo",
            "desc": "Placeholder app from an added repo.json.",
        },
    ],
}

FAST = False
SCRIPT: list[str] = []
SCRIPT_I = 0


def pause(seconds: float) -> None:
    if not FAST:
        time.sleep(seconds)


def out(text: str = "", end: str = "\n") -> None:
    sys.stdout.write(text + end)
    sys.stdout.flush()


def stamp(t: float) -> str:
    return f"{DIM}[{t:0.6f}]{RESET} "


def ok(label: str, trailing: str = "Ok") -> None:
    out(f"  {GREEN}[✓]{RESET} {WHITE}{label}{RESET}  {DIM}{trailing}{RESET}")
    pause(0.06)


def step(t: float, msg: str, hold: float = 0.10) -> None:
    out(stamp(t) + f"{WHITE}{msg}{RESET}")
    pause(hold)


def ask(prompt: str, default: str = "1") -> str:
    global SCRIPT_I
    out(f"  {CYAN}>{RESET} ", end="")
    if SCRIPT_I < len(SCRIPT):
        val = SCRIPT[SCRIPT_I]
        SCRIPT_I += 1
        out(f"{WHITE}{val}{RESET}")
        out()
        return val
    try:
        raw = input().strip()
    except EOFError:
        raw = default
        out(default)
    out()
    return raw or default


def banner() -> None:
    out()
    out(f"  {CYAN}{BOLD}delvek.bot{RESET}                              {DIM}boot 0.1.0{RESET}")
    out()
    for line in ASCII:
        out(f"{CYAN}{line}{RESET}")
        pause(0.015)
    out()
    out(f"  {WHITE}{BOLD}iOS 27 BOOTSTRAPPER{RESET}")
    out(f"  {DIM}— from a-Shell · Browse · install —{RESET}")
    out()


def host_probe() -> None:
    step(0.110002, "Host: a-Shell · arm64")
    step(0.210004, "Device: iPhone17,2 · Apple A18 Pro")
    step(0.310006, "iOS: 27.0 (Build 23A341)")
    out()
    for label in (
        "Shell sandbox",
        "Loopback contract 10.7.0.1",
        "Remotepairing host",
        "InstallationProxy",
        "repo.json parser",
        "FairPlay decrypt",
    ):
        ok(label)
    out()


def pick_source() -> dict:
    step(0.702018, "Loading sources…", 0.12)
    out(f"  {WHITE}Sources{RESET}  {DIM}(same list as Browse){RESET}")
    out()
    for i, s in enumerate(SOURCES, 1):
        lock = f" {DIM}locked{RESET}" if s["locked"] else ""
        out(f"  {CYAN}[{i}]{RESET}  {WHITE}{s['name']}{RESET}{lock}")
        out(f"      {DIM}{s['url']}{RESET}")
        out(f"      {DIM}{s['apps']} apps · {s['desc']}{RESET}")
        out()
    out(f"  {CYAN}[a]{RESET}  {DIM}Add repo.json URL…{RESET}")
    out()
    out(f"  {DIM}Open a source:{RESET}")
    choice = ask("source", "1")
    if choice.lower() == "a":
        out(f"  {DIM}Paste URL:{RESET}")
        ask("url", "https://example.com/repo.json")
        out(f"  {DIM}(demo) would append to sources — using DELvEK.net{RESET}")
        out()
        return SOURCES[0]
    try:
        idx = int(choice) - 1
    except ValueError:
        idx = 0
    if idx < 0 or idx >= len(SOURCES):
        idx = 0
    return SOURCES[idx]


def pick_app(source: dict) -> dict:
    apps = APPS[source["id"]]
    step(1.102018, f"Fetching {source['url']} …", 0.18)
    ok(f"{source['name']}", f"{source['apps']} apps")
    out()
    out(f"  {WHITE}Apps{RESET}  {DIM}showing {len(apps)} of {source['apps']} · sort: updated{RESET}")
    out()
    for a in apps:
        out(f"  {CYAN}[{a['n']}]{RESET}  {WHITE}{a['name']}{RESET}")
        out(f"      {DIM}{a['bundle']} · v{a['version']} · {a['size']} · {a['updated']}{RESET}")
        out()
    out(f"  {DIM}/  search   n  next page   q  back{RESET}")
    out()
    out(f"  {DIM}Open an app:{RESET}")
    choice = ask("app", "3")
    try:
        n = int(choice)
    except ValueError:
        n = apps[0]["n"]
    for a in apps:
        if a["n"] == n:
            return a
    return apps[0]


def show_metadata(source: dict, app: dict) -> None:
    step(1.602028, "App metadata", 0.08)
    out()
    out(f"  {WHITE}{BOLD}{app['name']}{RESET}")
    out(f"  {DIM}{app['subtitle']}{RESET}")
    out()
    rows = [
        ("bundle", app["bundle"]),
        ("version", app["version"]),
        ("size", app["size"]),
        ("updated", app["updated"]),
        ("source", source["name"]),
        ("ipa", f"repo → {app['bundle']}.ipa"),
    ]
    width = max(len(k) for k, _ in rows)
    for k, v in rows:
        out(f"  {DIM}{k:<{width}}{RESET}  {WHITE}{v}{RESET}")
    out()
    out(f"  {DIM}{app['desc']}{RESET}")
    out()


def choose_action() -> str:
    out(f"  {WHITE}Choose{RESET}")
    out()
    out(f"  {CYAN}[1]{RESET}  Install (sign + native)")
    out(f"  {CYAN}[2]{RESET}  Decrypt latest & inject  {DIM}(FairPlay · Store IPA){RESET}")
    out(f"  {CYAN}[3]{RESET}  Versions…")
    out(f"  {CYAN}[4]{RESET}  Back to apps")
    out()
    return ask("action", "1")


def choose_lane() -> int:
    out(f"  {WHITE}Sign lane{RESET}")
    out()
    out(f"  {CYAN}[1]{RESET}  Staff-signed IPA  {DIM}(when the feed already ships a signed build){RESET}")
    out(f"  {CYAN}[2]{RESET}  Your .p12 + provision  {DIM}(uN · Documents/delvek-boot/){RESET}")
    out()
    raw = ask("lane", "1")
    return 2 if raw == "2" else 1


def decrypt_flow(app: dict) -> None:
    """Mirrors RepoAppDetailSheet 'Decrypt latest & inject' stages."""
    step(2.102018, "Decrypt latest & inject", 0.10)
    step(2.180020, f"Probing App Store for {app['bundle']} …", 0.16)
    ok("Store listing", f"{app['version']} → newer build available")
    step(2.310028, "Downloading Store IPA …", 0.22)
    ok("Store IPA", "142.0 MB")
    step(2.510040, "FairPlay decrypt …", 0.28)
    for label, trailing in (
        ("Request license", "Ok"),
        ("CKC / SPC", "Ok"),
        ("Decrypt segments", "100%"),
        ("Repack IPA", "Ok"),
    ):
        ok(label, trailing)
    out()
    step(2.810050, "Injecting repo dylibs / patches …", 0.18)
    ok("Inject complete", app["name"])
    out()
    out(f"  {GREEN}{BOLD}[✓] Decrypt complete{RESET}")
    out(f"  {DIM}IPA ready in Documents/delvek-boot/out/{RESET}")
    out()
    out(f"  {WHITE}Next{RESET}")
    out()
    out(f"  {CYAN}[1]{RESET}  Install decrypted IPA (sign + native)")
    out(f"  {CYAN}[2]{RESET}  Keep file only")
    out()
    nxt = ask("next", "1")
    if nxt == "1":
        lane = choose_lane()
        sign_and_install(app, lane, from_decrypt=True)
    else:
        out(f"  {DIM}Left decrypted IPA on disk — open Choose › Install later.{RESET}")
        out()


def sign_and_install(app: dict, lane: int, from_decrypt: bool = False) -> None:
    if from_decrypt:
        step(3.102018, "Using decrypted IPA from out/", 0.10)
        ok(f"{app['name']} (decrypted)", "ready")
        if lane == 2:
            step(3.210022, "Scanning Documents/delvek-boot/ …", 0.10)
            ok("identity.p12")
            ok("matching.mobileprovision")
            step(3.310028, "Signing with uN …", 0.16)
            ok(f"Signed {app['bundle']}")
        else:
            step(3.210022, "Lane 1 — staff resign skipped · already decrypted build", 0.10)
            ok(f"Signed {app['bundle']}")
    elif lane == 1:
        step(2.102018, "Lane 1 — staff-signed IPA", 0.12)
        step(2.210022, f"Fetching signed IPA for {app['bundle']} …", 0.18)
        ok(f"{app['name']} {app['version']}", app["size"])
    else:
        step(2.102018, "Lane 2 — user certificate", 0.12)
        step(2.210022, f"Fetching unsigned IPA for {app['bundle']} …", 0.18)
        ok(f"{app['name']} (unsigned)", app["size"])
        step(2.402030, "Scanning Documents/delvek-boot/ …", 0.12)
        ok("identity.p12")
        ok("matching.mobileprovision")
        step(2.610040, "Signing with uN …", 0.20)
        ok(f"Signed {app['bundle']}")
    out()
    t0 = 4.102018 if from_decrypt else 3.102018
    step(t0, "Bringing up loopback 10.7.0.2 → 10.7.0.1 …", 0.14)
    ok("WireGuard loopback", "up")
    step(t0 + 0.208006, "Advertising _remotepairing-pairable-host._tcp. …", 0.12)
    out(f"  {DIM}Enter PIN from Developer Mode › Pair:{RESET}")
    out(f"  {CYAN}>{RESET} {DIM}••••{RESET}")
    pause(0.15)
    out()
    ok("DEVICE PASS pairing sealed")
    out()
    step(t0 + 1.0, "Staging IPA over AFC → /PublicStaging/ …", 0.16)
    step(t0 + 1.178012, f"InstallationProxy · {app['bundle']} …", 0.20)
    ok(f"{app['name']} installed")
    out()
    out(f"  {GREEN}{BOLD}[✓] Install complete{RESET}")
    out(f"  {DIM}Pick another app, or open DELvEK when you want the full UI.{RESET}")
    out()


def main() -> int:
    global FAST, SCRIPT
    parser = argparse.ArgumentParser(description="DELvEK a-Shell bootstrapper UX demo")
    parser.add_argument("--fast", action="store_true")
    parser.add_argument(
        "--script",
        help="Comma choices: source,app,action[,lane|next,lane]  "
        "e.g. 1,3,1,2  or decrypt then install: 1,4,2,1,2",
    )
    args = parser.parse_args()
    FAST = args.fast
    if args.script:
        SCRIPT = [p.strip() for p in args.script.split(",") if p.strip()]

    banner()
    host_probe()
    source = pick_source()
    app = pick_app(source)
    show_metadata(source, app)
    action = choose_action()
    if action == "2":
        decrypt_flow(app)
        return 0
    if action != "1":
        out(f"  {DIM}(demo) Install [1] and Decrypt [2] are wired — re-run with those{RESET}")
        out()
        return 0
    lane = choose_lane()
    sign_and_install(app, lane)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
