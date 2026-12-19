# ipaLore site + API

Static pages for `ipalore.com` and the local `app_server.py` (hit counter, repo cache, Telegram ingest, **admin bot console**).

## Admin console

- URL: `https://ipalore.com/admin`
- Reads `@iFetch_Bot` activity from `/var/lib/ipalore-store-bot/xip/stats.json`
- Auth: `ADMIN_PASSWORD` / `ADMIN_TOKEN` in `/opt/ipalore/secrets/admin.env`
- Event kinds: `DOWNLOAD OK/FAIL`, `DECRYPT OK/FAIL`, `PROXY RETRY`, `TRANSFERRED`, `STORE URL`, `COMMAND`
- Each log row shows `@user · N decrypts`; user list sorts by activity with decrypt counts
- Optional abuse gate on the bot: `STORE_BOT_DECRYPT_LIMIT` + `STORE_BOT_DECRYPT_WINDOW_H` (default 24h)
- Repo catalog: admin can load a public `https` `repo.json` and list apps (name, bundle, version, size). This fetches the JSON only.

```bash
# on VPS
cp Tools/ipalore-site/app_server.py /opt/ipalore/app_server.py
cp Tools/ipalore-site/admin.html /var/www/ipalore/admin.html
systemctl restart ipalore-stats   # or whatever unit runs app_server.py
# Redeploy store-bot (delvek_boot) so new event emitters + rate limit take effect.
```
