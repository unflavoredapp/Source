# delvek-boot

iOS 27 bootstrapper that runs **inside a-Shell** (or a-Shell mini) and installs **DELvEK** — our stack, not iLoader / SideStore.

## Product

| | Lane 1 — staff-signed | Lane 2 — user `.p12` |
|---|---|---|
| IPA source | Pre-signed release from updates feed | Unsigned `delvek.ipa` |
| Signing | Already done (staff / CI) | Local uN signer + your provision |
| Tunnel entitlements | Must be in that signed IPA | Profile must include `packet-tunnel-provider` for `bot.delvek.app` + `.tunnel` |
| After install | Same: open DELvEK; in-app native owns the rest | Same |

Shared path after signing: **WireGuard loopback `10.7.0.1` → iOS 27 self-pair → AFC → InstallationProxy**.

This tool does **not** embed FairPlay decrypt, free Apple ID signing, or the SwiftUI app. It only gets `bot.delvek.app` onto the Home Screen.

## Terminal UX demo

```bash
python3 Tools/delvek-boot/demo.py            # pick lane
python3 Tools/delvek-boot/demo.py --lane 1
python3 Tools/delvek-boot/demo.py --lane 2 --fast
```

Paste target (once packaged):

```sh
curl -fsSL https://delvek.bot/boot/install.sh | sh
```

## Status

- [x] Dual-lane terminal mock (`demo.py`)
- [ ] Real download + SHA verify
- [ ] WireGuard loopback host for a-Shell
- [ ] Remotepairing + InstallationProxy port
- [ ] Lane 2: ship/port uN signer binary for a-Shell
- [ ] `install.sh` + zip release artifact
