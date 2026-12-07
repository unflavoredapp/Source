#!/usr/bin/env node
/** Smoke: chunked IPA artifact upload → download. */
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
const DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-art-smoke-'));
const TOKEN = 'smoke-admin-token';
const CODE = 'AS-EE007-EE7-5F';
const PORT = 3913;
const JOB = 'job_smoke_chunk_1';

fs.mkdirSync(path.join(DATA, 'artifacts'), { recursive: true });
fs.writeFileSync(path.join(DATA, 'licenses.json'), JSON.stringify({
  licenses: { [CODE]: { role: 'vip' } },
  installs: { [CODE]: { registeredAt: new Date().toISOString(), status: 'registered' } },
  appleIds: {},
  certificates: {},
  events: {},
  sightings: {},
  jobs: {
    [JOB]: {
      id: JOB,
      code: CODE,
      type: 'decrypt',
      status: 'claimed',
      phase: 'uploading',
      source: 'web',
      claimedBy: CODE,
      meta: { bundleId: 'com.example.app', versionString: '1.0', web: true },
      history: [],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    }
  },
  mail: { messages: [], receipts: {} },
  policies: {},
  grants: {},
  roleGroups: {}
}, null, 2));

function req(method, urlPath, { headers = {}, body } = {}) {
  return new Promise((resolve, reject) => {
    const r = http.request({
      hostname: '127.0.0.1',
      port: PORT,
      path: urlPath,
      method,
      headers
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const buf = Buffer.concat(chunks);
        let json = null;
        try { json = JSON.parse(buf.toString('utf8')); } catch (_) {}
        resolve({ status: res.statusCode, json, buf, headers: res.headers });
      });
    });
    r.on('error', reject);
    if (body) r.end(body);
    else r.end();
  });
}

const child = spawn(process.execPath, [path.join(ROOT, 'server.js')], {
  cwd: ROOT,
  env: { ...process.env, UNL_DATA_DIR: DATA, UNL_ADMIN_TOKEN: TOKEN, PORT: String(PORT) },
  stdio: ['ignore', 'pipe', 'pipe']
});

const deadline = Date.now() + 8000;
function waitReady() {
  return new Promise((resolve, reject) => {
    const tick = async () => {
      if (Date.now() > deadline) return reject(new Error('timeout'));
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
    const payload = Buffer.alloc(9 * 1024 * 1024, 0x41); // 9 MiB → 3 chunks of 4/4/1
    const chunkSize = 4 * 1024 * 1024;
    const total = Math.ceil(payload.length / chunkSize);
    for (let i = 0; i < total; i++) {
      const slice = payload.subarray(i * chunkSize, Math.min(payload.length, (i + 1) * chunkSize));
      const res = await req(
        'POST',
        `/v1/jobs/${JOB}/artifact?code=${encodeURIComponent(CODE)}&fileName=demo.ipa`,
        {
          headers: {
            'Content-Type': 'application/octet-stream',
            'Content-Length': String(slice.length),
            'X-AS-Code': CODE,
            'X-AS-Filename': 'demo.ipa',
            'X-AS-Chunk-Index': String(i),
            'X-AS-Chunk-Total': String(total)
          },
          body: slice
        }
      );
      if (res.status !== 200) throw new Error(`chunk ${i} failed: ${JSON.stringify(res.json)}`);
      if (i === total - 1) {
        if (!res.json || !res.json.downloadPath) throw new Error('missing downloadPath on final chunk');
        if (res.json.job.status !== 'completed') throw new Error('not completed');
      }
    }
    const dl = await req('GET', `/v1/web/decrypt/${JOB}/download`);
    if (dl.status !== 200) throw new Error('download failed ' + dl.status);
    if (dl.buf.length !== payload.length) throw new Error(`size mismatch ${dl.buf.length} != ${payload.length}`);
    console.log('ok artifact-chunks smoke');
    process.exitCode = 0;
  } catch (err) {
    console.error('FAIL', err && err.message ? err.message : err);
    process.exitCode = 1;
  } finally {
    child.kill('SIGTERM');
    try { fs.rmSync(DATA, { recursive: true, force: true }); } catch (_) {}
  }
})();
