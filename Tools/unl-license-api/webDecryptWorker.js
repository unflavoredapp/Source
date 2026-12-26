'use strict';

/**
 * Website decrypt + phone worker routes/helpers ported from main.
 * Mounted into the FairDump license API — FairPlay phone worker + web decrypt jobs.
 */
const deviceActions = require('./deviceActions');
const { spawn, spawnSync } = require('child_process');

module.exports = function mountWebDecryptWorker(deps) {
  const {
    app,
    fs,
    path,
    crypto,
    execFileSync,
    storeCatalog,
    workerCliBanner,
    ARTIFACTS_DIR,
    MAX_ARTIFACT_BYTES,
    DATA_DIR,
    loadDb,
    saveDb,
    normalizeCode,
    isLicenseCode,
    licenseCodeFrom,
    authAdmin,
    isBanned,
    resolveFeatures,
    premiumOf,
    appendEvent,
    clientIP,
    newJobId,
    upsertInstall,
  } = deps;

  function isLoopbackRequest(req) {
    const remote = String((req.socket && req.socket.remoteAddress) || '');
    return remote === '127.0.0.1' || remote === '::1' || remote.endsWith('127.0.0.1');
  }

  function trustedWebsiteRequest(req) {
    const expected = String(process.env.UNL_ADMIN_TOKEN || process.env.IPALORE_INTERNAL_TOKEN || '').trim();
    const got = String(req.get('x-ipalore-internal') || '').trim();
    return Boolean(expected) && got === expected && isLoopbackRequest(req);
  }

  function webDecryptActor(req) {
    const trusted = trustedWebsiteRequest(req);
    const forwarded = String(req.get('x-forwarded-for') || '').split(',')[0].trim();
    const ip = isLoopbackRequest(req) && forwarded ? forwarded : (
      (req.socket && req.socket.remoteAddress) || clientIP(req)
    );
    return {
      ip: ip || null,
      userAgent: String(req.get('user-agent') || '').slice(0, 240) || null,
      userId: trusted ? String(req.get('x-ipalore-user-id') || '').trim().slice(0, 32) : '',
      username: trusted ? String(req.get('x-ipalore-username') || '').trim().slice(0, 64) : '',
      source: trusted ? 'website' : 'direct'
    };
  }

  function recordWebDecryptLog(db, req, entry) {
    const actor = webDecryptActor(req);
    const list = Array.isArray(db.webDecryptLogs) ? db.webDecryptLogs : [];
    list.unshift({
      at: new Date().toISOString(),
      action: entry.action || 'queued',
      jobId: entry.jobId || '',
      adamId: entry.adamId || '',
      trackName: entry.trackName || '',
      versionString: entry.versionString || '',
      reason: entry.reason || '',
      ip: actor.ip,
      userAgent: actor.userAgent,
      userId: actor.userId,
      username: actor.username,
      source: actor.source
    });
    db.webDecryptLogs = list.slice(0, 400);
  }

  const pendingJobWakeListeners = new Map();
  /** jobId → Set of long-poll response objects waiting for VPS to request a pull. */
  const pullAwaiters = new Map();
  /** jobId → true once VPS has requested the decrypted IPA. */
  const pullRequested = new Map();
  const WORKER_ONLINE_MS = 45 * 1000;

  function wakePullAwaiters(jobId, payload) {
    const id = String(jobId || '').trim();
    if (!id) return 0;
    const set = pullAwaiters.get(id);
    if (!set || set.size === 0) return 0;
    let n = 0;
    for (const res of [...set]) {
      try {
        if (!res.headersSent) {
          res.json(payload);
          n += 1;
        }
      } catch (_) {}
      set.delete(res);
    }
    if (set.size === 0) pullAwaiters.delete(id);
    return n;
  }

  function dayKey(date = new Date()) {
    const d = date instanceof Date ? date : new Date(date);
    const y = d.getUTCFullYear();
    const m = String(d.getUTCMonth() + 1).padStart(2, '0');
    const day = String(d.getUTCDate()).padStart(2, '0');
    return `${y}-${m}-${day}`;
  }

  function ensurePlatform(db) {
    if (!db.platform || typeof db.platform !== 'object' || Array.isArray(db.platform)) {
      db.platform = {
        totalVisitors: 0,
        dayCounts: {},
        online: {},
        dylibInjections: 0
      };
    }
    if (!db.platform.dayCounts || typeof db.platform.dayCounts !== 'object') {
      db.platform.dayCounts = {};
    }
    if (!db.platform.online || typeof db.platform.online !== 'object') {
      db.platform.online = {};
    }
    db.platform.totalVisitors = Number(db.platform.totalVisitors || 0) || 0;
    db.platform.dylibInjections = Number(db.platform.dylibInjections || 0) || 0;
    return db.platform;
  }

  function publicPlatformStats(db, { session = '', touch = false } = {}) {
    const platform = ensurePlatform(db);
    const now = Date.now();
    const ONLINE_MS = 2 * 60 * 1000;
    const sid = String(session || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 64);

    if (touch && sid) {
      const prev = platform.online[sid];
      const isNew = !prev;
      platform.online[sid] = now;
      if (isNew) {
        platform.totalVisitors = Number(platform.totalVisitors || 0) + 1;
        const key = dayKey();
        platform.dayCounts[key] = Number(platform.dayCounts[key] || 0) + 1;
      }
    }

    // Prune stale online sessions + old day buckets.
    for (const [id, seen] of Object.entries(platform.online)) {
      if (!Number.isFinite(Number(seen)) || now - Number(seen) > ONLINE_MS * 3) {
        delete platform.online[id];
      }
    }
    const keys = Object.keys(platform.dayCounts).sort();
    while (keys.length > 40) {
      delete platform.dayCounts[keys.shift()];
    }

    let visitors24h = 0;
    for (let i = 0; i < 2; i += 1) {
      const d = new Date(now - i * 86400000);
      visitors24h += Number(platform.dayCounts[dayKey(d)] || 0);
    }

    let totalDecrypts = 0;
    for (const job of Object.values(db.jobs || {})) {
      if (job && job.type === 'decrypt' && job.status === 'completed') totalDecrypts += 1;
    }

    const onlineNow = Object.values(platform.online)
      .filter((seen) => Number.isFinite(Number(seen)) && now - Number(seen) <= ONLINE_MS)
      .length;

    const phoneWorkers = summarizePhoneWorkers(db, now);

    return {
      ok: true,
      totalDecrypts,
      dylibInjections: Number(platform.dylibInjections || 0),
      totalVisitors: Number(platform.totalVisitors || 0),
      visitors24h,
      onlineNow,
      phoneWorkersOnline: phoneWorkers.online,
      phoneWorkersBusy: phoneWorkers.busy,
      live: true
    };
  }

  /** How long a phone worker heartbeat stays "online" without a refresh. */

  function ensureWorkerState(install) {
    if (!install.worker || typeof install.worker !== 'object' || Array.isArray(install.worker)) {
      install.worker = {
        lastBeatAt: null,
        armed: false,
        busy: false,
        status: null,
        link: null,
        jobId: null,
        systemVersion: null,
        version: null,
        build: null,
        beatCount: 0
      };
    }
    return install.worker;
  }

  function workerIsOnline(worker, now = Date.now()) {
    if (!worker || !worker.lastBeatAt) return false;
    const t = Date.parse(String(worker.lastBeatAt));
    return Number.isFinite(t) && (now - t) <= WORKER_ONLINE_MS;
  }

  function publicWorkerView(worker, now = Date.now()) {
    if (!worker) {
      return {
        online: false,
        armed: false,
        busy: false,
        status: null,
        link: null,
        jobId: null,
        lastBeatAt: null,
        systemVersion: null,
        version: null,
        build: null,
        beatCount: 0,
        battery: null,
        lowPower: null,
        appState: null,
        freeDiskMB: null
      };
    }
    const online = workerIsOnline(worker, now);
    return {
      online,
      armed: online && worker.armed === true,
      busy: online && worker.busy === true,
      status: worker.status != null ? String(worker.status) : null,
      link: worker.link != null ? String(worker.link) : null,
      jobId: worker.jobId != null ? String(worker.jobId) : null,
      lastBeatAt: worker.lastBeatAt || null,
      systemVersion: worker.systemVersion || null,
      version: worker.version || null,
      build: worker.build || null,
      beatCount: Number(worker.beatCount || 0),
      battery: worker.battery == null ? null : Number(worker.battery),
      lowPower: worker.lowPower == null ? null : Boolean(worker.lowPower),
      appState: worker.appState != null ? String(worker.appState) : null,
      freeDiskMB: worker.freeDiskMB == null ? null : Number(worker.freeDiskMB)
    };
  }

  function summarizePhoneWorkers(db, now = Date.now()) {
    let online = 0;
    let busy = 0;
    let armed = 0;
    for (const install of Object.values(db.installs || {})) {
      const worker = install && install.worker;
      if (!workerIsOnline(worker, now)) continue;
      online += 1;
      if (worker.armed) armed += 1;
      if (worker.busy) busy += 1;
    }
    return { online, busy, armed };
  }

  /** Prefer the requested code when it is armed+online; else any armed online phone. */
  function pickArmedOnlineWorkerCode(db, preferred, now = Date.now()) {
    const pref = normalizeCode(preferred || '');
    if (pref && db.installs[pref]) {
      const worker = db.installs[pref].worker;
      if (workerIsOnline(worker, now) && worker.armed) return pref;
    }
    let busyFallback = null;
    for (const [code, install] of Object.entries(db.installs || {})) {
      const worker = install && install.worker;
      if (!workerIsOnline(worker, now) || !worker.armed) continue;
      if (!worker.busy) return code;
      if (!busyFallback) busyFallback = code;
    }
    return busyFallback;
  }

  function touchPhoneWorker(db, code, body = {}, req) {
    const key = normalizeCode(code);
    if (!db.installs[key]) {
      db.installs[key] = {
        code: key,
        firstSeenAt: new Date().toISOString(),
        lastSeenAt: new Date().toISOString(),
        heartbeatCount: 0
      };
    }
    // Census upsert first (preserves install.worker). Then apply beat fields on the
    // install object that will actually be saved — never mutate then replace.
    if (req) {
      try { upsertInstall(db, key, body, req); } catch (_) {}
    }
    const install = db.installs[key];
    const worker = ensureWorkerState(install);
    const nowIso = new Date().toISOString();
    worker.lastBeatAt = nowIso;
    worker.beatCount = Number(worker.beatCount || 0) + 1;
    if (body.armed != null) worker.armed = Boolean(body.armed);
    if (body.busy != null) worker.busy = Boolean(body.busy);
    if (body.status != null) worker.status = String(body.status).slice(0, 240);
    if (body.link != null) worker.link = String(body.link).slice(0, 40);
    if (body.jobId != null) {
      const jid = String(body.jobId || '').trim();
      worker.jobId = jid || null;
    } else if (body.busy === false) {
      // Idle heartbeat without jobId → drop stale Active job (older app builds omit the field).
      worker.jobId = null;
    }
    if (body.systemVersion != null) worker.systemVersion = String(body.systemVersion).slice(0, 32);
    if (body.version != null) worker.version = String(body.version).slice(0, 32);
    if (body.build != null) worker.build = String(body.build).slice(0, 32);
    if (body.battery != null && Number.isFinite(Number(body.battery))) {
      worker.battery = Math.max(-1, Math.min(100, Math.round(Number(body.battery))));
    }
    if (body.lowPower != null) worker.lowPower = Boolean(body.lowPower);
    if (body.appState != null) worker.appState = String(body.appState).slice(0, 24);
    if (body.freeDiskMB != null && Number.isFinite(Number(body.freeDiskMB))) {
      worker.freeDiskMB = Math.max(0, Math.round(Number(body.freeDiskMB)));
    }
    install.lastSeenAt = nowIso;
    maybeAppendWorkerAudit(db, key, worker, req);
    return publicWorkerView(worker);
  }

  function workerAuditKey(worker) {
    const battery = worker.battery == null || !Number.isFinite(Number(worker.battery))
      ? ''
      : String(Math.floor(Number(worker.battery) / 10) * 10);
    return [
      worker.armed ? '1' : '0',
      worker.busy ? '1' : '0',
      worker.link || '',
      worker.appState || '',
      battery,
      worker.lowPower ? '1' : '0',
      worker.jobId || ''
    ].join('|');
  }

  function workerAuditMessage(worker) {
    const bits = ['Phone worker'];
    bits.push(worker.armed ? 'armed' : 'disarmed');
    if (worker.busy) bits.push('busy');
    if (worker.link) bits.push(String(worker.link));
    if (worker.appState) bits.push(String(worker.appState));
    if (worker.battery != null && Number(worker.battery) >= 0) bits.push(`${worker.battery}%`);
    if (worker.lowPower) bits.push('low power');
    if (worker.freeDiskMB != null) bits.push(`${worker.freeDiskMB} MB free`);
    if (worker.jobId) bits.push(`job ${worker.jobId}`);
    if (worker.status) bits.push(String(worker.status).slice(0, 80));
    return bits.join(' · ');
  }

  function maybeAppendWorkerAudit(db, code, worker, req) {
    if (typeof appendEvent !== 'function') return;
    const key = workerAuditKey(worker);
    if (worker.lastAuditKey === key) return;
    worker.lastAuditKey = key;
    appendEvent(db, code, {
      kind: 'worker',
      message: workerAuditMessage(worker),
      ip: req ? clientIP(req) : null,
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: {
        armed: Boolean(worker.armed),
        busy: Boolean(worker.busy),
        link: worker.link || null,
        appState: worker.appState || null,
        battery: worker.battery == null ? null : Number(worker.battery),
        lowPower: worker.lowPower == null ? null : Boolean(worker.lowPower),
        freeDiskMB: worker.freeDiskMB == null ? null : Number(worker.freeDiskMB),
        jobId: worker.jobId || null,
        status: worker.status || null
      }
    });
  }

  app.get(['/v1/platform/stats', '/platform/stats'], (req, res) => {
    const db = loadDb();
    const session = String(req.query.session || '');
    const stats = publicPlatformStats(db, { session, touch: false });
    res.json(stats);
  });

  app.post(['/v1/platform/stats', '/platform/stats'], (req, res) => {
    const db = loadDb();
    const body = req.body || {};
    const session = String(body.session || req.query.session || '');
    const stats = publicPlatformStats(db, { session, touch: true });
    saveDb(db);
    res.json(stats);
  });



  function artifactPathFor(jobId) {
    const safe = String(jobId || '').replace(/[^a-zA-Z0-9_-]/g, '');
    return path.join(ARTIFACTS_DIR, `${safe}.ipa`);
  }

  /** VPS-staged FairPlay-encrypted IPA for phone decrypt-only jobs. */
  function encryptedArtifactPathFor(jobId) {
    const safe = String(jobId || '').replace(/[^a-zA-Z0-9_-]/g, '');
    return path.join(ARTIFACTS_DIR, `${safe}.encrypted.ipa`);
  }

  function libraryPullPathFor(jobId) {
    return `${artifactPathFor(jobId)}.pull`;
  }

  const LIBRARY_PULL_CHUNK = 4 * 1024 * 1024;

  function encryptedReadyFor(jobId) {
    try {
      const p = encryptedArtifactPathFor(jobId);
      return fs.existsSync(p) && fs.statSync(p).size > 64;
    } catch (_) {
      return false;
    }
  }

  /** Cheap sidecar for live upload % — avoids rewriting licenses.json on every chunk. */
  function uploadProgressPathFor(jobId) {
    return `${artifactPathFor(jobId)}.upload-progress.json`;
  }

  function readUploadProgress(jobId) {
    try {
      const raw = fs.readFileSync(uploadProgressPathFor(jobId), 'utf8');
      const parsed = JSON.parse(raw);
      return parsed && typeof parsed === 'object' ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  function writeUploadProgressRaw(jobId, fields) {
    const dest = uploadProgressPathFor(jobId);
    const tmp = `${dest}.tmp.${process.pid}.${Date.now()}.${crypto.randomBytes(3).toString('hex')}`;
    try {
      fs.writeFileSync(tmp, JSON.stringify(fields));
      fs.renameSync(tmp, dest);
      return true;
    } catch (_) {
      try { fs.unlinkSync(tmp); } catch (_) {}
      return false;
    }
  }

  /**
   * Monotonic sidecar write — never let a slower parallel chunk overwrite a newer
   * received-count / byte total for the same upload session (chunkTotal).
   */
  function writeUploadProgressMonotonic(jobId, fields) {
    const nextReceived = Number(fields && fields.uploadChunksReceived) || 0;
    const nextTotal = Number(fields && fields.uploadChunkTotal) || 0;
    const nextBytes = Number(fields && fields.fileBytes) || 0;
    const prev = readUploadProgress(jobId);
    if (prev) {
      const prevReceived = Number(prev.uploadChunksReceived) || 0;
      const prevTotal = Number(prev.uploadChunkTotal) || 0;
      const prevBytes = Number(prev.fileBytes) || 0;
      // Same session: only advance (or refresh equal count with >= bytes).
      if (prevTotal === nextTotal && nextTotal > 0) {
        if (nextReceived < prevReceived) return false;
        if (nextReceived === prevReceived && nextBytes < prevBytes) return false;
      }
    }
    const merged = {
      ...(prev || {}),
      ...(fields || {})
    };
    // Keep session identity fields if a writer omitted them.
    if (merged.chunkSize == null && prev && prev.chunkSize != null) merged.chunkSize = prev.chunkSize;
    if (merged.fileSize == null && prev && prev.fileSize != null) merged.fileSize = prev.fileSize;
    if (!merged.uploadId && prev && prev.uploadId) merged.uploadId = prev.uploadId;
    return writeUploadProgressRaw(jobId, merged);
  }

  function clearUploadProgress(jobId) {
    try { fs.unlinkSync(uploadProgressPathFor(jobId)); } catch (_) {}
  }

  /** Finished chunk indexes currently on disk (bare chunk-N only). */
  function listFinishedChunks(partsDir, chunkTotal) {
    try {
      return fs.readdirSync(partsDir)
        .map((name) => {
          const m = /^chunk-(\d+)$/.exec(name);
          return m ? Number(m[1]) : NaN;
        })
        .filter((n) => Number.isInteger(n) && n >= 0 && n < chunkTotal)
        .sort((a, b) => a - b);
    } catch (_) {
      return [];
    }
  }

  /**
   * Publish a finished part atomically. Unique *.partial.* temps avoid concurrent
   * writers clobbering the same path. Duplicate submissions with the same byte
   * length keep the existing chunk (idempotent).
   */
  function filesIdenticalSync(aPath, bPath, bytes) {
    if (!(bytes > 0)) return false;
    const bufA = Buffer.alloc(Math.min(1024 * 1024, bytes));
    const bufB = Buffer.alloc(bufA.length);
    const fdA = fs.openSync(aPath, 'r');
    const fdB = fs.openSync(bPath, 'r');
    try {
      let pos = 0;
      while (pos < bytes) {
        const want = Math.min(bufA.length, bytes - pos);
        const nA = fs.readSync(fdA, bufA, 0, want, pos);
        const nB = fs.readSync(fdB, bufB, 0, want, pos);
        if (nA !== nB || nA <= 0) return false;
        if (Buffer.compare(bufA.subarray(0, nA), bufB.subarray(0, nB)) !== 0) return false;
        pos += nA;
      }
      return pos === bytes;
    } finally {
      try { fs.closeSync(fdA); } catch (_) {}
      try { fs.closeSync(fdB); } catch (_) {}
    }
  }

  function publishChunkAtomically(tmpPath, partFinal, bytes) {
    if (fs.existsSync(partFinal)) {
      let existing = -1;
      try { existing = fs.statSync(partFinal).size; } catch (_) {}
      if (existing === bytes) {
        // Same length is not enough — keep only when bytes match (idempotent retry).
        if (filesIdenticalSync(tmpPath, partFinal, bytes)) {
          try { fs.unlinkSync(tmpPath); } catch (_) {}
          return { published: false, duplicate: true, bytes: existing };
        }
        // Conflicting payload for the same part name — refuse to clobber silently.
        try { fs.unlinkSync(tmpPath); } catch (_) {}
        const err = new Error(`Conflicting part bytes for ${path.basename(partFinal)}`);
        err.code = 'PART_CONTENT_CONFLICT';
        throw err;
      }
    }
    try {
      // Prefer replace via rename onto final name (atomic on same filesystem).
      try { fs.unlinkSync(partFinal); } catch (_) {}
      fs.renameSync(tmpPath, partFinal);
    } catch (err) {
      try { fs.unlinkSync(tmpPath); } catch (_) {}
      throw err;
    }
    let finalSize = bytes;
    try { finalSize = fs.statSync(partFinal).size; } catch (_) {}
    if (finalSize !== bytes) {
      try { fs.unlinkSync(partFinal); } catch (_) {}
      const err = new Error(`Chunk size mismatch after publish (${finalSize} != ${bytes})`);
      err.code = 'CHUNK_SIZE_MISMATCH';
      throw err;
    }
    return { published: true, duplicate: false, bytes: finalSize };
  }

  /** Require every chunk-0..N-1, return per-part sizes. */
  function requireAllChunks(partsDir, chunkTotal) {
    const missing = [];
    const sizes = [];
    for (let i = 0; i < chunkTotal; i++) {
      const partPath = path.join(partsDir, `chunk-${i}`);
      if (!fs.existsSync(partPath)) {
        missing.push(i);
        sizes.push(0);
        continue;
      }
      try {
        sizes.push(fs.statSync(partPath).size);
      } catch (_) {
        missing.push(i);
        sizes.push(0);
      }
    }
    if (missing.length) {
      const err = new Error(`Missing chunk ${missing[0]} during assemble`);
      err.code = 'CHUNK_MISSING';
      err.missing = missing[0];
      err.missingAll = missing;
      throw err;
    }
    return sizes;
  }

  /** Concatenate chunk-N part files into one IPA without loading the whole file into RAM. */
  function assembleChunkPartsSync(partsDir, chunkTotal, assembledPath) {
    const partSizes = requireAllChunks(partsDir, chunkTotal);
    const expectedBytes = partSizes.reduce((sum, n) => sum + n, 0);
    if (expectedBytes <= 0) {
      const err = new Error('Assembled artifact would be empty');
      err.code = 'ARTIFACT_EMPTY';
      throw err;
    }
    if (expectedBytes > MAX_ARTIFACT_BYTES) {
      const err = new Error(`Artifact exceeds ${MAX_ARTIFACT_BYTES} bytes`);
      err.code = 'ARTIFACT_TOO_LARGE';
      throw err;
    }

    const outFd = fs.openSync(assembledPath, 'w');
    const buf = Buffer.alloc(1024 * 1024);
    let written = 0;
    try {
      for (let i = 0; i < chunkTotal; i++) {
        const partPath = path.join(partsDir, `chunk-${i}`);
        const inFd = fs.openSync(partPath, 'r');
        try {
          let n;
          while ((n = fs.readSync(inFd, buf, 0, buf.length, null)) > 0) {
            fs.writeSync(outFd, buf, 0, n);
            written += n;
          }
        } finally {
          try { fs.closeSync(inFd); } catch (_) {}
        }
      }
    } catch (err) {
      try { fs.closeSync(outFd); } catch (_) {}
      try { fs.unlinkSync(assembledPath); } catch (_) {}
      throw err;
    }
    try { fs.closeSync(outFd); } catch (_) {}

    if (written !== expectedBytes) {
      try { fs.unlinkSync(assembledPath); } catch (_) {}
      const err = new Error(`Assemble write mismatch (${written} != ${expectedBytes})`);
      err.code = 'ASSEMBLE_SIZE_MISMATCH';
      throw err;
    }
    verifyAssembledArtifact(assembledPath, expectedBytes);
    return { bytes: expectedBytes, partSizes };
  }

  /** Size + ZIP local-file magic check before host cryptid verify. */
  function verifyAssembledArtifact(assembledPath, expectedBytes) {
    let st;
    try {
      st = fs.statSync(assembledPath);
    } catch (err) {
      const e = new Error('Assembled artifact missing');
      e.code = 'ARTIFACT_MISSING';
      throw e;
    }
    if (!Number.isFinite(expectedBytes) || expectedBytes <= 0) {
      const err = new Error('Assembled artifact empty');
      err.code = 'ARTIFACT_EMPTY';
      throw err;
    }
    if (st.size !== expectedBytes) {
      const err = new Error(`Assembled size mismatch (${st.size} != ${expectedBytes})`);
      err.code = 'ASSEMBLE_SIZE_MISMATCH';
      throw err;
    }
    if (st.size < 22) {
      const err = new Error('Assembled artifact too small to be an IPA');
      err.code = 'ARTIFACT_TOO_SMALL';
      throw err;
    }
    const magic = Buffer.alloc(4);
    const fd = fs.openSync(assembledPath, 'r');
    try {
      fs.readSync(fd, magic, 0, 4, 0);
    } finally {
      try { fs.closeSync(fd); } catch (_) {}
    }
    // ZIP local file header or empty/spanned archive signatures start with PK.
    if (magic[0] !== 0x50 || magic[1] !== 0x4b) {
      const err = new Error('Assembled artifact is not a ZIP/IPA (bad magic)');
      err.code = 'ARTIFACT_BAD_MAGIC';
      throw err;
    }
    // PK magic alone is not enough — truncated/scrambled uploads still start with PK.
    // Require a readable central directory before host FairPlay verify.
    if (!zipHasCentralDirectory(assembledPath)) {
      const err = new Error('Assembled artifact is not a valid ZIP (missing end-of-central-directory)');
      err.code = 'ARTIFACT_BAD_ZIP';
      throw err;
    }
    return st.size;
  }

  /** True when the file has a ZIP EOCD (incl. ZIP64 locator) near the end. */
  function zipHasCentralDirectory(filePath) {
    let st;
    try {
      st = fs.statSync(filePath);
    } catch (_) {
      return false;
    }
    if (!st || st.size < 22) return false;
    const maxComment = 0xffff;
    const scan = Math.min(st.size, 22 + maxComment + 64);
    const buf = Buffer.alloc(scan);
    const fd = fs.openSync(filePath, 'r');
    try {
      fs.readSync(fd, buf, 0, scan, st.size - scan);
    } finally {
      try { fs.closeSync(fd); } catch (_) {}
    }
    // EOCD signature 50 4b 05 06 — search from the end.
    for (let i = buf.length - 22; i >= 0; i--) {
      if (buf[i] === 0x50 && buf[i + 1] === 0x4b && buf[i + 2] === 0x05 && buf[i + 3] === 0x06) {
        return true;
      }
    }
    // ZIP64 end-of-central-directory locator 50 4b 06 07.
    for (let i = buf.length - 20; i >= 0; i--) {
      if (buf[i] === 0x50 && buf[i + 1] === 0x4b && buf[i + 2] === 0x06 && buf[i + 3] === 0x07) {
        return true;
      }
    }
    return false;
  }

  /**
   * Apply upload milestone fields only when newer than what is already persisted.
   * Returns false when skipped (stale, or job already past uploading).
   */
  function applyUploadMilestoneIfNewer(liveJob, {
    chunkTotal,
    receivedList,
    uploadFill,
    uploadMsg,
    overallPct,
    fileName,
    nowUpload
  }) {
    if (!liveJob) return false;
    const status = String(liveJob.status || '');
    const phase = String(liveJob.phase || '');
    if (status === 'completed' && liveJob.meta && liveJob.meta.artifactReady) return false;
    if (phase === 'assembling' || phase === 'verifying' || phase === 'uploaded') return false;
    if (status === 'failed' && phase === 'verify_failed') return false;

    const prevTotal = Number(liveJob.meta && liveJob.meta.uploadChunkTotal);
    const prevReceived = Array.isArray(liveJob.meta && liveJob.meta.uploadChunksReceived)
      ? liveJob.meta.uploadChunksReceived.length
      : Number(liveJob.meta && liveJob.meta.uploadChunkNext) || 0;
    const prevPct = Number(liveJob.meta && liveJob.meta.uploadPercent) || 0;
    if (Number.isFinite(prevTotal) && prevTotal === chunkTotal) {
      if (receivedList.length < prevReceived) return false;
      if (receivedList.length === prevReceived && uploadFill < prevPct) return false;
    }

    liveJob.meta = {
      ...(liveJob.meta || {}),
      fileName,
      uploadChunkTotal: chunkTotal,
      uploadChunksReceived: receivedList,
      uploadChunkNext: receivedList.length,
      uploadPercent: uploadFill,
      progressMessage: `${uploadMsg} · ${overallPct}%`,
      progressPercent: overallPct
    };
    liveJob.status = 'running';
    liveJob.phase = 'uploading';
    liveJob.error = null;
    liveJob.updatedAt = nowUpload;
    liveJob.history = Array.isArray(liveJob.history) ? liveJob.history : [];
    const prevHist = liveJob.history[liveJob.history.length - 1];
    if (!(prevHist && prevHist.message === uploadMsg && prevHist.phase === 'uploading')) {
      liveJob.history.push({
        at: nowUpload,
        phase: 'uploading',
        status: 'running',
        message: uploadMsg,
        percent: overallPct,
        uploadPercent: uploadFill
      });
    }
    if (liveJob.history.length > 500) liveJob.history = liveJob.history.slice(-500);
    return true;
  }

  /** Brand tag for Safari’s “Do you want to download …” sheet. */
  function downloadBrandTagForReq(req) {
    const host = String(
      (req && (req.get('x-forwarded-host') || req.get('host'))) || ''
    )
      .split(',')[0]
      .trim()
      .toLowerCase();
    if (host.includes('delvek.bot')) return '[DELvEK.BoT]';
    return '[FairDumpBot]';
  }

  /**
   * FairDump: `YouTube21.49.5[FairDumpBot].ipa` (app + version + brand).
   * Legacy Delvek host keeps `uN` + `[DELvEK.BoT]`.
   */
  function artifactDownloadName(job, brandTag = '') {
    const meta = (job && job.meta) || {};
    const app = String(meta.trackName || '')
      .replace(/[^\w.\-]+/g, '')
      .replace(/\.+$/g, '');
    const version = String(meta.versionString || '').replace(/[^\w.\-]+/g, '');
    const tag = String(brandTag || '');
    const platform = String(meta.platform || '').toLowerCase();
    const plat = platform === 'appletv' || platform === 'tvos'
      ? 'tvOS'
      : platform === 'visionos'
        ? 'visionOS'
        : platform === 'ipad' || platform === 'ipados'
          ? 'iPadOS'
          : platform === 'watchos'
            ? 'watchOS'
            : '';
    if (tag === '[DELvEK.BoT]') {
      return `uN${app}${version}${tag}.ipa`;
    }
    if (tag && plat) {
      return `${app || 'app'}_(${plat})_${version || 'app'}[FairDumpBot].ipa`;
    }
    if (tag) {
      return `${app || 'app'}${version}[FairDumpBot].ipa`;
    }
    let name = meta.fileName
      ? String(meta.fileName)
      : `${app || 'app'}${version ? `_${version}` : ''}.ipa`;
    name = name
      .replace(/\[DELvEK\.BoT\]/gi, '')
      .replace(/[^\w.\[\]\-]+/g, '_')
      .replace(/\.json$/i, '');
    if (!/\.ipa$/i.test(name)) name += '.ipa';
    return name.replace(/(\.ipa)+$/i, '.ipa') || 'app.ipa';
  }

  function brandedWebIpaName(job) {
    return artifactDownloadName(job, '[FairDumpBot]');
  }

  function stampDecryptedBy(ipaPath) {
    const script = path.join(__dirname, 'scripts', 'stamp_ifetch_plist.py');
    if (!fs.existsSync(script) || !fs.existsSync(ipaPath)) {
      throw new Error('stamp_ifetch_plist unavailable');
    }
    execFileSync('python3', [script, ipaPath], {
      encoding: 'utf8',
      timeout: 180000,
      maxBuffer: 2 * 1024 * 1024
    });
    return fs.statSync(ipaPath).size;
  }

  /** Swap phone upload names (…-decrypted.ipa) for the public uN… brand name. */
  function rewriteBrandedIpaText(text, job) {
    if (text == null || text === '') return text;
    const branded = brandedWebIpaName(job);
    let out = String(text);
    const metaName = job && job.meta && job.meta.fileName ? String(job.meta.fileName) : '';
    if (metaName && metaName !== branded) {
      out = out.split(metaName).join(branded);
    }
    out = out.replace(/[\w.\-]+-decrypted\.ipa(?:\.json)?/gi, branded);
    return out;
  }

  function isDecryptSummaryLine(message) {
    const text = String(message || '');
    return / · Total /.test(text)
      || /^\d+ decrypted\b/.test(text)
      || / of (?:decrypt|job) total\b/.test(text)
      || /^(?:Store|Extract|SINF|FairPlay|Verify|Pack|Upload|VPS pull) \d/.test(text)
      || /^\S+ (?:MB|KB|GB) (?:->|→) /.test(text);
  }

  function redactDecryptLogLine(message) {
    let text = String(message || '');
    if (!text) return '';
    if (text === '— diagnostics —') return '';
    if (/^(?:📈|🐢|📄|🧬|🧾|📱)\s/.test(text)) return '';
    text = text.replace(/[\u{1F300}-\u{1FAFF}\u{2300}-\u{23FF}\u{2600}-\u{27BF}\u{FE0F}▸]/gu, '');
    text = text.replace(/→/g, '->');
    text = text.replace(/\s+/g, ' ').trim();
    if (!text) return '';
    text = text.replace(/job_[A-Za-z0-9]+/g, '[job]');
    text = text.replace(/\b(?:IL|DB|AS|UNL)-[A-Z0-9]+(?:-[A-Z0-9]+)+\b/gi, '[device]');
    text = text.replace(/(?:\/private)?\/var\/mobile\/Containers\/\S+/g, '[container]');
    text = text.replace(/\/var\/containers\/Bundle\/Application\/\S+/gi, '[container]');
    return text;
  }

  function publicJobLogs(job) {
    const history = Array.isArray(job && job.history) ? job.history : [];
    const seenSummary = new Set();
    return history.slice(-300).map((row) => {
      const at = row && row.at ? String(row.at) : null;
      const phase = row && row.phase != null ? String(row.phase) : null;
      const status = row && row.status != null ? String(row.status) : null;
      let message = row && row.message != null
        ? String(row.message)
        : (row && row.error ? String(row.error) : null);
      if (job && job.source === 'web' && message) {
        message = rewriteBrandedIpaText(message, job);
      }
      if (message) message = redactDecryptLogLine(message);
      if (!message) return null;
      if (isDecryptSummaryLine(message)) {
        if (seenSummary.has(message)) return null;
        seenSummary.add(message);
      }
      const percent = row && row.percent != null && Number.isFinite(Number(row.percent))
        ? Number(row.percent)
        : null;
      const uploadPercent = row && row.uploadPercent != null && Number.isFinite(Number(row.uploadPercent))
        ? Number(row.uploadPercent)
        : null;
      return { at, phase, status, message, percent, uploadPercent };
    }).filter(Boolean);
  }

  function appendHistoryMessages(job, now, messages, opts = {}) {
    const list = Array.isArray(messages) ? messages : [];
    if (!list.length) return 0;
    job.history = Array.isArray(job.history) ? job.history : [];
    let added = 0;
    for (const raw of list) {
      const message = String(raw == null ? '' : raw).trim();
      if (!message) continue;
      const prev = job.history[job.history.length - 1];
      if (prev && prev.message === message && prev.phase === (opts.phase || job.phase)) {
        prev.at = now;
        continue;
      }
      job.history.push({
        at: now,
        phase: opts.phase || job.phase || null,
        status: opts.status || job.status || null,
        message,
        percent: opts.percent != null && Number.isFinite(Number(opts.percent))
          ? Number(opts.percent)
          : null,
        error: opts.error != null ? String(opts.error) : null
      });
      added += 1;
    }
    if (job.history.length > 500) job.history = job.history.slice(-500);
    return added;
  }

  function publicJobView(job) {
    if (!job) return null;
    const meta = job.meta && typeof job.meta === 'object' ? job.meta : {};
    const live = (job.phase === 'uploading' || job.status === 'running')
      ? readUploadProgress(job.id)
      : null;
    const webBrand = job.source === 'web';
    const brandedName = webBrand ? brandedWebIpaName(job) : null;
    const rawProgress = (live && live.progressMessage) || meta.progressMessage || null;
    const rawFile = (live && live.fileName) || meta.fileName || null;
    return {
      id: job.id,
      type: job.type,
      status: job.status,
      phase: job.phase,
      error: job.error || null,
      createdAt: job.createdAt,
      updatedAt: job.updatedAt,
      source: job.source || null,
      logs: publicJobLogs(job),
      meta: {
        adamId: meta.adamId || null,
        bundleId: meta.bundleId || null,
        trackName: meta.trackName || null,
        versionString: meta.versionString || null,
        versionId: meta.versionId || null,
        platform: meta.platform || null,
        decryptVia: meta.decryptVia || null,
        encryptedIpaUrl: meta.encryptedIpaUrl || null,
        encryptedReady: encryptedReadyFor(job.id) || Boolean(meta.encryptedIpaUrl),
        vpsOwned: meta.vpsOwned === true || null,
        readyForPull: meta.readyForPull === true || null,
        artifactReady: meta.artifactReady === true
          || (job.status === 'completed' && fs.existsSync(artifactPathFor(job.id)))
          || null,
        pullRequestedAt: meta.pullRequestedAt || null,
        encryptedPath: encryptedReadyFor(job.id) ? `/v1/jobs/${job.id}/encrypted` : null,
        progressMessage: webBrand ? rewriteBrandedIpaText(rawProgress, job) : rawProgress,
        progressPercent: meta.progressPercent != null ? meta.progressPercent : null,
        uploadPercent: live && live.uploadPercent != null
          ? live.uploadPercent
          : (meta.uploadPercent != null ? meta.uploadPercent : null),
        fileName: brandedName || rawFile,
        fileBytes: live && live.fileBytes != null
          ? live.fileBytes
          : (meta.fileBytes != null ? meta.fileBytes : null),
        artworkUrl: meta.artworkUrl || null,
        verification: meta.verification || null,
        verificationSummary: meta.verificationSummary || null,
        encryptedRemaining: meta.encryptedRemaining != null ? meta.encryptedRemaining : null
      }
    };
  }

  /** Host-side cryptid check after the phone uploads a decrypted IPA. */
  function hostVerifyIpa(ipaPath) {
    const script = path.join(__dirname, 'scripts', 'fp_ipa_check.py');
    if (!fs.existsSync(script) || !fs.existsSync(ipaPath)) {
      return { ok: null, skipped: true, summary: 'fp_ipa_check unavailable' };
    }
    try {
      const out = execFileSync('python3', [script, ipaPath], {
        encoding: 'utf8',
        timeout: 120000,
        maxBuffer: 12 * 1024 * 1024
      });
      const lines = String(out || '').trim().split(/\n/);
      const summary = lines[lines.length - 1] || 'summary: plain';
      return { ok: true, skipped: false, summary, output: out, reason: null };
    } catch (err) {
      const stdout = String((err && err.stdout) || '');
      const stderr = String((err && err.stderr) || '');
      const combined = (stdout || stderr || String((err && err.message) || err)).trim();
      const lines = combined.split(/\n/).filter(Boolean);
      const summary = lines[lines.length - 1] || combined;
      const status = err && Number(err.status);
      // Exit 1 = encrypted Mach-O remained. Exit 2 = not a readable IPA/zip.
      if (status === 1) {
        return { ok: false, skipped: false, summary, output: stdout, reason: 'encrypted' };
      }
      if (status === 2 || /BadZipFile|not a zip|bad_zip|damaged/i.test(combined)) {
        return { ok: false, skipped: false, summary, output: combined, reason: 'damaged' };
      }
      // Missing python / crash — do not fail the job on tooling problems.
      return { ok: null, skipped: true, summary: 'host verify skipped · ' + summary, reason: null };
    }
  }

  /** Website → queue decrypt for a phone loreID (IL-… / legacy DB-/AS-…). */
  app.post(['/v1/web/decrypt', '/web/decrypt'], (req, res) => {
    const body = req.body || {};
    const copy = licenseCopyForReq(req);
    // May be reassigned when routing to an armed online worker.
    let code = normalizeCode(body.code || body.license || '');
    if (!isLicenseCode(code)) {
      const rejected = loadDb();
      recordWebDecryptLog(rejected, req, { action: 'rejected', reason: 'invalid_code', adamId: String(body.adamId || body.id || '') });
      saveDb(rejected);
      return res.status(400).json({
        error: 'invalid_code',
        message: copy.needCode
      });
    }
    const inviteHint = String(body.testflightInvite || body.invite || body.url || '');
    const inviteMatch = inviteHint.match(/testflight\.apple\.com\/join\/([A-Za-z0-9]+)/i);
    const adamId = storeCatalog.extractAdamID(body.adamId || body.id || body.url || '')
      || String(body.adamId || body.id || '').trim()
      || (inviteMatch ? ('tf-' + inviteMatch[1]) : '');
    if (!adamId) {
      const rejected = loadDb();
      recordWebDecryptLog(rejected, req, { action: 'rejected', reason: 'missing_adam_id' });
      saveDb(rejected);
      return res.status(400).json({ error: 'missing_adam_id', message: 'Pick an App Store app first' });
    }
    const db = loadDb();
    const requestedCode = code;
    // If the pinned owner code never registered (or is offline), route to any
    // armed+online phone worker so a reminted DEVICE PASS still receives jobs.
    const armedOnline = pickArmedOnlineWorkerCode(db, code);
    if (armedOnline) {
      code = armedOnline;
    }
    // Require a known install so we don't queue into the void.
    if (!db.installs[code] && !db.licenses[code]) {
      return res.status(404).json({
        error: 'install_not_found',
        message: copy.notCheckedIn,
        expectedCode: requestedCode
      });
    }
    if (isBanned(db, code)) {
      return res.status(403).json({ error: 'banned', message: copy.banned });
    }
    const features = resolveFeatures(db, code, premiumOf(db, code));
    if (features.decrypt === false) {
      return res.status(403).json({ error: 'decrypt_disabled', message: 'Decrypt is disabled for this license' });
    }
    const id = newJobId();
    const now = new Date().toISOString();
    const trackName = body.trackName != null ? String(body.trackName) : null;
    const versionString = body.versionString != null ? String(body.versionString).trim() : null;
    const platformRaw = body.platform != null ? String(body.platform).trim().toLowerCase() : '';
    const platform = (
      platformRaw === 'appletv' || platformRaw === 'tvos' || platformRaw === 'tv'
    ) ? 'appletv' : (
      platformRaw === 'visionos' || platformRaw === 'vision' ? 'visionos' : (
        platformRaw === 'ipad' || platformRaw === 'ipados' ? 'ipad' : (
          platformRaw === 'watchos' || platformRaw === 'watch' ? 'watchos' : 'iphone'
        )
      )
    );
    let versionId = body.versionId != null ? String(body.versionId).trim() : null;
    const decryptViaRaw = body.decryptVia != null
      ? String(body.decryptVia).trim().toLowerCase()
      : (body.decrypt_via != null ? String(body.decrypt_via).trim().toLowerCase() : '');
    const decryptVia = (
      decryptViaRaw === 'appstorectl'
      || decryptViaRaw === 'ctl'
      || decryptViaRaw === 'jb'
      || decryptViaRaw === 'jailbreak'
      || decryptViaRaw === 'jbctl'
    ) ? 'appstorectl' : (
      decryptViaRaw === 'testflight' || decryptViaRaw === 'tf' ? 'testflight' : (decryptViaRaw || null)
    );
    const testflightInvite = body.testflightInvite != null
      ? String(body.testflightInvite).trim()
      : (body.invite != null ? String(body.invite).trim() : '');
    // AppStoreCTL installs from the device App Store — evid is optional.
    if (!versionId && decryptVia === 'appstorectl') {
      versionId = 'ctl';
    }
    if (!versionId && decryptVia === 'testflight') {
      versionId = 'testflight';
    }
    if (!versionId) {
      return res.status(400).json({
        error: 'missing_version_id',
        message: 'Pick a specific App Store version (evid) before decrypting'
      });
    }
    if (decryptVia === 'appstorectl' && !(body.bundleId != null && String(body.bundleId).trim())) {
      return res.status(400).json({
        error: 'missing_bundle_id',
        message: 'AppStoreCTL decrypt needs a bundleId'
      });
    }
    if (decryptVia === 'testflight' && !/testflight\.apple\.com\/join\/[A-Za-z0-9]+/i.test(testflightInvite)) {
      return res.status(400).json({
        error: 'missing_testflight_invite',
        message: 'TestFlight decrypt needs the invite link'
      });
    }
    const encryptedIpaUrl = body.encryptedIpaUrl != null
      ? String(body.encryptedIpaUrl).trim()
      : (body.encryptedUrl != null ? String(body.encryptedUrl).trim() : '');
    const vpsOwned = body.vpsOwned === true || body.vpsOwned === '1'
      || body.delivery === 'vps' || Boolean(encryptedIpaUrl)
      || decryptVia === 'appstorectl'
      || decryptVia === 'testflight';
    // Website jobs download on the VPS first, same as the Telegram bot.
    // The phone must not claim until that encrypted IPA is staged.
    // TestFlight betas are joined and downloaded on the phone, not from the App Store.
    const webVpsFetch = !vpsOwned && decryptVia !== 'appstorectl' && decryptVia !== 'testflight';
    const queueLabel = (webVpsFetch ? `VPS downloading · ${trackName || adamId}` : `Queued · ${trackName || adamId}`)
      + (versionString ? ` · ${versionString}` : '')
      + (versionId && versionId !== 'ctl' ? ` · evid ${versionId}` : '')
      + (decryptVia === 'appstorectl' ? ' · AppStoreCTL' : '')
      + (decryptVia === 'testflight' ? ' · TestFlight' : '')
      + (vpsOwned && decryptVia !== 'appstorectl' && decryptVia !== 'testflight' ? ' · VPS IPA' : '')
      + (decryptVia === 'appstorectl' ? ' · VPS grab' : '');
    const job = {
      id,
      code,
      type: 'decrypt',
      status: webVpsFetch ? 'preparing' : 'pending',
      phase: webVpsFetch ? 'downloading' : 'queued',
      source: 'web',
      checkpoint: {},
      meta: {
        adamId: String(adamId),
        bundleId: body.bundleId != null ? String(body.bundleId) : null,
        trackName,
        versionString,
        versionId,
        platform,
        artworkUrl: body.artworkUrl != null ? String(body.artworkUrl) : null,
        encryptedIpaUrl: encryptedIpaUrl || null,
        vpsOwned: vpsOwned || null,
        decryptVia: decryptVia || null,
        testflightInvite: decryptVia === 'testflight' ? testflightInvite : null,
        web: true,
        webVpsFetch: webVpsFetch || null
      },
      history: [{
        at: now,
        phase: webVpsFetch ? 'downloading' : 'queued',
        status: webVpsFetch ? 'preparing' : 'pending',
        message: queueLabel
      }],
      createdAt: now,
      updatedAt: now
    };
    db.jobs[id] = job;
    const actor = webDecryptActor(req);
    job.meta.requester = {
      ip: actor.ip,
      userAgent: actor.userAgent,
      userId: actor.userId || null,
      username: actor.username || null,
      source: actor.source
    };
    recordWebDecryptLog(db, req, {
      action: 'queued',
      jobId: id,
      adamId: String(adamId),
      trackName: trackName || '',
      versionString: versionString || ''
    });
    appendEvent(db, code, {
      kind: 'decrypt',
      message: `Web decrypt queued · ${trackName || adamId}${versionString ? ` · ${versionString}` : ''}`,
      ip: actor.ip,
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: { jobId: id, adamId, versionId, source: 'web', username: actor.username || null, userId: actor.userId || null }
    });
    saveDb(db);
    if (webVpsFetch) {
      startWebVpsFetch(job);
    } else {
      // Nudge any phone SSE wake listeners so claim is near-instant.
      wakePendingJobListeners(code, { jobId: id, reason: 'queued' });
    }
    res.status(201).json({
      ok: true,
      job: publicJobView(job),
      pollPath: `/v1/web/decrypt/${id}`,
      downloadPath: `/v1/web/decrypt/${id}/download`
    });
  });

  /** Recent web decrypt jobs for this phone license (history strip). */
  function failStalledWebPull(db, job) {
    if (!job || job.source !== 'web' || job.status !== 'running') return false;
    const phase = String(job.phase || '');
    if (phase !== 'pulling' && phase !== 'ready_for_pull') return false;
    if (job.meta && job.meta.artifactReady) return false;
    if (fs.existsSync(artifactPathFor(job.id))) return false;
    const stamp = Date.parse(job.updatedAt || '');
    if (!Number.isFinite(stamp) || Date.now() - stamp < 180000) return false;
    const now = new Date().toISOString();
    job.status = 'failed';
    job.phase = 'pull_failed';
    job.error = 'VPS did not receive the decrypted IPA. Open FairDump and try again.';
    job.updatedAt = now;
    job.history = Array.isArray(job.history) ? job.history : [];
    job.history.push({
      at: now,
      phase: 'pull_failed',
      status: 'failed',
      message: job.error
    });
    db.jobs[job.id] = job;
    return true;
  }

  app.get(['/v1/web/decrypt/history', '/web/decrypt/history'], (req, res) => {
    const copy = licenseCopyForReq(req);
    const code = normalizeCode(
      licenseCodeFrom(req, req.query || {}) || req.query.code || req.query.license || ''
    );
    if (!isLicenseCode(code)) {
      return res.status(400).json({
        error: 'invalid_code',
        message: copy.needCode
      });
    }
    const limit = Math.max(1, Math.min(50, Number(req.query.limit) || 20));
    const db = loadDb();
    let stalled = false;
    for (const job of Object.values(db.jobs || {})) {
      if (failStalledWebPull(db, job)) stalled = true;
    }
    if (stalled) saveDb(db);
    const items = Object.values(db.jobs || {})
      .filter((j) => j
        && normalizeCode(j.code) === code
        && j.type === 'decrypt'
        && j.source === 'web')
      .sort((a, b) => String(b.updatedAt || b.createdAt || '')
        .localeCompare(String(a.updatedAt || a.createdAt || '')))
      .slice(0, limit)
      .map((j) => {
        const view = publicJobView(j);
        const hasArtifact = Boolean(j.meta && j.meta.artifactReady) || fs.existsSync(artifactPathFor(j.id));
        return {
          ...view,
          downloadPath: hasArtifact && j.status === 'completed'
            ? `/v1/web/decrypt/${j.id}/download`
            : null
        };
      });
    res.json({ ok: true, count: items.length, items });
  });

  app.get(['/v1/web/decrypt/:id', '/web/decrypt/:id'], (req, res) => {
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job || job.source !== 'web') return res.status(404).json({ error: 'not_found' });
    if (failStalledWebPull(db, job)) saveDb(db);
    const hasArtifact = Boolean(job.meta && job.meta.artifactReady) || fs.existsSync(artifactPathFor(id));
    res.json({
      ok: true,
      job: publicJobView(job),
      downloadPath: hasArtifact && job.status === 'completed'
        ? `/v1/web/decrypt/${id}/download`
        : null
    });
  });

  /** Live decrypt log stream (SSE) — phone progress patches appear as they land. */
  app.get(['/v1/web/decrypt/:id/stream', '/web/decrypt/:id/stream'], (req, res) => {
    const id = String(req.params.id || '').trim();
    const db0 = loadDb();
    const job0 = db0.jobs[id];
    if (!job0 || job0.source !== 'web') return res.status(404).json({ error: 'not_found' });

    res.status(200);
    res.setHeader('Content-Type', 'text/event-stream; charset=utf-8');
    res.setHeader('Cache-Control', 'no-cache, no-transform');
    res.setHeader('Connection', 'keep-alive');
    res.setHeader('X-Accel-Buffering', 'no');
    if (typeof res.flushHeaders === 'function') res.flushHeaders();

    let closed = false;
    let lastStamp = '';
    const write = (payload) => {
      if (closed) return;
      res.write(`data: ${JSON.stringify(payload)}\n\n`);
    };
    const tick = () => {
      if (closed) return;
      const db = loadDb();
      const job = db.jobs[id];
      if (!job || job.source !== 'web') {
        write({ ok: false, error: 'not_found' });
        closed = true;
        clearInterval(timer);
        return res.end();
      }
      const view = publicJobView(job);
      const stamp = `${job.updatedAt || ''}|${(view.logs || []).length}|${job.status}|${job.phase}`;
      if (stamp !== lastStamp) {
        lastStamp = stamp;
        const hasArtifact = Boolean(job.meta && job.meta.artifactReady) || fs.existsSync(artifactPathFor(id));
        write({
          ok: true,
          job: view,
          downloadPath: hasArtifact && job.status === 'completed'
            ? `/v1/web/decrypt/${id}/download`
            : null
        });
      }
      if (['completed', 'failed', 'cancelled'].includes(String(job.status || ''))) {
        closed = true;
        clearInterval(timer);
        return res.end();
      }
    };
    const timer = setInterval(tick, 700);
    tick();
    req.on('close', () => {
      closed = true;
      clearInterval(timer);
    });
  });

  app.get(['/v1/web/decrypt/:id/download', '/web/decrypt/:id/download'], (req, res) => {
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job || job.source !== 'web') return res.status(404).json({ error: 'not_found' });
    if (job.status !== 'completed') {
      return res.status(409).json({ error: 'not_ready', status: job.status, phase: job.phase });
    }
    const file = artifactPathFor(id);
    if (!fs.existsSync(file)) return res.status(404).json({ error: 'artifact_missing' });
    const meta = job.meta || {};
    recordWebDecryptLog(db, req, {
      action: 'downloaded',
      jobId: id,
      adamId: meta.adamId || '',
      trackName: meta.trackName || '',
      versionString: meta.versionString || ''
    });
    if (!meta.requester || !meta.requester.username) {
      const queued = (db.webDecryptLogs || []).find((row) => row && row.jobId === id && row.action === 'queued' && row.username);
      if (queued && db.webDecryptLogs[0]) {
        db.webDecryptLogs[0].username = queued.username;
        db.webDecryptLogs[0].userId = queued.userId || '';
      }
    } else if (db.webDecryptLogs[0]) {
      db.webDecryptLogs[0].username = meta.requester.username || '';
      db.webDecryptLogs[0].userId = meta.requester.userId || '';
    }
    saveDb(db);
    const name = artifactDownloadName(job, downloadBrandTagForReq(req));
    // Avoid res.download() mime guessing — iOS Safari appends .json when it sees
    // application/json (e.g. JSON error bodies behind <a download="….ipa">).
    res.setHeader('Content-Type', 'application/octet-stream');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader(
      'Content-Disposition',
      `attachment; filename="${name.replace(/"/g, '')}"; filename*=UTF-8''${encodeURIComponent(name)}`
    );
    res.sendFile(path.resolve(file), (err) => {
      if (err && !res.headersSent) {
        res.status(500).json({ error: 'send_failed', message: String(err && err.message || err) });
      }
    });
  });

  /**
   * Phone pulls the VPS-staged encrypted IPA (decrypt-only; no App Store fetch).
   * Auth: job owner license code.
   */
  app.get(['/v1/jobs/:id/encrypted', '/jobs/:id/encrypted'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });
    const file = encryptedArtifactPathFor(id);
    if (!fs.existsSync(file)) {
      return res.status(404).json({ error: 'encrypted_missing', message: 'VPS has not staged an encrypted IPA yet' });
    }
    res.setHeader('Content-Type', 'application/octet-stream');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader(
      'Content-Disposition',
      `attachment; filename="${id}.encrypted.ipa"`
    );
    res.sendFile(path.resolve(file), (err) => {
      if (err && !res.headersSent) {
        res.status(500).json({ error: 'send_failed', message: String(err && err.message || err) });
      }
    });
  });

  function readStagedIpa(file) {
    const script = [
      'import json, plistlib, sys, zipfile',
      'path = sys.argv[1]',
      'info = {}',
      'with zipfile.ZipFile(path) as archive:',
      '    names = [n for n in archive.namelist() if n.startswith("Payload/") and n.endswith(".app/Info.plist") and n.count("/") == 2]',
      '    if names:',
      '        loaded = plistlib.loads(archive.read(names[0]))',
      '        info = loaded if isinstance(loaded, dict) else {}',
      'print(json.dumps({"version": str(info.get("CFBundleShortVersionString") or ""), "platform": str(info.get("DTPlatformName") or "")}))',
    ].join('\n');
    const ran = spawnSync('python3', ['-c', script, file], { encoding: 'utf8', timeout: 20000 });
    if (ran.status !== 0) return null;
    try {
      const parsed = JSON.parse(String(ran.stdout || '').trim() || '{}');
      return parsed && typeof parsed === 'object' ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  function stagedPlatformMismatch(want, got) {
    const platform = String(got || '').toLowerCase();
    if (!platform) return false;
    if (want === 'appletv') return platform !== 'appletvos';
    if (want === 'visionos') return platform !== 'xros' && platform !== 'visionos';
    if (want === 'watchos') return platform !== 'watchos';
    if (want === 'ipad') return platform === 'appletvos' || platform === 'xros' || platform === 'visionos' || platform === 'watchos';
    return platform === 'appletvos' || platform === 'xros' || platform === 'visionos' || platform === 'watchos';
  }

  /**
   * VPS/bot stages the encrypted IPA for a queued job (same-host store-bot or HTTP PUT).
   * Auth: job owner license OR admin token.
   */
  function startWebVpsFetch(job) {
    const script = String(process.env.WEB_VPS_FETCH || '/opt/ipalore/store-bot/delvek_boot/web_vps_fetch.py');
    const adam = String((job.meta && job.meta.adamId) || '').replace(/\D/g, '');
    const evid = String((job.meta && job.meta.versionId) || '').trim();
    const fail = (message) => {
      const db = loadDb();
      const row = db.jobs[job.id];
      if (!row) return;
      row.status = 'failed';
      row.phase = 'failed';
      row.error = message;
      row.updatedAt = new Date().toISOString();
      row.history = Array.isArray(row.history) ? row.history : [];
      row.history.push({ at: row.updatedAt, phase: 'failed', status: 'failed', message });
      saveDb(db);
    };
    if (!adam || !evid) {
      fail('VPS download needs an App Store id and version');
      return;
    }
    const platform = String((job.meta && job.meta.platform) || 'iphone').trim() || 'iphone';
    const child = spawn('python3', [script, job.id, adam, evid, platform], {
      detached: true,
      stdio: 'ignore',
      env: process.env
    });
    child.on('error', (err) => fail('Could not start VPS download: ' + String(err && err.message || err)));
    child.unref();
  }

  app.post(['/v1/jobs/:id/vps-fail', '/jobs/:id/vps-fail'], (req, res) => {
    if (typeof authAdmin !== 'function' || !authAdmin(req)) {
      return res.status(401).json({ error: 'unauthorized' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    const message = String((req.body && (req.body.error || req.body.message)) || 'VPS Store download failed').slice(0, 400);
    job.status = 'failed';
    job.phase = 'failed';
    job.error = message;
    job.updatedAt = new Date().toISOString();
    job.history = Array.isArray(job.history) ? job.history : [];
    job.history.push({
      at: job.updatedAt,
      phase: 'failed',
      status: 'failed',
      message
    });
    saveDb(db);
    return res.json({ ok: true, job: publicJobView(job) });
  });

  app.put(['/v1/jobs/:id/encrypted', '/jobs/:id/encrypted'], (req, res) => {
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    const code = licenseCodeFrom(req, req.query || {});
    const adminOk = typeof authAdmin === 'function' && authAdmin(req);
    if (!adminOk) {
      if (!isLicenseCode(code) || job.code !== code) {
        return res.status(403).json({ error: 'forbidden' });
      }
    }
    const dest = encryptedArtifactPathFor(id);
    const tmp = `${dest}.partial.${process.pid}.${Date.now()}`;
    const out = fs.createWriteStream(tmp);
    let bytes = 0;
    req.on('data', (chunk) => { bytes += chunk.length; });
    req.pipe(out);
    out.on('finish', () => {
      try {
        if (bytes < 64) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          return res.status(400).json({ error: 'too_small' });
        }
        fs.renameSync(tmp, dest);
        if (!job.meta || typeof job.meta !== 'object') job.meta = {};
        const staged = readStagedIpa(dest);
        const wantPlatform = String(job.meta.platform || 'iphone').toLowerCase();
        if (staged && stagedPlatformMismatch(wantPlatform, staged.platform)) {
          try { fs.unlinkSync(dest); } catch (_) {}
          job.status = 'failed';
          job.phase = 'failed';
          job.error = `Downloaded a ${staged.platform || 'different'} build, but ${wantPlatform} was requested.`;
          job.updatedAt = new Date().toISOString();
          job.history = Array.isArray(job.history) ? job.history : [];
          job.history.push({ at: job.updatedAt, phase: 'failed', status: 'failed', message: job.error });
          saveDb(db);
          return res.status(409).json({ error: 'wrong_platform', message: job.error });
        }
        if (staged && staged.version) job.meta.versionString = String(staged.version);
        job.meta.encryptedReady = true;
        job.meta.encryptedBytes = bytes;
        job.meta.vpsOwned = true;
        job.meta.encryptedPath = `/v1/jobs/${id}/encrypted`;
        if (job.status === 'preparing') {
          job.status = 'pending';
          job.phase = 'queued';
          job.history = Array.isArray(job.history) ? job.history : [];
          job.history.push({
            at: new Date().toISOString(),
            phase: 'queued',
            status: 'pending',
            message: 'VPS staged encrypted IPA · waiting for phone'
          });
        }
        job.updatedAt = new Date().toISOString();
        saveDb(db);
        wakePendingJobListeners(job.code, { jobId: id, reason: 'encrypted_staged' });
        return res.json({
          ok: true,
          bytes,
          encryptedPath: `/v1/jobs/${id}/encrypted`,
          job: publicJobView(job)
        });
      } catch (err) {
        try { fs.unlinkSync(tmp); } catch (_) {}
        return res.status(500).json({ error: 'stage_failed', message: String(err && err.message || err) });
      }
    });
    out.on('error', (err) => {
      try { fs.unlinkSync(tmp); } catch (_) {}
      if (!res.headersSent) {
        res.status(500).json({ error: 'stage_failed', message: String(err && err.message || err) });
      }
    });
  });

  /**
   * Arm the Library IPA pull gate. Phone self-arms right after FairPlay (seconds);
   * store-bot may also POST (idempotent recovery). Auth: job owner license or admin.
   */
  app.post(['/v1/jobs/:id/request-pull', '/jobs/:id/request-pull'], (req, res) => {
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    const code = licenseCodeFrom(req, req.query || {});
    const adminOk = typeof authAdmin === 'function' && authAdmin(req);
    if (!adminOk) {
      if (!isLicenseCode(code) || job.code !== code) {
        return res.status(403).json({ error: 'forbidden' });
      }
    }
    const phase = String(job.phase || '');
    if (!['ready_for_pull', 'awaiting_vps_pull', 'pulling'].includes(phase)
      && !(job.meta && job.meta.readyForPull)) {
      return res.status(409).json({
        error: 'not_ready',
        phase,
        message: 'Phone has not offered a decrypted IPA yet'
      });
    }
    pullRequested.set(id, true);
    if (!job.meta || typeof job.meta !== 'object') job.meta = {};
    job.meta.pullRequestedAt = new Date().toISOString();
    job.phase = 'pulling';
    job.status = 'running';
    job.updatedAt = new Date().toISOString();
    saveDb(db);
    const woken = wakePullAwaiters(id, {
      ok: true,
      action: 'stream',
      jobId: id,
      fileName: job.meta.fileName || null
    });
    // `action` on this wake channel is a device-action object. A string crashes the phone.
    wakePendingJobListeners(job.code, { jobId: id, reason: 'request_pull', pullAction: 'stream' });
    return res.json({
      ok: true,
      action: 'stream',
      woken,
      job: publicJobView(job)
    });
  });

  /**
   * Optional long-poll after decrypt. Usually returns immediately because the phone
   * (or bot) already POSTed request-pull. Auth: job owner license.
   */
  function pullAlreadyRequested(job, id) {
    if (pullRequested.get(id)) return true;
    if (job && job.meta && job.meta.pullRequestedAt) return true;
    const phase = String((job && job.phase) || '');
    return phase === 'pulling';
  }

  app.get(['/v1/jobs/:id/await-pull', '/jobs/:id/await-pull'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });

    // Durable: survive API/pm2 restarts (in-memory Map alone is not enough).
    if (pullAlreadyRequested(job, id)) {
      pullRequested.set(id, true);
      return res.json({
        ok: true,
        action: 'stream',
        jobId: id,
        fileName: (job.meta && job.meta.fileName) || null
      });
    }

    if (!pullAwaiters.has(id)) pullAwaiters.set(id, new Set());
    pullAwaiters.get(id).add(res);
    const timeoutMs = Math.min(55000, Math.max(5000, Number(req.query.timeoutMs) || 50000));
    const timer = setTimeout(() => {
      const set = pullAwaiters.get(id);
      if (set) set.delete(res);
      if (set && set.size === 0) pullAwaiters.delete(id);
      if (!res.headersSent) {
        res.json({ ok: true, action: 'wait', jobId: id });
      }
    }, timeoutMs);
    req.on('close', () => {
      clearTimeout(timer);
      const set = pullAwaiters.get(id);
      if (set) set.delete(res);
      if (set && set.size === 0) pullAwaiters.delete(id);
    });
  });

  // ─── Phone worker API (website decrypt / FairPlay job runners) ──────────────
  // Phones armed for decrypt.team report here so the site + admin can see capacity.

  function publicApiBase(req) {
    const host = String(req.get('x-forwarded-host') || req.get('host') || 'fairdump.com')
      .split(',')[0]
      .trim()
      .toLowerCase();
    const proto = String(req.get('x-forwarded-proto') || req.protocol || 'https')
      .split(',')[0]
      .trim()
      .toLowerCase();
    if (host.includes('fairdump.com')) return `${proto}://fairdump.com`;
    if (host.includes('delvek.bot')) return `${proto}://delvek.bot`;
    if (host.includes('decrypt.team')) return `${proto}://decrypt.team`;
    if (host.includes('airshare.lol')) return `${proto}://airshare.lol`;
    if (host) return `${proto}://${host}`;
    return 'https://fairdump.com';
  }

  function workerBrandForReq(req) {
    const host = String(req.get('x-forwarded-host') || req.get('host') || '')
      .split(',')[0]
      .trim()
      .toLowerCase();
    if (host.includes('fairdump.com')) return 'ipalore';
    if (host.includes('delvek.bot')) return 'delvek';
    if (host.includes('airshare.lol')) return 'airshare';
    if (host.includes('decrypt.team')) return 'decryptTeam';
    return 'ipalore';
  }

  /** User-facing phone app name for errors. */
  function phoneAppForReq(req) {
    const brand = workerBrandForReq(req);
    if (brand === 'ipalore') return 'FairDump';
    if (brand === 'delvek') return 'Delvek';
    if (brand === 'airshare') return 'AirShare';
    return 'the phone app';
  }

  function licenseCopyForReq(req) {
    const app = phoneAppForReq(req);
    if (workerBrandForReq(req) === 'ipalore') {
      return {
        needCode: `Provide the Fd-… FairiD from FairDump Settings on your phone`,
        notCheckedIn: `Owner phone has not synced to fairdump.com yet — open FairDump, leave Website decrypt worker ON, and keep the app open until Settings shows Synced`,
        workerOffline: `Owner phone is offline — open FairDump with Website decrypt worker ON (Wi‑Fi)`,
        banned: `This FairDump loreID is banned`
      };
    }
    if (workerBrandForReq(req) === 'delvek') {
      return {
        needCode: `Provide the DB-… license from Delvek Settings on your phone`,
        notCheckedIn: `Owner phone has not synced to delvek.bot yet — open Delvek, leave Website decrypt worker ON, and keep the app open until Settings shows Synced`,
        workerOffline: `Owner phone is offline — open Delvek with Website decrypt worker ON (Wi‑Fi)`,
        banned: `This Delvek license is banned`
      };
    }
    return {
      needCode: `Provide the license from ${app} Settings on your phone`,
      notCheckedIn: `That license has not checked in yet — open ${app} on the phone first`,
      workerOffline: `Phone worker is offline — open ${app} with the website decrypt worker ON`,
      banned: `This license is banned`
    };
  }

  function sendWorkerCliHelp(req, res, { status = 200 } = {}) {
    const base = publicApiBase(req);
    const color = String(req.query.color || '') === '1' || String(req.query.color || '') === 'true';
    const brand = workerBrandForReq(req);
    const body = workerCliBanner.helpText(base, { color, brand });
    res.status(status);
    res.setHeader('Content-Type', 'text/plain; charset=utf-8');
    res.setHeader('Cache-Control', 'public, max-age=60');
    res.send(body);
  }

  /** Branded CLI / curl splash — snail ASCII + command sheet. */
  app.get(['/cli', '/v1/cli', '/v1/worker/help', '/worker/help'], (req, res) => {
    sendWorkerCliHelp(req, res);
  });

  /** Phone worker heartbeat — keep-alive while the website decrypt worker is armed. */
  app.post(['/v1/worker/heartbeat', '/worker/heartbeat'], (req, res) => {
    const body = req.body || {};
    const code = licenseCodeFrom(req, body);
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code or body.code required' });
    }
    const db = loadDb();
    const worker = touchPhoneWorker(db, code, body, req);
    const key = normalizeCode(code);
    const pending = pendingDecryptItemsForCode(db, key);
    const actions = deviceActions.pendingForCode(db, key)
      .map(deviceActions.publicAction)
      .filter(Boolean);
    saveDb(db);
    res.json({
      ok: true,
      worker,
      pendingCount: pending.length,
      nextJobId: pending[0] ? pending[0].id : null,
      pollHintMs: 4000,
      onlineWindowMs: WORKER_ONLINE_MS,
      actions,
      actionCount: actions.length
    });
  });

  /** Phone worker self-status (same AS License). Bare GET → branded CLI help for curl. */
  app.get(['/v1/worker', '/worker', '/v1/worker/status', '/worker/status'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      // curl https://decrypt.team/v1/worker  → snail + commands
      const accept = String(req.get('accept') || '').toLowerCase();
      if (accept.includes('application/json') && !accept.includes('text/plain')) {
        return res.status(400).json({
          error: 'invalid_code',
          message: 'X-AS-Code required — or GET /cli for the branded help sheet'
        });
      }
      return sendWorkerCliHelp(req, res);
    }
    const db = loadDb();
    const key = normalizeCode(code);
    const install = db.installs[key] || null;
    const worker = publicWorkerView(install && install.worker);
    const pending = pendingDecryptItemsForCode(db, key);
    res.json({
      ok: true,
      worker,
      pendingCount: pending.length,
      nextJobId: pending[0] ? pending[0].id : null,
      onlineWindowMs: WORKER_ONLINE_MS
    });
  });

  /** Public capacity snapshot for decrypt.team (no codes leaked). */
  app.get(['/v1/worker/online', '/worker/online'], (_req, res) => {
    const db = loadDb();
    const now = Date.now();
    const summary = summarizePhoneWorkers(db, now);
    res.json({
      ok: true,
      online: summary.online,
      busy: summary.busy,
      armed: summary.armed,
      idle: Math.max(0, summary.armed - summary.busy),
      onlineWindowMs: WORKER_ONLINE_MS,
      at: new Date(now).toISOString()
    });
  });

  /** Admin: every phone worker with a recent beat. */
  app.get('/admin/workers', (req, res) => {
    if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
    const db = loadDb();
    const now = Date.now();
    const items = Object.values(db.installs || {})
      .map((install) => {
        const worker = publicWorkerView(install && install.worker, now);
        if (!worker.lastBeatAt) return null;
        return {
          code: install.code,
          deviceModel: install.deviceModel || null,
          systemVersion: install.systemVersion || worker.systemVersion || null,
          lastSeenAt: install.lastSeenAt || null,
          worker
        };
      })
      .filter(Boolean)
      .sort((a, b) => String(b.worker.lastBeatAt || '').localeCompare(String(a.worker.lastBeatAt || '')));
    res.json({
      ok: true,
      count: items.length,
      online: items.filter((row) => row.worker.online).length,
      items
    });
  });

  /** In-memory SSE listeners keyed by AS License — wake phones when a web job is queued. */
  function pendingDecryptItemsForCode(db, code) {
    return Object.values(db.jobs || {})
      .filter((j) => j
        && j.code === code
        && j.type === 'decrypt'
        && (j.status === 'pending' || (j.status === 'claimed' && j.claimedBy === code)))
      .sort((a, b) => String(a.createdAt || '').localeCompare(String(b.createdAt || '')))
      .slice(0, 10)
      .map((j) => ({
        id: j.id,
        type: j.type,
        status: j.status,
        phase: j.phase,
        source: j.source || null,
        meta: j.meta || {},
        createdAt: j.createdAt,
        updatedAt: j.updatedAt
      }));
  }

  function wakePendingJobListeners(code, extra) {
    const key = normalizeCode(code || '');
    if (!key) return;
    const set = pendingJobWakeListeners.get(key);
    if (!set || set.size === 0) return;
    const db = loadDb();
    const items = pendingDecryptItemsForCode(db, key);
    const payload = JSON.stringify({
      ok: true,
      wake: true,
      count: items.length,
      items,
      ...(extra && typeof extra === 'object' ? extra : {})
    });
    for (const res of set) {
      try {
        res.write(`data: ${payload}\n\n`);
      } catch (_) {
        set.delete(res);
      }
    }
    if (set.size === 0) pendingJobWakeListeners.delete(key);
  }

  /** Exported for admin device-action nudges (same SSE channel as job wakes). */
  function wakeCode(code, extra) {
    wakePendingJobListeners(code, extra);
  }

  /** Phone worker: list pending web decrypt jobs for this AS License. */
  app.get(['/v1/jobs/pending', '/jobs/pending'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const db = loadDb();
    const items = pendingDecryptItemsForCode(db, code);
    res.json({ ok: true, count: items.length, items });
  });

  /**
   * Phone worker wake channel (SSE).
   * Stays open while the website decrypt worker is armed; server pushes when a job is queued.
   * Polling remains as a fallback on the client.
   */
  app.get(['/v1/jobs/pending/stream', '/jobs/pending/stream'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const key = normalizeCode(code);

    res.status(200);
    res.setHeader('Content-Type', 'text/event-stream; charset=utf-8');
    res.setHeader('Cache-Control', 'no-cache, no-transform');
    res.setHeader('Connection', 'keep-alive');
    res.setHeader('X-Accel-Buffering', 'no');
    if (typeof res.flushHeaders === 'function') res.flushHeaders();

    let closed = false;
    let lastStamp = '';
    const write = (payload) => {
      if (closed) return;
      try {
        res.write(`data: ${JSON.stringify(payload)}\n\n`);
      } catch (_) {
        closed = true;
      }
    };
    const snapshot = () => {
      if (closed) return;
      const db = loadDb();
      const items = pendingDecryptItemsForCode(db, key);
      const stamp = items.map((j) => `${j.id}:${j.status}:${j.updatedAt || ''}`).join('|');
      if (stamp !== lastStamp) {
        lastStamp = stamp;
        write({ ok: true, wake: items.length > 0, count: items.length, items });
      } else {
        // Comment keepalive so proxies don't idle-drop the socket.
        try { res.write(`: ping\n\n`); } catch (_) { closed = true; }
      }
    };

    if (!pendingJobWakeListeners.has(key)) pendingJobWakeListeners.set(key, new Set());
    pendingJobWakeListeners.get(key).add(res);

    const timer = setInterval(snapshot, 15000);
    snapshot();

    const cleanup = () => {
      if (closed) return;
      closed = true;
      clearInterval(timer);
      const set = pendingJobWakeListeners.get(key);
      if (set) {
        set.delete(res);
        if (set.size === 0) pendingJobWakeListeners.delete(key);
      }
    };
    req.on('close', cleanup);
    req.on('error', cleanup);
  });

  app.post(['/v1/jobs/:id/claim', '/jobs/:id/claim'], (req, res) => {
    const code = licenseCodeFrom(req, req.body || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });
    if (!['pending', 'claimed'].includes(job.status)) {
      return res.status(409).json({ error: 'not_claimable', status: job.status });
    }
    const now = new Date().toISOString();
    job.status = 'claimed';
    job.phase = 'claimed';
    job.claimedBy = code;
    job.claimedAt = now;
    job.updatedAt = now;
    job.history = Array.isArray(job.history) ? job.history : [];
    job.history.push({ at: now, phase: 'claimed', status: 'claimed', message: 'Claimed by phone · ' + code });
    db.jobs[id] = job;
    saveDb(db);
    res.json({ ok: true, job });
  });

  function finalizeArtifactUpload(db, job, id, code, dest, tmp, bytes, fileName, req) {
    // Never mark complete until rename + size/magic + host verify all succeed.
    if (!Number.isFinite(bytes) || bytes <= 0) {
      try { fs.unlinkSync(tmp); } catch (_) {}
      return { error: 'artifact_empty', message: 'Uploaded artifact is empty', status: 422 };
    }
    try {
      fs.renameSync(tmp, dest);
    } catch (err) {
      try { fs.unlinkSync(tmp); } catch (_) {}
      return { error: 'write_failed', message: String(err && err.message || err), status: 500 };
    }
    try {
      verifyAssembledArtifact(dest, bytes);
    } catch (err) {
      try { fs.unlinkSync(dest); } catch (_) {}
      clearUploadProgress(id);
      return {
        error: 'artifact_integrity',
        message: String(err && err.message || err),
        status: 422
      };
    }
    clearUploadProgress(id);
    const now = new Date().toISOString();
    const brandTag = downloadBrandTagForReq(req);
    let safeName = brandTag
      ? artifactDownloadName(job, brandTag)
      : String(fileName || 'app.ipa').replace(/[^\w.\-]+/g, '_').replace(/\.json$/i, '');
    if (!/\.ipa$/i.test(safeName)) safeName += '.ipa';
    safeName = safeName.replace(/(\.ipa)+$/i, '.ipa');
    job.history = Array.isArray(job.history) ? job.history : [];
    job.status = 'running';
    job.phase = 'verifying';
    job.error = null;
    job.updatedAt = now;
    job.meta = {
      ...(job.meta || {}),
      artifactReady: false,
      fileName: safeName,
      fileBytes: bytes,
      uploadPercent: 100,
      progressPercent: 99,
      progressMessage: `Verifying uploaded IPA · ${safeName}`
    };
    job.history.push({
      at: now,
      phase: 'verifying',
      status: 'running',
      message: `Verifying uploaded IPA · ${safeName}`,
      percent: 99,
      uploadPercent: 100
    });
    db.jobs[id] = job;
    saveDb(db);

    const verify = hostVerifyIpa(dest);

    if (verify.ok === false) {
      try { fs.unlinkSync(dest); } catch (_) {}
      const damaged = verify.reason === 'damaged'
        || /bad_zip|BadZipFile|not a zip|damaged/i.test(String(verify.summary || ''));
      const failMsg = damaged
        ? 'Host verification found a damaged IPA (not a valid zip) · ' + verify.summary
        : 'Host verification found encrypted Mach-O remaining · ' + verify.summary;
      job.meta = {
        ...(job.meta || {}),
        artifactReady: false,
        fileName: safeName,
        fileBytes: bytes,
        uploadedAt: now,
        uploadChunkNext: null,
        uploadPercent: 100,
        progressPercent: 99,
        progressMessage: damaged
          ? 'Host verify failed · IPA looks damaged'
          : 'Host verify failed · encrypted Mach-O remaining',
        verification: 'failed',
        verificationSummary: verify.summary,
        verifyReason: damaged ? 'damaged' : 'encrypted'
      };
      job.status = 'failed';
      job.phase = 'verify_failed';
      job.error = failMsg;
      job.updatedAt = now;
      job.history.push({
        at: now,
        phase: 'verify_failed',
        status: 'failed',
        message: job.error,
        percent: 99
      });
      db.jobs[id] = job;
      appendEvent(db, code, {
        kind: 'decrypt',
        message: `Web decrypt verify failed · ${safeName}`,
        ip: clientIP(req),
        deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
        meta: { jobId: id, fileName: safeName, fileBytes: bytes, source: 'web', verification: 'failed' }
      });
      saveDb(db);
      return {
        error: 'verify_failed',
        message: job.error,
        status: 422,
        job: publicJobView(job)
      };
    }

    const verification = verify.ok === true ? 'clean' : (verify.skipped ? 'skipped' : 'clean');
    try {
      bytes = stampDecryptedBy(dest);
    } catch (err) {
      try { fs.unlinkSync(dest); } catch (_) {}
      const failMsg = 'Could not write decrypted-by credit · ' + String(err && err.message || err);
      job.meta = {
        ...(job.meta || {}),
        artifactReady: false,
        fileName: safeName,
        fileBytes: bytes,
        uploadedAt: now,
        progressMessage: failMsg,
        verification: 'failed',
        verificationSummary: failMsg
      };
      job.status = 'failed';
      job.phase = 'verify_failed';
      job.error = failMsg;
      job.updatedAt = now;
      job.history.push({ at: now, phase: 'verify_failed', status: 'failed', message: failMsg, percent: 99 });
      db.jobs[id] = job;
      saveDb(db);
      return { error: 'stamp_failed', message: failMsg, status: 422, job: publicJobView(job) };
    }
    job.meta = {
      ...(job.meta || {}),
      artifactReady: true,
      fileName: safeName,
      fileBytes: bytes,
      uploadedAt: now,
      uploadChunkNext: null,
      uploadPercent: 100,
      progressPercent: 100,
      progressMessage: `IPA ready · ${safeName}`,
      verification,
      verificationSummary: verify.summary || null
    };
    job.status = 'completed';
    job.phase = 'uploaded';
    job.error = null;
    job.updatedAt = now;
    job.history.push({
      at: now,
      phase: 'uploaded',
      status: 'completed',
      message: `IPA ready · ${safeName} · ${bytes} bytes`
        + (verify.ok === true ? ` · ${verify.summary}` : (verify.skipped ? ' · host verify skipped' : '')),
      percent: 100,
      uploadPercent: 100,
      bytes
    });
    db.jobs[id] = job;
    appendEvent(db, code, {
      kind: 'decrypt',
      message: `Web decrypt uploaded · ${safeName} · ${bytes} bytes`,
      ip: clientIP(req),
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: { jobId: id, fileName: safeName, fileBytes: bytes, source: 'web', verification }
    });
    saveDb(db);
    return {
      ok: true,
      job: publicJobView(job),
      downloadPath: `/v1/web/decrypt/${id}/download`,
      bytes
    };
  }

  /** Resume / progress snapshot for a chunked artifact upload (filesystem truth). */
  function buildChunkAckPayload({
    id,
    chunkIndex = null,
    chunkTotal,
    receivedList,
    totalBytes,
    skippedBody = false,
    assembling = false,
    fileName = null,
    chunkSize = null,
    fileSize = null,
    extra = null
  }) {
    const receivedIndexes = Array.isArray(receivedList) ? receivedList.slice() : [];
    const missing = [];
    for (let i = 0; i < chunkTotal; i++) {
      if (!receivedIndexes.includes(i)) missing.push(i);
    }
    const uploadId = `${id}:${chunkTotal}`;
    const payload = {
      ok: true,
      uploadId,
      chunk: chunkIndex,
      received: receivedIndexes.length,
      receivedIndexes,
      missing,
      total: chunkTotal,
      bytes: totalBytes,
      ackBytes: totalBytes,
      fileName: fileName || null,
      chunkSize: chunkSize != null ? Number(chunkSize) : null,
      fileSize: fileSize != null ? Number(fileSize) : null,
      duplicate: !!skippedBody,
      assembling: !!assembling
    };
    if (extra && typeof extra === 'object') Object.assign(payload, extra);
    return payload;
  }

  function inferChunkTotalFromParts(partsDir) {
    try {
      let max = -1;
      for (const name of fs.readdirSync(partsDir)) {
        const m = /^chunk-(\d+)$/.exec(name);
        if (!m) continue;
        const n = Number(m[1]);
        if (Number.isInteger(n) && n > max) max = n;
      }
      return max >= 0 ? max + 1 : 0;
    } catch (_) {
      return 0;
    }
  }

  // --- Sparse / offset-based upload (preferred) ---------------------------------

  function sparsePartsDirFor(dest) {
    return `${dest}.sparse.parts`;
  }

  function sparseSegmentName(offset, length) {
    return `off-${offset}-len-${length}`;
  }

  /** Merge half-open byte ranges [start, end). */
  function mergeByteRanges(ranges) {
    const sorted = (Array.isArray(ranges) ? ranges : [])
      .map((r) => [Number(r[0]), Number(r[1])])
      .filter((r) => Number.isFinite(r[0]) && Number.isFinite(r[1]) && r[1] > r[0])
      .sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    if (!sorted.length) return [];
    const out = [sorted[0].slice()];
    for (let i = 1; i < sorted.length; i++) {
      const cur = sorted[i];
      const last = out[out.length - 1];
      if (cur[0] <= last[1]) {
        last[1] = Math.max(last[1], cur[1]);
      } else {
        out.push(cur.slice());
      }
    }
    return out;
  }

  function coveredBytes(ranges) {
    return mergeByteRanges(ranges).reduce((sum, r) => sum + (r[1] - r[0]), 0);
  }

  function holesFromRanges(fileSize, ranges) {
    const merged = mergeByteRanges(ranges);
    const holes = [];
    let cursor = 0;
    for (const [start, end] of merged) {
      if (start > cursor) holes.push([cursor, start]);
      cursor = Math.max(cursor, end);
    }
    if (cursor < fileSize) holes.push([cursor, fileSize]);
    return holes;
  }

  function listSparseSegments(partsDir) {
    const out = [];
    try {
      for (const name of fs.readdirSync(partsDir)) {
        const m = /^off-(\d+)-len-(\d+)$/.exec(name);
        if (!m) continue;
        const offset = Number(m[1]);
        const length = Number(m[2]);
        if (!Number.isInteger(offset) || !Number.isInteger(length) || offset < 0 || length <= 0) continue;
        const full = path.join(partsDir, name);
        let size = 0;
        try { size = fs.statSync(full).size; } catch (_) { continue; }
        if (size !== length) continue;
        out.push({ offset, length, path: full, end: offset + length });
      }
    } catch (_) {}
    out.sort((a, b) => a.offset - b.offset || a.length - b.length);
    return out;
  }

  function byteRangesOverlap(a0, a1, b0, b1) {
    return a0 < b1 && b0 < a1;
  }

  function readFileSliceSync(filePath, offset, length) {
    const buf = Buffer.alloc(length);
    const fd = fs.openSync(filePath, 'r');
    try {
      let got = 0;
      while (got < length) {
        const n = fs.readSync(fd, buf, got, length - got, offset + got);
        if (n <= 0) break;
        got += n;
      }
      if (got !== length) {
        const err = new Error(`Short read ${got}/${length} from ${filePath}`);
        err.code = 'SHORT_READ';
        throw err;
      }
    } finally {
      try { fs.closeSync(fd); } catch (_) {}
    }
    return buf;
  }

  /**
   * Overlaps are only allowed when the overlapping bytes are identical to an
   * already-published segment (idempotent retry / exact duplicate).
   */
  function evaluateSparseOverlap(partsDir, offset, length, incomingPath) {
    const end = offset + length;
    const overlaps = listSparseSegments(partsDir).filter((seg) =>
      byteRangesOverlap(offset, end, seg.offset, seg.end)
    );
    if (!overlaps.length) return { ok: true, duplicate: false };

    for (const seg of overlaps) {
      const ovStart = Math.max(offset, seg.offset);
      const ovEnd = Math.min(end, seg.end);
      const ovLen = ovEnd - ovStart;
      if (ovLen <= 0) continue;
      let incomingSlice;
      let existingSlice;
      try {
        incomingSlice = readFileSliceSync(incomingPath, ovStart - offset, ovLen);
        existingSlice = readFileSliceSync(seg.path, ovStart - seg.offset, ovLen);
      } catch (err) {
        return {
          ok: false,
          error: 'range_overlap_unreadable',
          message: String(err && err.message || err)
        };
      }
      if (!incomingSlice.equals(existingSlice)) {
        return {
          ok: false,
          error: 'range_overlap',
          message: `Conflicting sparse range overlapping [${seg.offset},${seg.end})`,
          overlap: [ovStart, ovEnd]
        };
      }
    }
    // Covered by identical existing bytes — safe to skip republish if fully covered.
    const covered = overlaps.some((seg) => seg.offset <= offset && seg.end >= end);
    return { ok: true, duplicate: covered };
  }

  /** Durable mirror of committed sparse ranges (filesystem parts remain source of truth). */
  function writeSparseCommittedManifest(partsDir, fileSize) {
    const segments = listSparseSegments(partsDir);
    const ranges = mergeByteRanges(segments.map((s) => [s.offset, s.end]));
    const holes = holesFromRanges(fileSize, ranges);
    const payload = {
      at: new Date().toISOString(),
      fileSize,
      ackBytes: coveredBytes(ranges),
      ranges,
      holes,
      segments: segments.map((s) => ({ offset: s.offset, length: s.length }))
    };
    const dest = path.join(partsDir, 'committed.json');
    const tmp = `${dest}.tmp.${process.pid}.${Date.now()}.${crypto.randomBytes(3).toString('hex')}`;
    try {
      fs.writeFileSync(tmp, JSON.stringify(payload));
      fs.renameSync(tmp, dest);
    } catch (_) {
      try { fs.unlinkSync(tmp); } catch (_) {}
    }
    return payload;
  }

  function assembleLockPath(dest) {
    return `${dest}.assemble.lock`;
  }

  function isAssembleLocked(dest) {
    try {
      return fs.existsSync(assembleLockPath(dest));
    } catch (_) {
      return false;
    }
  }

  /**
   * Shared completion gate for sparse + chunked transports.
   * Only finalizeArtifactUpload sets artifactReady after integrity + host verify.
   */
  function completeAssembledArtifactTransfer({
    liveDb,
    liveJob,
    id,
    code,
    dest,
    assembledPath,
    bytes,
    fileName,
    req,
    mode
  }) {
    const done = finalizeArtifactUpload(
      liveDb,
      liveJob,
      id,
      code,
      dest,
      assembledPath,
      bytes,
      fileName,
      req
    );
    if (done && !done.error && mode) done.mode = mode;
    return done;
  }

  function sparseSnapshot(dest, fileSizeHint) {
    const partsDir = sparsePartsDirFor(dest);
    const segments = listSparseSegments(partsDir);
    const ranges = mergeByteRanges(segments.map((s) => [s.offset, s.end]));
    const ackBytes = coveredBytes(ranges);
    const fileSize = Number(fileSizeHint) > 0
      ? Number(fileSizeHint)
      : (ranges.length ? ranges[ranges.length - 1][1] : 0);
    const holes = fileSize > 0 ? holesFromRanges(fileSize, ranges) : [];
    const complete = fileSize > 0
      && ranges.length === 1
      && ranges[0][0] === 0
      && ranges[0][1] === fileSize;
    return { partsDir, segments, ranges, holes, ackBytes, fileSize, complete };
  }

  /**
   * Prefer a non-overlapping covering set so identical overlap retries cannot
   * double-write during concat. Segments are applied by file offset.
   */
  function selectSparseCoveringSegments(segments, fileSize) {
    const sorted = (segments || []).slice().sort((a, b) => a.offset - b.offset || b.length - a.length);
    const chosen = [];
    let cursor = 0;
    for (const seg of sorted) {
      if (seg.end <= cursor) continue; // fully covered already
      if (seg.offset > cursor) {
        // Gap — cannot cover.
        return { ok: false, chosen, cursor };
      }
      // Overlap into already-covered prefix is fine; write will seek to offset.
      chosen.push(seg);
      cursor = Math.max(cursor, seg.end);
      if (cursor >= fileSize) break;
    }
    return { ok: cursor >= fileSize, chosen, cursor };
  }

  function assembleSparsePartsSync(partsDir, fileSize, assembledPath) {
    const segments = listSparseSegments(partsDir);
    const ranges = mergeByteRanges(segments.map((s) => [s.offset, s.end]));
    if (!(ranges.length === 1 && ranges[0][0] === 0 && ranges[0][1] === fileSize)) {
      const holes = holesFromRanges(fileSize, ranges);
      const err = new Error(`Sparse assemble incomplete · holes=${JSON.stringify(holes.slice(0, 8))}`);
      err.code = 'SPARSE_INCOMPLETE';
      err.holes = holes;
      throw err;
    }
    const cover = selectSparseCoveringSegments(segments, fileSize);
    if (!cover.ok || !cover.chosen.length) {
      const err = new Error('Sparse assemble could not select a covering segment set');
      err.code = 'SPARSE_INCOMPLETE';
      err.holes = holesFromRanges(fileSize, ranges);
      throw err;
    }
    const expectedBytes = fileSize;
    // Pre-size the file, then write each segment at its absolute offset.
    // This stays correct even when idempotent overlap retries left extra parts.
    const outFd = fs.openSync(assembledPath, 'w');
    try {
      fs.ftruncateSync(outFd, expectedBytes);
      const buf = Buffer.alloc(1024 * 1024);
      for (const seg of cover.chosen) {
        const inFd = fs.openSync(seg.path, 'r');
        try {
          let got = 0;
          while (got < seg.length) {
            const n = fs.readSync(inFd, buf, 0, Math.min(buf.length, seg.length - got), got);
            if (n <= 0) break;
            fs.writeSync(outFd, buf, 0, n, seg.offset + got);
            got += n;
          }
          if (got !== seg.length) {
            const err = new Error(`Sparse segment short read ${got}/${seg.length} @${seg.offset}`);
            err.code = 'SHORT_READ';
            throw err;
          }
        } finally {
          try { fs.closeSync(inFd); } catch (_) {}
        }
      }
    } catch (err) {
      try { fs.closeSync(outFd); } catch (_) {}
      try { fs.unlinkSync(assembledPath); } catch (_) {}
      throw err;
    }
    try { fs.closeSync(outFd); } catch (_) {}
    let written = 0;
    try { written = fs.statSync(assembledPath).size; } catch (_) {}
    if (written !== expectedBytes) {
      try { fs.unlinkSync(assembledPath); } catch (_) {}
      const err = new Error(`Sparse assemble size mismatch (${written} != ${expectedBytes})`);
      err.code = 'ASSEMBLE_SIZE_MISMATCH';
      throw err;
    }
    verifyAssembledArtifact(assembledPath, expectedBytes);
    return { bytes: expectedBytes };
  }

  function buildSparseAckPayload({
    id,
    fileSize,
    ackBytes,
    holes,
    ranges,
    fileName = null,
    segmentSize = null,
    skippedBody = false,
    assembling = false,
    extra = null
  }) {
    const uploadFill = fileSize > 0
      ? Math.max(1, Math.min(100, Math.round((ackBytes / fileSize) * 100)))
      : 0;
    const payload = {
      ok: true,
      mode: 'sparse',
      uploadId: `${id}:sparse:${fileSize}`,
      fileSize,
      bytes: ackBytes,
      ackBytes,
      holes,
      ranges,
      fileName: fileName || null,
      segmentSize: segmentSize != null ? Number(segmentSize) : null,
      uploadPercent: uploadFill,
      duplicate: !!skippedBody,
      assembling: !!assembling,
      // Compatibility with chunked clients probing resume.
      received: null,
      receivedIndexes: null,
      missing: null,
      total: null,
      chunkSize: segmentSize != null ? Number(segmentSize) : null
    };
    if (extra && typeof extra === 'object') Object.assign(payload, extra);
    return payload;
  }

  /**
   * Finish one sparse offset segment: progress ACK, or assemble when complete.
   */
  function finishSparseUpload({
    id,
    code,
    dest,
    partsDir,
    offset,
    length,
    fileSize,
    fileName,
    job,
    res,
    req,
    segmentSize = null,
    skippedBody = false
  }) {
    if (res.headersSent) return;
    try {
      const earlyDb = loadDb();
      const earlyJob = earlyDb.jobs[id];
      if (earlyJob && earlyJob.status === 'completed' && earlyJob.meta && earlyJob.meta.artifactReady
          && fs.existsSync(dest)) {
        clearUploadProgress(id);
        return res.json({
          ok: true,
          mode: 'sparse',
          already: true,
          job: publicJobView(earlyJob),
          downloadPath: `/v1/web/decrypt/${id}/download`,
          bytes: earlyJob.meta.fileBytes || 0,
          ackBytes: earlyJob.meta.fileBytes || 0,
          fileSize,
          duplicate: !!skippedBody
        });
      }
    } catch (_) {}

    // Holes/ranges always derived from published parts on disk (not client claims).
    const segments = listSparseSegments(partsDir);
    const ranges = mergeByteRanges(segments.map((s) => [s.offset, s.end]));
    const ackBytes = coveredBytes(ranges);
    if (ackBytes > MAX_ARTIFACT_BYTES || fileSize > MAX_ARTIFACT_BYTES) {
      try {
        for (const name of fs.readdirSync(partsDir)) {
          try { fs.unlinkSync(path.join(partsDir, name)); } catch (_) {}
        }
        fs.rmdirSync(partsDir);
      } catch (_) {}
      clearUploadProgress(id);
      return res.status(413).json({
        error: 'too_large',
        message: `Artifact exceeds ${MAX_ARTIFACT_BYTES} bytes`
      });
    }
    const holes = holesFromRanges(fileSize, ranges);
    writeSparseCommittedManifest(partsDir, fileSize);
    const uploadFill = Math.max(1, Math.min(100, Math.round((ackBytes / Math.max(fileSize, 1)) * 100)));
    const nowUpload = new Date().toISOString();
    const uploadMsg = `Uploading sparse ${ackBytes}/${fileSize} · upload ${uploadFill}%`;
    writeUploadProgressMonotonic(id, {
      at: nowUpload,
      mode: 'sparse',
      fileName,
      fileBytes: ackBytes,
      fileSize,
      uploadPercent: uploadFill,
      progressMessage: `${uploadMsg} · 99%`,
      progressPercent: 99,
      segmentSize: segmentSize != null ? segmentSize : undefined,
      ranges,
      holes,
      uploadId: `${id}:sparse:${fileSize}`
    });

    const ack = buildSparseAckPayload({
      id,
      fileSize,
      ackBytes,
      holes,
      ranges,
      fileName,
      segmentSize,
      skippedBody,
      extra: { offset, length }
    });

    const complete = holes.length === 0 && ackBytes === fileSize;
    if (!complete) {
      const liveProgress = readUploadProgress(id);
      const lastSavedPct = Number((liveProgress && liveProgress.uploadPercent) || 0);
      const milestone = ackBytes === length
        || uploadFill >= lastSavedPct + 10
        || (fileSize - ackBytes) <= Math.max(length, 1);
      if (milestone) {
        setImmediate(() => {
          try {
            const liveDb = loadDb();
            const liveJob = liveDb.jobs[id] || job;
            if (String(liveJob.phase || '') === 'assembling'
                || String(liveJob.phase || '') === 'verifying'
                || (liveJob.status === 'completed' && liveJob.meta && liveJob.meta.artifactReady)) {
              return;
            }
            const prevBytes = Number(liveJob.meta && liveJob.meta.fileBytes) || 0;
            if (ackBytes < prevBytes && Number(liveJob.meta && liveJob.meta.fileSize) === fileSize) return;
            liveJob.meta = {
              ...(liveJob.meta || {}),
              fileName,
              fileBytes: ackBytes,
              fileSize,
              uploadPercent: uploadFill,
              progressMessage: `${uploadMsg} · 99%`,
              progressPercent: 99,
              uploadMode: 'sparse'
            };
            liveJob.status = 'running';
            liveJob.phase = 'uploading';
            liveJob.error = null;
            liveJob.updatedAt = nowUpload;
            liveJob.history = Array.isArray(liveJob.history) ? liveJob.history : [];
            const prevHist = liveJob.history[liveJob.history.length - 1];
            if (!(prevHist && prevHist.message === uploadMsg)) {
              liveJob.history.push({
                at: nowUpload,
                phase: 'uploading',
                status: 'running',
                message: uploadMsg,
                percent: 99,
                uploadPercent: uploadFill
              });
            }
            if (liveJob.history.length > 500) liveJob.history = liveJob.history.slice(-500);
            liveDb.jobs[id] = liveJob;
            saveDb(liveDb);
          } catch (_) {}
        });
      }
      return res.json(ack);
    }

    const lockPath = assembleLockPath(dest);
    try {
      fs.writeFileSync(lockPath, String(process.pid), { flag: 'wx' });
    } catch (err) {
      if (err && err.code === 'EEXIST') {
        return res.json(buildSparseAckPayload({
          id, fileSize, ackBytes, holes, ranges, fileName, segmentSize, skippedBody, assembling: true
        }));
      }
      return res.status(500).json({
        error: 'assemble_lock_failed',
        message: String(err && err.message || err)
      });
    }

    const liveDb = loadDb();
    const liveJob = liveDb.jobs[id] || job;
    if (liveJob.status === 'completed' && liveJob.meta && liveJob.meta.artifactReady && fs.existsSync(dest)) {
      try { fs.unlinkSync(lockPath); } catch (_) {}
      clearUploadProgress(id);
      return res.json({
        ok: true,
        mode: 'sparse',
        already: true,
        job: publicJobView(liveJob),
        downloadPath: `/v1/web/decrypt/${id}/download`,
        bytes: liveJob.meta.fileBytes || ackBytes,
        ackBytes: liveJob.meta.fileBytes || ackBytes
      });
    }

    // Re-check coverage under the lock before assemble (incoming writes are refused while locked).
    const lockedSegments = listSparseSegments(partsDir);
    const lockedRanges = mergeByteRanges(lockedSegments.map((s) => [s.offset, s.end]));
    const lockedHoles = holesFromRanges(fileSize, lockedRanges);
    if (lockedHoles.length || coveredBytes(lockedRanges) !== fileSize) {
      try { fs.unlinkSync(lockPath); } catch (_) {}
      return res.json(buildSparseAckPayload({
        id,
        fileSize,
        ackBytes: coveredBytes(lockedRanges),
        holes: lockedHoles,
        ranges: lockedRanges,
        fileName,
        segmentSize,
        skippedBody
      }));
    }

    liveJob.status = 'running';
    liveJob.phase = 'assembling';
    liveJob.error = null;
    liveJob.updatedAt = nowUpload;
    liveJob.meta = {
      ...(liveJob.meta || {}),
      fileName,
      fileBytes: fileSize,
      fileSize,
      uploadPercent: 100,
      progressPercent: 99,
      progressMessage: `Assembling IPA · sparse ${fileSize} bytes`,
      artifactReady: false,
      uploadMode: 'sparse'
    };
    liveJob.history = Array.isArray(liveJob.history) ? liveJob.history : [];
    liveJob.history.push({
      at: nowUpload,
      phase: 'assembling',
      status: 'running',
      message: `Assembling IPA · sparse ${fileSize} bytes`,
      percent: 99,
      uploadPercent: 100
    });
    liveDb.jobs[id] = liveJob;
    saveDb(liveDb);

    const assembled = `${dest}.assembled-${process.pid}-${Date.now()}`;
    let assembledBytesFinal = fileSize;
    try {
      const info = assembleSparsePartsSync(partsDir, fileSize, assembled);
      assembledBytesFinal = info.bytes;
      try {
        for (const name of fs.readdirSync(partsDir)) {
          try { fs.unlinkSync(path.join(partsDir, name)); } catch (_) {}
        }
        fs.rmdirSync(partsDir);
      } catch (_) {}
    } catch (err) {
      try { fs.unlinkSync(assembled); } catch (_) {}
      try { fs.unlinkSync(lockPath); } catch (_) {}
      liveJob.status = 'running';
      liveJob.phase = 'uploading';
      liveJob.meta = {
        ...(liveJob.meta || {}),
        progressMessage: `Sparse assemble retry · ${String(err && err.message || err)}`,
        artifactReady: false
      };
      liveDb.jobs[id] = liveJob;
      saveDb(liveDb);
      const integrity = err && [
        'ARTIFACT_BAD_MAGIC',
        'ARTIFACT_BAD_ZIP',
        'ASSEMBLE_SIZE_MISMATCH',
        'SHORT_READ'
      ].includes(err.code);
      const incomplete = err && err.code === 'SPARSE_INCOMPLETE';
      return res.status(incomplete ? 409 : (integrity ? 422 : 500)).json({
        error: incomplete ? 'sparse_incomplete' : (integrity ? 'assemble_integrity' : 'assemble_failed'),
        message: String(err && err.message || err),
        holes: err && err.holes ? err.holes : null
      });
    }

    const done = completeAssembledArtifactTransfer({
      liveDb,
      liveJob,
      id,
      code,
      dest,
      assembledPath: assembled,
      bytes: assembledBytesFinal,
      fileName,
      req,
      mode: 'sparse'
    });
    try { fs.unlinkSync(lockPath); } catch (_) {}
    if (done.error) return res.status(done.status || 500).json(done);
    return res.json(done);
  }

  /**
   * GET resume state — sparse holes or chunk indexes the server has acknowledged.
   */
  app.get(['/v1/jobs/:id/artifact', '/jobs/:id/artifact'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });

    const dest = artifactPathFor(id);
    if (job.status === 'completed' && job.meta && job.meta.artifactReady && fs.existsSync(dest)) {
      return res.json({
        ok: true,
        already: true,
        status: 'completed',
        phase: job.phase || 'uploaded',
        bytes: job.meta.fileBytes || 0,
        ackBytes: job.meta.fileBytes || 0,
        downloadPath: `/v1/web/decrypt/${id}/download`,
        job: publicJobView(job)
      });
    }

    const live = readUploadProgress(id) || {};
    const sparseDir = sparsePartsDirFor(dest);
    const hasSparse = (live.mode === 'sparse')
      || (fs.existsSync(sparseDir) && listSparseSegments(sparseDir).length > 0);
    if (hasSparse) {
      const fileSize = Number(req.query.fileSize || live.fileSize || (job.meta && job.meta.fileSize) || 0) || 0;
      const snap = {
        segments: listSparseSegments(sparseDir),
        get ranges() { return mergeByteRanges(this.segments.map((s) => [s.offset, s.end])); },
        get ackBytes() { return coveredBytes(this.ranges); },
        get holes() { return fileSize > 0 ? holesFromRanges(fileSize, this.ranges) : []; }
      };
      return res.json(buildSparseAckPayload({
        id,
        fileSize: fileSize || snap.ackBytes,
        ackBytes: snap.ackBytes,
        holes: snap.holes,
        ranges: snap.ranges,
        fileName: live.fileName || (job.meta && job.meta.fileName) || null,
        segmentSize: live.segmentSize != null ? live.segmentSize : null,
        extra: {
          status: job.status || null,
          phase: job.phase || null,
          progressMessage: live.progressMessage || (job.meta && job.meta.progressMessage) || null,
          supportsSparse: true
        }
      }));
    }

    const partsDir = `${dest}.parts`;
    let chunkTotal = Number(req.query.total || live.uploadChunkTotal || (job.meta && job.meta.uploadChunkTotal) || 0);
    if (!Number.isInteger(chunkTotal) || chunkTotal < 1) {
      chunkTotal = inferChunkTotalFromParts(partsDir);
    }
    const receivedList = chunkTotal > 0 ? listFinishedChunks(partsDir, chunkTotal) : [];
    let ackBytes = 0;
    for (const idx of receivedList) {
      try { ackBytes += fs.statSync(path.join(partsDir, `chunk-${idx}`)).size; } catch (_) {}
    }
    const payload = buildChunkAckPayload({
      id,
      chunkTotal: Math.max(chunkTotal, 1),
      receivedList,
      totalBytes: ackBytes,
      fileName: live.fileName || (job.meta && job.meta.fileName) || null,
      chunkSize: live.chunkSize != null ? live.chunkSize : null,
      fileSize: live.fileSize != null ? live.fileSize : null,
      extra: {
        mode: 'chunked',
        supportsSparse: true,
        status: job.status || null,
        phase: job.phase || null,
        progressMessage: (live.progressMessage) || (job.meta && job.meta.progressMessage) || null,
        uploadPercent: live.uploadPercent != null
          ? live.uploadPercent
          : (job.meta && job.meta.uploadPercent != null ? job.meta.uploadPercent : null)
      }
    });
    return res.json(payload);
  });

  /**
   * Phone uploads decrypted IPA bytes (raw body).
   * Supports one-shot uploads and chunked uploads (X-AS-Chunk-Index / X-AS-Chunk-Total)
   * so large IPAs survive Apache's short ProxyTimeout.
   *
   * Chunk receiver responds from filesystem + sidecar immediately. Durable
   * licenses.json persistence runs on milestones without blocking the ACK when possible.
   */
  app.post(['/v1/jobs/:id/artifact', '/jobs/:id/artifact'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });
    // VPS-owned jobs: phone only serves after VPS POSTs request-pull (folder grab).
    const vpsOwnedJob = Boolean(job.meta && job.meta.vpsOwned);
    if (vpsOwnedJob && !pullAlreadyRequested(job, id)) {
      return res.status(409).json({
        error: 'awaiting_vps_pull',
        message: 'VPS must request-pull before the Library IPA can be served'
      });
    }
    if (vpsOwnedJob) pullRequested.set(id, true);
    // Allow retry after a timed-out / failed upload attempt.
    const status = String(job.status || '');
    if (!['pending', 'claimed', 'running', 'failed'].includes(status) && status !== 'completed') {
      return res.status(409).json({ error: 'not_uploadable', status });
    }
    if (status === 'completed' && job.meta && job.meta.artifactReady && fs.existsSync(artifactPathFor(id))) {
      return res.json({
        ok: true,
        job: publicJobView(job),
        downloadPath: `/v1/web/decrypt/${id}/download`,
        bytes: job.meta.fileBytes || 0,
        already: true
      });
    }

    if (!fs.existsSync(ARTIFACTS_DIR)) fs.mkdirSync(ARTIFACTS_DIR, { recursive: true });
    const dest = artifactPathFor(id);
    const chunkIndexRaw = req.get('x-as-chunk-index');
    const chunkTotalRaw = req.get('x-as-chunk-total');
    const chunked = chunkIndexRaw != null && String(chunkIndexRaw).trim() !== ''
      && chunkTotalRaw != null && String(chunkTotalRaw).trim() !== '';
    const chunkIndex = chunked ? Number(chunkIndexRaw) : 0;
    const chunkTotal = chunked ? Number(chunkTotalRaw) : 1;
    if (chunked && (!Number.isInteger(chunkIndex) || !Number.isInteger(chunkTotal)
        || chunkTotal < 1 || chunkIndex < 0 || chunkIndex >= chunkTotal)) {
      return res.status(400).json({ error: 'invalid_chunk', message: 'Bad X-AS-Chunk-Index / X-AS-Chunk-Total' });
    }

    const fileName = String(
      req.get('x-as-filename')
      || req.query.fileName
      || `${(job.meta && job.meta.bundleId) || 'app'}-${(job.meta && job.meta.versionString) || 'decrypted'}.ipa`
    ).replace(/[^\w.\-]+/g, '_');
    const declaredChunkSize = Number(req.get('x-as-chunk-size') || req.query.chunkSize || 0) || null;
    const declaredFileSize = Number(req.get('x-as-file-size') || req.query.fileSize || 0) || null;
    const uploadIdHeader = String(req.get('x-as-upload-id') || '').trim() || null;
    const offsetRaw = req.get('x-as-file-offset');
    const sparseRequested = !chunked
      && offsetRaw != null && String(offsetRaw).trim() !== ''
      && Number.isFinite(declaredFileSize) && declaredFileSize > 0;
    const fileOffset = sparseRequested ? Number(offsetRaw) : NaN;
    if (sparseRequested) {
      if (!Number.isInteger(fileOffset) || fileOffset < 0 || fileOffset >= declaredFileSize) {
        return res.status(400).json({
          error: 'invalid_offset',
          message: 'Bad X-AS-File-Offset / X-AS-File-Size'
        });
      }
    }

    // --- Sparse offset mode (preferred): off-{offset}-len-{length} segments -----
    if (sparseRequested) {
      // Refuse new range writes while assemble/verify holds the lock.
      if (isAssembleLocked(dest)) {
        const snapParts = sparsePartsDirFor(dest);
        const snap = sparseSnapshot(dest, declaredFileSize);
        let drained = false;
        const afterDrain = () => {
          if (drained || res.headersSent) return;
          drained = true;
          return res.json(buildSparseAckPayload({
            id,
            fileSize: declaredFileSize,
            ackBytes: snap.ackBytes,
            holes: snap.holes,
            ranges: snap.ranges,
            fileName,
            segmentSize: declaredChunkSize,
            assembling: true,
            extra: { status: 'assembling' }
          }));
        };
        req.on('end', afterDrain);
        req.on('error', afterDrain);
        req.resume();
        return;
      }

      const partsDir = sparsePartsDirFor(dest);
      if (!fs.existsSync(partsDir)) fs.mkdirSync(partsDir, { recursive: true });
      // Switching into sparse from a prior chunked session — drop old chunk parts.
      try {
        const legacyParts = `${dest}.parts`;
        if (fs.existsSync(legacyParts)) {
          for (const name of fs.readdirSync(legacyParts)) {
            try { fs.unlinkSync(path.join(legacyParts, name)); } catch (_) {}
          }
          try { fs.rmdirSync(legacyParts); } catch (_) {}
        }
      } catch (_) {}
      const live = readUploadProgress(id);
      if (live && live.mode === 'sparse' && Number(live.fileSize) > 0
          && Number(live.fileSize) !== declaredFileSize) {
        try {
          for (const name of fs.readdirSync(partsDir)) {
            try { fs.unlinkSync(path.join(partsDir, name)); } catch (_) {}
          }
        } catch (_) {}
        clearUploadProgress(id);
      }

      const contentLen = Number(req.get('content-length'));
      if (Number.isFinite(contentLen) && contentLen > 0) {
        if (fileOffset + contentLen > declaredFileSize) {
          return res.status(400).json({
            error: 'invalid_offset',
            message: 'X-AS-File-Offset + Content-Length exceeds X-AS-File-Size'
          });
        }
      }
      // Exact same offset+length may already exist — still read the body and
      // verify bytes before treating the retry as an idempotent duplicate.
      const tmp = path.join(
        partsDir,
        `${sparseSegmentName(fileOffset, Number.isFinite(contentLen) ? contentLen : 0)}.partial.${process.pid}.${Date.now()}.${crypto.randomBytes(4).toString('hex')}`
      );
      let bytes = 0;
      let settled = false;
      const fail = (statusCode, error, message) => {
        if (settled) return;
        settled = true;
        try { fs.unlinkSync(tmp); } catch (_) {}
        if (!res.headersSent) res.status(statusCode).json({ error, message });
      };
      const out = fs.createWriteStream(tmp, { flags: 'wx' });
      req.on('data', (chunk) => {
        bytes += chunk.length;
        if (fileOffset + bytes > declaredFileSize || bytes > MAX_ARTIFACT_BYTES) {
          req.destroy();
          out.destroy();
          fail(413, 'too_large', `Segment exceeds file bounds or ${MAX_ARTIFACT_BYTES} bytes`);
        }
      });
      req.on('error', () => fail(400, 'upload_failed', 'Request stream error'));
      out.on('error', () => fail(500, 'write_failed', 'Could not write artifact'));
      out.on('finish', () => {
        if (settled) return;
        settled = true;
        if (bytes <= 0 || fileOffset + bytes > declaredFileSize) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          return res.status(400).json({
            error: 'invalid_offset',
            message: 'Segment empty or extends past X-AS-File-Size'
          });
        }
        // Truncated / padded bodies must not publish — client will retry the range.
        if (Number.isFinite(contentLen) && contentLen > 0 && bytes !== contentLen) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          return res.status(400).json({
            error: 'length_mismatch',
            message: `Received ${bytes} bytes but Content-Length was ${contentLen}`
          });
        }
        // Reject conflicting overlaps; allow identical / exact duplicates.
        const overlap = evaluateSparseOverlap(partsDir, fileOffset, bytes, tmp);
        if (!overlap.ok) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          return res.status(409).json({
            error: overlap.error || 'range_overlap',
            message: overlap.message || 'Conflicting sparse range',
            overlap: overlap.overlap || null
          });
        }
        if (overlap.duplicate) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          return finishSparseUpload({
            id,
            code,
            dest,
            partsDir,
            offset: fileOffset,
            length: bytes,
            fileSize: declaredFileSize,
            fileName,
            job,
            res,
            req,
            segmentSize: declaredChunkSize,
            skippedBody: true
          });
        }
        if (isAssembleLocked(dest)) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          const snap = sparseSnapshot(dest, declaredFileSize);
          return res.json(buildSparseAckPayload({
            id,
            fileSize: declaredFileSize,
            ackBytes: snap.ackBytes,
            holes: snap.holes,
            ranges: snap.ranges,
            fileName,
            segmentSize: declaredChunkSize,
            assembling: true
          }));
        }
        const partFinal = path.join(partsDir, sparseSegmentName(fileOffset, bytes));
        try {
          publishChunkAtomically(tmp, partFinal, bytes);
        } catch (err) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          const conflict = err && err.code === 'PART_CONTENT_CONFLICT';
          return res.status(conflict ? 409 : 500).json({
            error: conflict ? 'range_overlap' : 'segment_publish_failed',
            message: String(err && err.message || err)
          });
        }
        writeSparseCommittedManifest(partsDir, declaredFileSize);
        return finishSparseUpload({
          id,
          code,
          dest,
          partsDir,
          offset: fileOffset,
          length: bytes,
          fileSize: declaredFileSize,
          fileName,
          job,
          res,
          req,
          segmentSize: declaredChunkSize,
          skippedBody: false
        });
      });
      req.pipe(out);
      return;
    }

    // Chunked uploads land in per-index part files so phones can post several
    // chunks in parallel (out of order). One-shot uploads still write a tmp.
    // Unique *.partial.* temps — createWriteStream creates the path immediately,
    // and concurrent writers must not share one partial file.
    const partsDir = chunked ? `${dest}.parts` : null;
    const partFinal = chunked ? path.join(partsDir, `chunk-${chunkIndex}`) : null;
    const tmp = chunked
      ? path.join(
        partsDir,
        `chunk-${chunkIndex}.partial.${process.pid}.${Date.now()}.${crypto.randomBytes(4).toString('hex')}`
      )
      : `${dest}.tmp-${process.pid}-${Date.now()}-${crypto.randomBytes(4).toString('hex')}`;

    if (chunked) {
      // Refuse new chunk publishes while assemble/verify holds the lock.
      if (isAssembleLocked(dest)) {
        let drained = false;
        const afterDrain = () => {
          if (drained || res.headersSent) return;
          drained = true;
          const receivedList = listFinishedChunks(partsDir, chunkTotal);
          return res.json(buildChunkAckPayload({
            id,
            chunkTotal,
            receivedList,
            totalBytes: 0,
            fileName,
            chunkSize: declaredChunkSize,
            fileSize: declaredFileSize,
            assembling: true,
            extra: { mode: 'chunked', status: 'assembling' }
          }));
        };
        req.on('end', afterDrain);
        req.on('error', afterDrain);
        req.resume();
        return;
      }

      const liveProgress = readUploadProgress(id);
      const priorTotal = (job.meta && job.meta.uploadChunkTotal != null)
        ? Number(job.meta.uploadChunkTotal)
        : (liveProgress && liveProgress.uploadChunkTotal != null
          ? Number(liveProgress.uploadChunkTotal)
          : null);
      if (!fs.existsSync(partsDir)) fs.mkdirSync(partsDir, { recursive: true });
      // New chunk total means a fresh upload session — drop stale parts.
      if (priorTotal != null && priorTotal !== chunkTotal) {
        try {
          for (const name of fs.readdirSync(partsDir)) {
            try { fs.unlinkSync(path.join(partsDir, name)); } catch (_) {}
          }
        } catch (_) {}
        clearUploadProgress(id);
        job.meta = {
          ...(job.meta || {}),
          uploadChunkTotal: chunkTotal,
          uploadChunksReceived: [],
          uploadPercent: 0
        };
        db.jobs[id] = job;
        saveDb(db);
      }

      // Idempotent short-circuit: identical chunk already on disk — drain body,
      // skip rewrite, continue to progress / assemble from filesystem truth.
      if (fs.existsSync(partFinal)) {
        let existingSize = -1;
        try { existingSize = fs.statSync(partFinal).size; } catch (_) {}
        const declared = Number(req.get('content-length'));
        if (existingSize > 0 && Number.isFinite(declared) && declared === existingSize) {
          let drained = false;
          const afterDrain = () => {
            if (drained) return;
            drained = true;
            finishChunkedUpload({
              id,
              code,
              dest,
              partsDir,
              chunkIndex,
              chunkTotal,
              fileName,
              job,
              res,
              req,
              bytesHint: existingSize,
              skippedBody: true,
              chunkSize: declaredChunkSize,
              fileSize: declaredFileSize,
              uploadId: uploadIdHeader
            });
          };
          req.on('end', afterDrain);
          req.on('error', afterDrain);
          req.resume();
          return;
        }
      }
    }

    let bytes = 0;
    let settled = false;
    const fail = (statusCode, error, message) => {
      if (settled) return;
      settled = true;
      try { fs.unlinkSync(tmp); } catch (_) {}
      if (!res.headersSent) res.status(statusCode).json({ error, message });
    };
    const out = fs.createWriteStream(tmp, { flags: 'wx' });
    req.on('data', (chunk) => {
      bytes += chunk.length;
      if (bytes > MAX_ARTIFACT_BYTES) {
        req.destroy();
        out.destroy();
        fail(413, 'too_large', `Artifact exceeds ${MAX_ARTIFACT_BYTES} bytes`);
      }
    });
    req.on('error', () => fail(400, 'upload_failed', 'Request stream error'));
    out.on('error', () => fail(500, 'write_failed', 'Could not write artifact'));
    out.on('finish', () => {
      if (settled) return;
      settled = true;
      if (chunked) {
        const declaredLen = Number(req.get('content-length'));
        if (Number.isFinite(declaredLen) && declaredLen > 0 && bytes !== declaredLen) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          return res.status(400).json({
            error: 'length_mismatch',
            message: `Received ${bytes} bytes but Content-Length was ${declaredLen}`
          });
        }
        if (isAssembleLocked(dest)) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          const receivedList = listFinishedChunks(partsDir, chunkTotal);
          return res.json(buildChunkAckPayload({
            id,
            chunkTotal,
            receivedList,
            totalBytes: 0,
            fileName,
            chunkSize: declaredChunkSize,
            fileSize: declaredFileSize,
            assembling: true,
            extra: { mode: 'chunked', status: 'assembling' }
          }));
        }
        try {
          publishChunkAtomically(tmp, partFinal, bytes);
        } catch (err) {
          try { fs.unlinkSync(tmp); } catch (_) {}
          const conflict = err && err.code === 'PART_CONTENT_CONFLICT';
          return res.status(conflict ? 409 : 500).json({
            error: conflict ? 'chunk_conflict' : 'chunk_publish_failed',
            message: String(err && err.message || err)
          });
        }
        return finishChunkedUpload({
          id,
          code,
          dest,
          partsDir,
          chunkIndex,
          chunkTotal,
          fileName,
          job,
          res,
          req,
          bytesHint: bytes,
          skippedBody: false,
          chunkSize: declaredChunkSize,
          fileSize: declaredFileSize,
          uploadId: uploadIdHeader
        });
      }
      const done = completeAssembledArtifactTransfer({
        liveDb: db,
        liveJob: job,
        id,
        code,
        dest,
        assembledPath: tmp,
        bytes,
        fileName,
        req,
        mode: 'oneshot'
      });
      if (done.error) return res.status(done.status || 500).json(done);
      return res.json(done);
    });
    req.pipe(out);
  });

  /**
   * After a chunk is on disk (new or duplicate), update monotonic progress and
   * assemble only when every expected part is present. Completion happens only
   * inside finalizeArtifactUpload after integrity + host verify.
   */
  function finishChunkedUpload({
    id,
    code,
    dest,
    partsDir,
    chunkIndex,
    chunkTotal,
    fileName,
    job,
    res,
    req,
    bytesHint,
    skippedBody,
    chunkSize = null,
    fileSize = null,
    uploadId = null
  }) {
    if (res.headersSent) return;
    // Already finalized — do not re-assemble from leftover parts.
    try {
      const earlyDb = loadDb();
      const earlyJob = earlyDb.jobs[id];
      if (earlyJob && earlyJob.status === 'completed' && earlyJob.meta && earlyJob.meta.artifactReady
          && fs.existsSync(dest)) {
        clearUploadProgress(id);
        return res.json({
          ok: true,
          job: publicJobView(earlyJob),
          downloadPath: `/v1/web/decrypt/${id}/download`,
          bytes: earlyJob.meta.fileBytes || 0,
          ackBytes: earlyJob.meta.fileBytes || 0,
          already: true,
          duplicate: !!skippedBody,
          uploadId: uploadId || `${id}:${chunkTotal}`
        });
      }
    } catch (_) {}

    // Filesystem is source of truth for parallel posts.
    let receivedList = listFinishedChunks(partsDir, chunkTotal);
    if (!receivedList.includes(chunkIndex)) {
      receivedList = [...receivedList, chunkIndex].sort((a, b) => a - b);
    }
    let assembledBytes = 0;
    for (const idx of receivedList) {
      try {
        assembledBytes += fs.statSync(path.join(partsDir, `chunk-${idx}`)).size;
      } catch (_) {}
    }
    if (assembledBytes > MAX_ARTIFACT_BYTES) {
      try {
        for (const name of fs.readdirSync(partsDir)) {
          try { fs.unlinkSync(path.join(partsDir, name)); } catch (_) {}
        }
        fs.rmdirSync(partsDir);
      } catch (_) {}
      clearUploadProgress(id);
      return res.status(413).json({
        error: 'too_large',
        message: `Artifact exceeds ${MAX_ARTIFACT_BYTES} bytes`
      });
    }
    const totalBytes = assembledBytes || Number(bytesHint) || 0;
    const uploadFill = Math.max(
      1,
      Math.min(100, Math.round((receivedList.length / chunkTotal) * 100))
    );
    const prevPct = Number(job.meta && job.meta.progressPercent);
    const overallPct = Math.max(Number.isFinite(prevPct) ? prevPct : 0, 99);
    const uploadMsg = `Uploading chunk ${receivedList.length}/${chunkTotal} · upload ${uploadFill}%`;
    const nowUpload = new Date().toISOString();
    writeUploadProgressMonotonic(id, {
      at: nowUpload,
      fileName,
      fileBytes: totalBytes,
      uploadChunkTotal: chunkTotal,
      uploadChunksReceived: receivedList.length,
      uploadPercent: uploadFill,
      progressMessage: `${uploadMsg} · ${overallPct}%`,
      progressPercent: overallPct,
      chunkSize: chunkSize != null ? chunkSize : undefined,
      fileSize: fileSize != null ? fileSize : undefined,
      uploadId: uploadId || `${id}:${chunkTotal}`
    });

    const ackBase = {
      id,
      chunkIndex,
      chunkTotal,
      receivedList,
      totalBytes,
      skippedBody,
      fileName,
      chunkSize,
      fileSize
    };

    const allPresent = receivedList.length >= chunkTotal
      && receivedList.length === chunkTotal
      && receivedList.every((n, i) => n === i);

    if (!allPresent) {
      // Persist DB only on milestones — never block the chunk ACK on licenses.json I/O.
      const liveProgress = readUploadProgress(id);
      const lastSavedPct = Number(
        (liveProgress && liveProgress.uploadPercent)
        || (job.meta && job.meta.uploadPercent)
        || 0
      );
      const milestone = receivedList.length === 1
        || uploadFill >= lastSavedPct + 10
        || receivedList.length === chunkTotal - 1;
      if (milestone) {
        const milestoneArgs = {
          chunkTotal,
          receivedList: receivedList.slice(),
          uploadFill,
          uploadMsg,
          overallPct,
          fileName,
          nowUpload
        };
        setImmediate(() => {
          try {
            const liveDb = loadDb();
            const liveJob = liveDb.jobs[id] || job;
            if (applyUploadMilestoneIfNewer(liveJob, milestoneArgs)) {
              liveDb.jobs[id] = liveJob;
              saveDb(liveDb);
            }
          } catch (_) {}
        });
      }
      return res.json(buildChunkAckPayload(ackBase));
    }

    // Only one request may assemble when the final parallel chunks land together.
    const lockPath = assembleLockPath(dest);
    try {
      fs.writeFileSync(lockPath, String(process.pid), { flag: 'wx' });
    } catch (err) {
      if (err && err.code === 'EEXIST') {
        return res.json(buildChunkAckPayload({
          ...ackBase,
          assembling: true
        }));
      }
      return res.status(500).json({
        error: 'assemble_lock_failed',
        message: String(err && err.message || err)
      });
    }

    const liveDb = loadDb();
    const liveJob = liveDb.jobs[id] || job;
    // Another request may have finished while we waited for the lock.
    if (liveJob.status === 'completed' && liveJob.meta && liveJob.meta.artifactReady
        && fs.existsSync(dest)) {
      try { fs.unlinkSync(lockPath); } catch (_) {}
      clearUploadProgress(id);
      return res.json({
        ok: true,
        mode: 'chunked',
        job: publicJobView(liveJob),
        downloadPath: `/v1/web/decrypt/${id}/download`,
        bytes: liveJob.meta.fileBytes || totalBytes,
        already: true
      });
    }

    // Re-list under the lock before assemble (incoming writes are refused while locked).
    receivedList = listFinishedChunks(partsDir, chunkTotal);
    if (receivedList.length !== chunkTotal) {
      try { fs.unlinkSync(lockPath); } catch (_) {}
      return res.json(buildChunkAckPayload({
        ...ackBase,
        receivedList,
        received: receivedList.length
      }));
    }

    liveJob.status = 'running';
    liveJob.phase = 'assembling';
    liveJob.error = null;
    liveJob.updatedAt = nowUpload;
    liveJob.meta = {
      ...(liveJob.meta || {}),
      fileName,
      uploadChunkTotal: chunkTotal,
      uploadChunksReceived: receivedList,
      uploadChunkNext: receivedList.length,
      uploadPercent: 100,
      progressPercent: 99,
      progressMessage: `Assembling IPA · ${receivedList.length}/${chunkTotal} chunks`,
      artifactReady: false,
      uploadMode: 'chunked'
    };
    liveJob.history = Array.isArray(liveJob.history) ? liveJob.history : [];
    liveJob.history.push({
      at: nowUpload,
      phase: 'assembling',
      status: 'running',
      message: `Assembling IPA · ${receivedList.length}/${chunkTotal} chunks`,
      percent: 99,
      uploadPercent: 100
    });
    if (liveJob.history.length > 500) liveJob.history = liveJob.history.slice(-500);
    liveDb.jobs[id] = liveJob;
    saveDb(liveDb);
    writeUploadProgressMonotonic(id, {
      at: nowUpload,
      mode: 'chunked',
      fileName,
      fileBytes: totalBytes,
      uploadChunkTotal: chunkTotal,
      uploadChunksReceived: chunkTotal,
      uploadPercent: 100,
      progressMessage: `Assembling IPA · ${chunkTotal}/${chunkTotal} chunks`,
      progressPercent: 99
    });

    const assembled = `${dest}.assembled-${process.pid}-${Date.now()}`;
    let assembledBytesFinal = totalBytes;
    try {
      // Re-list and require every index immediately before concat.
      receivedList = listFinishedChunks(partsDir, chunkTotal);
      requireAllChunks(partsDir, chunkTotal);
      const assembledInfo = assembleChunkPartsSync(partsDir, chunkTotal, assembled);
      assembledBytesFinal = assembledInfo.bytes;
      try {
        for (const name of fs.readdirSync(partsDir)) {
          try { fs.unlinkSync(path.join(partsDir, name)); } catch (_) {}
        }
        fs.rmdirSync(partsDir);
      } catch (_) {}
    } catch (err) {
      try { fs.unlinkSync(assembled); } catch (_) {}
      try { fs.unlinkSync(lockPath); } catch (_) {}
      liveJob.status = 'running';
      liveJob.phase = 'uploading';
      liveJob.error = null;
      liveJob.meta = {
        ...(liveJob.meta || {}),
        progressMessage: `Upload assemble retry · ${String(err && err.message || err)}`,
        artifactReady: false
      };
      liveDb.jobs[id] = liveJob;
      saveDb(liveDb);
      if (err && err.code === 'CHUNK_MISSING') {
        return res.status(409).json({
          error: 'chunk_missing',
          message: String(err.message || err),
          missing: err.missing,
          missingAll: err.missingAll || null
        });
      }
      const integrity = err && [
        'ARTIFACT_EMPTY',
        'ARTIFACT_TOO_LARGE',
        'ARTIFACT_TOO_SMALL',
        'ARTIFACT_BAD_MAGIC',
        'ARTIFACT_BAD_ZIP',
        'ASSEMBLE_SIZE_MISMATCH'
      ].includes(err.code);
      return res.status(integrity ? 422 : 500).json({
        error: integrity ? 'assemble_integrity' : 'assemble_failed',
        message: String(err && err.message || err)
      });
    }

    liveJob.meta = {
      ...(liveJob.meta || {}),
      uploadChunksReceived: null,
      uploadChunkTotal: null
    };
    liveDb.jobs[id] = liveJob;
    const done = completeAssembledArtifactTransfer({
      liveDb,
      liveJob,
      id,
      code,
      dest,
      assembledPath: assembled,
      bytes: assembledBytesFinal,
      fileName,
      req,
      mode: 'chunked'
    });
    try { fs.unlinkSync(lockPath); } catch (_) {}
    if (done.error) return res.status(done.status || 500).json(done);
    return res.json(done);
  }

  function libraryFileBytes(job) {
    const meta = (job && job.meta) || {};
    const bytes = Number(meta.fileBytes || meta.fileSize || 0);
    return Number.isFinite(bytes) && bytes > 64 ? Math.floor(bytes) : 0;
  }

  function nextLibraryRange(job) {
    const fileBytes = libraryFileBytes(job);
    const offset = Math.max(0, Math.floor(Number((job.meta && job.meta.pullOffset) || 0)));
    if (!fileBytes || offset >= fileBytes) return null;
    return {
      offset,
      length: Math.min(LIBRARY_PULL_CHUNK, fileBytes - offset),
      fileBytes
    };
  }

  function libraryArtifactReady(id, bytes) {
    try {
      verifyAssembledArtifact(artifactPathFor(id), bytes);
      return true;
    } catch (_) {
      return false;
    }
  }

  function completeLibraryPull(db, job, id, code, fileName) {
    const dest = artifactPathFor(id);
    const partial = libraryPullPathFor(id);
    const bytes = libraryFileBytes(job);
    const alreadyPulled = !fs.existsSync(partial) && libraryArtifactReady(id, bytes);
    if (alreadyPulled && job.status === 'completed' && job.meta && job.meta.artifactReady) {
      return {
        ok: true,
        job: publicJobView(job),
        downloadPath: `/v1/web/decrypt/${id}/download`,
        bytes
      };
    }
    if (!alreadyPulled) {
      try {
        if (!fs.existsSync(partial)) {
          const err = new Error(`Library pull file missing for ${id}`);
          err.code = 'ARTIFACT_MISSING';
          throw err;
        }
        // rename replaces dest. Deleting dest first left a finished IPA gone
        // when a second chunk arrived after the pull had already completed.
        fs.renameSync(partial, dest);
        verifyAssembledArtifact(dest, bytes);
      } catch (err) {
        if (!fs.existsSync(partial) && libraryArtifactReady(id, bytes)) {
          // Another completion already moved the IPA into place.
        } else {
          try { fs.unlinkSync(partial); } catch (_) {}
          if (!libraryArtifactReady(id, bytes)) {
            try { fs.unlinkSync(dest); } catch (_) {}
          }
          job.status = 'failed';
          job.phase = 'pull_failed';
          job.error = 'VPS pull failed integrity check: ' + String(err && err.message || err);
          job.updatedAt = new Date().toISOString();
          job.history = Array.isArray(job.history) ? job.history : [];
          job.history.push({ at: job.updatedAt, phase: 'pull_failed', status: 'failed', message: job.error });
          db.jobs[id] = job;
          saveDb(db);
          return { error: 'pull_failed', message: job.error, status: 422 };
        }
      }
    }
    const verify = hostVerifyIpa(dest);
    const now = new Date().toISOString();
    let safeName = String(fileName || (job.meta && job.meta.fileName) || 'app.ipa')
      .replace(/[^\w.\-\[\]]+/g, '_')
      .replace(/\.json$/i, '');
    if (!/\.ipa$/i.test(safeName)) safeName += '.ipa';
    if (verify.ok === false) {
      try { fs.unlinkSync(dest); } catch (_) {}
      job.status = 'failed';
      job.phase = 'verify_failed';
      job.error = 'Host verification failed · ' + String(verify.summary || verify.reason || 'verify failed');
      job.updatedAt = now;
      job.meta = { ...(job.meta || {}), artifactReady: false, verification: 'failed', verificationSummary: verify.summary || null };
      job.history = Array.isArray(job.history) ? job.history : [];
      job.history.push({ at: now, phase: 'verify_failed', status: 'failed', message: job.error });
      db.jobs[id] = job;
      saveDb(db);
      return { error: 'verify_failed', message: job.error, status: 422, job: publicJobView(job) };
    }
    const verification = verify.ok === true ? 'clean' : (verify.skipped ? 'skipped' : 'clean');
    job.status = 'completed';
    job.phase = 'uploaded';
    job.error = null;
    job.updatedAt = now;
    job.meta = {
      ...(job.meta || {}),
      artifactReady: true,
      fileName: safeName,
      fileBytes: bytes,
      pullOffset: bytes,
      uploadPercent: 100,
      progressPercent: 100,
      progressMessage: `IPA ready · ${safeName}`,
      verification,
      verificationSummary: verify.summary || null
    };
    job.history = Array.isArray(job.history) ? job.history : [];
    job.history.push({
      at: now,
      phase: 'uploaded',
      status: 'completed',
      message: `VPS fetched ${safeName} · ${bytes} bytes`,
      percent: 100
    });
    db.jobs[id] = job;
    appendEvent(db, code, {
      kind: 'decrypt',
      message: `Web decrypt fetched · ${safeName} · ${bytes} bytes`,
      meta: { jobId: id, fileName: safeName, fileBytes: bytes, source: 'web', verification }
    });
    saveDb(db);
    return { ok: true, job: publicJobView(job), downloadPath: `/v1/web/decrypt/${id}/download`, bytes };
  }

  function armLegacyLibraryPull(job) {
    if (!job || (job.meta && job.meta.libraryServe)) return false;
    const phase = String(job.phase || '');
    if (phase !== 'ready_for_pull' && phase !== 'pulling' && phase !== 'awaiting_vps_pull') return false;
    if (job.meta && job.meta.artifactReady) return false;
    if (fs.existsSync(artifactPathFor(job.id))) return false;
    const last = Date.parse((job.meta && job.meta.lastPullArmAt) || '');
    if (Number.isFinite(last) && Date.now() - last < 4000) return false;
    const now = new Date().toISOString();
    if (!job.meta || typeof job.meta !== 'object') job.meta = {};
    job.meta.lastPullArmAt = now;
    job.meta.pullRequestedAt = job.meta.pullRequestedAt || now;
    job.meta.progressMessage = 'VPS fetching decrypted IPA from the phone';
    job.phase = 'pulling';
    job.status = 'running';
    pullRequested.set(job.id, true);
    wakePullAwaiters(job.id, {
      ok: true,
      action: 'stream',
      jobId: job.id,
      fileName: job.meta.fileName || null
    });
    return true;
  }

  function tickLibraryPulls() {
    const db = loadDb();
    let dirty = false;
    for (const job of Object.values(db.jobs || {})) {
      if (!job || job.type !== 'decrypt' || job.source !== 'web') continue;
      if (job.status !== 'running') continue;
      if (armLegacyLibraryPull(job)) {
        db.jobs[job.id] = job;
        dirty = true;
        wakePendingJobListeners(job.code, { jobId: job.id, reason: 'request_pull', pullAction: 'stream' });
      }
    }
    if (dirty) saveDb(db);
  }

  app.get(['/v1/jobs/library-serve', '/jobs/library-serve'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const db = loadDb();
    const items = Object.values(db.jobs || {})
      .filter((job) => job
        && job.code === code
        && job.type === 'decrypt'
        && job.status === 'running'
        && job.meta
        && job.meta.libraryServe === true
        && !job.meta.artifactReady
        && ['ready_for_pull', 'pulling', 'awaiting_vps_pull'].includes(String(job.phase || '')))
      .slice(0, 5)
      .map((job) => ({
        id: job.id,
        status: job.status,
        phase: job.phase,
        meta: {
          libraryPath: job.meta.libraryPath || null,
          fileName: job.meta.fileName || null,
          fileBytes: libraryFileBytes(job) || null,
          pullOffset: Number(job.meta.pullOffset || 0)
        }
      }));
    res.json({ ok: true, items });
  });

  app.post(['/v1/jobs/:id/library-offer', '/jobs/:id/library-offer'], (req, res) => {
    const code = licenseCodeFrom(req, req.body || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });
    if (job.meta && job.meta.artifactReady && fs.existsSync(artifactPathFor(id))) {
      return res.json({ ok: true, action: 'done', job: publicJobView(job) });
    }
    const fileBytes = Math.floor(Number((req.body && (req.body.fileBytes || req.body.fileSize)) || 0));
    const libraryPath = String((req.body && req.body.libraryPath) || '').trim().slice(0, 180);
    const fileName = String((req.body && req.body.fileName) || (job.meta && job.meta.fileName) || 'app.ipa').slice(0, 180);
    if (!Number.isFinite(fileBytes) || fileBytes < 64) {
      return res.status(400).json({ error: 'invalid_size', message: 'fileBytes required' });
    }
    if (!libraryPath) {
      return res.status(400).json({ error: 'missing_library_path', message: 'libraryPath required' });
    }
    if (!fs.existsSync(ARTIFACTS_DIR)) fs.mkdirSync(ARTIFACTS_DIR, { recursive: true });
    const partial = libraryPullPathFor(id);
    const previous = Number((job.meta && job.meta.fileBytes) || 0);
    let pullOffset = Number((job.meta && job.meta.pullOffset) || 0);
    if (previous && previous !== fileBytes) {
      try { fs.unlinkSync(partial); } catch (_) {}
      pullOffset = 0;
    }
    if (!fs.existsSync(partial)) {
      fs.writeFileSync(partial, Buffer.alloc(0));
      pullOffset = 0;
    }
    const now = new Date().toISOString();
    job.status = 'running';
    job.phase = 'pulling';
    job.error = null;
    job.updatedAt = now;
    job.meta = {
      ...(job.meta || {}),
      libraryServe: true,
      libraryPath,
      fileName,
      fileBytes,
      fileSize: fileBytes,
      pullOffset,
      vpsOwned: true,
      readyForPull: true,
      progressPercent: 99,
      uploadPercent: fileBytes ? Math.round((pullOffset / fileBytes) * 100) : 0,
      progressMessage: `VPS fetching ${fileName}`
    };
    job.history = Array.isArray(job.history) ? job.history : [];
    job.history.push({
      at: now,
      phase: 'pulling',
      status: 'running',
      message: `VPS fetching ${fileName} from the phone`
    });
    db.jobs[id] = job;
    saveDb(db);
    const range = nextLibraryRange(job);
    return res.json({
      ok: true,
      action: range ? 'send' : 'done',
      ...(range || {}),
      job: publicJobView(job)
    });
  });

  app.get(['/v1/jobs/:id/library-pull', '/jobs/:id/library-pull'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });
    if (job.status === 'failed' || job.status === 'cancelled') {
      return res.json({ ok: true, action: 'failed', error: job.error || job.status });
    }
    if ((job.meta && job.meta.artifactReady) || job.status === 'completed' || fs.existsSync(artifactPathFor(id))) {
      return res.json({ ok: true, action: 'done' });
    }
    if (!job.meta || job.meta.libraryServe !== true) {
      return res.json({ ok: true, action: 'wait' });
    }
    const range = nextLibraryRange(job);
    if (!range) {
      const done = completeLibraryPull(db, job, id, code, job.meta.fileName);
      if (done.error) return res.status(done.status || 500).json(done);
      return res.json({ ok: true, action: 'done' });
    }
    return res.json({ ok: true, action: 'send', ...range });
  });

  app.put(['/v1/jobs/:id/library-chunk', '/jobs/:id/library-chunk'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
    }
    const id = String(req.params.id || '').trim();
    const db = loadDb();
    const job = db.jobs[id];
    if (!job) return res.status(404).json({ error: 'job_not_found' });
    if (job.code !== code) return res.status(403).json({ error: 'forbidden' });
    if (job.status === 'completed' && job.meta && job.meta.artifactReady && fs.existsSync(artifactPathFor(id))) {
      return res.json({ ok: true, action: 'done' });
    }
    if (!job.meta || job.meta.libraryServe !== true) {
      return res.status(409).json({ error: 'not_offered', message: 'Phone has not offered a Library IPA' });
    }
    const fileBytes = libraryFileBytes(job);
    const offset = Number(req.get('x-as-file-offset'));
    const length = Number(req.get('content-length') || 0);
    const expected = nextLibraryRange(job);
    if (!expected) {
      const done = completeLibraryPull(db, job, id, code, job.meta.fileName);
      if (done.error) return res.status(done.status || 500).json(done);
      return res.json({ ok: true, action: 'done' });
    }
    if (!Number.isInteger(offset) || offset !== expected.offset) {
      return res.status(409).json({ error: 'unexpected_offset', expectedOffset: expected.offset, expectedLength: expected.length });
    }
    if (!Number.isFinite(length) || length !== expected.length) {
      return res.status(400).json({ error: 'unexpected_length', expectedLength: expected.length });
    }
    const partial = libraryPullPathFor(id);
    if (!fs.existsSync(ARTIFACTS_DIR)) fs.mkdirSync(ARTIFACTS_DIR, { recursive: true });
    const chunks = [];
    let received = 0;
    req.on('data', (chunk) => {
      received += chunk.length;
      if (received > expected.length) {
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (received !== expected.length) {
        return res.status(400).json({ error: 'short_chunk', received, expectedLength: expected.length });
      }
      try {
        const fd = fs.openSync(partial, 'r+');
        try {
          fs.writeSync(fd, Buffer.concat(chunks), 0, received, offset);
        } finally {
          fs.closeSync(fd);
        }
      } catch (err) {
        return res.status(500).json({ error: 'write_failed', message: String(err && err.message || err) });
      }
      const liveDb = loadDb();
      const live = liveDb.jobs[id];
      if (!live) return res.status(404).json({ error: 'job_not_found' });
      const pullOffset = offset + received;
      const pct = fileBytes ? Math.round((pullOffset / fileBytes) * 100) : 0;
      live.updatedAt = new Date().toISOString();
      live.phase = 'pulling';
      live.status = 'running';
      live.meta = {
        ...(live.meta || {}),
        pullOffset,
        uploadPercent: pct,
        progressPercent: 99,
        progressMessage: `VPS fetching ${live.meta.fileName || 'IPA'} · ${pct}%`
      };
      liveDb.jobs[id] = live;
      saveDb(liveDb);
      if (pullOffset >= fileBytes) {
        const done = completeLibraryPull(liveDb, live, id, code, live.meta.fileName);
        if (done.error) return res.status(done.status || 500).json(done);
        return res.json({ ok: true, action: 'done', bytes: done.bytes });
      }
      const range = nextLibraryRange(live);
      return res.json({ ok: true, action: 'send', ...(range || {}) });
    });
    req.on('error', () => {
      if (!res.headersSent) res.status(400).json({ error: 'chunk_aborted' });
    });
  });

  const libraryPullTimer = setInterval(tickLibraryPulls, 2000);
  if (typeof libraryPullTimer.unref === 'function') libraryPullTimer.unref();

  return {
    wakeCode,
    wakePendingJobListeners,
  };
};
