'use strict';

/**
 * Store bag / buyProduct opaque proxy v3 (fairdump.com) — hardened.
 *
 * Phone SAP/AMD-signs locally; VPS re-sends so Apple sees server egress after
 * phone-IP 403 burns. This module is intentionally strict: host + path + port
 * gates, header sanitization, body limits, per-code rate/concurrency caps.
 *
 * Request:  { url, method?, headers?, bodyBase64?, followRedirects?, code? }
 * Response: { ok, status, headers, bodyBase64, bytes, proxiedHost, finalUrl, hops, requestId }
 */

const http = require('http');
const https = require('https');
const crypto = require('crypto');
const { URL } = require('url');
const net = require('net');

const DEFAULT_UA =
  'Configurator/2.21 (Macintosh; OS X 15.2; 24C5089c) AppleWebKit/0620.1.16.11.6';
const MAX_REQ_BODY = 2 * 1024 * 1024; // phone → VPS
const MAX_UPSTREAM_BODY = 8 * 1024 * 1024; // Apple → VPS (bags are small; cap OOM)
const MAX_REDIRECTS = 5;
const UPSTREAM_TIMEOUT_MS = 28000;
const MAX_INFLIGHT_PER_CODE = 4;
const MAX_REQUESTS_PER_MIN = 40;
const EVENT_BUDGET_PER_MIN = 12;

const ALLOWED_HOSTS = new Set([
  'itunes.apple.com',
  'init.itunes.apple.com',
  'buy.itunes.apple.com',
  'se.itunes.apple.com',
  'pd.itunes.apple.com',
  'downloaddispatch.itunes.apple.com',
]);

const ALLOWED_HOST_SUFFIXES = [
  '.itunes.apple.com',
  '.cdn-apple.com',
  '.mzstatic.com',
];

/** Commerce bag / buy only — no authenticate / auth (avoids credential open-proxy). */
const ALLOWED_PATH_PREFIXES = [
  '/WebObjects/DownloadDispatch.woa/wa/ent/download',
  '/WebObjects/MZFinance.woa/wa/buyProduct',
  '/WebObjects/MZBuy.woa/wa/buyProduct',
  '/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct',
  '/r/redownload',
  '/up/updateProduct',
  '/up/backgroundUpdateProduct',
  '/ent/download',
  '/bag.xml',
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

const BASE64_RE = /^[A-Za-z0-9+/]+={0,2}$/;

const metrics = {
  requests: 0,
  success2xx: 0,
  upstream4xx: 0,
  upstream5xx: 0,
  rejected: 0,
  errors: 0,
  startedAt: new Date().toISOString(),
};

const eventBudget = new Map();
const rateBudget = new Map();
const inflight = new Map();

function isBuyHost(host) {
  const h = String(host || '').toLowerCase();
  if (h === 'buy.itunes.apple.com') return true;
  if (!h.startsWith('p') || !h.endsWith('-buy.itunes.apple.com')) return false;
  const digits = h.slice(1, -('-buy.itunes.apple.com'.length));
  return digits.length > 0 && /^[0-9]+$/.test(digits);
}

function isLiteralIp(host) {
  const h = String(host || '').replace(/^\[|\]$/g, '');
  return net.isIP(h) !== 0;
}

function hostAllowed(host) {
  const h = String(host || '').toLowerCase().trim();
  if (!h || h.length > 253) return false;
  if (isLiteralIp(h)) return false;
  if (h.includes('..') || h.includes('/') || h.includes('\\') || h.includes('@')) return false;
  if (ALLOWED_HOSTS.has(h)) return true;
  if (isBuyHost(h)) return true;
  return ALLOWED_HOST_SUFFIXES.some((suffix) => h.endsWith(suffix) && h.length > suffix.length);
}

function pathAllowed(pathname) {
  let p = String(pathname || '');
  if (!p.startsWith('/')) p = `/${p}`;
  if (p.length > 512) return false;
  // Block traversal + encoded separators / dots before any normalize.
  if (p.includes('..') || /%2f|%5c|%00|%2e/i.test(p)) return false;
  // Normalize trailing slash for prefix match (keep exact bag.xml).
  const candidates = p.endsWith('/') && p.length > 1 ? [p, p.slice(0, -1)] : [p, `${p}/`];
  return ALLOWED_PATH_PREFIXES.some((prefix) =>
    candidates.some((c) => c === prefix || c === `${prefix}/` || c.startsWith(`${prefix}/`))
  );
}

function sanitizeHeaderValue(value) {
  // Strip CR/LF/NUL — header injection.
  return String(value == null ? '' : value)
    .replace(/[\r\n\0]/g, '')
    .slice(0, 16_384);
}

function sanitizeHeaderName(name) {
  const k = String(name || '').replace(/[\r\n\0:]/g, '').trim();
  if (!k || k.length > 128) return '';
  if (!/^[A-Za-z0-9!#$%&'*+.^_`|~-]+$/.test(k)) return '';
  return k;
}

function filterHeaders(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return out;
  for (const [key, value] of Object.entries(raw)) {
    if (value == null) continue;
    const k = sanitizeHeaderName(key);
    if (!k) continue;
    const lower = k.toLowerCase();
    if (HOP_BY_HOP.has(lower)) continue;
    if (/^x-(il|lore|db|as|unl|ms)-/i.test(k)) continue;
    if (/^x-airshare-/i.test(k)) continue;
    // Never let clients override Host — we set it from the URL.
    if (lower === 'host') continue;
    const rendered = Array.isArray(value)
      ? value.map(sanitizeHeaderValue).filter(Boolean).join(', ')
      : sanitizeHeaderValue(value);
    if (!rendered) continue;
    out[k] = rendered;
  }
  if (!Object.keys(out).some((k) => k.toLowerCase() === 'user-agent')) {
    out['User-Agent'] = DEFAULT_UA;
  }
  // Always identity — Node does not gunzip before base64; gzip would corrupt plist parse.
  // Matches ipatool / IPA download paths (see AppStoreDownloadManager).
  for (const k of Object.keys(out)) {
    if (k.toLowerCase() === 'accept-encoding') delete out[k];
  }
  out['Accept-Encoding'] = 'identity';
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

function decodeBodyBase64(raw) {
  if (raw == null || raw === '') return Buffer.alloc(0);
  if (typeof raw !== 'string') {
    const err = new Error('bodyBase64 must be a string');
    err.code = 'invalid_body_base64';
    throw err;
  }
  const trimmed = raw.replace(/\s+/g, '');
  if (!trimmed) return Buffer.alloc(0);
  if (trimmed.length > Math.ceil(MAX_REQ_BODY * 4 / 3) + 8) {
    const err = new Error('body_too_large');
    err.code = 'body_too_large';
    throw err;
  }
  if (trimmed.length % 4 !== 0 || !BASE64_RE.test(trimmed)) {
    const err = new Error('malformed base64 body');
    err.code = 'invalid_body_base64';
    throw err;
  }
  const buf = Buffer.from(trimmed, 'base64');
  // Round-trip check catches truncated / illegal alphabets Node still accepts.
  if (buf.toString('base64').replace(/=+$/, '') !== trimmed.replace(/=+$/, '')) {
    const err = new Error('malformed base64 body');
    err.code = 'invalid_body_base64';
    throw err;
  }
  return buf;
}

function assertSafeTarget(rawUrl) {
  let target;
  try {
    target = new URL(String(rawUrl || '').trim());
  } catch (_) {
    const err = new Error('invalid_url');
    err.code = 'invalid_url';
    throw err;
  }
  if (target.protocol !== 'https:') {
    const err = new Error('https_required');
    err.code = 'https_required';
    throw err;
  }
  if (target.username || target.password) {
    const err = new Error('credentials_not_allowed');
    err.code = 'credentials_not_allowed';
    throw err;
  }
  if (target.port && target.port !== '443') {
    const err = new Error('port_not_allowed');
    err.code = 'port_not_allowed';
    throw err;
  }
  if (target.hash) {
    const err = new Error('fragment_not_allowed');
    err.code = 'invalid_url';
    throw err;
  }
  if (!hostAllowed(target.hostname)) {
    const err = new Error(`host_not_allowed:${target.hostname}`);
    err.code = 'host_not_allowed';
    throw err;
  }
  if (!pathAllowed(target.pathname)) {
    const err = new Error(`path_not_allowed:${target.pathname}`);
    err.code = 'path_not_allowed';
    throw err;
  }
  return target;
}

function mergeCookie(existing, setCookie) {
  const jar = new Map();
  const putPair = (pair) => {
    const eq = pair.indexOf('=');
    if (eq <= 0) return;
    const name = pair.slice(0, eq).trim();
    const value = pair.slice(eq + 1).trim();
    if (!name || /[\r\n\0]/.test(name) || /[\r\n\0]/.test(value)) return;
    if (name.length > 256 || value.length > 4096) return;
    jar.set(name, value);
  };
  String(existing || '')
    .split(';')
    .map((p) => p.trim())
    .filter(Boolean)
    .forEach(putPair);
  const cookies = Array.isArray(setCookie) ? setCookie : setCookie ? [setCookie] : [];
  for (const c of cookies) {
    const first = String(c || '').split(';')[0];
    if (first) putPair(first.trim());
  }
  if (jar.size === 0) return existing || '';
  return [...jar.entries()].map(([k, v]) => `${k}=${v}`).join('; ');
}

function forwardOnce(target, method, headers, body, timeoutMs) {
  return new Promise((resolve, reject) => {
    const lib = target.protocol === 'https:' ? https : http;
    const reqHeaders = { ...headers, Host: target.host };
    const req = lib.request(
      {
        protocol: target.protocol,
        hostname: target.hostname,
        port: 443,
        path: target.pathname + target.search,
        method,
        headers: reqHeaders,
        timeout: timeoutMs || UPSTREAM_TIMEOUT_MS,
        servername: target.hostname,
      },
      (upRes) => {
        const chunks = [];
        let total = 0;
        let aborted = false;
        upRes.on('data', (c) => {
          if (aborted) return;
          total += c.length;
          if (total > MAX_UPSTREAM_BODY) {
            aborted = true;
            upRes.destroy();
            const err = new Error('upstream_body_too_large');
            err.code = 'upstream_body_too_large';
            reject(err);
            return;
          }
          chunks.push(c);
        });
        upRes.on('end', () => {
          if (aborted) return;
          resolve({
            status: upRes.statusCode || 502,
            headers: upRes.headers || {},
            body: Buffer.concat(chunks),
          });
        });
        upRes.on('error', (e) => {
          if (!aborted) reject(e);
        });
      }
    );
    req.on('timeout', () => {
      const err = new Error('timeout');
      err.code = 'timeout';
      req.destroy(err);
    });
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
    if (!hostAllowed(current.hostname) || isLiteralIp(current.hostname)) {
      const err = new Error(`redirect_host_blocked:${current.hostname}`);
      err.code = 'host_not_allowed';
      throw err;
    }
    if (current.port && current.port !== '443') {
      const err = new Error('port_not_allowed');
      err.code = 'port_not_allowed';
      throw err;
    }
    // First hop already path-gated; later hops may land on CDN paths — host gate only.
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
    if (next.username || next.password) {
      const err = new Error('credentials_not_allowed');
      err.code = 'credentials_not_allowed';
      throw err;
    }

    const setCookie = result.headers['set-cookie'];
    const merged = mergeCookie(headerGet(activeHeaders, 'cookie'), setCookie);
    for (const k of Object.keys(activeHeaders)) {
      if (k.toLowerCase() === 'cookie') delete activeHeaders[k];
    }
    if (merged) activeHeaders.Cookie = merged;

    if (result.status === 303 && activeMethod !== 'GET' && activeMethod !== 'HEAD') {
      activeMethod = 'GET';
      activeBody = Buffer.alloc(0);
      for (const k of Object.keys(activeHeaders)) {
        const lower = k.toLowerCase();
        if (lower === 'content-type' || lower === 'content-length') delete activeHeaders[k];
      }
    }

    for (const k of Object.keys(activeHeaders)) {
      if (k.toLowerCase() === 'content-length') delete activeHeaders[k];
    }
    if (activeBody && activeBody.length) {
      activeHeaders['content-length'] = String(activeBody.length);
    }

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

function takeRateSlot(code) {
  const key = String(code || '');
  const now = Date.now();
  let bucket = rateBudget.get(key);
  if (!bucket || now - bucket.startedAt > 60_000) {
    bucket = { startedAt: now, count: 0 };
    rateBudget.set(key, bucket);
  }
  if (bucket.count >= MAX_REQUESTS_PER_MIN) {
    const err = new Error('rate_limited');
    err.code = 'rate_limited';
    throw err;
  }
  bucket.count += 1;
}

function acquireInflight(code) {
  const key = String(code || '');
  const n = inflight.get(key) || 0;
  if (n >= MAX_INFLIGHT_PER_CODE) {
    const err = new Error('too_many_inflight');
    err.code = 'too_many_inflight';
    throw err;
  }
  inflight.set(key, n + 1);
}

function releaseInflight(code) {
  const key = String(code || '');
  const n = inflight.get(key) || 0;
  if (n <= 1) inflight.delete(key);
  else inflight.set(key, n - 1);
}

function clientErrorStatus(codeName) {
  const map = {
    invalid_code: 400,
    invalid_url: 400,
    https_required: 400,
    host_not_allowed: 400,
    path_not_allowed: 400,
    method_not_allowed: 400,
    invalid_body_base64: 400,
    body_too_large: 413,
    credentials_not_allowed: 400,
    port_not_allowed: 400,
    bad_redirect: 400,
    rate_limited: 429,
    too_many_inflight: 429,
    banned: 403,
  };
  return map[codeName] || 502;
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
    const requestId = crypto.randomBytes(6).toString('hex');
    metrics.requests += 1;
    let code = '';
    try {
      const body = req.body && typeof req.body === 'object' && !Array.isArray(req.body)
        ? req.body
        : {};
      code = licenseCodeFrom(req, body);
      if (!isLicenseCode(code)) {
        metrics.rejected += 1;
        return res.status(400).json({ error: 'invalid_code', message: 'X-Fd-Code required', requestId });
      }

      const db = loadDb();
      if (isBanned(db, code)) {
        metrics.rejected += 1;
        return res.status(403).json({ error: 'banned', requestId });
      }

      takeRateSlot(code);
      acquireInflight(code);

      let target;
      try {
        target = assertSafeTarget(body.url);
      } catch (e) {
        metrics.rejected += 1;
        releaseInflight(code);
        const codeName = e && e.code ? String(e.code) : 'invalid_url';
        return res.status(clientErrorStatus(codeName)).json({
          error: codeName,
          message: String(e && e.message || e),
          requestId,
        });
      }

      const method = String(body.method || 'POST').toUpperCase();
      if (!['GET', 'POST', 'HEAD'].includes(method)) {
        metrics.rejected += 1;
        releaseInflight(code);
        return res.status(400).json({ error: 'method_not_allowed', requestId });
      }

      let payload;
      try {
        if (body.bodyBase64 != null && body.bodyBase64 !== '') {
          payload = decodeBodyBase64(body.bodyBase64);
        } else if (typeof body.body === 'string' && body.body.length) {
          payload = Buffer.from(body.body, 'utf8');
        } else {
          payload = Buffer.alloc(0);
        }
      } catch (e) {
        metrics.rejected += 1;
        releaseInflight(code);
        const codeName = e && e.code ? String(e.code) : 'invalid_body_base64';
        return res.status(clientErrorStatus(codeName)).json({
          error: codeName,
          message: String(e && e.message || e),
          requestId,
        });
      }
      if (payload.length > MAX_REQ_BODY) {
        metrics.rejected += 1;
        releaseInflight(code);
        return res.status(413).json({ error: 'body_too_large', requestId });
      }

      // POST bag/buy without a body is almost always a client bug.
      if (method === 'POST' && payload.length === 0
        && /buyProduct|ent\/download|DownloadDispatch|volumeStoreDownloadProduct/i.test(target.pathname)) {
        metrics.rejected += 1;
        releaseInflight(code);
        return res.status(400).json({
          error: 'empty_body',
          message: 'POST bag/buyProduct requires a signed plist body',
          requestId,
        });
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

        if (result.status >= 200 && result.status < 300) metrics.success2xx += 1;
        else if (result.status >= 400 && result.status < 500) metrics.upstream4xx += 1;
        else if (result.status >= 500) metrics.upstream5xx += 1;

        if (allowEventWrite(code) && typeof appendEvent === 'function') {
          appendEvent(db, code, {
            kind: 'store_proxy',
            message: `Store bag proxy ${method} ${target.hostname} → ${result.status}`
              + (result.hops.length > 1 ? ` (${result.hops.length} hops)` : ''),
            ip: typeof clientIP === 'function' ? clientIP(req) : null,
            meta: {
              requestId,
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
          requestId,
          version: 3,
        });
      } catch (err) {
        metrics.errors += 1;
        const codeName = err && err.code ? String(err.code) : 'proxy_failed';
        res.status(clientErrorStatus(codeName)).json({
          error: codeName,
          message: String(err && err.message || err),
          requestId,
        });
      } finally {
        releaseInflight(code);
      }
    } catch (err) {
      metrics.errors += 1;
      if (code) {
        try { releaseInflight(code); } catch (_) {}
      }
      const codeName = err && err.code ? String(err.code) : 'proxy_failed';
      res.status(clientErrorStatus(codeName)).json({
        error: codeName,
        message: String(err && err.message || err),
        requestId,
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
      version: 3,
      maxRedirects: MAX_REDIRECTS,
      maxReqBody: MAX_REQ_BODY,
      maxUpstreamBody: MAX_UPSTREAM_BODY,
      maxInflightPerCode: MAX_INFLIGHT_PER_CODE,
      maxRequestsPerMin: MAX_REQUESTS_PER_MIN,
      paths: ALLOWED_PATH_PREFIXES,
      sampleHosts: [...ALLOWED_HOSTS],
      metrics: { ...metrics },
    });
  });
}

module.exports = {
  mountRoutes,
  hostAllowed,
  pathAllowed,
  isBuyHost,
  isLiteralIp,
  assertSafeTarget,
  decodeBodyBase64,
  filterHeaders,
  sanitizeHeaderValue,
  ALLOWED_HOSTS,
  ALLOWED_PATH_PREFIXES,
  metrics,
};
