'use strict';

/**
 * Optional S3 / Cloudflare R2 helpers for decrypt.team IPA uploads.
 * Enabled when UNL_S3_BUCKET + keys + endpoint are set; otherwise callers fall back to VPS POST.
 *
 * Env:
 *   UNL_S3_ENDPOINT          e.g. https://<accountid>.r2.cloudflarestorage.com
 *   UNL_S3_BUCKET
 *   UNL_S3_ACCESS_KEY_ID
 *   UNL_S3_SECRET_ACCESS_KEY
 *   UNL_S3_REGION            default "auto" (R2) or "us-east-1"
 *   UNL_S3_PREFIX            optional key prefix (default "artifacts/")
 */

const crypto = require('crypto');

function clean(value) {
  let s = String(value || '').trim();
  if (
    (s.startsWith('"') && s.endsWith('"') && s.length >= 2) ||
    (s.startsWith("'") && s.endsWith("'") && s.length >= 2)
  ) {
    s = s.slice(1, -1).trim();
  }
  return s;
}

function cfg() {
  const endpoint = clean(process.env.UNL_S3_ENDPOINT).replace(/\/+$/, '');
  const bucket = clean(process.env.UNL_S3_BUCKET);
  const accessKeyId = clean(process.env.UNL_S3_ACCESS_KEY_ID);
  const secretAccessKey = clean(process.env.UNL_S3_SECRET_ACCESS_KEY);
  const region = clean(process.env.UNL_S3_REGION) || 'auto';
  const prefix = clean(process.env.UNL_S3_PREFIX) || 'artifacts/';
  if (!endpoint || !bucket || !accessKeyId || !secretAccessKey) return null;
  return { endpoint, bucket, accessKeyId, secretAccessKey, region, prefix };
}

function isConfigured() {
  return Boolean(cfg());
}

function hmac(key, data) {
  return crypto.createHmac('sha256', key).update(data, 'utf8').digest();
}

function sha256Hex(data) {
  return crypto.createHash('sha256').update(data, 'utf8').digest('hex');
}

function amzDate(d = new Date()) {
  const iso = d.toISOString().replace(/[:-]|\.\d{3}/g, '');
  return { amz: iso, day: iso.slice(0, 8) };
}

function signingKey(secret, day, region, service) {
  const kDate = hmac(`AWS4${secret}`, day);
  const kRegion = hmac(kDate, region);
  const kService = hmac(kRegion, service);
  return hmac(kService, 'aws4_request');
}

function encodePath(key) {
  return String(key)
    .split('/')
    .map((seg) => encodeURIComponent(seg).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`))
    .join('/');
}

function objectUrl(c, key) {
  return `${c.endpoint}/${c.bucket}/${encodePath(key)}`;
}

function artifactKey(jobId, fileName) {
  const c = cfg();
  const safeJob = String(jobId || 'job').replace(/[^\w.\-]+/g, '_');
  const safeName = String(fileName || 'decrypted.ipa').replace(/[^\w.\-]+/g, '_');
  const prefix = (c && c.prefix) || 'artifacts/';
  return `${prefix}${safeJob}/${safeName}`;
}

/**
 * Query-string presigned URL (SigV4) for PUT or GET.
 */
function presign(method, key, { expiresSec = 3600, contentType } = {}) {
  const c = cfg();
  if (!c) return null;
  const service = 's3';
  const { amz, day } = amzDate();
  const credential = `${c.accessKeyId}/${day}/${c.region}/${service}/aws4_request`;
  const signedHeaders = 'host';
  const host = new URL(c.endpoint).host;

  const query = new URLSearchParams();
  query.set('X-Amz-Algorithm', 'AWS4-HMAC-SHA256');
  query.set('X-Amz-Credential', credential);
  query.set('X-Amz-Date', amz);
  query.set('X-Amz-Expires', String(Math.max(60, Math.min(604800, expiresSec))));
  query.set('X-Amz-SignedHeaders', signedHeaders);
  // Canonical query must be sorted.
  const canonicalQuery = [...query.entries()]
    .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0))
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
    .join('&');

  const canonicalHeaders = `host:${host}\n`;
  const canonicalRequest = [
    method.toUpperCase(),
    `/${c.bucket}/${encodePath(key)}`,
    canonicalQuery,
    canonicalHeaders,
    signedHeaders,
    'UNSIGNED-PAYLOAD'
  ].join('\n');

  const stringToSign = [
    'AWS4-HMAC-SHA256',
    amz,
    `${day}/${c.region}/${service}/aws4_request`,
    sha256Hex(canonicalRequest)
  ].join('\n');

  const signature = crypto
    .createHmac('sha256', signingKey(c.secretAccessKey, day, c.region, service))
    .update(stringToSign, 'utf8')
    .digest('hex');

  const url = `${c.endpoint}/${c.bucket}/${encodePath(key)}?${canonicalQuery}&X-Amz-Signature=${signature}`;
  const headers = {};
  if (method.toUpperCase() === 'PUT' && contentType) {
    // Content-Type is not part of the signed headers for this query-style URL;
    // clients may still set it; R2 accepts without for octet-stream.
    headers['Content-Type'] = contentType;
  }
  return { url, method: method.toUpperCase(), headers, key, expiresSec };
}

function presignPut(key, contentType = 'application/octet-stream', expiresSec = 3600) {
  return presign('PUT', key, { expiresSec, contentType });
}

function presignGet(key, expiresSec = 3600) {
  return presign('GET', key, { expiresSec });
}

/** Signed HEAD to verify object exists / size after client PUT. */
async function headObject(key) {
  const c = cfg();
  if (!c) return null;
  const service = 's3';
  const { amz, day } = amzDate();
  const host = new URL(c.endpoint).host;
  const canonicalHeaders = `host:${host}\nx-amz-content-sha256:UNSIGNED-PAYLOAD\nx-amz-date:${amz}\n`;
  const signedHeaders = 'host;x-amz-content-sha256;x-amz-date';
  const canonicalRequest = [
    'HEAD',
    `/${c.bucket}/${encodePath(key)}`,
    '',
    canonicalHeaders,
    signedHeaders,
    'UNSIGNED-PAYLOAD'
  ].join('\n');
  const stringToSign = [
    'AWS4-HMAC-SHA256',
    amz,
    `${day}/${c.region}/${service}/aws4_request`,
    sha256Hex(canonicalRequest)
  ].join('\n');
  const signature = crypto
    .createHmac('sha256', signingKey(c.secretAccessKey, day, c.region, service))
    .update(stringToSign, 'utf8')
    .digest('hex');
  const auth =
    `AWS4-HMAC-SHA256 Credential=${c.accessKeyId}/${day}/${c.region}/${service}/aws4_request, `
    + `SignedHeaders=${signedHeaders}, Signature=${signature}`;

  const res = await fetch(objectUrl(c, key), {
    method: 'HEAD',
    headers: {
      Host: host,
      'x-amz-date': amz,
      'x-amz-content-sha256': 'UNSIGNED-PAYLOAD',
      Authorization: auth
    }
  });
  if (!res.ok) {
    return { ok: false, status: res.status };
  }
  const len = Number(res.headers.get('content-length') || 0);
  return { ok: true, status: res.status, bytes: Number.isFinite(len) ? len : 0 };
}

module.exports = {
  isConfigured,
  artifactKey,
  presignPut,
  presignGet,
  headObject,
  cfg
};
