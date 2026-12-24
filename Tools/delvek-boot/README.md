# delvek-boot

Real **a-Shell** Decrypt client for DELvEK — App Store URL/name search, on-device FairPlay (iOS 27+), and decrypt.team fallback.

## Install (a-Shell)

Hosted on **DELvEK.bot** (mirrors: delvek.net, airshare.lol):

```sh
curl -fsSL https://delvek.bot/boot/install.sh | sh
```

Fallback if the site is catching up: `https://airshare.lol/boot/install.sh`

That line SHA-checks the zip, Python **imports** the package from it, and places it under Documents/Delvek.

`curl | sh` is a **one-time bootstrap**. After that, update in place:

```sh
delvek --update
```

Or from the home menu → **[3] Update**. Force a reinstall of the published build: `delvek --force-update`.

## Home

| Option | Access |
|---|---|
| **1 · Decrypt** | DB Identity · App Store URL or name → versions → FairPlay / decrypt.team |
| **2 · Apple ID** | Add/Replace / Remove · GrandSlam · `FairPlayedWork/credentials.json` |
| **3 · Update** | Self-update delvek-boot from latest.json |
| **q · Quit** | Exit |

`delvek --guest` / `delvek --login` set the session mode before the home menu. Decrypt always asks you to Login when needed. Saved Apple ID credentials are reused for FairPlay when present.

### Certificates

From a Login session, certificates attach to the DB Identity account via the API when decrypt staging needs them. Guest mode keeps certs session-only.

Install lands under:

```
Documents/Delvek/
  app/delvek-boot-<sha>.zip   ← importable package (deps stay inside)
  app/current
  config.json
  cache/
  out/
Documents/bin/delvek          ← launcher (also: delvek-boot)
```

| Knob | Effect |
|---|---|
| `DELVEK_BOOT_NO_START=1` | Install only, don’t launch |
| `DELVEK_BOOT_ZIPS=…` | Override zip mirror list |
| `DELVEK_HOME=…` | Override Documents/Delvek |

## Site hosting

| URL | Role |
|---|---|
| `https://delvek.bot/boot/` | Primary VPS host (Apache → unl-license-api) |
| `https://delvek.net/boot/` | Hostinger mirror — upload `Tools/delvek-boot/site/boot/*` |
| `https://airshare.lol/boot/` | Same VPS API on the AirShare vhost |
| GitHub / jsDelivr | Last-resort mirrors of `bin/delvek-boot.zip` |

After `python3 Tools/delvek-boot/build_zip.py`:

1. **VPS** — deploy `unl-license-api`, apply `apache-delvek.bot.conf.example`, `pm2 restart unl-license-api`
2. **DELvEK.net** — upload `Tools/delvek-boot/site/boot/` into Hostinger `public_html/boot/`

## Flow

```
home  →  Apple ID (optional)
            └─ Add/Replace → GrandSlam → account.json + credentials.json (chmod 600)
            └─ Remove → clear account.json + credentials.json

home  →  Decrypt
            ├─ App Store URL or app name → search → pick app (exact match skips)
            ├─ pick version
            ├─ On-device FairPlay (iOS 27+) → Documents/FairPlayedWork
            │     reuse credentials.json if present (else prompt)
            │     → GrandSlam SRP → request 2FA if needed
            │     → save session (adsid/GsIdmsToken) → inbox job
            │     → storefetch (native/fast) + build deps/fp-run
            │     → unpack / mremap decrypt / pack → out/*.ipa
            │     (no decrypt.team / no DELvEK app)
            └─ Decrypt remote (pre-iOS 27) → decrypt.team worker
```

**FairPlay folder:** `Documents/FairPlayedWork/` — same role as the in-app work dir. Standalone on-device dependency (not the DELvEK app). `account.json` keeps the Apple ID plus GrandSlam session tokens (`adsid` / `GsIdmsToken`). `credentials.json` stores email + password (chmod 600) from the home **Apple ID** screen and is reused by Decrypt. On iOS 27+, after the inbox queue, delvek runs **`deps/fp-run`** from that folder (`runsInShell`): Store login/download via anisette, then FairPlayedCore unpack/decrypt/pack into `out/`. Pre-iOS 27 falls back to decrypt.team.

**Certificates drop folder:** `Documents/Delvek/certificates/` — drop a `.zip` (or `.p12` + `.mobileprovision`/`.mp` + `password.txt`), then use Certificates refresh when attaching.

**DB Identity:** `Documents/Delvek/config.json` (`as_code` key), or `delvek --set-code DB-EGXLBK-00`.

## Telegram

Paste an App Store URL — **no per-user `/login`**. The bot uses **operator Apple IDs** you add for each storefront (`/addaccount <CC> email`). Country comes from the URL (`/gb/app/…`); download uses the matching pool account (falls back across storefronts).

Apple now rejects **unsigned** Configurator Store login with an empty HTTP 403. On a VPS the bot uses **[majd/ipatool](https://github.com/majd/ipatool)** (SAP-signed `X-Apple-ActionSignature`) for operator login + download.

```bash
# One-time: install ipatool next to the bot data dir
bash Tools/delvek-boot/scripts/install_ipatool.sh

export STORE_BOT_TOKEN=123:abc
export STORE_BOT_DIR=~/.delvek-store-bot
export STORE_BOT_IPATOOL=~/.delvek-store-bot/bin/ipatool
# optional: STORE_BOT_PUBLIC_BASE=https://delvek.bot/store-ipa
# optional: STORE_BOT_KEYCHAIN_PASS=…   # unlocks ipatool's file keychain (not Apple ID)
# optional: sticky egress proxies (avoids locking every Apple ID on one VPS IP)
# export STORE_BOT_PROXIES='socks5://user:pass@host1:1080,socks5://user:pass@host2:1080'
# or: cp Tools/delvek-boot/proxies.txt.example $STORE_BOT_DIR/proxies.txt

python3 Tools/delvek-boot/telegram_store_bot.py
```

The Discord bot uses the same commands and welcome text:

```bash
export DISCORD_BOT_TOKEN=…
export STORE_BOT_DIR=~/.delvek-store-bot
python3 Tools/delvek-boot/discord_store_bot.py
```

`/start` shows the welcome. `/watch`, `/tv`, `/vision`, `/ipad`, `/tf`, and `/quota` match the Telegram bot. Keep the Discord token in the environment, not in the repo.

**Egress proxies:** each pool Apple ID can bind a sticky `socks5://` / `http://` proxy so Store traffic is not all from the VPS IP. New accounts auto-pick the least-used proxy from `STORE_BOT_PROXIES` or `$STORE_BOT_DIR/proxies.txt`. Operator: `/proxies`, `/proxies assign`, `/setproxy email socks5://…`. On Apple lock, the bot can rotate that account to another proxy (`STORE_BOT_PROXY_ROTATE_ON_LOCK=1`, default on). Prefer residential/mobile exits.

**Login safety lock:** `/addaccount` is rate-limited so a burst cannot lock the whole pool again. Defaults: require a proxy pool (`STORE_BOT_REQUIRE_PROXY=1`), min **20m** between logins, max **2/hour** and **4/day**. See `/safetylock`. Override only via env (`STORE_BOT_LOGIN_SAFETY=0`, `STORE_BOT_REQUIRE_PROXY=0`, etc.).

**Open / unrestricted copy:** set `STORE_BOT_OPEN=1` to drop VIP upsell buttons. Each chat still gets 15 decrypts and 4 GB every 24 hours unless `STORE_BOT_DECRYPT_LIMIT=0`. Admin chats stay uncapped. The bot owner’s Telegram Premium lets the bot send custom emoji, button icons, and a Hot Cherry premium sticker on `/start`.

**Phone worker:** operator `/worker` shows the FairPlay phone for `STORE_BOT_AS_CODE`. Optional `STORE_BOT_JB_AS_CODE` adds a second JB line when you bring a jailbreak worker back. Arm **Website Decrypt Worker** in Delvek; `appstorectl-grab.sh` does not heartbeat.

First successful operator login may download ~50 MB of SAP assets under `$STORE_BOT_DIR/ipatool-home/.cache/ipatool`. Pool Apple IDs live in `$STORE_BOT_DIR/accounts/`; ipatool keychains under `$STORE_BOT_DIR/ipatool-state/account-<slug>/`.

`STORE_BOT_STORE_BACKEND=legacy` forces the old unsigned `storefetch` path (usually 403 on current Apple). Operator slash commands (`/accounts`, `/addaccount`, …) are limited to Telegram user id `8488643900` by default; set `STORE_BOT_ADMIN_CHATS=123,456` to add more admin chats. `/start` stays clean for everyone unless an admin runs `/welcomehelp on`; use `/help` anytime for the operator command list.

### Telegram Premium channel card (large IPAs)

Bot API still caps direct uploads at ~50 MB. Flow:

1. **Your Premium account** uploads the IPA into a private staging channel  
2. **Your store bot** (e.g. @XIPAgent or @FairDumpBot, admin on that channel) `copyMessage`s it to the user  
3. Caption + inline buttons match the FastDecrypt-style card  
4. Same **adam + version** is reused from the channel (unlimited Premium storage) — no re-download/re-upload  

```bash
pip3 install -r Tools/delvek-boot/requirements-store-bot.txt
# https://my.telegram.org → API development tools
export STORE_BOT_TG_API_ID=…
export STORE_BOT_TG_API_HASH=…
export STORE_BOT_TG_CHANNEL=-100xxxxxxxxxx   # or @privatechannel
export STORE_BOT_BRAND=XIPAgent              # or FairDumpBot — filename …-[Brand].ipa
export STORE_BOT_PATCH_HELP_URL=https://…
export STORE_BOT_VIP_URL=https://…
python3 Tools/delvek-boot/scripts/tg_premium_login.py   # phone + code once
# Add the bot as admin on the channel, then restart store-bot
```

### On-device FairPlay decrypt (preferred)

No jailbreak. **VPS owns the IPA and Telegram upload**; the phone only FairPlay-decrypts:

1. Paste App Store URL → VPS picks a pool Apple ID for that storefront → `ipatool` download  
2. Bot stages it for the job (`*.encrypted.ipa`) and queues `/v1/web/decrypt`  
3. Armed phone pulls that IPA and FairPlay-decrypts (no Store fetch, **no phone-initiated upload**)  
4. Phone waits on `ready_for_pull` until VPS calls `request-pull`  
5. VPS pulls the decrypted IPA into artifacts and uploads it in Telegram  

```bash
export STORE_BOT_AS_CODE=DB-XXXXXX-XX          # Delvek Settings → license
export STORE_BOT_DECRYPT_API=https://delvek.bot
export STORE_BOT_DECRYPT=auto                  # auto | phone | appstorectl | ipadecrypt | off
export STORE_BOT_ARTIFACTS_DIR=/opt/unl-license-api/data/artifacts
# optional extras (8488643900 is always an admin): STORE_BOT_ADMIN_CHATS=123,456
```

Operator once: `/addaccount us you@icloud.com`. Arm **Website Decrypt Worker**, then paste App Store URLs (no chat `/login`).

`auto` prefers this VPS→phone→VPS path when `STORE_BOT_AS_CODE` is set; falls back to encrypted-only (and optional offline mint) if the queue fails.

### Jailbreak AppStoreCTL (no VPS pool login)

For a **jailbroken** phone with [appstorectl](https://github.com/appknox/appstorectl) installed, the bot can skip `ipatool` entirely and ask the device App Store account to install + export. Same VPS Library pull as FairPlay — fewer pool Apple ID locks.

```bash
export STORE_BOT_DECRYPT=appstorectl
# Phone: Install settings → Prefer AppStoreCTL, arm Website Decrypt Worker
```

On-device SSH / NewTerm helper (writes under `/var/jb/tmp/appstorectl-exports/`):

```bash
bash Tools/delvek-boot/scripts/appstorectl-grab.sh com.example.app --adam 123456789
# or: --export-only when the app is already installed
```

Free apps only. Paid titles still need the FairPlay / `ipatool` path (`STORE_BOT_DECRYPT=phone`).

### Offline FairPlay decrypt (optional)

VPS-local decrypt via **[londek/ipadecrypt](https://github.com/londek/ipadecrypt)** after a **one-time** JB credential mint (only if you want offline without a phone worker):

```bash
bash Tools/delvek-boot/scripts/install_ipadecrypt.sh
export STORE_BOT_IPADECRYPT=~/.delvek-store-bot/bin/ipadecrypt
$STORE_BOT_IPADECRYPT bootstrap --root-dir "${STORE_BOT_DIR:-$HOME/.delvek-store-bot}/ipadecrypt"
```

## Dev

```bash
python3 Tools/delvek-boot/boot.py
python3 Tools/delvek-boot/build_zip.py   # zip + stamp SHA + publish site/boot + public/boot
```
