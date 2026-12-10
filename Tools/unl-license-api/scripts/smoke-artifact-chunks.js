#!/usr/bin/env node
/** Smoke: chunked IPA artifact upload → download. */
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');

const { execFileSync } = require('child_process');

const ROOT = path.join(__dirname, '..');
const DATA = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-art-smoke-'));
const TOKEN = 'smoke-admin-token';
const CODE = 'AS-EE007-EE7-5F';
const PORT = 3913;
const JOB = 'job_smoke_chunk_1';

/** Build a valid IPA zip (~size bytes of padding, no Mach-O) for host verify. */
function makeIpa(fillByte, approxBytes) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-ipa-'));
  const payload = path.join(dir, 'Payload', 'Smoke.app');
  fs.mkdirSync(payload, { recursive: true });
  fs.writeFileSync(path.join(payload, 'Info.plist'), '<?xml version="1.0"?><plist/>');
  const pad = Math.max(0, approxBytes - 256 * 1024);
  fs.writeFileSync(path.join(payload, 'pad.bin'), Buffer.alloc(pad, fillByte));
  const ipa = path.join(dir, 'out.ipa');
  execFileSync('zip', ['-qr', ipa, 'Payload'], { cwd: dir });
  const buf = fs.readFileSync(ipa);
  fs.rmSync(dir, { recursive: true, force: true });
  return buf;
}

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

function postChunk(jobId, fileName, index, total, slice) {
  return req(
    'POST',
    `/v1/jobs/${jobId}/artifact?code=${encodeURIComponent(CODE)}&fileName=${encodeURIComponent(fileName)}`,
    {
      headers: {
        'Content-Type': 'application/octet-stream',
        'Content-Length': String(slice.length),
        'X-AS-Code': CODE,
        'X-AS-Filename': fileName,
        'X-AS-Chunk-Index': String(index),
        'X-AS-Chunk-Total': String(total)
      },
      body: slice
    }
  );
}

(async () => {
  try {
    await waitReady();
    const payload = makeIpa(0x41, 9 * 1024 * 1024);
    const chunkSize = 4 * 1024 * 1024;
    const total = Math.ceil(payload.length / chunkSize);

    // Sequential (legacy phone path).
    for (let i = 0; i < total; i++) {
      const slice = payload.subarray(i * chunkSize, Math.min(payload.length, (i + 1) * chunkSize));
      const res = await postChunk(JOB, 'demo.ipa', i, total, slice);
      if (res.status !== 200) throw new Error(`chunk ${i} failed: ${JSON.stringify(res.json)}`);
      if (i === total - 1) {
        if (!res.json || !res.json.downloadPath) throw new Error('missing downloadPath on final chunk');
        if (res.json.job.status !== 'completed') throw new Error('not completed');
      }
    }
    const dl = await req('GET', `/v1/web/decrypt/${JOB}/download`);
    if (dl.status !== 200) throw new Error('download failed ' + dl.status);
    if (dl.buf.length !== payload.length) throw new Error(`size mismatch ${dl.buf.length} != ${payload.length}`);

    // Out-of-order parallel parts (new phone path).
    const JOB2 = 'job_smoke_chunk_ooo';
    const dbPath = path.join(DATA, 'licenses.json');
    const db = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    db.jobs[JOB2] = {
      id: JOB2,
      code: CODE,
      type: 'decrypt',
      status: 'claimed',
      phase: 'uploading',
      source: 'web',
      claimedBy: CODE,
      meta: { bundleId: 'com.example.app', versionString: '2.0', web: true },
      history: [],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    };
    fs.writeFileSync(dbPath, JSON.stringify(db, null, 2));

    const payload2 = makeIpa(0x42, 9 * 1024 * 1024);
    const total2 = Math.ceil(payload2.length / chunkSize);
    const order = [];
    for (let i = 0; i < total2; i++) order.push(i);
    order.reverse(); // deliberately out of order
    // Shuffle middle so index 0 is not last (assemble still waits for all).
    if (order.length >= 3) {
      const tmp = order[0];
      order[0] = order[1];
      order[1] = tmp;
    }
    const results = await Promise.all(order.map((i) => {
      const slice = payload2.subarray(i * chunkSize, Math.min(payload2.length, (i + 1) * chunkSize));
      return postChunk(JOB2, 'ooo.ipa', i, total2, slice);
    }));
    for (const res of results) {
      if (res.status !== 200) throw new Error(`ooo chunk failed: ${JSON.stringify(res.json)}`);
    }
    const finalized = results.find((r) => r.json && r.json.downloadPath);
    if (!finalized) throw new Error('ooo missing downloadPath on assembled upload');
    if (!finalized.json.job || finalized.json.job.status !== 'completed') {
      throw new Error('ooo not completed');
    }
    const dl2 = await req('GET', `/v1/web/decrypt/${JOB2}/download`);
    if (dl2.status !== 200) throw new Error('ooo download failed ' + dl2.status);
    if (dl2.buf.length !== payload2.length) {
      throw new Error(`ooo size mismatch ${dl2.buf.length} != ${payload2.length}`);
    }
    if (!dl2.buf.equals(payload2)) throw new Error('ooo bytes mismatch');

    // Idempotent duplicate of an already-completed upload's final chunk.
    const last = total2 - 1;
    const lastSlice = payload2.subarray(last * chunkSize, Math.min(payload2.length, (last + 1) * chunkSize));
    const dup = await postChunk(JOB2, 'ooo.ipa', last, total2, lastSlice);
    if (dup.status !== 200) throw new Error(`duplicate chunk failed: ${JSON.stringify(dup.json)}`);
    if (!(dup.json && (dup.json.already || dup.json.job))) {
      throw new Error('duplicate should return already-completed job');
    }

    // Fresh job: resubmit the same middle chunk twice before finishing (idempotent).
    const JOB3 = 'job_smoke_chunk_dup';
    const db3 = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    db3.jobs[JOB3] = {
      id: JOB3,
      code: CODE,
      type: 'decrypt',
      status: 'claimed',
      phase: 'uploading',
      source: 'web',
      claimedBy: CODE,
      meta: { bundleId: 'com.example.app', versionString: '3.0', web: true },
      history: [],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    };
    fs.writeFileSync(dbPath, JSON.stringify(db3, null, 2));
    const payload3 = makeIpa(0x43, 5 * 1024 * 1024);
    const total3 = Math.ceil(payload3.length / chunkSize);
    const mid = Math.min(1, total3 - 1);
    const midSlice = payload3.subarray(mid * chunkSize, Math.min(payload3.length, (mid + 1) * chunkSize));
    const firstMid = await postChunk(JOB3, 'dup.ipa', mid, total3, midSlice);
    if (firstMid.status !== 200) throw new Error(`mid chunk failed: ${JSON.stringify(firstMid.json)}`);
    const secondMid = await postChunk(JOB3, 'dup.ipa', mid, total3, midSlice);
    if (secondMid.status !== 200) throw new Error(`mid duplicate failed: ${JSON.stringify(secondMid.json)}`);
    for (let i = 0; i < total3; i++) {
      if (i === mid) continue;
      const slice = payload3.subarray(i * chunkSize, Math.min(payload3.length, (i + 1) * chunkSize));
      const res = await postChunk(JOB3, 'dup.ipa', i, total3, slice);
      if (res.status !== 200) throw new Error(`dup job chunk ${i} failed: ${JSON.stringify(res.json)}`);
      if (i === total3 - 1 || (mid === total3 - 1 && i === total3 - 2)) {
        // finalization may land on whichever request completes the set
      }
    }
    const dl3 = await req('GET', `/v1/web/decrypt/${JOB3}/download`);
    if (dl3.status !== 200) throw new Error('dup job download failed ' + dl3.status);
    if (dl3.buf.length !== payload3.length) {
      throw new Error(`dup job size mismatch ${dl3.buf.length} != ${payload3.length}`);
    }

    // Resume GET should report completed artifact.
    const status = await req(
      'GET',
      `/v1/jobs/${JOB3}/artifact?code=${encodeURIComponent(CODE)}&total=${total3}`
    );
    if (status.status !== 200 || !status.json || !status.json.already) {
      throw new Error('resume GET missing already-completed state: ' + JSON.stringify(status.json));
    }
    if (status.json.ackBytes !== payload3.length) {
      throw new Error(`resume ackBytes mismatch ${status.json.ackBytes} != ${payload3.length}`);
    }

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
