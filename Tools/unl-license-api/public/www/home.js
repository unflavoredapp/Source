'use strict';

/**
 * FairDump marketing home — Node render (same pattern as decrypt.js / panel.js).
 */

const { styles } = require('./css');

const MARK_SVG = `<svg viewBox="0 0 64 64" fill="none" aria-hidden="true">
  <path d="M12 40c8-18 32-18 40 0" stroke="currentColor" stroke-width="4" stroke-linecap="round"/>
  <circle cx="32" cy="24" r="10" stroke="currentColor" stroke-width="4"/>
  <path d="M22 48h20" stroke="currentColor" stroke-width="4" stroke-linecap="round"/>
</svg>`;

function render(opts = {}) {
  const bot = String(opts.botHandle || process.env.UNL_TELEGRAM_BOT || 'FairDumpBot').replace(/^@/, '');
  const decryptPath = opts.decryptPath || '/decrypt';
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>FairDump</title>
  <meta name="description" content="FairPlay decrypt from the web — search the App Store, run on your phone, download the IPA. No Apple ID on the site." />
  <meta name="theme-color" content="#0a0a0b" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Bebas+Neue&amp;family=IBM+Plex+Sans:wght@400;500;600;700&amp;display=swap" rel="stylesheet" />
  <style>${styles}
  .mark { color: #fff; }
  .mark svg { width: 38px; height: 38px; color: #fff; }
  </style>
</head>
<body>
  <main>
    <div class="mark" aria-hidden="true">${MARK_SVG}</div>
    <h1>ipa<span>Lore</span></h1>
    <p class="credit">FairPlay from the web · <strong>fairdump.com</strong></p>
    <div class="line" aria-hidden="true"></div>
    <p class="tag">Search any App Store app, decrypt on your linked phone, and download the IPA. No Apple ID on this site.</p>
    <div class="cta">
      <a class="btn" href="${decryptPath}">Open Decrypt</a>
      <a class="btn ghost" href="https://t.me/${bot}" rel="noopener">@${bot}</a>
    </div>
    <footer>IL- loreID · phone worker · VPS jobs</footer>
  </main>
</body>
</html>`;
}

module.exports = { render };
