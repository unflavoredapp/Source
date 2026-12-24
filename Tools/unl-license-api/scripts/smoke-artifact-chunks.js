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
  fs.writeFileSync(path.join(payload, 'Info.plist'), '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.smoke</string></dict></plist>');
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

function postSparse(jobId, fileName, offset, fileSize, slice) {
  return req(
    'POST',
    `/v1/jobs/${jobId}/artifact?code=${encodeURIComponent(CODE)}&fileName=${encodeURIComponent(fileName)}`,
    {
      headers: {
        'Content-Type': 'application/octet-stream',
        'Content-Length': String(slice.length),
        'X-AS-Code': CODE,
        'X-AS-Filename': fileName,
        'X-AS-File-Offset': String(offset),
        'X-AS-File-Size': String(fileSize),
        'X-AS-Chunk-Size': String(slice.length),
        'X-AS-Upload-Id': `${jobId}:sparse:${fileSize}`,
        'Content-Range': `bytes ${offset}-${offset + slice.length - 1}/${fileSize}`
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
    const dl = await req('GET', `/v1/web/decrypt/${JOB}/download`, {
      headers: { Host: 'fairdump.com', Accept: 'application/octet-stream' }
    });
    if (dl.status !== 200) throw new Error('download failed ' + dl.status);
    if (dl.buf.length < 64) throw new Error(`download too small ${dl.buf.length}`);
    const ctype = String(dl.headers['content-type'] || '');
    const cdisp = String(dl.headers['content-disposition'] || '');
    if (!/octet-stream/i.test(ctype)) throw new Error('download Content-Type not octet-stream: ' + ctype);
    if (/application\/json/i.test(ctype)) throw new Error('download must not be JSON');
    if (!/\.ipa"/i.test(cdisp) || /\.ipa\.json/i.test(cdisp)) {
      throw new Error('download Content-Disposition must end with .ipa: ' + cdisp);
    }
    if (!/app1\.0\[FairDumpBot\]\.ipa/i.test(cdisp) || /decrypted/i.test(cdisp) || /uN|(?:^|[^A-Za-z])FairDump(?:[^A-Za-z]|$)/i.test(cdisp)) {
      throw new Error('download name must be {app}{ver}[FairDumpBot].ipa: ' + cdisp);
    }
    const stamped = path.join(DATA, 'smoke-download.ipa');
    fs.writeFileSync(stamped, dl.buf);
    const plistCheck = execFileSync('python3', ['-c', 'import plistlib,sys,zipfile; z=zipfile.ZipFile(sys.argv[1]); info=plistlib.loads(z.read("Payload/Smoke.app/Info.plist")); print(info.get("DecryptedBy",""))', stamped], { encoding: 'utf8' }).trim();
    if (plistCheck !== 'decrypted by iFetch_bot') throw new Error('Info.plist missing decrypted-by credit: ' + plistCheck);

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
    if (dl2.buf.length < 64) {
      throw new Error(`ooo download too small ${dl2.buf.length}`);
    }
    if (dl2.buf.length < 64) throw new Error('ooo download too small');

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
    if (dl3.buf.length < 64) {
      throw new Error(`dup job download too small ${dl3.buf.length}`);
    }

    // Resume GET should report completed artifact.
    const status = await req(
      'GET',
      `/v1/jobs/${JOB3}/artifact?code=${encodeURIComponent(CODE)}&total=${total3}`
    );
    if (status.status !== 200 || !status.json || !status.json.already) {
      throw new Error('resume GET missing already-completed state: ' + JSON.stringify(status.json));
    }
    if (status.json.ackBytes !== dl3.buf.length) {
      throw new Error(`resume ackBytes mismatch ${status.json.ackBytes} != ${dl3.buf.length}`);
    }

    // Sparse offset upload (out-of-order segments).
    const JOB4 = 'job_smoke_sparse_ooo';
    const db4 = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    db4.jobs[JOB4] = {
      id: JOB4,
      code: CODE,
      type: 'decrypt',
      status: 'claimed',
      phase: 'uploading',
      source: 'web',
      claimedBy: CODE,
      meta: { bundleId: 'com.example.app', versionString: '4.0', web: true },
      history: [],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    };
    fs.writeFileSync(dbPath, JSON.stringify(db4, null, 2));
    const payload4 = (() => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-ipa-'));
      const payload = path.join(dir, 'Payload', 'Smoke.app');
      fs.mkdirSync(payload, { recursive: true });
      fs.writeFileSync(path.join(payload, 'Info.plist'), '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.smoke</string></dict></plist>');
      const pad = Buffer.alloc(4 * 1024 * 1024);
      for (let i = 0; i < pad.length; i++) pad[i] = (i * 31 + 7) & 0xff;
      fs.writeFileSync(path.join(payload, 'pad.bin'), pad);
      const ipa = path.join(dir, 'out.ipa');
      execFileSync('zip', ['-qr', '-0', ipa, 'Payload'], { cwd: dir });
      const buf = fs.readFileSync(ipa);
      fs.rmSync(dir, { recursive: true, force: true });
      return buf;
    })();
    const seg = Math.max(256 * 1024, Math.floor(payload4.length / 3));
    const offsets = [];
    for (let off = 0; off < payload4.length; off += seg) offsets.push(off);
    if (offsets.length < 2) throw new Error('sparse ooo needs multiple segments');
    offsets.reverse();
    const sparseResults = await Promise.all(offsets.map((off) => {
      const slice = payload4.subarray(off, Math.min(payload4.length, off + seg));
      return postSparse(JOB4, 'sparse.ipa', off, payload4.length, slice);
    }));
    for (const res of sparseResults) {
      if (res.status !== 200) throw new Error(`sparse segment failed: ${JSON.stringify(res.json)}`);
    }
    const sparseDone = sparseResults.find((r) => r.json && r.json.downloadPath);
    if (!sparseDone) throw new Error('sparse missing downloadPath');
    if (!sparseDone.json.job || sparseDone.json.job.status !== 'completed') {
      throw new Error('sparse not completed');
    }
    const dl4 = await req('GET', `/v1/web/decrypt/${JOB4}/download`);
    if (dl4.status !== 200) throw new Error('sparse download failed ' + dl4.status);
    if (dl4.buf.length < 64) throw new Error('sparse download too small');

    // Sparse resume GET after partial upload.
    const JOB5 = 'job_smoke_sparse_resume';
    const db5 = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    db5.jobs[JOB5] = {
      id: JOB5,
      code: CODE,
      type: 'decrypt',
      status: 'claimed',
      phase: 'uploading',
      source: 'web',
      claimedBy: CODE,
      meta: { bundleId: 'com.example.app', versionString: '5.0', web: true },
      history: [],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    };
    fs.writeFileSync(dbPath, JSON.stringify(db5, null, 2));
    // Random pad so zip stays large enough to split into real holes.
    const payload5 = (() => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-ipa-'));
      const payload = path.join(dir, 'Payload', 'Smoke.app');
      fs.mkdirSync(payload, { recursive: true });
      fs.writeFileSync(path.join(payload, 'Info.plist'), '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.smoke</string></dict></plist>');
      const pad = Buffer.alloc(3 * 1024 * 1024);
      for (let i = 0; i < pad.length; i++) pad[i] = (i * 17 + 45) & 0xff;
      fs.writeFileSync(path.join(payload, 'pad.bin'), pad);
      const ipa = path.join(dir, 'out.ipa');
      execFileSync('zip', ['-qr', '-0', ipa, 'Payload'], { cwd: dir });
      const buf = fs.readFileSync(ipa);
      fs.rmSync(dir, { recursive: true, force: true });
      return buf;
    })();
    if (payload5.length < 1024 * 1024) {
      throw new Error(`sparse resume fixture too small: ${payload5.length}`);
    }
    const half = Math.floor(payload5.length / 2);
    const first = payload5.subarray(0, half);
    const midRes = await postSparse(JOB5, 'resume.ipa', 0, payload5.length, first);
    if (midRes.status !== 200) throw new Error(`sparse partial failed: ${JSON.stringify(midRes.json)}`);
    if (!midRes.json || midRes.json.mode !== 'sparse') {
      throw new Error('expected sparse mode ACK');
    }
    if (midRes.json.downloadPath) {
      throw new Error('partial sparse upload should not finalize yet');
    }
    const probe = await req(
      'GET',
      `/v1/jobs/${JOB5}/artifact?code=${encodeURIComponent(CODE)}&fileSize=${payload5.length}`
    );
    if (probe.status !== 200 || !probe.json || probe.json.mode !== 'sparse') {
      throw new Error('sparse resume GET failed: ' + JSON.stringify(probe.json));
    }
    if (!Array.isArray(probe.json.holes) || !probe.json.holes.length) {
      throw new Error('sparse resume should report holes');
    }
    // Finish remaining holes out of order.
    const hole = probe.json.holes[0];
    const restOff = hole[0];
    const rest = payload5.subarray(restOff, hole[1]);
    const finish = await postSparse(JOB5, 'resume.ipa', restOff, payload5.length, rest);
    if (finish.status !== 200 || !finish.json || !finish.json.downloadPath) {
      throw new Error('sparse resume finish failed: ' + JSON.stringify(finish.json));
    }
    const dl5 = await req('GET', `/v1/web/decrypt/${JOB5}/download`);
    if (dl5.status !== 200 || dl5.buf.length < 64) {
      throw new Error('sparse resume download mismatch');
    }

    // Sparse overlap: identical range OK; conflicting bytes → 409.
    const JOB6 = 'job_smoke_sparse_overlap';
    const db6 = JSON.parse(fs.readFileSync(dbPath, 'utf8'));
    db6.jobs[JOB6] = {
      id: JOB6,
      code: CODE,
      type: 'decrypt',
      status: 'claimed',
      phase: 'uploading',
      source: 'web',
      claimedBy: CODE,
      meta: { bundleId: 'com.example.app', versionString: '6.0', web: true },
      history: [],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    };
    fs.writeFileSync(dbPath, JSON.stringify(db6, null, 2));
    const payload6 = (() => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'unl-ipa-'));
      const payload = path.join(dir, 'Payload', 'Smoke.app');
      fs.mkdirSync(payload, { recursive: true });
      fs.writeFileSync(path.join(payload, 'Info.plist'), '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.smoke</string></dict></plist>');
      const pad = Buffer.alloc(2 * 1024 * 1024);
      for (let i = 0; i < pad.length; i++) pad[i] = (i * 13 + 9) & 0xff;
      fs.writeFileSync(path.join(payload, 'pad.bin'), pad);
      const ipa = path.join(dir, 'out.ipa');
      execFileSync('zip', ['-qr', '-0', ipa, 'Payload'], { cwd: dir });
      const buf = fs.readFileSync(ipa);
      fs.rmSync(dir, { recursive: true, force: true });
      return buf;
    })();
    const ovSeg = Math.max(128 * 1024, Math.floor(payload6.length / 4));
    const firstOv = payload6.subarray(0, ovSeg);
    const firstOvRes = await postSparse(JOB6, 'overlap.ipa', 0, payload6.length, firstOv);
    if (firstOvRes.status !== 200) {
      throw new Error(`sparse overlap seed failed: ${JSON.stringify(firstOvRes.json)}`);
    }
    // Exact identical re-upload should be idempotent (200, duplicate).
    const sameOv = await postSparse(JOB6, 'overlap.ipa', 0, payload6.length, firstOv);
    if (sameOv.status !== 200) {
      throw new Error(`identical sparse overlap should succeed: ${JSON.stringify(sameOv.json)}`);
    }
    // Conflicting bytes over the same offset must be rejected.
    const conflict = Buffer.from(firstOv);
    conflict[0] = (conflict[0] + 1) & 0xff;
    const badOv = await postSparse(JOB6, 'overlap.ipa', 0, payload6.length, conflict);
    if (badOv.status !== 409 || !badOv.json || badOv.json.error !== 'range_overlap') {
      throw new Error(`conflicting sparse overlap should 409: ${badOv.status} ${JSON.stringify(badOv.json)}`);
    }
    // Partial overlapping conflicting range also rejected.
    const overlapOff = Math.floor(ovSeg / 2);
    const overlapLen = Math.min(ovSeg, payload6.length - overlapOff);
    const partialConflict = Buffer.alloc(overlapLen, 0xee);
    const badPartial = await postSparse(
      JOB6,
      'overlap.ipa',
      overlapOff,
      payload6.length,
      partialConflict
    );
    if (badPartial.status !== 409 || !badPartial.json || badPartial.json.error !== 'range_overlap') {
      throw new Error(
        `partial conflicting overlap should 409: ${badPartial.status} ${JSON.stringify(badPartial.json)}`
      );
    }
    // Finish remaining holes with correct bytes so shared completion still works.
    const probe6 = await req(
      'GET',
      `/v1/jobs/${JOB6}/artifact?code=${encodeURIComponent(CODE)}&fileSize=${payload6.length}`
    );
    if (probe6.status !== 200 || !probe6.json || !Array.isArray(probe6.json.holes)) {
      throw new Error('overlap job resume GET failed: ' + JSON.stringify(probe6.json));
    }
    for (const hole of probe6.json.holes) {
      const slice = payload6.subarray(hole[0], hole[1]);
      const res = await postSparse(JOB6, 'overlap.ipa', hole[0], payload6.length, slice);
      if (res.status !== 200) {
        throw new Error(`overlap finish hole failed: ${JSON.stringify(res.json)}`);
      }
    }
    const dl6 = await req('GET', `/v1/web/decrypt/${JOB6}/download`);
    if (dl6.status !== 200 || dl6.buf.length < 64) {
      throw new Error('overlap job download mismatch');
    }
    if (dl6.status === 200) {
      // Shared completion path must mark artifact ready (download works).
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
