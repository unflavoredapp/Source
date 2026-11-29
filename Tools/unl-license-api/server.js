'use strict';

const express = require('express');
const fs = require('fs');
const path = require('path');

const PORT = Number(process.env.PORT || 3010);
const DATA_DIR = process.env.UNL_DATA_DIR || path.join(__dirname, 'data');
const DB_PATH = path.join(DATA_DIR, 'licenses.json');
const UPDATES_PATH = path.join(DATA_DIR, 'updates.json');
const ADMIN_TOKEN = process.env.UNL_ADMIN_TOKEN || '';

function defaultUpdates() {
  const version = process.env.UNL_APP_VERSION || '0.0.2';
  return {
    version,
    build: process.env.UNL_APP_BUILD || null,
    name: process.env.UNL_APP_NAME || 'UNlicense',
    bundle_id: process.env.UNL_APP_BUNDLE_ID || 'cc.unlicense.app',
    icon: process.env.UNL_APP_ICON_URL || 'https://unlicense.cc/icon.png',
    notes: process.env.UNL_APP_NOTES || 'Latest build from unlicense.cc.',
    changelog: process.env.UNL_APP_CHANGELOG || process.env.UNL_APP_NOTES || 'Latest build from unlicense.cc.',
    html_url: 'https://unlicense.cc/updates',
    url: 'https://unlicense.cc/updates',
    ipa: process.env.UNL_IPA_URL || null,
    size: process.env.UNL_IPA_SIZE ? Number(process.env.UNL_IPA_SIZE) : 0,
    updatedAt: null
  };
}

function loadUpdates() {
  try {
    const raw = fs.readFileSync(UPDATES_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed) && parsed.version) {
      return { ...defaultUpdates(), ...parsed };
    }
  } catch (_) {}
  return defaultUpdates();
}

function saveUpdates(payload) {
  fs.mkdirSync(DATA_DIR, { recursive: true });
  const tmp = UPDATES_PATH + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(payload, null, 2));
  fs.renameSync(tmp, UPDATES_PATH);
}

const ALLOWED = new Set([
  'standard',
  'vip',
  'operator',
  'administration',
  'administrator',
  'admin',
  'licensed'
]);

/** Canonical role stored in the DB (aliases collapse here). */
function canonicalizeRole(role) {
  if (role === 'administration' || role === 'administrator' || role === 'admin') {
    return 'operator';
  }
  return role;
}

function loadDb() {
  try {
    const raw = fs.readFileSync(DB_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) return parsed;
  } catch (_) {}
  return { licenses: {} };
}

function saveDb(db) {
  fs.mkdirSync(DATA_DIR, { recursive: true });
  const tmp = DB_PATH + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(db, null, 2));
  fs.renameSync(tmp, DB_PATH);
}

function normalizeCode(code) {
  return String(code || '').trim().toUpperCase();
}

function isUnL(code) {
  // UnL-XXXXX-XXX-XX
  return /^UNL-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2}$/i.test(code);
}

function authAdmin(req) {
  if (!ADMIN_TOKEN) return false;
  const hdr = req.get('authorization') || '';
  const bearer = hdr.toLowerCase().startsWith('bearer ')
    ? hdr.slice(7).trim()
    : '';
  const x = req.get('x-unl-admin-token') || '';
  return bearer === ADMIN_TOKEN || x === ADMIN_TOKEN;
}

const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '64kb' }));

app.get('/health', (_req, res) => {
  res.json({ ok: true, service: 'unl-license-api' });
});

// App update feed — Settings → Check for Updates hits this via https://unlicense.cc/updates
app.get('/updates', (req, res) => {
  const payload = loadUpdates();
  // Soft-record sighting when the app checks with X-UnL-Code.
  const code = normalizeCode(req.get('x-unl-code') || '');
  if (isUnL(code)) {
    const db = loadDb();
    if (!db.sightings) db.sightings = {};
    const prev = db.sightings[code] || { count: 0 };
    db.sightings[code] = {
      count: (prev.count || 0) + 1,
      lastSeenAt: new Date().toISOString(),
      userAgent: req.get('user-agent') || null,
      version: payload.version || null
    };
    saveDb(db);
  }
  res.type('application/json').json(payload);
});

// Admin: publish / replace the update manifest the app consumes.
// PUT https://unlicense.cc/admin/updates
// Body: { version, build?, name?, bundle_id?, icon?, notes|changelog?, ipa?, size? }
app.put('/admin/updates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const version = String(body.version || '').trim().replace(/^v/i, '');
  if (!version) {
    return res.status(400).json({ error: 'invalid_version', message: 'version is required' });
  }
  const current = loadUpdates();
  const notes = body.changelog != null ? String(body.changelog)
    : body.notes != null ? String(body.notes)
    : current.notes;
  const next = {
    ...current,
    version,
    build: body.build != null ? String(body.build) : current.build,
    name: body.name != null ? String(body.name) : current.name,
    bundle_id: body.bundle_id != null ? String(body.bundle_id)
      : body.bundleId != null ? String(body.bundleId)
      : current.bundle_id,
    icon: body.icon != null ? body.icon
      : body.icon_url != null ? body.icon_url
      : current.icon,
    notes,
    changelog: notes,
    ipa: body.ipa != null ? body.ipa : current.ipa,
    size: body.size != null ? Number(body.size) || 0 : current.size,
    html_url: 'https://unlicense.cc/updates',
    url: 'https://unlicense.cc/updates',
    updatedAt: new Date().toISOString()
  };
  saveUpdates(next);
  res.json({ ok: true, updates: next });
});

app.get('/admin/updates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  res.json(loadUpdates());
});

// App lookup: GET /license/UnL-xxxxx-xxx-xx  (also /UnL-... when mounted at /license)
app.get(['/license/:code', '/:code'], (req, res) => {
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'Expected UnL-xxxxx-xxx-xx' });
  }
  const db = loadDb();
  const row = db.licenses[code];
  if (!row) {
    return res.status(200).json({
      code,
      role: 'standard',
      privilege: 'standard',
      note: null,
      assigned: false
    });
  }
  return res.status(200).json({
    code,
    role: row.role,
    privilege: row.role,
    note: row.note || null,
    assigned: true,
    updatedAt: row.updatedAt || null
  });
});

// Admin: list
app.get('/admin/licenses', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const items = Object.entries(db.licenses).map(([code, row]) => ({ code, ...row }));
  items.sort((a, b) => String(b.updatedAt || '').localeCompare(String(a.updatedAt || '')));
  res.json({ count: items.length, items });
});

// Admin: set / update role
app.put('/admin/licenses/:code', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) {
    return res.status(400).json({ error: 'invalid_code' });
  }
  const rawRole = String(req.body?.role || req.body?.privilege || '').toLowerCase();
  if (!ALLOWED.has(rawRole)) {
    return res.status(400).json({
      error: 'invalid_role',
      allowed: Array.from(ALLOWED)
    });
  }
  const role = canonicalizeRole(rawRole);
  const note = req.body?.note != null
    ? String(req.body.note)
    : (rawRole === 'administration' || rawRole === 'administrator' ? 'Administration' : null);
  const db = loadDb();
  db.licenses[code] = {
    role,
    note,
    updatedAt: new Date().toISOString()
  };
  saveDb(db);
  res.json({ ok: true, code, role, note, privilege: role });
});

// Admin: delete (back to standard)
app.delete('/admin/licenses/:code', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  const db = loadDb();
  const existed = Boolean(db.licenses[code]);
  delete db.licenses[code];
  saveDb(db);
  res.json({ ok: true, code, deleted: existed });
});

// Capture install sightings from update checks (optional telemetry)
app.post('/sightings', (req, res) => {
  const code = normalizeCode(req.body?.code || req.get('x-unl-code') || '');
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  if (!db.sightings) db.sightings = {};
  const prev = db.sightings[code] || { count: 0 };
  db.sightings[code] = {
    count: (prev.count || 0) + 1,
    lastSeenAt: new Date().toISOString(),
    userAgent: req.get('user-agent') || null,
    version: req.body?.version || null
  };
  if (!db.licenses[code]) {
    // keep unknown installs visible via sightings only
  }
  saveDb(db);
  res.json({ ok: true });
});

fs.mkdirSync(DATA_DIR, { recursive: true });
if (!fs.existsSync(DB_PATH)) saveDb({ licenses: {}, sightings: {} });

app.listen(PORT, '127.0.0.1', () => {
  console.log(`unl-license-api listening on 127.0.0.1:${PORT}`);
});
