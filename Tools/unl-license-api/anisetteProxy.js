'use strict';

/**
 * Anisette-v3 failover gateway for delvek.bot/anisette.
 *
 * Clients speak the stock Dadoum/omnisette v3 HTTP + WebSocket protocol
 * against https://delvek.bot/anisette. We fan out to known Mac-ADI backends
 * (never Android-ADI) so public-mirror timeouts / burns do not strand Decrypt.
 */

const http = require('http');
const https = require('https');
const { URL } = require('url');

const BACKENDS = (
  process.env.DELVEK_ANISETTE_BACKENDS ||
  [
    'https://mac-ani.jkcoxson.com',
    'https://ani.iloader.app',
    'https://ani2.iloader.app',
    'https://ani3.stikstore.app',
    'https://ani.stikstore.app',
    'https://new.ani.sidestore.io',
    'https://anisette.lillq.me',
  ].join(',')
)
  .split(/[\s,]+/)
  .map((s) => s.trim().replace(/\/$/, ''))
  .filter((s) => s.startsWith('https://'));

const ANDROID_HINTS = ['<Android;', '<macOS;13.1;', 'MacBookPro13,2> <macOS;'];

let backendCursor = 0;

function nextBackends() {
  if (!BACKENDS.length) return [];
  const start = backendCursor % BACKENDS.length;
  backendCursor = (backendCursor + 1) % BACKENDS.length;
  return BACKENDS.slice(start).concat(BACKENDS.slice(0, start));
}

function isAndroidClientInfo(info) {
  const c = String((info && info.client_info) || '');
  return ANDROID_HINTS.some((h) => c.includes(h));
}

function backendPath(req) {
  // Express mount strips /anisette; Apache/raw keeps it. Normalize to /v3/...
  const raw = String(req.originalUrl || req.url || '/');
  const u = new URL(raw, 'http://127.0.0.1');
  let path = u.pathname.replace(/^\/anisette(?=\/|$)/, '') || '/';
  if (!path.startsWith('/')) path = '/' + path;
  return path + u.search;
}

function requestOnce(backend, req, body, timeoutMs) {
  return new Promise((resolve, reject) => {
    let target;
    try {
      target = new URL(backendPath(req), backend.endsWith('/') ? backend : backend + '/');
    } catch (e) {
      reject(e);
      return;
    }

    const lib = target.protocol === 'https:' ? https : http;
    const headers = { ...req.headers };
    delete headers.host;
    delete headers.connection;
    delete headers['content-length'];
    headers.host = target.host;
    if (body && body.length) headers['content-length'] = String(body.length);

    const upstream = lib.request(
      {
        protocol: target.protocol,
        hostname: target.hostname,
        port: target.port || (target.protocol === 'https:' ? 443 : 80),
        path: target.pathname + target.search,
        method: req.method,
        headers,
        timeout: timeoutMs || 12000,
        servername: target.hostname,
      },
      (upRes) => {
        const chunks = [];
        upRes.on('data', (c) => chunks.push(c));
        upRes.on('end', () => {
          resolve({
            status: upRes.statusCode || 502,
            headers: upRes.headers,
            body: Buffer.concat(chunks),
            backend,
          });
        });
      }
    );
    upstream.on('timeout', () => {
      upstream.destroy(new Error('timeout'));
    });
    upstream.on('error', reject);
    if (body && body.length) upstream.write(body);
    upstream.end();
  });
}

async function proxyHttp(req, res) {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  const body = Buffer.concat(chunks);
  const errors = [];

  for (const backend of nextBackends()) {
    try {
      const result = await requestOnce(backend, req, body, 10000);
      if (result.status >= 500) {
        errors.push(`${backend}: HTTP ${result.status}`);
        continue;
      }
      // Reject Android-ADI advertisements so clients never mint burned OTPs.
      if (backendPath(req).includes('/v3/client_info') && result.status < 400) {
        try {
          const info = JSON.parse(result.body.toString('utf8') || 'null');
          if (isAndroidClientInfo(info)) {
            errors.push(`${backend}: Android-ADI`);
            continue;
          }
        } catch (_) {
          errors.push(`${backend}: bad client_info`);
          continue;
        }
      }
      const hop = { ...result.headers };
      delete hop['transfer-encoding'];
      delete hop.connection;
      hop['x-delvek-anisette-backend'] = backend;
      res.writeHead(result.status, hop);
      res.end(result.body);
      return;
    } catch (e) {
      errors.push(`${backend}: ${e && e.message ? e.message : e}`);
    }
  }

  res.statusCode = 502;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.end(
    JSON.stringify({
      error: 'anisette_unavailable',
      message: 'No Mac-ADI anisette backend answered',
      tried: errors.slice(0, 8),
    })
  );
}

function proxyWebSocket(req, socket, head) {
  const backends = nextBackends();
  let i = 0;

  const tryNext = () => {
    if (i >= backends.length) {
      try {
        socket.write('HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n');
      } catch (_) {}
      try {
        socket.destroy();
      } catch (_) {}
      return;
    }
    const backend = backends[i++];
    let target;
    try {
      target = new URL(backendPath(req), backend);
    } catch (_) {
      tryNext();
      return;
    }

    const headers = { ...req.headers };
    headers.host = target.host;
    delete headers['content-length'];

    const upstream = https.request({
      protocol: 'https:',
      hostname: target.hostname,
      port: target.port || 443,
      path: target.pathname + target.search,
      method: 'GET',
      headers,
      servername: target.hostname,
    });

    upstream.on('upgrade', (upRes, upSocket, upHead) => {
      const lines = [`HTTP/1.1 ${upRes.statusCode} Switching Protocols`];
      for (const [k, v] of Object.entries(upRes.headers)) {
        if (Array.isArray(v)) v.forEach((x) => lines.push(`${k}: ${x}`));
        else lines.push(`${k}: ${v}`);
      }
      lines.push('', '');
      socket.write(lines.join('\r\n'));
      if (upHead && upHead.length) socket.write(upHead);
      upSocket.pipe(socket);
      socket.pipe(upSocket);
      const kill = () => {
        try {
          upSocket.destroy();
        } catch (_) {}
        try {
          socket.destroy();
        } catch (_) {}
      };
      upSocket.on('error', kill);
      socket.on('error', kill);
    });

    upstream.on('response', (upRes) => {
      // Non-upgrade response — try next backend.
      upRes.resume();
      tryNext();
    });
    upstream.on('error', () => tryNext());
    if (head && head.length) upstream.write(head);
    upstream.end();
  };

  tryNext();
}

function mountRoutes(app) {
  app.get(['/anisette/health', '/anisette/health/'], (_req, res) => {
    res.json({
      ok: true,
      service: 'delvek-anisette-gateway',
      backends: BACKENDS,
    });
  });
  app.get(['/anisette', '/anisette/'], (_req, res) => {
    res.json({
      name: 'delvek-anisette',
      protocol: 'anisette-v3',
      base: 'https://delvek.bot/anisette',
      endpoints: ['/v3/client_info', '/v3/get_headers', '/v3/provisioning_session'],
      backends: BACKENDS.length,
      note: 'Mac-ADI failover gateway for FairPlayedWork / delvek-boot',
    });
  });
  // Catch-all under /anisette for v3 HTTP (must be before /:code).
  app.use('/anisette', (req, res) => {
    proxyHttp(req, res);
  });
}

function attachUpgrade(server) {
  if (!server || typeof server.on !== 'function') return;
  server.on('upgrade', (req, socket, head) => {
    const url = String(req.url || '');
    if (!url.startsWith('/anisette')) return;
    proxyWebSocket(req, socket, head);
  });
}

function mount(app, server) {
  mountRoutes(app);
  attachUpgrade(server);
}

module.exports = {
  BACKENDS,
  mount,
  mountRoutes,
  attachUpgrade,
  proxyHttp,
  proxyWebSocket,
};
