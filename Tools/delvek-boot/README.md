# delvek-boot

Real **a-Shell** Browse client for DELvEK feeds — live `repo.json`, Safari OTA install, and decrypt.team jobs.

## Flow

```
sources  →  repo apps  →  app metadata  →  choose
                                              ├─ Install (HTTPS genPlist / VPS stage → itms-services)
                                              ├─ Decrypt (store search → versions → web/decrypt poll → download)
                                              └─ Decrypt + stage OTA
```

1. **Sources** — locked `https://delvek.net/repo.json` plus extras in `Documents/delvek-boot/config.json`
2. **Apps** — dialect parse matching `RepoModels.swift` (`apps` / AltStore `versions[0]` / …)
3. **Install** — if `downloadURL` is HTTPS → `api.palera.in/genPlist` + `itms-services`; else download IPA and `PUT /v1/boot/stage` on airshare.lol
4. **Decrypt** — `decrypt.team` `/v1/store/search` → `/v1/store/versions` → `/v1/web/decrypt` poll → download; optional VPS stage

**AS License** lives in `Documents/delvek-boot/config.json` (`as_code`), also `delvek-boot --set-code AS-…`.

## Install (a-Shell)

```sh
curl -fsSL https://raw.githubusercontent.com/unflavoredapp/Source/cursor/delvek-boot-real-1017/Tools/delvek-boot/install.sh | sh
```

| Knob | Effect |
|---|---|
| `DELVEK_BOOT_NO_START=1` | Install only, don’t launch |
| `DELVEK_BOOT_BRANCH=…` | Pull from another git branch |
| `DELVEK_BOOT_BASE=…` | Override download mirrors |

## Dev

```bash
python3 Tools/delvek-boot/boot.py
python3 Tools/delvek-boot/build_zip.py   # refreshes bin/delvek-boot.zip + prints SHA256
```

Bump `SHA256=` in `install.sh` whenever the zip hash changes.

## Status

- [x] Live `repo.json` fetch / dialect parse
- [x] HTTPS feed IPA → palera genPlist → itms-services
- [x] Non-HTTPS / local IPA → VPS `/v1/boot/stage` + manifest
- [x] decrypt.team store search / versions / web decrypt poll / download
- [ ] WireGuard + InstallationProxy native install (stays in-app)
- [ ] Lane 2 uN signer inside a-Shell
