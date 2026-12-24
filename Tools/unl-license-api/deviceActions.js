'use strict';

/**
 * Admin → device action queue.
 *
 * Types:
 *   force_update — phone runs UpdateChecker + presents update sheet
 *   popup        — targeted in-app popup (also appended to /popups feed)
 *   retry_job    — re-queue last failed (or named) decrypt job for the phone worker
 *   ping         — phone sends an immediate worker heartbeat
 *   wake         — phone re-arms the worker and claims waiting jobs
 *   cancel_job   — cancel the active or named decrypt job for this phone
 */

function ensureActions(db) {
  if (!db.deviceActions || typeof db.deviceActions !== 'object' || Array.isArray(db.deviceActions)) {
    db.deviceActions = {};
  }
  return db.deviceActions;
}

function newActionId(crypto) {
  return `act_${crypto.randomBytes(8).toString('hex')}`;
}

function pendingForCode(db, code, { includeAcked = false } = {}) {
  const key = String(code || '').toUpperCase();
  const list = Array.isArray(ensureActions(db)[key]) ? ensureActions(db)[key] : [];
  return list
    .filter((a) => a && (includeAcked || !a.ackedAt))
    .sort((a, b) => String(a.createdAt || '').localeCompare(String(b.createdAt || '')))
    .slice(0, 20);
}

function publicAction(row) {
  if (!row || typeof row !== 'object') return null;
  return {
    id: row.id,
    type: row.type,
    title: row.title || null,
    body: row.body || null,
    url: row.url || null,
    jobId: row.jobId || null,
    createdAt: row.createdAt || null,
    ackedAt: row.ackedAt || null,
  };
}

function enqueue(db, {
  crypto,
  code,
  type,
  title,
  body,
  url,
  jobId,
  meta,
}) {
  const key = String(code || '').toUpperCase();
  const t = String(type || '').trim().toLowerCase();
  if (!['force_update', 'popup', 'retry_job', 'ping', 'wake', 'cancel_job'].includes(t)) {
    const err = new Error('invalid_action_type');
    err.code = 'invalid_action_type';
    throw err;
  }
  const bucket = ensureActions(db);
  if (!Array.isArray(bucket[key])) bucket[key] = [];
  const action = {
    id: newActionId(crypto),
    type: t,
    title: title != null ? String(title) : null,
    body: body != null ? String(body) : null,
    url: url != null ? String(url) : null,
    jobId: jobId != null ? String(jobId) : null,
    meta: meta && typeof meta === 'object' ? meta : {},
    createdAt: new Date().toISOString(),
    ackedAt: null,
  };
  bucket[key].unshift(action);
  // Cap history per code.
  if (bucket[key].length > 40) bucket[key] = bucket[key].slice(0, 40);
  return action;
}

function ack(db, code, actionId) {
  const key = String(code || '').toUpperCase();
  const list = Array.isArray(ensureActions(db)[key]) ? ensureActions(db)[key] : [];
  const row = list.find((a) => a && a.id === actionId);
  if (!row) return null;
  row.ackedAt = new Date().toISOString();
  return row;
}

/**
 * Reset a failed decrypt job (or the latest failed one) back to pending.
 */
function cancelJob(db, code, jobId) {
  const key = String(code || '').toUpperCase();
  const jobs = db.jobs && typeof db.jobs === 'object' ? db.jobs : {};
  const open = new Set(['pending', 'claimed', 'running']);
  let job = null;
  if (jobId && jobs[jobId]) {
    job = jobs[jobId];
  } else {
    const live = Object.values(jobs)
      .filter((j) => j
        && j.code === key
        && j.type === 'decrypt'
        && open.has(String(j.status || '').toLowerCase()))
      .sort((a, b) => String(b.updatedAt || b.createdAt || '').localeCompare(String(a.updatedAt || a.createdAt || '')));
    job = live[0] || null;
  }
  if (!job || job.code !== key) {
    const err = new Error('no_open_job');
    err.code = 'no_open_job';
    throw err;
  }
  const status = String(job.status || '').toLowerCase();
  if (!open.has(status)) {
    const err = new Error('job_not_open');
    err.code = 'job_not_open';
    throw err;
  }
  const now = new Date().toISOString();
  job.status = 'cancelled';
  job.phase = 'cancelled';
  job.error = 'Cancelled by admin';
  job.updatedAt = now;
  job.meta = { ...(job.meta || {}), cancelledAt: now, cancelSource: 'admin_action' };
  return job;
}

function retryFailedJob(db, code, jobId) {
  const key = String(code || '').toUpperCase();
  const jobs = db.jobs && typeof db.jobs === 'object' ? db.jobs : {};
  let job = null;
  if (jobId && jobs[jobId]) {
    job = jobs[jobId];
  } else {
    const failed = Object.values(jobs)
      .filter((j) => j
        && j.code === key
        && j.type === 'decrypt'
        && String(j.status || '').toLowerCase() === 'failed')
      .sort((a, b) => String(b.updatedAt || b.createdAt || '').localeCompare(String(a.updatedAt || a.createdAt || '')));
    job = failed[0] || null;
  }
  if (!job || job.code !== key) {
    const err = new Error('no_failed_job');
    err.code = 'no_failed_job';
    throw err;
  }
  job.status = 'pending';
  job.phase = 'queued';
  job.error = null;
  job.claimedBy = null;
  job.claimedAt = null;
  job.updatedAt = new Date().toISOString();
  job.meta = { ...(job.meta || {}), retriedAt: job.updatedAt, retrySource: 'admin_action' };
  return job;
}

function mountRoutes(app, deps) {
  const {
    crypto,
    loadDb,
    saveDb,
    normalizeCode,
    isLicenseCode,
    licenseCodeFrom,
    authAdmin,
    appendEvent,
    clientIP,
    wakeCode,
    loadPopups,
    savePopups,
    asStringList,
  } = deps;

  app.get(['/v1/actions', '/actions'], (req, res) => {
    const code = licenseCodeFrom(req, req.query || {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code' });
    }
    const db = loadDb();
    const items = pendingForCode(db, code).map(publicAction).filter(Boolean);
    res.json({ ok: true, count: items.length, items });
  });

  app.post(['/v1/actions/:id/ack', '/actions/:id/ack'], (req, res) => {
    const code = licenseCodeFrom(req, req.body || {});
    const id = String(req.params.id || '').trim();
    if (!isLicenseCode(code) || !id) {
      return res.status(400).json({ error: 'invalid_request' });
    }
    const db = loadDb();
    const row = ack(db, code, id);
    if (!row) return res.status(404).json({ error: 'not_found' });
    appendEvent(db, code, {
      kind: 'device_action_ack',
      message: `Acked action ${row.type}`,
      ip: clientIP(req),
      meta: { actionId: id, type: row.type },
    });
    saveDb(db);
    res.json({ ok: true, action: publicAction(row) });
  });

  app.post(['/admin/actions', '/admin/device-actions'], (req, res) => {
    if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
    const body = req.body || {};
    const code = normalizeCode(body.code || body.asCode || body.il);
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code' });
    }
    const type = String(body.type || body.action || '').trim().toLowerCase();
    const db = loadDb();
    let retriedJob = null;
    let cancelledJob = null;

    try {
      if (type === 'retry_job') {
        retriedJob = retryFailedJob(db, code, body.jobId || body.job);
      }
      if (type === 'cancel_job') {
        cancelledJob = cancelJob(db, code, body.jobId || body.job);
      }

      if (type === 'popup') {
        const title = String(body.title || 'FairDump').trim() || 'FairDump';
        const text = String(body.body || body.text || body.message || '').trim();
        if (!text) {
          return res.status(400).json({ error: 'invalid_popup', message: 'body required for popup' });
        }
        const feed = typeof loadPopups === 'function' ? loadPopups() : { popups: [] };
        const popups = Array.isArray(feed.popups) ? feed.popups.slice() : [];
        const popupId = String(body.popupId || body.id || `admin-${Date.now()}`).trim();
        const nextPopup = {
          id: popupId,
          title,
          heading: String(body.heading || title),
          body: text,
          style: body.style || 'alert',
          priority: body.priority != null ? Number(body.priority) : 90,
          audience: 'targeted',
          codes: [code],
        };
        if (body.url) nextPopup.url = String(body.url);
        const idx = popups.findIndex((p) => p && p.id === popupId);
        if (idx >= 0) popups[idx] = { ...popups[idx], ...nextPopup };
        else popups.unshift(nextPopup);
        if (typeof savePopups === 'function') {
          savePopups({ updatedAt: new Date().toISOString(), popups });
        }
      }

      const action = enqueue(db, {
        crypto,
        code,
        type,
        title: body.title,
        body: body.body || body.text || body.message,
        url: body.url,
        jobId: retriedJob
          ? retriedJob.id
          : (cancelledJob ? cancelledJob.id : (body.jobId || null)),
        meta: body.meta,
      });

      appendEvent(db, code, {
        kind: 'device_action',
        message: `Admin queued ${type}${retriedJob ? ` · job ${retriedJob.id}` : ''}${cancelledJob ? ` · cancelled ${cancelledJob.id}` : ''}`,
        ip: clientIP(req),
        meta: {
          actionId: action.id,
          type,
          jobId: action.jobId,
        },
      });
      saveDb(db);

      if (typeof wakeCode === 'function') {
        wakeCode(code, {
          reason: 'device_action',
          action: publicAction(action),
          actions: pendingForCode(db, code).map(publicAction).filter(Boolean),
        });
      }

      res.json({
        ok: true,
        action: publicAction(action),
        job: retriedJob
          ? { id: retriedJob.id, status: retriedJob.status, phase: retriedJob.phase }
          : (cancelledJob
            ? { id: cancelledJob.id, status: cancelledJob.status, phase: cancelledJob.phase }
            : null),
      });
    } catch (err) {
      const codeName = err && err.code ? String(err.code) : 'action_failed';
      const status = ['no_failed_job', 'no_open_job', 'job_not_open', 'invalid_action_type'].includes(codeName) ? 400 : 500;
      return res.status(status).json({
        error: codeName,
        message: String(err && err.message || err),
      });
    }
  });

  app.get(['/admin/actions', '/admin/device-actions'], (req, res) => {
    if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
    const code = normalizeCode(req.query.code || '');
    const db = loadDb();
    if (code) {
      if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
      return res.json({
        ok: true,
        code,
        items: pendingForCode(db, code, { includeAcked: true }).map(publicAction).filter(Boolean),
      });
    }
    const all = ensureActions(db);
    const items = Object.entries(all).flatMap(([c, list]) =>
      (Array.isArray(list) ? list : []).slice(0, 5).map((row) => ({
        code: c,
        ...publicAction(row),
      }))
    );
    res.json({ ok: true, count: items.length, items: items.slice(0, 100) });
  });
}

module.exports = {
  mountRoutes,
  pendingForCode,
  publicAction,
  enqueue,
  ack,
  retryFailedJob,
  cancelJob,
  ensureActions,
};
