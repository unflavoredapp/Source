# UnL license API

Maps minted install IDs (`UnL-XXXXX-XXX-XX`) to roles for the iOS app.

Live on the VPS at `127.0.0.1:3010`, proxied as `https://unlicense.cc/license/...`.

## Endpoints

| Method | Path | Auth | Notes |
|--------|------|------|-------|
| `GET` | `/health` | no | `{ ok: true }` |
| `GET` | `/updates` | no | App update feed JSON (`version`, `ipa`, …) |
| `GET` | `/license/:code` | no | Role lookup (unknown → `standard`) |
| `GET` | `/admin/licenses` | bearer | List assignments |
| `PUT` | `/admin/licenses/:code` | bearer | Set `{ "role", "note" }` |
| `DELETE` | `/admin/licenses/:code` | bearer | Clear assignment |
| `POST` | `/sightings` | no | Optional install telemetry |

Roles: `standard` | `vip` | `operator` (aliases: `administration` / `admin`) | `licensed`

In the app, `operator` displays as **Administration** in red.

## Deploy (VPS)

```bash
# From this directory, after rsync/scp to the host:
sudo mkdir -p /opt/unl-license-api
sudo rsync -a --exclude node_modules --exclude data --exclude .env ./ /opt/unl-license-api/
cd /opt/unl-license-api
cp .env.example .env   # set UNL_ADMIN_TOKEN
npm install --omit=dev
chmod +x start.sh
pm2 start start.sh --name unl-license-api
pm2 save
```

Apache (already configured on the VPS) proxies `/license`, `/admin`, and `/health` for `unlicense.cc` to `127.0.0.1:3010`.

## Admin curl

```bash
export UNL_ADMIN_TOKEN=$(grep ^UNL_ADMIN_TOKEN= /opt/unl-license-api/.env | cut -d= -f2-)

curl -sS "https://unlicense.cc/license/UnL-A3F21-7C1-9E"

curl -sS -X PUT "https://unlicense.cc/admin/licenses/UnL-A3F21-7C1-9E" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"role":"vip","note":"early access"}'

curl -sS "https://unlicense.cc/admin/licenses" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN"

curl -sS -X DELETE "https://unlicense.cc/admin/licenses/UnL-A3F21-7C1-9E" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN"
```

## Certbot (unlicense.cc TLS)

```bash
certbot --apache -d unlicense.cc -d www.unlicense.cc \
  --non-interactive --agree-tos --email admin@unlicense.cc --redirect

certbot certificates
certbot renew --dry-run
```
