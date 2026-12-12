#!/usr/bin/env node
/**
 * Smoke: phone worker heartbeat must persist across loadDb (POST then GET).
 * Regression for upsertInstall dropping install.worker after touchPhoneWorker.
 */
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
const DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-worker-hb-smoke-'));
const TOKEN = 'smoke-admin-token';
const CODE = 'DB-EGXLBK-00';
const PORT = 3917;
const dbPath = path.join(DATA, 'licenses.json');

fs.writeFileSync(dbPath, JSON.stringify({
  licenses: {},
  installs: {
    [CODE]: {
      code: CODE,
      firstSeenAt: new Date().toISOString(),
      lastSeenAt: new Date().toISOString(),
      heartbeatCount: 1,
      status: 'registered',
      registeredAt: new Date().toISOString()
    }
  },
  appleIds: {},
  certificates: {},
  events: {},
  sightings: {},
  jobs: {
    job_smoke: {
      id: 'job_smoke',
      code: CODE,
      type: 'decrypt',
      status: 'pending',
      phase: 'queued',
      source: 'web',
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    }
  },
  mail: { messages: [], receipts: {} },
  policies: {},
  grants: {},
  platform: { totalVisitors: 0, dayCounts: {}, online: {}, dylibInjections: 0 }
}, null, 2));

function req(method, urlPath, body) {
  return new Promise((resolve, reject) => {
    const payload = body ? JSON.stringify(body) : null;
    const r = http.request({
      hostname: '127.0.0.1',
      port: PORT,
      path: urlPath,
      method,
      headers: {
        Accept: 'application/json',
        'X-DB-Code': CODE,
        ...(payload
          ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) }
          : {})
      }
    }, (res) => {
      let raw = '';
      res.on('data', (c) => { raw += c; });
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(raw); } catch (_) {}
        resolve({ status: res.statusCode, json, body: raw });
      });
    });
    r.on('error', reject);
    if (payload) r.write(payload);
    r.end();
  });
}

const child = spawn(process.execPath, [path.join(ROOT, 'server.js')], {
  cwd: ROOT,
  env: {
    ...process.env,
    UNL_DATA_DIR: DATA,
    UNL_ADMIN_TOKEN: TOKEN,
    PORT: String(PORT),
    HOST: '127.0.0.1'
  },
  stdio: ['ignore', 'pipe', 'pipe']
});

const deadline = Date.now() + 10000;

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

    const post1 = await req('POST', '/v1/worker/heartbeat', {
      code: CODE,
      armed: true,
      busy: false,
      link: 'wifi',
      status: 'smoke'
    });
    if (post1.status !== 200 || !post1.json?.worker?.lastBeatAt) {
      throw new Error('heartbeat1 failed: ' + JSON.stringify(post1));
    }
    if (post1.json.worker.beatCount !== 1) {
      throw new Error('expected beatCount 1 got ' + post1.json.worker.beatCount);
    }

    const get1 = await req('GET', '/v1/worker?code=' + encodeURIComponent(CODE));
    if (get1.status !== 200 || !get1.json?.worker?.lastBeatAt) {
      throw new Error('GET after heartbeat lost worker: ' + JSON.stringify(get1.json));
    }
    if (get1.json.worker.beatCount !== 1) {
      throw new Error('GET beatCount mismatch: ' + get1.json.worker.beatCount);
    }
    if (get1.json.worker.armed !== true || get1.json.worker.online !== true) {
      throw new Error('GET not armed/online: ' + JSON.stringify(get1.json.worker));
    }

    const post2 = await req('POST', '/v1/worker/heartbeat', {
      code: CODE,
      armed: true,
      busy: false,
      link: 'wifi',
      status: 'smoke2'
    });
    if (post2.json?.worker?.beatCount !== 2) {
      throw new Error('beatCount did not increment (upsert wiped worker?): ' + JSON.stringify(post2.json));
    }

    const disk = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    const diskWorker = disk.installs?.[CODE]?.worker;
    if (!diskWorker?.lastBeatAt || Number(diskWorker.beatCount || 0) < 2) {
      throw new Error('disk missing worker: ' + JSON.stringify(diskWorker));
    }

    // Armed+online remaps `code` in the queue handler — must be `let`, not `const`
    // (Assignment to constant variable → HTTP 500 once heartbeats actually stick).
    const queued = await req('POST', '/v1/web/decrypt', {
      code: CODE,
      adamId: '892783415',
      trackName: 'Smoke App',
      versionString: '1.0',
      versionId: '892783415'
    });
    if (queued.status !== 201 || !queued.json?.job?.id) {
      throw new Error('web decrypt queue failed: ' + JSON.stringify(queued));
    }

    console.log('ok smoke-worker-heartbeat');
    child.kill('SIGTERM');
    process.exit(0);
  } catch (err) {
    console.error('FAIL', err && err.message ? err.message : err);
    try { child.kill('SIGKILL'); } catch (_) {}
    process.exit(1);
  }
})();
