'use strict';

/**
 * DELvEK.bot index — same layout as /boot/, branded for this host.
 * Public; no admin token.
 */
function render() {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>DELvEK.bot</title>
  <meta name="description" content="Install DELvEK boot in a-Shell — Browse, Safari OTA, decrypt.team." />
  <meta name="theme-color" content="#0a0a0b" />
  <style>
    :root { color-scheme: dark; }
    * { box-sizing: border-box; }
    body {
      margin: 0; min-height: 100vh; display: grid; place-items: center;
      font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
      background: #0a0a0b; color: #e8e8ea;
      background-image:
        radial-gradient(ellipse 80% 50% at 50% -20%, rgba(56, 242, 89, 0.12), transparent),
        linear-gradient(180deg, #0a0a0b, #111114);
    }
    main { width: min(40rem, 92vw); padding: 2rem 0 3rem; }
    h1 { font-size: 1.35rem; font-weight: 600; letter-spacing: 0.04em; margin: 0 0 0.4rem; }
    h1 span { color: #38f259; }
    p { margin: 0 0 1.25rem; color: #9a9aa3; font-size: 0.9rem; line-height: 1.5; }
    label { display: block; font-size: 0.72rem; color: #6e6e78; text-transform: uppercase; letter-spacing: 0.12em; margin-bottom: 0.5rem; }
    pre {
      margin: 0; padding: 1rem 1.1rem; border-radius: 10px;
      background: #121216; border: 1px solid #24242c;
      color: #38f259; font-size: 0.85rem; overflow-x: auto; white-space: pre-wrap; word-break: break-all;
    }
    .row { display: flex; flex-wrap: wrap; gap: 0.6rem; margin-top: 1.25rem; }
    a.btn {
      display: inline-block; padding: 0.55rem 0.9rem; border-radius: 8px;
      background: #38f259; color: #0a0a0b; text-decoration: none; font-size: 0.82rem; font-weight: 600;
    }
    a.ghost { background: transparent; color: #c8c8d0; border: 1px solid #2e2e38; }
    footer { margin-top: 2rem; font-size: 0.75rem; color: #5a5a64; }
  </style>
</head>
<body>
  <main>
    <h1>DELvEK<span>.bot</span></h1>
    <p>a-Shell bootstrapper — live repo browse, Safari OTA install, decrypt.team. Paste into a-Shell or a-Shell mini:</p>
    <label>Install</label>
    <pre id="line">curl -fsSL https://delvek.bot/boot/install.sh | sh</pre>
    <div class="row">
      <a class="btn" href="/boot/install.sh">install.sh</a>
      <a class="btn ghost" href="/boot/delvek-boot.zip">delvek-boot.zip</a>
      <a class="btn ghost" href="/boot/latest.json">latest.json</a>
    </div>
    <footer>Primary: delvek.bot/boot · mirrors: delvek.net · airshare.lol · GitHub</footer>
  </main>
</body>
</html>`;
}

module.exports = { render };
