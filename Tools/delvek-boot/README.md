# delvek-boot

iOS 27 bootstrapper that runs **inside a-Shell** and uses **DELvEK’s Browse stack** — not a one-shot “install DELvEK” tool, and not iLoader/SideStore.

## Flow (mirrors in-app Browse)

```
sources  →  repo apps  →  app metadata  →  choose
                                              ├─ Install (sign lane + native)
                                              ├─ Decrypt latest & inject (FairPlay)
                                              ├─ Versions…
                                              └─ Back
```

1. **Sources** — same idea as Browse (`SourceStore`): locked `DELvEK.net` (`https://delvek.net/repo.json`) plus any `repo.json` URLs you add.
2. **Apps** — parsed feed list (name, bundle, version, size, updated).
3. **Metadata** — detail for the selected app (bundle id, version, size, source, description).
4. **Choose** — Install and/or **Decrypt** (Store IPA → FairPlay → inject repo patches), then optional native install.

DELvEK (`bot.delvek.app`) can appear in a feed like any other app; it is not the only target.

## Sign lanes (at Install)

| | Lane 1 — staff-signed | Lane 2 — user `.p12` |
|---|---|---|
| IPA | Already signed in the feed / release | Unsigned download + local uN sign |
| Certs | — | `Documents/delvek-boot/` (`.p12` + provision) |

Shared after signing: **WireGuard loopback `10.7.0.1` → iOS 27 self-pair → AFC → InstallationProxy**.

## Terminal UX demo

```bash
python3 Tools/delvek-boot/demo.py
python3 Tools/delvek-boot/demo.py --fast
# non-interactive: source, app, action, lane
python3 Tools/delvek-boot/demo.py --fast --script 1,3,1,1   # DELvEK.app, staff-signed
python3 Tools/delvek-boot/demo.py --fast --script 1,1,1,2   # Free Streaming¹, user p12
```

## Status

- [x] Dual-lane + Browse-shaped terminal mock (`demo.py`)
- [ ] Live `repo.json` fetch / parse (port `RepoParser`)
- [ ] WireGuard loopback host for a-Shell
- [ ] Remotepairing + InstallationProxy
- [ ] Lane 2: uN signer binary for a-Shell
- [ ] `install.sh` + zip release artifact
