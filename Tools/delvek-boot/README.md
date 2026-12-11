# delvek-boot

Real **a-Shell** Browse client for DELvEK feeds — live `repo.json`, Safari OTA install, and decrypt.team jobs.

## Install (a-Shell)

```sh
curl -fsSL https://raw.githubusercontent.com/unflavoredapp/Source/cursor/delvek-boot-real-1017/Tools/delvek-boot/install.sh | sh
```

That line is an **advanced installer**: it downloads a pinned zip, SHA-256 checks it, then Python **imports the package from the zip** and places it under a branded home:

```
Documents/Delvek/
  app/delvek-boot-<sha>.zip   ← importable package (deps stay inside)
  app/current
  config.json
  cache/
  out/
Documents/bin/delvek          ← launcher (also: delvek-boot)
```

No extract-to-site-packages fight with a-Shell — same zip-import pattern as siboot X, under **Delvek** for Files-app / branding compatibility.

| Knob | Effect |
|---|---|
| `DELVEK_BOOT_NO_START=1` | Install only, don’t launch |
| `DELVEK_BOOT_BRANCH=…` | Pull from another git branch |
| `DELVEK_BOOT_BASE=…` | Override download mirrors |
| `DELVEK_HOME=…` | Override Documents/Delvek |

## Flow

```
sources  →  repo apps  →  app metadata  →  choose
                                              ├─ Install (HTTPS genPlist / VPS stage → itms-services)
                                              ├─ Decrypt (store search → versions → web/decrypt poll → download)
                                              └─ Decrypt + stage OTA
```

1. **Sources** — locked `https://delvek.net/repo.json` plus extras in `Documents/Delvek/config.json`
2. **Apps** — dialect parse matching `RepoModels.swift`
3. **Install** — HTTPS IPA → `api.palera.in/genPlist` + `itms-services`; else `PUT /v1/boot/stage` on your VPS
4. **Decrypt** — `decrypt.team` search → versions → `/v1/web/decrypt` poll → download; optional VPS stage

**AS License:** `Documents/Delvek/config.json` (`as_code`), or `delvek --set-code AS-…`.

## Dev

```bash
python3 Tools/delvek-boot/boot.py
python3 Tools/delvek-boot/build_zip.py   # refreshes bin/delvek-boot.zip + stamps SHA into install.sh
```

## Status

- [x] Zip-import install into Documents/Delvek
- [x] Live `repo.json` fetch / dialect parse
- [x] HTTPS feed IPA → palera genPlist → itms-services
- [x] Non-HTTPS / local IPA → VPS `/v1/boot/stage` + manifest
- [x] decrypt.team store search / versions / web decrypt poll / download
- [ ] WireGuard + InstallationProxy native install (stays in-app)
- [ ] Lane 2 uN signer inside a-Shell
