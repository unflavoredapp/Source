'use strict';

/**
 * DELvEK.bot index — phone→server hero + App Store search
 * (same /v1/store/search worker the DELvEK app / delvek-boot use).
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
  <meta name="description" content="DELvEK.bot — search the App Store by name or URL." />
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

    .search-zone {
      width: min(40rem, 94vw);
      position: relative;
      padding-top: 0.35rem;
      animation: rise 900ms cubic-bezier(0.2, 0.8, 0.2, 1) 120ms both;
    }

    .search-head {
      display: flex;
      align-items: baseline;
      justify-content: space-between;
      gap: 1rem;
      margin: 0 0 0.55rem;
    }

    .search-zone label {
      display: block;
      font-size: 0.72rem;
      color: var(--muted);
      text-transform: uppercase;
      letter-spacing: 0.14em;
      margin: 0;
    }

    .search-head .hits {
      font-size: 0.72rem;
      color: var(--muted);
      letter-spacing: 0.04em;
      white-space: nowrap;
    }
    .search-head .hits strong {
      color: var(--ink);
      font-weight: 600;
    }

    .search-row {
      display: flex;
      align-items: center;
      width: 100%;
      min-width: 0;
    }
    .search-input {
      flex: 1 1 auto;
      min-width: 0;
      width: 100%;
      margin: 0;
      padding: 0.15rem 0;
      background: transparent;
      border: none;
      outline: none;
      box-shadow: none;
      -webkit-appearance: none;
      appearance: none;
      color: var(--neon);
      font: inherit;
      font-size: clamp(0.84rem, 3vw, 1rem);
      line-height: 1.45;
      caret-color: var(--neon);
    }
    .search-input::placeholder {
      color: var(--muted);
      opacity: 1;
    }
    .search-input:focus {
      outline: none;
    }

    .results {
      list-style: none;
      margin: 1rem 0 0;
      padding: 0;
      display: flex;
      flex-direction: column;
      gap: 0.65rem;
      max-height: min(42vh, 22rem);
      overflow-y: auto;
      -webkit-overflow-scrolling: touch;
    }
    .results[hidden] { display: none; }
    .results .status {
      font-size: 0.78rem;
      color: var(--muted);
      padding: 0.25rem 0;
    }
    .results .status.error { color: #ff6b6b; }

    .hit {
      display: flex;
      align-items: center;
      gap: 0.75rem;
      text-decoration: none;
      color: inherit;
      min-width: 0;
      padding: 0.2rem 0;
      transition: opacity 140ms ease;
    }
    .hit:hover,
    .hit:focus-visible {
      opacity: 0.88;
      outline: none;
    }
    .hit img {
      width: 2.5rem;
      height: 2.5rem;
      border-radius: 0.55rem;
      object-fit: cover;
      background: #111;
      flex: 0 0 auto;
    }
    .hit .meta {
      min-width: 0;
      flex: 1 1 auto;
      display: flex;
      flex-direction: column;
      gap: 0.12rem;
    }
    .hit .name {
      color: var(--ink);
      font-size: 0.88rem;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .hit .sub {
      color: var(--muted);
      font-size: 0.72rem;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .hit .ver {
      color: var(--neon-dim);
      font-size: 0.7rem;
      flex: 0 0 auto;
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

      <image class="phone glow" href="/boot/iphone_render.png"
             x="112" y="28" width="112" height="230"
             preserveAspectRatio="xMidYMid meet"/>

      <path class="dash glow" d="M224 70 C268 42, 292 58, 304 88"
            fill="none" stroke="#38f259" stroke-width="2.4" stroke-linecap="round"
            filter="url(#soft)"/>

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

  <section class="search-zone">
    <div class="search-head">
      <label for="q">Search</label>
      <span class="hits"><strong>${hitsLabel}</strong> registered users</span>
    </div>
    <form class="search-row" id="search-form" action="/v1/store/search" method="get" role="search">
      <input
        class="search-input"
        id="q"
        name="q"
        type="search"
        enterkeyhint="search"
        autocomplete="off"
        autocorrect="off"
        autocapitalize="off"
        spellcheck="false"
        placeholder="app name or App Store url"
        aria-label="Search app name or App Store URL"
      />
    </form>
    <ul class="results" id="results" hidden></ul>
  </section>
  <script>
    (function () {
      var form = document.getElementById('search-form');
      var input = document.getElementById('q');
      var results = document.getElementById('results');
      var timer = null;
      var seq = 0;

      function esc(s) {
        return String(s == null ? '' : s)
          .replace(/&/g, '&amp;')
          .replace(/</g, '&lt;')
          .replace(/>/g, '&gt;')
          .replace(/"/g, '&quot;');
      }

      function showStatus(text, isError) {
        results.hidden = false;
        results.innerHTML = '<li class="status' + (isError ? ' error' : '') + '">' + esc(text) + '</li>';
      }

      /** Same destination as decrypt.team / prior AirShare search → detail. */
      function decryptHref(id) {
        return '/decrypt?id=' + encodeURIComponent(String(id));
      }

      function renderItems(items) {
        if (!items || !items.length) {
          showStatus('No apps found');
          return;
        }
        results.hidden = false;
        results.innerHTML = items.map(function (app) {
          var id = app.trackId || app.adamId || '';
          var name = app.trackName || app.name || 'App';
          var artist = app.artistName || app.sellerName || '';
          var ver = app.version ? ('v' + app.version) : '';
          var art = app.artworkUrl512Static || app.artworkUrl512 || app.artworkUrl100 || '';
          var href = id ? decryptHref(id) : '#';
          var img = art
            ? ('<img src="' + esc(art) + '" alt="" loading="lazy" width="40" height="40" />')
            : '<img alt="" width="40" height="40" />';
          return (
            '<li><a class="hit" href="' + esc(href) + '">'
            + img
            + '<span class="meta">'
            + '<span class="name">' + esc(name) + '</span>'
            + '<span class="sub">' + esc(artist) + (app.bundleId ? ' · ' + esc(app.bundleId) : '') + '</span>'
            + '</span>'
            + (ver ? '<span class="ver">' + esc(ver) + '</span>' : '')
            + '</a></li>'
          );
        }).join('');
      }

      function runSearch(q) {
        var term = String(q || '').trim();
        if (!term) {
          results.hidden = true;
          results.innerHTML = '';
          return;
        }
        var my = ++seq;
        showStatus('Searching…');
        var url = '/v1/store/search?limit=12&q=' + encodeURIComponent(term);
        fetch(url, { headers: { Accept: 'application/json' } })
          .then(function (res) {
            return res.json().then(function (body) {
              return { ok: res.ok, status: res.status, body: body };
            });
          })
          .then(function (pack) {
            if (my !== seq) return;
            if (!pack.ok || !pack.body || pack.body.ok === false) {
              showStatus(
                (pack.body && (pack.body.message || pack.body.error)) || ('Search failed (' + pack.status + ')'),
                true
              );
              return;
            }
            renderItems(pack.body.items || []);
          })
          .catch(function (err) {
            if (my !== seq) return;
            showStatus(String(err && err.message || err || 'Search failed'), true);
          });
      }

      form.addEventListener('submit', function (e) {
        e.preventDefault();
        if (timer) clearTimeout(timer);
        runSearch(input.value);
      });

      input.addEventListener('input', function () {
        if (timer) clearTimeout(timer);
        var v = input.value;
        timer = setTimeout(function () {
          timer = null;
          runSearch(v);
        }, 320);
      });

      // Deep-link: ?q=…
      try {
        var params = new URLSearchParams(window.location.search || '');
        var initial = params.get('q') || params.get('term') || params.get('url') || '';
        if (initial) {
          input.value = initial;
          runSearch(initial);
        }
      } catch (e) {}
    })();
  </script>
</body>
</html>`;
}

module.exports = { render };
