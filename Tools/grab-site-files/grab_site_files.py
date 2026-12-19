#!/usr/bin/env python3
"""Download files linked from a public website.

Give it a page URL (or a direct file URL). It fetches the page, collects
same-host links, and saves matching files under an output directory.

Examples:
  python3 grab_site_files.py https://example.com/files/
  python3 grab_site_files.py https://example.com/docs --ext pdf,zip --depth 2
  python3 grab_site_files.py https://example.com/report.pdf -o ./downloads
  python3 grab_site_files.py https://example.com --dry-run
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import posixpath
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import urllib.robotparser
from html.parser import HTMLParser
from typing import Iterable

DEFAULT_USER_AGENT = "grab-site-files/1.0 (+https://github.com/unflavoredapp/Source)"
HTML_TYPES = {"text/html", "application/xhtml+xml"}
PAGE_EXTENSIONS = {".html", ".htm", ".xhtml", ".php", ".asp", ".aspx", ".jsp", ".cgi"}
SKIP_SCHEMES = {"mailto", "javascript", "data", "tel", "sms", "blob"}
DEFAULT_EXTS = (
    "pdf,zip,gz,tgz,bz2,7z,rar,tar,"
    "png,jpg,jpeg,gif,webp,svg,ico,"
    "mp3,mp4,wav,webm,mov,"
    "txt,csv,json,xml,md,"
    "doc,docx,xls,xlsx,ppt,pptx,"
    "dmg,pkg,deb,rpm,apk"
)


class LinkCollector(HTMLParser):
    """Collect href/src URLs from an HTML document."""

    ATTRS = {
        "a": "href",
        "link": "href",
        "img": "src",
        "script": "src",
        "source": "src",
        "video": "src",
        "audio": "src",
        "iframe": "src",
        "embed": "src",
    }

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.links: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attr = self.ATTRS.get(tag)
        if not attr:
            return
        for key, value in attrs:
            if key == attr and value:
                self.links.append(value.strip())
                return


def parse_exts(raw: str | None) -> set[str] | None:
    """Return a set of dotted lowercase extensions, or None to mean any file."""
    if raw is None:
        return None
    text = raw.strip()
    if text == "*" or text.lower() == "all":
        return None
    exts: set[str] = set()
    for part in text.split(","):
        item = part.strip().lower()
        if not item:
            continue
        if not item.startswith("."):
            item = "." + item
        exts.add(item)
    return exts


def normalize_url(url: str) -> str:
    parsed = urllib.parse.urlsplit(url.strip())
    if parsed.scheme not in {"http", "https"}:
        raise ValueError(f"only http and https URLs are supported: {url}")
    if not parsed.netloc:
        raise ValueError(f"URL is missing a host: {url}")
    path = parsed.path or "/"
    cleaned = urllib.parse.urlunsplit(
        (parsed.scheme, parsed.netloc.lower(), path, parsed.query, "")
    )
    return cleaned


def host_of(url: str) -> str:
    return urllib.parse.urlsplit(url).netloc.lower()


def extension_of(url: str) -> str:
    path = urllib.parse.urlsplit(url).path
    name = posixpath.basename(path)
    _, ext = posixpath.splitext(name)
    return ext.lower()


def looks_like_page(url: str, content_type: str | None = None) -> bool:
    if content_type:
        mime = content_type.split(";", 1)[0].strip().lower()
        if mime in HTML_TYPES:
            return True
        if mime and mime not in {"application/octet-stream", "binary/octet-stream"}:
            return False
    path = urllib.parse.urlsplit(url).path
    if path.endswith("/") or path == "":
        return True
    ext = extension_of(url)
    return ext in PAGE_EXTENSIONS or ext == ""


def matches_ext(url: str, exts: set[str] | None) -> bool:
    if exts is None:
        return True
    ext = extension_of(url)
    return ext in exts


def safe_relpath(url: str) -> str:
    """Map a URL onto a relative filesystem path with no parent traversal."""
    parsed = urllib.parse.urlsplit(url)
    host = parsed.netloc.lower().replace(":", "_")
    raw_path = urllib.parse.unquote(parsed.path or "/")
    parts: list[str] = []
    for piece in raw_path.split("/"):
        if piece in {"", "."}:
            continue
        if piece == "..":
            continue
        cleaned = re.sub(r"[^A-Za-z0-9._+-]+", "_", piece).strip("._")
        parts.append(cleaned or "_")
    if not parts or raw_path.endswith("/"):
        parts.append("index.html")
    if parsed.query:
        digest = hashlib.sha256(parsed.query.encode("utf-8")).hexdigest()[:10]
        stem, ext = posixpath.splitext(parts[-1])
        parts[-1] = f"{stem}_{digest}{ext}"
    return os.path.join(host, *parts)


def resolve_link(base: str, href: str) -> str | None:
    href = href.strip()
    if not href or href.startswith("#"):
        return None
    parsed = urllib.parse.urlsplit(href)
    if parsed.scheme.lower() in SKIP_SCHEMES:
        return None
    joined = urllib.parse.urljoin(base, href)
    try:
        return normalize_url(joined)
    except ValueError:
        return None


class Fetcher:
    def __init__(
        self,
        user_agent: str,
        timeout: float,
        delay: float,
        respect_robots: bool,
    ) -> None:
        self.user_agent = user_agent
        self.timeout = timeout
        self.delay = delay
        self.respect_robots = respect_robots
        self._last_request = 0.0
        self._robots: dict[str, urllib.robotparser.RobotFileParser | None] = {}

    def _wait(self) -> None:
        if self.delay <= 0:
            return
        elapsed = time.monotonic() - self._last_request
        if elapsed < self.delay:
            time.sleep(self.delay - elapsed)

    def _robots_for(self, url: str) -> urllib.robotparser.RobotFileParser | None:
        host = host_of(url)
        if host in self._robots:
            return self._robots[host]
        parsed = urllib.parse.urlsplit(url)
        robots_url = f"{parsed.scheme}://{parsed.netloc}/robots.txt"
        rp = urllib.robotparser.RobotFileParser()
        rp.set_url(robots_url)
        try:
            self._wait()
            req = urllib.request.Request(
                robots_url, headers={"User-Agent": self.user_agent}
            )
            with urllib.request.urlopen(req, timeout=self.timeout) as resp:
                body = resp.read(256_000).decode("utf-8", errors="replace")
            self._last_request = time.monotonic()
            rp.parse(body.splitlines())
            self._robots[host] = rp
            return rp
        except (urllib.error.URLError, TimeoutError, ValueError):
            self._last_request = time.monotonic()
            self._robots[host] = None
            return None

    def allowed(self, url: str) -> bool:
        if not self.respect_robots:
            return True
        rp = self._robots_for(url)
        if rp is None:
            return True
        return rp.can_fetch(self.user_agent, url)

    def open(self, url: str) -> tuple[urllib.response.addinfourl, str]:
        if not self.allowed(url):
            raise PermissionError(f"robots.txt disallows {url}")
        self._wait()
        req = urllib.request.Request(
            url,
            headers={
                "User-Agent": self.user_agent,
                "Accept": "*/*",
            },
        )
        try:
            resp = urllib.request.urlopen(req, timeout=self.timeout)
        finally:
            self._last_request = time.monotonic()
        final = normalize_url(resp.geturl())
        return resp, final


def content_type_of(resp: urllib.response.addinfourl) -> str:
    return (resp.headers.get("Content-Type") or "").split(";", 1)[0].strip().lower()


def content_length_of(resp: urllib.response.addinfourl) -> int | None:
    raw = resp.headers.get("Content-Length")
    if raw is None:
        return None
    try:
        return int(raw)
    except ValueError:
        return None


def extract_links(html: str, base: str) -> list[str]:
    parser = LinkCollector()
    try:
        parser.feed(html)
        parser.close()
    except Exception:
        pass
    out: list[str] = []
    seen: set[str] = set()
    for href in parser.links:
        resolved = resolve_link(base, href)
        if resolved and resolved not in seen:
            seen.add(resolved)
            out.append(resolved)
    return out


def download_file(
    fetcher: Fetcher,
    url: str,
    dest: str,
    max_bytes: int,
    dry_run: bool,
) -> dict:
    record = {"url": url, "path": dest, "status": "pending", "bytes": 0}
    if dry_run:
        record["status"] = "dry-run"
        return record

    os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
    tmp = dest + ".part"
    try:
        resp, final = fetcher.open(url)
    except PermissionError as exc:
        record["status"] = "blocked"
        record["error"] = str(exc)
        return record
    except urllib.error.HTTPError as exc:
        record["status"] = "error"
        record["error"] = f"HTTP {exc.code}"
        return record
    except (urllib.error.URLError, TimeoutError, ValueError) as exc:
        record["status"] = "error"
        record["error"] = str(exc)
        return record

    with resp:
        length = content_length_of(resp)
        if length is not None and length > max_bytes:
            record["status"] = "skipped"
            record["error"] = f"larger than --max-bytes ({length} > {max_bytes})"
            return record
        if os.path.exists(dest) and length is not None and os.path.getsize(dest) == length:
            record["status"] = "exists"
            record["bytes"] = length
            record["url"] = final
            return record

        written = 0
        try:
            with open(tmp, "wb") as fh:
                while True:
                    chunk = resp.read(64 * 1024)
                    if not chunk:
                        break
                    written += len(chunk)
                    if written > max_bytes:
                        raise ValueError(
                            f"exceeded --max-bytes ({max_bytes}) while downloading"
                        )
                    fh.write(chunk)
        except Exception as exc:
            if os.path.exists(tmp):
                os.remove(tmp)
            record["status"] = "error"
            record["error"] = str(exc)
            return record

    os.replace(tmp, dest)
    record["status"] = "saved"
    record["bytes"] = written
    record["url"] = final
    return record


def crawl(
    start_url: str,
    out_dir: str,
    exts: set[str] | None,
    depth: int,
    max_files: int,
    max_pages: int,
    max_bytes: int,
    same_host: bool,
    save_html: bool,
    dry_run: bool,
    fetcher: Fetcher,
) -> dict:
    start = normalize_url(start_url)
    start_host = host_of(start)
    pages_seen: set[str] = set()
    files_seen: set[str] = set()
    queue: list[tuple[str, int]] = [(start, 0)]
    results: list[dict] = []
    pages_fetched = 0

    def host_ok(url: str) -> bool:
        return (not same_host) or host_of(url) == start_host

    while queue and len(files_seen) < max_files:
        url, level = queue.pop(0)
        if url in pages_seen or url in files_seen:
            continue
        if not host_ok(url):
            continue

        # Direct file URL, or a candidate that is not an HTML page.
        if url != start and not looks_like_page(url) and matches_ext(url, exts):
            files_seen.add(url)
            dest = os.path.join(out_dir, safe_relpath(url))
            print(f"file  {url}", file=sys.stderr)
            results.append(download_file(fetcher, url, dest, max_bytes, dry_run))
            continue

        if pages_fetched >= max_pages:
            continue

        try:
            resp, final = fetcher.open(url)
        except PermissionError as exc:
            results.append({"url": url, "status": "blocked", "error": str(exc)})
            pages_seen.add(url)
            continue
        except urllib.error.HTTPError as exc:
            results.append({"url": url, "status": "error", "error": f"HTTP {exc.code}"})
            pages_seen.add(url)
            continue
        except (urllib.error.URLError, TimeoutError, ValueError) as exc:
            results.append({"url": url, "status": "error", "error": str(exc)})
            pages_seen.add(url)
            continue

        pages_seen.add(url)
        pages_seen.add(final)
        pages_fetched += 1

        with resp:
            ctype = content_type_of(resp)
            is_page = looks_like_page(final, ctype)
            if not is_page:
                # Start URL (or a page-looking URL) turned out to be a file.
                if matches_ext(final, exts) or url == start:
                    files_seen.add(final)
                    dest = os.path.join(out_dir, safe_relpath(final))
                    # Body is already open; save it here instead of re-fetching.
                    if dry_run:
                        results.append(
                            {"url": final, "path": dest, "status": "dry-run", "bytes": 0}
                        )
                    else:
                        os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
                        written = 0
                        tmp = dest + ".part"
                        try:
                            with open(tmp, "wb") as fh:
                                while True:
                                    chunk = resp.read(64 * 1024)
                                    if not chunk:
                                        break
                                    written += len(chunk)
                                    if written > max_bytes:
                                        raise ValueError(
                                            f"exceeded --max-bytes ({max_bytes})"
                                        )
                                    fh.write(chunk)
                            os.replace(tmp, dest)
                            results.append(
                                {
                                    "url": final,
                                    "path": dest,
                                    "status": "saved",
                                    "bytes": written,
                                }
                            )
                        except Exception as exc:
                            if os.path.exists(tmp):
                                os.remove(tmp)
                            results.append(
                                {
                                    "url": final,
                                    "path": dest,
                                    "status": "error",
                                    "error": str(exc),
                                }
                            )
                continue

            raw = resp.read(2_000_000)
            html = raw.decode("utf-8", errors="replace")

        if save_html:
            dest = os.path.join(out_dir, safe_relpath(final))
            if not dry_run:
                os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
                with open(dest, "w", encoding="utf-8") as fh:
                    fh.write(html)
            results.append(
                {
                    "url": final,
                    "path": dest,
                    "status": "saved-html" if not dry_run else "dry-run",
                    "bytes": len(html.encode("utf-8")),
                }
            )

        print(f"page  {final}", file=sys.stderr)
        for link in extract_links(html, final):
            if not host_ok(link):
                continue
            if looks_like_page(link):
                if level < depth and link not in pages_seen:
                    queue.append((link, level + 1))
                continue
            if matches_ext(link, exts) and link not in files_seen:
                if len(files_seen) >= max_files:
                    break
                files_seen.add(link)
                dest = os.path.join(out_dir, safe_relpath(link))
                print(f"file  {link}", file=sys.stderr)
                results.append(download_file(fetcher, link, dest, max_bytes, dry_run))

    saved = [r for r in results if r.get("status") in {"saved", "saved-html", "exists"}]
    summary = {
        "start": start,
        "out": os.path.abspath(out_dir),
        "pages": pages_fetched,
        "files": len(files_seen),
        "saved": len(saved),
        "results": results,
    }
    return summary


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="Download files linked from a public http(s) website.",
    )
    p.add_argument("url", help="page URL or direct file URL")
    p.add_argument(
        "-o",
        "--out",
        default="grabbed",
        help="output directory (default: ./grabbed)",
    )
    p.add_argument(
        "--ext",
        default=DEFAULT_EXTS,
        help="comma-separated extensions to keep, or 'all' (default: common file types)",
    )
    p.add_argument(
        "--depth",
        type=int,
        default=1,
        help="how many same-host HTML hops to follow (default: 1)",
    )
    p.add_argument(
        "--max-files",
        type=int,
        default=200,
        help="maximum files to download (default: 200)",
    )
    p.add_argument(
        "--max-pages",
        type=int,
        default=50,
        help="maximum HTML pages to fetch (default: 50)",
    )
    p.add_argument(
        "--max-bytes",
        type=int,
        default=100 * 1024 * 1024,
        help="per-file size cap in bytes (default: 100 MiB)",
    )
    p.add_argument(
        "--delay",
        type=float,
        default=0.25,
        help="seconds to wait between requests (default: 0.25)",
    )
    p.add_argument(
        "--timeout",
        type=float,
        default=30.0,
        help="HTTP timeout in seconds (default: 30)",
    )
    p.add_argument(
        "--any-host",
        action="store_true",
        help="also download files hosted on other domains",
    )
    p.add_argument(
        "--save-html",
        action="store_true",
        help="also save crawled HTML pages",
    )
    p.add_argument(
        "--ignore-robots",
        action="store_true",
        help="do not consult robots.txt",
    )
    p.add_argument(
        "--user-agent",
        default=DEFAULT_USER_AGENT,
        help="User-Agent header",
    )
    p.add_argument(
        "--dry-run",
        action="store_true",
        help="list files that would be downloaded without saving them",
    )
    p.add_argument(
        "--manifest",
        default="",
        help="write a JSON summary to this path (default: <out>/manifest.json)",
    )
    return p


def main(argv: Iterable[str] | None = None) -> int:
    args = build_parser().parse_args(list(argv) if argv is not None else None)
    try:
        start = normalize_url(args.url)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    if args.depth < 0 or args.max_files < 1 or args.max_pages < 1 or args.max_bytes < 1:
        print("error: depth must be >= 0 and limits must be >= 1", file=sys.stderr)
        return 2

    exts = parse_exts(args.ext)
    fetcher = Fetcher(
        user_agent=args.user_agent,
        timeout=args.timeout,
        delay=max(0.0, args.delay),
        respect_robots=not args.ignore_robots,
    )
    if not args.dry_run:
        os.makedirs(args.out, exist_ok=True)

    summary = crawl(
        start_url=start,
        out_dir=args.out,
        exts=exts,
        depth=args.depth,
        max_files=args.max_files,
        max_pages=args.max_pages,
        max_bytes=args.max_bytes,
        same_host=not args.any_host,
        save_html=args.save_html,
        dry_run=args.dry_run,
        fetcher=fetcher,
    )

    manifest = args.manifest or os.path.join(args.out, "manifest.json")
    if not args.dry_run:
        os.makedirs(os.path.dirname(os.path.abspath(manifest)) or ".", exist_ok=True)
        with open(manifest, "w", encoding="utf-8") as fh:
            json.dump(summary, fh, indent=2)
            fh.write("\n")

    errors = [r for r in summary["results"] if r.get("status") in {"error", "blocked"}]
    print(
        f"done  pages={summary['pages']} files={summary['files']} "
        f"saved={summary['saved']} errors={len(errors)} out={summary['out']}",
        file=sys.stderr,
    )
    if args.dry_run:
        for row in summary["results"]:
            if row.get("status") == "dry-run":
                print(row.get("url", ""))
    return 1 if errors and summary["saved"] == 0 else 0


if __name__ == "__main__":
    sys.exit(main())
