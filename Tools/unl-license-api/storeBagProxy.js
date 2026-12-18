'use strict';

/**
 * Store bag / buyProduct opaque proxy (ipalore.com).
 *
 * Phone builds + SAP/AMD-signs the request locally, then POSTs the finished
 * HTTP call here. We forward from the VPS egress IP so DownloadDispatch /
 * buyProduct 403s that burned the phone IP can recover.
 *
 * Request JSON:
 *   { url, method?, headers?, bodyBase64?, followRedirects?, code? }
 * Response JSON:
 *   { ok, status, headers, bodyBase64, bytes, proxiedHost, finalUrl, hops }
 *
 * Auth: X-IL-Code (legacy lore / AS / DB / UnL headers also accepted).
 */

const http = require('http');
const https = require('https');
const { URL } = require('url');

const DEFAULT_UA =
  'Configurator/2.21 (Macintosh; OS X 15.2; 24C5089c) AppleWebKit/0620.1.16.11.6';
const MAX_BODY = 2 * 1024 * 1024;
const MAX_REDIRECTS = 5;
const UPSTREAM_TIMEOUT_MS = 28000;

/** Exact hosts we always allow. */
const ALLOWED_HOSTS = new Set([
  'itunes.apple.com',
  'init.itunes.apple.com',
  'buy.itunes.apple.com',
  'se.itunes.apple.com',
  'pd.itunes.apple.com',
  'downloaddispatch.itunes.apple.com',
  'auth.itunes.apple.com',
  'amp-api.apps.apple.com',
  'amp-api-edge.apps.apple.com',
  'apps.apple.com',
]);

/** Suffix allowlist (still re-checked per redirect hop). */
const ALLOWED_HOST_SUFFIXES = [
  '.itunes.apple.com',
  '.cdn-apple.com',
  '.mzstatic.com',
];

/**
 * Commerce / bag paths we will proxy. Anything else on an allowed host is
 * rejected so this cannot become a general open proxy.
 */
const ALLOWED_PATH_PREFIXES = [
  '/WebObjects/DownloadDispatch.woa/wa/ent/download',
  '/WebObjects/MZFinance.woa/wa/buyProduct',
  '/WebObjects/MZBuy.woa/wa/buyProduct',
  '/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct',
  '/WebObjects/MZFinance.woa/wa/authenticate',
  '/r/redownload',
  '/up/updateProduct',
  '/up/backgroundUpdateProduct',
  '/ent/download',
  '/bag.xml',
  '/auth/v1/native',
];

const HOP_BY_HOP = new Set([
  'connection',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailers',
  'transfer-encoding',
  'upgrade',
  'host',
  'content-length',
  'accept-encoding',
]);

/** Soft rate limit: skip DB writes when a code proxies more than N/min. */
const eventBudget = new Map();
const EVENT_BUDGET_PER_MIN = 12;

function isBuyHost(host) {
  const h = String(host || '').toLowerCase();
  if (h === 'buy.itunes.apple.com') return true;
  if (!h.startsWith('p') || !h.endsWith('-buy.itunes.apple.com')) return false;
  const digits = h.slice(1, -('-buy.itunes.apple.com'.length));
  return digits.length > 0 && /^[0-9]+$/.test(digits);
}

function hostAllowed(host) {
  const h = String(host || '').toLowerCase();
  if (!h) return false;
  if (ALLOWED_HOSTS.has(h)) return true;
  if (isBuyHost(h)) return true;
  return ALLOWED_HOST_SUFFIXES.some((suffix) => h.endsWith(suffix));
}

function pathAllowed(pathname) {
  const p = String(pathname || '');
  if (!p || p.includes('..') || /%2f|%5c/i.test(p)) return false;
  return ALLOWED_PATH_PREFIXES.some((prefix) => p === prefix || p.startsWith(prefix + '/') || p.startsWith(prefix + '?'));
}

function filterHeaders(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const [key, value] of Object.entries(raw)) {
    if (value == null) continue;
    const k = String(key);
    const lower = k.toLowerCase();
    if (HOP_BY_HOP.has(lower)) continue;
    if (/^x-(il|lore|db|as|unl|ms)-/i.test(k)) continue;
    if (/^x-airshare-/i.test(k)) continue;
    if (Array.isArray(value)) {
      out[k] = value.map(String).join(', ');
    } else {
      out[k] = String(value);
    }
  }
  if (!Object.keys(out).some((k) => k.toLowerCase() === 'user-agent')) {
    out['User-Agent'] = DEFAULT_UA;
  }
  return out;
}

function headerGet(headers, name) {
  if (!headers) return '';
  const want = name.toLowerCase();
  for (const [k, v] of Object.entries(headers)) {
    if (String(k).toLowerCase() === want) {
      return Array.isArray(v) ? String(v[0] || '') : String(v || '');
    }
  }
  return '';
}

function mergeCookie(existing, setCookie) {
  const jar = new Map();
  const ingest = (raw) => {
    String(raw || '')
      .split(';')
      .map((p) => p.trim())
      .filter(Boolean)
      .forEach((pair, idx) => {
        if (idx > 0) return; // only name=value of each Set-Cookie
        const eq = pair.indexOf('=');
        if (eq <= 0) return;
        const name = pair.slice(0, eq).trim();
        const value = pair.slice(eq + 1).trim();
        if (!name) return;
        jar.set(name, value);
      });
  };
  // Existing Cookie header may have several pairs.
  String(existing || '')
    .split(';')
    .map((p) => p.trim())
    .filter(Boolean)
    .forEach((pair) => {
      const eq = pair.indexOf('=');
      if (eq <= 0) return;
      jar.set(pair.slice(0, eq).trim(), pair.slice(eq + 1).trim());
    });
  const cookies = Array.isArray(setCookie) ? setCookie : setCookie ? [setCookie] : [];
  for (const c of cookies) ingest(c);
  if (jar.size === 0) return existing || '';
  return [...jar.entries()].map(([k, v]) => `${k}=${v}`).join('; ');
}

function forwardOnce(target, method, headers, body, timeoutMs) {
  return new Promise((resolve, reject) => {
    const lib = target.protocol === 'https:' ? https : http;
    const req = lib.request(
      {
        protocol: target.protocol,
        hostname: target.hostname,
        port: target.port || (target.protocol === 'https:' ? 443 : 80),
        path: target.pathname + target.search,
        method,
        headers,
        timeout: timeoutMs || UPSTREAM_TIMEOUT_MS,
        servername: target.hostname,
      },
      (upRes) => {
        const chunks = [];
        upRes.on('data', (c) => chunks.push(c));
        upRes.on('end', () => {
          resolve({
            status: upRes.statusCode || 502,
            headers: upRes.headers || {},
            body: Buffer.concat(chunks),
          });
        });
      }
    );
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.on('error', reject);
    if (body && body.length) req.write(body);
    req.end();
  });
}

async function forwardWithRedirects(startUrl, method, headers, body, { followRedirects = true } = {}) {
  let current = startUrl;
  let activeMethod = method;
  let activeBody = body;
  let activeHeaders = { ...headers };
  const hops = [];

  for (let i = 0; i <= MAX_REDIRECTS; i += 1) {
    if (!hostAllowed(current.hostname)) {
      const err = new Error(`redirect_host_blocked:${current.hostname}`);
      err.code = 'host_not_allowed';
      throw err;
    }
    // Path gate only on the first hop — Apple may redirect to CDN paths we
    // don't list. Host gate still applies every hop.
    if (i === 0 && !pathAllowed(current.pathname)) {
      const err = new Error(`path_not_allowed:${current.pathname}`);
      err.code = 'path_not_allowed';
      throw err;
    }

    const result = await forwardOnce(current, activeMethod, activeHeaders, activeBody);
    hops.push({ host: current.hostname, status: result.status, path: current.pathname });

    const redirect = [301, 302, 303, 307, 308].includes(result.status);
    if (!followRedirects || !redirect || i === MAX_REDIRECTS) {
      return { ...result, finalUrl: current.toString(), hops };
    }

    const location = headerGet(result.headers, 'location');
    if (!location) {
      return { ...result, finalUrl: current.toString(), hops };
    }
    let next;
    try {
      next = new URL(location, current);
    } catch (_) {
      const err = new Error('bad_redirect_location');
      err.code = 'bad_redirect';
      throw err;
    }
    if (next.protocol !== 'https:') {
      const err = new Error('redirect_https_required');
      err.code = 'https_required';
      throw err;
    }

    // Preserve cookies across Apple buy-pod redirects.
    const setCookie = result.headers['set-cookie'];
    const merged = mergeCookie(headerGet(activeHeaders, 'cookie'), setCookie);
    if (merged) {
      // Normalize Cookie header casing.
      for (const k of Object.keys(activeHeaders)) {
        if (k.toLowerCase() === 'cookie') delete activeHeaders[k];
      }
      activeHeaders.Cookie = merged;
    }

    if ((result.status === 303 && activeMethod !== 'GET' && activeMethod !== 'HEAD')
      || ((result.status === 301 || result.status === 302) && activeMethod === 'POST')) {
      // Match HTTPClient appleRedirects: 303 → GET; common Apple 302 on POST keeps body
      // for buy pods except 303.
      if (result.status === 303) {
        activeMethod = 'GET';
        activeBody = Buffer.alloc(0);
        for (const k of Object.keys(activeHeaders)) {
          if (k.toLowerCase() === 'content-type' || k.toLowerCase() === 'content-length') {
            delete activeHeaders[k];
          }
        }
      }
    }

    // Drop content-length; recompute below.
    for (const k of Object.keys(activeHeaders)) {
      if (k.toLowerCase() === 'content-length') delete activeHeaders[k];
    }
    if (activeBody && activeBody.length) {
      activeHeaders['content-length'] = String(activeBody.length);
    }

    // AMD proof is host/path scoped — strip when leaving the original proof host.
    if (next.hostname.toLowerCase() !== current.hostname.toLowerCase()) {
      for (const k of Object.keys(activeHeaders)) {
        const lower = k.toLowerCase();
        if (lower === 'x-apple-amd' || lower === 'x-apple-amd-m') delete activeHeaders[k];
      }
    }

    current = next;
  }

  const err = new Error('too_many_redirects');
  err.code = 'too_many_redirects';
  throw err;
}

function allowEventWrite(code) {
  const key = String(code || '');
  const now = Date.now();
  let bucket = eventBudget.get(key);
  if (!bucket || now - bucket.startedAt > 60_000) {
    bucket = { startedAt: now, count: 0 };
    eventBudget.set(key, bucket);
  }
  bucket.count += 1;
  return bucket.count <= EVENT_BUDGET_PER_MIN;
}

function mountRoutes(app, deps) {
  const {
    licenseCodeFrom,
    isLicenseCode,
    isBanned,
    loadDb,
    saveDb,
    appendEvent,
    clientIP,
  } = deps;

  app.post(['/v1/store/proxy', '/store/proxy', '/v1/store/bag', '/store/bag'], async (req, res) => {
    const body = req.body || {};
    const code = licenseCodeFrom(req, body);
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-IL-Code required' });
    }
    const db = loadDb();
    if (isBanned(db, code)) {
      return res.status(403).json({ error: 'banned' });
    }

    const rawUrl = String(body.url || '').trim();
    let target;
    try {
      target = new URL(rawUrl);
    } catch (_) {
      return res.status(400).json({ error: 'invalid_url' });
    }
    if (target.protocol !== 'https:') {
      return res.status(400).json({ error: 'https_required' });
    }
    if (!hostAllowed(target.hostname)) {
      return res.status(400).json({
        error: 'host_not_allowed',
        message: 'Only Apple Store / buy-pod / CDN hosts may be proxied',
        host: target.hostname,
      });
    }
    if (!pathAllowed(target.pathname)) {
      return res.status(400).json({
        error: 'path_not_allowed',
        message: 'Only Store bag / buyProduct / authenticate paths may be proxied',
        path: target.pathname,
      });
    }

    const method = String(body.method || 'POST').toUpperCase();
    if (!['GET', 'POST', 'HEAD'].includes(method)) {
      return res.status(400).json({ error: 'method_not_allowed' });
    }

    let payload = Buffer.alloc(0);
    if (body.bodyBase64) {
      try {
        payload = Buffer.from(String(body.bodyBase64), 'base64');
      } catch (_) {
        return res.status(400).json({ error: 'invalid_body_base64' });
      }
    } else if (typeof body.body === 'string' && body.body.length) {
      payload = Buffer.from(body.body, 'utf8');
    }
    if (payload.length > MAX_BODY) {
      return res.status(413).json({ error: 'body_too_large' });
    }

    const headers = filterHeaders(body.headers);
    if (payload.length) headers['content-length'] = String(payload.length);
    else {
      for (const k of Object.keys(headers)) {
        if (k.toLowerCase() === 'content-length') delete headers[k];
      }
    }

    const followRedirects = body.followRedirects !== false;

    try {
      const result = await forwardWithRedirects(target, method, headers, payload, { followRedirects });
      const hop = { ...result.headers };
      delete hop['transfer-encoding'];
      delete hop.connection;

      if (allowEventWrite(code) && typeof appendEvent === 'function') {
        appendEvent(db, code, {
          kind: 'store_proxy',
          message: `Store bag proxy ${method} ${target.hostname} → ${result.status}`
            + (result.hops.length > 1 ? ` (${result.hops.length} hops)` : ''),
          ip: typeof clientIP === 'function' ? clientIP(req) : null,
          meta: {
            host: target.hostname,
            path: target.pathname,
            status: result.status,
            bytes: result.body.length,
            finalUrl: result.finalUrl,
            hops: result.hops,
          },
        });
        try {
          if (typeof saveDb === 'function') saveDb(db);
        } catch (_) {}
      }

      res.json({
        ok: true,
        status: result.status,
        headers: hop,
        bodyBase64: result.body.toString('base64'),
        bytes: result.body.length,
        proxiedHost: target.hostname,
        finalUrl: result.finalUrl,
        hops: result.hops,
      });
    } catch (err) {
      const codeName = err && err.code ? String(err.code) : 'proxy_failed';
      const status = ['host_not_allowed', 'path_not_allowed', 'https_required', 'bad_redirect'].includes(codeName)
        ? 400
        : 502;
      res.status(status).json({
        error: codeName,
        message: String(err && err.message || err),
      });
    }
  });

  app.get([
    '/v1/store/proxy/health',
    '/store/proxy/health',
    '/v1/store/bag/health',
    '/store/bag/health',
  ], (_req, res) => {
    res.json({
      ok: true,
      service: 'ipalore-store-bag-proxy',
      version: 2,
      maxRedirects: MAX_REDIRECTS,
      paths: ALLOWED_PATH_PREFIXES,
      sampleHosts: [...ALLOWED_HOSTS].slice(0, 10),
    });
  });
}

module.exports = {
  mountRoutes,
  hostAllowed,
  pathAllowed,
  isBuyHost,
  ALLOWED_HOSTS,
  ALLOWED_PATH_PREFIXES,
};
