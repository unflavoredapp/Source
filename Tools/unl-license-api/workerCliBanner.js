'use strict';

/**
 * Shared Decrypt.team phone-worker CLI / curl banner.
 * Used by scripts/phone-worker.sh (via node -e) and Express GET /cli.
 */

// Plain strings only (avoid template literals — ASCII may include backticks).
// Unlocked padlock: shackle open on the right. Keep columns monospace-aligned.
const LOCK_LINES = [
  '              __',
  '             /  \\',
  '             |  |',
  "          .--'  |",
  '         |  .-.  |',
  '         | |   | |',
  '         | |___| |',
  '         |       |',
  "          '-----'"
];
// Back-compat alias for older CLI helpers that still say “snail”.
const SNAIL_LINES = LOCK_LINES;

const WORDMARK = 'DECRYPT.TEAM';
const TAGLINE = 'fairplay from the web';

function padCenter(text, width) {
  const s = String(text || '');
  const w = Math.max(width || 0, s.length);
  const left = Math.floor((w - s.length) / 2);
  return ' '.repeat(left) + s;
}

function brandWidth() {
  return LOCK_LINES.reduce((n, line) => Math.max(n, line.length), 0);
}

function snailBrandHtml() {
  const esc = (s) => String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
  const width = brandWidth();
  const rule = '─'.repeat(Math.max(20, width));
  const markPad = ' '.repeat(Math.max(0, Math.floor((width - WORDMARK.length) / 2)));
  const tagPad = ' '.repeat(Math.max(0, Math.floor((width - TAGLINE.length) / 2)));
  return [
    LOCK_LINES.map(esc).join('\n'),
    '',
    markPad + '<span class="wordmark">' + esc(WORDMARK) + '</span>',
    tagPad + '<span class="tag">' + esc(TAGLINE) + '</span>',
    '<span class="rule">' + rule + '</span>'
  ].join('\n');
}

function snailArt({ color = false } = {}) {
  const orange = color ? '\u001b[38;2;255;122;40m' : '';
  const dim = color ? '\u001b[38;2;143;138;130m' : '';
  const bold = color ? '\u001b[1m' : '';
  const reset = color ? '\u001b[0m' : '';
  const width = brandWidth();
  const mark = padCenter(WORDMARK, width);
  const tag = padCenter(TAGLINE, width);
  return [
    '',
    orange + LOCK_LINES.join('\n') + reset,
    `${bold}${orange}${mark}${reset}`,
    `${dim}${tag}${reset}`,
    ''
  ].join('\n');
}

function cliCommands(base = 'https://decrypt.team') {
  const b = String(base || 'https://decrypt.team').replace(/\/$/, '');
  return [
    `Base  ${b}`,
    '',
    'CLI   ./scripts/phone-worker.sh <cmd>',
    '      ./scripts/decrypt <cmd>          (branded alias)',
    '',
    'Commands',
    '  online                         Public capacity (online / busy / armed / idle)',
    '  stats                          Platform stats (+ phone worker counts)',
    '  list                           Admin list of installs with worker beats',
    '  status <code>                  Worker status + pending count',
    '  beat <code> [options]          Heartbeat (armed / busy / status / job)',
    '  pending <code>                 Pending web-decrypt jobs',
    '  queue <code> --adam ID --version-id EVID [--name] [--version]',
    '  job <id>                       Poll job / download path',
    '  claim <code> <id>              Claim a pending job',
    '  listen <code>                  SSE wake stream',
    '  download <id> [file.ipa]       Download completed IPA',
    '  watch [seconds] [--workers|--stats]',
    '',
    'HTTP (same host)',
    '  GET  /cli  or  /v1/worker/help     this banner (text/plain)',
    '  GET  /v1/worker/online             capacity JSON',
    '  GET  /v1/platform/stats            landing counters JSON',
    '  POST /v1/worker/heartbeat          phone keep-alive',
    '  GET  /v1/worker?code=AS-…          this phone’s status',
    '  GET  /v1/jobs/pending?code=AS-…    pending jobs',
    '  GET  /v1/jobs/pending/stream       SSE wake',
    '  POST /v1/web/decrypt               queue a decrypt',
    '  GET  /v1/web/decrypt/:id           poll / download path',
    '  GET  /admin/workers                admin list (bearer)',
    '',
    'Env   UNL_API_BASE  UNL_ADMIN_TOKEN  UNL_ENV_FILE',
    `Tip   curl -sS ${b}/cli`,
    ''
  ].join('\n');
}

function helpText(base, { color = false } = {}) {
  return snailArt({ color }) + '\n' + cliCommands(base);
}

function wantsPlainText(req) {
  const accept = String((req && req.get && req.get('accept')) || '').toLowerCase();
  if (!accept || accept === '*/*') return true;
  if (accept.includes('text/plain')) return true;
  if (accept.includes('text/html') && !accept.includes('application/json')) return true;
  const ua = String((req && req.get && req.get('user-agent')) || '').toLowerCase();
  if (/\bcurl\b|\bwget\b|\bhttpie\b/.test(ua) && !accept.includes('application/json')) {
    return true;
  }
  return false;
}

module.exports = {
  LOCK_LINES,
  SNAIL_LINES,
  WORDMARK,
  TAGLINE,
  snailArt,
  snailBrandHtml,
  cliCommands,
  helpText,
  wantsPlainText
};
