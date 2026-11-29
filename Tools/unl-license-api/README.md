# UnL license API

Maps minted install IDs (`UnL-XXXXX-XXX-XX`) to roles for the iOS app, and publishes the app update feed Settings checks.

Live on the VPS at `127.0.0.1:3010`, proxied as `https://unlicense.cc/...`.

## Endpoints

| Method | Path | Auth | Notes |
|--------|------|------|-------|
| `GET` | `/health` | no | `{ ok: true }` |
| `GET` | `/updates` | no | App update feed JSON (version, name, bundle_id, icon, changelog, ipa, …) |
| `GET` | `/admin/updates` | bearer | Read published update manifest |
| `PUT` | `/admin/updates` | bearer | Publish a new update for the app |
| `GET` | `/license/:code` | no | Role lookup (unknown → `standard`) |
| `GET` | `/admin/licenses` | bearer | List assignments |
| `PUT` | `/admin/licenses/:code` | bearer | Set `{ "role", "note" }` |
| `DELETE` | `/admin/licenses/:code` | bearer | Clear assignment |
| `POST` | `/sightings` | no | Optional install telemetry |

Roles: `standard` | `vip` | `operator` (aliases: `administration` / `admin`) | `licensed`

In the app, `operator` displays as **Administration** in red.

## Publish an app update

```bash
export UNL_ADMIN_TOKEN=$(grep ^UNL_ADMIN_TOKEN= /opt/unl-license-api/.env | cut -d= -f2-)

# Host the IPA somewhere HTTPS (e.g. https://unlicense.cc/releases/UNlicense-0.0.3.ipa)
curl -sS -X PUT "https://unlicense.cc/admin/updates" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "version": "0.0.3",
    "build": "12",
    "name": "UNlicense",
    "bundle_id": "cc.unlicense.app",
    "icon": "https://unlicense.cc/icon.png",
    "changelog": "- Floating UnL footer\n- Update & install with certificate",
    "ipa": "https://unlicense.cc/releases/UNlicense-0.0.3.ipa",
    "size": 48234496
  }'

curl -sS "https://unlicense.cc/updates"
```

The app shows icon, name, bundle ID, version, changelog, then **Update & Install** (download → sign with selected certificate → install).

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

Apache proxies `/license`, `/admin`, `/updates`, and `/health` for `unlicense.cc` to `127.0.0.1:3010`.

## Admin curl (roles)

```bash
export UNL_ADMIN_TOKEN=$(grep ^UNL_ADMIN_TOKEN= /opt/unl-license-api/.env | cut -d= -f2-)

curl -sS -X PUT "https://unlicense.cc/admin/licenses/UnL-EE007-EE7-5F" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"role":"administration","note":"developer founder"}'

curl -sS "https://unlicense.cc/admin/licenses" \
  -H "Authorization: Bearer $UNL_ADMIN_TOKEN"
```

## Certbot (unlicense.cc TLS)

```bash
certbot --apache -d unlicense.cc -d www.unlicense.cc \
  --non-interactive --agree-tos --email admin@unlicense.cc --redirect

certbot certificates
certbot renew --dry-run
```
