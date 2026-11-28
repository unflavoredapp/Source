'use strict';

const express = require('express');
const fs = require('fs');
const path = require('path');

const PORT = Number(process.env.PORT || 3010);
const DATA_DIR = process.env.UNL_DATA_DIR || path.join(__dirname, 'data');
const DB_PATH = path.join(DATA_DIR, 'licenses.json');
const ADMIN_TOKEN = process.env.UNL_ADMIN_TOKEN || '';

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
  const version = process.env.UNL_APP_VERSION || '0.0.2';
  const ipa = process.env.UNL_IPA_URL || null;
  const payload = {
    version,
    name: process.env.UNL_APP_NAME || `UNlicense ${version}`,
    notes: process.env.UNL_APP_NOTES || 'Latest build from unlicense.cc.',
    html_url: 'https://unlicense.cc/updates',
    url: 'https://unlicense.cc/updates',
    ipa
  };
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
      version: req.get('user-agent') || null
    };
    saveDb(db);
  }
  res.type('application/json').json(payload);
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
