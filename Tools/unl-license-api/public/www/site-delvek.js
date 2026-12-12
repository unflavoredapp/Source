'use strict';

/**
 * DELvEK.bot index — neon phone → server hero + INSTALL curl on the blue line.
 */
function render() {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>DELvEK.bot</title>
  <meta name="description" content="DELvEK.bot — a-Shell boot. Paste the install line into a-Shell or a-Shell mini." />
  <meta name="theme-color" content="#000000" />
  <style>
    :root {
      color-scheme: dark;
      --bg: #000000;
      --neon: #38f259;
      --neon-dim: rgba(56, 242, 89, 0.45);
      --blue: #2f6bff;
      --ink: #e8e8ea;
      --muted: #6e6e78;
    }
    * { box-sizing: border-box; }
    html, body { height: 100%; }
    body {
      margin: 0;
      min-height: 100vh;
      background: var(--bg);
      color: var(--ink);
      font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      padding: 2rem 1.25rem 3rem;
      overflow-x: hidden;
    }

    .brand {
      position: absolute;
      top: 1.25rem;
      left: 1.35rem;
      font-size: 0.95rem;
      letter-spacing: 0.06em;
      font-weight: 600;
      opacity: 0;
      animation: fade 700ms ease 200ms forwards;
    }
    .brand span { color: var(--neon); }

    .stage {
      width: min(28rem, 92vw);
      display: grid;
      place-items: center;
      margin: 0 auto 2.5rem;
      animation: rise 800ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
    }

    .hero {
      width: min(22rem, 88vw);
      height: auto;
      overflow: visible;
      filter: drop-shadow(0 0 18px rgba(56, 242, 89, 0.28));
    }
    .hero .glow { animation: pulse 3.2s ease-in-out infinite; }
    .hero .dash {
      stroke-dasharray: 6 7;
      animation: dash 1.6s linear infinite;
    }
    .hero .cursor {
      animation: blink 1.05s steps(1) infinite;
    }

    .install-zone {
      width: min(40rem, 94vw);
      position: relative;
      padding-top: 0.35rem;
      animation: rise 900ms cubic-bezier(0.2, 0.8, 0.2, 1) 120ms both;
    }

    .blue-line {
      display: block;
      width: 100%;
      height: 14px;
      margin: 0 0 1.1rem;
      overflow: visible;
    }
    .blue-line path {
      fill: none;
      stroke: var(--blue);
      stroke-width: 7;
      stroke-linecap: round;
      stroke-linejoin: round;
      filter: drop-shadow(0 0 10px rgba(47, 107, 255, 0.55));
    }

    .install-zone label {
      display: block;
      font-size: 0.72rem;
      color: var(--muted);
      text-transform: uppercase;
      letter-spacing: 0.14em;
      margin: 0 0 0.55rem;
    }
    .install-zone pre {
      margin: 0;
      padding: 1rem 1.1rem;
      border-radius: 10px;
      background: #0c0c10;
      border: 1px solid #24242c;
      color: var(--neon);
      font-size: clamp(0.78rem, 2.8vw, 0.92rem);
      overflow-x: auto;
      white-space: pre-wrap;
      word-break: break-all;
      box-shadow: 0 0 0 1px rgba(56, 242, 89, 0.04), 0 18px 40px rgba(0, 0, 0, 0.45);
    }

    .links {
      margin-top: 1.1rem;
      display: flex;
      flex-wrap: wrap;
      gap: 0.55rem;
    }
    .links a {
      display: inline-block;
      padding: 0.5rem 0.85rem;
      border-radius: 8px;
      text-decoration: none;
      font-size: 0.8rem;
      font-weight: 600;
      color: #0a0a0b;
      background: var(--neon);
    }
    .links a.ghost {
      background: transparent;
      color: #c8c8d0;
      border: 1px solid #2e2e38;
      font-weight: 500;
    }

    footer {
      margin-top: 1.75rem;
      font-size: 0.72rem;
      color: #4a4a54;
      text-align: center;
    }

    @keyframes rise {
      from { opacity: 0; transform: translateY(14px); }
      to { opacity: 1; transform: none; }
    }
    @keyframes fade {
      from { opacity: 0; }
      to { opacity: 1; }
    }
    @keyframes pulse {
      0%, 100% { opacity: 1; }
      50% { opacity: 0.72; }
    }
    @keyframes blink {
      0%, 45% { opacity: 1; }
      50%, 100% { opacity: 0; }
    }
    @keyframes dash {
      to { stroke-dashoffset: -26; }
    }

    @media (max-width: 420px) {
      .brand { left: 1rem; top: 1rem; font-size: 0.85rem; }
      .stage { margin-bottom: 1.75rem; }
    }
  </style>
</head>
<body>
  <div class="brand">DELvEK<span>.bot</span></div>

  <div class="stage" aria-hidden="true">
    <svg class="hero" viewBox="0 0 360 300" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="Phone shell linked to server">
      <defs>
        <filter id="soft" x="-40%" y="-40%" width="180%" height="180%">
          <feGaussianBlur stdDeviation="1.2" result="b"/>
          <feMerge>
            <feMergeNode in="b"/>
            <feMergeNode in="SourceGraphic"/>
          </feMerge>
        </filter>
      </defs>

      <!-- Phone -->
      <g class="glow" filter="url(#soft)" fill="none" stroke="#38f259" stroke-width="3.2" stroke-linejoin="round">
        <rect x="108" y="36" width="120" height="228" rx="26"/>
        <rect x="118" y="52" width="100" height="188" rx="12" stroke-width="2.2" opacity="0.85"/>
        <path d="M148 44 h40" stroke-width="3.5" stroke-linecap="round"/>
      </g>

      <!-- Prompt >_ -->
      <g class="glow" fill="#38f259" filter="url(#soft)">
        <text x="168" y="158" text-anchor="middle"
              font-family="ui-monospace, Menlo, Consolas, monospace"
              font-size="42" font-weight="700">&gt;</text>
        <rect class="cursor" x="186" y="142" width="22" height="4" rx="1.5"/>
      </g>

      <!-- Dashed link phone → server -->
      <path class="dash glow" d="M228 70 C268 42, 292 58, 304 88"
            fill="none" stroke="#38f259" stroke-width="2.4" stroke-linecap="round"
            filter="url(#soft)"/>

      <!-- Server -->
      <g class="glow" filter="url(#soft)" fill="none" stroke="#38f259" stroke-width="2.4" stroke-linejoin="round">
        <rect x="292" y="96" width="46" height="14" rx="3"/>
        <rect x="292" y="114" width="46" height="14" rx="3"/>
        <rect x="292" y="132" width="46" height="14" rx="3"/>
        <path d="M300 146 v8 M330 146 v8" stroke-width="2.2"/>
        <path d="M296 154 h38" stroke-width="2.6" stroke-linecap="round"/>
        <circle cx="304" cy="103" r="1.6" fill="#38f259" stroke="none"/>
        <circle cx="304" cy="121" r="1.6" fill="#38f259" stroke="none"/>
        <circle cx="304" cy="139" r="1.6" fill="#38f259" stroke="none"/>
      </g>
    </svg>
  </div>

  <section class="install-zone">
    <svg class="blue-line" viewBox="0 0 640 16" preserveAspectRatio="none" aria-hidden="true">
      <path d="M8 9 C70 3, 120 13, 190 8 S310 3, 380 10 S500 4, 580 9 S620 12, 632 8"/>
    </svg>
    <label>Install</label>
    <pre id="line">curl -fsSL https://delvek.bot/boot/install.sh | sh</pre>
    <div class="links">
      <a href="/boot/install.sh">install.sh</a>
      <a class="ghost" href="/boot/delvek-boot.zip">delvek-boot.zip</a>
      <a class="ghost" href="/boot/latest.json">latest.json</a>
    </div>
    <footer>Paste into a-Shell or a-Shell mini · DB Identity · FairPlayedWork · certificates drop</footer>
  </section>
</body>
</html>`;
}

module.exports = { render };
