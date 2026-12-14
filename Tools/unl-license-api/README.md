# AS License API

Maps minted install IDs (`DB-XXXXXX-XX` e.g. `DB-EGXLBK-00`, legacy `AS-…` / `UnL-…`) to roles for the iOS app, tracks every sideloaded install + bound Apple IDs, publishes the app update feed, and lets you attach signing certificates to premium accounts.

Live on the VPS at `127.0.0.1:3010`, proxied as `https://airshare.lol/...`.

Homepage is Node-rendered: `public/www/site.js` + `public/www/css.js`, served by Express at `GET /`. Apache must proxy `/` to `127.0.0.1:3010` (see `apache-airshare.lol.conf.example`). After pulling, `pm2 restart unl-license-api`.

**Mail:** in-app inbox is `GET /v1/mail` (plus read / reply / notify). If the app shows `NSURLErrorDomain -1011` or “Cannot GET /v1/mail”, the VPS is still on an older build — rsync this folder and `pm2 restart unl-license-api`.

**Bootstrap Administration:** codes in `UNL_BOOTSTRAP_OPERATORS` (and seeded owner codes in `server.js`) are promoted to `admin` on boot. Or:

```bash
export UNL_ADMIN_TOKEN=…   # from /opt/unl-license-api/.env
./scripts/grant-operator.sh AS-A914F-5A4-51
```

## Endpoints

| Method | Path | Auth | Notes |
|--------|------|------|-------|
| `GET` | `/` | no | AirShare.lol landing (Node: `site.js` + `css.js`) |
| `GET` | `/health` | no | `{ ok, installs, licenses, appleIds }` |
| `GET` | `/panel/` | no | Web admin UI (enter `UNL_ADMIN_TOKEN` in-browser) |
| `GET` | `/updates` | no | App update feed JSON (also warms install row when `X-AS-Code` / `X-UnL-Code` is sent) |
| `GET` | `/admin/updates` | bearer | Read published update manifest |
| `PUT` | `/admin/updates` | bearer | Publish a new update for the app |
| `POST` | `/v1/register` | no | First launch after mint — register AS License code as a new install |
| `POST` | `/v1/heartbeat` | no | Ongoing census ping (also registers if `/v1/register` never landed) |
| `POST` | `/v1/appleid` | no | After Apple ID login — bind **email** + optional Apple name fields to that AS License code; records IP history |
| `GET` | `/v1/certificates` | AS License code header | Pull account-attached `.p12` + profile |
| `PUT` | `/v1/certificates` | AS License code header | User attaches own `.p12` + profile (persists on account) |
| `DELETE` | `/v1/certificates/:id` | AS License code header | Remove an attached cert from the account |
| `GET` | `/license/:code` | no | Role lookup (unknown → `standard`) |
| `GET` | `/admin/users` | bearer | Full census: installs, Apple IDs, roles, certs, per-code event logs |
| `GET` | `/admin/users/:code` | bearer | One install summary (+ `events` / `logs`) |
| `GET` | `/admin/users/:code/logs` | bearer | Activity terminal for one code (`?kind=` filter) |
| `GET` | `/admin/features` | bearer | Feature catalog + per-role defaults |
| `GET` | `/admin/metrics/retention` | bearer | D1/D7/D30 retention + activity buckets |
| `GET` | `/admin/metrics/funnel` | bearer | Mint → register → Apple → premium → cert → signed funnel |
| `GET` | `/admin/people` | bearer | Cluster installs by Apple ID / shared IP |
| `GET`/`PUT`/`DELETE` | `/admin/policies` | bearer | Named kill-switch / feature packs |
| `GET`/`PUT`/`DELETE` | `/admin/role-groups` | bearer | Custom role groups (`features` unlock on membership; `joinable`) |
| `PUT` | `/admin/licenses/:code/role-groups` | bearer | Attach/detach role groups (`add`/`remove` or replace via `roleGroups`) |
| `PUT` | `/admin/features/bulk` | bearer | Bulk feature toggles for the matrix |
| `GET`/`POST` | `/admin/grants` | bearer | Create redeemable premium gift tokens |
| `POST` | `/v1/grants/redeem` | AS License code | Redeem a gift token onto a code |
| `POST`/`GET`/`PATCH` | `/v1/jobs` | AS License code | Durable decrypt/sign/install jobs + resume |
| `GET` | `/admin/licenses` | bearer | List assignments (+ Apple IDs / install) |
| `POST` | `/v1/register` | AS License | First launch — sends Welcome + AS Staff recruitment mail once (only those two) |
| `DELETE` | `/v1/mail/:id` | AS License | Soft-delete a message from this device inbox (receipt only; admin keeps the thread) |
| `POST` | `/v1/mail/request` | AS License | User support request to AirShare (never peer-to-peer); optional `roles` audience filter; optional `groupId` for role-group join; beta testers earn extra premium on bug reports |
| `GET` | `/v1/role-groups` | AS License | List joinable custom role groups + membership |
| `GET` | `/decrypt` or `/v1/decrypt` | no | Public website: App Store URL/name → versions → call phone to decrypt |
| `GET` | `/` on `decrypt.team` (or `/team`) | no | Decrypt.team landing (search 5/page + total hits / decrypts) |
| `GET`/`POST` | `/v1/platform/stats` | no | Live platform counters for the Decrypt.team landing (`phoneWorkersOnline` / `phoneWorkersBusy`) |
| `GET` | `/cli` or `/v1/worker/help` | no | Branded snail ASCII + CLI/API command sheet (`text/plain`) |
| `POST` | `/v1/worker/heartbeat` | AS License | Phone worker keep-alive (`armed`, `busy`, `status`, `link`, `jobId`) |
| `GET` | `/v1/worker` | AS License | This phone’s worker status + pending count (bare curl → `/cli` splash) |
| `GET` | `/v1/worker/online` | no | Public capacity: online / busy / armed phone workers |
| `GET` | `/admin/workers` | bearer | Admin list of installs with worker beats |
| `GET` | `/v1/store/search` | no | App Store search / URL resolve |
| `GET` | `/v1/store/versions` | no | Version history (same sources as the app) |
| `POST` | `/v1/web/decrypt` | AS License in body | Queue a decrypt job for that phone |
| `GET` | `/v1/web/decrypt/:id` | no | Poll job status / download path |
| `GET` | `/v1/jobs/pending` | AS License | Phone worker: pending web decrypt jobs |
| `GET` | `/v1/jobs/pending/stream` | AS License | SSE wake when a job is queued |
| `POST` | `/v1/jobs/:id/claim` | AS License | Phone claims a pending job |
| `POST` | `/v1/jobs/:id/artifact` | AS License | Phone uploads decrypted IPA (raw body) |
| `POST` | `/v1/mail/:id/accept-group` | AS License | Administration / AS Staff accept a `group_join` request (attaches group + feature unlocks) |
| `POST` | `/admin/mail/:id/accept-group` | bearer | Same accept via admin token |
| `PUT` | `/admin/beta-certificate` | bearer | Shared beta `.p12` template copied to installs that reply YES |
| `POST` | `/v1/mail/:id/staff-reply` | AS License | Administration / AS Staff reply on a thread |
| `POST` | `/admin/mail/:id/reply` | bearer | Admin reply on a thread (`{ "body", "code?" }` — omit code for all recipients) |
| `PUT` | `/admin/licenses/:code` | bearer | Set `{ "role?", "staff?", "note?", …premium duration fields }` — `staff` stacks on the current role |
| `PUT` | `/admin/licenses/:code/premium` | bearer | Grant / extend / revoke timed premium |
| `PUT` | `/admin/licenses/:code/ban` | bearer | Ban / unban (`{ "banned": true, "reason" }` — no device limits) |
| `PUT` | `/admin/licenses/:code/features` | bearer | Merge per-code feature overrides (`{ "features": { "decrypt": false } }` or `{ "reset": true }`) |
| `PUT` | `/admin/licenses/:code/revoke` | bearer | Hard revoke: clear premium, optional ban / role reset |
| `PUT` | `/admin/premium` | bearer | Same grant by `code` **or** bound Apple ID `email` |
| `PUT` | `/admin/licenses/:code/certificates` | bearer | Attach signing material for that AS License code |
| `GET` | `/admin/licenses/:code/certificates` | bearer | List attached cert metadata |
| `DELETE` | `/admin/licenses/:code/certificates/:id` | bearer | Remove an attached cert |
| `DELETE` | `/admin/users/:code` or `/admin/licenses/:code` | bearer | **Permanently delete** the account (install, role, Apple IDs, certs, events, jobs, mail receipts) |
| `POST` | `/sightings` | no | Lightweight sighting ping |

Roles: `standard` | `vip` | `admin` (aliases: `administration` / `administrator` / `admin`) | `licensed`

**AS Staff** is a separate stackable boolean (`staff: true` on the license). It is **not** VIP or premium — enable it alongside any role so that install can see/respond to user Mail requests. Administration (`admin`) can always staff-reply without the flag.

**Custom role groups** are named membership packs (`PUT /admin/role-groups`) with their own `features` map. Users ask to join via `POST /v1/mail/request` with `{ "groupId", "subject", "body" }` (kind `group_join`). Staff accept with `POST /v1/mail/:id/accept-group` (or the admin bearer twin) — that attaches the group to the license, stamps `rg:<id>` into tags, unlocks the group’s features on the next entitlement snapshot, and mails the requester. Membership is dynamic: removing the group drops its unlocks (per-code overrides and kill-switch packs still apply).

Premium (can pull attached certs) when `premium: true` **or** role is `vip` / `licensed` / `admin`, and the code is **not banned**.

Feature flags (`decrypt`, `sign`, `inject`, `certificates`, `updates`, `admin`) resolve from role defaults → premium unlock for `certificates` → **custom role-group membership unlocks** → per-code overrides → **active kill-switch packs**. Pack locks (`features: { inject: false }`) are **server-authoritative**: they always force the feature off, cannot be re-enabled by per-code overrides or client-side flags, and `PUT …/features` returns `409 feature_locked_by_policy` if you try. Packs support optional `startsAt` / `expiresAt` (or `durationHours`); expired packs stop matching automatically. Clients keep locks sticky until a fresh entitlement snapshot (`features` + `policyLocks` + `entitlementsAt`) authorizes the unlock — stale heartbeats / offline cache cannot re-enable a previously locked feature. A ban forces every flag off. There are **no device/seat limits** — each AS License code is one sideloaded install on the user’s own device.

**Website decrypt:** after deploying this folder to the VPS, open [https://airshare.lol/v1/decrypt](https://airshare.lol/v1/decrypt) (also `/panel/decrypt`, or `/decrypt` once Apache proxies it). Paste an App Store URL or app name, list versions, then queue a job against an AS License. The phone running AirShare claims the job, uses the same native grab/decrypt path as the app, and uploads through one **shared transfer interface** — **sparse offset stream** (preferred) or **indexed chunk fallback** (`POST /v1/jobs/:id/artifact` with `X-AS-File-Offset` / `X-AS-File-Size`, `GET` for resume holes): session-locked segment size (8–64 MiB), concurrency starts at **4** and adapts up to **8** from server ACK latency, retries only failed ranges, and resumes from byte holes after reconnect. Sparse ranges reject conflicting overlaps (`409 range_overlap`) unless bytes match; committed ranges are mirrored to `committed.json`; assemble/finalize is serialized with an assemble lock so late writes cannot race publish. Both transports share the same assemble → host-verify → `artifactReady` completion path. Responses carry **`ackBytes` / `receivedIndexes` / `missing`** so progress tracks bytes the server has. Live upload % uses a cheap **monotonic** sidecar; `licenses.json` milestone writes run **async** (do not block chunk ACKs). Chunks publish atomically (`*.partial.*` → `chunk-N`), duplicates are idempotent, assemble requires every index + ZIP magic/size checks, and the job stays `running` (`assembling` / `verifying`) until host verify finishes — only then `status=completed`. The site auto-starts the IPA download when complete. Set `ProxyTimeout 3600` on the vhost (see the Apache example). Until `rsync` + `pm2 restart unl-license-api`, decrypt paths 404 on an older build.

**Phone worker API:** while the website decrypt worker is armed, AirShare POSTs `/v1/worker/heartbeat` every ~15s (`armed`, `busy`, `status`, `link`, optional `jobId`). Use `GET /v1/worker/online` for public capacity (`online` / `busy` / `armed` / `idle`) and `GET /admin/workers` for the full list. A beat older than 45s drops the phone from “online”. Job control stays on `/v1/jobs/pending` (+ SSE stream), `/claim`, `PATCH /v1/jobs/:id`, and `/artifact`.

```bash
# Branded CLI (jq optional). Defaults to https://decrypt.team; override with UNL_API_BASE.
# Bare invoke / --help prints the snail ASCII banner + command sheet (same as curl /cli).
export UNL_ADMIN_TOKEN=…   # or leave unset to read /opt/unl-license-api/.env
./scripts/decrypt                 # alias → phone-worker.sh (shows banner)
./scripts/phone-worker.sh online
./scripts/phone-worker.sh stats
./scripts/phone-worker.sh list
./scripts/phone-worker.sh status AS-XXXXX-XXX-XX
./scripts/phone-worker.sh beat AS-XXXXX-XXX-XX --armed --idle --status idle --link wifi
./scripts/phone-worker.sh pending AS-XXXXX-XXX-XX
./scripts/phone-worker.sh queue AS-XXXXX-XXX-XX --adam 389801252 --version-id EVID --name Instagram
./scripts/phone-worker.sh job job_…
./scripts/phone-worker.sh claim AS-XXXXX-XXX-XX job_…
./scripts/phone-worker.sh listen AS-XXXXX-XXX-XX
./scripts/phone-worker.sh download job_… out.ipa
./scripts/phone-worker.sh watch 5
./scripts/phone-worker.sh watch 5 --workers

# Curl the API for the same splash + endpoint list:
curl -sS https://decrypt.team/cli
curl -sS https://decrypt.team/v1/worker
```

**Activity terminal:** feature override writes log diff-only rows (`Features · admin on`) and skip no-ops; heartbeats only append when IP/version/device changes or after a quiet interval (default 6h).

In the app, **Administrator** displays as **Administration** in red.

## What the iOS app sends

1. **Launch (immediately after mint):** `POST /v1/register` with the new `AS-…` code → counted as a registered install. No Apple ID yet.
2. **Later, when the user signs in with Apple ID:** `POST /v1/appleid` with that email → linked to the same AS License.
3. Ongoing: `POST /v1/heartbeat` + `GET /license/:code` for role / premium.
4. If premium: `GET /v1/certificates` → import any admin-attached `.p12` + `.mobileprovision`.

## Publish an app update

Prefer a **GitHub Release** IPA (CI publishes `app-<ver>` on every `main` Build IPA):

```text
https://github.com/unflavoredapp/Source/releases/download/app-3.8.9/delvek-3.8.9.ipa
```

On the VPS you can mirror + republish with:

```bash
# from Tools/unl-license-api on the box (or curl the release URL yourself)
chmod +x scripts/fetch-delvek-ipa.sh
PUBLISH=1 ./scripts/fetch-delvek-ipa.sh 3.8.9
```

Or point the feed at GitHub directly (no DocumentRoot copy):

```bash
# Strip wrapping quotes — .env often has UNL_ADMIN_TOKEN="…"
export UNL_ADMIN_TOKEN=$(grep ^UNL_ADMIN_TOKEN= /opt/unl-license-api/.env | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")

SIZE=$(curl -sIL "https://github.com/unflavoredapp/Source/releases/download/app-3.8.9/delvek-3.8.9.ipa" \
  | awk 'tolower($1)=="content-length:" {n=$2} END {gsub(/\r/,"",n); print n}')

curl -sS -X PUT "https://delvek.bot/admin/updates" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"version\": \"3.8.9\",
    \"build\": \"389\",
    \"name\": \"DELvEK\",
    \"bundle_id\": \"bot.delvek.app\",
    \"changelog\": \"- Fix Sign/decrypt Data.subscript crash on zip slices\",
    \"ipa\": \"https://github.com/unflavoredapp/Source/releases/download/app-3.8.9/delvek-3.8.9.ipa\",
    \"size\": ${SIZE:-85312966}
  }"

curl -sS "https://delvek.bot/updates"
```

## Deploy (VPS)

```bash
sudo mkdir -p /opt/unl-license-api
sudo rsync -a --exclude node_modules --exclude data --exclude .env ./ /opt/unl-license-api/
cd /opt/unl-license-api
cp .env.example .env   # set UNL_ADMIN_TOKEN
npm install --omit=dev
chmod +x start.sh
pm2 start start.sh --name unl-license-api
pm2 save
```

Apache should proxy at least `/license`, `/admin`, `/updates`, `/health`, `/v1`, `/panel`, `/boot`, `/heartbeat`, `/appleid`, `/certificates`, and `/sightings` for `airshare.lol` to `127.0.0.1:3010`.

**delvek.bot search → decrypt:** also ProxyPass `/decrypt`, `/assets`, `/team`, `/web`, `/cli`, `/worker`, `/platform`, and `/store` (see `apache-delvek.bot.conf.example`). Without those, `https://delvek.bot/decrypt?id=…` is an Apache filesystem 404 even though Node serves the page — use `/v1/decrypt` / `/panel/decrypt` as a temporary workaround. Apply the same lines to the certbot `*-le-ssl.conf` on `:443`, then `sudo systemctl reload apache2`.

**DELvEK boot (a-Shell):** `GET /boot/` serves `public/boot/` (`install.sh`, `delvek-boot.zip`, `latest.json`). Public install line prefers `https://delvek.net/boot/install.sh` (Hostinger mirror of `Tools/delvek-boot/site/boot/`); this host is the live fallback at `https://airshare.lol/boot/install.sh`.

Use `apache-airshare.lol.conf.example` as the vhost template, then issue TLS:

```bash
sudo cp apache-airshare.lol.conf.example /etc/apache2/sites-available/airshare.lol.conf
sudo a2ensite airshare.lol
sudo a2enmod proxy proxy_http headers ssl
sudo systemctl reload apache2
sudo certbot --apache -d airshare.lol -d www.airshare.lol \
  --non-interactive --agree-tos --email admin@airshare.lol --redirect
```

**Decrypt.team:** point DNS for `decrypt.team` (+ `www`) at the same VPS, then:

```bash
sudo mkdir -p /var/www/decrypt.team
sudo cp apache-decrypt.team.conf.example /etc/apache2/sites-available/decrypt.team.conf
sudo a2ensite decrypt.team
sudo systemctl reload apache2
sudo certbot --apache -d decrypt.team -d www.decrypt.team \
  --non-interactive --agree-tos --email admin@decrypt.team --redirect
```

Express serves the Decrypt.team landing when `Host` is `decrypt.team` (FairPlay UI stays at `/decrypt`, same `/v1/web/decrypt` jobs as airshare.lol). Preview the landing on airshare before DNS lands: `https://airshare.lol/team`.

Until that vhost + cert exist, `airshare.lol` may hit another site on the same IP (e.g. DELvEK panel). Confirm with:

```bash
curl -sS https://airshare.lol/health
# expect: {"ok":true,"service":"as-license-api",...}  (or unl-license-api during transition)
```

Web panel: [https://airshare.lol/panel/](https://airshare.lol/panel/) — paste `UNL_ADMIN_TOKEN`, then manage installs / roles / timed premium.

## Admin: census + premium certificates

```bash
# Strip wrapping quotes — .env often has UNL_ADMIN_TOKEN="…"
export UNL_ADMIN_TOKEN=$(grep ^UNL_ADMIN_TOKEN= /opt/unl-license-api/.env | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")

# Who is running the app (installs + Apple IDs + roles)
curl -sS "https://airshare.lol/admin/users" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" | jq .

# Grant VIP / premium on a code
curl -sS -X PUT "https://airshare.lol/admin/licenses/AS-EE007-EE7-5F" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"role":"vip","note":"friend","premium":true}'

# Timed premium — minutes / hours / days / weeks / months / years (stacks by default)
curl -sS -X PUT "https://airshare.lol/admin/licenses/AS-EE007-EE7-5F/premium" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"amount":3,"unit":"days"}'

curl -sS -X PUT "https://airshare.lol/admin/premium" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"email":"friend@icloud.com","weeks":2}'

curl -sS -X PUT "https://airshare.lol/admin/premium" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"code":"AS-EE007-EE7-5F","lifetime":true}'

# Revoke timed premium (roles like vip/admin still count as premium)
curl -sS -X PUT "https://airshare.lol/admin/licenses/AS-EE007-EE7-5F/premium" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"premium":false}'

# Ban / unban (no device limits — each AS License is one sideload)
curl -sS -X PUT "https://airshare.lol/admin/licenses/AS-EE007-EE7-5F/ban" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"banned":true,"reason":"abuse"}'

# Per-code feature overrides
curl -sS -X PUT "https://airshare.lol/admin/licenses/AS-EE007-EE7-5F/features" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"features":{"decrypt":false,"sign":true}}'

# Retention metrics (D1 / D7 / D30)
curl -sS "https://airshare.lol/admin/metrics/retention" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" | jq .

# Attach a signing certificate (auto-enables premium on that code)
P12_B64=$(base64 -w0 /path/to/cert.p12)
PROF_B64=$(base64 -w0 /path/to/profile.mobileprovision)
curl -sS -X PUT "https://airshare.lol/admin/licenses/AS-EE007-EE7-5F/certificates" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d "{\"displayName\":\"Staff cert\",\"p12Base64\":\"$P12_B64\",\"profileBase64\":\"$PROF_B64\",\"password\":\"secret\",\"locked\":true}"
```

On next app sync, that install imports the certificate into Signing.

## Certbot (airshare.lol TLS)

```bash
certbot --apache -d airshare.lol -d www.airshare.lol \
  --non-interactive --agree-tos --email admin@airshare.lol --redirect

certbot certificates
certbot renew --dry-run
```

## OTA + WebSigner host: sign.delvek.net

Dedicated hostname for:

- **WebSigner UI** at `/+/signer/` (static from `Tools/xip-media/site-plus`)
- **delvek-boot IPA staging** (`PUT /v1/boot/stage` → `itms-services` URLs) via `/v1`, `/boot`, `/health` → `127.0.0.1:3010`

Use `apache-sign.delvek.net.conf.example`. Root `/` must serve the static index (redirect to `/+/signer/`), **not** a rewrite to `/health`.

1. **DNS** — A record `sign.delvek.net` → the VPS public IP. Must **not** go through Hostinger CDN/proxy (ACME + large IPA uploads need a direct Apache hit).
2. **Static UI + Apache + certbot**

```bash
mkdir -p /var/www/sign.delvek.net/+
rsync -a Tools/xip-media/site-plus/js Tools/xip-media/site-plus/styles \
         Tools/xip-media/site-plus/signer Tools/xip-media/site-plus/og*.png \
         /var/www/sign.delvek.net/+/
cp Tools/xip-media/site-plus/ROOT_index.html /var/www/sign.delvek.net/index.html

sudo cp apache-sign.delvek.net.conf.example \
  /etc/apache2/sites-available/sign.delvek.net.conf
sudo a2ensite sign.delvek.net
sudo a2enmod proxy proxy_http headers ssl rewrite
sudo systemctl reload apache2
sudo certbot --apache -d sign.delvek.net \
  --non-interactive --agree-tos --email admin@delvek.net --redirect
```

3. **Env** — in `/opt/unl-license-api/.env` set `UNL_BOOT_PUBLIC_BASE=https://sign.delvek.net`, then `pm2 restart unl-license-api`. Staged `ipaUrl` / `manifestUrl` / `itms` links will use this base.

Confirm:

```bash
curl -sS http://127.0.0.1/+/signer/ -H 'Host: sign.delvek.net' | head
curl -sS https://sign.delvek.net/health
# expect: {"ok":true,...}
```

Signing buttons need a separate `POST /sign` backend (zsign); enable the commented `ProxyPass` lines once that process listens on `:3020`.