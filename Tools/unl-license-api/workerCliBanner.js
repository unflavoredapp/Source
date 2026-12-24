'use strict';

/**
 * Shared phone-worker CLI / curl banner.
 * Used by scripts/phone-worker.sh (via node -e) and Express GET /cli.
 * Brands: delvek (delvek.bot) · decryptTeam (decrypt.team) · airshare
 */

// Plain strings only (avoid template literals — ASCII may include backticks).
const HANDLE = 'Mrzefv';
const BRANDS = {
  ipalore: {
    wordmark: 'IPALORE.COM',
    tagline: 'fairplay from the web',
    defaultBase: 'https://fairdump.com'
  },
  delvek: {
    wordmark: 'DELVEK.BOT',
    tagline: 'fairplay from the web',
    defaultBase: 'https://delvek.bot'
  },
  decryptTeam: {
    wordmark: 'DECRYPT.TEAM',
    tagline: 'fairplay from the web',
    defaultBase: 'https://decrypt.team'
  },
  airshare: {
    wordmark: 'AIRSHARE.LOL',
    tagline: 'fairplay from the web',
    defaultBase: 'https://airshare.lol'
  }
};

// Back-compat defaults (decrypt.team historical).
const WORDMARK = BRANDS.decryptTeam.wordmark;
const TAGLINE = BRANDS.decryptTeam.tagline;

function resolveBrand(brand) {
  const key = String(brand || 'ipalore');
  if (key === 'ipalore' || key === 'fairdump.com' || key === 'FairDump') return BRANDS.ipalore;
  if (key === 'delvek' || key === 'delvek.bot' || key === 'delvekBot') return BRANDS.delvek;
  if (key === 'airshare' || key === 'airshare.lol') return BRANDS.airshare;
  if (key === 'decryptTeam' || key === 'decrypt.team') return BRANDS.decryptTeam;
  return BRANDS.ipalore;
}

// Big monospace “Mrzefv” wordmark (# only — survives curl / log panels).
const HANDLE_ART = [
  '#   # ####  ##### ##### ##### #   #',
  '## ## #   #    #  #     #     #   #',
  '# # # ####    #   ####  ####  #   #',
  '#   # #  #   #    #     #      # # ',
  '#   # #   # ##### ##### #       #  '
];
// Back-compat aliases for older “snail” / lock helpers.
const LOCK_LINES = HANDLE_ART;
const SNAIL_LINES = HANDLE_ART;

function padCenter(text, width) {
  const s = String(text || '');
  const w = Math.max(width || 0, s.length);
  const left = Math.floor((w - s.length) / 2);
  return ' '.repeat(left) + s;
}

function brandWidth(wordmark, tagline) {
  const wm = wordmark || WORDMARK;
  const tg = tagline || TAGLINE;
  return HANDLE_ART.reduce((n, line) => Math.max(n, line.length), Math.max(wm.length, tg.length));
}

function snailBrandHtml(opts = {}) {
  const b = resolveBrand(opts.brand);
  const esc = (s) => String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
  const width = brandWidth(b.wordmark, b.tagline);
  const rule = '─'.repeat(Math.max(20, width));
  const markPad = ' '.repeat(Math.max(0, Math.floor((width - b.wordmark.length) / 2)));
  const tagPad = ' '.repeat(Math.max(0, Math.floor((width - b.tagline.length) / 2)));
  return [
    '<span class="art">' + HANDLE_ART.map(esc).join('\n') + '</span>',
    '',
    markPad + '<span class="wordmark">' + esc(b.wordmark) + '</span>',
    tagPad + '<span class="tag">' + esc(b.tagline) + '</span>',
    '<span class="rule">' + rule + '</span>'
  ].join('\n');
}

function snailArt({ color = false, brand } = {}) {
  const b = resolveBrand(brand);
  const orange = color ? '\u001b[38;2;255;122;40m' : '';
  const dim = color ? '\u001b[38;2;143;138;130m' : '';
  const bold = color ? '\u001b[1m' : '';
  const reset = color ? '\u001b[0m' : '';
  const width = brandWidth(b.wordmark, b.tagline);
  return [
    '',
    orange + HANDLE_ART.join('\n') + reset,
    `${bold}${orange}${padCenter(b.wordmark, width)}${reset}`,
    `${dim}${padCenter(b.tagline, width)}${reset}`,
    ''
  ].join('\n');
}

function cliCommands(base, brand) {
  const bBrand = resolveBrand(brand);
  const b = String(base || bBrand.defaultBase).replace(/\/$/, '');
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

function helpText(base, { color = false, brand } = {}) {
  return snailArt({ color, brand }) + '\n' + cliCommands(base, brand);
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
  HANDLE,
  HANDLE_ART,
  LOCK_LINES,
  SNAIL_LINES,
  WORDMARK,
  TAGLINE,
  BRANDS,
  resolveBrand,
  snailArt,
  snailBrandHtml,
  cliCommands,
  helpText,
  wantsPlainText
};
