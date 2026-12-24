# FairDump License API

FairDump-native API for **loreIDs** (`IL-XXXXXX-XX`), phone FairPlay workers, decrypt jobs, updates, mail, and admin census. Hosted at `https://fairdump.com` (Node on `127.0.0.1:3010`, nginx proxies `/`, `/v1/`, `/decrypt`, `/panel/`, and related paths).

Marketing `/`, `/decrypt`, and `/panel` are **JS-rendered** (`public/www/home.js`, `decrypt.js`, `panel/panel.js`). `/panel` is AES-256-GCM encrypted when `UNL_ADMIN_TOKEN` is set (unlock with the same token).

Legacy `DB-` / `AS-` / `UnL-` codes still validate. Delvek / AirShare / decrypt.team marketing landings are **not** served.

## Keep / drop

| Kept (app + `@FairDumpBot`) | Stripped |
|----------------------------|----------|
| `/v1/register`, `/v1/heartbeat`, `/v1/appleid` | AirShare / Delvek / Decrypt.team HTML landings |
| `/v1/worker/*`, `/v1/jobs/*`, `/v1/web/decrypt` | Delvek hit counters |
| `/v1/store/search`, `/v1/store/versions` | Multi-brand `/team` routes |
| `/v1/mail`, `/updates`, `/guide`, `/popups` | |
| `/license/:code`, `/panel/`, `/admin/*` | |
| Optional `/decrypt` UI (FairDump-branded) | |

## Quick start

```bash
cp .env.example .env   # set UNL_ADMIN_TOKEN, UNL_OWNER_WORKER_CODE
npm install
node server.js         # :3010
```

Systemd unit on the VPS: `ipalore-license-api`. Nginx example: `nginx-fairdump.com.conf.example`.

```bash
# Deploy from repo
tar -C Tools/unl-license-api -czf - --exclude=node_modules . \
  | ssh root@VPS 'tar -C /opt/unl-license-api -xzf - && systemctl restart ipalore-license-api'
```

## Core endpoints

| Method | Path | Notes |
|--------|------|-------|
| `GET` | `/health` | Liveness |
| `GET` | `/` | Marketing home (`public/www/home.js`) |
| `GET` | `/v1` | API identity JSON |
| `GET` | `/panel/` | Admin UI (AES vault when `UNL_ADMIN_TOKEN` set) |
| `POST` | `/v1/register` | First launch loreID check-in |
| `POST` | `/v1/heartbeat` | Census ping |
| `POST` | `/v1/worker/heartbeat` | Armed FairPlay phone keep-alive |
| `GET` | `/v1/worker/status` | Worker online/armed/busy (`X-IL-Code`) |
| `POST` | `/v1/web/decrypt` | Queue FairPlay job for a loreID |
| `GET` | `/v1/jobs/pending` | Phone pulls pending jobs |
| `POST` | `/v1/jobs/:id/claim` | Claim |
| `POST` | `/v1/jobs/:id/artifact` | Upload decrypted IPA |
| `POST` | `/v1/jobs/:id/request-pull` | VPS Library pull |
| `GET` | `/v1/store/versions` | App Store version history |
| `GET` | `/updates` | App update feed |
| `GET` | `/v1/mail` | In-app mail |
| `GET` | `/admin/users` | Census (bearer admin) |

Headers: `X-IL-Code` / `X-lore-code` / `X-loreID` (also `X-AS-Code` / `X-DB-Code` for legacy).

## Env

See `.env.example`. Important:

- `UNL_ADMIN_TOKEN` — panel + `/admin/*`
- `UNL_OWNER_WORKER_CODE` — optional IL- for the public `/decrypt` queue
- `UNL_PUBLIC_BASE=https://fairdump.com`
- `STORE_BOT_DECRYPT_API=https://fairdump.com` on the Telegram bot

## Note on folder name

Repo path remains `Tools/unl-license-api` (deploy dir `/opt/unl-license-api`) so existing VPS units keep working. Package name is `ipalore-license-api`.
