# grab-site-files

Download files linked from a public `http` or `https` page.

```bash
python3 Tools/grab-site-files/grab_site_files.py https://example.com/files/
python3 Tools/grab-site-files/grab_site_files.py https://example.com/docs --ext pdf,zip --depth 2 -o ./downloads
python3 Tools/grab-site-files/grab_site_files.py https://example.com/report.pdf -o ./downloads
python3 Tools/grab-site-files/grab_site_files.py https://example.com --dry-run
```

## What it does

- Fetches the start URL
- If that URL is a file, saves it
- If it is HTML, collects links (`a`, `img`, `script`, media tags)
- Downloads same-host files whose extension matches `--ext`
- Follows same-host HTML pages up to `--depth`
- Writes files under `<out>/<host>/...` and a `manifest.json`

Defaults stay polite: `robots.txt` is honored, requests are delayed, and file count / page count / file size are capped.

## Useful flags

| Flag | Meaning |
|---|---|
| `--ext pdf,zip` | Only those extensions |
| `--ext all` | Any non-HTML file |
| `--depth 0` | Only the start page |
| `--any-host` | Allow files on other domains |
| `--save-html` | Also keep crawled pages |
| `--ignore-robots` | Skip `robots.txt` |
| `--dry-run` | Print matching URLs only |

Use it for sites and files you have the right to copy.
