#!/usr/bin/env node
/**
 * Smoke: store bag proxy v3 validation helpers (no network).
 */
'use strict';

const path = require('path');
const proxy = require(path.join(__dirname, '..', 'storeBagProxy'));

function assert(cond, msg) {
  if (!cond) {
    console.error('FAIL:', msg);
    process.exit(1);
  }
}

// Hosts
assert(proxy.hostAllowed('downloaddispatch.itunes.apple.com'), 'dd host');
assert(proxy.hostAllowed('p25-buy.itunes.apple.com'), 'p25');
assert(proxy.hostAllowed('p999-buy.itunes.apple.com'), 'p999');
assert(!proxy.hostAllowed('evil.com'), 'evil host');
assert(!proxy.hostAllowed('127.0.0.1'), 'ipv4');
assert(!proxy.isLiteralIp('buy.itunes.apple.com'), 'not ip');
assert(proxy.isLiteralIp('::1'), 'ipv6');
assert(!proxy.hostAllowed('not-a-buy.itunes.apple.com.evil.com'), 'suffix trap');

// Paths
assert(proxy.pathAllowed('/WebObjects/DownloadDispatch.woa/wa/ent/download'), 'dd path');
assert(proxy.pathAllowed('/WebObjects/MZFinance.woa/wa/buyProduct'), 'buy path');
assert(proxy.pathAllowed('/bag.xml'), 'bag.xml');
assert(!proxy.pathAllowed('/WebObjects/MZFinance.woa/wa/authenticate'), 'no auth path');
assert(!proxy.pathAllowed('/auth/v1/native'), 'no native auth');
assert(!proxy.pathAllowed('/WebObjects/../etc/passwd'), 'traversal');
assert(!proxy.pathAllowed('/%2e%2e/x'), 'encoded dots blocked');

// URL assert
try {
  proxy.assertSafeTarget('https://downloaddispatch.itunes.apple.com/WebObjects/DownloadDispatch.woa/wa/ent/download?guid=1');
} catch (e) {
  assert(false, 'safe target threw: ' + e.message);
}
try {
  proxy.assertSafeTarget('https://user:pass@buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/buyProduct');
  assert(false, 'credentials should fail');
} catch (e) {
  assert(e.code === 'credentials_not_allowed', 'cred code');
}
try {
  proxy.assertSafeTarget('https://buy.itunes.apple.com:8443/WebObjects/MZFinance.woa/wa/buyProduct');
  assert(false, 'port should fail');
} catch (e) {
  assert(e.code === 'port_not_allowed', 'port code');
}
try {
  proxy.assertSafeTarget('https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate');
  assert(false, 'auth path should fail');
} catch (e) {
  assert(e.code === 'path_not_allowed', 'auth path code');
}

// Base64
const ok = Buffer.from('hello').toString('base64');
assert(proxy.decodeBodyBase64(ok).toString() === 'hello', 'b64 roundtrip');
assert(proxy.decodeBodyBase64('').length === 0, 'empty b64');
try {
  proxy.decodeBodyBase64('!!!not-base64!!!');
  assert(false, 'bad b64');
} catch (e) {
  assert(e.code === 'invalid_body_base64', 'bad b64 code');
}
try {
  proxy.decodeBodyBase64('abc'); // bad padding length
  assert(false, 'short b64');
} catch (e) {
  assert(e.code === 'invalid_body_base64', 'short b64 code');
}

// Header injection
const filtered = proxy.filterHeaders({
  'X-Test': 'ok',
  'X-Bad': 'line1\r\nInjected: yes',
  'X-IL-Code': 'IL-SHOULD-STRIP',
  Host: 'evil.example',
  'User-Agent': null,
});
assert(filtered['X-Test'] === 'ok', 'keep header');
assert(!filtered['X-IL-Code'], 'strip license header');
assert(!filtered.Host && !filtered.host, 'strip host');
assert(filtered['X-Bad'] === 'line1Injected: yes' || filtered['X-Bad'] === 'line1Injected: yes'.replace(/\s/g, ''), 'strip crlf');
assert(Object.keys(filtered).some((k) => k.toLowerCase() === 'user-agent'), 'default ua');
assert(filtered['Accept-Encoding'] === 'identity', 'force identity encoding');

const withGzip = proxy.filterHeaders({
  'Accept-Encoding': 'gzip, deflate, br',
  'User-Agent': 'Configurator/2.21',
});
assert(withGzip['Accept-Encoding'] === 'identity', 'override client gzip');
assert(!Object.keys(withGzip).some((k) => k !== 'Accept-Encoding' && k.toLowerCase() === 'accept-encoding'), 'single ae');

console.log('smoke-store-bag-proxy: ok');
