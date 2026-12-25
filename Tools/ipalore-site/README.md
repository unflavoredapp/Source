# FairDump site + API

Static pages for `fairdump.com` and the local `app_server.py` (hit counter, repo cache, Telegram ingest, **admin bot console**).

## Admin console

- URL: `https://fairdump.com/admin`
- Reads `@FairDumpBot` activity from `/var/lib/ipalore-store-bot/xip/stats.json`
- Reads phone worker check-ins from `/opt/unl-license-api/data/licenses.json` (override with `IPALORE_LICENSE_DB` or `UNL_DATA_DIR`). The stats process needs read access to that file.
- Auth: `ADMIN_PASSWORD` / `ADMIN_TOKEN` in `/opt/ipalore/secrets/admin.env`
- Event kinds: `DOWNLOAD OK/FAIL`, `DECRYPT OK/FAIL`, `WEB DECRYPT`, `WEB DOWNLOAD`, `WEB DECRYPT FAIL`, `PROXY RETRY`, `TRANSFERRED`, `STORE URL`, `COMMAND`
- Web decrypt logs show the signed-in Telegram user when the website queued the job, plus the visitor IP and browser. A download keeps the user who queued that job and records the IP that fetched the IPA. Direct hits on `/v1/web/decrypt` are logged as direct, with IP only.
- The admin **Web decrypts** panel lists every stored website decrypt job, including jobs from before request logging started. Older jobs show the caller IP when the license store recorded one. The panel refreshes with the admin page.
- Each log row shows `@user · N decrypts` and, when the event has a lore code, the phone’s online/armed/busy/link/app state/battery/disk
- User list and profile show the same phone check-in for associated license codes
- Home also lists every phone that has checked in, with online/armed/busy counts, seconds since the last beat, device model, iOS version, and open decrypt jobs
- Phone filters: offline, busy, battery at or below 20%, free disk under 1024 MB. Log filters: downloads, decrypts, failures, proxy retries, phone
- Ping, wake, and cancel go to the license API at `UNL_API_BASE` (default `http://127.0.0.1:3010`) with `UNL_ADMIN_TOKEN`. The website admin password stays separate from that token
- The console refreshes every 15 seconds while it is open
- Repo catalog loads a public https `repo.json` and lists apps. The fetch allows public addresses only
- Each signed-in user gets 15 decrypts and 4 GB every 24 hours. Guests get 1 decrypt every 24 hours. Staff and admin stay unlimited. The bot uses the same signed-in limits (`STORE_BOT_DECRYPT_LIMIT`, `STORE_BOT_DECRYPT_BYTES`, `STORE_BOT_DECRYPT_WINDOW_H`).

Public pages: `/` search and recent updates, `/apps` category browse, `/app?id=` detail with download, `/request` decrypt requests, `/library` personal library, `/dylibs` dylib library, and `/login`. `/dylibs` loads `dylib-library.js`, which imports `dylibs.json`, a JSON file chosen on the page, or an https JSON URL, and lists `.dylib` download links from that JSON. Inside an app, dylibs from a repo are listed as sets named the way that source named them, such as Vitrine. Each repo repeats that list, and clicking a set opens a dropdown of its dylibs. On an app page, Tweak it sits under Need a Patch and repackages the decrypted IPA with the acquired dylibs stored for that app name or bundle ID. `/dylibs.json` is built from the patch files in `IPALORE_PATCH_HELP`. `/dylibs` uses the same site header and footer as the other FairDump pages. Nginx should send `/dylibs` to `dylibs.html`, and proxy `/dylibs.json` plus `/dylibs/*.dylib` to `app_server.py`. `/api/apps` includes App Store genre, seller, rating, and screenshots. `/login` signs in with @FairDumpBot: the site issues a one-time `start=login_` link, the bot confirms the Telegram account, and the page stores the session. After that, Settings can save a password for the same account. A guest can download a version that is already decrypted. If that version is not decrypted, the guest can start 1 decrypt every 24 hours. Signed-in decrypts use the account quota.

```bash
# on VPS
cp Tools/ipalore-site/app_server.py /opt/ipalore/app_server.py
cp Tools/ipalore-site/admin.html Tools/ipalore-site/index.html Tools/ipalore-site/apps.html Tools/ipalore-site/app.html Tools/ipalore-site/decrypted.html Tools/ipalore-site/dylibs.html Tools/ipalore-site/dylib-library.js Tools/ipalore-site/store.css Tools/ipalore-site/store.js /var/www/ipalore/
systemctl restart ipalore-stats   # or whatever unit runs app_server.py
# Redeploy store-bot (delvek_boot) so new event emitters + rate limit take effect.
```
