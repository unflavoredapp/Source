'use strict';

/**
 * App Store catalog helpers for the public /decrypt website.
 * Mirrors the iOS app's name/URL resolve + version listing (iTunes + AMP + bilin/agzy).
 */

const DEFAULT_COUNTRY = 'us';
const USER_AGENT =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';

function extractAdamID(raw) {
  const text = String(raw || '').trim();
  if (!text) return null;
  if (/^\d{5,}$/.test(text)) return text;
  // https://apps.apple.com/.../id389801252 or .../app/id389801252?...
  const m = text.match(/\/id(\d{5,})\b/i) || text.match(/[?&]id=(\d{5,})\b/i);
  return m ? m[1] : null;
}

function looksLikeStoreURL(raw) {
  const t = String(raw || '').toLowerCase();
  return t.includes('apps.apple.com') || t.includes('itunes.apple.com');
}

async function fetchJSON(url, { headers = {}, timeoutMs = 15000 } = {}) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetch(url, {
      signal: ctrl.signal,
      headers: {
        Accept: 'application/json',
        'User-Agent': USER_AGENT,
        ...headers
      }
    });
    if (!res.ok) {
      const err = new Error(`http_${res.status}`);
      err.status = res.status;
      throw err;
    }
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}

function asStringList(value) {
  if (!Array.isArray(value)) return [];
  return value.map((v) => String(v || '').trim()).filter(Boolean);
}

function mapItunesResult(row) {
  if (!row || typeof row !== 'object') return null;
  const trackId = Number(row.trackId || row.adamId || 0);
  if (!trackId) return null;
  const screenshots = [
    ...asStringList(row.screenshotUrls),
    ...asStringList(row.ipadScreenshotUrls)
  ];
  const fileSizeBytes = row.fileSizeBytes != null ? Number(row.fileSizeBytes) : null;
  return {
    trackId,
    trackName: String(row.trackName || row.name || 'App'),
    bundleId: String(row.bundleId || row.bundleID || ''),
    version: String(row.version || ''),
    artistName: String(row.artistName || row.sellerName || ''),
    sellerName: String(row.sellerName || row.artistName || ''),
    artworkUrl512: String(row.artworkUrl512 || row.artworkUrl100 || row.artworkUrl60 || ''),
    price: row.price != null ? Number(row.price) : null,
    currency: row.currency ? String(row.currency) : null,
    country: row.country ? String(row.country) : null,
    description: row.description ? String(row.description) : null,
    releaseNotes: row.releaseNotes ? String(row.releaseNotes) : null,
    fileSizeBytes: Number.isFinite(fileSizeBytes) ? fileSizeBytes : null,
    currentVersionReleaseDate: row.currentVersionReleaseDate
      ? String(row.currentVersionReleaseDate)
      : (row.releaseDate ? String(row.releaseDate) : null),
    contentAdvisoryRating: row.contentAdvisoryRating ? String(row.contentAdvisoryRating) : null,
    averageUserRating: row.averageUserRating != null ? Number(row.averageUserRating) : null,
    userRatingCount: row.userRatingCount != null ? Number(row.userRatingCount) : null,
    screenshotUrls: screenshots.slice(0, 12),
    genres: asStringList(row.genres).slice(0, 6)
  };
}

async function searchCatalog(term, { country = DEFAULT_COUNTRY, limit = 12 } = {}) {
  const q = String(term || '').trim();
  if (!q) return [];
  const url =
    `https://itunes.apple.com/search?term=${encodeURIComponent(q)}`
    + `&entity=software&limit=${Math.max(1, Math.min(25, Number(limit) || 12))}`
    + `&country=${encodeURIComponent(String(country || DEFAULT_COUNTRY).toLowerCase())}`;
  const data = await fetchJSON(url);
  const rows = Array.isArray(data && data.results) ? data.results : [];
  return rows.map(mapItunesResult).filter(Boolean);
}

async function lookupById(adamId, { country = DEFAULT_COUNTRY } = {}) {
  const id = extractAdamID(adamId) || String(adamId || '').trim();
  if (!id) return null;
  const url =
    `https://itunes.apple.com/lookup?id=${encodeURIComponent(id)}`
    + `&country=${encodeURIComponent(String(country || DEFAULT_COUNTRY).toLowerCase())}`;
  const data = await fetchJSON(url);
  const rows = Array.isArray(data && data.results) ? data.results : [];
  return mapItunesResult(rows[0]) || null;
}

async function lookupByBundle(bundleId, { country = DEFAULT_COUNTRY } = {}) {
  const bid = String(bundleId || '').trim();
  if (!bid) return null;
  const url =
    `https://itunes.apple.com/lookup?bundleId=${encodeURIComponent(bid)}`
    + `&country=${encodeURIComponent(String(country || DEFAULT_COUNTRY).toLowerCase())}`;
  const data = await fetchJSON(url);
  const rows = Array.isArray(data && data.results) ? data.results : [];
  return mapItunesResult(rows[0]) || null;
}

async function resolveApp(raw, { country = DEFAULT_COUNTRY } = {}) {
  const trimmed = String(raw || '').trim();
  if (!trimmed) return null;
  const adam = extractAdamID(trimmed);
  if (adam) {
    // A numeric id is an exact lookup. Falling through to text search returns
    // unrelated apps whose descriptions happen to contain those digits.
    return await lookupById(adam, { country });
  }
  if (trimmed.includes('.') && !trimmed.includes(' ') && !looksLikeStoreURL(trimmed)) {
    const hit = await lookupByBundle(trimmed, { country });
    if (hit) return hit;
  }
  const results = await searchCatalog(trimmed, { country, limit: 5 });
  return results[0] || null;
}

function parseLooseDate(value) {
  if (!value) return null;
  const s = String(value).trim();
  if (!s) return null;
  const d = new Date(s);
  if (!Number.isNaN(d.getTime())) return d.toISOString();
  // yyyy-MM-dd HH:mm:ss
  const m = s.match(/^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})/);
  if (m) {
    const iso = new Date(`${m[1]}T${m[2]}Z`);
    if (!Number.isNaN(iso.getTime())) return iso.toISOString();
  }
  return null;
}

function compareVersionStrings(a, b) {
  const pa = String(a || '').split(/[^\d]+/).filter(Boolean).map((n) => Number(n) || 0);
  const pb = String(b || '').split(/[^\d]+/).filter(Boolean).map((n) => Number(n) || 0);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i += 1) {
    const da = pa[i] || 0;
    const db = pb[i] || 0;
    if (da !== db) return da > db ? 1 : -1;
  }
  return 0;
}

function normalizeVersions(list) {
  const out = [];
  const seen = new Set();
  for (const row of list || []) {
    if (!row) continue;
    const versionString = String(row.versionString || row.version || '').trim();
    const versionId = String(row.versionId || row.externalId || '').trim();
    if (!versionString && !versionId) continue;
    const key = `${versionId}|${versionString}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({
      versionString: versionString || versionId,
      versionId: versionId || null,
      releaseDate: row.releaseDate || null,
      isCurrent: row.isCurrent === true
    });
  }
  out.sort((a, b) => {
    if (a.releaseDate && b.releaseDate) {
      return String(b.releaseDate).localeCompare(String(a.releaseDate));
    }
    return compareVersionStrings(b.versionString, a.versionString);
  });
  if (out.length && !out.some((v) => v.isCurrent)) out[0].isCurrent = true;
  return out;
}

async function versionsFromAmp(adamId, { country = DEFAULT_COUNTRY } = {}) {
  const id = extractAdamID(adamId) || String(adamId || '').trim();
  if (!id) return [];
  const url =
    `https://amp-api-edge.apps.apple.com/v1/catalog/${encodeURIComponent(String(country || DEFAULT_COUNTRY).toLowerCase())}`
    + `/apps/${encodeURIComponent(id)}?platform=web&extend=versionHistory`;
  try {
    const data = await fetchJSON(url, {
      headers: {
        Origin: 'https://apps.apple.com',
        Referer: 'https://apps.apple.com/',
        Authorization: 'Bearer eyJhbGciOiJFUzI1NiIsInR5cCI6IkpXVCIsImtpZCI6IlU0MzRGSFNEIn0.eyJpc3MiOiJBTVBXZWJCdW5kbGUiLCJpYXQiOjE3MzAwMDAwMDAsImV4cCI6MjA0NTU3NjAwMH0.signature'
      },
      timeoutMs: 12000
    });
    const attrs =
      (data && data.data && data.data[0] && data.data[0].attributes)
      || (data && data.attributes)
      || {};
    let raw = attrs.versionHistory;
    if ((!Array.isArray(raw) || !raw.length) && attrs.platformAttributes) {
      for (const platform of Object.values(attrs.platformAttributes || {})) {
        if (platform && Array.isArray(platform.versionHistory) && platform.versionHistory.length) {
          raw = platform.versionHistory;
          break;
        }
      }
    }
    if (!Array.isArray(raw)) return [];
    return raw.map((item) => ({
      versionString: String(item.versionDisplay || item.versionString || item.version || ''),
      versionId: item.externalId != null
        ? String(item.externalId)
        : (item.versionId != null ? String(item.versionId) : null),
      releaseDate: parseLooseDate(item.releaseDate || item.displayableReleaseDate || item.date)
    }));
  } catch (_) {
    return [];
  }
}

async function versionsFromBilin(adamId) {
  const id = extractAdamID(adamId) || String(adamId || '').trim();
  if (!id) return [];
  // Match iOS StoreClient: apis.bilin.eu.org/history/:id (api.bilin.eu.org/getAppVersions often stalls).
  const urls = [
    `https://apis.bilin.eu.org/history/${encodeURIComponent(id)}`,
    `https://api.bilin.eu.org/getAppVersions?id=${encodeURIComponent(id)}`
  ];
  for (const url of urls) {
    try {
      const data = await fetchJSON(url, { timeoutMs: 10000 });
      const list = Array.isArray(data && data.data) ? data.data : [];
      if (!list.length) continue;
      return list.map((info) => ({
        versionString: String(info.bundle_version || info.version || ''),
        versionId: info.external_identifier != null
          ? String(info.external_identifier)
          : (info.externalId != null ? String(info.externalId) : null),
        releaseDate: parseLooseDate(info.created_at || info.createdAt)
      }));
    } catch (_) {
      // try next mirror
    }
  }
  return [];
}

async function versionsFromAgzy(adamId) {
  const id = extractAdamID(adamId) || String(adamId || '').trim();
  if (!id) return [];
  try {
    const data = await fetchJSON(
      `https://app.agzy.cn/searchVersion?appid=${encodeURIComponent(id)}`,
      { timeoutMs: 12000 }
    );
    const list = Array.isArray(data && data.data) ? data.data : [];
    return list.map((info) => ({
      versionString: String(info.version || ''),
      versionId: info.versionId != null ? String(info.versionId) : null,
      releaseDate: parseLooseDate(info.createTime)
    }));
  } catch (_) {
    return [];
  }
}

function versionListScore(list) {
  const rows = Array.isArray(list) ? list : [];
  const withEvid = rows.filter((v) => v && v.versionId).length;
  // Prefer evid-backed history over longer empty shells (iTunes history has no evid).
  return (withEvid * 1000) + rows.length;
}

async function getAppVersions(adamId, { country = DEFAULT_COUNTRY } = {}) {
  const tasks = [
    versionsFromAmp(adamId, { country }),
    versionsFromBilin(adamId),
    versionsFromAgzy(adamId)
  ];
  const settled = await Promise.allSettled(tasks);
  let best = [];
  let bestScore = -1;
  for (const result of settled) {
    if (result.status !== 'fulfilled') continue;
    const list = normalizeVersions(result.value);
    const score = versionListScore(list);
    if (score > bestScore) {
      best = list;
      bestScore = score;
    }
  }
  return best;
}

module.exports = {
  extractAdamID,
  looksLikeStoreURL,
  searchCatalog,
  lookupById,
  lookupByBundle,

  resolveApp,
  getAppVersions
};
