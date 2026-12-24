#!/usr/bin/env node
/**
 * Smoke: admin phone actions ride the worker heartbeat, and cancel marks the job.
 */
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
const DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-device-actions-'));
const TOKEN = 'smoke-admin-token';
const CODE = 'IL-EGXLBK-00';
const PORT = 3918;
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
    job_open: {
      id: 'job_open',
      code: CODE,
      type: 'decrypt',
      status: 'running',
      phase: 'decrypting',
      source: 'web',
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    }
  },
  mail: { messages: [], receipts: {} },
  policies: {},
  grants: {},
  deviceActions: {},
  platform: { totalVisitors: 0, dayCounts: {}, online: {}, dylibInjections: 0 }
}, null, 2));

function req(method, urlPath, body, admin) {
  return new Promise((resolve, reject) => {
    const payload = body ? JSON.stringify(body) : null;
    const r = http.request({
      hostname: '127.0.0.1',
      port: PORT,
      path: urlPath,
      method,
      headers: {
        Accept: 'application/json',
        'X-IL-Code': CODE,
        ...(admin ? { Authorization: 'Bearer ' + TOKEN } : {}),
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

    const ping = await req('POST', '/admin/actions', {
      code: CODE,
      type: 'ping',
      title: 'FairDump ping',
      body: 'check in'
    }, true);
    if (ping.status !== 200 || !ping.json?.action?.id) {
      throw new Error('ping queue failed: ' + JSON.stringify(ping));
    }

    const beat = await req('POST', '/v1/worker/heartbeat', {
      code: CODE,
      armed: true,
      busy: false,
      link: 'wifi',
      status: 'smoke',
      battery: 64,
      lowPower: false,
      appState: 'background',
      freeDiskMB: 12000
    });
    if (beat.status !== 200) throw new Error('heartbeat failed: ' + beat.body);
    if (beat.json.worker.battery !== 64 || beat.json.worker.appState !== 'background') {
      throw new Error('health fields missing: ' + JSON.stringify(beat.json.worker));
    }
    const logs = await req('GET', '/admin/users/' + encodeURIComponent(CODE) + '/logs?kind=worker', null, true);
    const workerEvents = (logs.json && (logs.json.events || logs.json.logs)) || [];
    if (!workerEvents.some((e) => String(e.message || '').includes('64%') && String(e.message || '').includes('background'))) {
      throw new Error('admin audit missing worker health: ' + JSON.stringify(logs.json));
    }
    const types = (beat.json.actions || []).map((a) => a.type);
    if (!types.includes('ping')) {
      throw new Error('heartbeat did not return ping action: ' + JSON.stringify(beat.json.actions));
    }

    const cancel = await req('POST', '/admin/actions', {
      code: CODE,
      type: 'cancel_job'
    }, true);
    if (cancel.status !== 200 || cancel.json?.job?.status !== 'cancelled') {
      throw new Error('cancel failed: ' + JSON.stringify(cancel));
    }

    const disk = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    if (disk.jobs.job_open.status !== 'cancelled') {
      throw new Error('job not cancelled on disk');
    }

    console.log('ok smoke-device-actions');
    child.kill('SIGTERM');
    process.exit(0);
  } catch (err) {
    console.error('FAIL', err && err.message ? err.message : err);
    try { child.kill('SIGKILL'); } catch (_) {}
    process.exit(1);
  }
})();
