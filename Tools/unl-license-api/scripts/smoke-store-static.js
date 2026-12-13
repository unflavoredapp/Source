#!/usr/bin/env node
/**
 * Smoke: VPS caches public App Store static files (listing JSON + mzstatic icons).
 * Never expects an IPA URL.
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
const storeStatic = require('../storeStatic');
const DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-store-static-'));
const TOKEN = 'smoke-admin-token';
const PORT = 3922;

function assert(cond, msg) {
  if (!cond) throw new Error(msg);
}

assert(storeStatic.isAllowedUrl('https://is1-ssl.mzstatic.com/image/thumb/foo/512x512bb.jpg'), 'mzstatic icon allowed');
assert(storeStatic.isAllowedUrl('https://itunes.apple.com/lookup?id=1'), 'itunes lookup allowed');
assert(!storeStatic.isAllowedUrl('https://evil.example/icon.png'), 'foreign host blocked');
assert(!storeStatic.isAllowedUrl('http://is1-ssl.mzstatic.com/x.jpg'), 'http blocked');
assert(!storeStatic.isAllowedUrl('https://is1-ssl.mzstatic.com/apps/foo.ipa'), 'ipa path blocked');
assert(!storeStatic.isAllowedUrl('https://itunes.apple.com:8443/lookup'), 'non-443 blocked');

const child = spawn(process.execPath, [path.join(ROOT, 'server.js')], {
  cwd: ROOT,
  env: {
    ...process.env,
    UNL_DATA_DIR: DATA,
    UNL_ADMIN_TOKEN: TOKEN,
    PORT: String(PORT)
  },
  stdio: ['ignore', 'pipe', 'pipe']
});

function req(method, urlPath, { encoding = 'utf8' } = {}) {
  return new Promise((resolve, reject) => {
    const r = http.request({
      hostname: '127.0.0.1',
      port: PORT,
      path: urlPath,
      method,
      headers: { Accept: '*/*' }
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const buf = Buffer.concat(chunks);
        const body = encoding === null ? buf : buf.toString(encoding);
        let json = null;
        if (encoding !== null) {
          try { json = JSON.parse(body); } catch (_) {}
        }
        resolve({
          status: res.statusCode,
          json,
          body,
          buf,
          type: String(res.headers['content-type'] || '')
        });
      });
    });
    r.on('error', reject);
    r.end();
  });
}

const deadline = Date.now() + 15000;

function waitReady() {
  return new Promise((resolve, reject) => {
    const tick = async () => {
      if (Date.now() > deadline) return reject(new Error('server start timeout'));
      try {
        const h = await req('GET', '/health');
        if (h.status === 200) return resolve();
      } catch (_) {}
      setTimeout(tick, 150);
    };
    tick();
  });
}

(async () => {
  try {
    await waitReady();
    const blocked = await req('GET', '/v1/store/static/' + 'a'.repeat(64));
    assert(blocked.status === 404, 'missing static id should 404');

    const lookup = await req('GET', '/v1/store/lookup?id=389801252');
    if (lookup.status !== 200 || !lookup.json || !lookup.json.app) {
      throw new Error('lookup failed: ' + lookup.status + ' ' + (lookup.body || '').slice(0, 200));
    }
    const app = lookup.json.app;
    assert(app.trackId || app.artworkUrl512, 'lookup returned an app');
    assert(!/\.ipa(\?|$)/i.test(String(app.artworkUrl512 || '')), 'listing must not include an ipa url');
    assert(app.artworkUrl512, 'lookup includes mzstatic artwork url');
    assert(
      app.artworkUrl512Static && app.artworkUrl512Static.startsWith('/v1/store/static/'),
      'VPS cached icon path missing: ' + JSON.stringify({
        artworkUrl512: app.artworkUrl512,
        artworkUrl512Static: app.artworkUrl512Static
      })
    );
    const icon = await req('GET', app.artworkUrl512Static, { encoding: null });
    assert(icon.status === 200, 'static icon fetch ' + icon.status);
    assert(/image\//i.test(icon.type), 'static icon content-type ' + icon.type);
    assert(icon.buf && icon.buf.length > 32, 'static icon bytes');
    const cached = await req('GET', '/v1/store/static/app/389801252');
    assert(cached.status === 200 && cached.json && cached.json.app, 'cached listing json');
    console.log('ok smoke-store-static');
    process.exitCode = 0;
  } catch (err) {
    console.error('FAIL', err && err.message ? err.message : err);
    process.exitCode = 1;
  } finally {
    child.kill('SIGTERM');
    try { fs.rmSync(DATA, { recursive: true, force: true }); } catch (_) {}
  }
})();
