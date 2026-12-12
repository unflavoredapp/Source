'use strict';

/**
 * DELvEK.bot index — app iPhone render → server hero + INSTALL curl.
 */
function render(opts = {}) {
  const hits = Number.isFinite(Number(opts && opts.hits))
    ? Math.max(0, Math.floor(Number(opts.hits)))
    : 0;
  const hitsLabel = hits.toLocaleString('en-US');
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
    .hero .phone {
      filter: drop-shadow(0 0 14px rgba(56, 242, 89, 0.22));
    }

    .install-zone {
      width: min(40rem, 94vw);
      position: relative;
      padding-top: 0.35rem;
      animation: rise 900ms cubic-bezier(0.2, 0.8, 0.2, 1) 120ms both;
    }

    .install-head {
      display: flex;
      align-items: baseline;
      justify-content: space-between;
      gap: 1rem;
      margin: 0 0 0.55rem;
    }

    .install-zone label {
      display: block;
      font-size: 0.72rem;
      color: var(--muted);
      text-transform: uppercase;
      letter-spacing: 0.14em;
      margin: 0;
    }

    .install-head .hits {
      font-size: 0.72rem;
      color: var(--muted);
      letter-spacing: 0.04em;
      white-space: nowrap;
    }
    .install-head .hits strong {
      color: var(--ink);
      font-weight: 600;
    }

    button.cmd {
      display: block;
      width: 100%;
      margin: 0;
      padding: 1rem 1.1rem;
      border-radius: 10px;
      background: #0c0c10;
      border: 1px solid #24242c;
      color: var(--neon);
      font: inherit;
      font-size: clamp(0.78rem, 2.8vw, 0.92rem);
      text-align: left;
      white-space: pre-wrap;
      word-break: break-all;
      cursor: pointer;
      position: relative;
      box-shadow: 0 0 0 1px rgba(56, 242, 89, 0.04), 0 18px 40px rgba(0, 0, 0, 0.45);
      transition: border-color 160ms ease, box-shadow 160ms ease;
    }
    button.cmd:hover,
    button.cmd:focus-visible {
      border-color: var(--neon-dim);
      outline: none;
      box-shadow: 0 0 0 1px rgba(56, 242, 89, 0.12), 0 18px 40px rgba(0, 0, 0, 0.45);
    }
    button.cmd .hint {
      display: block;
      margin-top: 0.55rem;
      font-size: 0.68rem;
      letter-spacing: 0.12em;
      text-transform: uppercase;
      color: var(--muted);
    }
    button.cmd.copied .hint { color: var(--neon); }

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

      <!-- App iPhone render (Signing PhoneIcon asset) -->
      <image class="phone glow" href="/boot/iphone_render.png"
             x="112" y="28" width="112" height="230"
             preserveAspectRatio="xMidYMid meet"/>

      <!-- Dashed link phone → server -->
      <path class="dash glow" d="M224 70 C268 42, 292 58, 304 88"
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
    <div class="install-head">
      <label>Install</label>
      <span class="hits"><strong>${hitsLabel}</strong> registered users</span>
    </div>
    <button type="button" class="cmd" id="cmd" aria-label="Copy install command">
      curl -fsSL https://delvek.bot/boot/install.sh | sh
      <span class="hint" id="hint">Copy</span>
    </button>
  </section>
  <script>
    (function () {
      var CMD = 'curl -fsSL https://delvek.bot/boot/install.sh | sh';
      var btn = document.getElementById('cmd');
      var hint = document.getElementById('hint');
      var timer = null;

      function fallbackCopy(text) {
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.setAttribute('readonly', '');
        ta.style.position = 'fixed';
        ta.style.left = '-9999px';
        document.body.appendChild(ta);
        ta.select();
        try { document.execCommand('copy'); } catch (e) {}
        document.body.removeChild(ta);
      }

      function showCopied() {
        btn.classList.add('copied');
        hint.textContent = 'Copied';
        if (timer) clearTimeout(timer);
        timer = setTimeout(function () {
          btn.classList.remove('copied');
          hint.textContent = 'Copy';
          timer = null;
        }, 1600);
      }

      btn.addEventListener('click', function () {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(CMD).then(showCopied).catch(function () {
            fallbackCopy(CMD);
            showCopied();
          });
        } else {
          fallbackCopy(CMD);
          showCopied();
        }
      });
    })();
  </script>
</body>
</html>`;
}

module.exports = { render };
