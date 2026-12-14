# websigner-api

HTTP wrapper around [zhlynn/zsign](https://github.com/zhlynn/zsign) for the WebSigner UI (`Tools/xip-media`).

## Endpoints

| Method | Path | Role |
|--------|------|------|
| `POST` | `/sign` | Single IPA (multipart) → `{ install_url, download_url }` |
| `POST` | `/api/sign/batch` | Multi IPA → `{ results: [...] }` |
| `GET` | `/signed/:id.ipa` | Signed IPA download |
| `GET` | `/signed/:id.plist` | itms-services manifest |
| `GET` | `/health` | Liveness |

Form fields match `Tools/xip-media/site/js/app.js` (`ipa` / `ipa_url`, `provision`, `p12`, `p12_password`, …).

`install_url` is an `itms-services://` link whose manifest/IPA URLs use `WEBSIGNER_PUBLIC_BASE` (must be **HTTPS** for iOS OTA — default `https://delvek.bot`).

OTA staging for delvek-boot uses the same host via `UNL_BOOT_PUBLIC_BASE=https://delvek.bot` on `unl-license-api`.

## VPS deploy

```bash
# zsign (once)
git clone --depth 1 https://github.com/zhlynn/zsign.git /opt/zsign
cd /opt/zsign/build/linux && make -j$(nproc)
install -m 755 /opt/zsign/bin/zsign /usr/local/bin/zsign

# API
mkdir -p /opt/websigner-api /var/lib/websigner
rsync -a Tools/websigner-api/ /opt/websigner-api/
cd /opt/websigner-api && npm install --omit=dev

cat >/opt/websigner-api/.env <<'EOF'
WEBSIGNER_PORT=3020
WEBSIGNER_PUBLIC_BASE=https://delvek.bot
WEBSIGNER_DATA_DIR=/var/lib/websigner
WEBSIGNER_ZSIGN=/usr/local/bin/zsign
EOF

set -a; . /opt/websigner-api/.env; set +a
pm2 delete websigner-api 2>/dev/null || true
pm2 start /opt/websigner-api/server.js --name websigner-api --update-env
pm2 save

# Boot / OTA public URLs
grep -q '^UNL_BOOT_PUBLIC_BASE=' /opt/unl-license-api/.env \
  && sed -i 's|^UNL_BOOT_PUBLIC_BASE=.*|UNL_BOOT_PUBLIC_BASE=https://delvek.bot|' /opt/unl-license-api/.env \
  || echo 'UNL_BOOT_PUBLIC_BASE=https://delvek.bot' >> /opt/unl-license-api/.env
pm2 restart unl-license-api --update-env
```

Apache — add on **airshare.lol** (bare IP default UI) and **delvek.bot** (OTA + signed IPA HTTPS). On delvek.bot, put `/api/sign/` **before** the legacy `/api/` → :3000 panel proxy:

```apache
ProxyPass        /sign           http://127.0.0.1:3020/sign
ProxyPassReverse /sign           http://127.0.0.1:3020/sign
ProxyPass        /api/sign/      http://127.0.0.1:3020/api/sign/
ProxyPassReverse /api/sign/      http://127.0.0.1:3020/api/sign/
ProxyPass        /signed/        http://127.0.0.1:3020/signed/
ProxyPassReverse /signed/        http://127.0.0.1:3020/signed/
```
