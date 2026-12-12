#!/usr/bin/env node
/**
 * Smoke: hard-delete an AS License account via DELETE /admin/users/:code
 */
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
const DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-delete-smoke-'));
const TOKEN = 'smoke-admin-token';
const CODE = 'AS-EE007-EE7-5F';
const PORT = 3911;
const dbPath = path.join(DATA, 'licenses.json');

fs.writeFileSync(dbPath, JSON.stringify({
  licenses: {
    [CODE]: { role: 'vip', staff: true, premium: true, updatedAt: new Date().toISOString() }
  },
  installs: {
    [CODE]: {
      registeredAt: new Date().toISOString(),
      firstSeenAt: new Date().toISOString(),
      lastSeenAt: new Date().toISOString(),
      deviceModel: 'iPhone',
      heartbeatCount: 3,
      status: 'linked'
    }
  },
  appleIds: {
    'smoke@example.com': { code: CODE, boundAt: new Date().toISOString() }
  },
  certificates: { [CODE]: [{ id: 'c1', displayName: 't' }] },
  events: { [CODE]: [{ kind: 'register', at: new Date().toISOString() }] },
  sightings: { [CODE]: { count: 1 } },
  jobs: {
    j1: { id: 'j1', code: CODE, type: 'decrypt', status: 'pending' }
  },
  mail: { messages: [], receipts: { [CODE]: { m1: true } } },
  policies: {},
  grants: {},
  roleGroups: {}
}, null, 2));

function req(method, urlPath) {
  return new Promise((resolve, reject) => {
    const r = http.request({
      hostname: '127.0.0.1',
      port: PORT,
      path: urlPath,
      method,
      headers: {
        Authorization: `Bearer ${TOKEN}`,
        Accept: 'application/json'
      }
    }, (res) => {
      let body = '';
      res.on('data', (c) => { body += c; });
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(body); } catch (_) {}
        resolve({ status: res.statusCode, json, body });
      });
    });
    r.on('error', reject);
    r.end();
  });
}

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

const deadline = Date.now() + 8000;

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
    const before = await req('GET', '/admin/users');
    if (before.status !== 200) throw new Error('users before failed: ' + before.status);
    const found = (before.json.items || []).some((u) => u.code === CODE);
    if (!found) throw new Error('smoke user missing before delete');

    const del = await req('DELETE', '/admin/users/' + encodeURIComponent(CODE));
    if (del.status !== 200 || !del.json || del.json.deleted !== true) {
      throw new Error('delete failed: ' + JSON.stringify(del));
    }

    const after = await req('GET', '/admin/users');
    const still = (after.json.items || []).some((u) => u.code === CODE);
    if (still) throw new Error('user still listed after delete');

    const disk = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    if (disk.installs[CODE] || disk.licenses[CODE] || disk.appleIds['smoke@example.com']) {
      throw new Error('disk still has account rows');
    }

    console.log('ok delete-account smoke');
    process.exitCode = 0;
  } catch (err) {
    console.error('FAIL', err && err.message ? err.message : err);
    process.exitCode = 1;
  } finally {
    child.kill('SIGTERM');
    try { fs.rmSync(DATA, { recursive: true, force: true }); } catch (_) {}
  }
})();
