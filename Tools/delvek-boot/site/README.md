# DELvEK.net `/boot` (Hostinger)

Upload everything in this `boot/` folder to Hostinger so these URLs work:

- https://delvek.net/boot/
- https://delvek.net/boot/install.sh
- https://delvek.net/boot/delvek-boot.zip
- https://delvek.net/boot/latest.json

Rebuild with:

```bash
python3 Tools/delvek-boot/build_zip.py
```

Then sync `boot/` → Hostinger `public_html/boot/`. The VPS already serves the same files at https://airshare.lol/boot/ after `pm2 restart unl-license-api`.
