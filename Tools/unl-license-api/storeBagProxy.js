'use strict';

/**
 * Opaque Apple Store HTTP proxy.
 *
 * Phone signs the bag locally (SAP / AMD / cookies / kbsync), then POSTs the
 * already-built request here so Apple sees the VPS egress IP — useful after
 * phone-IP CDN / DownloadDispatch 403 burns.
 *
 * Body: { url, method?, headers?, bodyBase64? }
 * Auth: X-IL-Code (or legacy lore/AS headers)
 */

const http = require('http');
const https = require('https');
const { URL } = require('url');

const ALLOWED_HOST_SUFFIXES = [
  '.itunes.apple.com',
  '.apple.com',
  '.cdn-apple.com',
  '.mzstatic.com',
];

const ALLOWED_HOSTS = new Set([
  'itunes.apple.com',
  'buy.itunes.apple.com',
  'se.itunes.apple.com',
  'p25-buy.itunes.apple.com',
  'p27-buy.itunes.apple.com',
  'p31-buy.itunes.apple.com',
  'p33-buy.itunes.apple.com',
  'p34-buy.itunes.apple.com',
  'p37-buy.itunes.apple.com',
  'p38-buy.itunes.apple.com',
  'p39-buy.itunes.apple.com',
  'pd.itunes.apple.com',
  'downloaddispatch.itunes.apple.com',
  'amp-api.apps.apple.com',
  'amp-api-edge.apps.apple.com',
  'apps.apple.com',
]);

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

function hostAllowed(host) {
  const h = String(host || '').toLowerCase();
  if (!h) return false;
  if (ALLOWED_HOSTS.has(h)) return true;
  return ALLOWED_HOST_SUFFIXES.some((suffix) => h.endsWith(suffix));
}

function filterHeaders(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const [key, value] of Object.entries(raw)) {
    if (value == null) continue;
    const k = String(key);
    if (HOP_BY_HOP.has(k.toLowerCase())) continue;
    // Never forward our own license headers upstream to Apple.
    if (/^x-(il|lore|db|as|unl|ms)-/i.test(k)) continue;
    if (/^x-airshare-/i.test(k)) continue;
    out[k] = String(value);
  }
  return out;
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
        timeout: timeoutMs || 25000,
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

function mountRoutes(app, deps) {
  const {
    licenseCodeFrom,
    isLicenseCode,
    isBanned,
    loadDb,
    appendEvent,
    clientIP,
  } = deps;

  app.post(['/v1/store/proxy', '/store/proxy'], async (req, res) => {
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
        message: 'Only Apple Store / CDN hosts may be proxied',
        host: target.hostname,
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
    } else if (typeof body.body === 'string') {
      payload = Buffer.from(body.body, 'utf8');
    }
    if (payload.length > 2 * 1024 * 1024) {
      return res.status(413).json({ error: 'body_too_large' });
    }

    const headers = filterHeaders(body.headers);
    if (payload.length) {
      headers['content-length'] = String(payload.length);
    }

    try {
      const result = await forwardOnce(target, method, headers, payload, 28000);
      const hop = { ...result.headers };
      delete hop['transfer-encoding'];
      delete hop.connection;
      appendEvent(db, code, {
        kind: 'store_proxy',
        message: `Store proxy ${method} ${target.hostname} → ${result.status}`,
        ip: clientIP(req),
        meta: {
          host: target.hostname,
          path: target.pathname,
          status: result.status,
          bytes: result.body.length,
        },
      });
      // Persist event without blocking the response on a huge write storm.
      try {
        const { saveDb } = deps;
        if (typeof saveDb === 'function') saveDb(db);
      } catch (_) {}

      res.json({
        ok: true,
        status: result.status,
        headers: hop,
        bodyBase64: result.body.toString('base64'),
        bytes: result.body.length,
        proxiedHost: target.hostname,
      });
    } catch (err) {
      res.status(502).json({
        error: 'proxy_failed',
        message: String(err && err.message || err),
      });
    }
  });

  app.get(['/v1/store/proxy/health', '/store/proxy/health'], (_req, res) => {
    res.json({
      ok: true,
      service: 'ipalore-store-bag-proxy',
      hosts: [...ALLOWED_HOSTS].slice(0, 12),
    });
  });
}

module.exports = {
  mountRoutes,
  hostAllowed,
  ALLOWED_HOSTS,
};
