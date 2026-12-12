# delvek-boot

Real **a-Shell** Browse client for DELvEK feeds — live `repo.json`, Safari OTA install, and decrypt.team jobs.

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

Or from Sources → **[u] Update**. Force a reinstall of the published build: `delvek --force-update`.

## Login / Guest

On launch:

| Option | Access |
|---|---|
| **1 · Login** | DB Identity e.g. `DB-EGXLBK-00` (delvek.bot) · Browse · HTTPS OTA · VPS · decrypt |
| **2 · Guest** | Browse · HTTPS feed OTA only · decrypt / VPS ask you to Login |

`delvek --guest` / `delvek --login` skip the welcome screen. Switch anytime from Sources → **Login / Guest**.

### Certificates

From Sources → **Certificates** (`t`):

| Mode | Behavior |
|---|---|
| **Login** | Lists certs already on the AS account; **Attach** uploads `.p12` (+ provision) to `PUT /v1/certificates` and **persists** on the account |
| **Guest** | Attach for **this session only** — never written to disk or the VPS |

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
sources  →  repo apps  →  app metadata  →  choose
                                              ├─ Install (HTTPS genPlist / VPS stage → itms-services)
                                              ├─ Decrypt on-device (iOS 27+) → Documents/FairPlayedWork
                                              │     Apple ID → GrandSlam SRP → request 2FA if needed
                                              │     → save session (adsid/GsIdmsToken) → inbox job
                                              │     → storefetch (native/fast) + build deps/fp-run
                                              │     → unpack / mremap decrypt / pack → out/*.ipa
                                              │     (no decrypt.team / no DELvEK app)
                                              └─ Decrypt remote (pre-iOS 27) → decrypt.team worker
```

**FairPlay folder:** `Documents/FairPlayedWork/` — same role as the in-app work dir. Standalone on-device dependency (not the DELvEK app). `account.json` keeps the Apple ID plus GrandSlam session tokens (`adsid` / `GsIdmsToken`) like a mini keychain — password is never stored there. On iOS 27+, after the inbox queue, delvek runs **`deps/fp-run`** from that folder (`runsInShell`): Store login/download via anisette, then FairPlayedCore unpack/decrypt/pack into `out/`. Pre-iOS 27 falls back to decrypt.team.

**Certificates drop folder:** `Documents/Delvek/certificates/` — drop a `.zip` (or `.p12` + `.mobileprovision`/`.mp` + `password.txt`), then Certificates → **[r] Refresh**. Login saves to the DB Identity account; Guest attaches for the session only.

**DB Identity:** `Documents/Delvek/config.json` (`as_code` key), or `delvek --set-code DB-EGXLBK-00`.

## Dev

```bash
python3 Tools/delvek-boot/boot.py
python3 Tools/delvek-boot/build_zip.py   # zip + stamp SHA + publish site/boot + public/boot
```
