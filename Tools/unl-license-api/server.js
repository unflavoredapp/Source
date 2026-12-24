'use strict';

/**
 * FairDump license + FairPlay worker API (fairdump.com)
 *
 * Tracks IL- loreIDs (legacy DB-/AS-/UnL- still accepted), phone worker
 * heartbeats, decrypt jobs, updates, mail, and admin census. Delvek /
 * AirShare / decrypt.team marketing surfaces are not served here.
 */

const express = require('express');
const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { execFileSync, execFile } = require('child_process');
const storeCatalog = require('./storeCatalog');
const anisetteProxy = require('./anisetteProxy');
const storeBagProxy = require('./storeBagProxy');
const deviceActions = require('./deviceActions');
const workerCliBanner = require('./workerCliBanner');
const mountWebDecryptWorker = require('./webDecryptWorker');

/** Filled by webDecryptWorker so admin actions can nudge the phone SSE channel. */
const workerWake = { wakeCode: null };

const PORT = Number(process.env.PORT || 3010);
const DATA_DIR = process.env.UNL_DATA_DIR || path.join(__dirname, 'data');
const BOOT_DIR = path.join(DATA_DIR, 'boot');
const ARTIFACTS_DIR = path.join(DATA_DIR, 'artifacts');
const MAX_ARTIFACT_BYTES = Math.max(
  64 * 1024 * 1024,
  Number(process.env.UNL_MAX_ARTIFACT_BYTES || 1800 * 1024 * 1024) || (1800 * 1024 * 1024)
);
const BOOT_PUBLIC_BASE = String(process.env.UNL_BOOT_PUBLIC_BASE || process.env.UNL_PUBLIC_BASE || 'https://fairdump.com').replace(/\/$/, '');
const API_NAME = String(process.env.UNL_API_NAME || 'FairDump API').trim() || 'FairDump API';
const DB_PATH = path.join(DATA_DIR, 'licenses.json');
const UPDATES_PATH = path.join(DATA_DIR, 'updates.json');
const AIRGUIDE_PATH = path.join(__dirname, 'public', 'airguide.json');
const AIRGUIDE_DATA_PATH = path.join(DATA_DIR, 'airguide.json');
const POPUPS_PATH = path.join(__dirname, 'public', 'popups.json');
const POPUPS_DATA_PATH = path.join(DATA_DIR, 'popups.json');
const XIP_STATS_PATH = process.env.XIP_STATS_PATH
  || path.join(DATA_DIR, 'xip', 'stats.json');
const ADMIN_TOKEN = process.env.UNL_ADMIN_TOKEN || '';

function loadXipStats() {
  const candidates = [
    XIP_STATS_PATH,
    path.join('/var/lib/ipalore-store-bot', 'xip', 'stats.json'),
    path.join('/var/lib/store-bot', 'xip', 'stats.json'),
    path.join(DATA_DIR, 'xip', 'stats.json')
  ];
  for (const file of candidates) {
    try {
      if (!fs.existsSync(file)) continue;
      const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        const bot = parsed.bot && typeof parsed.bot === 'object' ? parsed.bot : {};
        const last = String(bot.lastActivityAt || bot.lastPollAt || '');
        let active = false;
        if (last) {
          const ms = Date.parse(last);
          if (Number.isFinite(ms)) active = (Date.now() - ms) <= 120000;
        }
        bot.active = active;
        const chats = parsed.chats && typeof parsed.chats === 'object' ? parsed.chats : {};
        const chatItems = Object.values(chats)
          .filter((row) => row && typeof row === 'object')
          .map((row) => ({
            chatId: row.chatId != null ? Number(row.chatId) : null,
            username: row.username != null ? String(row.username) : '',
            firstName: row.firstName != null ? String(row.firstName) : '',
            lastName: row.lastName != null ? String(row.lastName) : '',
            uses: Number(row.uses || 0) || 0,
            downloads: Number(row.downloads || 0) || 0,
            successes: Number(row.successes || 0) || 0,
            failures: Number(row.failures || 0) || 0,
            firstSeenAt: row.firstSeenAt || null,
            lastSeenAt: row.lastSeenAt || null,
            lastText: row.lastText != null ? String(row.lastText) : ''
          }))
          .sort((a, b) => String(b.lastSeenAt || '').localeCompare(String(a.lastSeenAt || '')));
        const events = Array.isArray(parsed.events) ? parsed.events.slice(-400).reverse() : [];
        return {
          ok: true,
          updatedAt: parsed.updatedAt || null,
          path: file,
          bot: {
            id: bot.id != null ? Number(bot.id) : null,
            username: bot.username != null ? String(bot.username) : '',
            firstName: bot.firstName != null ? String(bot.firstName) : '',
            startedAt: bot.startedAt || null,
            lastPollAt: bot.lastPollAt || null,
            lastActivityAt: bot.lastActivityAt || null,
            active: Boolean(bot.active)
          },
          totals: {
            messages: Number((parsed.totals && parsed.totals.messages) || 0) || 0,
            downloads: Number((parsed.totals && parsed.totals.downloads) || 0) || 0,
            successes: Number((parsed.totals && parsed.totals.successes) || 0) || 0,
            failures: Number((parsed.totals && parsed.totals.failures) || 0) || 0,
            users: Number((parsed.totals && parsed.totals.users) || chatItems.length) || 0
          },
          chats: chatItems,
          events
        };
      }
    } catch (_) {}
  }
  return {
    ok: true,
    updatedAt: null,
    path: null,
    bot: {
      id: null,
      username: '',
      firstName: '',
      startedAt: null,
      lastPollAt: null,
      lastActivityAt: null,
      active: false
    },
    totals: { messages: 0, downloads: 0, successes: 0, failures: 0, users: 0 },
    chats: [],
    events: []
  };
}

function defaultUpdates() {
  const version = process.env.UNL_APP_VERSION || '1.0.0';
  const publicBase = String(process.env.UNL_PUBLIC_BASE || 'https://fairdump.com').replace(/\/$/, '');
  return {
    version,
    build: process.env.UNL_APP_BUILD || null,
    name: process.env.UNL_APP_NAME || 'FairDump',
    bundle_id: process.env.UNL_APP_BUNDLE_ID || 'com.fairdump.app',
    icon: process.env.UNL_APP_ICON_URL || `${publicBase}/icon.png`,
    notes: process.env.UNL_APP_NOTES || 'Latest FairDump build.',
    changelog: process.env.UNL_APP_CHANGELOG || process.env.UNL_APP_NOTES || 'Latest FairDump build.',
    html_url: `${publicBase}/updates`,
    url: `${publicBase}/updates`,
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
    certificates: {},
    // Per-AS-License-code activity timeline for the in-app admin terminal.
    events: {},
    // Named kill-switch / feature packs (remote, no app rebuild).
    policies: {},
    // Redeemable premium gift tokens.
    grants: {},
    // Durable decrypt/sign/install jobs (client-driven checkpoints).
    jobs: {},
    // Decrypt.team / delvek.bot landing counters + online presence.
    platform: {
      totalVisitors: 0,
      dayCounts: {},
      online: {},
      dylibInjections: 0
    },
    // In-app mail: messages[] + receipts[code][messageId]
    mail: { messages: [], receipts: {} },
    // Admin → device action queue (force_update / popup / retry_job)
    deviceActions: {}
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
      const db = migrateBrandCodes({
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
        deviceActions: parsed.deviceActions && typeof parsed.deviceActions === 'object'
          ? parsed.deviceActions
          : {},
        platform: parsed.platform && typeof parsed.platform === 'object'
          ? {
              totalVisitors: Number(parsed.platform.totalVisitors || 0) || 0,
              dayCounts: parsed.platform.dayCounts && typeof parsed.platform.dayCounts === 'object'
                ? parsed.platform.dayCounts
                : {},
              online: parsed.platform.online && typeof parsed.platform.online === 'object'
                ? parsed.platform.online
                : {},
              dylibInjections: Number(parsed.platform.dylibInjections || 0) || 0
            }
          : emptyDb().platform,
        mail
      });
      return db;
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

function canonicalBrandCode(code) {
  const c = String(code || '').trim().toUpperCase();
  const match = /^(?:FD|IL|DB)-([0-9A-Z]{6})-([0-9A-Z]{2})$/.exec(c);
  if (match) return `FD-${match[1]}-${match[2]}`;
  return c;
}

function normalizeCode(code) {
  return canonicalBrandCode(code);
}

function isLicenseCode(code) {
  // Fd-XXXXXX-XX (FairDump) · IL-/DB-XXXXXX-XX · AS-XXXXX-XXX-XX · UnL-XXXXX-XXX-XX (legacy)
  const c = String(code || '');
  if (/^(FD|IL|DB)-[0-9A-Z]{6}-[0-9A-Z]{2}$/i.test(c)) return true;
  return /^(AS|UNL)-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2}$/i.test(c);
}

function migrateBrandKeys(map) {
  if (!map || typeof map !== 'object' || Array.isArray(map)) return map || {};
  for (const key of Object.keys(map)) {
    const next = canonicalBrandCode(key);
    if (next === key) continue;
    if (map[next] === undefined) map[next] = map[key];
    delete map[key];
  }
  return map;
}

function migrateBrandCodes(value) {
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i += 1) value[i] = migrateBrandCodes(value[i]);
    return value;
  }
  if (!value || typeof value !== 'object') {
    if (typeof value === 'string' && /^(?:FD|IL|DB)-[0-9A-Z]{6}-[0-9A-Z]{2}$/i.test(value.trim())) {
      return canonicalBrandCode(value);
    }
    return value;
  }
  for (const key of Object.keys(value)) {
    const nextKey = /^(?:FD|IL|DB)-[0-9A-Z]{6}-[0-9A-Z]{2}$/i.test(key) ? canonicalBrandCode(key) : key;
    const migrated = migrateBrandCodes(value[key]);
    if (nextKey !== key) {
      delete value[key];
      if (value[nextKey] === undefined) value[nextKey] = migrated;
    } else {
      value[key] = migrated;
    }
  }
  return value;
}
/** @deprecated use isLicenseCode — kept for call sites / older scripts */
const isUnL = isLicenseCode;

function licenseCodeFrom(req, body = {}) {
  return normalizeCode(
    body.code ||
      body.db ||
      body.il ||
      body.identity ||
      req.get('x-fd-code') ||
      req.get('x-fairid') ||
      req.get('x-il-code') ||
      req.get('x-lore-code') ||
      req.get('x-loreid') ||
      req.get('x-db-code') ||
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
    ? hdr.slice(7).trim()
    : '';
  const x = req.get('x-as-admin-token') || req.get('x-unl-admin-token') || '';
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
  operator: Object.freeze({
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
    tags: tagsOf(db, code)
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
  return `DB-G-${crypto.randomBytes(3).toString('hex').toUpperCase()}-${crypto.randomBytes(1).toString('hex').toUpperCase()}`;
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
  const rolePremium = role === 'vip' || role === 'licensed' || role === 'operator';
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
    ...entitlementsPayload(db, code)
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
    // Keep website-decrypt phone worker state across census upserts.
    // touchPhoneWorker mutates install.worker then calls upsertInstall; dropping
    // worker here made heartbeats ACK online while disk/GET always saw lastBeatAt:null.
    worker: prev.worker && typeof prev.worker === 'object' ? prev.worker : undefined,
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
// Mac-ADI anisette-v3 failover — MUST be before express.json so POST bodies
// (get_headers / provisioning) are not consumed as empty JSON.
anisetteProxy.mountRoutes(app);
// Admin cert attach can include base64 p12 + mobileprovision.
app.use(express.json({ limit: '12mb' }));

// Opaque Store bag / buyProduct proxy (phone signs; VPS egress hits Apple).
storeBagProxy.mountRoutes(app, {
  licenseCodeFrom,
  isLicenseCode,
  isBanned,
  loadDb,
  saveDb,
  appendEvent,
  clientIP,
});

app.get('/health', (_req, res) => {
  const db = loadDb();
  res.json({
    ok: true,
    name: API_NAME,
    service: 'ipalore-license-api',
    brand: 'FairDump',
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
  const explicit = String(message.audience || message.target || '').toLowerCase();
  const targeted = explicit === 'targeted'
    || explicit === 'codes'
    || codes.length > 0
    || vendorIDs.length > 0
    || roles.length > 0;
  return { codes, vendorIDs, roles, targeted };
}

function mailMatchesDevice(message, { code, vendorID, role }) {
  const audience = mailAudience(message);
  if (!audience.targeted) return true;
  const normalizedCode = isLicenseCode(code) ? normalizeCode(code) : '';
  const vendor = String(vendorID || '').trim().toLowerCase();
  const roleName = String(role || 'standard').trim().toLowerCase();
  if (audience.codes.length && normalizedCode && audience.codes.includes(normalizedCode)) return true;
  if (audience.vendorIDs.length && vendor && audience.vendorIDs.includes(vendor)) return true;
  if (audience.roles.length && audience.roles.includes(roleName)) return true;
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
  const code = normalizeCode(reply && reply.code);
  const mine = code && viewerCode && code === viewerCode;
  return {
    id: reply.id,
    body: reply.body || '',
    createdAt: reply.createdAt || null,
    from: mine ? 'You' : (reply.from || code || 'User'),
    mine: Boolean(mine)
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
  welcome: {
    id: 'welcome',
    kind: 'system',
    subject: 'Welcome to AirShare',
    heading: 'Welcome',
    body: () => 'Thanks for installing AirShare. Mail from us lands here — roles, premium, certs, and heads-ups.',
    notes: () => ['Inbox is tied to your AS License', 'Admins can message this device', 'You can reply from the message sheet'],
    allowReply: true
  }
};

function roleLabel(role) {
  const r = String(role || '').toLowerCase();
  if (r === 'operator') return 'Operator';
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
    audience: opts.audience || (codes.length || vendorIDs.length || roles.length ? 'targeted' : 'all'),
    codes,
    vendorIDs,
    roles,
    kind: opts.kind || 'custom',
    templateId: opts.templateId || null,
    trigger: opts.trigger || 'admin',
    meta: opts.meta && typeof opts.meta === 'object' ? opts.meta : null,
    replies: []
  };
  if (!message.codes.length) delete message.codes;
  if (!message.vendorIDs.length) delete message.vendorIDs;
  if (!message.roles.length) delete message.roles;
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
 * Defaults: notify mail + popup ON unless body.notify === false / notifyMail/notifyPopup false.
 */
function notifyEntitlementChange(db, code, body, event) {
  const opts = body || {};
  const notify = opts.notify !== false;
  const notifyMail = notify && opts.notifyMail !== false && opts.mail !== false;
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
    premium: event.premium || null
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
  const receipts = (mail.receipts && mail.receipts[code]) || {};
  const now = Date.now();
  const messages = (mail.messages || [])
    .filter((m) => m && m.id && mailNotExpired(m, now))
    .filter((m) => mailMatchesDevice(m, { code, vendorID, role }))
    .map((m) => {
      const receipt = receipts[m.id] || {};
      const replies = messageReplies(m)
        .filter((r) => r && r.id)
        // Recipients only see their own replies on the thread (admins see all via /admin/mail).
        .filter((r) => normalizeCode(r.code) === code)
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
app.get(['/v1/mail', '/mail'], (req, res) => {
  const code = licenseCodeFrom(req);
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-DB-Code (or X-AS-Code) required' });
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
    return res.status(400).json({ error: 'invalid_code', message: 'X-DB-Code (or X-AS-Code) required' });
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
    return res.status(400).json({ error: 'invalid_code', message: 'X-DB-Code (or X-AS-Code) required' });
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

/** Users may reply to mail they received — they cannot send to other devices. */
app.post(['/v1/mail/:id/reply', '/mail/:id/reply'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
  if (!isLicenseCode(code)) {
    return res.status(400).json({ error: 'invalid_code', message: 'X-DB-Code (or X-AS-Code) required' });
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
  if (!mailMatchesDevice(message, { code, vendorID, role }) || !mailNotExpired(message)) {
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
  saveDb(db);
  res.json({
    ok: true,
    reply: serializeReplyForDevice(reply, code),
    messageId: id
  });
});

/** Explicitly reject any device→device / user compose attempts. */
app.post(['/v1/mail', '/mail', '/v1/mail/send', '/mail/send'], (req, res) => {
  return res.status(403).json({
    error: 'admin_only',
    message: 'Only AirShare admins can send mail to devices. Users may reply to messages they receive.'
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
    html_url: `${BOOT_PUBLIC_BASE}/updates`,
    url: `${BOOT_PUBLIC_BASE}/updates`,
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
  const pendingActions = deviceActions.pendingForCode(db, code)
    .map(deviceActions.publicAction)
    .filter(Boolean);
  return {
    ok: true,
    code,
    registered: registered || Boolean(db.installs[code] && db.installs[code].registeredAt),
    firstRegistration,
    role: roleOf(db, code),
    privilege: roleOf(db, code),
    note: (db.licenses[code] && db.licenses[code].note) || null,
    uniqueInstalls: Object.keys(db.installs || {}).length,
    actions: pendingActions,
    actionCount: pendingActions.length,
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
  appendEvent(db, code, {
    kind: 'heartbeat',
    message: `Heartbeat${sight.deviceModel ? ` · ${sight.deviceModel}` : ''}${body.version ? ` · v${body.version}` : ''}`,
    ip: sight.ip,
    deviceModel: sight.deviceModel,
    meta: {
      phase: 'heartbeat',
      version: body.version || null,
      systemVersion: body.systemVersion || null,
      integrityHash: db.installs[code].integrityHash || null,
      brand: db.installs[code].brand || null
    }
  });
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

// Account certificates — Login users pull / attach with X-AS-Code.
// GET  /v1/certificates
// PUT  /v1/certificates  body: { displayName, p12Base64, profileBase64?, password, id? }
// DELETE /v1/certificates/:id
function certificateListFor(code, db) {
  return (db.certificates[code] || []).map((c) => ({
    id: c.id,
    displayName: c.displayName,
    p12Base64: c.p12Base64,
    profileBase64: c.profileBase64 || null,
    password: c.password || '',
    locked: c.locked !== false,
    attachedAt: c.attachedAt || null,
    source: c.source || 'account'
  }));
}

function attachCertificateToCode(db, code, body, { source = 'account' } = {}) {
  const p12Base64 = String(body.p12Base64 || body.p12 || '').trim();
  if (!p12Base64) {
    const err = new Error('missing_p12');
    err.status = 400;
    err.payload = { error: 'missing_p12' };
    throw err;
  }
  const password = body.password != null ? String(body.password) : '';
  const displayName = String(body.displayName || body.name || 'Attached Certificate').trim();
  const profileBase64 = body.profileBase64 != null
    ? String(body.profileBase64)
    : body.profile != null ? String(body.profile) : null;
  const locked = body.locked !== false;
  const id = String(body.id || crypto.randomUUID());
  if (!db.certificates[code]) db.certificates[code] = [];
  const next = {
    id,
    displayName,
    p12Base64,
    profileBase64,
    password,
    locked,
    source,
    attachedAt: new Date().toISOString()
  };
  const idx = db.certificates[code].findIndex((c) => c.id === id);
  if (idx >= 0) db.certificates[code][idx] = next;
  else db.certificates[code].push(next);

  // Ensure the install can pull certs (lifetime premium grant unless specified).
  const prev = db.licenses[code] || { role: 'licensed', note: 'certificate attach' };
  try {
    const grantBody = (body.amount != null || body.unit != null || body.duration != null
      || body.days != null || body.hours != null || body.weeks != null
      || body.months != null || body.years != null || body.minutes != null)
      ? body
      : { lifetime: true };
    db.licenses[code] = {
      ...applyPremiumGrant(prev, parsePremiumGrant(grantBody)),
      role: prev.role || 'licensed',
      note: prev.note || 'certificate attach',
      updatedAt: new Date().toISOString()
    };
  } catch (_) {
    db.licenses[code] = applyPremiumGrant(prev, { kind: 'lifetime' });
    db.licenses[code].role = prev.role || 'licensed';
    db.licenses[code].updatedAt = new Date().toISOString();
  }
  return next;
}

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
  // Allow list when certificates feature is on, or any certs already attached.
  const hasAttached = (db.certificates[code] || []).length > 0;
  if (!hasAttached && (!entitlements.features.certificates || !premiumOf(db, code))) {
    return res.status(403).json({
      error: 'premium_required',
      message: 'Certificates sync requires vip, licensed, operator, an active premium grant, or certificates feature flag',
      role: roleOf(db, code),
      ...entitlementBundle(db, code)
    });
  }
  const list = certificateListFor(code, db);
  res.json({
    ok: true,
    code,
    role: roleOf(db, code),
    count: list.length,
    certificates: list,
    ...entitlementBundle(db, code)
  });
});

app.put(['/v1/certificates', '/certificates'], (req, res) => {
  const code = licenseCodeFrom(req, req.body || {});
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
  try {
    const next = attachCertificateToCode(db, code, req.body || {}, { source: 'user' });
    saveDb(db);
    return res.json({
      ok: true,
      code,
      certificate: {
        id: next.id,
        displayName: next.displayName,
        locked: next.locked,
        attachedAt: next.attachedAt,
        source: next.source
      },
      count: (db.certificates[code] || []).length,
      ...entitlementBundle(db, code)
    });
  } catch (e) {
    if (e && e.payload) return res.status(e.status || 400).json(e.payload);
    return res.status(500).json({ error: 'attach_failed', message: String(e && e.message || e) });
  }
});

app.delete(['/v1/certificates/:id', '/certificates/:id'], (req, res) => {
  const code = licenseCodeFrom(req);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const id = String(req.params.id || '');
  const db = loadDb();
  const entitlements = entitlementsPayload(db, code);
  if (entitlements.banned) {
    return res.status(403).json({ error: 'banned', ...entitlementBundle(db, code) });
  }
  const before = (db.certificates[code] || []).length;
  db.certificates[code] = (db.certificates[code] || []).filter((c) => c.id !== id);
  saveDb(db);
  res.json({
    ok: true,
    code,
    id,
    deleted: before !== (db.certificates[code] || []).length,
    count: (db.certificates[code] || []).length
  });
});

// Optional web decrypt UI (FairDump-branded). Marketing landings for other
// products are not served — the public site is static at /var/www/ipalore.
const ipaloreDecrypt = require('./public/www/decrypt');
const WWW_DIR = path.join(__dirname, 'public', 'www');

app.use('/assets', express.static(WWW_DIR, {
  index: false,
  maxAge: '1h',
  setHeaders(res, filePath) {
    if (/\.png$/i.test(filePath)) {
      res.setHeader('Cache-Control', 'public, max-age=3600, must-revalidate');
    }
  }
}));

// Collapse proxy oddities like "//" before routing.
app.use((req, _res, next) => {
  if (typeof req.url === 'string' && req.url.startsWith('//')) {
    req.url = '/' + req.url.replace(/^\/+/, '');
  }
  next();
});

// Marketing home (JS-rendered). API identity stays on /v1.
const ipaloreHome = require('./public/www/home');
app.get(['/', '/index', '/index.html'], (_req, res) => {
  res.type('html').send(ipaloreHome.render({
    botHandle: process.env.UNL_TELEGRAM_BOT || 'FairDumpBot'
  }));
});
app.get(['/v1', '/v1/'], (_req, res) => {
  res.json({
    ok: true,
    name: API_NAME,
    brand: 'FairDump',
    domain: 'fairdump.com',
    lorePrefix: 'IL',
    health: '/health',
    worker: '/v1/worker',
    panel: '/panel/',
    home: '/',
    decrypt: '/decrypt',
    docs: 'IL- loreID · FairPlay worker · jobs · updates · mail · admin'
  });
});

// App detail + versions + Decrypt UI (optional; Telegram bot is primary).
app.get([
  '/decrypt',
  '/decrypt/',
  '/decrypt/index.html',
  '/v1/decrypt',
  '/v1/decrypt/',
  '/v1/decrypt/index.html',
  '/panel/decrypt',
  '/panel/decrypt/',
  '/panel/decrypt/index.html'
], (_req, res) => {
  res.type('html').send(ipaloreDecrypt.render({
    brand: 'ipalore',
    ownerCode: String(process.env.UNL_OWNER_WORKER_CODE || '').trim().toUpperCase()
  }));
});

// Web admin panel (JS-rendered + AES vault when UNL_ADMIN_TOKEN set).
const ipalorePanel = require('./public/panel/panel');
app.get(['/panel', '/panel/', '/panel/index.html'], (_req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.type('html').send(ipalorePanel.render({
    pageKey: ADMIN_TOKEN || process.env.UNL_PANEL_PAGE_KEY || ''
  }));
});

// Optional boot assets (legacy a-Shell installer tree). Not linked from the
// FairDump marketing site; kept for local tooling / mirrors.
const BOOT_PUBLIC_DIR = path.join(__dirname, 'public', 'boot');
app.use(
  '/boot',
  express.static(BOOT_PUBLIC_DIR, {
    index: 'index.html',
    setHeaders(res, filePath) {
      const base = path.basename(filePath);
      if (base === 'install.sh') {
        res.setHeader('Content-Type', 'text/plain; charset=utf-8');
        res.setHeader('Cache-Control', 'no-cache');
      } else if (base.endsWith('.zip')) {
        res.setHeader('Content-Type', 'application/zip');
        res.setHeader('Cache-Control', 'public, max-age=60');
      } else if (base === 'latest.json') {
        res.setHeader('Cache-Control', 'no-cache');
      }
    }
  })
);
app.get(['/boot', '/boot/'], (_req, res) => {
  res.sendFile(path.join(BOOT_PUBLIC_DIR, 'index.html'));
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
    return res.status(400).json({ error: 'invalid_code', message: 'Expected Fd-XXXXXX-XX (e.g. Fd-AD7B1E-8A); IL-/DB-/AS-/UnL- still accepted' });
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
  appendEvent(db, code, {
    kind: 'role',
    message: `Role set to ${role}${note ? ` · ${note}` : ''}`,
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: { role, note, premiumTouched: wantsPremiumGrant }
  });
  const notifications = [];
  if (prev.role !== role) {
    notifications.push(notifyEntitlementChange(db, code, req.body || {}, {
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
    notifications.push(notifyEntitlementChange(db, code, req.body || {}, {
      templateId: premium.premium ? 'premium_granted' : 'premium_revoked',
      trigger: 'grant',
      role,
      lifetime: premium.premiumLifetime,
      summary: formatPremiumSummary(premium),
      premium
    }));
  }
  saveDb(db);
  res.json({
    ok: true,
    code,
    role,
    note,
    privilege: role,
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
// Optional: notify / notifyMail / notifyPopup (default true) → targeted mail + popup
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

app.delete('/admin/licenses/:code', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  const db = loadDb();
  const existed = Boolean(db.licenses[code]);
  delete db.licenses[code];
  saveDb(db);
  res.json({ ok: true, code, deleted: existed });
});

// Attach a signing certificate to an AS License install (premium users pull via /v1/certificates).
// PUT /admin/licenses/:code/certificates
// Body: { displayName, p12Base64, profileBase64?, password, locked? }
app.put('/admin/licenses/:code/certificates', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const code = normalizeCode(req.params.code);
  if (!isLicenseCode(code)) return res.status(400).json({ error: 'invalid_code' });
  const db = loadDb();
  try {
    const next = attachCertificateToCode(db, code, req.body || {}, { source: 'admin' });
    saveDb(db);
    return res.json({
      ok: true,
      code,
      certificate: {
        id: next.id,
        displayName: next.displayName,
        locked: next.locked,
        attachedAt: next.attachedAt,
        source: next.source
      },
      count: db.certificates[code].length,
      ...premiumPayload(db, code)
    });
  } catch (e) {
    if (e && e.payload) return res.status(e.status || 400).json(e.payload);
    return res.status(500).json({ error: 'attach_failed', message: String(e && e.message || e) });
  }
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
  const next = { ...prev, updatedAt: new Date().toISOString() };
  if (body.reset === true || body.clear === true) {
    delete next.features;
  } else {
    const patch = sanitizeFeaturePatch(body);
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
    next.features = { ...(featureOverridesOf(db, code)), ...patch };
  }
  db.licenses[code] = next;
  const entitlements = entitlementsPayload(db, code);
  appendEvent(db, code, {
    kind: 'features',
    message: body.reset === true || body.clear === true
      ? 'Feature overrides cleared'
      : `Features updated · ${Object.entries(entitlements.featureOverrides)
        .map(([k, v]) => `${k}=${v}`)
        .join(', ') || 'defaults'}`,
    ip: clientIP(req),
    deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
    meta: {
      overrides: entitlements.featureOverrides,
      features: entitlements.features,
      policyLocks: entitlements.policyLocks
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
    const next = {
      ...prev,
      features: { ...(featureOverridesOf(db, code)), ...patch },
      updatedAt: new Date().toISOString()
    };
    db.licenses[code] = next;
    appendEvent(db, code, {
      kind: 'features',
      message: `Bulk features · ${Object.entries(patch).map(([k, v]) => `${k}=${v}`).join(', ')}`,
      ip: clientIP(req),
      deviceModel: (db.installs[code] && db.installs[code].deviceModel) || null,
      meta: { bulk: true, patch, policyLocks: policyLocksOf(db, code) }
    });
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

// Website decrypt + phone worker (pending/claim/artifact/heartbeat).
// Register BEFORE /v1/jobs/:id so "pending" is not captured as an id.
const webDecryptApi = mountWebDecryptWorker({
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
  upsertInstall
});
if (webDecryptApi && typeof webDecryptApi.wakeCode === 'function') {
  workerWake.wakeCode = webDecryptApi.wakeCode;
}

// Admin → phone actions (force update / popup / retry failed decrypt job).
deviceActions.mountRoutes(app, {
  crypto,
  loadDb,
  saveDb,
  normalizeCode,
  isLicenseCode,
  licenseCodeFrom,
  authAdmin,
  appendEvent,
  clientIP,
  wakeCode: (code, extra) => {
    if (typeof workerWake.wakeCode === 'function') workerWake.wakeCode(code, extra);
  },
  loadPopups,
  savePopups,
  asStringList,
});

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

/** Append phone/website progress lines into job.history (dedupe consecutive). */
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
  if (job.history.length > 8000) job.history = job.history.slice(-8000);
  return added;
}

// PATCH /v1/jobs/:id  { phase, status, checkpoint, meta, error, logLines }
app.patch(['/v1/jobs/:id', '/jobs/:id'], (req, res) => {
  const id = String(req.params.id || '').trim();
  const db = loadDb();
  const job = db.jobs[id];
  if (!job) return res.status(404).json({ error: 'job_not_found' });
  const body = req.body || {};
  const now = new Date().toISOString();
  // Capture before meta merge — otherwise a backward client % overwrites and can't clamp.
  const prevProgress = Number(job.meta && job.meta.progressPercent);
  const wasComplete = job.status === 'completed' && job.meta && job.meta.artifactReady === true;
  const nextStatus = body.status != null ? String(body.status) : null;
  const terminalOverride = nextStatus === 'failed' || nextStatus === 'cancelled';
  // Phone progress/log flushes must not reopen a finished artifact job.
  if (wasComplete && !terminalOverride) {
    if (body.phase != null) delete body.phase;
    if (body.status != null) delete body.status;
  }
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

/** Telegram store-bot (XIP) activity — admin token only. */
app.get(['/admin/xip', '/admin/bot/stats'], (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  res.json(loadXipStats());
});

const STORE_BOT_DIR = process.env.STORE_BOT_DIR || '/var/lib/store-bot';
const TG_LOGIN_RPC = process.env.TG_LOGIN_RPC
  || path.join('/opt/store-bot', 'scripts', 'tg_login_rpc.py');

function runTelegramLoginRpc(payload) {
  const input = JSON.stringify(payload || {});
  try {
    const stdout = execFileSync('python3', [TG_LOGIN_RPC], {
      input,
      env: {
        ...process.env,
        STORE_BOT_DIR
      },
      timeout: 120000,
      maxBuffer: 2 * 1024 * 1024,
      encoding: 'utf8'
    });
    const parsed = JSON.parse(String(stdout || '{}'));
    return parsed && typeof parsed === 'object' ? parsed : { ok: false, error: 'bad_rpc_response' };
  } catch (err) {
    let parsed = null;
    try {
      parsed = JSON.parse(String((err && err.stdout) || '{}'));
    } catch (_) {}
    if (parsed && typeof parsed === 'object') return parsed;
    return {
      ok: false,
      error: (err && err.message) ? String(err.message) : 'telegram_rpc_failed'
    };
  }
}

/** In-app Settings › Telegram Connect — Premium user login via Telethon. */
app.get('/admin/telegram/status', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  res.json(runTelegramLoginRpc({ op: 'status' }));
});

app.post('/admin/telegram/connect', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const apiId = Number(body.apiId || body.api_id || 0);
  const apiHash = String(body.apiHash || body.api_hash || '').trim();
  const phone = String(body.phone || '').trim();
  const channel = String(body.channel || body.channelId || '').trim();
  if (!phone) {
    return res.status(400).json({
      ok: false,
      error: 'missing_fields',
      message: 'phone is required (apiId/apiHash reuse saved VPS config when blank)'
    });
  }
  const result = runTelegramLoginRpc({
    op: 'send_code',
    apiId,
    apiHash,
    phone,
    channel
  });
  const code = result && result.ok ? 200 : 400;
  return res.status(code).json(result);
});

app.post('/admin/telegram/code', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  const body = req.body || {};
  const result = runTelegramLoginRpc({
    op: 'sign_in',
    code: String(body.code || '').trim(),
    password: String(body.password || '').trim()
  });
  const code = result && result.ok ? 200 : 400;
  return res.status(code).json(result);
});

app.post('/admin/telegram/disconnect', (req, res) => {
  if (!authAdmin(req)) return res.status(401).json({ error: 'unauthorized' });
  res.json(runTelegramLoginRpc({ op: 'disconnect' }));
});

// --- delvek-boot IPA staging (a-Shell → HTTPS itms-services) ---------------
function bootEscapeXml(s) {
  return String(s || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/"/g, '&quot;');
}

function bootManifestPlist({ ipaUrl, bundleId, version, name }) {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key>
          <string>software-package</string>
          <key>url</key>
          <string>${bootEscapeXml(ipaUrl)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key>
        <string>${bootEscapeXml(bundleId)}</string>
        <key>bundle-version</key>
        <string>${bootEscapeXml(version)}</string>
        <key>kind</key>
        <string>software</string>
        <key>title</key>
        <string>${bootEscapeXml(name)}</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
`;
}

function bootMetaPath(id) {
  return path.join(BOOT_DIR, `${id}.json`);
}

function bootIpaPath(id) {
  return path.join(BOOT_DIR, `${id}.ipa`);
}

function readBootMeta(id) {
  try {
    return JSON.parse(fs.readFileSync(bootMetaPath(id), 'utf8'));
  } catch (_) {
    return null;
  }
}

// ─── Public App Store catalog (delvek-boot / website decrypt) ───────────────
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

app.get(['/v1/store/search', '/store/search'], async (req, res) => {
  const q = String(req.query.q || req.query.term || req.query.url || '').trim();
  const country = String(req.query.country || 'us').trim().toLowerCase() || 'us';
  const pageSizeRaw = Number(req.query.pageSize || req.query.perPage || 0);
  const pageRaw = Number(req.query.page || 1);
  const limitRaw = Number(req.query.limit || 0);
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
    // Bundle id → direct lookup (exact match for delvek-boot auto-pick).
    if (q.includes('.') && !q.includes(' ') && !storeCatalog.looksLikeStoreURL(q)) {
      const byBundle = await storeCatalog.lookupByBundle(q, { country });
      if (byBundle) {
        return res.json({
          ok: true,
          items: [byBundle],
          app: byBundle,
          resolved: true,
          page: 1,
          pageSize: 1,
          total: 1,
          totalPages: 1
        });
      }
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

const platformVersionCache = new Map();
const PLATFORM_VERSION_CACHE_MS = 15 * 60 * 1000;
const PLATFORM_VERSION_CACHE_FILE = path.join(DATA_DIR, 'platform-version-cache.json');

function loadPlatformVersionCache() {
  if (platformVersionCache.size) return;
  try {
    const raw = JSON.parse(fs.readFileSync(PLATFORM_VERSION_CACHE_FILE, 'utf8'));
    for (const [key, row] of Object.entries(raw || {})) {
      if (row && Array.isArray(row.versions) && Date.now() - Number(row.at || 0) < PLATFORM_VERSION_CACHE_MS) {
        platformVersionCache.set(key, { at: Number(row.at), versions: row.versions });
      }
    }
  } catch (_) {}
}

function savePlatformVersionCache() {
  const out = {};
  for (const [key, row] of platformVersionCache.entries()) {
    if (row && Date.now() - Number(row.at || 0) < PLATFORM_VERSION_CACHE_MS) out[key] = row;
  }
  try {
    fs.writeFileSync(PLATFORM_VERSION_CACHE_FILE, JSON.stringify(out));
  } catch (_) {}
}

const platformVersionInflight = new Map();

function platformVersions(adamId, platform) {
  loadPlatformVersionCache();
  const key = `${adamId}:${platform}`;
  const cached = platformVersionCache.get(key);
  if (cached && Date.now() - cached.at < PLATFORM_VERSION_CACHE_MS) {
    return Promise.resolve(cached.versions);
  }
  const pending = platformVersionInflight.get(key);
  if (pending) return pending;
  const script = String(process.env.STORE_PLATFORM_VERSIONS || '/opt/ipalore/store-bot/delvek_boot/platform_versions.py');
  // execFile keeps a slow visionOS or tvOS lookup from blocking search, health, and iPhone versions.
  const job = new Promise((resolve, reject) => {
    execFile('python3', [script, adamId, platform], {
      encoding: 'utf8',
      timeout: 120000,
      maxBuffer: 2 * 1024 * 1024
    }, (err, stdout) => {
      platformVersionInflight.delete(key);
      if (err) {
        reject(err);
        return;
      }
      try {
        const payload = JSON.parse(String(stdout || '').trim() || '{}');
        const versions = Array.isArray(payload.versions) ? payload.versions : [];
        if (versions.length) {
          platformVersionCache.set(key, { at: Date.now(), versions });
          savePlatformVersionCache();
        }
        resolve(versions);
      } catch (parseErr) {
        reject(parseErr);
      }
    });
  });
  platformVersionInflight.set(key, job);
  return job;
}

app.get(['/v1/store/versions', '/store/versions'], async (req, res) => {
  const id = String(req.query.id || req.query.adamId || '').trim();
  const country = String(req.query.country || 'us').trim().toLowerCase() || 'us';
  const platformRaw = String(req.query.platform || 'iphone').trim().toLowerCase();
  const platform = (platformRaw === 'appletv' || platformRaw === 'tvos' || platformRaw === 'tv')
    ? 'appletv'
    : (platformRaw === 'visionos' || platformRaw === 'vision')
      ? 'visionos'
      : (platformRaw === 'ipad' || platformRaw === 'ipados')
        ? 'ipad'
        : (platformRaw === 'watchos' || platformRaw === 'watch')
          ? 'watchos'
          : 'iphone';
  if (!id) return res.status(400).json({ error: 'missing_id' });
  try {
    const versions = platform === 'iphone'
      ? await storeCatalog.getAppVersions(id, { country })
      : await platformVersions(storeCatalog.extractAdamID(id) || id, platform);
    res.json({
      ok: true,
      adamId: storeCatalog.extractAdamID(id) || id,
      count: versions.length,
      versions
    });
  } catch (err) {
    res.status(502).json({ error: 'store_unavailable', message: String(err && err.message || err) });
  }
});

/**
 * PUT /v1/boot/stage — raw IPA body (ZIP magic required).
 * Headers: X-AS-Code, optional X-AS-Filename / X-AS-Bundle-Id / X-AS-Version / X-AS-Name
 */
app.put(
  ['/v1/boot/stage', '/boot/stage'],
  express.raw({ type: () => true, limit: '800mb' }),
  (req, res) => {
    const code = licenseCodeFrom(req, {});
    if (!isLicenseCode(code)) {
      return res.status(400).json({ error: 'invalid_code', message: 'X-DB-Code (or X-AS-Code) required' });
    }
    const body = Buffer.isBuffer(req.body) ? req.body : Buffer.from(req.body || []);
    if (!body.length || body.length < 4 || body[0] !== 0x50 || body[1] !== 0x4b
        || body[2] !== 0x03 || body[3] !== 0x04) {
      return res.status(400).json({
        error: 'invalid_ipa',
        message: 'Body must be a ZIP/IPA (PK\\x03\\x04 magic)'
      });
    }
    fs.mkdirSync(BOOT_DIR, { recursive: true });
    const id = `boot_${Date.now().toString(36)}_${crypto.randomBytes(4).toString('hex')}`;
    const bundleId = String(req.get('x-as-bundle-id') || req.get('x-bundle-id') || 'app.unknown').trim();
    const version = String(req.get('x-as-version') || req.get('x-version') || '1.0').trim();
    const name = String(req.get('x-as-name') || req.get('x-name') || 'App').trim();
    const fileName = String(req.get('x-as-filename') || `${bundleId}-${version}.ipa`)
      .replace(/[^\w.\-]+/g, '_');
    const ipaPath = bootIpaPath(id);
    fs.writeFileSync(ipaPath, body);
    const ipaUrl = `${BOOT_PUBLIC_BASE}/v1/boot/ipa/${id}`;
    const manifestUrl = `${BOOT_PUBLIC_BASE}/v1/boot/manifest/${id}`;
    const itms = `itms-services://?action=download-manifest&url=${encodeURIComponent(manifestUrl)}`;
    const meta = {
      id,
      code,
      bundleId,
      version,
      name,
      fileName,
      size: body.length,
      createdAt: new Date().toISOString(),
      ipaUrl,
      manifestUrl,
      itms
    };
    fs.writeFileSync(bootMetaPath(id), JSON.stringify(meta, null, 2));
    res.status(201).json({ ok: true, ...meta });
  }
);

app.get(['/v1/boot/ipa/:id', '/boot/ipa/:id'], (req, res) => {
  const id = String(req.params.id || '').replace(/[^a-zA-Z0-9_-]/g, '');
  const meta = readBootMeta(id);
  const file = bootIpaPath(id);
  if (!meta || !fs.existsSync(file)) {
    return res.status(404).json({ error: 'not_found' });
  }
  res.setHeader('Content-Type', 'application/octet-stream');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader(
    'Content-Disposition',
    `attachment; filename="${String(meta.fileName || `${id}.ipa`).replace(/"/g, '')}"`
  );
  fs.createReadStream(file).pipe(res);
});

app.get(['/v1/boot/manifest/:id', '/boot/manifest/:id'], (req, res) => {
  const id = String(req.params.id || '').replace(/[^a-zA-Z0-9_-]/g, '');
  const meta = readBootMeta(id);
  if (!meta || !fs.existsSync(bootIpaPath(id))) {
    return res.status(404).json({ error: 'not_found' });
  }
  const plist = bootManifestPlist({
    ipaUrl: meta.ipaUrl || `${BOOT_PUBLIC_BASE}/v1/boot/ipa/${id}`,
    bundleId: meta.bundleId,
    version: meta.version,
    name: meta.name
  });
  res.setHeader('Content-Type', 'application/xml; charset=utf-8');
  res.send(plist);
});

fs.mkdirSync(DATA_DIR, { recursive: true });
fs.mkdirSync(BOOT_DIR, { recursive: true });
fs.mkdirSync(ARTIFACTS_DIR, { recursive: true });
if (!fs.existsSync(DB_PATH)) saveDb(emptyDb());

const server = http.createServer(app);
anisetteProxy.attachUpgrade(server);
server.listen(PORT, '127.0.0.1', () => {
  console.log(`unl-license-api listening on 127.0.0.1:${PORT}`);
  console.log(
    `anisette gateway /anisette → ${anisetteProxy.BACKENDS.length} Mac-ADI backends`
  );
});
