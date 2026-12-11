#!/usr/bin/env python3
"""DELvEK boot — terminal UX mock for the iOS 27 a-Shell bootstrapper.

Both signing lanes:
  1  Staff-signed IPA  (download → loopback → pair → install)
  2  User .p12         (download → sign → loopback → pair → install)

Usage:
  python3 Tools/delvek-boot/demo.py            # interactive lane pick
  python3 Tools/delvek-boot/demo.py --lane 1
  python3 Tools/delvek-boot/demo.py --lane 2 --fast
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

FAST = False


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
    pause(0.08)


def step(t: float, msg: str, hold: float = 0.12) -> None:
    out(stamp(t) + f"{WHITE}{msg}{RESET}")
    pause(hold)


def prompt_line(text: str) -> None:
    out(f"  {CYAN}>{RESET} {DIM}{text}{RESET}")
    pause(0.15)


def banner() -> None:
    out()
    out(f"  {CYAN}{BOLD}delvek.bot{RESET}                              {DIM}boot 0.1.0{RESET}")
    out()
    for line in ASCII:
        out(f"{CYAN}{line}{RESET}")
        pause(0.02)
    out()
    out(f"  {WHITE}{BOLD}iOS 27 BOOTSTRAPPER{RESET}")
    out(f"  {DIM}— from a-Shell —{RESET}")
    out()


def host_probe() -> None:
    step(0.110002, "Host: a-Shell · arm64")
    step(0.210004, "Device: iPhone17,2 · Apple A18 Pro")
    step(0.310006, "iOS: 27.0 (Build 23A341)")
    step(0.420009, "Developer Mode: enabled")
    step(0.552010, "Local Network: granted")
    out()
    for label in (
        "Shell sandbox",
        "Loopback contract 10.7.0.1",
        "Remotepairing host",
        "InstallationProxy",
    ):
        ok(label)
    out()


def choose_lane(forced: int | None) -> int:
    if forced in (1, 2):
        out(f"  {DIM}Sign lane:{RESET} {WHITE}{forced}{RESET}")
        out()
        return forced

    out(f"  {WHITE}How should DELvEK be signed?{RESET}")
    out()
    out(f"  {CYAN}[1]{RESET}  Staff-signed IPA")
    out(f"      {DIM}Download a release already signed for bot.delvek.app{RESET}")
    out(f"      {DIM}+ tunnel. Fastest first install.{RESET}")
    out()
    out(f"  {CYAN}[2]{RESET}  Your .p12 + provision")
    out(f"      {DIM}Drop certs in Documents/delvek-boot/, we sign the{RESET}")
    out(f"      {DIM}unsigned IPA with the same uN model as the app.{RESET}")
    out()
    out(f"  {CYAN}>{RESET} ", end="")
    try:
        raw = input().strip()
    except EOFError:
        raw = "1"
        out("1")
    out()
    if raw == "2":
        return 2
    return 1


def lane_staff_signed() -> None:
    step(1.102018, "Lane 1 — staff-signed IPA")
    step(1.210022, "Fetching https://airshare.lol/updates …", 0.22)
    step(1.340028, "Mirror hit · delvek 3.8.8 (388)", 0.14)
    ok("delvek.ipa", "18.4 MB")
    out()


def lane_user_p12() -> None:
    step(1.102018, "Lane 2 — user certificate")
    step(1.210022, "Fetching unsigned delvek.ipa …", 0.22)
    ok("delvek.ipa (unsigned)", "18.4 MB")
    step(1.402030, "Scanning Documents/delvek-boot/ …", 0.16)
    ok("identity.p12")
    ok("bot.delvek.app.mobileprovision")
    step(1.610040, "Signing with uN · entitlements packet-tunnel-provider …", 0.28)
    ok("Signed bot.delvek.app + bot.delvek.app.tunnel")
    out()


def pair_and_install() -> None:
    step(2.102018, "Bringing up loopback 10.7.0.2 → 10.7.0.1 …", 0.20)
    ok("WireGuard loopback", "up")
    step(2.310024, "Advertising _remotepairing-pairable-host._tcp. …", 0.18)
    out(f"  {DIM}On this iPhone:{RESET}")
    out(f"  {DIM}Settings › Privacy & Security › Developer Mode › Pair with Mac / Device{RESET}")
    out(f"  {DIM}Enter the PIN shown there:{RESET}")
    prompt_line("••••")
    pause(0.25)
    ok("DEVICE PASS pairing sealed")
    out()
    step(3.102018, "Staging IPA over AFC → /PublicStaging/ …", 0.22)
    step(3.280030, "InstallationProxy · bot.delvek.app …", 0.28)
    ok("DELvEK installed")
    ok("Tunnel appex registered")
    out()
    step(3.510040, "Handoff — open DELvEK to finish onboarding.", 0.12)
    out()
    out(f"  {GREEN}{BOLD}[✓] Bootstrap complete{RESET}")
    out(f"  {DIM}In-app native install takes over from here.{RESET}")
    out()


def main() -> int:
    global FAST
    parser = argparse.ArgumentParser(description="DELvEK a-Shell bootstrapper UX demo")
    parser.add_argument("--lane", type=int, choices=(1, 2), help="Skip the menu")
    parser.add_argument("--fast", action="store_true", help="No animation delay")
    args = parser.parse_args()
    FAST = args.fast

    banner()
    host_probe()
    lane = choose_lane(args.lane)
    if lane == 2:
        lane_user_p12()
    else:
        lane_staff_signed()
    pair_and_install()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
