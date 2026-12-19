# ipaLore site + API

Static pages for `ipalore.com` and the local `app_server.py` (hit counter, repo cache, Telegram ingest, **admin bot console**).

## Admin console

- URL: `https://ipalore.com/admin`
- Reads `@iFetch_Bot` activity from `/var/lib/ipalore-store-bot/xip/stats.json`
- Reads phone worker check-ins from `/opt/unl-license-api/data/licenses.json` (override with `IPALORE_LICENSE_DB` or `UNL_DATA_DIR`). The stats process needs read access to that file.
- Auth: `ADMIN_PASSWORD` / `ADMIN_TOKEN` in `/opt/ipalore/secrets/admin.env`
- Event kinds: `DOWNLOAD OK/FAIL`, `DECRYPT OK/FAIL`, `PROXY RETRY`, `TRANSFERRED`, `STORE URL`, `COMMAND`
- Each log row shows `@user · N decrypts` and, when the event has a lore code, the phone’s online/armed/busy/link/app state/battery/disk
- User list and profile show the same phone check-in for associated license codes
- Home also lists every phone that has checked in, with online/armed/busy counts, seconds since the last beat, device model, iOS version, and open decrypt jobs
- Phone filters: offline, busy, battery at or below 20%, free disk under 1024 MB. Log filters: downloads, decrypts, failures, proxy retries, phone
- Ping, wake, and cancel go to the license API at `UNL_API_BASE` (default `http://127.0.0.1:3010`) with `UNL_ADMIN_TOKEN`. The website admin password stays separate from that token
- The console refreshes every 15 seconds while it is open
- Optional abuse gate on the bot: `STORE_BOT_DECRYPT_LIMIT` + `STORE_BOT_DECRYPT_WINDOW_H` (default 24h)
- Repo catalog: admin can load a public `https` `repo.json` and list apps (name, bundle, version, size). This fetches the JSON only.

```bash
# on VPS
cp Tools/ipalore-site/app_server.py /opt/ipalore/app_server.py
cp Tools/ipalore-site/admin.html /var/www/ipalore/admin.html
systemctl restart ipalore-stats   # or whatever unit runs app_server.py
# Redeploy store-bot (delvek_boot) so new event emitters + rate limit take effect.
```
