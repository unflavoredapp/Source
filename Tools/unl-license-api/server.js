'use strict';

/**
 * AS License + install census API (AirShare / airshare.lol)
 *
 * Tracks every sideloaded AS License code (legacy UnL-… still accepted),
 * optional Apple ID bindings, privilege/premium, and admin-attached signing
 * certificates for premium installs.
 */

const express = require('express');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { execFileSync } = require('child_process');

const PORT = Number(process.env.PORT || 3010);
const DATA_DIR = process.env.UNL_DATA_DIR || path.join(__dirname, 'data');
const DB_PATH = path.join(DATA_DIR, 'licenses.json');
const UPDATES_PATH = path.join(DATA_DIR, 'updates.json');
const ARTIFACTS_DIR = path.join(DATA_DIR, 'artifacts');
const storeCatalog = require('./storeCatalog');
const MAX_ARTIFACT_BYTES = Math.max(
  50 * 1024 * 1024,
  Number(process.env.UNL_MAX_ARTIFACT_BYTES || 1800 * 1024 * 1024) || (1800 * 1024 * 1024)
);
const AIRGUIDE_PATH = path.join(__dirname, 'public', 'airguide.json');
const AIRGUIDE_DATA_PATH = path.join(DATA_DIR, 'airguide.json');
const POPUPS_PATH = path.join(__dirname, 'public', 'popups.json');
const POPUPS_DATA_PATH = path.join(DATA_DIR, 'popups.json');
/** Strip wrapping quotes / whitespace — PM2 env_file and naive `cut` often keep `"…"`. */
function cleanSecret(value) {
  let s = String(value || '').trim();
  if (
    (s.startsWith('"') && s.endsWith('"') && s.length >= 2) ||
    (s.startsWith("'") && s.endsWith("'") && s.length >= 2)
  ) {
    s = s.slice(1, -1).trim();
  }
  return s;
}

const ADMIN_TOKEN = cleanSecret(process.env.UNL_ADMIN_TOKEN);
/** Comma/space-separated AS codes promoted to Administration on boot. */
const BOOTSTRAP_OPERATORS = String(process.env.UNL_BOOTSTRAP_OPERATORS || '')
  .split(/[,\s]+/)
  .map((s) => String(s || '').trim())
  .filter(Boolean);
/** Owner installs that should always hold Administration after deploy. */
const SEEDED_OPERATORS = ['AS-A914F-5A4-51'];

function defaultUpdates() {
  const version = process.env.UNL_APP_VERSION || '0.1.0';
  return {
    version,
    build: process.env.UNL_APP_BUILD || null,
    name: process.env.UNL_APP_NAME || 'AirShare',
    bundle_id: process.env.UNL_APP_BUNDLE_ID || 'lol.airshare.app',
    icon: process.env.UNL_APP_ICON_URL || 'https://airshare.lol/icon.png',
    notes: process.env.UNL_APP_NOTES || 'Latest AirShare build.',
    changelog: process.env.UNL_APP_CHANGELOG || process.env.UNL_APP_NOTES || 'Latest AirShare build.',
    html_url: 'https://airshare.lol/updates',
    url: 'https://airshare.lol/updates',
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
  const r = String(role || '').toLowerCase();
  // Internal role key: admin (no `operator` role in API responses).
  if (
    r === 'administration'
    || r === 'administrator'
    || r === 'admin'
    || r === 'operator'
    || r === 'ops'
  ) {
    return 'admin';
  }
  return r;
}

function emptyDb() {
  return {
    licenses: {},
    sightings: {},
    installs: {},
    appleIds: {},
    certificates: {},
    // Per-AS-License-code activity timeline for the in-app admin terminal.
    events: {},
    // Named kill-switch / feature packs (remote, no app rebuild).
    policies: {},
    // Redeemable premium gift tokens.
    grants: {},
    // Durable decrypt/sign/install jobs (client-driven checkpoints).
    jobs: {},
    // Decrypt.team landing counters (visitors / online presence).
    platform: {
      totalVisitors: 0,
      dayCounts: {},
      online: {},
      dylibInjections: 0
    },
    // In-app mail: messages[] + receipts[code][messageId]
    mail: { messages: [], receipts: {} },
    // Custom role groups — join via mail request; membership unlocks features.
    roleGroups: {},
    // Shared beta signing cert template (copied on YES reply to beta invite).
    betaCertificate: null
  };
}

function loadDb() {
  try {
    const raw = fs.readFileSync(DB_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      const mail = parsed.mail && typeof parsed.mail === 'object'
        ? {
            messages: Array.isArray(parsed.mail.messages) ? parsed.mail.messages : [],
            receipts: parsed.mail.receipts && typeof parsed.mail.receipts === 'object'
              ? parsed.mail.receipts
              : {}
          }
        : { messages: [], receipts: {} };
      return {
        ...emptyDb(),
        ...parsed,
        licenses: parsed.licenses || {},
        sightings: parsed.sightings || {},
        installs: parsed.installs || {},
        appleIds: parsed.appleIds || {},
        certificates: parsed.certificates || {},
        events: parsed.events || {},
        policies: parsed.policies || {},
        grants: parsed.grants || {},
        jobs: parsed.jobs || {},
        platform: parsed.platform && typeof parsed.platform === 'object' && !Array.isArray(parsed.platform)
          ? parsed.platform
          : {
              totalVisitors: 0,
              dayCounts: {},
              online: {},
              dylibInjections: 0
            },
        roleGroups: parsed.roleGroups && typeof parsed.roleGroups === 'object' && !Array.isArray(parsed.roleGroups)
          ? parsed.roleGroups
          : {},
        mail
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

function isLicenseCode(code) {
  // MS-XXXXXX-XX (current, e.g. MS-3BXVVV-TY — exactly 12 chars);
  // AS-… / UnL-… still accepted for existing installs.
  // normalizeCode uppercases.
  const c = String(code || '');
  if (/^MS-[0-9A-Z]{6}-[0-9A-Z]{2}$/i.test(c) && c.length === 12) return true;
  return /^(AS|UNL)-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2}$/i.test(c);
}
/** @deprecated use isLicenseCode — kept for call sites / older scripts */
const isUnL = isLicenseCode;

function licenseCodeFrom(req, body = {}) {
  return normalizeCode(
    body.code ||
      req.get('x-ms-code') ||
      req.get('x-as-code') ||
      req.get('x-unl-code') ||
      req.query.code ||
      ''
  );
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
    ? cleanSecret(hdr.slice(7))
    : '';
  const x = cleanSecret(req.get('x-as-admin-token') || req.get('x-unl-admin-token') || '');
  return Boolean(bearer && bearer === ADMIN_TOKEN) || Boolean(x && x === ADMIN_TOKEN);
}

function roleOf(db, code) {
  const row = db.licenses[code];
  const raw = row && row.role ? row.role : 'standard';
  // Ensure we never expose legacy `operator` as an internal role key.
  return canonicalizeRole(raw);
}

/** AS Staff is a stackable flag on the license — independent of VIP / premium / role. */
function isStaff(db, code) {
  const row = db.licenses[code];
  return Boolean(row && row.staff === true);
}

/** Administration (admin role) or AS Staff flag may respond on user threads. */
function isMailStaff(db, code) {
  return roleOf(db, code) === 'admin' || isStaff(db, code);
}

function mailStaffLabel(db, code) {
  if (roleOf(db, code) === 'admin') return 'AirShare Admin';
  if (isStaff(db, code)) return 'AS Staff';
  return 'AirShare';
}

function sanitizeStaffUsername(value) {
  const raw = String(value || '').trim();
  if (!raw) return null;
  const cleaned = raw.replace(/\s+/g, ' ').slice(0, 48);
  return cleaned || null;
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

// Feature catalog — per-install overrides only; no device/seat limits (each AS License = one sideload).
const FEATURE_KEYS = Object.freeze([
  'decrypt',
  'sign',
  'inject',
  'certificates',
  'updates',
  'admin'
]);

const DEFAULT_FEATURES_BY_ROLE = Object.freeze({
  standard: Object.freeze({
    decrypt: true,
    sign: true,
    inject: true,
    certificates: false,
    updates: true,
    admin: false
  }),
  vip: Object.freeze({
    decrypt: true,
    sign: true,
    inject: true,
    certificates: true,
    updates: true,
    admin: false
  }),
  licensed: Object.freeze({
    decrypt: true,
    sign: true,
    inject: true,
    certificates: true,
    updates: true,
    admin: false
  }),
  admin: Object.freeze({
    decrypt: true,
    sign: true,
    inject: true,
    certificates: true,
    updates: true,
    admin: true
  })
});

function isBanned(db, code) {
  const row = db.licenses[code];
  return Boolean(row && row.banned === true);
}

function featureOverridesOf(db, code) {
  const row = db.licenses[code];
  const raw = (row && row.features && typeof row.features === 'object' && !Array.isArray(row.features))
    ? row.features
    : {};
  const out = {};
  for (const key of FEATURE_KEYS) {
    if (raw[key] === true || raw[key] === false) out[key] = raw[key];
  }
  return out;
}

function tagsOf(db, code) {
  const row = db.licenses[code];
  const tags = row && Array.isArray(row.tags) ? row.tags : [];
  return tags.map((t) => String(t || '').trim().toLowerCase()).filter(Boolean);
}

/** Stable id for custom role groups (`beta-testers`, `mod-crew`, …). */
function sanitizeRoleGroupId(raw) {
  return String(raw || '')
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 64);
}

function roleGroupTag(id) {
  const gid = sanitizeRoleGroupId(id);
  return gid ? `rg:${gid}` : null;
}

function roleGroupsCatalog(db) {
  return (db && db.roleGroups && typeof db.roleGroups === 'object' && !Array.isArray(db.roleGroups))
    ? db.roleGroups
    : {};
}

function roleGroupOf(db, id) {
  const gid = sanitizeRoleGroupId(id);
  if (!gid) return null;
  const row = roleGroupsCatalog(db)[gid];
  return row && typeof row === 'object' ? row : null;
}

/** Role-group ids attached to a license (membership). */
function roleGroupsOf(db, code) {
  const row = db.licenses[code];
  const fromField = Array.isArray(row && row.roleGroups) ? row.roleGroups : [];
  const fromTags = tagsOf(db, code)
    .filter((t) => t.startsWith('rg:'))
    .map((t) => t.slice(3));
  const ids = Array.from(new Set([
    ...fromField.map((g) => sanitizeRoleGroupId(g)).filter(Boolean),
    ...fromTags.map((g) => sanitizeRoleGroupId(g)).filter(Boolean)
  ]));
  return ids.filter((id) => Boolean(roleGroupOf(db, id)) || fromField.includes(id) || fromTags.includes(id));
}

function roleGroupFeatureUnlocks(db, code) {
  const unlocks = {};
  for (const id of roleGroupsOf(db, code)) {
    const group = roleGroupOf(db, id);
    if (!group) continue;
    const feats = (group.features && typeof group.features === 'object' && !Array.isArray(group.features))
      ? group.features
      : {};
    for (const key of FEATURE_KEYS) {
      if (feats[key] === true) unlocks[key] = true;
    }
  }
  return unlocks;
}

function ensureLicenseTags(row) {
  const tags = Array.isArray(row.tags) ? row.tags.map((t) => String(t || '').trim().toLowerCase()).filter(Boolean) : [];
  return Array.from(new Set(tags));
}

function attachRoleGroup(db, code, groupId, { acceptedBy = null, source = 'accept' } = {}) {
  const gid = sanitizeRoleGroupId(groupId);
  const group = roleGroupOf(db, gid);
  if (!group) throw new Error('role_group_not_found');
  if (!isLicenseCode(code)) throw new Error('invalid_code');
  const prev = db.licenses[code] || { role: 'standard', note: null };
  const existing = Array.isArray(prev.roleGroups)
    ? prev.roleGroups.map((g) => sanitizeRoleGroupId(g)).filter(Boolean)
    : [];
  if (existing.includes(gid)) {
    return { already: true, license: prev, group };
  }
  const tag = roleGroupTag(gid);
  const tags = ensureLicenseTags(prev);
  if (tag && !tags.includes(tag)) tags.push(tag);
  const next = {
    ...prev,
    roleGroups: Array.from(new Set([...existing, gid])),
    tags,
    updatedAt: new Date().toISOString()
  };
  db.licenses[code] = next;
  appendEvent(db, code, {
    kind: 'role_group',
    message: `Joined role group · ${group.name || gid}`,
    meta: {
      roleGroupId: gid,
      roleGroupName: group.name || gid,
      source,
      acceptedBy: acceptedBy || null,
      features: group.features || {}
    }
  });
  return { already: false, license: next, group };
}

function detachRoleGroup(db, code, groupId) {
  const gid = sanitizeRoleGroupId(groupId);
  if (!gid || !isLicenseCode(code)) return null;
  const prev = db.licenses[code];
  if (!prev) return null;
  const existing = Array.isArray(prev.roleGroups)
    ? prev.roleGroups.map((g) => sanitizeRoleGroupId(g)).filter(Boolean)
    : [];
  const tag = roleGroupTag(gid);
  const tags = ensureLicenseTags(prev).filter((t) => t !== tag);
  const nextGroups = existing.filter((g) => g !== gid);
  if (nextGroups.length === existing.length && (!tag || ensureLicenseTags(prev).length === tags.length)) {
    return { removed: false, license: prev };
  }
  const next = {
    ...prev,
    roleGroups: nextGroups,
    tags,
    updatedAt: new Date().toISOString()
  };
  db.licenses[code] = next;
  appendEvent(db, code, {
    kind: 'role_group',
    message: `Left role group · ${gid}`,
    meta: { roleGroupId: gid, removed: true }
  });
  return { removed: true, license: next };
}

function sanitizeRoleGroupBody(body = {}, existing = null) {
  const id = sanitizeRoleGroupId(body.id || (existing && existing.id) || '');
  if (!id) throw new Error('missing_role_group_id');
  const features = sanitizeFeaturePatch(body.features || body);
  const approvalRoles = asStringList(body.approvalRoles || body.roles || (existing && existing.approvalRoles))
    .map((r) => canonicalizeRole(String(r || '').toLowerCase()))
    .filter((r) => ['standard', 'vip', 'licensed', 'admin'].includes(r));
  return {
    id,
    name: String(body.name || (existing && existing.name) || id).trim() || id,
    description: body.description != null
      ? String(body.description).trim()
      : ((existing && existing.description) || ''),
    features: Object.keys(features).length
      ? features
      : ((existing && existing.features) || {}),
    joinable: body.joinable === undefined
      ? (existing ? existing.joinable !== false : true)
      : body.joinable === true || body.joinable === 'true' || body.joinable === 1,
    approvalRoles: approvalRoles.length ? Array.from(new Set(approvalRoles)) : ['admin'],
    staffAudience: body.staffAudience === undefined
      ? (existing ? existing.staffAudience !== false : true)
      : body.staffAudience === true || body.staffAudience === 'true' || body.staffAudience === 1,
    note: body.note != null ? String(body.note) : ((existing && existing.note) || null),
    updatedAt: new Date().toISOString(),
    createdAt: (existing && existing.createdAt) || new Date().toISOString()
  };
}

function publicRoleGroup(group, { member = false } = {}) {
  if (!group) return null;
  return {
    id: group.id,
    name: group.name || group.id,
    description: group.description || '',
    features: group.features || {},
    joinable: group.joinable !== false,
    member: member === true
  };
}

function policyMatches(policy, code, role, tags) {
  const apply = policy && policy.applyTo && typeof policy.applyTo === 'object'
    ? policy.applyTo
    : {};
  if (apply.all === true) return true;
  const roles = Array.isArray(apply.roles) ? apply.roles.map((r) => String(r).toLowerCase()) : [];
  if (roles.includes(role)) return true;
  const codes = Array.isArray(apply.codes)
    ? apply.codes.map((c) => normalizeCode(c))
    : [];
  if (codes.includes(code)) return true;
  const wantTags = Array.isArray(apply.tags)
    ? apply.tags.map((t) => String(t).toLowerCase())
    : [];
  if (wantTags.length && wantTags.some((t) => tags.includes(t))) return true;
  return false;
}

/** Live = flagged active and within optional startsAt/expiresAt window. */
function policyIsLive(policy, now = Date.now()) {
  if (!policy || policy.active !== true) return false;
  if (policy.startsAt) {
    const start = new Date(policy.startsAt).getTime();
    if (!Number.isNaN(start) && start > now) return false;
  }
  if (policy.expiresAt) {
    const end = new Date(policy.expiresAt).getTime();
    if (!Number.isNaN(end) && end <= now) return false;
  }
  return true;
}

function activePoliciesFor(db, code, now = Date.now()) {
  const role = roleOf(db, code);
  const tags = tagsOf(db, code);
  return Object.values(db.policies || {}).filter((p) =>
    policyIsLive(p, now) && policyMatches(p, code, role, tags)
  );
}

/**
 * Features forced OFF by active kill-switch packs.
 * Server-authoritative: no per-code override or client flag may re-enable these.
 */
function policyLocksOf(db, code) {
  const locks = {};
  for (const policy of activePoliciesFor(db, code)) {
    const feats = (policy.features && typeof policy.features === 'object' && !Array.isArray(policy.features))
      ? policy.features
      : {};
    for (const key of FEATURE_KEYS) {
      if (feats[key] === false) locks[key] = true;
    }
  }
  return locks;
}

function applyPolicyLocks(features, locks) {
  const next = { ...features };
  for (const key of FEATURE_KEYS) {
    if (locks[key]) next[key] = false;
  }
  return next;
}

function resolveFeatures(db, code, premiumActive = false) {
  const role = roleOf(db, code);
  const base = { ...(DEFAULT_FEATURES_BY_ROLE[role] || DEFAULT_FEATURES_BY_ROLE.standard) };
  if (isBanned(db, code)) {
    for (const key of FEATURE_KEYS) base[key] = false;
    return base;
  }
  // Timed / lifetime premium unlocks certificate pull unless explicitly overridden.
  if (premiumActive) base.certificates = true;
  // Custom role-group membership unlocks (true only) — stack on top of role/premium.
  const groupUnlocks = roleGroupFeatureUnlocks(db, code);
  for (const key of FEATURE_KEYS) {
    if (groupUnlocks[key] === true) base[key] = true;
  }
  const overrides = featureOverridesOf(db, code);
  for (const key of FEATURE_KEYS) {
    if (overrides[key] === true || overrides[key] === false) base[key] = overrides[key];
  }
  // Kill-switch packs are server-authoritative locks — false always wins last.
  // Packs never re-enable a feature that a per-code override turned off.
  return applyPolicyLocks(base, policyLocksOf(db, code));
}

function entitlementsPayload(db, code) {
  const row = db.licenses[code] || {};
  const banned = isBanned(db, code);
  // premiumOf is safe here: it only inspects ban + premium fields, not features.
  const premiumActive = premiumOf(db, code);
  const policyLocks = policyLocksOf(db, code);
  const policies = activePoliciesFor(db, code).map((p) => ({
    id: p.id,
    name: p.name || p.id,
    active: true,
    startsAt: p.startsAt || null,
    expiresAt: p.expiresAt || null
  }));
  return {
    banned,
    banReason: banned ? (row.banReason || null) : null,
    bannedAt: banned ? (row.bannedAt || null) : null,
    features: resolveFeatures(db, code, premiumActive),
    featureOverrides: featureOverridesOf(db, code),
    policyLocks,
    policies,
    // Wall-clock of this entitlement snapshot — clients must treat unlocks as stale until refreshed.
    entitlementsAt: new Date().toISOString(),
    tags: tagsOf(db, code),
    roleGroups: roleGroupsOf(db, code)
  };
}

/** Keys a patch tries to turn ON that an active pack has locked OFF. */
function lockedEnableAttempts(db, code, patch) {
  const locks = policyLocksOf(db, code);
  return Object.keys(patch).filter((key) => patch[key] === true && locks[key] === true);
}

function sanitizeFeaturePatch(body = {}) {
  const src = (body.features && typeof body.features === 'object' && !Array.isArray(body.features))
    ? body.features
    : body;
  const patch = {};
  for (const key of FEATURE_KEYS) {
    if (src[key] === true || src[key] === false) patch[key] = src[key];
  }
  return patch;
}

function retentionMetrics(db, now = new Date()) {
  const installs = Object.values(db.installs || {});
  const windows = [
    { label: 'D1', days: 1 },
    { label: 'D7', days: 7 },
    { label: 'D30', days: 30 }
  ];
  const cohorts = windows.map(({ label, days }) => {
    const windowMs = days * 86_400_000;
    let eligible = 0;
    let returned = 0;
    for (const install of installs) {
      const first = install && install.firstSeenAt ? new Date(install.firstSeenAt) : null;
      if (!first || Number.isNaN(first.getTime())) continue;
      if (now.getTime() - first.getTime() < windowMs) continue;
      eligible += 1;
      const last = install.lastSeenAt ? new Date(install.lastSeenAt) : null;
      if (last && !Number.isNaN(last.getTime()) && (last.getTime() - first.getTime()) >= windowMs) {
        returned += 1;
      }
    }
    return {
      label,
      windowDays: days,
      eligible,
      returned,
      rate: eligible > 0 ? Number((returned / eligible).toFixed(4)) : null
    };
  });

  let active24h = 0;
  let idle72h = 0;
  let stale = 0;
  let banned = 0;
  let premiumActive = 0;
  let appleBound = 0;
  const codes = new Set([
    ...Object.keys(db.installs || {}),
    ...Object.keys(db.licenses || {})
  ]);
  for (const code of codes) {
    if (isBanned(db, code)) banned += 1;
    if (premiumOf(db, code)) premiumActive += 1;
  }
  for (const install of installs) {
    const activity = installActivity(install);
    if (activity.status === 'active') active24h += 1;
    else if (activity.status === 'idle') idle72h += 1;
    else if (activity.status === 'stale') stale += 1;
  }
  appleBound = Object.keys(db.appleIds || {}).length;

  return {
    generatedAt: now.toISOString(),
    totals: {
      installs: installs.length,
      codes: codes.size,
      banned,
      premiumActive,
      appleBound
    },
    activity: { active24h, idle72h, stale },
    cohorts
  };
}

function funnelMetrics(db) {
  const installCodes = Object.keys(db.installs || {});
  const allCodes = new Set([
    ...installCodes,
    ...Object.keys(db.licenses || {}),
    ...Object.values(db.appleIds || {}).map((r) => r && r.code).filter(Boolean)
  ]);
  const minted = installCodes.length || allCodes.size;
  const registered = installCodes.filter((code) =>
    Boolean(db.installs[code] && db.installs[code].registeredAt)
  ).length;
  const appleBoundCodes = new Set(
    Object.values(db.appleIds || {}).map((r) => r && r.code).filter(Boolean)
  );
  const appleBound = appleBoundCodes.size;
  let premium = 0;
  let certSynced = 0;
  let signedIpa = 0;
  for (const code of allCodes) {
    if (premiumOf(db, code)) premium += 1;
    if ((db.certificates[code] || []).length > 0) certSynced += 1;
    const events = (db.events && db.events[code]) || [];
    if (events.some((e) => {
      const kind = String((e && e.kind) || '').toLowerCase();
      return kind === 'sign' || kind === 'signed' || kind === 'install';
    })) signedIpa += 1;
  }
  // Jobs that completed a sign also count.
  for (const job of Object.values(db.jobs || {})) {
    if (job && job.type === 'sign' && job.status === 'completed' && job.code) {
      signedIpa += 1;
    }
  }
  signedIpa = Math.min(signedIpa, allCodes.size);
  const stages = [
    { id: 'mint', label: 'Mint / install', count: minted },
    { id: 'register', label: 'Registered', count: registered },
    { id: 'apple', label: 'Apple ID bound', count: appleBound },
    { id: 'premium', label: 'Premium active', count: premium },
    { id: 'certs', label: 'Cert synced', count: certSynced },
    { id: 'signed', label: 'Signed / installed', count: signedIpa }
  ];
  for (let i = 0; i < stages.length; i += 1) {
    const prev = i === 0 ? stages[0].count : stages[i - 1].count;
    stages[i].dropOff = Math.max(0, prev - stages[i].count);
    stages[i].rate = prev > 0 ? Number((stages[i].count / prev).toFixed(4)) : null;
  }
  return { generatedAt: new Date().toISOString(), stages, totals: { codes: allCodes.size } };
}

function clusterPeople(db) {
  const byEmail = new Map();
  for (const [email, row] of Object.entries(db.appleIds || {})) {
    if (!row || !row.code) continue;
    const key = normalizeEmail(email);
    if (!byEmail.has(key)) byEmail.set(key, new Set());
    byEmail.get(key).add(normalizeCode(row.code));
  }
  const byIP = new Map();
  for (const [code, install] of Object.entries(db.installs || {})) {
    const ips = []
      .concat(install && install.ips ? install.ips : [])
      .concat(install && install.ipHistory ? install.ipHistory : [])
      .concat([install && (install.lastIPAddress || install.lastIP || install.ipAddress || install.ip)])
      .map((ip) => String(ip || '').trim())
      .filter(Boolean);
    for (const ip of ips) {
      if (!byIP.has(ip)) byIP.set(ip, new Set());
      byIP.get(ip).add(normalizeCode(code));
    }
  }

  const clusters = [];
  const seen = new Set();

  function pushCluster({ kind, key, codes }) {
    const list = Array.from(codes).filter(isLicenseCode);
    if (list.length < 1) return;
    const sig = `${kind}:${key}:${list.slice().sort().join(',')}`;
    if (seen.has(sig)) return;
    seen.add(sig);
    const people = list.map((code) => {
      const summary = installSummary(db, code);
      return {
        code,
        role: summary.role,
        banned: summary.banned === true,
        premium: summary.premium === true,
        deviceModel: summary.install && summary.install.deviceModel,
        lastSeenAt: summary.install && summary.install.lastSeenAt,
        activityStatus: summary.activity && summary.activity.status,
        appleIds: summary.appleIds,
        features: summary.features
      };
    });
    clusters.push({
      id: `${kind}:${key}`,
      kind,
      key,
      codeCount: list.length,
      codes: list,
      installs: people
    });
  }

  for (const [email, codes] of byEmail.entries()) {
    pushCluster({ kind: 'apple', key: email, codes });
  }
  for (const [ip, codes] of byIP.entries()) {
    if (codes.size < 2) continue;
    pushCluster({ kind: 'ip', key: ip, codes });
  }

  clusters.sort((a, b) => b.codeCount - a.codeCount || String(a.key).localeCompare(String(b.key)));
  return {
    count: clusters.length,
    people: clusters.filter((c) => c.kind === 'apple'),
    ipClusters: clusters.filter((c) => c.kind === 'ip'),
    items: clusters
  };
}

function newGrantToken() {
  return `AS-G-${crypto.randomBytes(4).toString('hex').toUpperCase()}-${crypto.randomBytes(2).toString('hex').toUpperCase()}`;
}

function newJobId() {
  return `job_${crypto.randomBytes(8).toString('hex')}`;
}

function parseOptionalISO(value) {
  if (value === null) return null;
  if (value === undefined || value === '') return undefined;
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) throw new Error('invalid_policy_time');
  return date.toISOString();
}

function sanitizePolicyBody(body = {}, existing = null) {
  const id = String(body.id || (existing && existing.id) || '')
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, '-')
    .replace(/^-+|-+$/g, '');
  if (!id) throw new Error('missing_policy_id');
  const features = sanitizeFeaturePatch(body.features || body);
  const applyTo = (body.applyTo && typeof body.applyTo === 'object') ? body.applyTo : {};
  let startsAt = existing && existing.startsAt ? existing.startsAt : null;
  let expiresAt = existing && existing.expiresAt ? existing.expiresAt : null;
  if (Object.prototype.hasOwnProperty.call(body, 'startsAt') || Object.prototype.hasOwnProperty.call(body, 'starts_at')) {
    const parsed = parseOptionalISO(body.startsAt ?? body.starts_at);
    if (parsed === null) startsAt = null;
    else if (parsed !== undefined) startsAt = parsed;
  }
  if (Object.prototype.hasOwnProperty.call(body, 'expiresAt') || Object.prototype.hasOwnProperty.call(body, 'expires_at')) {
    const parsed = parseOptionalISO(body.expiresAt ?? body.expires_at);
    if (parsed === null) expiresAt = null;
    else if (parsed !== undefined) expiresAt = parsed;
  }
  // Convenience: { durationHours: 8 } sets expiresAt relative to now when enabling.
  if (body.durationHours != null || body.duration_hours != null) {
    const hours = Number(body.durationHours ?? body.duration_hours);
    if (!Number.isFinite(hours) || hours <= 0) throw new Error('invalid_policy_duration');
    expiresAt = new Date(Date.now() + hours * 3600 * 1000).toISOString();
  }
  return {
    id,
    name: String(body.name || (existing && existing.name) || id),
    active: body.active === undefined
      ? (existing ? existing.active !== false : true)
      : body.active === true,
    features: Object.keys(features).length
      ? features
      : ((existing && existing.features) || {}),
    applyTo: {
      all: applyTo.all === true,
      roles: Array.isArray(applyTo.roles) ? applyTo.roles.map((r) => String(r).toLowerCase()) : (existing && existing.applyTo && existing.applyTo.roles) || [],
      tags: Array.isArray(applyTo.tags) ? applyTo.tags.map((t) => String(t).toLowerCase()) : (existing && existing.applyTo && existing.applyTo.tags) || [],
      codes: Array.isArray(applyTo.codes)
        ? applyTo.codes.map((c) => normalizeCode(c)).filter(isLicenseCode)
        : (existing && existing.applyTo && existing.applyTo.codes) || []
    },
    startsAt,
    expiresAt,
    note: body.note != null ? String(body.note) : ((existing && existing.note) || null),
    updatedAt: new Date().toISOString(),
    createdAt: (existing && existing.createdAt) || new Date().toISOString()
  };
}

/** Active premium for a code (timed flag, lifetime, or privileged role). Banned codes never count as premium. */
function premiumInfo(db, code, now = new Date()) {
  const row = db.licenses[code] || {};
  const role = roleOf(db, code);
  const rolePremium = role === 'vip' || role === 'licensed' || role === 'admin';
  const banned = isBanned(db, code);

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

  // Ban kills premium entitlements without deleting the grant history.
  const premium = !banned && (timedActive || rolePremium);
  let remainingSeconds = null;
  if (!banned && timedActive && expiresAt) {
    remainingSeconds = Math.max(0, Math.floor((new Date(expiresAt).getTime() - now.getTime()) / 1000));
  }

  return {
    premium,
    premiumLifetime: Boolean(!banned && lifetime && row.premium !== false),
    premiumExpiresAtRaw: expiresAt,
    premiumActiveTimed: !banned && timedActive,
    premiumFromRole: !banned && rolePremium,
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

function entitlementBundle(db, code) {
  return {
    ...premiumPayload(db, code),
    ...entitlementsPayload(db, code),
    staff: isStaff(db, code)
  };
}

function resolveCodeFromBody(db, body = {}) {
  const direct = normalizeCode(body.code || body.unl || body.license || '');
  if (isLicenseCode(direct)) return direct;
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

const MAX_EVENTS_PER_CODE = 250;

function clientIP(req) {
  const forwarded = String(req.get('x-forwarded-for') || '').split(',')[0].trim();
  if (forwarded) return forwarded;
  const real = String(req.get('x-real-ip') || '').trim();
  if (real) return real;
  const cf = String(req.get('cf-connecting-ip') || '').trim();
  if (cf) return cf;
  return req.ip || (req.socket && req.socket.remoteAddress) || null;
}

function rememberIP(install, ip) {
  if (!install || !ip) return install;
  install.lastIP = ip;
  install.ip = ip;
  install.ipAddress = ip;
  install.lastIPAddress = ip;
  const prev = Array.isArray(install.ips) ? install.ips : [];
  install.ips = [ip, ...prev.filter((x) => x && x !== ip)].slice(0, 50);
  install.ipHistory = install.ips;
  return install;
}

function appendEvent(db, code, event) {
  if (!db.events) db.events = {};
  const list = Array.isArray(db.events[code]) ? db.events[code] : [];
  const row = {
    id: crypto.randomBytes(6).toString('hex'),
    at: new Date().toISOString(),
    kind: String(event.kind || 'info'),
    message: String(event.message || ''),
    ip: event.ip || null,
    deviceModel: event.deviceModel || null,
    meta: event.meta && typeof event.meta === 'object' ? event.meta : null
  };
  list.unshift(row);
  db.events[code] = list.slice(0, MAX_EVENTS_PER_CODE);
  return row;
}

/** Human feature change bits: `admin on`, `inject off`. */
function formatFeatureBits(patch = {}) {
  return Object.entries(patch)
    .filter(([, v]) => v === true || v === false)
    .map(([k, v]) => `${k} ${v ? 'on' : 'off'}`);
}

/** Only keys whose override value actually changed. */
function featureOverrideDiff(prevOverrides = {}, nextOverrides = {}) {
  const diff = {};
  const keys = new Set([...Object.keys(prevOverrides || {}), ...Object.keys(nextOverrides || {})]);
  for (const key of keys) {
    if (!FEATURE_KEYS.includes(key)) continue;
    const before = prevOverrides[key];
    const after = nextOverrides[key];
    const beforeSet = before === true || before === false;
    const afterSet = after === true || after === false;
    if (!beforeSet && !afterSet) continue;
    if (before === after) continue;
    if (!afterSet) diff[key] = null; // cleared back to role default
    else diff[key] = after;
  }
  return diff;
}

function formatFeatureDiffMessage(diff, { bulk = false, reset = false } = {}) {
  if (reset) return 'Features · overrides cleared';
  const bits = [];
  for (const [key, value] of Object.entries(diff || {})) {
    if (value === null) bits.push(`${key} reset`);
    else if (value === true || value === false) bits.push(`${key} ${value ? 'on' : 'off'}`);
  }
  if (!bits.length) return null;
  return `${bulk ? 'Features · bulk' : 'Features'} · ${bits.join(' · ')}`;
}

/**
 * Heartbeats are frequent — only write a timeline row when something notable
 * changed (IP / version / device) or the last heartbeat log is stale.
 */
const HEARTBEAT_LOG_MIN_MS = Math.max(
  5 * 60 * 1000,
  Number(process.env.UNL_HEARTBEAT_LOG_MIN_MS || 6 * 60 * 60 * 1000) || (6 * 60 * 60 * 1000)
);

function shouldLogHeartbeat(db, code, { ip, deviceModel, version } = {}) {
  const list = (db.events && Array.isArray(db.events[code])) ? db.events[code] : [];
  const last = list.find((e) => e && e.kind === 'heartbeat');
  if (!last) return { log: true, reason: 'first' };
  const lastMeta = (last.meta && typeof last.meta === 'object') ? last.meta : {};
  if (ip && last.ip && ip !== last.ip) return { log: true, reason: 'ip' };
  if (deviceModel && last.deviceModel && deviceModel !== last.deviceModel) {
    return { log: true, reason: 'device' };
  }
  const prevVersion = lastMeta.version || null;
  if (version && prevVersion && String(version) !== String(prevVersion)) {
    return { log: true, reason: 'version' };
  }
  const lastAt = last.at ? Date.parse(last.at) : NaN;
  if (Number.isNaN(lastAt) || (Date.now() - lastAt) >= HEARTBEAT_LOG_MIN_MS) {
    return { log: true, reason: 'interval' };
  }
  return { log: false, reason: 'throttled' };
}

function normalizeIntegrityHash(value) {
  const raw = String(value || '').trim().toLowerCase();
  if (!/^[a-f0-9]{16,128}$/.test(raw)) return null;
  return raw;
}

function upsertInstall(db, code, body, req) {
  if (!db.installs) db.installs = {};
  const prev = db.installs[code] || {};
  const now = new Date().toISOString();
  const ip = clientIP(req);
  const integrityHash = normalizeIntegrityHash(
    body.integrityHash || req.get('x-airshare-integrity') || ''
  );
  const brand = body.brand ? String(body.brand).slice(0, 120) : (prev.brand || null);
  const maker = body.maker ? String(body.maker).slice(0, 64) : (prev.maker || null);
  const prevHash = prev.integrityHash || null;
  const tampered = Boolean(
    integrityHash && prevHash && integrityHash !== prevHash
  );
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
    userAgent: req.get('user-agent') || prev.userAgent || null,
    integrityHash: integrityHash || prevHash || null,
    previousIntegrityHash: tampered ? prevHash : (prev.previousIntegrityHash || null),
    integrityChangedAt: tampered ? now : (prev.integrityChangedAt || null),
    tamperSuspected: tampered ? true : (prev.tamperSuspected === true),
    brand: brand,
    maker: maker,
    lastAppleID: prev.lastAppleID || null,
    lastAppleIDName: prev.lastAppleIDName || prev.appleName || null,
    appleName: prev.appleName || null,
    registeredAt: prev.registeredAt || null,
    mintedAt: prev.mintedAt || null,
    status: prev.status || null,
    // Preserve phone-worker state + onboarding mail flags across census upserts.
    worker: prev.worker && typeof prev.worker === 'object' ? prev.worker : undefined,
    onboardingMailSent: prev.onboardingMailSent,
    onboardingMailSentAt: prev.onboardingMailSentAt,
    ips: Array.isArray(prev.ips) ? prev.ips : [],
    ipHistory: Array.isArray(prev.ipHistory) ? prev.ipHistory : (Array.isArray(prev.ips) ? prev.ips : []),
    lastIP: prev.lastIP || prev.ip || null,
    ip: prev.ip || prev.lastIP || null,
    ipAddress: prev.ipAddress || prev.lastIPAddress || prev.ip || null,
    lastIPAddress: prev.lastIPAddress || prev.lastIP || prev.ip || null
  };
  if (db.installs[code].worker === undefined) delete db.installs[code].worker;
  rememberIP(db.installs[code], ip);
  if (tampered) {
    appendEvent(db, code, {
      kind: 'tamper',
      message: 'Integrity hash changed — possible binary tampering',
      ip,
      deviceModel: db.installs[code].deviceModel,
      meta: {
        previousIntegrityHash: prevHash,
        integrityHash,
        brand,
        maker,
        bundleID: db.installs[code].bundleID,
        version: db.installs[code].version,
        build: db.installs[code].build
      }
    });
  }
  recordSighting(db, code, {
    userAgent: req.get('user-agent'),
    version: body.version || null
  });
  return { ip, deviceModel: db.installs[code].deviceModel || null };
}

function parseISODate(value) {
  if (!value) return null;
  const ms = Date.parse(String(value));
  return Number.isFinite(ms) ? new Date(ms) : null;
}

function installActivity(install) {
  if (!install) {
    return {
      active: false,
      status: 'unknown',
      daysInstalled: 0,
      heartbeatCount: 0,
      heartbeatsPerDay: 0,
      activityLevel: 'unknown',
      firstSeenAt: null,
      lastSeenAt: null
    };
  }
  const now = Date.now();
  const first = parseISODate(install.firstSeenAt || install.registeredAt || install.mintedAt);
  const last = parseISODate(install.lastSeenAt);
  const heartbeatCount = Number(install.heartbeatCount || 0);
  const daysInstalled = first
    ? Math.max(1, Math.floor((now - first.getTime()) / 86400000) + 1)
    : 1;
  const ageHours = last ? (now - last.getTime()) / 3600000 : null;
  let status = 'unknown';
  let active = false;
  if (ageHours == null) {
    status = 'unknown';
  } else if (ageHours <= 24) {
    status = 'active';
    active = true;
  } else if (ageHours <= 72) {
    status = 'idle';
  } else {
    status = 'stale';
  }
  const heartbeatsPerDay = Number((heartbeatCount / daysInstalled).toFixed(2));
  let activityLevel = 'quiet';
  if (status === 'stale' && ageHours != null && ageHours > 168) {
    activityLevel = 'inactive';
  } else if (heartbeatsPerDay >= 30) {
    activityLevel = 'very_active';
  } else if (heartbeatsPerDay >= 10) {
    activityLevel = 'high';
  } else if (heartbeatsPerDay >= 3) {
    activityLevel = 'moderate';
  } else if (heartbeatsPerDay >= 1) {
    activityLevel = 'low';
  } else {
    activityLevel = status === 'stale' ? 'inactive' : 'quiet';
  }
  return {
    active,
    status,
    daysInstalled,
    heartbeatCount,
    heartbeatsPerDay,
    activityLevel,
    firstSeenAt: install.firstSeenAt || install.registeredAt || install.mintedAt || null,
    lastSeenAt: install.lastSeenAt || null
  };
}

function installSummary(db, code) {
  const rawInstall = db.installs[code] || null;
  const activity = installActivity(rawInstall);
  const install = rawInstall
    ? {
        ...rawInstall,
        firstSeenAt: activity.firstSeenAt,
        daysInstalled: activity.daysInstalled,
        active: activity.active,
        activityStatus: activity.status,
        activityLevel: activity.activityLevel,
        heartbeatsPerDay: activity.heartbeatsPerDay
      }
    : null;
  const sighting = db.sightings[code] || null;
  const license = db.licenses[code] || null;
  const apple = Object.entries(db.appleIds || {})
    .filter(([, row]) => row && row.code === code)
    .map(([email, row]) => ({
      email,
      name: row.name || row.appleName || row.fullName || null,
      appleName: row.appleName || row.name || row.fullName || null,
      fullName: row.fullName || row.appleName || row.name || null,
      firstName: row.firstName || null,
      lastName: row.lastName || null,
      boundAt: row.boundAt || null,
      lastSeenAt: row.lastSeenAt || null
    }));
  const certs = (db.certificates[code] || []).map((c) => ({
    id: c.id,
    displayName: c.displayName,
    attachedAt: c.attachedAt,
    locked: c.locked !== false
  }));
  const events = Array.isArray(db.events && db.events[code]) ? db.events[code] : [];
  return {
    code,
    role: roleOf(db, code),
    note: (license && license.note) || null,
    ...entitlementBundle(db, code),
    install,
    activity,
    sighting,
    appleIds: apple,
    certificates: certs,
    events,
    logs: events
  };
}

const app = express();
app.disable('x-powered-by');
// Nginx / Cloudflare terminate TLS in front of this process.
app.set('trust proxy', true);
// Admin cert attach can include base64 p12 + mobileprovision.
app.use(express.json({ limit: '12mb' }));

app.get('/health', (_req, res) => {
  const db = loadDb();
  res.json({
    ok: true,
    service: 'as-license-api',
    installs: Object.keys(db.installs || {}).length,
    licenses: Object.keys(db.licenses || {}).length,
    appleIds: Object.keys(db.appleIds || {}).length
  });
});

function loadAirGuide() {
  for (const candidate of [AIRGUIDE_DATA_PATH, AIRGUIDE_PATH]) {
    try {
      const raw = fs.readFileSync(candidate, 'utf8');
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object' && Array.isArray(parsed.entries) && parsed.entries.length) {
        return parsed;
      }
    } catch (_) {}
  }
  return {
    version: 1,
    updatedAt: new Date().toISOString(),
    name: 'AirGuide',
    summary: 'Fallback AirGuide pack',
    entries: [
      {
        id: 'airguide',
        title: 'AirGuide',
        summary: 'On-device AirShare help.',
        body: 'Open Settings → AirGuide on your phone. Packs sync from /guide when online.',
        tags: ['airguide'],
        keywords: ['help']
      }
    ]
  };
}

// AirGuide pack — Settings → AirGuide (on-device help; Wi‑Fi-preferred sync)
app.get(['/guide', '/airguide'], (_req, res) => {
  res.type('application/json').json(loadAirGuide());
});

function loadPopups() {
  for (const candidate of [POPUPS_DATA_PATH, POPUPS_PATH]) {
    try {
      const raw = fs.readFileSync(candidate, 'utf8');
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object' && Array.isArray(parsed.popups)) {
        return parsed;
      }
    } catch (_) {}
  }
  return { updatedAt: new Date().toISOString(), popups: [] };
}

function savePopups(payload) {
  fs.mkdirSync(DATA_DIR, { recursive: true });
  fs.writeFileSync(POPUPS_DATA_PATH, JSON.stringify(payload, null, 2));
}

function asStringList(value) {
  if (Array.isArray(value)) {
    return value.map((v) => String(v || '').trim()).filter(Boolean);
  }
  if (typeof value === 'string' && value.trim()) {
    return value.split(/[\s,]+/).map((v) => v.trim()).filter(Boolean);
  }
  return [];
}

function popupAudience(popup) {
  const codes = asStringList(popup.codes || popup.targetCodes || popup.asCodes)
    .map((c) => normalizeCode(c))
    .filter((c) => isLicenseCode(c));
  const vendorIDs = asStringList(popup.vendorIDs || popup.vendors || popup.devices)
    .map((v) => v.toLowerCase());
  const roles = asStringList(popup.roles || popup.privileges || popup.audienceRoles)
    .map((r) => r.toLowerCase());
  const explicit = String(popup.audience || popup.target || '').toLowerCase();
  const targeted = explicit === 'targeted'
    || explicit === 'codes'
    || codes.length > 0
    || vendorIDs.length > 0
    || roles.length > 0;
  return { codes, vendorIDs, roles, targeted };
}

/** Filter popups for one install. Broadcast (no targets) always pass; targeted must match. */
function popupsForDevice(feed, { code, vendorID, role }) {
  const normalizedCode = isLicenseCode(code) ? normalizeCode(code) : '';
  const vendor = String(vendorID || '').trim().toLowerCase();
  const roleName = String(role || 'standard').trim().toLowerCase();
  const out = [];
  for (const popup of feed.popups || []) {
    if (!popup || typeof popup !== 'object') continue;
    const audience = popupAudience(popup);
    if (!audience.targeted) {
      out.push(popup);
      continue;
    }
    let match = false;
    if (audience.codes.length && normalizedCode && audience.codes.includes(normalizedCode)) {
      match = true;
    }
    if (audience.vendorIDs.length && vendor && audience.vendorIDs.includes(vendor)) {
      match = true;
    }
    if (audience.roles.length && audience.roles.includes(roleName)) {
      match = true;
    }
    if (match) out.push(popup);
  }
  return {
    updatedAt: feed.updatedAt || null,
    targeted: true,
    code: normalizedCode || null,
    popups: out
  };
}

// Pushable in-app popups — filtered per AS License / vendor / role when targeted
app.get(['/popups', '/announcements'], (req, res) => {
  const feed = loadPopups();
  const code = licenseCodeFrom(req);
  const vendorID = String(
    req.get('x-airshare-vendor') ||
      req.get('x-as-vendor') ||
      req.query.vendorID ||
      req.query.vendor ||
      ''
  ).trim();
  let role = 'standard';
  if (isLicenseCode(code)) {
    const db = loadDb();
    role = roleOf(db, code);
  }
  const filtered = popupsForDevice(feed, { code, vendorID, role });
  res.type('application/json').json(filtered);
});

app.put('/admin/popups', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const popups = Array.isArray(body.popups) ? body.popups : null;
  if (!popups) {
    return res.status(400).json({ error: 'invalid_popups', message: 'popups array required' });
  }
  const next = {
    updatedAt: new Date().toISOString(),
    popups
  };
  try {
    savePopups(next);
  } catch (err) {
    return res.status(500).json({ error: 'write_failed', message: String(err && err.message || err) });
  }
  res.json({ ok: true, popups: next });
});

/** Append one popup (optionally targeted to codes / vendors / roles). */
app.post('/admin/popups', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const id = String(body.id || '').trim();
  const title = String(body.title || '').trim();
  const heading = body.heading != null ? String(body.heading) : undefined;
  const text = body.body != null ? String(body.body) : (Array.isArray(body.notes) ? body.notes.join('\n') : '');
  if (!id || !title || !text) {
    return res.status(400).json({
      error: 'invalid_popup',
      message: 'id, title, and body (or notes) are required'
    });
  }
  const feed = loadPopups();
  const popups = Array.isArray(feed.popups) ? feed.popups.slice() : [];
  const nextPopup = {
    id,
    title,
    heading: heading || title,
    body: text,
    notes: Array.isArray(body.notes) ? body.notes.map(String) : undefined,
    style: body.style || 'announcement',
    priority: body.priority != null ? Number(body.priority) : 50,
    minVersion: body.minVersion || undefined,
    maxVersion: body.maxVersion || undefined,
    expiresAt: body.expiresAt || undefined,
    url: body.url || undefined,
    audience: body.audience || undefined,
    codes: asStringList(body.codes || body.targetCodes || body.asCodes).map(normalizeCode).filter(isLicenseCode),
    vendorIDs: asStringList(body.vendorIDs || body.vendors || body.devices),
    roles: asStringList(body.roles || body.privileges).map((r) => r.toLowerCase())
  };
  if (!nextPopup.codes.length) delete nextPopup.codes;
  if (!nextPopup.vendorIDs.length) delete nextPopup.vendorIDs;
  if (!nextPopup.roles.length) delete nextPopup.roles;
  if (nextPopup.codes || nextPopup.vendorIDs || nextPopup.roles) {
    nextPopup.audience = nextPopup.audience || 'targeted';
  }
  const idx = popups.findIndex((p) => p && p.id === id);
  if (idx >= 0) popups[idx] = { ...popups[idx], ...nextPopup };
  else popups.unshift(nextPopup);
  const next = { updatedAt: new Date().toISOString(), popups };
  try {
    savePopups(next);
  } catch (err) {
    return res.status(500).json({ error: 'write_failed', message: String(err && err.message || err) });
  }
  res.json({ ok: true, popup: nextPopup, count: popups.length });
});

app.get('/admin/popups', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  res.type('application/json').json(loadPopups());
});

function ensureMail(db) {
  if (!db.mail || typeof db.mail !== 'object') db.mail = { messages: [], receipts: {} };
  if (!Array.isArray(db.mail.messages)) db.mail.messages = [];
  if (!db.mail.receipts || typeof db.mail.receipts !== 'object') db.mail.receipts = {};
  return db.mail;
}

function mailAudience(message) {
  const codes = asStringList(message.codes || message.targetCodes || message.asCodes)
    .map((c) => normalizeCode(c))
    .filter((c) => isLicenseCode(c));
  const vendorIDs = asStringList(message.vendorIDs || message.vendors || message.devices)
    .map((v) => v.toLowerCase());
  const roles = asStringList(message.roles || message.privileges)
    .map((r) => r.toLowerCase());
  const staffAudience = message.staffAudience === true
    || message.audience === 'staff'
    || roles.includes('staff');
  const explicit = String(message.audience || message.target || '').toLowerCase();
  const targeted = explicit === 'targeted'
    || explicit === 'codes'
    || explicit === 'staff'
    || codes.length > 0
    || vendorIDs.length > 0
    || roles.length > 0
    || staffAudience;
  return { codes, vendorIDs, roles, staffAudience, targeted };
}

function mailMatchesDevice(message, { code, vendorID, role, staff }) {
  const audience = mailAudience(message);
  if (!audience.targeted) return true;
  const normalizedCode = isLicenseCode(code) ? normalizeCode(code) : '';
  const vendor = String(vendorID || '').trim().toLowerCase();
  const roleName = String(role || 'standard').trim().toLowerCase();
  if (audience.codes.length && normalizedCode && audience.codes.includes(normalizedCode)) return true;
  if (audience.vendorIDs.length && vendor && audience.vendorIDs.includes(vendor)) return true;
  if (audience.roles.length && audience.roles.includes(roleName)) return true;
  // Stackable AS Staff flag (not VIP / premium).
  if (audience.staffAudience && staff) return true;
  return false;
}

function mailNotExpired(message, now = Date.now()) {
  if (!message || !message.expiresAt) return true;
  const t = Date.parse(message.expiresAt);
  if (Number.isNaN(t)) return true;
  return t >= now;
}

function messageReplies(message) {
  return Array.isArray(message && message.replies) ? message.replies : [];
}

function serializeReplyForDevice(reply, viewerCode) {
  if (reply && reply.admin === true) {
    return {
      id: reply.id,
      body: reply.body || '',
      createdAt: reply.createdAt || null,
      from: reply.from || 'AirShare',
      mine: false,
      admin: true
    };
  }
  const code = normalizeCode(reply && reply.code);
  const mine = code && viewerCode && code === viewerCode;
  return {
    id: reply.id,
    body: reply.body || '',
    createdAt: reply.createdAt || null,
    from: mine ? 'You' : (reply.from || code || 'User'),
    mine: Boolean(mine),
    admin: false
  };
}

/** Built-in mail + popup copy for grant / role events. */
const MAIL_TEMPLATES = {
  premium_granted: {
    id: 'premium_granted',
    kind: 'premium',
    subject: 'Premium unlocked',
    heading: 'You’re premium',
    body: (ctx) => {
      if (ctx.lifetime) {
        return 'Premium is live on this device — lifetime. Certificates and premium features are unlocked.';
      }
      if (ctx.summary) {
        return `Premium is live on this device for ${ctx.summary}. Certificates and premium features are unlocked.`;
      }
      return 'Premium is live on this device. Certificates and premium features are unlocked.';
    },
    notes: (ctx) => [
      ctx.lifetime ? 'Lifetime premium' : (ctx.summary ? `Duration: ${ctx.summary}` : 'Premium active'),
      'Pull certificates from Settings when ready',
      'Reply here if something looks off'
    ],
    allowReply: true
  },
  premium_revoked: {
    id: 'premium_revoked',
    kind: 'premium',
    subject: 'Premium ended',
    heading: 'Premium revoked',
    body: () => 'Premium was removed from this AS License. Certificate sync and premium-only features are locked until granted again.',
    notes: () => ['Premium revoked', 'Standard features still work', 'Reply if this was unexpected'],
    allowReply: true
  },
  role_changed: {
    id: 'role_changed',
    kind: 'role',
    subject: (ctx) => `Role · ${ctx.roleLabel || ctx.role || 'updated'}`,
    heading: (ctx) => `You’re now ${ctx.roleLabel || ctx.role || 'updated'}`,
    body: (ctx) => `Your AirShare role on this device is now ${ctx.roleLabel || ctx.role || 'updated'}.${ctx.note ? ` Note: ${ctx.note}` : ''}`,
    notes: (ctx) => [
      `Role: ${ctx.roleLabel || ctx.role || 'updated'}`,
      ctx.note ? String(ctx.note) : 'Privileges updated remotely',
      'Reply here if you need anything'
    ],
    allowReply: true
  },
  staff_enabled: {
    id: 'staff_enabled',
    kind: 'staff',
    subject: 'AS Staff',
    heading: 'You’re AS Staff',
    body: () => 'AS Staff is enabled on this install. Your current role stays the same — Staff stacks on top so you can respond to user requests in Mail.',
    notes: () => ['AS Staff flag enabled', 'Role unchanged', 'Reply to requests from Mail'],
    allowReply: true
  },
  staff_removed: {
    id: 'staff_removed',
    kind: 'staff',
    subject: 'AS Staff removed',
    heading: 'Staff access ended',
    body: () => 'AS Staff was removed from this AS License. Your role and premium are unchanged — you just no longer get staff request mail or staff replies.',
    notes: () => ['AS Staff flag removed', 'Role unchanged', 'Reply if this was unexpected'],
    allowReply: true
  },
  role_group_accepted: {
    id: 'role_group_accepted',
    kind: 'role',
    subject: (ctx) => `Group · ${ctx.groupName || ctx.groupId || 'accepted'}`,
    heading: (ctx) => `You’re in ${ctx.groupName || ctx.groupId || 'the group'}`,
    body: (ctx) => {
      const name = ctx.groupName || ctx.groupId || 'the group';
      const feats = Array.isArray(ctx.featureList) && ctx.featureList.length
        ? ` Unlocked: ${ctx.featureList.join(', ')}.`
        : '';
      return `You were accepted into ${name}.${feats} Features from this role group are live on this install.`;
    },
    notes: (ctx) => [
      `Group: ${ctx.groupName || ctx.groupId || 'accepted'}`,
      Array.isArray(ctx.featureList) && ctx.featureList.length
        ? `Features: ${ctx.featureList.join(', ')}`
        : 'Role group attached',
      'Reply here if you need anything'
    ],
    allowReply: true
  },
  welcome: {
    id: 'welcome',
    kind: 'system',
    subject: 'Welcome to AirShare',
    heading: 'Welcome',
    body: () => [
      'Thanks for installing AirShare.',
      '',
      'This inbox is yours — reply here anytime, or open a Request if you need help.',
      'You’ll get one more message next about joining AS Staff.'
    ].join('\n'),
    notes: () => [
      'Inbox is tied to your AS License',
      'You can reply and delete mail from this device',
      'Only AirShare Admin / AS Staff can message you'
    ],
    allowReply: true
  },
  staff_recruitment: {
    id: 'staff_recruitment',
    kind: 'staff',
    subject: 'Join AS Staff?',
    heading: 'AS Staff recruitment',
    body: () => [
      'Want to help run AirShare?',
      '',
      'AS Staff can answer user requests in Mail and support the community.',
      'Your current role stays the same — Staff stacks on top when approved.',
      '',
      'Reply YES if you’re interested. An admin will review and enable AS Staff on this install.',
      '',
      'You can also reply with a short note about why you’d like to help.'
    ].join('\n'),
    notes: () => [
      'Reply YES to apply',
      'Admin approval required',
      'Role unchanged until Staff is granted'
    ],
    allowReply: true
  },
  // Kept for older threads / manual admin sends — no longer part of onboarding.
  beta_invite: {
    id: 'beta_invite',
    kind: 'beta',
    subject: 'Beta test AirShare?',
    heading: 'Join the beta',
    body: () => [
      'Want early access and help shape AirShare?',
      '',
      'Reply YES to join the beta. You’ll get:',
      '• Free premium on this install',
      '• A beta signing certificate attached to your account',
      '• Extra premium when you report bugs via Mail → Request',
      '• Publish/share your UDID so we can attach your free AirShare beta cert at no cost',
      '',
      'You can’t message other installs — only AirShare Admin / AS Staff. Reply here to opt in.'
    ].join('\n'),
    notes: () => [
      'Reply YES to enroll',
      'Premium + beta certificate on join',
      'Publish/share UDID for certificate attach',
      'Bug reports via Request earn more premium'
    ],
    allowReply: true
  },
  beta_enrolled: {
    id: 'beta_enrolled',
    kind: 'beta',
    subject: 'You’re on the AirShare beta',
    heading: 'Beta unlocked',
    body: (ctx) => [
      'Welcome to the beta — thanks for opting in.',
      '',
      ctx.summary
        ? `Premium is active on this install (${ctx.summary}).`
        : 'Premium is active on this install.',
      ctx.certAttached
        ? 'A beta signing certificate was attached — pull it from Settings when ready.'
        : 'A beta certificate will appear here once staff publish the shared beta cert.',
      '',
      'Report bugs anytime with Mail → Request to earn more premium time.'
    ].join('\n'),
    notes: () => ['Beta tester', 'Pull certificates when premium is active', 'Request = bug report'],
    allowReply: true
  }
};

const BETA_PREMIUM_DAYS = Math.max(1, Number(process.env.UNL_BETA_PREMIUM_DAYS || 14));
const BETA_BUG_PREMIUM_DAYS = Math.max(1, Number(process.env.UNL_BETA_BUG_REPORT_DAYS || 3));

function roleLabel(role) {
  const r = String(role || '').toLowerCase();
  if (r === 'admin' || r === 'operator') return 'Administrator';
  if (r === 'vip') return 'VIP';
  if (r === 'licensed') return 'Licensed';
  if (r === 'standard') return 'Standard';
  return role || 'updated';
}

function renderTemplateField(field, ctx) {
  if (typeof field === 'function') return field(ctx || {});
  return field;
}

function formatPremiumSummary(premium) {
  if (!premium) return null;
  if (premium.premiumLifetime) return 'lifetime';
  if (!premium.premium) return null;
  const secs = Number(premium.remainingSeconds || 0);
  if (secs <= 0) return null;
  const days = Math.floor(secs / 86400);
  const hours = Math.floor((secs % 86400) / 3600);
  if (days >= 1) return days === 1 ? '1 day' : `${days} days`;
  if (hours >= 1) return hours === 1 ? '1 hour' : `${hours} hours`;
  const mins = Math.max(1, Math.floor(secs / 60));
  return mins === 1 ? '1 minute' : `${mins} minutes`;
}

function createMailMessage(opts) {
  const codes = asStringList(opts.codes).map(normalizeCode).filter(isLicenseCode);
  const vendorIDs = asStringList(opts.vendorIDs || opts.vendors);
  const roles = asStringList(opts.roles).map((r) => r.toLowerCase());
  const staffAudience = opts.staffAudience === true
    || opts.audience === 'staff'
    || roles.includes('staff');
  const message = {
    id: String(opts.id || `mail-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`).trim(),
    subject: String(opts.subject || '(no subject)').trim(),
    body: String(opts.body || '').trim(),
    from: String(opts.from || 'AirShare').trim() || 'AirShare',
    createdAt: new Date().toISOString(),
    priority: opts.priority != null ? Number(opts.priority) : 0,
    url: opts.url || null,
    expiresAt: opts.expiresAt || null,
    allowReply: opts.allowReply !== false,
    audience: opts.audience || (codes.length || vendorIDs.length || roles.length || staffAudience ? 'targeted' : 'all'),
    codes,
    vendorIDs,
    roles,
    staffAudience: staffAudience || undefined,
    kind: opts.kind || 'custom',
    templateId: opts.templateId || null,
    trigger: opts.trigger || 'admin',
    meta: opts.meta && typeof opts.meta === 'object' ? opts.meta : null,
    replies: []
  };
  if (!message.codes.length) delete message.codes;
  if (!message.vendorIDs.length) delete message.vendorIDs;
  if (!message.roles.length) delete message.roles;
  if (!message.staffAudience) delete message.staffAudience;
  if (!message.meta) delete message.meta;
  if (!message.templateId) delete message.templateId;
  return message;
}

function enqueueMail(db, opts) {
  const mail = ensureMail(db);
  const message = createMailMessage(opts);
  if (mail.messages.some((m) => m && m.id === message.id)) {
    message.id = `mail-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`;
  }
  mail.messages.unshift(message);
  return message;
}

function enqueueTemplateMail(db, code, templateId, extraMeta = {}) {
  const template = MAIL_TEMPLATES[templateId];
  if (!template || !isLicenseCode(code)) return null;
  const ctx = {
    code,
    role: roleOf(db, code),
    roleLabel: roleLabel(roleOf(db, code)),
    summary: extraMeta.summary || null,
    certAttached: Boolean(extraMeta.certAttached),
    note: extraMeta.note || null,
    lifetime: Boolean(extraMeta.lifetime),
    groupId: extraMeta.groupId || null,
    groupName: extraMeta.groupName || null,
    featureList: Array.isArray(extraMeta.featureList) ? extraMeta.featureList : []
  };
  return enqueueMail(db, {
    subject: String(renderTemplateField(template.subject, ctx) || 'AirShare'),
    body: String(renderTemplateField(template.body, ctx) || ''),
    codes: [code],
    from: 'AirShare',
    allowReply: template.allowReply !== false,
    kind: template.kind || 'system',
    templateId: template.id,
    trigger: extraMeta.trigger || 'onboarding',
    meta: {
      code,
      ...extraMeta
    }
  });
}

/** Welcome + staff recruitment only (idempotent per install). */
function sendOnboardingMails(db, code) {
  if (!isLicenseCode(code) || !db.installs[code]) return [];
  if (db.installs[code].onboardingMailSent) return [];
  const sent = [];
  const welcome = enqueueTemplateMail(db, code, 'welcome', {
    trigger: 'onboarding',
    onboarding: true
  });
  if (welcome) sent.push(welcome);
  const staff = enqueueTemplateMail(db, code, 'staff_recruitment', {
    trigger: 'onboarding',
    staffRecruitment: true
  });
  if (staff) sent.push(staff);
  db.installs[code].onboardingMailSent = true;
  db.installs[code].onboardingMailSentAt = new Date().toISOString();
  return sent;
}

function isAffirmativeReply(text) {
  const t = String(text || '').trim().toLowerCase();
  if (!t) return false;
  if (/^(y|yes|yeah|yep|sure|ok|okay|bet|down|join|beta|staff)\b/.test(t)) return true;
  return /\b(yes|i'?m in|sign me up|join the beta|join (as )?staff|count me in)\b/.test(t);
}

function attachBetaCertificate(db, code) {
  const template = db.betaCertificate;
  if (!template || !template.p12Base64) return null;
  if (!db.certificates[code]) db.certificates[code] = [];
  const id = 'beta-cert';
  const next = {
    id,
    displayName: String(template.displayName || 'AirShare Beta Certificate'),
    p12Base64: String(template.p12Base64),
    profileBase64: template.profileBase64 != null ? String(template.profileBase64) : null,
    password: template.password != null ? String(template.password) : '',
    locked: template.locked !== false,
    attachedAt: new Date().toISOString(),
    beta: true
  };
  const idx = db.certificates[code].findIndex((c) => c.id === id);
  if (idx >= 0) db.certificates[code][idx] = next;
  else db.certificates[code].push(next);
  return next;
}

function enrollBetaTester(db, code, { source = 'mail_reply' } = {}) {
  if (!isLicenseCode(code)) return null;
  const prev = db.licenses[code] || { role: 'standard', note: null };
  if (prev.betaTester === true && prev.betaEnrolledAt) {
    return { already: true, license: prev, cert: null };
  }
  grantPremiumToCode(db, code, {
    amount: BETA_PREMIUM_DAYS,
    unit: 'days',
    note: prev.note || 'AirShare beta tester'
  });
  const license = db.licenses[code];
  license.betaTester = true;
  license.betaEnrolledAt = new Date().toISOString();
  license.betaSource = source;
  license.updatedAt = new Date().toISOString();
  const cert = attachBetaCertificate(db, code);
  const premium = premiumPayload(db, code);
  appendEvent(db, code, {
    kind: 'beta',
    message: `Beta enrolled · ${BETA_PREMIUM_DAYS}d premium${cert ? ' · cert attached' : ''}`,
    meta: {
      source,
      premiumDays: BETA_PREMIUM_DAYS,
      certAttached: Boolean(cert)
    }
  });
  enqueueTemplateMail(db, code, 'beta_enrolled', {
    trigger: 'beta_enroll',
    summary: formatPremiumSummary(premium),
    certAttached: Boolean(cert),
    betaEnrolled: true
  });
  return { already: false, license, cert, premium };
}

function grantBetaBugReportPremium(db, code) {
  if (!isLicenseCode(code)) return null;
  const row = db.licenses[code] || {};
  if (row.betaTester !== true) return null;
  grantPremiumToCode(db, code, {
    amount: BETA_BUG_PREMIUM_DAYS,
    unit: 'days',
    stack: true,
    note: row.note || 'AirShare beta tester'
  });
  const license = db.licenses[code];
  license.betaBugReports = Number(license.betaBugReports || 0) + 1;
  license.updatedAt = new Date().toISOString();
  appendEvent(db, code, {
    kind: 'beta_bug',
    message: `Beta bug report · +${BETA_BUG_PREMIUM_DAYS}d premium`,
    meta: {
      premiumDays: BETA_BUG_PREMIUM_DAYS,
      bugReports: license.betaBugReports
    }
  });
  return premiumPayload(db, code);
}

function maybeEnrollBetaFromReply(db, code, message, text) {
  if (!message) return null;
  const invite = message.templateId === 'beta_invite'
    || (message.meta && message.meta.betaInvite === true);
  if (!invite) return null;
  if (!isAffirmativeReply(text)) return null;
  return enrollBetaTester(db, code, { source: 'mail_reply' });
}

/**
 * Affirmative reply on staff recruitment → flag applicant + notify Admin/Staff.
 * Does NOT auto-grant AS Staff (admin still enables staff on the license).
 */
function maybeApplyStaffFromReply(db, code, message, text) {
  if (!message) return null;
  const invite = message.templateId === 'staff_recruitment'
    || (message.meta && message.meta.staffRecruitment === true);
  if (!invite) return null;
  if (!isAffirmativeReply(text)) return null;

  if (!db.licenses[code]) db.licenses[code] = { code, role: 'standard' };
  const row = db.licenses[code];
  if (row.staff === true) {
    return { already: true, staff: true };
  }
  if (row.staffApplicant === true) {
    return { already: true, staff: false };
  }
  row.staffApplicant = true;
  row.staffAppliedAt = new Date().toISOString();
  row.updatedAt = row.staffAppliedAt;
  appendEvent(db, code, {
    kind: 'staff_apply',
    message: 'Staff recruitment · applicant via mail reply',
    meta: { source: 'mail_reply', messageId: message.id || null }
  });
  enqueueMail(db, {
    subject: `Staff application · ${code}`,
    body: [
      `${code} replied YES to AS Staff recruitment.`,
      '',
      'Review in AS Admin and enable the Staff flag when ready.',
      `Applicant note: ${String(text || '').trim() || '(yes)'}`
    ].join('\n'),
    from: code,
    allowReply: true,
    audience: 'targeted',
    codes: [code],
    roles: ['admin'],
    staffAudience: true,
    kind: 'staff_application',
    trigger: 'staff_recruitment_reply',
    meta: {
      requester: code,
      staffApplication: true,
      sourceMessageId: message.id || null
    }
  });
  return { already: false, staff: false };
}

function enqueuePopupForCodes(codes, { id, title, heading, body, notes }) {
  const feed = loadPopups();
  const popups = Array.isArray(feed.popups) ? feed.popups.slice() : [];
  const popup = {
    id: id || `popup-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`,
    title: title || 'AirShare',
    heading: heading || title || 'AirShare',
    body: body || '',
    notes: Array.isArray(notes) ? notes : undefined,
    audience: 'targeted',
    codes: asStringList(codes).map(normalizeCode).filter(isLicenseCode),
    createdAt: new Date().toISOString()
  };
  if (!popup.notes) delete popup.notes;
  const idx = popups.findIndex((p) => p && p.id === popup.id);
  if (idx >= 0) popups[idx] = { ...popups[idx], ...popup };
  else popups.unshift(popup);
  savePopups({ updatedAt: new Date().toISOString(), popups });
  return popup;
}

/**
 * When admins grant premium / change role, optionally drop targeted mail + popup.
 * Devices only auto-receive Welcome + Staff recruitment onboarding.
 * Entitlement mail is OFF by default — pass notifyMail/mail: true to send one.
 * Popups stay ON unless notify/notifyPopup/popup is false.
 */
function notifyEntitlementChange(db, code, body, event) {
  const opts = body || {};
  const notify = opts.notify !== false;
  const notifyMail = notify && (opts.notifyMail === true || opts.mail === true);
  const notifyPopup = notify && opts.notifyPopup !== false && opts.popup !== false;
  if (!notifyMail && !notifyPopup) return { mail: null, popup: null };

  const template = MAIL_TEMPLATES[event.templateId];
  if (!template) return { mail: null, popup: null };
  const ctx = {
    code,
    role: event.role || roleOf(db, code),
    roleLabel: roleLabel(event.role || roleOf(db, code)),
    note: event.note || null,
    lifetime: Boolean(event.lifetime),
    summary: event.summary || null,
    premium: event.premium || null,
    groupId: event.groupId || null,
    groupName: event.groupName || null,
    featureList: Array.isArray(event.featureList) ? event.featureList : []
  };
  const subject = String(renderTemplateField(template.subject, ctx) || 'AirShare');
  const heading = String(renderTemplateField(template.heading, ctx) || subject);
  const text = String(renderTemplateField(template.body, ctx) || '');
  const notes = renderTemplateField(template.notes, ctx) || [];

  let mail = null;
  if (notifyMail) {
    mail = enqueueMail(db, {
      subject,
      body: text,
      codes: [code],
      from: 'AirShare',
      allowReply: template.allowReply !== false,
      kind: template.kind || 'system',
      templateId: template.id,
      trigger: event.trigger || 'grant',
      meta: {
        code,
        role: ctx.role,
        lifetime: ctx.lifetime,
        summary: ctx.summary
      }
    });
  }

  let popup = null;
  if (notifyPopup) {
    try {
      popup = enqueuePopupForCodes([code], {
        id: `grant-${template.id}-${code}-${Date.now().toString(36)}`,
        title: subject,
        heading,
        body: text,
        notes: Array.isArray(notes) ? notes.map(String) : [text]
      });
    } catch (_) {
      popup = null;
    }
  }
  return { mail, popup };
}

function serializeMailForDevice(db, code, vendorID) {
  const mail = ensureMail(db);
  const role = isLicenseCode(code) ? roleOf(db, code) : 'standard';
  const staff = isLicenseCode(code) ? isStaff(db, code) : false;
  const receipts = (mail.receipts && mail.receipts[code]) || {};
  const now = Date.now();
  const messages = (mail.messages || [])
    .filter((m) => m && m.id && mailNotExpired(m, now))
    .filter((m) => mailMatchesDevice(m, { code, vendorID, role, staff }))
    .filter((m) => {
      const receipt = receipts[m.id] || {};
      // Soft-deleted on this device — hide from inbox (admin mail still has the thread).
      return !receipt.deletedAt;
    })
    .map((m) => {
      const receipt = receipts[m.id] || {};
      const replies = messageReplies(m)
        .filter((r) => r && r.id)
        .filter((r) => {
          // Admin / staff replies: visible to all recipients, or only the targeted AS code.
          if (r.admin === true) {
            const target = normalizeCode(r.code);
            return !target || target === code;
          }
          // Staff viewing a request thread: show the requester's replies too.
          if (staff || role === 'admin') {
            const requester = normalizeCode(m.meta && m.meta.requester);
            if (requester && normalizeCode(r.code) === requester) return true;
          }
          // Recipients only see their own replies (admins see all via /admin/mail).
          return normalizeCode(r.code) === code;
        })
        .map((r) => serializeReplyForDevice(r, code));
      return {
        id: m.id,
        subject: m.subject || m.title || '(no subject)',
        body: m.body || '',
        from: m.from || 'AirShare',
        createdAt: m.createdAt || null,
        priority: m.priority || 0,
        url: m.url || null,
        allowReply: m.allowReply !== false,
        kind: m.kind || 'custom',
        templateId: m.templateId || null,
        trigger: m.trigger || null,
        meta: m.meta || null,
        read: Boolean(receipt.readAt),
        readAt: receipt.readAt || null,
        notified: Boolean(receipt.notifiedAt),
        replies
      };
    })
    .sort((a, b) => String(b.createdAt || '').localeCompare(String(a.createdAt || '')));
  const unread = messages.filter((m) => !m.read).length;
  return { messages, unread };
}

// In-app mail inbox for an AS License install
// Joinable custom role groups for the signed-in AS License.
// GET /v1/role-groups
app.get(['/v1/role-groups', '/role-groups'], (req, res) => {
  const code = licenseCodeFrom(req);
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const db = loadDb();
  const mine = new Set(roleGroupsOf(db, code));
  const items = Object.values(roleGroupsCatalog(db))
    .filter((g) => g && g.joinable !== false)
    .map((g) => publicRoleGroup(g, { member: mine.has(g.id) }))
    .sort((a, b) => String(a.name || a.id).localeCompare(String(b.name || b.id)));
  res.json({
    ok: true,
    count: items.length,
    items,
    memberOf: Array.from(mine)
  });
});

app.get(['/v1/mail', '/mail'], (req, res) => {
  const code = licenseCodeFrom(req);
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const vendorID = String(
    req.get('x-airshare-vendor') || req.get('x-as-vendor') || req.query.vendorID || ''
  ).trim();
  const db = loadDb();
  res.type('application/json').json(serializeMailForDevice(db, code, vendorID));
});

app.post(['/v1/mail/:id/read', '/mail/:id/read'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const db = loadDb();
  const mail = ensureMail(db);
  if (!mail.messages.some((m) => m && m.id === id)) {
    return res.status(404).json({ error: 'not_found' });
  }
  if (!mail.receipts[code]) mail.receipts[code] = {};
  const prev = mail.receipts[code][id] || {};
  mail.receipts[code][id] = {
    ...prev,
    readAt: prev.readAt || new Date().toISOString()
  };
  saveDb(db);
  res.json({ ok: true, id, readAt: mail.receipts[code][id].readAt });
});

app.post(['/v1/mail/:id/notified', '/mail/:id/notified'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const db = loadDb();
  const mail = ensureMail(db);
  if (!mail.receipts[code]) mail.receipts[code] = {};
  const prev = mail.receipts[code][id] || {};
  mail.receipts[code][id] = {
    ...prev,
    notifiedAt: prev.notifiedAt || new Date().toISOString()
  };
  saveDb(db);
  res.json({ ok: true, id, notifiedAt: mail.receipts[code][id].notifiedAt });
});

/** Soft-delete a message from this device's inbox (receipt only — thread remains for admin). */
app.delete(['/v1/mail/:id', '/mail/:id'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const vendorID = String(
    req.get('x-airshare-vendor') || req.get('x-as-vendor') || (req.body && req.body.vendorID) || ''
  ).trim();
  const db = loadDb();
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  const role = roleOf(db, code);
  const staff = isStaff(db, code);
  if (!mailMatchesDevice(message, { code, vendorID, role, staff }) || !mailNotExpired(message)) {
    return res.status(404).json({ error: 'not_found' });
  }
  if (!mail.receipts[code]) mail.receipts[code] = {};
  const prev = mail.receipts[code][id] || {};
  const deletedAt = prev.deletedAt || new Date().toISOString();
  mail.receipts[code][id] = {
    ...prev,
    deletedAt,
    readAt: prev.readAt || deletedAt
  };
  saveDb(db);
  res.json({ ok: true, id, deletedAt });
});

/** Users may reply to mail they received — they cannot send to other devices. */
app.post(['/v1/mail/:id/reply', '/mail/:id/reply'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const text = String((req.body && (req.body.body || req.body.reply || req.body.text)) || '').trim();
  if (!text || text.length > 4000) {
    return res.status(400).json({ error: 'invalid_reply', message: 'reply body required (max 4000 chars)' });
  }
  const vendorID = String(
    req.get('x-airshare-vendor') || req.get('x-as-vendor') || (req.body && req.body.vendorID) || ''
  ).trim();
  const db = loadDb();
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  if (message.allowReply === false) {
    return res.status(403).json({ error: 'replies_disabled', message: 'This message does not accept replies' });
  }
  const role = roleOf(db, code);
  if (!mailMatchesDevice(message, { code, vendorID, role, staff: isStaff(db, code) }) || !mailNotExpired(message)) {
    return res.status(404).json({ error: 'not_found' });
  }
  if (!Array.isArray(message.replies)) message.replies = [];
  const reply = {
    id: `reply-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`,
    code,
    body: text,
    createdAt: new Date().toISOString(),
    vendorID: vendorID || null,
    from: code
  };
  message.replies.push(reply);
  const beta = maybeEnrollBetaFromReply(db, code, message, text);
  const staffApply = maybeApplyStaffFromReply(db, code, message, text);
  saveDb(db);
  res.json({
    ok: true,
    reply: serializeReplyForDevice(reply, code),
    messageId: id,
    beta: beta
      ? {
          enrolled: !beta.already,
          already: Boolean(beta.already),
          certAttached: Boolean(beta.cert),
          premium: beta.premium || premiumPayload(db, code)
        }
      : undefined,
    staffApplication: staffApply
      ? {
          applied: !staffApply.already,
          already: Boolean(staffApply.already),
          staff: Boolean(staffApply.staff)
        }
      : undefined
  });
});

/**
 * User support request → AirShare (never another install).
 * Visible to the requester + Administration / AS Staff inboxes.
 */
app.post(['/v1/mail/request', '/mail/request'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const subject = String((req.body && (req.body.subject || req.body.title)) || '').trim();
  const textBody = String((req.body && (req.body.body || req.body.message || req.body.text)) || '').trim();
  if (!subject || !textBody) {
    return res.status(400).json({ error: 'invalid_request', message: 'subject and body required' });
  }
  if (subject.length > 200 || textBody.length > 4000) {
    return res.status(400).json({ error: 'invalid_request', message: 'subject/body too long' });
  }
  const requestedRoles = asStringList(
    req.body && (req.body.roles || req.body.targetRoles || req.body.privileges)
  )
    .map((r) => canonicalizeRole(String(r || '').toLowerCase()))
    .filter((r) => ['standard', 'vip', 'licensed', 'admin'].includes(r));

  const db = loadDb();
  const groupIdRaw = req.body && (req.body.groupId || req.body.roleGroup || req.body.group || req.body.roleGroupId);
  const groupId = groupIdRaw ? sanitizeRoleGroupId(groupIdRaw) : '';
  let group = null;
  if (groupId) {
    group = roleGroupOf(db, groupId);
    if (!group || group.joinable === false) {
      return res.status(404).json({
        error: 'role_group_not_found',
        message: 'That role group is missing or not open for join requests'
      });
    }
    if (roleGroupsOf(db, code).includes(groupId)) {
      return res.status(409).json({
        error: 'already_member',
        message: `Already a member of ${group.name || groupId}`,
        roleGroupId: groupId
      });
    }
  }

  const roleAudience = requestedRoles.length
    ? Array.from(new Set(requestedRoles))
    : (group && Array.isArray(group.approvalRoles) && group.approvalRoles.length
      ? group.approvalRoles.slice()
      : ['admin']);
  const staffAudience = group
    ? group.staffAudience !== false
    : true;
  // Ignore any attempted peer targeting — requests only go to AirShare staff.
  const kind = group ? 'group_join' : 'request';
  const message = enqueueMail(db, {
    subject,
    body: textBody,
    from: code,
    allowReply: true,
    audience: 'targeted',
    codes: [code],
    roles: roleAudience,
    staffAudience,
    kind,
    trigger: group ? 'group_join_request' : 'user_request',
    meta: {
      requester: code,
      peerMessaging: false,
      bugReport: !group,
      joinRequest: Boolean(group),
      roleGroupId: group ? group.id : undefined,
      roleGroupName: group ? (group.name || group.id) : undefined,
      requestedRoles: roleAudience,
      accepted: false
    }
  });
  const bugPremium = group ? null : grantBetaBugReportPremium(db, code);
  saveDb(db);
  res.status(201).json({
    ok: true,
    message: {
      id: message.id,
      subject: message.subject,
      body: message.body,
      from: message.from,
      createdAt: message.createdAt,
      kind: message.kind,
      allowReply: true,
      codes: message.codes,
      roles: message.roles,
      staffAudience: message.staffAudience === true,
      meta: message.meta || null
    },
    roleGroup: group ? publicRoleGroup(group, { member: false }) : undefined,
    betaBugPremium: bugPremium || undefined
  });
});

/** Explicitly reject peer DMs / broadcast compose from devices. */
app.post(['/v1/mail', '/mail', '/v1/mail/send', '/mail/send'], (req, res) => {
  return res.status(403).json({
    error: 'peer_messaging_disabled',
    message: 'Users cannot message other installs. Open a request to AirShare via POST /v1/mail/request, or reply on a thread you received.'
  });
});

/**
 * Administration / AS Staff reply on a thread using their AS License
 * (no separate admin token required).
 */
app.post(['/v1/mail/:id/staff-reply', '/mail/:id/staff-reply'], (req, res) => {
  // Prefer header for staff identity so body.code can mean the user being answered.
  const code = normalizeCode(
    req.get('x-as-code') || req.get('x-unl-code') || (req.body && req.body.staffCode) || ''
  );
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const text = String((req.body && (req.body.body || req.body.reply || req.body.text)) || '').trim();
  if (!text || text.length > 4000) {
    return res.status(400).json({ error: 'invalid_reply', message: 'reply body required (max 4000 chars)' });
  }
  const db = loadDb();
  if (!isMailStaff(db, code)) {
    return res.status(403).json({
      error: 'staff_only',
      message: 'Only Administration and AS Staff can reply as staff'
    });
  }
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  if (!mailNotExpired(message)) return res.status(404).json({ error: 'not_found' });
  // Staff may respond on any non-expired thread (requests + outbound mail).
  if (!Array.isArray(message.replies)) message.replies = [];
  const targetRaw = String(
    (req.body && (req.body.targetCode || req.body.replyTo || req.body.code)) || ''
  ).trim();
  let target = targetRaw ? normalizeCode(targetRaw) : '';
  if (target === code) target = '';
  if (targetRaw && target && !isLicenseCode(target)) {
    return res.status(400).json({ error: 'invalid_code', message: 'target code must be a valid AS License' });
  }
  // Default request / group-join threads to the requester.
  if (!target
      && (message.kind === 'request' || message.kind === 'group_join')
      && message.meta && message.meta.requester) {
    target = normalizeCode(message.meta.requester);
  }
  const staffUsername = sanitizeStaffUsername(
    req.body && (req.body.staffUsername || req.body.username || req.body.name || req.body.staffName)
  );
  const staffLabel = mailStaffLabel(db, code);
  const reply = {
    id: `reply-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`,
    code: target || null,
    body: text,
    createdAt: new Date().toISOString(),
    vendorID: null,
    from: staffUsername ? `${staffLabel} · ${staffUsername}` : staffLabel,
    admin: true,
    staffCode: code,
    staffUsername: staffUsername || null,
    staffRole: roleOf(db, code),
    staff: isStaff(db, code)
  };
  message.replies.push(reply);
  saveDb(db);
  res.json({
    ok: true,
    reply: serializeReplyForDevice(reply, code),
    messageId: id,
    replyCount: messageReplies(message).length
  });
});

/**
 * Accept a group-join mail request — attach the custom role group + feature unlocks.
 * Administration / AS Staff (license header) or admin bearer via /admin/mail/:id/accept-group.
 */
function acceptGroupJoinMessage(db, message, {
  accepterCode = null,
  accepterLabel = 'AirShare',
  replyBody = null,
  notify = true
} = {}) {
  if (!message || message.kind !== 'group_join') {
    const err = new Error('not_group_join');
    err.status = 400;
    throw err;
  }
  const meta = (message.meta && typeof message.meta === 'object') ? message.meta : {};
  if (meta.accepted === true) {
    const err = new Error('already_accepted');
    err.status = 409;
    throw err;
  }
  const groupId = sanitizeRoleGroupId(meta.roleGroupId || meta.groupId || '');
  const group = roleGroupOf(db, groupId);
  if (!group) {
    const err = new Error('role_group_not_found');
    err.status = 404;
    throw err;
  }
  const requester = normalizeCode(meta.requester || (message.codes && message.codes[0]) || message.from || '');
  if (!isLicenseCode(requester)) {
    const err = new Error('invalid_requester');
    err.status = 400;
    throw err;
  }
  const attached = attachRoleGroup(db, requester, groupId, {
    acceptedBy: accepterCode || null,
    source: 'mail_accept'
  });
  message.meta = {
    ...meta,
    accepted: true,
    acceptedAt: new Date().toISOString(),
    acceptedBy: accepterCode || null,
    roleGroupId: group.id,
    roleGroupName: group.name || group.id
  };
  if (!Array.isArray(message.replies)) message.replies = [];
  const featureList = Object.entries(group.features || {})
    .filter(([, v]) => v === true)
    .map(([k]) => k);
  const defaultReply = `Accepted — you’re in ${group.name || group.id}`
    + (featureList.length ? ` (${featureList.join(', ')} unlocked).` : '.');
  const replyText = String(replyBody || defaultReply).trim().slice(0, 4000);
  const reply = {
    id: `reply-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`,
    code: requester,
    body: replyText,
    createdAt: new Date().toISOString(),
    vendorID: null,
    from: accepterLabel || 'AirShare',
    admin: true,
    staffCode: accepterCode || null,
    acceptGroup: true,
    roleGroupId: group.id
  };
  message.replies.push(reply);
  let notification = null;
  if (notify !== false && !attached.already) {
    notification = notifyEntitlementChange(db, requester, { notify: true }, {
      templateId: 'role_group_accepted',
      trigger: 'role_group',
      groupId: group.id,
      groupName: group.name || group.id,
      featureList,
      note: group.description || null
    });
  }
  return {
    requester,
    group,
    attached,
    reply,
    notification,
    entitlements: entitlementBundle(db, requester)
  };
}

app.post(['/v1/mail/:id/accept-group', '/mail/:id/accept-group'], (req, res) => {
  const code = normalizeCode(
    req.get('x-as-code') || req.get('x-unl-code') || (req.body && req.body.staffCode) || ''
  );
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-AS-Code required' });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const db = loadDb();
  if (!isMailStaff(db, code)) {
    return res.status(403).json({
      error: 'staff_only',
      message: 'Only Administration and AS Staff can accept group join requests'
    });
  }
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  if (!mailNotExpired(message)) return res.status(404).json({ error: 'not_found' });
  const staffUsername = sanitizeStaffUsername(
    req.body && (req.body.staffUsername || req.body.username || req.body.name || req.body.staffName)
  );
  const staffLabel = mailStaffLabel(db, code);
  const accepterLabel = staffUsername ? `${staffLabel} · ${staffUsername}` : staffLabel;
  const replyBody = req.body && (req.body.body || req.body.reply || req.body.message || req.body.text);
  let result;
  try {
    result = acceptGroupJoinMessage(db, message, {
      accepterCode: code,
      accepterLabel,
      replyBody: replyBody != null && String(replyBody).trim() ? String(replyBody).trim() : null,
      notify: req.body && req.body.notify === false ? false : true
    });
  } catch (err) {
    const status = err.status || 400;
    return res.status(status).json({
      error: err.message || 'accept_failed',
      message: err.message === 'already_accepted'
        ? 'This join request was already accepted'
        : err.message === 'not_group_join'
          ? 'Not a role-group join request'
          : err.message
    });
  }
  saveDb(db);
  res.json({
    ok: true,
    messageId: id,
    roleGroupId: result.group.id,
    roleGroupName: result.group.name || result.group.id,
    requester: result.requester,
    alreadyMember: Boolean(result.attached.already),
    features: result.group.features || {},
    reply: serializeReplyForDevice(result.reply, code),
    notification: result.notification,
    entitlements: result.entitlements
  });
});

app.post('/admin/mail/:id/accept-group', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const db = loadDb();
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  if (!mailNotExpired(message)) return res.status(404).json({ error: 'not_found' });
  const replyBody = req.body && (req.body.body || req.body.reply || req.body.message || req.body.text);
  let result;
  try {
    result = acceptGroupJoinMessage(db, message, {
      accepterCode: null,
      accepterLabel: 'AirShare',
      replyBody: replyBody != null && String(replyBody).trim() ? String(replyBody).trim() : null,
      notify: req.body && req.body.notify === false ? false : true
    });
  } catch (err) {
    const status = err.status || 400;
    return res.status(status).json({ error: err.message || 'accept_failed' });
  }
  saveDb(db);
  res.json({
    ok: true,
    messageId: id,
    roleGroupId: result.group.id,
    roleGroupName: result.group.name || result.group.id,
    requester: result.requester,
    alreadyMember: Boolean(result.attached.already),
    features: result.group.features || {},
    reply: result.reply,
    notification: result.notification,
    entitlements: result.entitlements
  });
});

app.get('/admin/mail', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const mail = ensureMail(db);
  const messages = (mail.messages || []).map((m) => ({
    ...m,
    replyCount: messageReplies(m).length,
    replies: messageReplies(m)
  }));
  res.json({
    ok: true,
    count: messages.length,
    messages
  });
});

app.get('/admin/mail/templates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const sample = { role: 'vip', roleLabel: 'VIP', lifetime: true, summary: '3 days', note: null };
  const templates = Object.values(MAIL_TEMPLATES).map((t) => ({
    id: t.id,
    kind: t.kind,
    subject: renderTemplateField(t.subject, sample),
    heading: renderTemplateField(t.heading, sample),
    body: renderTemplateField(t.body, sample),
    notes: renderTemplateField(t.notes, sample),
    allowReply: t.allowReply !== false
  }));
  res.json({ ok: true, templates });
});

app.get('/admin/mail/:id', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const id = String(req.params.id || '').trim();
  const db = loadDb();
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  res.json({
    ok: true,
    message: {
      ...message,
      replyCount: messageReplies(message).length,
      replies: messageReplies(message)
    }
  });
});

/**
 * Admin reply on a thread. Optional `code` targets one AS License install;
 * omit `code` to show the reply to every recipient of the original mail.
 */
app.post('/admin/mail/:id/reply', (req, res) => {
  if (!authAdmin(req)) {
    return res.status(401).json({
      error: 'unauthorized',
      message: 'Admin token required — only admins can reply on mail threads'
    });
  }
  const id = String(req.params.id || '').trim();
  if (!id) return res.status(400).json({ error: 'invalid_id' });
  const text = String((req.body && (req.body.body || req.body.reply || req.body.text)) || '').trim();
  if (!text || text.length > 4000) {
    return res.status(400).json({ error: 'invalid_reply', message: 'reply body required (max 4000 chars)' });
  }
  const targetRaw = String((req.body && (req.body.code || req.body.targetCode || '')) || '').trim();
  const target = targetRaw ? normalizeCode(targetRaw) : '';
  if (targetRaw && !isLicenseCode(target)) {
    return res.status(400).json({ error: 'invalid_code', message: 'target code must be a valid AS License' });
  }
  const db = loadDb();
  const mail = ensureMail(db);
  const message = (mail.messages || []).find((m) => m && m.id === id);
  if (!message) return res.status(404).json({ error: 'not_found' });
  if (!Array.isArray(message.replies)) message.replies = [];
  const reply = {
    id: `reply-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`,
    code: target || null,
    body: text,
    createdAt: new Date().toISOString(),
    vendorID: null,
    from: String((req.body && req.body.from) || 'AirShare').trim() || 'AirShare',
    admin: true
  };
  message.replies.push(reply);
  saveDb(db);
  res.json({
    ok: true,
    reply,
    messageId: id,
    replyCount: messageReplies(message).length
  });
});

/** Admin-only: send mail to all / codes / vendors / roles (optional templateId + companion popup). */
app.post('/admin/mail', (req, res) => {
  if (!authAdmin(req)) {
    return res.status(401).json({
      error: 'unauthorized',
      message: 'Admin token required — only admins can send mail to devices'
    });
  }
  const body = req.body || {};
  const db = loadDb();
  const template = body.templateId ? MAIL_TEMPLATES[String(body.templateId)] : null;
  const ctx = {
    role: body.role || 'vip',
    roleLabel: roleLabel(body.role || 'vip'),
    lifetime: body.lifetime === true,
    summary: body.summary || null,
    note: body.note || null
  };
  let subject = String(body.subject || body.title || '').trim();
  let text = String(body.body || '').trim();
  if (template) {
    if (!subject) subject = String(renderTemplateField(template.subject, ctx) || '');
    if (!text) text = String(renderTemplateField(template.body, ctx) || '');
  }
  if (!subject || !text) {
    return res.status(400).json({ error: 'invalid_mail', message: 'subject and body required (or templateId)' });
  }
  const codes = asStringList(body.codes || body.targetCodes || body.asCodes)
    .map(normalizeCode)
    .filter(isLicenseCode);
  const vendorIDs = asStringList(body.vendorIDs || body.vendors || body.devices);
  const roles = asStringList(body.roles || body.privileges).map((r) => r.toLowerCase());
  const message = enqueueMail(db, {
    id: body.id,
    subject,
    body: text,
    from: body.from || 'AirShare',
    priority: body.priority,
    url: body.url || null,
    expiresAt: body.expiresAt || null,
    allowReply: body.allowReply !== false,
    audience: body.audience,
    codes,
    vendorIDs,
    roles,
    kind: body.kind || (template && template.kind) || 'custom',
    templateId: template ? template.id : (body.templateId || null),
    trigger: body.trigger || 'admin',
    meta: body.meta || null
  });
  let popup = null;
  if (body.popup === true || body.withPopup === true) {
    try {
      popup = enqueuePopupForCodes(
        codes.length ? codes : [],
        {
          id: body.popupId,
          title: subject,
          heading: template ? String(renderTemplateField(template.heading, ctx) || subject) : subject,
          body: text,
          notes: template ? renderTemplateField(template.notes, ctx) : [text]
        }
      );
      // Broadcast popup when no code targets (everyone).
      if (!codes.length && !vendorIDs.length && !roles.length) {
        const feed = loadPopups();
        const popups = Array.isArray(feed.popups) ? feed.popups.slice() : [];
        const broadcast = {
          id: (popup && popup.id) || `popup-${Date.now().toString(36)}`,
          title: subject,
          heading: subject,
          body: text,
          notes: Array.isArray(template ? renderTemplateField(template.notes, ctx) : [text])
            ? (template ? renderTemplateField(template.notes, ctx) : [text])
            : [text],
          audience: 'all',
          createdAt: new Date().toISOString()
        };
        delete broadcast.codes;
        popups.unshift(broadcast);
        savePopups({ updatedAt: new Date().toISOString(), popups });
        popup = broadcast;
      }
    } catch (_) {
      popup = null;
    }
  }
  saveDb(db);
  res.json({
    ok: true,
    message,
    popup,
    total: ensureMail(db).messages.length
  });
});

// App update feed — Settings → Check for Updates
app.get('/updates', (req, res) => {
  const payload = loadUpdates();
  const code = licenseCodeFrom(req);
  if (isLicenseCode(code)) {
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
    html_url: 'https://airshare.lol/updates',
    url: 'https://airshare.lol/updates',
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
    ...entitlementBundle(db, code)
  };
}

// First launch after mint — register AS License code as a new install (idempotent).
// POST /v1/register  { code, vendorID, deviceModel, … }
app.post(['/v1/register', '/register'], (req, res) => {
  const body = req.body || {};
  const code = licenseCodeFrom(req, body);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const existed = Boolean(db.installs[code] && db.installs[code].registeredAt);
  const sight = upsertInstall(db, code, body, req);
  if (!db.installs[code].registeredAt) {
    db.installs[code].registeredAt = db.installs[code].firstSeenAt || new Date().toISOString();
  }
  if (body.mintedAt) db.installs[code].mintedAt = String(body.mintedAt);
  db.installs[code].status = 'registered';
  appendEvent(db, code, {
    kind: existed ? 'register' : 'mint',
    message: existed
      ? `Re-registered install${sight.deviceModel ? ` · ${sight.deviceModel}` : ''}`
      : `Minted / first registration${sight.deviceModel ? ` · ${sight.deviceModel}` : ''}`,
    ip: sight.ip,
    deviceModel: sight.deviceModel,
    meta: {
      phase: 'register',
      firstRegistration: !existed,
      version: body.version || null,
      build: body.build || null,
      integrityHash: db.installs[code].integrityHash || null,
      brand: db.installs[code].brand || null
    }
  });
  // Idempotent — existing installs without the flag still get welcome + staff recruitment once.
  sendOnboardingMails(db, code);
  saveDb(db);
  res.json(installResponse(db, code, {
    registered: true,
    firstRegistration: !existed,
    tamperSuspected: Boolean(db.installs[code].tamperSuspected),
    integrityHash: db.installs[code].integrityHash || null
  }));
});

// Heartbeat from every sideloaded install (census + device meta).
// POST /v1/heartbeat  { code, vendorID, deviceModel, systemVersion, locale, timezone, bundleID, version, build }
app.post(['/v1/heartbeat', '/heartbeat'], (req, res) => {
  const body = req.body || {};
  const code = licenseCodeFrom(req, body);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const existed = Boolean(db.installs[code] && db.installs[code].registeredAt);
  const sight = upsertInstall(db, code, body, req);
  // Heartbeat also registers if the first /v1/register never landed (offline launch).
  if (!db.installs[code].registeredAt) {
    db.installs[code].registeredAt = db.installs[code].firstSeenAt || new Date().toISOString();
    db.installs[code].status = 'registered';
  }
  if (body.mintedAt) db.installs[code].mintedAt = String(body.mintedAt);
  const hbDecision = shouldLogHeartbeat(db, code, {
    ip: sight.ip,
    deviceModel: sight.deviceModel,
    version: body.version || null
  });
  if (hbDecision.log) {
    const reasonBit = hbDecision.reason && hbDecision.reason !== 'interval' && hbDecision.reason !== 'first'
      ? ` · ${hbDecision.reason} change`
      : '';
    appendEvent(db, code, {
      kind: 'heartbeat',
      message: `Heartbeat${body.version ? ` · v${body.version}` : ''}${reasonBit}`,
      ip: sight.ip,
      deviceModel: sight.deviceModel,
      meta: {
        phase: 'heartbeat',
        reason: hbDecision.reason,
        version: body.version || null,
        systemVersion: body.systemVersion || null,
        integrityHash: db.installs[code].integrityHash || null,
        brand: db.installs[code].brand || null
      }
    });
  }
  sendOnboardingMails(db, code);
  saveDb(db);
  res.json(installResponse(db, code, {
    registered: true,
    firstRegistration: !existed,
    tamperSuspected: Boolean(db.installs[code].tamperSuspected),
    integrityHash: db.installs[code].integrityHash || null
  }));
});

// Bind Apple ID email to this AS License install (no password — admin tracking only).
// POST /v1/appleid  { code, email, appleName?, firstName?, lastName? }
app.post(['/v1/appleid', '/appleid'], (req, res) => {
  const body = req.body || {};
  const code = licenseCodeFrom(req, body);
  const email = normalizeEmail(body.email);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  if (!isEmail(email)) return res.status(400).json({ error: 'invalid_email' });

  const firstName = String(body.firstName || '').trim();
  const lastName = String(body.lastName || '').trim();
  const appleName = String(body.appleName || body.fullName || body.name || '')
    .trim() || [firstName, lastName].filter(Boolean).join(' ');

  const db = loadDb();
  if (!db.appleIds) db.appleIds = {};
  const prev = db.appleIds[email] || {};
  const now = new Date().toISOString();
  db.appleIds[email] = {
    email,
    code,
    name: appleName || prev.name || null,
    appleName: appleName || prev.appleName || null,
    fullName: appleName || prev.fullName || null,
    firstName: firstName || prev.firstName || null,
    lastName: lastName || prev.lastName || null,
    boundAt: prev.boundAt && prev.code === code ? prev.boundAt : now,
    lastSeenAt: now,
    previousCodes: Array.from(new Set([...(prev.previousCodes || []), prev.code].filter(Boolean)))
      .filter((c) => c !== code)
  };
  // Keep install row warm when Apple ID attaches; ensure registered if login beat register.
  let sight = { ip: clientIP(req), deviceModel: null };
  if (!db.installs[code]) {
    sight = upsertInstall(db, code, { version: body.version || null }, req);
  } else {
    rememberIP(db.installs[code], sight.ip);
    sight.deviceModel = db.installs[code].deviceModel || null;
  }
  if (!db.installs[code].registeredAt) {
    db.installs[code].registeredAt = db.installs[code].firstSeenAt || now;
    db.installs[code].status = 'registered';
  }
  db.installs[code].lastSeenAt = now;
  db.installs[code].lastAppleID = email;
  db.installs[code].lastAppleIDName = appleName || db.installs[code].lastAppleIDName || null;
  db.installs[code].appleName = appleName || db.installs[code].appleName || null;
  db.installs[code].status = 'linked';
  appendEvent(db, code, {
    kind: 'appleid',
    message: appleName
      ? `Apple ID linked · ${appleName} <${email}>`
      : `Apple ID linked · ${email}`,
    ip: sight.ip,
    deviceModel: sight.deviceModel,
    meta: {
      email,
      appleName: appleName || null,
      firstName: firstName || null,
      lastName: lastName || null
    }
  });
  saveDb(db);
  res.json({
    ok: true,
    email,
    appleName: appleName || null,
    code,
    linked: true,
    role: roleOf(db, code),
    ...entitlementBundle(db, code)
  });
});

// Premium / privileged installs pull admin-attached certificates.
// GET /v1/certificates  header X-AS-Code (X-UnL-Code still accepted)
app.get(['/v1/certificates', '/certificates'], (req, res) => {
  const code = licenseCodeFrom(req);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const entitlements = entitlementsPayload(db, code);
  if (entitlements.banned) {
    return res.status(403).json({
      error: 'banned',
      message: entitlements.banReason || 'This AS License code is banned',
      role: roleOf(db, code),
      ...entitlementBundle(db, code)
    });
  }
  if (!entitlements.features.certificates || !premiumOf(db, code)) {
    return res.status(403).json({
      error: 'premium_required',
      message: 'Certificates sync requires vip, licensed, admin, an active premium grant, or certificates feature flag',
      role: roleOf(db, code),
      ...entitlementBundle(db, code)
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
    ...entitlementBundle(db, code)
  });
});

// Homepages — Node-rendered from public/www/*.js (no static .html).
const airshareSite = require('./public/www/site');
const airshareDecrypt = require('./public/www/decrypt');
const decryptTeamSite = require('./public/www/decryptTeam');
const WWW_DIR = path.join(__dirname, 'public', 'www');
// Logo / favicon for Decrypt.team (and shared assets).
app.use('/assets', express.static(WWW_DIR, {
  index: false,
  maxAge: '1h',
  setHeaders(res, filePath) {
    // Logo iterates often — keep cache short so transparent PNG updates show up.
    if (/\.png$/i.test(filePath)) res.setHeader('Cache-Control', 'public, max-age=3600, must-revalidate');
  }
}));

function requestHost(req) {
  const raw = String(req.headers['x-forwarded-host'] || req.headers.host || '')
    .split(',')[0]
    .trim()
    .toLowerCase();
  return raw.replace(/:\d+$/, '');
}

function isDecryptTeamHost(req) {
  const host = requestHost(req);
  return host === 'decrypt.team'
    || host === 'www.decrypt.team'
    || host.endsWith('.decrypt.team');
}

// Collapse Apache ProxyPassMatch oddities like "//" before routing.
app.use((req, _res, next) => {
  if (typeof req.url === 'string' && req.url.startsWith('//')) {
    req.url = '/' + req.url.replace(/^\/+/, '');
  }
  next();
});
app.get(['/', '/index', '/index.html'], (req, res) => {
  // decrypt.team → Decrypt.team landing; airshare.lol (and everything else) → AirShare.
  if (isDecryptTeamHost(req)) {
    return res.type('html').send(decryptTeamSite.render());
  }
  res.type('html').send(airshareSite.render());
});
// Explicit Decrypt.team landing (works on airshare.lol too while DNS is settling).
app.get(['/team', '/team/', '/decrypt-team', '/decrypt-team/'], (_req, res) => {
  res.type('html').send(decryptTeamSite.render());
});
app.get([
  '/decrypt',
  '/decrypt/',
  '/decrypt/index.html',
  // Already proxied by Apache (/v1) — works before /decrypt ProxyPass is added on the VPS.
  '/v1/decrypt',
  '/v1/decrypt/',
  '/v1/decrypt/index.html',
  // /panel is already proxied on the live vhost.
  '/panel/decrypt',
  '/panel/decrypt/',
  '/panel/decrypt/index.html'
], (req, res) => {
  res.type('html').send(airshareDecrypt.render({ decryptTeam: isDecryptTeamHost(req) }));
});

// Web admin panel — must be registered before the bare `/:code` license catch-all.
const PANEL_DIR = path.join(__dirname, 'public', 'panel');
app.use('/panel', express.static(PANEL_DIR, { index: 'index.html' }));
app.get(['/panel', '/panel/'], (_req, res) => {
  res.sendFile(path.join(PANEL_DIR, 'index.html'));
});

// App lookup: GET /license/AS-xxxxx-xxx-xx (legacy UnL-… still works).
app.get('/license/:code', (req, res) => {
  return sendLicenseLookup(res, req.params.code);
});
app.get('/:code', (req, res, next) => {
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return next();
  return sendLicenseLookup(res, code);
});

function sendLicenseLookup(res, rawCode) {
  const code = normalizeCode(rawCode);
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'Expected AS-xxxxx-xxx-xx (or legacy UnL-…)' });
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
      ...entitlementBundle(db, code)
    });
  }
  return res.status(200).json({
    code,
    role: row.role,
    privilege: row.role,
    note: row.note || null,
    assigned: true,
    updatedAt: row.updatedAt || null,
    ...entitlementBundle(db, code)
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
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  res.json(installSummary(loadDb(), code));
});

app.get('/admin/users/:code/logs', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  const kind = String(req.query.kind || '').trim().toLowerCase();
  let events = Array.isArray(db.events && db.events[code]) ? db.events[code] : [];
  if (kind && kind !== 'all') {
    events = events.filter((e) => String(e.kind || '').toLowerCase() === kind);
  }
  res.json({
    code,
    count: events.length,
    events,
    logs: events
  });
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
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code' });
  }
  const body = req.body || {};
  const rawRole = String(body.role || body.privilege || '').toLowerCase();
  const staffTouched = body.staff != null;
  const roleTouched = Boolean(rawRole);
  if (!roleTouched && !staffTouched
      && body.premium == null && body.lifetime == null && body.amount == null
      && body.unit == null && body.duration == null && body.expiresAt == null
      && body.days == null && body.hours == null && body.minutes == null
      && body.weeks == null && body.months == null && body.years == null
      && body.note == null) {
    return res.status(400).json({
      error: 'invalid_update',
      message: 'Provide role, staff, note, and/or premium fields'
    });
  }
  if (roleTouched && !ALLOWED.has(rawRole)) {
    return res.status(400).json({
      error: 'invalid_role',
      allowed: Array.from(ALLOWED)
    });
  }
  const db = loadDb();
  const prev = db.licenses[code] || {};
  const role = roleTouched ? canonicalizeRole(rawRole) : (prev.role || 'standard');
  const note = body.note != null
    ? String(body.note)
    : (rawRole === 'administration' || rawRole === 'administrator' ? 'Administration' : (prev.note || null));
  let next = {
    ...prev,
    role,
    note,
    updatedAt: new Date().toISOString()
  };
  // AS Staff stacks on whatever role is current — not VIP / premium.
  if (staffTouched) {
    next.staff = body.staff === true || body.staff === 'true' || body.staff === 1;
  } else if (prev.staff != null) {
    next.staff = prev.staff === true;
  }
  // Optional timed / lifetime premium in the same call.
  const wantsPremiumGrant = body.premium != null
    || body.lifetime != null
    || body.amount != null
    || body.unit != null
    || body.duration != null
    || body.expiresAt != null
    || body.days != null
    || body.hours != null
    || body.minutes != null
    || body.weeks != null
    || body.months != null
    || body.years != null;
  if (wantsPremiumGrant) {
    try {
      next = applyPremiumGrant(next, parsePremiumGrant(body));
      next.role = role;
      next.note = note;
      if (staffTouched) next.staff = body.staff === true || body.staff === 'true' || body.staff === 1;
      else if (prev.staff != null) next.staff = prev.staff === true;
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
  if (roleTouched || staffTouched) {
    appendEvent(db, code, {
      kind: roleTouched ? 'role' : 'staff',
      message: [
        roleTouched ? `Role set to ${role}` : null,
        staffTouched ? (next.staff ? 'AS Staff enabled' : 'AS Staff removed') : null,
        note && roleTouched ? `· ${note}` : null
      ].filter(Boolean).join(' '),
      ip: clientIP(req),
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: { role, note, staff: next.staff === true, premiumTouched: wantsPremiumGrant }
    });
  }
  const notifications = [];
  if (roleTouched && prev.role !== role) {
    notifications.push(notifyEntitlementChange(db, code, body, {
      templateId: 'role_changed',
      trigger: 'role',
      role,
      note
    }));
  }
  if (wantsPremiumGrant) {
    const premium = premiumPayload(db, code);
    appendEvent(db, code, {
      kind: 'premium',
      message: premium.premiumLifetime
        ? 'Premium · lifetime'
        : premium.premium
          ? `Premium granted · ${premium.remainingSeconds || 0}s remaining`
          : 'Premium revoked',
      ip: clientIP(req),
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: premium
    });
    notifications.push(notifyEntitlementChange(db, code, body, {
      templateId: premium.premium ? 'premium_granted' : 'premium_revoked',
      trigger: 'grant',
      role,
      lifetime: premium.premiumLifetime,
      summary: formatPremiumSummary(premium),
      premium
    }));
  }
  if (staffTouched && Boolean(prev.staff) !== Boolean(next.staff)) {
    notifications.push(notifyEntitlementChange(db, code, body, {
      templateId: next.staff ? 'staff_enabled' : 'staff_removed',
      trigger: 'staff',
      role,
      note,
      staff: next.staff === true
    }));
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    role,
    note,
    privilege: role,
    staff: next.staff === true,
    notifications: notifications.filter((n) => n && (n.mail || n.popup)),
    ...entitlementBundle(db, code)
  });
});

// Grant / extend / revoke timed premium for an AS License code (admin → others or self).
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
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  try {
    grantPremiumToCode(db, code, req.body || {});
  } catch (err) {
    return res.status(400).json({
      error: err.message || 'invalid_premium',
      units: ['minutes', 'hours', 'days', 'weeks', 'months', 'years', 'lifetime']
    });
  }
  const premium = premiumPayload(db, code);
  appendEvent(db, code, {
    kind: 'premium',
    message: premium.premiumLifetime
      ? 'Premium · lifetime'
      : premium.premium
        ? `Premium granted · ${premium.remainingSeconds || 0}s remaining`
        : 'Premium revoked',
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: { ...(req.body || {}), ...premium }
  });
  const notification = notifyEntitlementChange(db, code, req.body || {}, {
    templateId: premium.premium ? 'premium_granted' : 'premium_revoked',
    trigger: 'grant',
    lifetime: premium.premiumLifetime,
    summary: formatPremiumSummary(premium),
    premium
  });
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    notification,
    ...entitlementBundle(db, code)
  });
});

// Same grant by AS License code **or** bound Apple ID email (admin → anyone including self).
// PUT /admin/premium  { code|email, amount, unit } | { lifetime: true } | { premium: false }
// Optional: notify / notifyMail / notifyPopup → popup defaults on; mail off unless notifyMail/mail true
app.put('/admin/premium', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const code = resolveCodeFromBody(db, req.body || {});
  if (!code || !isLicenseCode(code)) {
    return res.status(400).json({
      error: 'invalid_target',
      message: 'Provide an AS License code or a previously bound Apple ID email'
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
  const premium = premiumPayload(db, code);
  appendEvent(db, code, {
    kind: 'premium',
    message: premium.premiumLifetime
      ? 'Premium · lifetime'
      : premium.premium
        ? `Premium granted · ${premium.remainingSeconds || 0}s remaining`
        : 'Premium revoked',
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: { ...(req.body || {}), ...premium }
  });
  const notification = notifyEntitlementChange(db, code, req.body || {}, {
    templateId: premium.premium ? 'premium_granted' : 'premium_revoked',
    trigger: 'grant',
    lifetime: premium.premiumLifetime,
    summary: formatPremiumSummary(premium),
    premium
  });
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    notification,
    ...entitlementBundle(db, code)
  });
});

/** Permanently wipe an AS License install (census row + role + Apple IDs + certs + jobs). */
function deleteAccount(db, rawCode) {
  const code = normalizeCode(rawCode);
  if (!isLicenseCode(code)) {
    return { ok: false, error: 'invalid_code', message: 'Expected AS-xxxxx-xxx-xx (or legacy UnL-…)' };
  }
  const removed = {
    install: Boolean(db.installs && db.installs[code]),
    license: Boolean(db.licenses && db.licenses[code]),
    sighting: Boolean(db.sightings && db.sightings[code]),
    certificates: Array.isArray(db.certificates && db.certificates[code])
      ? db.certificates[code].length
      : 0,
    events: Array.isArray(db.events && db.events[code]) ? db.events[code].length : 0,
    appleIds: 0,
    jobs: 0,
    mailReceipts: Boolean(db.mail && db.mail.receipts && db.mail.receipts[code])
  };

  if (db.installs) delete db.installs[code];
  if (db.licenses) delete db.licenses[code];
  if (db.sightings) delete db.sightings[code];
  if (db.certificates) delete db.certificates[code];
  if (db.events) delete db.events[code];

  for (const [email, row] of Object.entries(db.appleIds || {})) {
    if (row && normalizeCode(row.code) === code) {
      delete db.appleIds[email];
      removed.appleIds += 1;
    }
  }

  for (const [id, job] of Object.entries(db.jobs || {})) {
    if (job && normalizeCode(job.code) === code) {
      delete db.jobs[id];
      removed.jobs += 1;
    }
  }

  const mail = ensureMail(db);
  if (mail.receipts && mail.receipts[code]) {
    delete mail.receipts[code];
  }
  // Drop 1:1 / targeted threads that only addressed this install.
  mail.messages = (mail.messages || []).filter((msg) => {
    if (!msg || typeof msg !== 'object') return false;
    const from = normalizeCode(msg.fromCode || msg.from || '');
    const to = normalizeCode(msg.toCode || msg.to || '');
    if (from === code || to === code) return false;
    const audience = mailAudience(msg);
    if (audience.codes.length === 1 && audience.codes[0] === code && !audience.roles.length && !audience.staffAudience) {
      return false;
    }
    if (audience.codes.includes(code)) {
      msg.codes = audience.codes.filter((c) => c !== code);
      msg.targetCodes = msg.codes;
    }
    return true;
  });

  const hadAnything = removed.install
    || removed.license
    || removed.sighting
    || removed.certificates > 0
    || removed.events > 0
    || removed.appleIds > 0
    || removed.jobs > 0
    || removed.mailReceipts;

  return { ok: true, code, deleted: hadAnything, removed };
}

app.delete(['/admin/licenses/:code', '/admin/users/:code'], (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const result = deleteAccount(db, req.params.code);
  if (!result.ok) {
    return res.status(400).json({ error: result.error, message: result.message });
  }
  saveDb(db);
  res.json(result);
});

/** Shared beta certificate template — copied onto installs that reply YES to the beta invite. */
app.get('/admin/beta-certificate', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const cert = db.betaCertificate || null;
  if (!cert) return res.json({ ok: true, certificate: null });
  res.json({
    ok: true,
    certificate: {
      displayName: cert.displayName || 'AirShare Beta Certificate',
      locked: cert.locked !== false,
      hasP12: Boolean(cert.p12Base64),
      hasProfile: Boolean(cert.profileBase64),
      updatedAt: cert.updatedAt || null
    }
  });
});

app.put('/admin/beta-certificate', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const p12Base64 = String(body.p12Base64 || body.p12 || '').trim();
  if (!p12Base64) return res.status(400).json({ error: 'missing_p12' });
  const db = loadDb();
  db.betaCertificate = {
    displayName: String(body.displayName || body.name || 'AirShare Beta Certificate').trim(),
    p12Base64,
    profileBase64: body.profileBase64 != null
      ? String(body.profileBase64)
      : body.profile != null ? String(body.profile) : null,
    password: body.password != null ? String(body.password) : '',
    locked: body.locked !== false,
    updatedAt: new Date().toISOString()
  };
  saveDb(db);
  res.json({
    ok: true,
    certificate: {
      displayName: db.betaCertificate.displayName,
      locked: db.betaCertificate.locked,
      hasP12: true,
      hasProfile: Boolean(db.betaCertificate.profileBase64),
      updatedAt: db.betaCertificate.updatedAt
    }
  });
});

// Attach a signing certificate to an AS License install (premium users pull via /v1/certificates).
// PUT /admin/licenses/:code/certificates
// Body: { displayName, p12Base64, profileBase64?, password, locked? }
app.put('/admin/licenses/:code/certificates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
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
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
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
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  recordSighting(db, code, {
    userAgent: req.get('user-agent'),
    version: req.body?.version || null
  });
  saveDb(db);
  res.json({ ok: true });
});

// Feature catalog + role defaults (no device/seat limits — one AS License per sideload).
// GET /admin/features
app.get('/admin/features', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  res.json({
    ok: true,
    keys: FEATURE_KEYS.slice(),
    defaultsByRole: DEFAULT_FEATURES_BY_ROLE
  });
});

// Retention + activity metrics for the operator console.
// GET /admin/metrics/retention
app.get('/admin/metrics/retention', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  res.json({ ok: true, ...retentionMetrics(db) });
});

// Ban / unban an AS License code (kills premium + feature entitlements; install row stays for audit).
// PUT /admin/licenses/:code/ban  { "banned": true, "reason": "abuse" }
// PUT /admin/licenses/:code/ban  { "banned": false }
app.put('/admin/licenses/:code/ban', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const body = req.body || {};
  const banned = body.banned === true || body.ban === true
    || String(body.action || '').toLowerCase() === 'ban';
  const unban = body.banned === false || body.ban === false
    || String(body.action || '').toLowerCase() === 'unban';
  if (!banned && !unban) {
    return res.status(400).json({
      error: 'invalid_ban',
      message: 'Provide { "banned": true|false } or { "action": "ban"|"unban" }'
    });
  }
  const db = loadDb();
  const prev = db.licenses[code] || { role: 'standard', note: null };
  const next = { ...prev, updatedAt: new Date().toISOString() };
  if (banned) {
    next.banned = true;
    next.bannedAt = new Date().toISOString();
    next.banReason = body.reason != null
      ? String(body.reason)
      : (body.banReason != null ? String(body.banReason) : (prev.banReason || null));
  } else {
    next.banned = false;
    next.bannedAt = null;
    next.banReason = null;
    next.unbannedAt = new Date().toISOString();
  }
  db.licenses[code] = next;
  appendEvent(db, code, {
    kind: 'ban',
    message: banned
      ? `Banned${next.banReason ? ` · ${next.banReason}` : ''}`
      : 'Unbanned',
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: {
      banned: Boolean(next.banned),
      banReason: next.banReason || null
    }
  });
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    ...entitlementBundle(db, code)
  });
});

// Per-code feature overrides (merge). Pass { "reset": true } to clear overrides.
// PUT /admin/licenses/:code/features  { "features": { "decrypt": false, "sign": true } }
app.put('/admin/licenses/:code/features', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const body = req.body || {};
  const db = loadDb();
  const prev = db.licenses[code] || { role: 'standard', note: null };
  const prevOverrides = featureOverridesOf(db, code);
  const reset = body.reset === true || body.clear === true;
  const next = { ...prev, updatedAt: new Date().toISOString() };
  let patch = null;
  if (reset) {
    delete next.features;
  } else {
    patch = sanitizeFeaturePatch(body);
    if (Object.keys(patch).length === 0) {
      return res.status(400).json({
        error: 'invalid_features',
        message: 'Provide boolean feature overrides or { "reset": true }',
        keys: FEATURE_KEYS.slice()
      });
    }
    const blocked = lockedEnableAttempts(db, code, patch);
    if (blocked.length) {
      return res.status(409).json({
        error: 'feature_locked_by_policy',
        message: 'Active kill-switch packs are server-authoritative; locked features cannot be re-enabled by overrides',
        locked: blocked,
        policyLocks: policyLocksOf(db, code),
        ...entitlementBundle(db, code)
      });
    }
    next.features = { ...prevOverrides, ...patch };
  }
  db.licenses[code] = next;
  const entitlements = entitlementsPayload(db, code);
  const nextOverrides = entitlements.featureOverrides;
  const diff = reset
    ? Object.fromEntries(Object.keys(prevOverrides).map((k) => [k, null]))
    : featureOverrideDiff(prevOverrides, nextOverrides);
  const message = formatFeatureDiffMessage(diff, { reset });
  // Skip no-op toggles (same value already set) so the terminal stays readable.
  if (message) {
    appendEvent(db, code, {
      kind: 'features',
      message,
      ip: clientIP(req),
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: {
        diff,
        patch: patch || undefined,
        reset: reset || undefined,
        overrides: nextOverrides,
        policyLocks: entitlements.policyLocks
      }
    });
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    changed: Boolean(message),
    ...entitlementBundle(db, code)
  });
});

// Hard revoke: clear timed premium and optionally ban / reset role to standard.
// PUT /admin/licenses/:code/revoke  { "premium": true, "ban": true, "reason": "...", "clearRole": true }
app.put('/admin/licenses/:code/revoke', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const body = req.body || {};
  const db = loadDb();
  const prev = db.licenses[code] || { role: 'standard', note: null };
  let next = { ...prev, updatedAt: new Date().toISOString() };

  const touchPremium = body.premium !== false; // default: revoke premium
  if (touchPremium) {
    next = applyPremiumGrant(next, { kind: 'revoke' });
    next.updatedAt = new Date().toISOString();
  }
  if (body.clearRole === true || body.role === 'standard') {
    next.role = 'standard';
  }
  if (body.ban === true || body.banned === true) {
    next.banned = true;
    next.bannedAt = new Date().toISOString();
    next.banReason = body.reason != null
      ? String(body.reason)
      : (body.banReason != null ? String(body.banReason) : (prev.banReason || 'revoked'));
  }
  if (body.clearFeatures === true) {
    delete next.features;
  }
  db.licenses[code] = next;
  appendEvent(db, code, {
    kind: 'revoke',
    message: [
      touchPremium ? 'Premium cleared' : null,
      next.banned ? `Banned${next.banReason ? ` · ${next.banReason}` : ''}` : null,
      (body.clearRole === true || body.role === 'standard') ? 'Role → standard' : null
    ].filter(Boolean).join(' · ') || 'Revoked',
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: {
      premiumCleared: touchPremium,
      banned: Boolean(next.banned),
      role: next.role || 'standard'
    }
  });
  saveDb(db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    ...entitlementBundle(db, code)
  });
});

// ─── Platform: people / grants / policies / jobs / funnel / bulk features ───

app.get('/admin/people', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  res.json({ ok: true, ...clusterPeople(db) });
});

app.get('/admin/metrics/funnel', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  res.json({ ok: true, ...funnelMetrics(db) });
});

app.get('/admin/policies', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const now = Date.now();
  const items = Object.values(db.policies || {})
    .map((p) => ({
      ...p,
      live: policyIsLive(p, now),
      expired: Boolean(p.expiresAt && new Date(p.expiresAt).getTime() <= now)
    }))
    .sort((a, b) =>
      String(b.updatedAt || '').localeCompare(String(a.updatedAt || ''))
    );
  res.json({ ok: true, count: items.length, items, keys: FEATURE_KEYS.slice() });
});


// Custom role groups — membership unlocks features via resolveFeatures.
// GET /admin/role-groups
app.get('/admin/role-groups', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const items = Object.values(roleGroupsCatalog(db)).sort((a, b) =>
    String(b.updatedAt || '').localeCompare(String(a.updatedAt || ''))
  );
  res.json({ ok: true, count: items.length, items, keys: FEATURE_KEYS.slice() });
});

// PUT /admin/role-groups  { id, name, description?, features, joinable?, approvalRoles?, staffAudience? }
// PUT /admin/role-groups/:id
app.put(['/admin/role-groups', '/admin/role-groups/:id'], (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const body = { ...(req.body || {}) };
  if (req.params.id) body.id = req.params.id;
  let group;
  try {
    group = sanitizeRoleGroupBody(body, roleGroupsCatalog(db)[sanitizeRoleGroupId(body.id)] || null);
  } catch (err) {
    return res.status(400).json({ error: err.message || 'invalid_role_group', keys: FEATURE_KEYS.slice() });
  }
  if (!db.roleGroups || typeof db.roleGroups !== 'object') db.roleGroups = {};
  db.roleGroups[group.id] = group;
  saveDb(db);
  res.json({ ok: true, roleGroup: group, count: Object.keys(db.roleGroups).length });
});

app.delete('/admin/role-groups/:id', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const id = sanitizeRoleGroupId(req.params.id);
  const db = loadDb();
  const existed = Boolean(roleGroupsCatalog(db)[id]);
  if (existed) delete db.roleGroups[id];
  saveDb(db);
  res.json({ ok: true, id, deleted: existed });
});

// Attach / detach role groups on a license (bypasses mail accept).
// PUT /admin/licenses/:code/role-groups
// Body: { add?: ["id"], remove?: ["id"], roleGroups?: ["id"] } — roleGroups replaces membership.
app.put('/admin/licenses/:code/role-groups', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const body = req.body || {};
  const db = loadDb();
  const notifications = [];
  if (Array.isArray(body.roleGroups)) {
    const desired = body.roleGroups.map((g) => sanitizeRoleGroupId(g)).filter(Boolean);
    const current = roleGroupsOf(db, code);
    for (const id of current) {
      if (!desired.includes(id)) detachRoleGroup(db, code, id);
    }
    for (const id of desired) {
      if (!roleGroupOf(db, id)) {
        return res.status(404).json({ error: 'role_group_not_found', roleGroupId: id });
      }
      const attached = attachRoleGroup(db, code, id, { source: 'admin' });
      if (!attached.already && body.notify !== false) {
        const featureList = Object.entries(attached.group.features || {})
          .filter(([, v]) => v === true)
          .map(([k]) => k);
        notifications.push(notifyEntitlementChange(db, code, body, {
          templateId: 'role_group_accepted',
          trigger: 'role_group',
          groupId: attached.group.id,
          groupName: attached.group.name || attached.group.id,
          featureList
        }));
      }
    }
  } else {
    for (const id of asStringList(body.remove || body.detach)) {
      detachRoleGroup(db, code, id);
    }
    for (const id of asStringList(body.add || body.attach || body.groups)) {
      const gid = sanitizeRoleGroupId(id);
      if (!roleGroupOf(db, gid)) {
        return res.status(404).json({ error: 'role_group_not_found', roleGroupId: gid });
      }
      const attached = attachRoleGroup(db, code, gid, { source: 'admin' });
      if (!attached.already && body.notify !== false) {
        const featureList = Object.entries(attached.group.features || {})
          .filter(([, v]) => v === true)
          .map(([k]) => k);
        notifications.push(notifyEntitlementChange(db, code, body, {
          templateId: 'role_group_accepted',
          trigger: 'role_group',
          groupId: attached.group.id,
          groupName: attached.group.name || attached.group.id,
          featureList
        }));
      }
    }
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    roleGroups: roleGroupsOf(db, code),
    notifications: notifications.filter((n) => n && (n.mail || n.popup)),
    ...entitlementBundle(db, code)
  });
});

// PUT /admin/policies  { id, name, active, features, applyTo: { all|roles|tags|codes } }
// PUT /admin/policies/:id — same, id from path
app.put(['/admin/policies', '/admin/policies/:id'], (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const body = { ...(req.body || {}) };
  if (req.params.id) body.id = req.params.id;
  let policy;
  try {
    policy = sanitizePolicyBody(body, db.policies[body.id] || null);
  } catch (err) {
    return res.status(400).json({ error: err.message || 'invalid_policy', keys: FEATURE_KEYS.slice() });
  }
  if (!policy.features || Object.keys(policy.features).length === 0) {
    return res.status(400).json({
      error: 'missing_features',
      message: 'Provide at least one feature flag in the pack',
      keys: FEATURE_KEYS.slice()
    });
  }
  db.policies[policy.id] = policy;
  saveDb(db);
  res.json({ ok: true, policy, count: Object.keys(db.policies).length });
});

app.delete('/admin/policies/:id', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const id = String(req.params.id || '').trim().toLowerCase();
  const db = loadDb();
  const existed = Boolean(db.policies[id]);
  delete db.policies[id];
  saveDb(db);
  res.json({ ok: true, id, deleted: existed });
});

// Bulk feature toggles for the admin matrix.
// PUT /admin/features/bulk  { codes: ["AS-…"], features: { decrypt: false } }
// PUT /admin/features/bulk  { all: true, features: { inject: false } }
app.put('/admin/features/bulk', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const patch = sanitizeFeaturePatch(body);
  if (Object.keys(patch).length === 0) {
    return res.status(400).json({
      error: 'invalid_features',
      keys: FEATURE_KEYS.slice()
    });
  }
  const db = loadDb();
  let codes = [];
  if (body.all === true) {
    codes = Array.from(new Set([
      ...Object.keys(db.installs || {}),
      ...Object.keys(db.licenses || {})
    ])).filter(isLicenseCode);
  } else if (Array.isArray(body.codes)) {
    codes = body.codes.map(normalizeCode).filter(isLicenseCode);
  }
  if (!codes.length) {
    return res.status(400).json({ error: 'missing_codes' });
  }
  // Enabling a pack-locked feature is never allowed — not even via bulk matrix.
  const enabling = Object.keys(patch).filter((k) => patch[k] === true);
  if (enabling.length) {
    const sampleBlocked = [];
    for (const code of codes) {
      const blocked = lockedEnableAttempts(db, code, patch);
      if (blocked.length) {
        sampleBlocked.push({ code, locked: blocked });
        if (sampleBlocked.length >= 5) break;
      }
    }
    if (sampleBlocked.length) {
      return res.status(409).json({
        error: 'feature_locked_by_policy',
        message: 'Active kill-switch packs are server-authoritative; locked features cannot be re-enabled by overrides',
        blocked: sampleBlocked
      });
    }
  }
  const updated = [];
  for (const code of codes) {
    const prev = db.licenses[code] || { role: 'standard', note: null };
    const prevOverrides = featureOverridesOf(db, code);
    const next = {
      ...prev,
      features: { ...prevOverrides, ...patch },
      updatedAt: new Date().toISOString()
    };
    db.licenses[code] = next;
    const nextOverrides = featureOverridesOf(db, code);
    const diff = featureOverrideDiff(prevOverrides, nextOverrides);
    const message = formatFeatureDiffMessage(diff, { bulk: true })
      || `Features · bulk · ${formatFeatureBits(patch).join(' · ')}`;
    if (Object.keys(diff).length) {
      appendEvent(db, code, {
        kind: 'features',
        message,
        ip: clientIP(req),
        deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
        meta: { bulk: true, diff, patch, policyLocks: policyLocksOf(db, code) }
      });
    }
    updated.push(code);
  }
  saveDb(db);
  res.json({ ok: true, updated: updated.length, codes: updated, features: patch });
});

app.get('/admin/grants', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const items = Object.values(db.grants || {}).sort((a, b) =>
    String(b.createdAt || '').localeCompare(String(a.createdAt || ''))
  );
  res.json({ ok: true, count: items.length, items });
});

// POST /admin/grants  { amount, unit, lifetime?, maxUses?, expiresAt?, note? }
app.post('/admin/grants', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  let grantPlan;
  try {
    if (body.lifetime === true || body.unit === 'lifetime') {
      grantPlan = { kind: 'lifetime' };
    } else {
      grantPlan = parsePremiumGrant(body);
    }
  } catch (err) {
    return res.status(400).json({
      error: err.message || 'invalid_grant',
      units: ['minutes', 'hours', 'days', 'weeks', 'months', 'years', 'lifetime']
    });
  }
  if (grantPlan.kind === 'revoke') {
    return res.status(400).json({ error: 'invalid_grant', message: 'Cannot create a revoke grant token' });
  }
  const db = loadDb();
  const id = `grant_${crypto.randomBytes(6).toString('hex')}`;
  const token = newGrantToken();
  const maxUses = Math.max(1, Number(body.maxUses || body.uses || 1) || 1);
  let expiresAt = null;
  if (body.expiresAt) {
    const exp = new Date(body.expiresAt);
    if (!Number.isNaN(exp.getTime())) expiresAt = exp.toISOString();
  }
  const grant = {
    id,
    token,
    kind: grantPlan.kind,
    amount: grantPlan.amount || null,
    unit: grantPlan.unit || null,
    lifetime: grantPlan.kind === 'lifetime',
    maxUses,
    used: 0,
    redemptions: [],
    expiresAt,
    note: body.note != null ? String(body.note) : null,
    createdAt: new Date().toISOString()
  };
  db.grants[id] = grant;
  saveDb(db);
  res.json({ ok: true, grant });
});

// Redeem a gift token onto an AS License code (no admin token — code proves possession).
// POST /v1/grants/redeem  { code, token }
app.post(['/v1/grants/redeem', '/grants/redeem'], (req, res) => {
  const body = req.body || {};
  const code = licenseCodeFrom(req, body);
  const token = String(body.token || body.grant || '').trim();
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  if (!token) return res.status(400).json({ error: 'missing_token' });
  const db = loadDb();
  const grant = Object.values(db.grants || {}).find((g) => g && g.token === token);
  if (!grant) return res.status(404).json({ error: 'grant_not_found' });
  if (grant.expiresAt && new Date(grant.expiresAt).getTime() < Date.now()) {
    return res.status(410).json({ error: 'grant_expired' });
  }
  if ((grant.used || 0) >= (grant.maxUses || 1)) {
    return res.status(409).json({ error: 'grant_exhausted' });
  }
  try {
    const plan = grant.lifetime
      ? { kind: 'lifetime', stack: true }
      : { kind: 'duration', amount: grant.amount, unit: grant.unit, stack: true };
    const prev = db.licenses[code] || { role: 'standard', note: null };
    db.licenses[code] = {
      ...applyPremiumGrant(prev, plan),
      role: prev.role || 'standard',
      updatedAt: new Date().toISOString()
    };
  } catch (err) {
    return res.status(400).json({ error: err.message || 'invalid_grant' });
  }
  grant.used = (grant.used || 0) + 1;
  grant.redemptions = Array.isArray(grant.redemptions) ? grant.redemptions : [];
  grant.redemptions.push({ code, at: new Date().toISOString(), ip: clientIP(req) });
  db.grants[grant.id] = grant;
  appendEvent(db, code, {
    kind: 'premium',
    message: `Redeemed grant ${grant.token}`,
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: { grantId: grant.id, token: grant.token }
  });
  saveDb(db);
  res.json({
    ok: true,
    code,
    grantId: grant.id,
    ...entitlementBundle(db, code)
  });
});


// ─── Public App Store catalog (website decrypt) ─────────────────────────────
app.get(['/v1/store/search', '/store/search'], async (req, res) => {
  const q = String(req.query.q || req.query.term || req.query.url || '').trim();
  const country = String(req.query.country || 'us').trim().toLowerCase() || 'us';
  const pageSizeRaw = Number(req.query.pageSize || req.query.perPage || 0);
  const pageRaw = Number(req.query.page || 1);
  const limitRaw = Number(req.query.limit || 0);
  // Fetch enough from iTunes for client/server pagination (landing uses 5 / page).
  const fetchLimit = Math.max(1, Math.min(25, limitRaw || (pageSizeRaw > 0 ? 25 : 12)));
  if (!q) return res.status(400).json({ error: 'missing_query' });
  try {
    if (storeCatalog.extractAdamID(q) || storeCatalog.looksLikeStoreURL(q)) {
      const app = await storeCatalog.resolveApp(q, { country });
      if (!app) {
        return res.json({
          ok: true, items: [], resolved: false, page: 1, pageSize: 5, total: 0, totalPages: 0
        });
      }
      return res.json({
        ok: true,
        items: [app],
        app,
        resolved: true,
        page: 1,
        pageSize: 1,
        total: 1,
        totalPages: 1
      });
    }
    const items = await storeCatalog.searchCatalog(q, { country, limit: fetchLimit });
    const pageSize = pageSizeRaw > 0
      ? Math.max(1, Math.min(25, pageSizeRaw))
      : items.length;
    const total = items.length;
    const totalPages = pageSize > 0 ? Math.max(1, Math.ceil(total / pageSize)) : 1;
    const page = Math.max(1, Math.min(totalPages, Number.isFinite(pageRaw) ? pageRaw : 1));
    const start = (page - 1) * pageSize;
    const pageItems = pageSizeRaw > 0 ? items.slice(start, start + pageSize) : items;
    res.json({
      ok: true,
      items: pageItems,
      resolved: items.length === 1,
      page,
      pageSize: pageSizeRaw > 0 ? pageSize : items.length,
      total,
      totalPages: pageSizeRaw > 0 ? totalPages : 1
    });
  } catch (err) {
    res.status(502).json({ error: 'store_unavailable', message: String(err && err.message || err) });
  }
});

function ensurePlatform(db) {
  if (!db.platform || typeof db.platform !== 'object' || Array.isArray(db.platform)) {
    db.platform = {
      totalVisitors: 0,
      dayCounts: {},
      online: {},
      dylibInjections: 0
    };
  }
  if (!db.platform.dayCounts || typeof db.platform.dayCounts !== 'object') db.platform.dayCounts = {};
  if (!db.platform.online || typeof db.platform.online !== 'object') db.platform.online = {};
  if (db.platform.dylibInjections == null) db.platform.dylibInjections = 0;
  if (db.platform.totalVisitors == null) db.platform.totalVisitors = 0;
  return db.platform;
}

function dayKey(d = new Date()) {
  return d.toISOString().slice(0, 10);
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
const WORKER_ONLINE_MS = 45 * 1000;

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
      beatCount: 0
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
    beatCount: Number(worker.beatCount || 0)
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
  }
  if (body.systemVersion != null) worker.systemVersion = String(body.systemVersion).slice(0, 32);
  if (body.version != null) worker.version = String(body.version).slice(0, 32);
  if (body.build != null) worker.build = String(body.build).slice(0, 32);
  install.lastSeenAt = nowIso;
  // Soft census touch so admin "last seen" stays fresh while the worker is armed.
  if (req) {
    try { upsertInstall(db, key, body, req); } catch (_) {}
  }
  return publicWorkerView(worker);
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

app.get(['/v1/store/lookup', '/store/lookup'], async (req, res) => {
  const raw = String(req.query.id || req.query.url || req.query.q || '').trim();
  const country = String(req.query.country || 'us').trim().toLowerCase() || 'us';
  if (!raw) return res.status(400).json({ error: 'missing_id' });
  try {
    const app = await storeCatalog.resolveApp(raw, { country });
    if (!app) return res.status(404).json({ error: 'not_found' });
    res.json({ ok: true, app });
  } catch (err) {
    res.status(502).json({ error: 'store_unavailable', message: String(err && err.message || err) });
  }
});

app.get(['/v1/store/versions', '/store/versions'], async (req, res) => {
  const id = String(req.query.id || req.query.adamId || '').trim();
  const country = String(req.query.country || 'us').trim().toLowerCase() || 'us';
  if (!id) return res.status(400).json({ error: 'missing_id' });
  try {
    const versions = await storeCatalog.getAppVersions(id, { country });
    res.json({ ok: true, adamId: storeCatalog.extractAdamID(id) || id, count: versions.length, versions });
  } catch (err) {
    res.status(502).json({ error: 'store_unavailable', message: String(err && err.message || err) });
  }
});

function artifactPathFor(jobId) {
  const safe = String(jobId || '').replace(/[^a-zA-Z0-9_-]/g, '');
  return path.join(ARTIFACTS_DIR, `${safe}.ipa`);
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

function publicJobLogs(job) {
  const history = Array.isArray(job && job.history) ? job.history : [];
  return history.slice(-300).map((row) => {
    const at = row && row.at ? String(row.at) : null;
    const phase = row && row.phase != null ? String(row.phase) : null;
    const status = row && row.status != null ? String(row.status) : null;
    const message = row && row.message != null
      ? String(row.message)
      : (row && row.error ? String(row.error) : null);
    const percent = row && row.percent != null && Number.isFinite(Number(row.percent))
      ? Number(row.percent)
      : null;
    const uploadPercent = row && row.uploadPercent != null && Number.isFinite(Number(row.uploadPercent))
      ? Number(row.uploadPercent)
      : null;
    return { at, phase, status, message, percent, uploadPercent };
  });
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
      progressMessage: (live && live.progressMessage) || meta.progressMessage || null,
      progressPercent: meta.progressPercent != null ? meta.progressPercent : null,
      uploadPercent: live && live.uploadPercent != null
        ? live.uploadPercent
        : (meta.uploadPercent != null ? meta.uploadPercent : null),
      fileName: (live && live.fileName) || meta.fileName || null,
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

/** Website → queue decrypt for a phone AS License. */
app.post(['/v1/web/decrypt', '/web/decrypt'], (req, res) => {
  const body = req.body || {};
  const code = normalizeCode(body.code || body.license || '');
  if (!isLicenseCode(code)) {
    return res.status(400).json({
      error: 'invalid_code',
      message: 'Provide the AS License from AirShare Settings on your phone'
    });
  }
  const adamId = storeCatalog.extractAdamID(body.adamId || body.id || body.url || '')
    || String(body.adamId || body.id || '').trim();
  if (!adamId) {
    return res.status(400).json({ error: 'missing_adam_id', message: 'Pick an App Store app first' });
  }
  const db = loadDb();
  // Require a known install so we don't queue into the void.
  if (!db.installs[code] && !db.licenses[code]) {
    return res.status(404).json({
      error: 'install_not_found',
      message: 'That AS License has not checked in yet — open AirShare on the phone first'
    });
  }
  if (isBanned(db, code)) {
    return res.status(403).json({ error: 'banned', message: 'This AS License is banned' });
  }
  const features = resolveFeatures(db, code, premiumOf(db, code));
  if (features.decrypt === false) {
    return res.status(403).json({ error: 'decrypt_disabled', message: 'Decrypt is disabled for this license' });
  }
  const id = newJobId();
  const now = new Date().toISOString();
  const trackName = body.trackName != null ? String(body.trackName) : null;
  const versionString = body.versionString != null ? String(body.versionString).trim() : null;
  const versionId = body.versionId != null ? String(body.versionId).trim() : null;
  if (!versionId) {
    return res.status(400).json({
      error: 'missing_version_id',
      message: 'Pick a specific App Store version (evid) before decrypting'
    });
  }
  const queueLabel = `Queued · ${trackName || adamId}`
    + (versionString ? ` · ${versionString}` : '')
    + ` · evid ${versionId}`;
  const job = {
    id,
    code,
    type: 'decrypt',
    status: 'pending',
    phase: 'queued',
    source: 'web',
    checkpoint: {},
    meta: {
      adamId: String(adamId),
      bundleId: body.bundleId != null ? String(body.bundleId) : null,
      trackName,
      versionString,
      versionId,
      artworkUrl: body.artworkUrl != null ? String(body.artworkUrl) : null,
      web: true
    },
    history: [{
      at: now,
      phase: 'queued',
      status: 'pending',
      message: queueLabel
    }],
    createdAt: now,
    updatedAt: now
  };
  db.jobs[id] = job;
  appendEvent(db, code, {
    kind: 'decrypt',
    message: `Web decrypt queued · ${trackName || adamId}${versionString ? ` · ${versionString}` : ''}`,
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: { jobId: id, adamId, versionId, source: 'web' }
  });
  saveDb(db);
  // Nudge any phone SSE wake listeners so claim is near-instant.
  wakePendingJobListeners(code, { jobId: id, reason: 'queued' });
  res.status(201).json({
    ok: true,
    job: publicJobView(job),
    pollPath: `/v1/web/decrypt/${id}`,
    downloadPath: `/v1/web/decrypt/${id}/download`
  });
});

/** Recent web decrypt jobs for this AS License (history strip on Decrypt.team). */
app.get(['/v1/web/decrypt/history', '/web/decrypt/history'], (req, res) => {
  const code = normalizeCode(
    licenseCodeFrom(req, req.query || {}) || req.query.code || req.query.license || ''
  );
  if (!isLicenseCode(code)) {
    return res.status(400).json({
      error: 'invalid_code',
      message: 'Provide the AS License from AirShare Settings on your phone'
    });
  }
  const limit = Math.max(1, Math.min(50, Number(req.query.limit) || 20));
  const db = loadDb();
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
  const name = (job.meta && job.meta.fileName)
    ? String(job.meta.fileName).replace(/[^\w.\-]+/g, '_')
    : `${(job.meta && job.meta.bundleId) || 'app'}-${(job.meta && job.meta.versionString) || 'decrypted'}.ipa`;
  res.setHeader('Content-Type', 'application/octet-stream');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.download(file, name);
});

// ─── Phone worker API (website decrypt / FairPlay job runners) ──────────────
// Phones armed for decrypt.team report here so the site + admin can see capacity.

const workerCliBanner = require('./workerCliBanner');

function publicApiBase(req) {
  const host = String(req.get('x-forwarded-host') || req.get('host') || 'decrypt.team')
    .split(',')[0]
    .trim()
    .toLowerCase();
  const proto = String(req.get('x-forwarded-proto') || req.protocol || 'https')
    .split(',')[0]
    .trim()
    .toLowerCase();
  if (host.includes('decrypt.team')) return `${proto}://decrypt.team`;
  if (host) return `${proto}://${host}`;
  return 'https://decrypt.team';
}

function sendWorkerCliHelp(req, res, { status = 200 } = {}) {
  const base = publicApiBase(req);
  const color = String(req.query.color || '') === '1' || String(req.query.color || '') === 'true';
  const body = workerCliBanner.helpText(base, { color });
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
  const pending = pendingDecryptItemsForCode(db, normalizeCode(code));
  saveDb(db);
  res.json({
    ok: true,
    worker,
    pendingCount: pending.length,
    nextJobId: pending[0] ? pending[0].id : null,
    pollHintMs: 4000,
    onlineWindowMs: WORKER_ONLINE_MS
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
const pendingJobWakeListeners = new Map(); // code -> Set<res>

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
  const safeName = String(fileName || 'decrypted.ipa').replace(/[^\w.\-]+/g, '_');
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

// Durable jobs — client reports decrypt/sign/install checkpoints for resume.
// POST /v1/jobs  { code, type, phase?, checkpoint?, meta? }
app.post(['/v1/jobs', '/jobs'], (req, res) => {
  const body = req.body || {};
  const code = licenseCodeFrom(req, body);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const type = String(body.type || body.kind || 'decrypt').toLowerCase();
  if (!['decrypt', 'sign', 'install', 'download'].includes(type)) {
    return res.status(400).json({ error: 'invalid_type', allowed: ['decrypt', 'sign', 'install', 'download'] });
  }
  const db = loadDb();
  const id = newJobId();
  const now = new Date().toISOString();
  const job = {
    id,
    code,
    type,
    status: 'running',
    phase: String(body.phase || 'started'),
    checkpoint: body.checkpoint && typeof body.checkpoint === 'object' ? body.checkpoint : {},
    meta: body.meta && typeof body.meta === 'object' ? body.meta : {},
    history: [{ at: now, phase: String(body.phase || 'started'), status: 'running' }],
    createdAt: now,
    updatedAt: now
  };
  db.jobs[id] = job;
  appendEvent(db, code, {
    kind: type,
    message: `Job ${type} started · ${id}`,
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: { jobId: id, phase: job.phase }
  });
  saveDb(db);
  res.json({ ok: true, job });
});

app.get(['/v1/jobs/:id', '/jobs/:id'], (req, res) => {
  const id = String(req.params.id || '').trim();
  const db = loadDb();
  const job = db.jobs[id];
  if (!job) return res.status(404).json({ error: 'job_not_found' });
  res.json({ ok: true, job });
});

// PATCH /v1/jobs/:id  { phase, status, checkpoint, meta, error }
app.patch(['/v1/jobs/:id', '/jobs/:id'], (req, res) => {
  const id = String(req.params.id || '').trim();
  const db = loadDb();
  const job = db.jobs[id];
  if (!job) return res.status(404).json({ error: 'job_not_found' });
  const body = req.body || {};
  const now = new Date().toISOString();
  // Capture before meta merge — otherwise a backward client % overwrites and can't clamp.
  const prevProgress = Number(job.meta && job.meta.progressPercent);
  if (body.phase != null) job.phase = String(body.phase);
  if (body.status != null) job.status = String(body.status);
  if (body.checkpoint && typeof body.checkpoint === 'object') {
    job.checkpoint = { ...(job.checkpoint || {}), ...body.checkpoint };
  }
  if (body.meta && typeof body.meta === 'object') {
    job.meta = { ...(job.meta || {}), ...body.meta };
    // logLines are streamed into history — don't keep the batch on meta forever.
    if (job.meta && Object.prototype.hasOwnProperty.call(job.meta, 'logLines')) {
      delete job.meta.logLines;
    }
  }
  if (body.error != null) job.error = String(body.error);
  job.updatedAt = now;
  job.history = Array.isArray(job.history) ? job.history : [];

  const rawLogLines = []
    .concat(Array.isArray(body.logLines) ? body.logLines : [])
    .concat(body.meta && Array.isArray(body.meta.logLines) ? body.meta.logLines : []);
  const appendedLogs = appendHistoryMessages(job, now, rawLogLines, {
    phase: job.phase,
    status: job.status
  });

  const progressMessage = (body.meta && body.meta.progressMessage != null)
    ? String(body.meta.progressMessage)
    : (body.checkpoint && body.checkpoint.message != null
      ? String(body.checkpoint.message)
      : null);
  let progressPercent = (body.meta && body.meta.progressPercent != null)
    ? Number(body.meta.progressPercent)
    : (body.checkpoint && body.checkpoint.percent != null
      ? Number(body.checkpoint.percent)
      : null);
  // Progress only moves forward — never jump backward (upload used to reset 98 → 90).
  if (Number.isFinite(progressPercent) && Number.isFinite(prevProgress) && progressPercent < prevProgress) {
    progressPercent = prevProgress;
  }
  if (Number.isFinite(progressPercent)) {
    job.meta = { ...(job.meta || {}), progressPercent };
  }
  if (progressMessage || body.error != null || !appendedLogs) {
    const logMessage = progressMessage
      || (body.error != null ? String(body.error) : null)
      || (!appendedLogs ? `${job.phase || 'update'} · ${job.status || 'running'}` : null);
    if (logMessage) {
      appendHistoryMessages(job, now, [logMessage], {
        phase: job.phase,
        status: job.status,
        percent: Number.isFinite(progressPercent) ? progressPercent : null,
        error: job.error || null
      });
    }
  }
  db.jobs[id] = job;
  if (['failed', 'completed', 'cancelled'].includes(job.status)) {
    appendEvent(db, job.code, {
      kind: job.type,
      message: `Job ${job.type} ${job.status} · ${job.phase}`,
      ip: clientIP(req),
      deviceModel: (db.installs[job.code] && db.installs[job.code].deviceModel) || null,
      meta: { jobId: id, phase: job.phase, status: job.status, error: job.error || null }
    });
  }
  saveDb(db);
  res.json({ ok: true, job });
});

// Resume = mark running again and return last checkpoint for the client to continue.
app.post(['/v1/jobs/:id/resume', '/jobs/:id/resume'], (req, res) => {
  const id = String(req.params.id || '').trim();
  const db = loadDb();
  const job = db.jobs[id];
  if (!job) return res.status(404).json({ error: 'job_not_found' });
  const now = new Date().toISOString();
  job.status = 'running';
  job.error = null;
  job.updatedAt = now;
  job.history = Array.isArray(job.history) ? job.history : [];
  job.history.push({ at: now, phase: job.phase, status: 'running', resumed: true });
  db.jobs[id] = job;
  appendEvent(db, job.code, {
    kind: job.type,
    message: `Job ${job.type} resumed · ${job.phase}`,
    ip: clientIP(req),
    deviceModel: (db.installs[job.code] && db.installs[job.code].deviceModel) || null,
    meta: { jobId: id, phase: job.phase, checkpoint: job.checkpoint || {} }
  });
  saveDb(db);
  res.json({ ok: true, job, checkpoint: job.checkpoint || {} });
});

app.get('/admin/jobs', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const db = loadDb();
  const items = Object.values(db.jobs || {}).sort((a, b) =>
    String(b.updatedAt || '').localeCompare(String(a.updatedAt || ''))
  );
  res.json({ ok: true, count: items.length, items });
});

function applyBootstrapOperators(db) {
  const codes = [...new Set(
    [...BOOTSTRAP_OPERATORS, ...SEEDED_OPERATORS]
      .map(normalizeCode)
      .filter(isLicenseCode)
  )];
  let changed = 0;
  for (const code of codes) {
    const prev = db.licenses[code] || { role: 'standard', note: null };
    if (canonicalizeRole(String(prev.role || 'standard').toLowerCase()) === 'admin') {
      continue;
    }
    db.licenses[code] = {
      ...prev,
      role: 'admin',
      note: prev.note || 'Bootstrap Administration',
      updatedAt: new Date().toISOString()
    };
    appendEvent(db, code, {
      kind: 'role',
      message: 'Role → admin (bootstrap)',
      meta: { source: 'bootstrap' }
    });
    changed += 1;
  }
  return changed;
}

fs.mkdirSync(DATA_DIR, { recursive: true });
if (!fs.existsSync(DATA_DIR)) fs.mkdirSync(DATA_DIR, { recursive: true });
if (!fs.existsSync(ARTIFACTS_DIR)) fs.mkdirSync(ARTIFACTS_DIR, { recursive: true });
if (!fs.existsSync(DB_PATH)) saveDb(emptyDb());

{
  const db = loadDb();
  const promoted = applyBootstrapOperators(db);
  if (promoted > 0) {
    saveDb(db);
    console.log(`unl-license-api: bootstrapped ${promoted} admin license(s)`);
  }
}

app.listen(PORT, '127.0.0.1', () => {
  console.log(`unl-license-api listening on 127.0.0.1:${PORT}`);
  console.log('unl-license-api: mail routes ready at GET /v1/mail');
});
