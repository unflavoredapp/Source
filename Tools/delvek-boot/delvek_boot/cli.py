"""Interactive Decrypt CLI for a-Shell."""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

from . import (
    __version__,
    api,
    certs,
    config,
    device,
    fairplay,
    fprun,
    ota,
    repo,
    storeauth,
    storefetch,
    update,
)
from .repo import SourceApp

GREEN = "\033[38;2;56;242;89m"
CYAN = "\033[38;2;90;200;250m"
DIM = "\033[38;2;140;140;150m"
WHITE = "\033[97m"
RESET = "\033[0m"
BOLD = "\033[1m"
RED = "\033[38;2;255;90;90m"
YELLOW = "\033[38;2;255;200;80m"

# Delvek.bot identity: DB-EGXLBK-00 · legacy AS-/UnL- still accepted.
DB_CODE_RE = re.compile(
    r"^(?:DB-[0-9A-Za-z]{6}-[0-9A-Za-z]{2}|(?:AS|UNL)-[0-9A-Fa-f]{5}-[0-9A-Fa-f]{3}-[0-9A-Fa-f]{2})$"
)
AS_CODE_RE = DB_CODE_RE  # back-compat alias


def out(msg: str = "") -> None:
    print(msg, flush=True)


def ensure_tty() -> bool:
    """Reattach stdin to the console.

    `curl … | sh` leaves stdin as the pipe. After install, `input()` then
    hits EOF and the Welcome menu looks dead — a-Shell gets the next `1`.
    /dev/tty is the real keyboard in a-Shell.
    """
    try:
        if sys.stdin is not None and sys.stdin.isatty():
            return True
    except Exception:
        pass
    try:
        sys.stdin = open("/dev/tty", "r", encoding="utf-8", errors="replace")  # noqa: SIM115
        return sys.stdin.isatty()
    except OSError:
        return False


def banner() -> None:
    out(f"  {WHITE}{BOLD}DELvEK boot{RESET}  {DIM}v{__version__} · Decrypt{RESET}")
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


def session_label() -> str:
    if config.is_logged_in():
        return f"Login · {config.get_as_code()}"
    return "Guest"


def require_login(script: list[str] | None, *, why: str) -> bool:
    if config.is_logged_in():
        return True
    out(f"{DIM}{why} needs Login (DB Identity).{RESET}")
    raw = prompt("Switch to Login now? [y/N]: ", script)
    if raw.lower() in ("y", "yes", "1"):
        return do_login(script)
    return False


def do_login(script: list[str] | None) -> bool:
    existing = config.get_as_code()
    if existing:
        out(f"Saved identity  {DIM}{existing}{RESET}")
        raw = prompt("DB Identity (Enter keeps saved): ", script)
        code = raw or existing
    else:
        out(f"{CYAN}Login{RESET}  {DIM}DB Identity (delvek.bot) unlocks decrypt + VPS stage{RESET}")
        code = prompt("Paste DB-… code (e.g. DB-EGXLBK-00): ", script)
    if not code:
        out(f"{RED}No code entered{RESET}")
        return False
    if not DB_CODE_RE.match(code.strip().upper()):
        out(f"{RED}Code shape looks wrong (expected DB-XXXXXX-XX, e.g. DB-EGXLBK-00){RESET}")
        return False
    code = code.strip().upper()
    out(f"Checking {code} on {config.license_api_base()}…")
    try:
        info = api.license_lookup(code)
    except api.APIError as e:
        out(f"{RED}Login failed: {e}{RESET}")
        # Still allow saving if the VPS is down but shape is right — user choice.
        raw = prompt("Save code anyway and continue? [y/N]: ", script)
        if raw.lower() not in ("y", "yes"):
            return False
        config.set_as_code(code)
        config.set_mode("login")
        out(f"{GREEN}Saved{RESET}  {DIM}(offline){RESET}")
        return True

    config.set_as_code(code)
    config.set_mode("login")
    role = ""
    if isinstance(info, dict):
        role = str(info.get("role") or (info.get("license") or {}).get("role") or "")
        user = str(
            info.get("username")
            or info.get("dbid")
            or (info.get("license") or {}).get("username")
            or ""
        )
        bits = [b for b in (user, role) if b]
        if bits:
            out(f"{GREEN}Logged in{RESET}  {WHITE}{' · '.join(bits)}{RESET}")
        else:
            out(f"{GREEN}Logged in{RESET}  {DIM}{code}{RESET}")
    else:
        out(f"{GREEN}Logged in{RESET}  {DIM}{code}{RESET}")
    # Drop guest session certs; pull anything already on the account.
    certs.clear_session()
    try:
        n = len(certs.list_account_certs())
        if n:
            out(f"  Certificates  {DIM}{n} on account{RESET}")
    except Exception:
        pass
    return True


def do_guest() -> None:
    config.set_mode("guest")
    # Guest certs never persist — drop any prior session material.
    certs.clear_session()
    out(f"{GREEN}Guest{RESET}  {DIM}certs session-only · Login required for Decrypt{RESET}")


def _prompt_cert_files(script: list[str] | None) -> tuple[Path, Path | None, str, str] | None:
    drop = certs.ensure_certificates_folder()
    out(
        f"{DIM}Prefer drop folder: Documents/Delvek/{certs.FOLDER_NAME} "
        f"(.zip or .p12 + .mp + password.txt) then [r] Refresh.{RESET}"
    )
    out(f"{DIM}Or paste paths (Documents / Delvek also searched).{RESET}")
    out(f"  {DIM}{drop}{RESET}")
    p12_raw = prompt("path to .p12: ", script)
    p12 = certs.resolve_path(p12_raw) if p12_raw else None
    if not p12:
        out(f"{RED}p12 not found{RESET}")
        return None
    prof_raw = prompt("path to .mobileprovision / .mp (Enter skips): ", script)
    profile = certs.resolve_path(prof_raw) if prof_raw else None
    password = prompt("p12 password (Enter if none): ", script)
    name = prompt(f"display name [{p12.name}]: ", script) or p12.name
    return p12, profile, password, name


def _refresh_certs(*, logged: bool) -> None:
    """Scan drop folder, then (Login) reload account list."""
    drop = certs.ensure_certificates_folder()
    out(f"Scanning  {DIM}{drop}{RESET}")
    imported = certs.import_from_drop(login=logged)
    if not imported:
        out(f"  {DIM}No new .zip / .p12 drops.{RESET}")
    for row in imported:
        if row.get("ok"):
            where = "account" if row.get("login") else "session"
            out(f"  {GREEN}+{RESET} {row.get('displayName')}  {DIM}{where}{RESET}")
        else:
            out(f"  {RED}x{RESET} {row.get('displayName')}: {row.get('error')}")
    if logged:
        n = len(certs.list_account_certs())
        out(f"  Account now has {n} certificate(s)")
    else:
        n = len(certs.session_certs())
        out(f"  Session now has {n} certificate(s)")


def screen_certs(script: list[str] | None) -> None:
    """Login: account certs (persistent). Guest: session certs (not saved)."""
    certs.ensure_certificates_folder()
    while True:
        logged = config.is_logged_in()
        out(f"{BOLD}Certificates{RESET}  {DIM}{session_label()}{RESET}")
        out(
            f"  {DIM}Drop folder: Documents/Delvek/{certs.FOLDER_NAME} "
            f"(.zip or .p12 + .mobileprovision/.mp + password.txt){RESET}"
        )
        if logged:
            out(f"  {DIM}Account certs persist on your DB Identity.{RESET}")
            items = certs.list_account_certs()
        else:
            out(f"  {DIM}Guest certs stay in this session only — not saved.{RESET}")
            items = certs.session_certs()

        if not items:
            out(f"  {DIM}(none) — drop files then [r] Refresh{RESET}")
        else:
            active = certs.active_id()
            for i, c in enumerate(items, 1):
                mark = "*" if c.get("id") == active else " "
                persist = "account" if c.get("persistent") or logged else "session"
                out(
                    f"  {CYAN}[{i}]{RESET}{mark} {c.get('displayName') or c.get('id')}  "
                    f"{DIM}{persist} · {c.get('id', '')[:8]}{RESET}"
                )

        out(f"  {CYAN}[r]{RESET}  Refresh (scan drop folder"
            + ("; reload account" if logged else "")
            + ")")
        out(f"  {CYAN}[a]{RESET}  Attach .p12 by path (optional)")
        if items:
            out(f"  {CYAN}[s]{RESET}  Select active cert")
            out(f"  {CYAN}[d]{RESET}  Detach / remove")
        out(f"  {CYAN}[b]{RESET}  Back")
        raw = prompt("> ", script)
        if not raw or raw.lower() in ("b", "back", "q"):
            return
        if raw.lower() == "r":
            _refresh_certs(logged=logged)
            continue
        if raw.lower() == "a":
            picked = _prompt_cert_files(script)
            if not picked:
                continue
            p12, profile, password, name = picked
            try:
                if logged:
                    data = certs.attach_account_cert(
                        p12_path=p12,
                        profile_path=profile,
                        password=password,
                        display_name=name,
                    )
                    cert = data.get("certificate") or {}
                    out(f"{GREEN}Saved on account{RESET}  {cert.get('displayName') or name}")
                else:
                    entry = certs.add_session_cert(
                        p12_path=p12,
                        profile_path=profile,
                        password=password,
                        display_name=name,
                    )
                    out(f"{GREEN}Attached for this session{RESET}  {entry['displayName']}")
                    out(f"  {DIM}Guest — not saved to any account{RESET}")
            except (api.APIError, OSError, ValueError) as e:
                out(f"{RED}Attach failed: {e}{RESET}")
            continue
        if raw.lower() == "s" and items:
            idx = pick_index("Select> ", len(items), script)
            if idx is not None:
                certs.set_active(str(items[idx].get("id") or ""))
                out(f"{GREEN}Active{RESET}  {items[idx].get('displayName')}")
            continue
        if raw.lower() == "d" and items:
            idx = pick_index("Remove> ", len(items), script)
            if idx is None:
                continue
            cid = str(items[idx].get("id") or "")
            try:
                if logged:
                    certs.delete_account_cert(cid)
                    out(f"{DIM}Removed from account{RESET}")
                else:
                    certs.remove_session_cert(cid)
                    out(f"{DIM}Dropped from session{RESET}")
            except api.APIError as e:
                out(f"{RED}Remove failed: {e}{RESET}")
            continue
        out(f"{RED}Unknown option{RESET}")


def screen_home(script: list[str] | None) -> str | None:
    """Home menu. Returns decrypt / apple-id / update, or None to quit."""
    while True:
        saved = fairplay.saved_apple_id()
        apple_label = saved if saved else "add account"
        try:
            from . import storesession

            sap = storesession.describe_session()
        except Exception:
            sap = ""
        out(f"What would you like to do?  {DIM}boot v{__version__}{RESET}")
        out("[1] Decrypt")
        out(f"[2] Apple ID  {DIM}{apple_label}{RESET}")
        out(f"[3] Update   {DIM}→ latest (anisette: delvek.bot){RESET}")
        if sap:
            out(f"  {DIM}SAP session  {sap}{RESET}")
        else:
            out(
                f"  {DIM}No store-session.json — export from DELvEK app "
                f"(Account → Export for a-Shell Decrypt){RESET}"
            )
        out("[q] Quit")
        raw = prompt("> ", script)
        if raw.lower() in ("q", "quit"):
            return None
        if not raw:
            if script is not None and not script:
                return None
            try:
                tty = sys.stdin.isatty()
            except Exception:
                tty = False
            if script is None and not tty:
                out(f"{RED}No keyboard yet (install ran from a pipe).{RESET}")
                out(f"Type:  {WHITE}{BOLD}delvek{RESET}")
                return None
            out(f"{RED}Pick 1–3 or q{RESET}")
            continue
        if raw == "1":
            return "decrypt"
        if raw == "2":
            return "apple-id"
        if raw == "3":
            return "update"
        out(f"{RED}Pick 1–3 or q{RESET}")


def _grandslam_signin(
    script: list[str] | None,
    *,
    email: str,
    password: str,
) -> tuple[str, str, str] | None:
    """GrandSlam SRP → optional 2FA. Saves account.json + credentials.json."""
    out(f"{DIM}Signing in to Apple…{RESET}")
    try:
        session = storeauth.begin_login(email, password)
    except storeauth.AuthError as e:
        out(f"{RED}{e}{RESET}")
        return None
    code = ""
    if session.needs_2fa:
        out(f"{DIM}{session.message or 'Two-factor required'}{RESET}")
        try:
            storeauth.request_code(session)
        except storeauth.AuthError as e:
            out(f"{RED}{e}{RESET}")
            return None
        out(f"{DIM}Enter the 6-digit code Apple just sent.{RESET}")
        code = prompt("2FA code: ", script)
        if not code:
            out(f"{RED}No 2FA code{RESET}")
            return None
        try:
            storeauth.submit_code(session, code)
        except storeauth.AuthError as e:
            out(f"{RED}{e}{RESET}")
            return None
        out(f"{GREEN}Apple ID verified{RESET}")
    else:
        out(f"{GREEN}Signed in (no 2FA needed){RESET}")
    snap = storeauth.session_snapshot(session)
    try:
        fairplay.ensure_folder()
        acct_path = fairplay.save_account(
            apple_id=email,
            password=password,
            code=(code or "").strip(),
            session=snap,
        )
        cred_path = fairplay.save_credentials(apple_id=email, password=password)
    except fairplay.FairPlayError as e:
        out(f"{RED}Could not save Apple ID: {e}{RESET}")
        return None
    out(f"  Account      {DIM}{acct_path}{RESET}")
    out(f"  Credentials  {DIM}{cred_path}{RESET}")
    return email, password, (code or "").strip()


def screen_apple_id(script: list[str] | None) -> None:
    """Add/Replace or Remove the FairPlayedWork Apple ID account."""
    while True:
        saved = fairplay.saved_apple_id()
        try:
            from . import storesession

            sap = storesession.describe_session()
        except Exception:
            sap = ""
        out(
            f"{BOLD}Apple ID{RESET}  "
            f"{DIM}Documents/{fairplay.FOLDER_NAME}{RESET}"
        )
        if sap:
            out(f"  SAP     {WHITE}{sap}{RESET}")
        else:
            out(
                f"  {DIM}No store-session.json (preferred). "
                f"DELvEK app → Account → Export for a-Shell Decrypt "
                f"→ save into Documents/Delvek/{RESET}"
            )
        if saved:
            out(f"  Saved  {WHITE}{saved}{RESET}")
            out(f"  {CYAN}[1]{RESET}  Replace account")
            out(f"  {CYAN}[2]{RESET}  Remove account")
            out(f"  {CYAN}[3]{RESET}  Clear SAP store-session.json")
        else:
            out(f"  {DIM}No Apple ID saved yet{RESET}")
            out(f"  {CYAN}[1]{RESET}  Add account")
            out(f"  {CYAN}[3]{RESET}  Clear SAP store-session.json")
        out(f"  {CYAN}[b]{RESET}  Back")
        raw = prompt("> ", script)
        if raw.lower() in ("b", "back", "q", "quit"):
            return
        if not raw:
            if script is not None and not script:
                return
            out(f"{RED}Pick an option{RESET}")
            continue
        if raw == "1":
            out(
                f"  {DIM}Password goes only to Apple (GrandSlam SRP) and "
                f"Documents/{fairplay.FOLDER_NAME}/credentials.json (chmod 600).{RESET}"
            )
            email = prompt("Apple ID email: ", script).strip()
            if not email:
                out(f"{RED}No Apple ID{RESET}")
                continue
            password = prompt("Password: ", script)
            if not password:
                out(f"{RED}No password{RESET}")
                continue
            if _grandslam_signin(script, email=email, password=password):
                out(f"{GREEN}Apple ID saved{RESET}")
            continue
        if raw == "2" and saved:
            confirm = prompt(f"Remove {saved}? [y/N]: ", script)
            if confirm.lower() not in ("y", "yes"):
                out(f"{DIM}Cancelled{RESET}")
                continue
            try:
                fairplay.clear_account()
            except fairplay.FairPlayError as e:
                out(f"{RED}{e}{RESET}")
                continue
            out(f"{GREEN}Removed{RESET}  {DIM}account.json + credentials.json{RESET}")
            continue
        if raw == "3":
            try:
                from . import storesession

                if storesession.clear_session_files():
                    out(f"{GREEN}Cleared{RESET}  {DIM}store-session.json{RESET}")
                else:
                    out(f"{DIM}No store-session.json to clear{RESET}")
            except Exception as e:
                out(f"{RED}{e}{RESET}")
            continue
        out(f"{RED}Pick an option{RESET}")


def screen_auth(script: list[str] | None) -> bool:
    """Login / Guest switcher (Sources → [m]). Back returns to Sources."""
    while True:
        out(f"{BOLD}Welcome{RESET}")
        saved = config.get_as_code()
        if saved and config.get_mode() == "login":
            out(f"  {CYAN}[1]{RESET}  Login     {DIM}continue as {saved}{RESET}")
        else:
            out(f"  {CYAN}[1]{RESET}  Login     {DIM}DB Identity · decrypt + VPS{RESET}")
        out(f"  {CYAN}[2]{RESET}  Guest     {DIM}browse + HTTPS install only{RESET}")
        if saved:
            out(f"  {CYAN}[x]{RESET}  Sign out  {DIM}clear saved license{RESET}")
        out(f"  {CYAN}[b]{RESET}  Back")
        raw = prompt("> ", script)
        if raw.lower() in ("b", "back", "q", "quit"):
            return True
        if not raw:
            # Pipe/EOF (curl|sh) — don't treat as quit; tell them to relaunch.
            try:
                tty = sys.stdin.isatty()
            except Exception:
                tty = False
            if script is None and not tty:
                out(f"{RED}No keyboard yet (install ran from a pipe).{RESET}")
                out(f"Type:  {WHITE}{BOLD}delvek{RESET}")
                return False
            out(f"{RED}Pick 1 (Login) or 2 (Guest){RESET}")
            continue
        if raw == "1":
            if do_login(script):
                return True
            continue
        if raw == "2":
            do_guest()
            return True
        if raw.lower() in ("x", "signout", "logout") and saved:
            config.clear_as_code()
            out(f"{DIM}Signed out{RESET}")
            continue
        out(f"{RED}Pick 1 (Login) or 2 (Guest){RESET}")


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
        out(f"{BOLD}Sources{RESET}  {DIM}{session_label()}{RESET}")
        sources = list_sources()
        for i, s in enumerate(sources, 1):
            lock = " 🔒" if s.get("locked") else ""
            out(f"  {CYAN}[{i}]{RESET}  {s['name']}{lock}")
            out(f"       {DIM}{s['url']}{RESET}")
        out(f"  {CYAN}[a]{RESET}  Add repo.json URL")
        out(f"  {CYAN}[u]{RESET}  Update      {DIM}delvek-boot self-update{RESET}")
        out(f"  {CYAN}[t]{RESET}  Certificates  {DIM}{'account' if config.is_logged_in() else 'session-only'}{RESET}")
        out(f"  {CYAN}[m]{RESET}  Login / Guest")
        out(f"  {CYAN}[q]{RESET}  Quit")
        raw = prompt("> ", script)
        if not raw or raw.lower() in ("q", "quit"):
            return None
        if raw.lower() == "a":
            url = prompt("repo.json URL: ", script)
            if url:
                config.add_source(url)
            continue
        if raw.lower() in ("u", "update"):
            do_self_update(script)
            continue
        if raw.lower() in ("t", "cert", "certs"):
            screen_certs(script)
            continue
        if raw.lower() in ("m", "c"):
            screen_auth(script)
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
    # Guest may only take the HTTPS feed path (no VPS stage).
    if not ota.is_https(app.download_url) and not require_login(
        script, why="Non-HTTPS / VPS stage install"
    ):
        return
    if config.is_logged_in() and not config.get_as_code():
        if not do_login(script):
            return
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


def _exact_store_hit(items: list[dict], query: str) -> dict | None:
    """Unique or exact name/bundle/URL hit — skip the app picker when set."""
    if not items:
        return None
    if len(items) == 1:
        return items[0]
    ql = (query or "").strip().lower()
    if not ql:
        return None
    exact = [
        item
        for item in items
        if str(item.get("trackName") or "").strip().lower() == ql
        or str(item.get("bundleId") or "").strip().lower() == ql
    ]
    if len(exact) == 1:
        return exact[0]
    return None


def _pick_store_target(script: list[str] | None) -> tuple[dict, dict, str, str] | None:
    """App Store URL or app name → search → versions → (hit, version_row, adam, evid)."""
    q = prompt("App Store URL or app name: ", script)
    if not q:
        out(f"{RED}No query{RESET}")
        return None
    out("Searching App Store catalog…")
    try:
        found = api.store_search(q)
    except api.APIError as e:
        out(f"{RED}Search failed: {e}{RESET}")
        return None
    items = list(found.get("items") or [])
    if not items:
        out(f"{RED}No App Store hits{RESET}")
        return None
    shown = items[:12]
    out(f"Apps  {DIM}{len(shown)} result{'s' if len(shown) != 1 else ''}{RESET}")
    for i, item in enumerate(shown, 1):
        name = str(item.get("trackName") or "").strip() or "?"
        adam = item.get("trackId") or "?"
        ver = str(item.get("version") or "").strip()
        ver_bit = f"v{ver.lstrip('v')}" if ver else "v?"
        # Compact single row: name · id · version (no bundle / seller).
        out(
            f"  {CYAN}[{i}]{RESET}  {name}  "
            f"{DIM}id {adam} · {ver_bit}{RESET}"
        )
    hit = _exact_store_hit(shown, q)
    if hit is not None:
        out(f"{DIM}Matched → {hit.get('trackName')}{RESET}")
    else:
        idx = pick_index("Pick app> ", len(shown), script)
        if idx is None:
            return None
        hit = shown[idx]
    adam = str(hit.get("trackId") or "")
    out("Loading versions…")
    try:
        vers = api.store_versions(adam)
    except api.APIError as e:
        out(f"{RED}Versions failed: {e}{RESET}")
        return None
    versions = vers.get("versions") or []
    if not versions:
        out(f"{RED}No version history{RESET}")
        return None
    for i, v in enumerate(versions[:20], 1):
        evid = v.get("versionId") or v.get("evid") or v.get("externalId") or v.get("id") or "?"
        label = v.get("versionString") or v.get("version") or "?"
        out(f"  {CYAN}[{i}]{RESET}  {label}  {DIM}evid {evid}{RESET}")
    vidx = pick_index("Pick version> ", min(20, len(versions)), script)
    if vidx is None:
        return None
    chosen = versions[vidx]
    evid = str(
        chosen.get("versionId")
        or chosen.get("evid")
        or chosen.get("externalId")
        or chosen.get("id")
        or ""
    )
    return hit, chosen, adam, evid


def _prompt_apple_account(script: list[str] | None) -> tuple[str, str, str] | None:
    """Apple ID → password → GrandSlam; reuse FairPlayedWork credentials when present."""
    out(
        f"{BOLD}Apple ID{RESET}  "
        f"{DIM}Documents/{fairplay.FOLDER_NAME} · iOS {fairplay.MIN_IOS}+{RESET}"
    )
    out(
        f"  {DIM}FairPlay is its own on-device folder — not this script, "
        f"not the DELvEK app.{RESET}"
    )
    creds = fairplay.load_credentials() or {}
    saved_email = str(creds.get("appleId") or creds.get("email") or "").strip()
    saved_password = str(creds.get("password") or "")
    if saved_email and saved_password:
        out(f"Using saved Apple ID  {DIM}{saved_email}{RESET}")
        raw = prompt("Use saved credentials? [Y/n]: ", script)
        if raw.lower() not in ("n", "no"):
            # Store download needs the password only. Do not re-run GrandSlam
            # or reuse its one-shot OTP — stuffing that into Store login yields
            # HTTP 500 and a fake auth/buy loop.
            out(
                f"  {DIM}Saved under Documents/{fairplay.FOLDER_NAME} "
                f"(change via home → Apple ID){RESET}"
            )
            return saved_email, saved_password, ""
        out(f"{DIM}Enter a different Apple ID…{RESET}")
    else:
        remembered = fairplay.saved_apple_id()
        if remembered:
            out(f"Saved Apple ID  {DIM}{remembered}{RESET}  {DIM}(no password on disk){RESET}")
        out(
            f"  {DIM}Password goes to Apple (GrandSlam SRP) and "
            f"credentials.json (chmod 600). "
            f"2FA is requested after sign-in when Apple asks for it.{RESET}"
        )

    remembered = fairplay.saved_apple_id()
    if remembered and not (saved_email and saved_password):
        raw = prompt("Apple ID email (Enter keeps saved): ", script)
        email = (raw or remembered).strip()
    else:
        email = prompt("Apple ID email: ", script).strip()
    if not email:
        out(f"{RED}No Apple ID{RESET}")
        return None
    password = prompt("Password: ", script)
    if not password:
        out(f"{RED}No password{RESET}")
        return None
    return _grandslam_signin(script, email=email, password=password)


def _decrypt_on_device(
    script: list[str] | None,
    *,
    ios_major: int,
) -> None:
    """Queue FairPlay inbox job, then run FairPlayedWork/deps/fp-run (no DELvEK)."""
    picked = _pick_store_target(script)
    if not picked:
        return
    hit, chosen, adam, evid = picked
    vstr = str(chosen.get("versionString") or chosen.get("version") or "")
    acct = _prompt_apple_account(script)
    if not acct:
        return
    email, password, _gs_code = acct
    # GrandSlam OTP is not valid for iTunes Store login. Start password-only;
    # prompt for a Store code only if Apple returns the Configurator challenge.
    code = ""
    try:
        fairplay.ensure_folder()
        job = fairplay.build_job(
            apple_id=email,
            password=password,
            code=code,
            adam_id=adam,
            version_id=evid,
            version_string=vstr,
            bundle_id=str(hit.get("bundleId") or ""),
            track_name=str(hit.get("trackName") or ""),
        )
        path = fairplay.queue(job)
    except fairplay.FairPlayError as e:
        out(f"{RED}{e}{RESET}")
        return
    inject = (job.get("inject") or [{}])[0] if isinstance(job.get("inject"), list) else {}
    inject_path = str(
        inject.get("localPath")
        or inject.get("path")
        or f"Documents/{fairplay.FOLDER_NAME}/deps/{fairplay.IAP_DYLIB}"
    )
    out(
        f"{GREEN}Queued in FairPlay folder{RESET}  "
        f"{DIM}iOS {ios_major} · Documents/{fairplay.FOLDER_NAME}{RESET}"
    )
    out(f"  Inbox   {DIM}{path}{RESET}")
    out(f"  Work    {DIM}Documents/{fairplay.FOLDER_NAME}/work{RESET}")
    out(f"  Out     {DIM}Documents/{fairplay.FOLDER_NAME}/out{RESET}")
    out(f"  Inject  {DIM}{inject_path}{RESET}")
    out(
        f"  {DIM}Running FairPlayedWork/deps/fp-run "
        f"(boot v{__version__}; Store + FairPlayedCore; not DELvEK)…{RESET}"
    )
    def _otp_prompt() -> str:
        out(
            f"{YELLOW}Apple needs a Store 2FA code "
            f"(trusted-device / SMS — not the GrandSlam setup code).{RESET}"
        )
        return prompt("Store 2FA code: ", script).strip()

    def _run(current: dict) -> Path:
        return fprun.process_job(
            current,
            progress=lambda m: out(f"  {DIM}{m}{RESET}"),
            # Prompt inside the same Store login so cookies/host survive.
            otp_prompt=_otp_prompt,
        )

    try:
        out_ipa = _run(job)
    except (storefetch.StoreFetchError, fprun.FPRunError) as e:
        out(f"{RED}FairPlay folder run failed: {e}{RESET}")
        return
    out(f"{GREEN}Decrypted IPA{RESET}  {DIM}{out_ipa}{RESET}")


def _run_remote_decrypt(
    script: list[str] | None,
    *,
    hit: dict,
    chosen: dict,
    adam: str,
    evid: str,
) -> None:
    """Queue decrypt.team for an already-picked adam/evid (pre-iOS-27 fallback only)."""
    if not require_login(script, why="Remote decrypt"):
        return
    code = config.get_as_code()
    if not code:
        out(f"{RED}Remote decrypt needs a DB Identity{RESET}")
        return
    vstr = str(chosen.get("versionString") or chosen.get("version") or "")
    out("Queuing decrypt.team (remote phone worker)…")
    try:
        queued = api.web_decrypt(
            adam_id=adam,
            version_id=evid,
            track_name=str(hit.get("trackName") or ""),
            version_string=vstr,
            bundle_id=str(hit.get("bundleId") or ""),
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
    dest = config.out_dir() / f"{hit.get('bundleId') or adam}-{vstr or 'decrypted'}.ipa"
    out(f"Downloading artifact → {dest.name}")
    try:
        api.download_decrypt_artifact(job_id, dest)
    except Exception as e:
        out(f"{RED}Download failed: {e}{RESET}")
        return
    out(f"{GREEN}IPA ready{RESET}  {dest}")


def _decrypt_remote(script: list[str] | None) -> None:
    """Pre-iOS-27 fallback: pick Store hit then queue decrypt.team."""
    if not require_login(script, why="Remote decrypt"):
        return
    if not config.get_as_code():
        out(f"{RED}Remote decrypt needs a DB Identity{RESET}")
        return
    picked = _pick_store_target(script)
    if not picked:
        return
    hit, chosen, adam, evid = picked
    _run_remote_decrypt(
        script,
        hit=hit,
        chosen=chosen,
        adam=adam,
        evid=evid,
    )


def do_decrypt(script: list[str] | None) -> None:
    """Decrypt: FairPlay folder on iOS 27+ (no decrypt.team); else remote fallback."""
    if not require_login(script, why="Decrypt"):
        return

    maj = device.ios_major()
    if maj is None:
        raw = prompt(
            f"On-device FairPlay needs iOS {fairplay.MIN_IOS}+. Is this device on "
            f"iOS {fairplay.MIN_IOS}+? [y/N]: ",
            script,
        )
        if raw.lower() in ("y", "yes"):
            maj = fairplay.MIN_IOS
        else:
            maj = 0

    if maj >= fairplay.MIN_IOS:
        out(
            f"{GREEN}On-device FairPlay folder{RESET}  "
            f"{DIM}iOS {maj} · Documents/{fairplay.FOLDER_NAME} · Apple ID + 2FA{RESET}"
        )
        fairplay.write_dependency_marker()
        _decrypt_on_device(script, ios_major=maj)
        return

    out(
        f"{DIM}On-device FairPlay is iOS {fairplay.MIN_IOS}+ only"
        + (f" (this device: iOS {maj})" if maj else "")
        + f". Falling back to decrypt.team remote.{RESET}"
    )
    _decrypt_remote(script)


def _reexec_delvek() -> None:
    """Replace this process with Documents/bin/delvek so the new zip loads.

    Update rewrites the zip on disk, but already-imported ``delvek_boot.*``
    modules stay in memory — Decrypt would keep using SideStore anisette etc.
    """
    import os

    launcher = update.command_paths()[0]
    out(f"{CYAN}Reloading{RESET}  {DIM}{launcher.name} (boot must leave memory)…{RESET}")
    try:
        sys.stdout.flush()
        sys.stderr.flush()
    except Exception:
        pass
    if launcher.is_file():
        try:
            os.execv(sys.executable, [sys.executable, str(launcher), *sys.argv[1:]])
        except OSError as e:
            out(f"{RED}Reload failed: {e}{RESET}")
    out(f"Type:  {WHITE}{BOLD}delvek{RESET}")
    raise SystemExit(0)


def do_self_update(
    script: list[str] | None,
    *,
    force: bool = False,
    confirm: bool = True,
    reexec: bool = True,
) -> bool:
    """Check latest.json mirrors and replace the installed zip when newer."""
    out(f"{BOLD}Update{RESET}  {DIM}installed v{__version__}{RESET}")
    out("Checking latest.json…")
    try:
        latest = update.fetch_latest()
    except Exception as e:
        out(f"{RED}Update check failed: {e}{RESET}")
        return False
    remote = str(latest.get("version") or "?")
    source = str(latest.get("_source") or "")
    out(f"  Latest   {WHITE}{remote}{RESET}")
    if source:
        out(f"  Mirror   {DIM}{source}{RESET}")
    if not force and not update.needs_update(latest):
        out(f"{GREEN}Already up to date{RESET}  {DIM}(live process = v{__version__}){RESET}")
        return True
    if confirm and not force:
        raw = prompt(f"Install {remote}? [Y/n]: ", script)
        if raw.lower() in ("n", "no"):
            out(f"{DIM}Cancelled{RESET}")
            return False
    out("Downloading…")
    try:
        ver = update.self_update(
            force=True,
            progress=lambda m: out(f"  {DIM}{m}{RESET}"),
        )
    except Exception as e:
        out(f"{RED}Update failed: {e}{RESET}")
        return False
    out(f"{GREEN}Updated to {ver}{RESET}")
    if reexec:
        _reexec_delvek()
    out(f"  {DIM}Restart with:  delvek{RESET}")
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="delvek", description="DELvEK Decrypt client")
    parser.add_argument("--version", action="store_true")
    parser.add_argument("--script", help="Comma-separated non-interactive choices")
    parser.add_argument("--set-code", metavar="DB-…", help="Write DB Identity to config.json and exit")
    parser.add_argument("--guest", action="store_true", help="Start in Guest mode")
    parser.add_argument("--login", action="store_true", help="Start in Login mode (prompt if code unset)")
    parser.add_argument(
        "--update",
        action="store_true",
        help="Fetch latest.json and install a newer delvek-boot (SHA-checked)",
    )
    parser.add_argument(
        "--force-update",
        action="store_true",
        help="Reinstall the published zip even when the version matches",
    )
    args = parser.parse_args(argv)

    if args.version:
        out(__version__)
        return 0
    if args.set_code:
        if not DB_CODE_RE.match(args.set_code.strip().upper()):
            out(f"{RED}Code shape looks wrong (expected DB-XXXXXX-XX, e.g. DB-EGXLBK-00){RESET}")
            return 2
        config.set_as_code(args.set_code.strip().upper())
        out(f"Saved DB Identity to {config.config_path()}")
        return 0
    if args.update or args.force_update:
        ok = do_self_update(None, force=bool(args.force_update), confirm=False)
        return 0 if ok else 1

    script = [p for p in (args.script or "").split(",") if p] or None
    if script is None:
        ensure_tty()
    banner()

    if args.guest:
        do_guest()
    elif args.login:
        if not config.get_as_code() and not do_login(script):
            return 1
        config.set_mode("login")

    out(f"  Session  {DIM}{session_label()}{RESET}")
    out()

    while True:
        action = screen_home(script)
        if action is None:
            return 0
        if action == "update":
            do_self_update(script)
            continue
        if action == "apple-id":
            screen_apple_id(script)
            if script is not None and not script:
                return 0
            continue
        if action == "decrypt":
            do_decrypt(script)
            if script is not None and not script:
                return 0
            continue
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
