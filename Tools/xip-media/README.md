# xip.media

Browser IPA signer front-end for **https://xip.media** (rebranded from the former `delvek.net/+/signer/` WebSigner UI).

## Layout

```
Tools/xip-media/
  build_site.py                   # Validate index deps + write site/MANIFEST.txt
  apache-xip.media.conf.example   # VPS Apache *:80 (Certbot adds :443)
  site/
    index.html                    # Signer UI (site root)
    favicon.png
    og-image.png
    MANIFEST.txt                  # Generated file list + API contract
    js/app.js                     # Posts to /sign and /api/sign/batch
    styles/styles.css
    fonts/                        # Self-hosted Orbitron + JetBrains Mono
    assets/                       # IPA / cert / dylib icons + mark
```

Front-end only — grab **zsign** (or equivalent) separately for the signing process.
After the backend exists, proxy `/sign` and `/api/sign/batch` (see Apache example).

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
