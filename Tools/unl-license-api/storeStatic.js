'use strict';

/**
 * VPS cache for public App Store *static* files only:
 * iTunes listing JSON, mzstatic icons, screenshots.
 *
 * Never fetches IPAs, Commerce bags, or FairPlay payloads.
 */

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { URL } = require('url');

const USER_AGENT =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';

const MAX_IMAGE_BYTES = 8 * 1024 * 1024;
const MAX_JSON_BYTES = 2 * 1024 * 1024;
const MAX_REDIRECTS = 5;

const IMAGE_TYPES = new Set([
  'image/jpeg',
  'image/jpg',
  'image/png',
  'image/webp',
  'image/gif',
  'image/heic',
  'image/heif'
]);

const HOST_OK = [
  /^itunes\.apple\.com$/i,
  /^(is\d+|a\d+|s)\.mzstatic\.com$/i,
  /^(is\d+-ssl|a\d+-ssl|s-ssl)\.mzstatic\.com$/i
];

let rootDir = path.join(__dirname, 'data', 'store-static');

function init({ dir } = {}) {
  if (dir) rootDir = dir;
  fs.mkdirSync(filesDir(), { recursive: true });
  fs.mkdirSync(appsDir(), { recursive: true });
}

function filesDir() {
  return path.join(rootDir, 'files');
}

function appsDir() {
  return path.join(rootDir, 'apps');
}

function assetId(url) {
  return crypto.createHash('sha256').update(String(url || '')).digest('hex');
}

function isBlockedPath(pathname) {
  const p = String(pathname || '').toLowerCase();
  if (p.endsWith('.ipa') || p.endsWith('.pkg') || p.endsWith('.dmg')) return true;
  if (/\.(ipa|pkg|dmg)(\?|$)/i.test(p)) return true;
  return false;
}

function isAllowedUrl(raw) {
  let u;
  try {
    u = new URL(String(raw || ''));
  } catch (_) {
    return false;
  }
  if (u.protocol !== 'https:') return false;
  if (u.username || u.password) return false;
  if (u.port && u.port !== '443') return false;
  const host = u.hostname || '';
  if (!HOST_OK.some((re) => re.test(host))) return false;
  if (isBlockedPath(u.pathname)) return false;
  return true;
}

function sniffContentType(buf, fallback) {
  if (!buf || buf.length < 4) return fallback || 'application/octet-stream';
  if (buf[0] === 0xff && buf[1] === 0xd8) return 'image/jpeg';
  if (buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47) return 'image/png';
  if (buf[0] === 0x47 && buf[1] === 0x49 && buf[2] === 0x46) return 'image/gif';
  if (buf[0] === 0x52 && buf[1] === 0x49 && buf[2] === 0x46 && buf[3] === 0x46) return 'image/webp';
  const head = buf.slice(0, 32).toString('utf8').trim();
  if (head.startsWith('{') || head.startsWith('[')) return 'application/json';
  return fallback || 'application/octet-stream';
}

function kindForType(type) {
  if (IMAGE_TYPES.has(String(type || '').split(';')[0].trim().toLowerCase())) return 'image';
  if (String(type || '').includes('json')) return 'json';
  return 'other';
}

function metaPath(id) {
  return path.join(filesDir(), `${id}.meta.json`);
}

function blobPath(id) {
  return path.join(filesDir(), id);
}

function readMeta(id) {
  try {
    return JSON.parse(fs.readFileSync(metaPath(id), 'utf8'));
  } catch (_) {
    return null;
  }
}

function getStored(id) {
  const key = String(id || '').replace(/[^a-f0-9]/gi, '');
  if (key.length !== 64) return null;
  const meta = readMeta(key);
  const file = blobPath(key);
  if (!meta || !fs.existsSync(file)) return null;
  return { id: key, meta, path: file };
}

async function fetchAllowed(url, { timeoutMs = 12000, maxBytes = MAX_IMAGE_BYTES } = {}) {
  let current = String(url || '');
  for (let hop = 0; hop <= MAX_REDIRECTS; hop += 1) {
    if (!isAllowedUrl(current)) {
      const err = new Error('host_not_allowed');
      err.code = 'host_not_allowed';
      throw err;
    }
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), timeoutMs);
    try {
      const res = await fetch(current, {
        method: 'GET',
        redirect: 'manual',
        signal: ctrl.signal,
        headers: {
          Accept: 'image/*,application/json;q=0.9,*/*;q=0.1',
          'User-Agent': USER_AGENT
        }
      });
      if ([301, 302, 303, 307, 308].includes(res.status)) {
        const loc = res.headers.get('location');
        if (!loc) {
          const err = new Error('redirect_without_location');
          err.code = 'bad_redirect';
          throw err;
        }
        current = new URL(loc, current).href;
        continue;
      }
      if (!res.ok) {
        const err = new Error(`http_${res.status}`);
        err.status = res.status;
        throw err;
      }
      const rawType = String(res.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
      const lenHeader = Number(res.headers.get('content-length') || 0);
      if (lenHeader && lenHeader > maxBytes) {
        const err = new Error('too_large');
        err.code = 'too_large';
        throw err;
      }
      const buf = Buffer.from(await res.arrayBuffer());
      if (buf.length > maxBytes) {
        const err = new Error('too_large');
        err.code = 'too_large';
        throw err;
      }
      const type = sniffContentType(buf, rawType);
      const kind = kindForType(type);
      if (kind === 'other') {
        const err = new Error('unsupported_type');
        err.code = 'unsupported_type';
        throw err;
      }
      if (kind === 'json' && buf.length > MAX_JSON_BYTES) {
        const err = new Error('too_large');
        err.code = 'too_large';
        throw err;
      }
      return { url: current, bytes: buf, contentType: type, kind };
    } finally {
      clearTimeout(timer);
    }
  }
  const err = new Error('too_many_redirects');
  err.code = 'too_many_redirects';
  throw err;
}

async function cacheUrl(url, { timeoutMs, maxBytes } = {}) {
  if (!isAllowedUrl(url)) return null;
  const id = assetId(url);
  const existing = getStored(id);
  if (existing) return { id, contentType: existing.meta.contentType, cached: true };
  const fetched = await fetchAllowed(url, { timeoutMs, maxBytes });
  fs.mkdirSync(filesDir(), { recursive: true });
  const tmp = blobPath(id) + '.tmp';
  fs.writeFileSync(tmp, fetched.bytes);
  fs.renameSync(tmp, blobPath(id));
  const meta = {
    id,
    sourceUrl: String(url),
    finalUrl: fetched.url,
    contentType: fetched.contentType,
    kind: fetched.kind,
    bytes: fetched.bytes.length,
    cachedAt: new Date().toISOString()
  };
  fs.writeFileSync(metaPath(id), JSON.stringify(meta));
  return { id, contentType: fetched.contentType, cached: false };
}

function staticPath(id) {
  return `/v1/store/static/${id}`;
}

async function cacheOne(url) {
  try {
    const hit = await cacheUrl(url);
    return hit ? staticPath(hit.id) : null;
  } catch (_) {
    return null;
  }
}

function persistApp(app) {
  const adam = String((app && (app.trackId || app.adamId)) || '').trim();
  if (!adam) return;
  try {
    fs.mkdirSync(appsDir(), { recursive: true });
    const dest = path.join(appsDir(), `${adam}.json`);
    const tmp = dest + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify({
      cachedAt: new Date().toISOString(),
      app
    }));
    fs.renameSync(tmp, dest);
  } catch (_) {}
}

function readCachedApp(adamId) {
  const adam = String(adamId || '').replace(/[^\d]/g, '');
  if (!adam) return null;
  try {
    const parsed = JSON.parse(fs.readFileSync(path.join(appsDir(), `${adam}.json`), 'utf8'));
    return parsed && parsed.app ? parsed.app : null;
  } catch (_) {
    return null;
  }
}

async function hydrateApp(app, { includeScreenshots = false } = {}) {
  if (!app || typeof app !== 'object') return app;
  const icon = app.artworkUrl512 || app.artworkUrl100 || app.artworkUrl60 || '';
  const jobs = [];
  if (icon) {
    jobs.push(cacheOne(icon).then((p) => {
      if (p) app.artworkUrl512Static = p;
    }));
  }
  if (includeScreenshots && Array.isArray(app.screenshotUrls)) {
    jobs.push(Promise.all(app.screenshotUrls.slice(0, 12).map((u) => cacheOne(u))).then((paths) => {
      const ok = paths.filter(Boolean);
      if (ok.length) app.screenshotUrlsStatic = ok;
    }));
  }
  await Promise.all(jobs);
  persistApp(app);
  return app;
}

async function hydrateApps(items, opts) {
  const rows = Array.isArray(items) ? items : [];
  await Promise.all(rows.map((app) => hydrateApp(app, opts)));
  return rows;
}

function sendStored(res, id) {
  const stored = getStored(id);
  if (!stored) return false;
  res.setHeader('Content-Type', stored.meta.contentType || 'application/octet-stream');
  res.setHeader('Cache-Control', 'public, max-age=86400');
  res.setHeader('X-Store-Static', stored.meta.kind || 'file');
  fs.createReadStream(stored.path).pipe(res);
  return true;
}

module.exports = {
  init,
  isAllowedUrl,
  isBlockedPath,
  assetId,
  cacheUrl,
  getStored,
  sendStored,
  hydrateApp,
  hydrateApps,
  persistApp,
  readCachedApp,
  staticPath
};
