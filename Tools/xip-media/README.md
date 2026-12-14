# xip.media

Browser IPA signer front-end for **https://xip.media** (rebranded from the former `delvek.net/+/signer/` WebSigner UI).

## Layout

```
Tools/xip-media/
  build_site.py                   # Validate index deps + write site/MANIFEST.txt
  apache-xip.media.conf.example   # VPS Apache *:80 (Certbot adds :443)
  site/
    index.html                    # Signer UI (site root) — preferred for xip.media
    favicon.png
    og-image.png
    MANIFEST.txt                  # Generated file list + API contract
    js/app.js                     # Posts to /sign and /api/sign/batch
    styles/styles.css
    fonts/                        # Self-hosted Orbitron + JetBrains Mono
    assets/                       # IPA / cert / dylib icons + mark
  site-plus/                      # Exact HTTrack-style WebSigner tree (path /+/…)
    ROOT_index.html               # Copy to DocumentRoot as index.html
    js/ styles/ signer/ og*.png   # Deploy under DocumentRoot/+/
```

### `site-plus/` (legacy `/+/signer/` path)

Same UI package the production Hostinger mirror used under `delvek.net/+/signer/`.
On the DELvEKBot VPS it is live at:

- `http://72.11.149.3/+/signer/`
- `http://72.11.149.3/` → redirects to `/+/signer/`
- `sign.delvek.net/+/signer/` once DNS A → `72.11.149.3` (see `Tools/unl-license-api/apache-sign.delvek.net.conf.example`)

```bash
# Deploy +/ tree + root redirect
mkdir -p /var/www/sign.delvek.net/+ /var/www/airshare.lol/+
rsync -a Tools/xip-media/site-plus/js Tools/xip-media/site-plus/styles \
         Tools/xip-media/site-plus/signer Tools/xip-media/site-plus/og*.png \
         /var/www/sign.delvek.net/+/
cp Tools/xip-media/site-plus/ROOT_index.html /var/www/sign.delvek.net/index.html
# mirror onto airshare.lol DocumentRoot the same way
```

Front-end only — grab **zsign** (or equivalent) separately for the signing process.
Backend: `Tools/websigner-api` (zsign). Live on the VPS at `:3020`, proxied as `POST /sign` from the IP UI; OTA install links use **`https://sign.delvek.net`**.

Rebuild / verify the static package:

```bash
python3 Tools/xip-media/build_site.py
```

Static assets only. Signing still needs a backend that accepts:

| Method | Path | Role |
|--------|------|------|
| `POST` | `/sign` | Single IPA (file or URL) |
| `POST` | `/api/sign/batch` | Multi-IPA batch with one cert |

## DNS (required before TLS)

`xip.media` currently returns **NXDOMAIN**. At the registrar:

1. Set nameservers (or create records on the registrar DNS).
2. `A` / `AAAA` for `@` and `www` → the host that will serve this site (DELvEKBot VPS IP, or Hostinger).
3. Prefer **direct** DNS to the VPS (no CDN/proxy) if IPA uploads go through the same host — large `POST /sign` bodies break behind 100 MB edge limits.

## Deploy on DELvEKBot (Apache)

```bash
# On the VPS as root
mkdir -p /var/www/xip.media
rsync -a --delete /root/Source/Tools/xip-media/site/ /var/www/xip.media/

cp /root/Source/Tools/xip-media/apache-xip.media.conf.example \
  /etc/apache2/sites-available/xip.media.conf

# Edit the ProxyPass targets for /sign and /api/sign/ to your signer process,
# then:
a2ensite xip.media
a2enmod proxy proxy_http headers ssl rewrite
systemctl reload apache2

certbot --apache -d xip.media -d www.xip.media \
  --non-interactive --agree-tos --email admin@xip.media --redirect
```

After Certbot, merge the same `ProxyPass` block into `xip.media-le-ssl.conf` if it only landed on `:80`.

## Hostinger mirror

Upload `site/*` into `public_html/` (site root). Point `/sign` and `/api/sign/` at your signer (reverse proxy / separate API host) — the static panel alone cannot sign.

## Local preview

```bash
cd Tools/xip-media/site && python3 -m http.server 8765
# open http://127.0.0.1:8765/
```

Sign buttons will fail until `/sign` is reachable on that origin.
