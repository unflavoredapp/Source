'use strict';

/**
 * AES-256-GCM page vault for /panel.
 * Key = PBKDF2-SHA256(password, salt, 120000 iterations) — mirrored in the browser bootstrap.
 */

const crypto = require('crypto');

const PBKDF2_ITERATIONS = 120_000;
const KEY_LEN = 32;
const IV_LEN = 12;
const SALT_LEN = 16;
const VERSION = 1;

function deriveKey(password, salt) {
  return crypto.pbkdf2Sync(String(password), salt, PBKDF2_ITERATIONS, KEY_LEN, 'sha256');
}

function encryptUtf8(plaintext, password) {
  const salt = crypto.randomBytes(SALT_LEN);
  const iv = crypto.randomBytes(IV_LEN);
  const key = deriveKey(password, salt);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const enc = Buffer.concat([cipher.update(String(plaintext), 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return {
    v: VERSION,
    kdf: 'pbkdf2-sha256',
    iter: PBKDF2_ITERATIONS,
    salt: salt.toString('base64'),
    iv: iv.toString('base64'),
    tag: tag.toString('base64'),
    data: enc.toString('base64'),
  };
}

function decryptUtf8(payload, password) {
  if (!payload || typeof payload !== 'object') {
    throw new Error('invalid_vault');
  }
  const salt = Buffer.from(String(payload.salt || ''), 'base64');
  const iv = Buffer.from(String(payload.iv || ''), 'base64');
  const tag = Buffer.from(String(payload.tag || ''), 'base64');
  const data = Buffer.from(String(payload.data || ''), 'base64');
  if (salt.length !== SALT_LEN || iv.length !== IV_LEN || tag.length !== 16 || !data.length) {
    throw new Error('invalid_vault');
  }
  const iter = Number(payload.iter) > 0 ? Number(payload.iter) : PBKDF2_ITERATIONS;
  const key = crypto.pbkdf2Sync(String(password), salt, iter, KEY_LEN, 'sha256');
  const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(data), decipher.final()]).toString('utf8');
}

module.exports = {
  encryptUtf8,
  decryptUtf8,
  deriveKey,
  PBKDF2_ITERATIONS,
  VERSION,
};
