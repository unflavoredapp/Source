# ipaLore site + API

Static pages for `ipalore.com` and the local `app_server.py` (hit counter, repo cache, Telegram ingest, **admin bot console**).

## Admin console

- URL: `https://ipalore.com/admin`
- Reads `@ipaLoreBot` activity from `/var/lib/ipalore-store-bot/xip/stats.json`
- Auth: `ADMIN_PASSWORD` / `ADMIN_TOKEN` in `/opt/ipalore/secrets/admin.env`

```bash
# on VPS
cp Tools/ipalore-site/app_server.py /opt/ipalore/app_server.py
cp Tools/ipalore-site/admin.html /var/www/ipalore/admin.html
systemctl restart ipalore-stats   # or whatever unit runs app_server.py
```
