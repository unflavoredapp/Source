#!/usr/bin/env node
'use strict';

const path = require('path');
const crypto = require('../public/panel/pageCrypto');
const panel = require('../public/panel/panel');
const home = require('../public/www/home');

function assert(cond, msg) {
  if (!cond) {
    console.error('FAIL:', msg);
    process.exit(1);
  }
}

const secret = 'test-admin-token-' + Math.random().toString(36).slice(2);
const plain = 'hello vault <script>ok</script>';
const enc = crypto.encryptUtf8(plain, secret);
assert(enc.v === 1 && enc.data && enc.salt && enc.iv && enc.tag, 'encrypt shape');
assert(crypto.decryptUtf8(enc, secret) === plain, 'roundtrip');
let threw = false;
try {
  crypto.decryptUtf8(enc, 'wrong');
} catch (_) {
  threw = true;
}
assert(threw, 'wrong password fails');

const locked = panel.render({ pageKey: secret });
assert(locked.includes('panelVault') || locked.includes('application/json'), 'locked shell has vault');
assert(!locked.includes('data-action-force'), 'locked shell hides device actions');
assert(locked.includes('Unlock panel'), 'lock CTA');

const open = panel.render({ pageKey: '' });
assert(open.includes('data-action-force'), 'plaintext when no key');
assert(open.includes('bagProxyCard') || open.includes('Store bag proxy'), 'bag proxy strip');

const landing = home.render({ botHandle: 'FairDumpBot' });
assert(landing.includes('ipa') && landing.includes('Lore'), 'home brand');
assert(landing.includes('/decrypt'), 'home decrypt CTA');
assert(landing.includes('t.me/FairDumpBot'), 'home telegram');

console.log('smoke-panel-crypto: ok');
