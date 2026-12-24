'use strict';

/**
 * Anisette-v3 failover gateway for fairdump.com/anisette.
 *
 * Clients speak the stock Dadoum/omnisette v3 HTTP + WebSocket protocol
 * against https://fairdump.com/anisette. We fan out to known Mac-ADI backends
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
      if (upHead && upHead.length) upSocket.write(upHead);
      if (head && head.length) upSocket.write(head);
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

    upstream.setTimeout(12000, () => {
      try {
        upstream.destroy(new Error('timeout'));
      } catch (_) {}
    });

    upstream.on('response', (upRes) => {
      // Non-upgrade response — try next backend.
      upRes.resume();
      try {
        upstream.destroy();
      } catch (_) {}
      tryNext();
    });
    upstream.on('error', () => tryNext());
    // Upgrade `head` is early WebSocket frame data — do NOT write it as an
    // HTTP request body. Forward it on the upgraded socket instead.
    upstream.end();
  };

  tryNext();
}

const PUBLIC_ENDPOINTS = [
  { path: '/v3/client_info', label: 'Client info' },
  { path: '/v3/get_headers', label: 'Header generation' },
  { path: '/v3/provisioning_session', label: 'Provisioning sessions' },
];

function publicStatus() {
  const publicBase = String(
    process.env.UNL_PUBLIC_BASE || process.env.UNL_BOOT_PUBLIC_BASE || 'https://fairdump.com'
  ).replace(/\/$/, '');
  return {
    name: 'ipalore-anisette',
    title: 'FairDump Anisette Gateway',
    status: 'operational',
    protocol: 'anisette-v3',
    base: `${publicBase}/anisette`,
    backends: BACKENDS.length,
    endpoints: PUBLIC_ENDPOINTS.map((e) => e.path),
    services: PUBLIC_ENDPOINTS.map((e) => ({
      name: e.label,
      path: e.path,
      status: 'available',
    })),
    note: 'Mac-ADI failover gateway for FairPlayedWork / FairDump',
  };
}

function statusPageHtml() {
  const data = publicStatus();
  const services = PUBLIC_ENDPOINTS.map(
    (e) => `      <li class="row">
        <span class="row-label">${e.label}</span>
        <span class="pill ok">Available</span>
      </li>`
  ).join('\n');
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>DELvEK Anisette Gateway</title>
<meta name="description" content="Anisette v3 service status for FairPlayedWork / delvek-boot">
<style>
  :root {
    --bg: #0b0d10;
    --panel: #14181e;
    --panel-border: rgba(255,255,255,0.07);
    --text: #f3f5f7;
    --muted: #8b939e;
    --ok: #3ecf8e;
    --ok-bg: rgba(62,207,142,0.12);
    --ok-border: rgba(62,207,142,0.35);
    --accent: #3ecf8e;
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0;
    min-height: 100%;
    background:
      radial-gradient(1200px 600px at 15% -10%, rgba(62,207,142,0.08), transparent 55%),
      radial-gradient(900px 500px at 100% 0%, rgba(70,120,180,0.07), transparent 50%),
      var(--bg);
    color: var(--text);
    font-family: "SF Pro Text", "Segoe UI", system-ui, -apple-system, sans-serif;
  }
  .wrap {
    max-width: 560px;
    margin: 0 auto;
    padding: 48px 22px 64px;
  }
  .head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
    gap: 16px;
    margin-bottom: 8px;
  }
  h1 {
    margin: 0;
    font-size: clamp(1.55rem, 4.5vw, 1.85rem);
    font-weight: 700;
    letter-spacing: -0.03em;
    line-height: 1.15;
  }
  .pill {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
    padding: 6px 12px;
    border-radius: 999px;
    font-size: 0.78rem;
    font-weight: 600;
    letter-spacing: 0.01em;
    border: 1px solid var(--ok-border);
    background: var(--ok-bg);
    color: var(--ok);
  }
  .pill::before {
    content: "";
    width: 7px;
    height: 7px;
    border-radius: 50%;
    background: currentColor;
    box-shadow: 0 0 0 3px rgba(62,207,142,0.18);
  }
  .eyebrow {
    margin: 0 0 28px;
    color: var(--muted);
    font-size: 0.72rem;
    font-weight: 600;
    letter-spacing: 0.14em;
    text-transform: uppercase;
  }
  .metrics {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 12px;
    margin-bottom: 14px;
  }
  .metric {
    background: var(--panel);
    border: 1px solid var(--panel-border);
    border-radius: 16px;
    padding: 22px 18px 18px;
  }
  .metric .n {
    display: block;
    font-size: 2.4rem;
    font-weight: 700;
    letter-spacing: -0.04em;
    line-height: 1;
    margin-bottom: 10px;
  }
  .metric .n.ok { color: var(--accent); }
  .metric .l {
    color: var(--muted);
    font-size: 0.92rem;
  }
  .list {
    list-style: none;
    margin: 0;
    padding: 6px 4px 0;
    background: var(--panel);
    border: 1px solid var(--panel-border);
    border-radius: 16px;
    overflow: hidden;
  }
  .row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    padding: 16px 18px;
    border-top: 1px solid var(--panel-border);
  }
  .row:first-child { border-top: 0; }
  .row-label {
    font-size: 0.98rem;
    font-weight: 500;
  }
  .foot {
    margin: 22px 4px 0;
    color: var(--muted);
    font-size: 0.82rem;
    line-height: 1.45;
  }
  @media (max-width: 420px) {
    .metrics { grid-template-columns: 1fr; }
    .head { flex-wrap: wrap; }
  }
</style>
</head>
<body>
  <main class="wrap">
    <div class="head">
      <h1>DELvEK Anisette Gateway</h1>
      <span class="pill">Operational</span>
    </div>
    <p class="eyebrow">Anisette v3 · Service status</p>
    <div class="metrics">
      <div class="metric">
        <span class="n ok">${data.backends}</span>
        <span class="l">Configured backends</span>
      </div>
      <div class="metric">
        <span class="n">${PUBLIC_ENDPOINTS.length}</span>
        <span class="l">API endpoints</span>
      </div>
    </div>
    <ul class="list">
${services}
    </ul>
    <p class="foot">Public status only. Keep provider identities and internal diagnostics private.</p>
  </main>
</body>
</html>`;
}

function wantsJson(req) {
  const accept = String(req.headers.accept || '');
  const q = String((req.query && req.query.format) || '');
  return q === 'json' || accept.includes('application/json');
}

function mountRoutes(app) {
  app.get(['/anisette/health', '/anisette/health/'], (_req, res) => {
    // Public health: counts only — never backend hostnames.
    res.json({
      ok: true,
      service: 'ipalore-anisette-gateway',
      status: 'operational',
      backends: BACKENDS.length,
      endpoints: PUBLIC_ENDPOINTS.length,
    });
  });
  app.get(['/anisette.json', '/anisette/status.json'], (_req, res) => {
    res.json(publicStatus());
  });
  app.get(['/anisette', '/anisette/'], (req, res) => {
    if (wantsJson(req)) {
      res.json(publicStatus());
      return;
    }
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.setHeader('Cache-Control', 'no-cache');
    res.send(statusPageHtml());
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
