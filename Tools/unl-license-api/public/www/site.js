'use strict';

const { styles } = require('./css');

const MARK_SVG = `
  <svg viewBox="0 0 48 48" fill="none" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
    <path d="M10 28c6-14 22-18 28-8" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/>
    <path d="M14 34c8-10 18-12 24-6" stroke="#fff" stroke-width="3.2" stroke-linecap="round" opacity="0.7"/>
    <circle cx="36" cy="18" r="3.2" fill="#fff"/>
  </svg>
`.trim();

/** Node-rendered AirShare.lol homepage — no committed .html. */
function render() {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>AirShare.lol</title>
  <meta name="description" content="AirShare — DEVICE PASS signing &amp; decrypt toolkit. Made by ᴍƦᴢᴇꜰΛ." />
  <meta name="theme-color" content="#0a0a0b" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Bebas+Neue&amp;family=IBM+Plex+Sans:wght@400;500;600&amp;display=swap" rel="stylesheet" />
  <style>${styles}</style>
</head>
<body>
  <main>
    <div class="mark">${MARK_SVG}</div>
    <h1>Air<span>Share</span>.lol</h1>
    <p class="credit"><strong>Made by ᴍƦᴢᴇꜰΛ</strong></p>
    <div class="line" aria-hidden="true"></div>
    <p class="tag">DEVICE PASS · AS License · sign, decrypt, and install on your terms.</p>
    <div class="cta">
      <a class="btn" href="/v1/decrypt">Decrypt</a>
      <a class="btn ghost" href="/boot/">a-Shell boot</a>
      <a class="btn ghost" href="https://delvek.net">DELvEK.NET</a>
      <a class="btn ghost" href="https://delvek.bot">DELvEK.bot</a>
      <a class="btn ghost" href="/team">Decrypt.team</a>
      <a class="btn ghost" href="/panel/">AS Admin</a>
    </div>
    <footer>Powered by DELvEK.bot</footer>
  </main>
</body>
</html>`;
}

module.exports = { render };
