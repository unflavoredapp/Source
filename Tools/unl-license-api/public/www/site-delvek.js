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

    .cmd-row {
      display: flex;
      align-items: center;
      gap: 0.65rem;
      width: 100%;
      min-width: 0;
    }
    .cmd-text {
      flex: 1 1 auto;
      min-width: 0;
      margin: 0;
      padding: 0;
      background: none;
      border: none;
      box-shadow: none;
      color: var(--neon);
      font: inherit;
      font-size: clamp(0.78rem, 2.8vw, 0.92rem);
      line-height: 1.45;
      white-space: nowrap;
      overflow-x: auto;
      -webkit-overflow-scrolling: touch;
    }
    .cmd-text::-webkit-scrollbar { height: 0; }
    button.copy {
      flex: 0 0 auto;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      width: 2rem;
      height: 2rem;
      margin: 0;
      padding: 0;
      border: none;
      background: none;
      box-shadow: none;
      color: var(--muted);
      cursor: pointer;
      border-radius: 6px;
      transition: color 160ms ease;
    }
    button.copy:hover,
    button.copy:focus-visible {
      color: var(--neon);
      outline: none;
    }
    button.copy.copied { color: var(--neon); }
    button.copy svg {
      width: 1.05rem;
      height: 1.05rem;
      display: block;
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
    <div class="cmd-row">
      <pre class="cmd-text">curl -fsSL https://delvek.bot/boot/install.sh | sh</pre>
      <button type="button" class="copy" id="copy" aria-label="Copy install command">
        <svg id="icon-clip" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <rect x="9" y="9" width="13" height="13" rx="2"/>
          <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>
        </svg>
        <svg id="icon-check" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" hidden>
          <path d="M5 13l4 4L19 7"/>
        </svg>
      </button>
    </div>
  </section>
  <script>
    (function () {
      var CMD = 'curl -fsSL https://delvek.bot/boot/install.sh | sh';
      var btn = document.getElementById('copy');
      var iconClip = document.getElementById('icon-clip');
      var iconCheck = document.getElementById('icon-check');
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
        iconClip.setAttribute('hidden', '');
        iconCheck.removeAttribute('hidden');
        if (timer) clearTimeout(timer);
        timer = setTimeout(function () {
          btn.classList.remove('copied');
          iconCheck.setAttribute('hidden', '');
          iconClip.removeAttribute('hidden');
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
