# websigner-api

HTTP wrapper around [zhlynn/zsign](https://github.com/zhlynn/zsign) for the WebSigner UI (`Tools/xip-media`).

## Hosts (do not mix these up)

| Role | Host |
|------|------|
| **Browser UI** | `https://sign.delvek.net/` (no IP in the address bar; `/+/signer/` redirects here) |
| **OTA / install sheet** | `https://sign.delvek.net` (`WEBSIGNER_PUBLIC_BASE` — “sign.delvek.net would like to install…”) |

## Endpoints

| Method | Path | Role |
|--------|------|------|
| `POST` | `/sign` | Single IPA (multipart) → `{ install_url, download_url }` |
| `POST` | `/api/sign/batch` | Multi IPA → `{ results: [...] }` |
| `GET` | `/signed/:id.ipa` | Signed IPA download |
| `GET` | `/signed/:id.plist` | itms-services manifest |
| `GET` | `/signed/:id.html` | HTTPS install landing (then itms-services) |
| `GET` | `/health` | Liveness |

Form fields match `Tools/xip-media/site/js/app.js`.

## VPS deploy

```bash
# zsign (once)
git clone --depth 1 https://github.com/zhlynn/zsign.git /opt/zsign
cd /opt/zsign/build/linux && make -j$(nproc)
install -m 755 /opt/zsign/bin/zsign /usr/local/bin/zsign

mkdir -p /opt/websigner-api /var/lib/websigner
rsync -a Tools/websigner-api/ /opt/websigner-api/
cd /opt/websigner-api && npm install --omit=dev

# UI + OTA base = sign.delvek.net (needs its own TLS cert)
cat >/opt/websigner-api/.env <<'EOF'
WEBSIGNER_PORT=3020
WEBSIGNER_PUBLIC_BASE=https://sign.delvek.net
WEBSIGNER_DATA_DIR=/var/lib/websigner
WEBSIGNER_ZSIGN=/usr/local/bin/zsign
WEBSIGNER_MAX_BYTES=4294967296
OPENSSL_CONF=/opt/websigner-api/openssl-legacy.cnf
EOF

pm2 delete websigner-api 2>/dev/null || true
pm2 start /opt/websigner-api/ecosystem.config.cjs
pm2 save

grep -q '^UNL_BOOT_PUBLIC_BASE=' /opt/unl-license-api/.env \
  && sed -i 's|^UNL_BOOT_PUBLIC_BASE=.*|UNL_BOOT_PUBLIC_BASE=https://sign.delvek.net|' /opt/unl-license-api/.env \
  || echo 'UNL_BOOT_PUBLIC_BASE=https://sign.delvek.net' >> /opt/unl-license-api/.env
pm2 restart unl-license-api
```

Proxy `/sign`, `/api/sign/`, `/signed/` on `sign.delvek.net` (UI + OTA). Keep the same proxies on `delvek.bot` if you still want that host as a fallback download origin. On delvek.bot, put `/api/sign/` **before** the legacy `/api/` panel proxy.
