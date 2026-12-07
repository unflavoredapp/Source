'use strict';

/**
 * Decrypt.team landing — Node-rendered (no static .html).
 * Search → App Store catalog (5 / page) → FairPlay decrypt on /decrypt.
 */

const PAGE_SIZE = 5;

const styles = `
:root {
  --bg: #0c0c0e;
  --panel: #161618;
  --panel-2: #1c1c1f;
  --ink: #f3f1ec;
  --muted: #8f8a82;
  --accent: #ff7a28;
  --line: rgba(255,255,255,0.08);
}
* { box-sizing: border-box; }
html, body { min-height: 100%; }
body {
  margin: 0;
  color: var(--ink);
  font-family: "IBM Plex Sans", ui-sans-serif, system-ui, sans-serif;
  background:
    radial-gradient(900px 420px at 50% -10%, rgba(255,122,40,0.10), transparent 55%),
    linear-gradient(180deg, #121214 0%, var(--bg) 42%, #080809 100%);
  padding: 28px 18px 48px;
  overflow-x: hidden;
}
.shell {
  width: min(980px, 100%);
  margin: 0 auto;
  display: grid;
  gap: 22px;
  animation: rise 620ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
  max-width: 100%;
  overflow-x: clip;
}
@keyframes rise {
  from { opacity: 0; transform: translateY(12px); }
  to { opacity: 1; transform: none; }
}
.brand-hero {
  display: grid;
  justify-items: center;
  gap: 10px;
  padding: 6px 0 2px;
  background: transparent;
}
.brand-hero img {
  width: min(220px, 56vw);
  height: auto;
  display: block;
  background: transparent;
  filter: drop-shadow(0 18px 40px rgba(255,122,40,0.22));
}
.brand-hero p {
  margin: 0;
  color: var(--muted);
  font-size: 0.92rem;
  text-align: center;
  max-width: 36ch;
  line-height: 1.45;
}
.search-wrap {
  display: flex;
  align-items: center;
  gap: 12px;
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 18px;
  padding: 10px 10px 10px 18px;
  box-shadow: 0 16px 40px rgba(0,0,0,0.28);
}
.search-wrap svg.mag {
  width: 20px; height: 20px; flex: 0 0 auto; color: var(--muted);
}
.search-wrap input {
  flex: 1 1 auto;
  min-width: 0;
  border: 0;
  background: transparent;
  color: var(--ink);
  font: inherit;
  font-size: 1.02rem;
  padding: 10px 4px;
  outline: none;
}
.search-wrap input::placeholder { color: #6d6962; }
.search-go {
  width: 46px; height: 46px;
  border: 0;
  border-radius: 999px;
  background: var(--accent);
  color: #fff;
  display: grid;
  place-items: center;
  cursor: pointer;
  flex: 0 0 auto;
  transition: transform 160ms ease, filter 160ms ease;
}
.search-go:hover { filter: brightness(1.06); transform: scale(1.03); }
.search-go:disabled { opacity: 0.55; cursor: wait; transform: none; }
.search-go svg { width: 20px; height: 20px; }

.hits {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 12px;
}
@media (max-width: 560px) {
  .hits { grid-template-columns: 1fr; }
}
.hit {
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 18px;
  padding: 16px 18px;
  display: grid;
  gap: 4px;
}
.hit .num {
  font-size: 1.55rem;
  font-weight: 700;
  letter-spacing: -0.03em;
  line-height: 1.1;
  color: var(--ink);
}
.hit .lbl {
  color: var(--muted);
  font-size: 0.9rem;
  font-weight: 600;
}

.results {
  display: none;
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 22px;
  padding: 14px;
  gap: 8px;
}
.results.show { display: grid; }
.results .meta {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 10px;
  color: var(--muted);
  font-size: 0.82rem;
  padding: 2px 4px 8px;
}
.app {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  text-align: left;
  border: 1px solid var(--line);
  background: rgba(255,255,255,0.025);
  border-radius: 16px;
  padding: 10px 12px;
  color: inherit;
  font: inherit;
  cursor: pointer;
  transition: border-color 160ms ease, background 160ms ease, transform 160ms ease;
}
.app:hover {
  border-color: rgba(255,122,40,0.45);
  background: rgba(255,122,40,0.06);
  transform: translateY(-1px);
}
.app img {
  width: 48px; height: 48px;
  border-radius: 12px;
  object-fit: cover;
  background: #222;
  flex: 0 0 auto;
}
.app .t { flex: 1 1 auto; min-width: 0; }
.app .t strong {
  display: block;
  font-size: 0.98rem;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.app .t span {
  display: block;
  margin-top: 2px;
  color: var(--muted);
  font-size: 0.8rem;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.app .go {
  color: var(--accent);
  font-weight: 650;
  font-size: 0.82rem;
  flex: 0 0 auto;
}
.pager {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  padding-top: 6px;
}
.pager button {
  border: 1px solid var(--line);
  background: rgba(255,255,255,0.04);
  color: var(--ink);
  border-radius: 999px;
  padding: 8px 14px;
  font: inherit;
  font-size: 0.86rem;
  font-weight: 600;
  cursor: pointer;
}
.pager button:disabled {
  opacity: 0.35;
  cursor: default;
}
.pager .pg {
  color: var(--muted);
  font-size: 0.84rem;
  min-width: 7ch;
  text-align: center;
}
.err {
  color: #ff8d7a;
  font-size: 0.86rem;
  padding: 4px 6px 0;
  display: none;
}
.err.show { display: block; }

.foot {
  border-top: 1px solid var(--line);
  padding-top: 22px;
  display: grid;
  grid-template-columns: auto 1fr auto;
  gap: 18px;
  align-items: center;
}
@media (max-width: 720px) {
  .foot {
    grid-template-columns: 1fr;
    justify-items: start;
  }
}
.brand-lock {
  width: 64px; height: 64px;
  border-radius: 16px;
  overflow: visible;
  flex: 0 0 auto;
  background: transparent;
  box-shadow: none;
}
.brand-lock img {
  width: 64px; height: 64px;
  display: block;
  object-fit: contain;
  background: transparent;
}
.built-by .eyebrow {
  font-size: 0.72rem;
  letter-spacing: 0.14em;
  font-weight: 700;
  color: var(--muted);
}
.built-by strong {
  display: block;
  margin-top: 4px;
  font-size: 1.05rem;
}
.built-by p {
  margin: 6px 0 0;
  color: var(--muted);
  font-size: 0.88rem;
  max-width: 34ch;
  line-height: 1.45;
}
.team .eyebrow {
  font-size: 0.72rem;
  letter-spacing: 0.14em;
  font-weight: 700;
  color: var(--muted);
  margin-bottom: 10px;
}
.team-row { display: flex; flex-wrap: wrap; gap: 14px 18px; }
.person {
  display: flex;
  align-items: center;
  gap: 10px;
}
.avatar {
  width: 40px; height: 40px;
  border-radius: 999px;
  display: grid;
  place-items: center;
  font-weight: 800;
  font-size: 0.95rem;
  color: #fff;
  background: #333;
  overflow: hidden;
}
.avatar.a {
  background: #0a1220;
  border: 1px solid rgba(90,160,255,0.35);
  padding: 4px;
}
.avatar.a img {
  width: 100%;
  height: 100%;
  object-fit: contain;
  display: block;
  background: transparent;
}
.avatar.c { background: #111; border: 1px solid #444; }
.person .name { font-weight: 700; font-size: 0.9rem; line-height: 1.1; }
.person .role { color: var(--muted); font-size: 0.78rem; margin-top: 2px; }
.sr-only {
  position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px;
  overflow: hidden; clip: rect(0,0,0,0); border: 0;
}
`;

function render() {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Decrypt.team</title>
  <meta name="description" content="Decrypt.team — FairPlay App Store decrypt from the web. Powered by AirShare." />
  <meta name="theme-color" content="#0c0c0e" />
  <link rel="icon" type="image/png" href="/assets/decrypt-team-favicon.png?v=2" />
  <link rel="apple-touch-icon" href="/assets/decrypt-team-logo.png?v=2" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:wght@400;500;600;700&amp;display=swap" rel="stylesheet" />
  <style>${styles}</style>
</head>
<body>
  <div class="shell">
    <header class="brand-hero">
      <img src="/assets/decrypt-team-logo.png?v=2" width="320" height="320" alt="Decrypt.team" />
      <p>Search any App Store app — decrypt from the web. No Apple ID on the site.</p>
    </header>

    <form class="search-wrap" id="searchForm" role="search">
      <svg class="mag" viewBox="0 0 24 24" fill="none" aria-hidden="true">
        <circle cx="11" cy="11" r="7" stroke="currentColor" stroke-width="2"/>
        <path d="M20 20l-3.5-3.5" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
      </svg>
      <label class="sr-only" for="query">Search App Store apps</label>
      <input id="query" type="search" placeholder="Search App Store apps" autocomplete="off" enterkeyhint="search" />
      <button class="search-go" id="searchBtn" type="submit" aria-label="Search">
        <svg viewBox="0 0 24 24" fill="none" aria-hidden="true">
          <path d="M5 12h12M13 6l6 6-6 6" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
        </svg>
      </button>
    </form>
    <div id="searchErr" class="err" role="alert"></div>

    <section class="hits" aria-label="Totals">
      <div class="hit">
        <span class="num" id="statHits">0</span>
        <span class="lbl">Total Hits</span>
      </div>
      <div class="hit">
        <span class="num" id="statDecrypts">0</span>
        <span class="lbl">Total Decrypts</span>
      </div>
    </section>

    <section class="results" id="results" aria-live="polite">
      <div class="meta">
        <span id="resultsMeta">Results</span>
        <a href="/decrypt" style="color:var(--accent);text-decoration:none;font-weight:650;font-size:0.84rem">Open decrypt →</a>
      </div>
      <div id="apps"></div>
      <div class="pager" id="pager" hidden>
        <button type="button" id="prevPage">Previous</button>
        <span class="pg" id="pageLabel">1 / 1</span>
        <button type="button" id="nextPage">Next</button>
      </div>
    </section>

    <footer class="foot">
      <div class="brand-lock" title="Decrypt.team">
        <img src="/assets/decrypt-team-logo.png?v=2" width="64" height="64" alt="" />
      </div>
      <div class="built-by">
        <div class="eyebrow">BUILT BY</div>
        <strong>The Decrypt.team</strong>
        <p>Special thanks to everyone who helps make this possible.</p>
      </div>
      <div class="team">
        <div class="eyebrow">TEAM</div>
        <div class="team-row">
          <div class="person">
            <div class="avatar a" aria-hidden="true">
              <img src="/assets/airshare-mark-blue.png?v=1" width="32" height="32" alt="" />
            </div>
            <div>
              <div class="name">MRZEFA</div>
              <div class="role">AirShare</div>
            </div>
          </div>
          <div class="person">
            <div class="avatar c" aria-hidden="true">D</div>
            <div>
              <div class="name">DELVEK</div>
              <div class="role">Repository</div>
            </div>
          </div>
        </div>
      </div>
    </footer>
  </div>

  <script>
(function () {
  const PAGE_SIZE = ${PAGE_SIZE};
  const $ = (id) => document.getElementById(id);
  const appsEl = $('apps');
  const resultsEl = $('results');
  const pagerEl = $('pager');
  const errEl = $('searchErr');

  let allItems = [];
  let page = 1;
  let sessionId = '';

  try {
    sessionId = localStorage.getItem('dt_sid') || '';
    if (!sessionId) {
      sessionId = 's_' + Math.random().toString(36).slice(2) + Date.now().toString(36);
      localStorage.setItem('dt_sid', sessionId);
    }
  } catch (_) {
    sessionId = 's_' + Date.now().toString(36);
  }

  function fmt(n) {
    const x = Number(n) || 0;
    return x.toLocaleString();
  }

  function showErr(msg) {
    if (!msg) {
      errEl.textContent = '';
      errEl.classList.remove('show');
      return;
    }
    errEl.textContent = msg;
    errEl.classList.add('show');
  }

  async function api(path, opts) {
    const res = await fetch(path, Object.assign({
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' }
    }, opts || {}));
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error((data && (data.message || data.error)) || ('http_' + res.status));
      err.status = res.status;
      throw err;
    }
    return data;
  }

  function totalPages() {
    return Math.max(1, Math.ceil(allItems.length / PAGE_SIZE));
  }

  function renderPage() {
    const pages = totalPages();
    if (page > pages) page = pages;
    if (page < 1) page = 1;
    const start = (page - 1) * PAGE_SIZE;
    const slice = allItems.slice(start, start + PAGE_SIZE);
    appsEl.innerHTML = '';
    slice.forEach((app) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'app';
      const img = document.createElement('img');
      img.src = app.artworkUrl512 || '';
      img.alt = '';
      img.loading = 'lazy';
      const t = document.createElement('div');
      t.className = 't';
      const strong = document.createElement('strong');
      strong.textContent = app.trackName || 'App';
      const span = document.createElement('span');
      span.textContent = [app.artistName, app.version ? ('v' + app.version) : null].filter(Boolean).join(' · ');
      t.appendChild(strong);
      t.appendChild(span);
      const go = document.createElement('span');
      go.className = 'go';
      go.textContent = 'Decrypt';
      btn.appendChild(img);
      btn.appendChild(t);
      btn.appendChild(go);
      btn.addEventListener('click', () => {
        window.location.href = '/decrypt?id=' + encodeURIComponent(app.trackId);
      });
      appsEl.appendChild(btn);
    });
    $('resultsMeta').textContent = allItems.length
      ? (allItems.length + ' apps · showing ' + (start + 1) + '–' + (start + slice.length))
      : 'No apps';
    $('pageLabel').textContent = page + ' / ' + pages;
    $('prevPage').disabled = page <= 1;
    $('nextPage').disabled = page >= pages;
    pagerEl.hidden = allItems.length <= PAGE_SIZE;
    resultsEl.classList.toggle('show', allItems.length > 0);
  }

  async function doSearch(ev) {
    if (ev) ev.preventDefault();
    const q = $('query').value.trim();
    showErr('');
    if (!q) return;
    $('searchBtn').disabled = true;
    try {
      const data = await api('/v1/store/search?q=' + encodeURIComponent(q) + '&limit=25');
      allItems = data.items || (data.app ? [data.app] : []);
      page = 1;
      if (!allItems.length) {
        resultsEl.classList.remove('show');
        appsEl.innerHTML = '';
        pagerEl.hidden = true;
        showErr('No apps found');
        return;
      }
      if (data.resolved || allItems.length === 1) {
        window.location.href = '/decrypt?id=' + encodeURIComponent(allItems[0].trackId);
        return;
      }
      renderPage();
    } catch (err) {
      showErr(err.message || 'Search failed');
    } finally {
      $('searchBtn').disabled = false;
    }
  }

  async function refreshStats() {
    try {
      const data = await api('/v1/platform/stats?session=' + encodeURIComponent(sessionId), {
        method: 'POST',
        body: JSON.stringify({ session: sessionId, source: 'decrypt.team' })
      });
      $('statHits').textContent = fmt(data.totalVisitors);
      $('statDecrypts').textContent = fmt(data.totalDecrypts);
    } catch (_) {}
  }

  $('searchForm').addEventListener('submit', doSearch);
  $('prevPage').addEventListener('click', () => { page -= 1; renderPage(); });
  $('nextPage').addEventListener('click', () => { page += 1; renderPage(); });

  refreshStats();
  setInterval(refreshStats, 20000);
})();
  </script>
</body>
</html>`;
}

module.exports = { render, PAGE_SIZE };
