'use strict';

const { styles } = require('./css');

const MARK_SVG = `
  <svg viewBox="0 0 48 48" fill="none" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
    <path d="M12 34 V14 h8 l6 14 6-14 h8 v20 h-7 V24 l-5 10 h-4 l-5-10 v10 z" fill="#38f259"/>
  </svg>
`.trim();

/** Node-rendered DELvEK.bot homepage — public, no admin token. */
function render() {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>DELvEK.bot</title>
  <meta name="description" content="DELvEK.bot — a-Shell boot, Browse, Safari OTA, decrypt.team." />
  <meta name="theme-color" content="#0a0a0b" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Bebas+Neue&amp;family=IBM+Plex+Sans:wght@400;500;600&amp;family=IBM+Plex+Mono:wght@400;500&amp;display=swap" rel="stylesheet" />
  <style>${styles}
    :root { --accent: #38f259; }
    body {
      background:
        radial-gradient(1100px 520px at 12% -8%, rgba(56, 242, 89, 0.16), transparent 55%),
        radial-gradient(900px 480px at 100% 8%, rgba(56, 242, 89, 0.06), transparent 50%),
        linear-gradient(180deg, #121214 0%, #0a0a0b 48%, #070708 100%);
    }
    .mark {
      background: linear-gradient(145deg, rgba(56,242,89,0.95), rgba(20,120,40,0.55) 55%, rgba(20,20,22,0.9));
      box-shadow: 0 18px 50px rgba(56, 242, 89, 0.18);
    }
    h1 span { color: #38f259; }
    .install {
      margin: 1.4rem auto 0;
      max-width: 36rem;
      text-align: left;
      padding: 0.95rem 1.05rem;
      border-radius: 12px;
      background: #121216;
      border: 1px solid rgba(255,255,255,0.08);
      font-family: "IBM Plex Mono", ui-monospace, monospace;
      font-size: 0.82rem;
      color: #38f259;
      overflow-x: auto;
      white-space: pre-wrap;
      word-break: break-all;
    }
    .hint { margin-top: 0.65rem; color: var(--muted); font-size: 0.85rem; }
  </style>
</head>
<body>
  <main>
    <div class="mark">${MARK_SVG}</div>
    <h1>DELvEK<span>.bot</span></h1>
    <p class="credit"><strong>a-Shell bootstrap</strong></p>
    <div class="line" aria-hidden="true"></div>
    <p class="tag">Browse · Safari OTA · decrypt.team · Login / Guest · account certs</p>
    <pre class="install" id="line">curl -fsSL https://delvek.bot/boot/install.sh | sh</pre>
    <p class="hint">Paste into a-Shell or a-Shell mini (App Store).</p>
    <div class="cta">
      <a class="btn" href="/boot/">Open /boot</a>
      <a class="btn ghost" href="https://delvek.net">DELvEK.NET</a>
      <a class="btn ghost" href="/panel/">AS Admin</a>
    </div>
    <footer>Shell + license API · worker API under /api</footer>
  </main>
</body>
</html>`;
}

module.exports = { render };
