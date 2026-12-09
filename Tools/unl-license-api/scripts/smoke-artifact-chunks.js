#!/usr/bin/env node
/** Smoke: parallel + one-shot IPA artifact upload → download. */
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
const JOB2 = 'job_smoke_oneshot_1';

fs.mkdirSync(path.join(DATA, 'artifacts'), { recursive: true });
function makeJob(id) {
  return {
    id,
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
  };
}
fs.writeFileSync(path.join(DATA, 'licenses.json'), JSON.stringify({
  licenses: { [CODE]: { role: 'vip' } },
  installs: { [CODE]: { registeredAt: new Date().toISOString(), status: 'registered' } },
  appleIds: {},
  certificates: {},
  events: {},
  sightings: {},
  jobs: {
    [JOB]: makeJob(JOB),
    [JOB2]: makeJob(JOB2)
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
  env: {
    ...process.env,
    UNL_DATA_DIR: DATA,
    UNL_ADMIN_TOKEN: TOKEN,
    PORT: String(PORT),
    UNL_ARTIFACT_CHUNK_BYTES: String(4 * 1024 * 1024),
    UNL_ARTIFACT_ONESHOT_MAX: String(8 * 1024 * 1024),
    UNL_ARTIFACT_PARALLEL: '4'
  },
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

async function uploadParallel() {
  const payload = Buffer.alloc(9 * 1024 * 1024, 0x41); // 9 MiB → 3 chunks of 4/4/1
  const chunkSize = 4 * 1024 * 1024;
  const total = Math.ceil(payload.length / chunkSize);
  const uploads = [];
  for (let i = 0; i < total; i++) {
    const slice = payload.subarray(i * chunkSize, Math.min(payload.length, (i + 1) * chunkSize));
    uploads.push(req(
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
    ));
  }
  const results = await Promise.all(uploads);
  for (const res of results) {
    if (res.status !== 200) throw new Error(`chunk failed: ${JSON.stringify(res.json)}`);
  }
  const final = results.find((r) => r.json && r.json.downloadPath) || results[results.length - 1];
  if (!final.json || !final.json.downloadPath) throw new Error('missing downloadPath on parallel upload');
  if (final.json.job.status !== 'completed') throw new Error('not completed');
  const dl = await req('GET', `/v1/web/decrypt/${JOB}/download`);
  if (dl.status !== 200) throw new Error('download failed ' + dl.status);
  if (dl.buf.length !== payload.length) throw new Error(`size mismatch ${dl.buf.length} != ${payload.length}`);
}

async function uploadOneshot() {
  const payload = Buffer.alloc(3 * 1024 * 1024, 0x42);
  const res = await req(
    'POST',
    `/v1/jobs/${JOB2}/artifact?code=${encodeURIComponent(CODE)}&fileName=small.ipa`,
    {
      headers: {
        'Content-Type': 'application/octet-stream',
        'Content-Length': String(payload.length),
        'X-AS-Code': CODE,
        'X-AS-Filename': 'small.ipa'
      },
      body: payload
    }
  );
  if (res.status !== 200) throw new Error(`oneshot failed: ${JSON.stringify(res.json)}`);
  if (!res.json || res.json.job.status !== 'completed') throw new Error('oneshot not completed');
  const dl = await req('GET', `/v1/web/decrypt/${JOB2}/download`);
  if (dl.status !== 200 || dl.buf.length !== payload.length) {
    throw new Error('oneshot download mismatch');
  }
}

async function presignFallback() {
  const res = await req(
    'POST',
    `/v1/jobs/${JOB}/artifact/presign`,
    {
      headers: {
        'Content-Type': 'application/json',
        'X-AS-Code': CODE
      },
      body: Buffer.from(JSON.stringify({
        code: CODE,
        fileName: 'x.ipa',
        fileBytes: 1234
      }))
    }
  );
  if (res.status !== 200) throw new Error(`presign failed: ${JSON.stringify(res.json)}`);
  if (!res.json || res.json.direct !== true) throw new Error('expected direct fallback without S3');
}

(async () => {
  try {
    await waitReady();
    await uploadParallel();
    await uploadOneshot();
    await presignFallback();
    console.log('ok artifact-chunks smoke (parallel + oneshot + presign-fallback)');
    process.exitCode = 0;
  } catch (err) {
    console.error('FAIL', err && err.message ? err.message : err);
    process.exitCode = 1;
  } finally {
    child.kill('SIGTERM');
    try { fs.rmSync(DATA, { recursive: true, force: true }); } catch (_) {}
  }
})();
