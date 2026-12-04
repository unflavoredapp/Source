'use strict';

/**
 * UnL license + install census API for unlicense.cc
 *
 * Tracks every sideloaded UnL code, optional Apple ID bindings, privilege/premium,
 * and admin-attached signing certificates for premium installs.
 */

const express = require('express');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const PORT = Number(process.env.PORT || 3010);
const DATA_DIR = process.env.UNL_DATA_DIR || path.join(__dirname, 'data');
const DB_PATH = path.join(DATA_DIR, 'licenses.json');
const UPDATES_PATH = path.join(DATA_DIR, 'updates.json');
const ADMIN_TOKEN = process.env.UNL_ADMIN_TOKEN || '';

function defaultUpdates() {
  const version = process.env.UNL_APP_VERSION || '0.1.0';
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

function canonicalizeRole(role) {
  if (role === 'administration' || role === 'administrator' || role === 'admin') {
    return 'operator';
  }
  return role;
}

function emptyDb() {
  return {
    licenses: {},
    sightings: {},
    installs: {},
    appleIds: {},
    certificates: {}
  };
}

function loadDb() {
  try {
    const raw = fs.readFileSync(DB_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return {
        ...emptyDb(),
        ...parsed,
        licenses: parsed.licenses || {},
        sightings: parsed.sightings || {},
        installs: parsed.installs || {},
        appleIds: parsed.appleIds || {},
        certificates: parsed.certificates || {}
      };
    }
  } catch (_) {}
  return emptyDb();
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
  return /^UNL-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2}$/i.test(code);
}

function normalizeEmail(email) {
  return String(email || '').trim().toLowerCase();
}

function isEmail(email) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);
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

function roleOf(db, code) {
  const row = db.licenses[code];
  return row && row.role ? row.role : 'standard';
}

const DURATION_ALIASES = {
  m: 'minutes',
  min: 'minutes',
  mins: 'minutes',
  minute: 'minutes',
  minutes: 'minutes',
  h: 'hours',
  hr: 'hours',
  hrs: 'hours',
  hour: 'hours',
  hours: 'hours',
  d: 'days',
  day: 'days',
  days: 'days',
  w: 'weeks',
  wk: 'weeks',
  wks: 'weeks',
  week: 'weeks',
  weeks: 'weeks',
  mo: 'months',
  mon: 'months',
  month: 'months',
  months: 'months',
  y: 'years',
  yr: 'years',
  yrs: 'years',
  year: 'years',
  years: 'years'
};

function normalizeUnit(unit) {
  const key = String(unit || '').trim().toLowerCase();
  return DURATION_ALIASES[key] || null;
}

/** Add amount of unit onto a Date (calendar months/years). */
function addDuration(from, amount, unit) {
  const d = new Date(from.getTime());
  const n = Number(amount);
  if (!Number.isFinite(n) || n <= 0) {
    throw new Error('invalid_amount');
  }
  switch (unit) {
    case 'minutes':
      d.setMinutes(d.getMinutes() + n);
      break;
    case 'hours':
      d.setHours(d.getHours() + n);
      break;
    case 'days':
      d.setDate(d.getDate() + n);
      break;
    case 'weeks':
      d.setDate(d.getDate() + n * 7);
      break;
    case 'months':
      d.setMonth(d.getMonth() + n);
      break;
    case 'years':
      d.setFullYear(d.getFullYear() + n);
      break;
    default:
      throw new Error('invalid_unit');
  }
  return d;
}

/**
 * Parse admin premium body into a grant plan.
 * Accepts:
 *   { lifetime: true } | { premium: false }
 *   { amount: 3, unit: "days"|"hours"|"minutes"|"weeks"|"months"|"years" }
 *   { duration: "3 days" } | { expiresAt: ISO }
 *   { stack: true } — extend from current expiry if still active (default true)
 */
function parsePremiumGrant(body = {}) {
  if (body.premium === false || body.revoke === true) {
    return { kind: 'revoke' };
  }
  if (body.lifetime === true || body.forever === true
      || String(body.unit || '').toLowerCase() === 'lifetime'
      || String(body.duration || '').toLowerCase() === 'lifetime') {
    return { kind: 'lifetime', stack: body.stack !== false };
  }
  if (body.expiresAt || body.expires_at) {
    const expires = new Date(body.expiresAt || body.expires_at);
    if (Number.isNaN(expires.getTime())) {
      throw new Error('invalid_expires_at');
    }
    return { kind: 'absolute', expiresAt: expires, stack: false };
  }

  let amount = body.amount != null ? Number(body.amount)
    : body.value != null ? Number(body.value)
    : body.count != null ? Number(body.count)
    : null;
  let unit = normalizeUnit(body.unit || body.units || body.period);

  if ((amount == null || !unit) && body.duration) {
    const match = String(body.duration).trim().match(/^(\d+(?:\.\d+)?)\s*([a-zA-Z]+)$/);
    if (match) {
      amount = Number(match[1]);
      unit = normalizeUnit(match[2]);
    }
  }

  // Convenience: { days: 7 } / { hours: 12 } / …
  if ((amount == null || !unit)) {
    for (const key of Object.keys(DURATION_ALIASES)) {
      if (body[key] != null && Number.isFinite(Number(body[key]))) {
        amount = Number(body[key]);
        unit = DURATION_ALIASES[key];
        break;
      }
    }
  }

  if (amount == null || !unit) {
    // Bare { premium: true } → lifetime
    if (body.premium === true) {
      return { kind: 'lifetime', stack: body.stack !== false };
    }
    throw new Error('missing_duration');
  }

  return {
    kind: 'duration',
    amount,
    unit,
    stack: body.stack !== false
  };
}

function applyPremiumGrant(row, grant, now = new Date()) {
  const next = { ...row };
  if (grant.kind === 'revoke') {
    next.premium = false;
    next.premiumLifetime = false;
    next.premiumExpiresAt = null;
    next.premiumDuration = null;
    next.premiumGrantedAt = now.toISOString();
    return next;
  }
  if (grant.kind === 'lifetime') {
    next.premium = true;
    next.premiumLifetime = true;
    next.premiumExpiresAt = null;
    next.premiumDuration = { lifetime: true };
    next.premiumGrantedAt = now.toISOString();
    return next;
  }
  if (grant.kind === 'absolute') {
    next.premium = true;
    next.premiumLifetime = false;
    next.premiumExpiresAt = grant.expiresAt.toISOString();
    next.premiumDuration = { expiresAt: next.premiumExpiresAt };
    next.premiumGrantedAt = now.toISOString();
    return next;
  }

  // duration — stack onto remaining time when still active
  let base = now;
  if (grant.stack && next.premiumLifetime) {
    // Already lifetime; keep lifetime
    return next;
  }
  if (grant.stack && next.premiumExpiresAt) {
    const current = new Date(next.premiumExpiresAt);
    if (!Number.isNaN(current.getTime()) && current.getTime() > now.getTime()) {
      base = current;
    }
  }
  const expires = addDuration(base, grant.amount, grant.unit);
  next.premium = true;
  next.premiumLifetime = false;
  next.premiumExpiresAt = expires.toISOString();
  next.premiumDuration = { amount: grant.amount, unit: grant.unit, stacked: grant.stack === true };
  next.premiumGrantedAt = now.toISOString();
  return next;
}

/** Active premium for a code (timed flag, lifetime, or privileged role). */
function premiumInfo(db, code, now = new Date()) {
  const row = db.licenses[code] || {};
  const role = roleOf(db, code);
  const rolePremium = role === 'vip' || role === 'licensed' || role === 'operator';

  let timedActive = false;
  let expiresAt = row.premiumExpiresAt || null;
  const lifetime = row.premiumLifetime === true
    || (row.premium === true && !row.premiumExpiresAt && row.premiumLifetime !== false);

  if (lifetime && row.premium !== false) {
    timedActive = true;
    expiresAt = null;
  } else if (row.premium === true && expiresAt) {
    const exp = new Date(expiresAt);
    timedActive = !Number.isNaN(exp.getTime()) && exp.getTime() > now.getTime();
    if (!timedActive) expiresAt = expiresAt; // keep for display of last expiry
  } else if (row.premium === true && !expiresAt) {
    // Legacy boolean premium with no expiry → treat as lifetime
    timedActive = true;
  }

  const premium = timedActive || rolePremium;
  let remainingSeconds = null;
  if (timedActive && expiresAt) {
    remainingSeconds = Math.max(0, Math.floor((new Date(expiresAt).getTime() - now.getTime()) / 1000));
  }

  return {
    premium,
    premiumLifetime: Boolean(lifetime && row.premium !== false),
    premiumExpiresAtRaw: expiresAt,
    premiumActiveTimed: timedActive,
    premiumFromRole: rolePremium,
    premiumDuration: row.premiumDuration || null,
    premiumGrantedAt: row.premiumGrantedAt || null,
    remainingSeconds: (lifetime && row.premium !== false) ? null : remainingSeconds
  };
}

function premiumOf(db, code) {
  return premiumInfo(db, code).premium;
}

function premiumPayload(db, code) {
  const info = premiumInfo(db, code);
  return {
    premium: info.premium,
    premiumLifetime: info.premiumLifetime,
    premiumExpiresAt: (info.premiumActiveTimed && !info.premiumLifetime)
      ? info.premiumExpiresAtRaw
      : null,
    premiumDuration: info.premiumDuration,
    premiumGrantedAt: info.premiumGrantedAt,
    remainingSeconds: info.remainingSeconds,
    premiumFromRole: info.premiumFromRole
  };
}

function resolveCodeFromBody(db, body = {}) {
  const direct = normalizeCode(body.code || body.unl || body.license || '');
  if (isUnL(direct)) return direct;
  const email = normalizeEmail(body.email || body.appleId || body.appleID || '');
  if (email && db.appleIds && db.appleIds[email] && db.appleIds[email].code) {
    return normalizeCode(db.appleIds[email].code);
  }
  return null;
}

function grantPremiumToCode(db, code, body) {
  const grant = parsePremiumGrant(body);
  const prev = db.licenses[code] || { role: 'standard', note: null };
  const next = applyPremiumGrant(prev, grant);
  next.role = prev.role || 'standard';
  if (body.note != null) next.note = String(body.note);
  next.updatedAt = new Date().toISOString();
  db.licenses[code] = next;
  return next;
}

function recordSighting(db, code, meta) {
  if (!db.sightings) db.sightings = {};
  const prev = db.sightings[code] || { count: 0 };
  db.sightings[code] = {
    count: (prev.count || 0) + 1,
    lastSeenAt: new Date().toISOString(),
    userAgent: meta.userAgent || prev.userAgent || null,
    version: meta.version || prev.version || null
  };
}

function upsertInstall(db, code, body, req) {
  if (!db.installs) db.installs = {};
  const prev = db.installs[code] || {};
  const now = new Date().toISOString();
  db.installs[code] = {
    code,
    firstSeenAt: prev.firstSeenAt || now,
    lastSeenAt: now,
    heartbeatCount: (prev.heartbeatCount || 0) + 1,
    vendorID: body.vendorID || prev.vendorID || null,
    deviceModel: body.deviceModel || prev.deviceModel || null,
    systemVersion: body.systemVersion || prev.systemVersion || null,
    locale: body.locale || prev.locale || null,
    timezone: body.timezone || prev.timezone || null,
    bundleID: body.bundleID || prev.bundleID || null,
    version: body.version || prev.version || null,
    build: body.build || prev.build || null,
    userAgent: req.get('user-agent') || prev.userAgent || null
  };
  recordSighting(db, code, {
    userAgent: req.get('user-agent'),
    version: body.version || null
  });
}

function installSummary(db, code) {
  const install = db.installs[code] || null;
  const sighting = db.sightings[code] || null;
  const license = db.licenses[code] || null;
  const apple = Object.entries(db.appleIds || {})
    .filter(([, row]) => row && row.code === code)
    .map(([email, row]) => ({
      email,
      boundAt: row.boundAt || null,
      lastSeenAt: row.lastSeenAt || null
    }));
  const certs = (db.certificates[code] || []).map((c) => ({
    id: c.id,
    displayName: c.displayName,
    attachedAt: c.attachedAt,
    locked: c.locked !== false
  }));
  return {
    code,
    role: roleOf(db, code),
    note: (license && license.note) || null,
    ...premiumPayload(db, code),
    install,
    sighting,
    appleIds: apple,
    certificates: certs
  };
}

const app = express();
app.disable('x-powered-by');
// Admin cert attach can include base64 p12 + mobileprovision.
app.use(express.json({ limit: '12mb' }));

app.get('/health', (_req, res) => {
  const db = loadDb();
  res.json({
    ok: true,
    service: 'unl-license-api',
    installs: Object.keys(db.installs || {}).length,
    licenses: Object.keys(db.licenses || {}).length,
    appleIds: Object.keys(db.appleIds || {}).length
  });
});

// App update feed — Settings → Check for Updates
app.get('/updates', (req, res) => {
  const payload = loadUpdates();
  const code = normalizeCode(req.get('x-unl-code') || '');
  if (isUnL(code)) {
    const db = loadDb();
    recordSighting(db, code, {
      userAgent: req.get('user-agent'),
      version: payload.version || null
    });
    if (!db.installs[code]) {
      db.installs[code] = {
        code,
        firstSeenAt: new Date().toISOString(),
        lastSeenAt: new Date().toISOString(),
        heartbeatCount: 0,
        version: payload.version || null,
        userAgent: req.get('user-agent') || null
      };
    } else {
      db.installs[code].lastSeenAt = new Date().toISOString();
    }
    saveDb(db);
  }
  res.type('application/json').json(payload);
});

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

function installResponse(db, code, { registered = false, firstRegistration = false } = {}) {
  return {
    ok: true,
    code,
    registered: registered || Boolean(db.installs[code] && db.installs[code].registeredAt),
    firstRegistration,
    role: roleOf(db, code),
    privilege: roleOf(db, code),
    note: (db.licenses[code] && db.licenses[code].note) || null,
    uniqueInstalls: Object.keys(db.installs || {}).length,
    ...premiumPayload(db, code)
  };
}

// First launch after mint — register UnL code as a new install (idempotent).
// POST /v1/register  { code, vendorID, deviceModel, … }
app.post(['/v1/register', '/register'], (req, res) => {
  const body = req.body || {};
  const code = normalizeCode(body.code || req.get('x-unl-code') || '');
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const existed = Boolean(db.installs[code] && db.installs[code].registeredAt);
  upsertInstall(db, code, body, req);
  if (!db.installs[code].registeredAt) {
    db.installs[code].registeredAt = db.installs[code].firstSeenAt || new Date().toISOString();
  }
  if (body.mintedAt) db.installs[code].mintedAt = String(body.mintedAt);
  db.installs[code].status = 'registered';
  saveDb(db);
  res.json(installResponse(db, code, {
    registered: true,
    firstRegistration: !existed
  }));
});

// Heartbeat from every sideloaded install (census + device meta).
// POST /v1/heartbeat  { code, vendorID, deviceModel, systemVersion, locale, timezone, bundleID, version, build }
app.post(['/v1/heartbeat', '/heartbeat'], (req, res) => {
  const body = req.body || {};
  const code = normalizeCode(body.code || req.get('x-unl-code') || '');
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const existed = Boolean(db.installs[code] && db.installs[code].registeredAt);
  upsertInstall(db, code, body, req);
  // Heartbeat also registers if the first /v1/register never landed (offline launch).
  if (!db.installs[code].registeredAt) {
    db.installs[code].registeredAt = db.installs[code].firstSeenAt || new Date().toISOString();
    db.installs[code].status = 'registered';
  }
  if (body.mintedAt) db.installs[code].mintedAt = String(body.mintedAt);
  saveDb(db);
  res.json(installResponse(db, code, {
    registered: true,
    firstRegistration: !existed
  }));
});

// Bind Apple ID email to this UnL install (no password — admin tracking only).
// POST /v1/appleid  { code, email }
app.post(['/v1/appleid', '/appleid'], (req, res) => {
  const body = req.body || {};
  const code = normalizeCode(body.code || req.get('x-unl-code') || '');
  const email = normalizeEmail(body.email);
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  if (!isEmail(email)) return res.status(400).json({ error: 'invalid_email' });

  const db = loadDb();
  if (!db.appleIds) db.appleIds = {};
  const prev = db.appleIds[email] || {};
  const now = new Date().toISOString();
  db.appleIds[email] = {
    email,
    code,
    boundAt: prev.boundAt && prev.code === code ? prev.boundAt : now,
    lastSeenAt: now,
    previousCodes: Array.from(new Set([...(prev.previousCodes || []), prev.code].filter(Boolean)))
      .filter((c) => c !== code)
  };
  // Keep install row warm when Apple ID attaches; ensure registered if login beat register.
  if (!db.installs[code]) {
    upsertInstall(db, code, { version: body.version || null }, req);
  }
  if (!db.installs[code].registeredAt) {
    db.installs[code].registeredAt = db.installs[code].firstSeenAt || now;
    db.installs[code].status = 'registered';
  }
  db.installs[code].lastSeenAt = now;
  db.installs[code].lastAppleID = email;
  db.installs[code].status = 'linked';
  saveDb(db);
  res.json({
    ok: true,
    email,
    code,
    linked: true,
    role: roleOf(db, code),
    ...premiumPayload(db, code)
  });
});

// Premium / privileged installs pull admin-attached certificates.
// GET /v1/certificates  header X-UnL-Code
app.get(['/v1/certificates', '/certificates'], (req, res) => {
  const code = normalizeCode(req.get('x-unl-code') || req.query.code || '');
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  if (!premiumOf(db, code)) {
    return res.status(403).json({
      error: 'premium_required',
      message: 'Certificates sync requires vip, licensed, operator, or an active premium grant',
      role: roleOf(db, code),
      ...premiumPayload(db, code)
    });
  }
  const list = (db.certificates[code] || []).map((c) => ({
    id: c.id,
    displayName: c.displayName,
    p12Base64: c.p12Base64,
    profileBase64: c.profileBase64 || null,
    password: c.password || '',
    locked: c.locked !== false,
    attachedAt: c.attachedAt || null
  }));
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    count: list.length,
    certificates: list,
    ...premiumPayload(db, code)
  });
});

// Web admin panel — must be registered before the bare `/:code` license catch-all.
const PANEL_DIR = path.join(__dirname, 'public', 'panel');
app.use('/panel', express.static(PANEL_DIR, { index: 'index.html' }));
app.get(['/panel', '/panel/'], (_req, res) => {
  res.sendFile(path.join(PANEL_DIR, 'index.html'));
});

// App lookup: GET /license/UnL-xxxxx-xxx-xx (and short /UnL-… URLs).
app.get('/license/:code', (req, res) => {
  return sendLicenseLookup(res, req.params.code);
});
app.get('/:code', (req, res, next) => {
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) return next();
  return sendLicenseLookup(res, code);
});

function sendLicenseLookup(res, rawCode) {
  const code = normalizeCode(rawCode);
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
      assigned: false,
      ...premiumPayload(db, code)
    });
  }
  return res.status(200).json({
    code,
    role: row.role,
    privilege: row.role,
    note: row.note || null,
    assigned: true,
    updatedAt: row.updatedAt || null,
    ...premiumPayload(db, code)
  });
}

// Admin census — unique installs + Apple IDs + roles.
app.get('/admin/users', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const codes = new Set([
    ...Object.keys(db.installs || {}),
    ...Object.keys(db.licenses || {}),
    ...Object.keys(db.sightings || {}),
    ...Object.values(db.appleIds || {}).map((r) => r && r.code).filter(Boolean)
  ]);
  const items = Array.from(codes).map((code) => installSummary(db, code));
  items.sort((a, b) =>
    String((b.install && b.install.lastSeenAt) || '').localeCompare(
      String((a.install && a.install.lastSeenAt) || '')
    )
  );
  res.json({
    uniqueInstalls: Object.keys(db.installs || {}).length,
    licensedCodes: Object.keys(db.licenses || {}).length,
    appleIdBindings: Object.keys(db.appleIds || {}).length,
    count: items.length,
    items
  });
});

app.get('/admin/users/:code', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  res.json(installSummary(loadDb(), code));
});

app.get('/admin/licenses', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const items = Object.entries(db.licenses).map(([code, row]) => ({
    code,
    ...row,
    ...premiumPayload(db, code),
    appleIds: Object.entries(db.appleIds || {})
      .filter(([, r]) => r && r.code === code)
      .map(([email]) => email),
    install: db.installs[code] || null,
    sighting: db.sightings[code] || null
  }));
  items.sort((a, b) => String(b.updatedAt || '').localeCompare(String(a.updatedAt || '')));
  res.json({ count: items.length, items });
});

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
  const prev = db.licenses[code] || {};
  let next = {
    ...prev,
    role,
    note,
    updatedAt: new Date().toISOString()
  };
  // Optional timed / lifetime premium in the same call.
  const wantsPremiumGrant = req.body?.premium != null
    || req.body?.lifetime != null
    || req.body?.amount != null
    || req.body?.unit != null
    || req.body?.duration != null
    || req.body?.expiresAt != null
    || req.body?.days != null
    || req.body?.hours != null
    || req.body?.minutes != null
    || req.body?.weeks != null
    || req.body?.months != null
    || req.body?.years != null;
  if (wantsPremiumGrant) {
    try {
      next = applyPremiumGrant(next, parsePremiumGrant(req.body));
      next.role = role;
      next.note = note;
      next.updatedAt = new Date().toISOString();
    } catch (err) {
      return res.status(400).json({
        error: err.message || 'invalid_premium',
        units: ['minutes', 'hours', 'days', 'weeks', 'months', 'years', 'lifetime']
      });
    }
  } else if (prev.premium != null) {
    next.premium = prev.premium;
  }
  db.licenses[code] = next;
  saveDb(db);
  res.json({
    ok: true,
    code,
    role,
    note,
    privilege: role,
    ...premiumPayload(db, code)
  });
});

// Grant / extend / revoke timed premium for a UnL code (admin → others or self).
// PUT /admin/licenses/:code/premium
// Body examples:
//   { "amount": 3, "unit": "days" }
//   { "weeks": 2 }
//   { "duration": "6 hours" }
//   { "lifetime": true }
//   { "premium": false }  // revoke timed premium
app.put('/admin/licenses/:code/premium', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  try {
    grantPremiumToCode(db, code, req.body || {});
  } catch (err) {
    return res.status(400).json({
      error: err.message || 'invalid_premium',
      units: ['minutes', 'hours', 'days', 'weeks', 'months', 'years', 'lifetime']
    });
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    ...premiumPayload(db, code)
  });
});

// Same grant by UnL code **or** bound Apple ID email (admin → anyone including self).
// PUT /admin/premium  { code|email, amount, unit } | { lifetime: true } | { premium: false }
app.put('/admin/premium', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const code = resolveCodeFromBody(db, req.body || {});
  if (!code || !isUnL(code)) {
    return res.status(400).json({
      error: 'invalid_target',
      message: 'Provide a UnL code or a previously bound Apple ID email'
    });
  }
  try {
    grantPremiumToCode(db, code, req.body || {});
  } catch (err) {
    return res.status(400).json({
      error: err.message || 'invalid_premium',
      units: ['minutes', 'hours', 'days', 'weeks', 'months', 'years', 'lifetime']
    });
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    ...premiumPayload(db, code)
  });
});

app.delete('/admin/licenses/:code', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  const db = loadDb();
  const existed = Boolean(db.licenses[code]);
  delete db.licenses[code];
  saveDb(db);
  res.json({ ok: true, code, deleted: existed });
});

// Attach a signing certificate to a UnL install (premium users pull via /v1/certificates).
// PUT /admin/licenses/:code/certificates
// Body: { displayName, p12Base64, profileBase64?, password, locked? }
app.put('/admin/licenses/:code/certificates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const body = req.body || {};
  const p12Base64 = String(body.p12Base64 || body.p12 || '').trim();
  if (!p12Base64) return res.status(400).json({ error: 'missing_p12' });
  const password = body.password != null ? String(body.password) : '';
  const displayName = String(body.displayName || body.name || 'Attached Certificate').trim();
  const profileBase64 = body.profileBase64 != null
    ? String(body.profileBase64)
    : body.profile != null ? String(body.profile) : null;
  const locked = body.locked !== false;
  const id = String(body.id || crypto.randomUUID());

  const db = loadDb();
  if (!db.certificates[code]) db.certificates[code] = [];
  // Replace same id if re-uploaded; otherwise append.
  const next = {
    id,
    displayName,
    p12Base64,
    profileBase64,
    password,
    locked,
    attachedAt: new Date().toISOString()
  };
  const idx = db.certificates[code].findIndex((c) => c.id === id);
  if (idx >= 0) db.certificates[code][idx] = next;
  else db.certificates[code].push(next);

  // Ensure premium so the client can download (lifetime unless a duration is provided).
  const prev = db.licenses[code] || { role: 'licensed', note: 'premium certificate attach' };
  try {
    const grantBody = (body.amount != null || body.unit != null || body.duration != null
      || body.days != null || body.hours != null || body.weeks != null
      || body.months != null || body.years != null || body.minutes != null)
      ? body
      : { lifetime: true };
    db.licenses[code] = {
      ...applyPremiumGrant(prev, parsePremiumGrant(grantBody)),
      role: prev.role || 'licensed',
      note: prev.note || 'premium certificate attach',
      updatedAt: new Date().toISOString()
    };
  } catch (_) {
    db.licenses[code] = applyPremiumGrant(prev, { kind: 'lifetime' });
    db.licenses[code].role = prev.role || 'licensed';
    db.licenses[code].updatedAt = new Date().toISOString();
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    certificate: { id, displayName, locked, attachedAt: next.attachedAt },
    count: db.certificates[code].length,
    ...premiumPayload(db, code)
  });
});

app.get('/admin/licenses/:code/certificates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const list = (db.certificates[code] || []).map((c) => ({
    id: c.id,
    displayName: c.displayName,
    locked: c.locked !== false,
    attachedAt: c.attachedAt,
    hasProfile: Boolean(c.profileBase64),
    p12Bytes: Buffer.from(c.p12Base64 || '', 'base64').length
  }));
  res.json({ code, count: list.length, certificates: list });
});

app.delete('/admin/licenses/:code/certificates/:id', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  const id = String(req.params.id || '');
  const db = loadDb();
  const before = (db.certificates[code] || []).length;
  db.certificates[code] = (db.certificates[code] || []).filter((c) => c.id !== id);
  saveDb(db);
  res.json({ ok: true, code, id, deleted: before !== db.certificates[code].length });
});

app.post('/sightings', (req, res) => {
  const code = normalizeCode(req.body?.code || req.get('x-unl-code') || '');
  if (!isUnL(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  recordSighting(db, code, {
    userAgent: req.get('user-agent'),
    version: req.body?.version || null
  });
  saveDb(db);
  res.json({ ok: true });
});

fs.mkdirSync(DATA_DIR, { recursive: true });
if (!fs.existsSync(DB_PATH)) saveDb(emptyDb());

app.listen(PORT, '127.0.0.1', () => {
  console.log(`unl-license-api listening on 127.0.0.1:${PORT}`);
});
