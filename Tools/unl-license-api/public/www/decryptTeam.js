'use strict';

/**
 * Decrypt.team landing — Node-rendered (no static .html).
 * Search → App Store catalog (5 / page) → FairPlay decrypt on /decrypt.
 */

const PAGE_SIZE = 5;

const LOCK_SVG = `
<svg viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
  <rect x="4" y="4" width="56" height="56" rx="14" fill="#1a1a1c"/>
  <path d="M8 12h6M8 20h4M52 12h4M48 20h8M8 44h5M8 52h8M50 48h6M44 52h12" stroke="#2e2e32" stroke-width="1.4" stroke-linecap="round"/>
  <path d="M22 30v-5.5a10 10 0 0 1 20 0V30" stroke="#ff7a28" stroke-width="3.2" stroke-linecap="round"/>
  <rect x="18" y="30" width="28" height="22" rx="6" fill="#ff7a28"/>
  <circle cx="32" cy="40" r="3.2" fill="#1a1a1c"/>
  <path d="M32 43v4" stroke="#1a1a1c" stroke-width="2.4" stroke-linecap="round"/>
  <path d="M40 24l6-6M43 27l5-2" stroke="#ff7a28" stroke-width="2" stroke-linecap="round" opacity="0.85"/>
</svg>
`.trim();

const styles = `
:root {
  --bg: #0c0c0e;
  --panel: #161618;
  --panel-2: #1c1c1f;
  --ink: #f3f1ec;
  --muted: #8f8a82;
  --accent: #ff7a28;
  --line: rgba(255,255,255,0.08);
  --live: #3dd68c;
  --green: #34c759;
  --purple: #a78bfa;
  --blue: #5ac8fa;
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

.grid {
  display: grid;
  grid-template-columns: 1.15fr 0.85fr;
  gap: 18px;
  align-items: start;
}
@media (max-width: 820px) {
  .grid { grid-template-columns: 1fr; }
}

.card {
  background: var(--panel);
  border: 1px solid var(--line);
  border-radius: 22px;
  padding: 18px 18px 14px;
  min-width: 0;
}
.card-h {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-bottom: 14px;
}
.card-h .ico {
  width: 34px; height: 34px;
  border-radius: 10px;
  display: grid;
  place-items: center;
  background: rgba(255,255,255,0.05);
  color: var(--accent);
}
.card-h .ico svg { width: 18px; height: 18px; }
.card-h h2 {
  margin: 0;
  font-size: 1.12rem;
  font-weight: 650;
  letter-spacing: -0.01em;
}
.live {
  margin-left: auto;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 0.72rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  color: var(--live);
  border: 1px solid rgba(61,214,140,0.35);
  background: rgba(61,214,140,0.08);
  border-radius: 999px;
  padding: 4px 9px;
}
.live i {
  width: 7px; height: 7px;
  border-radius: 50%;
  background: var(--live);
  box-shadow: 0 0 0 3px rgba(61,214,140,0.18);
}

.date-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 0.78rem;
  color: var(--muted);
  background: rgba(255,255,255,0.04);
  border: 1px solid var(--line);
  border-radius: 999px;
  padding: 5px 10px;
  margin: 0 0 12px;
}
.date-pill svg { width: 13px; height: 13px; }

.cl-list { display: grid; gap: 8px; }
.cl-item {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  max-width: 100%;
  min-width: 0;
  text-align: left;
  border: 1px solid transparent;
  background: rgba(255,255,255,0.025);
  border-radius: 14px;
  padding: 11px 12px;
  color: inherit;
  font: inherit;
  cursor: default;
  overflow: hidden;
  transition: background 160ms ease, border-color 160ms ease;
}
.cl-item:hover {
  background: rgba(255,255,255,0.045);
  border-color: var(--line);
}
.cl-dot {
  width: 34px; height: 34px;
  border-radius: 999px;
  display: grid;
  place-items: center;
  flex: 0 0 auto;
  color: #fff;
}
.cl-dot svg { width: 16px; height: 16px; }
.cl-dot.g { background: #2f9e44; }
.cl-dot.p { background: #7c5cff; }
.cl-dot.b { background: #3b82f6; }
.cl-dot.o { background: var(--accent); }
.cl-dot.k { background: #5c5a55; }
.cl-copy { flex: 1 1 auto; min-width: 0; }
.cl-copy strong {
  display: block;
  font-size: 0.92rem;
  font-weight: 600;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.cl-copy span {
  display: block;
  margin-top: 2px;
  font-size: 0.78rem;
  color: var(--muted);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.cl-chev { color: #5c5953; flex: 0 0 auto; }
.cl-chev svg { width: 16px; height: 16px; }
.cl-more {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  margin-top: 12px;
  color: var(--accent);
  font-weight: 650;
  font-size: 0.92rem;
  text-decoration: none;
}
.cl-more svg { width: 16px; height: 16px; }

.stats { display: grid; gap: 8px; }
.stat {
  display: flex;
  align-items: center;
  gap: 12px;
  background: var(--panel-2);
  border: 1px solid var(--line);
  border-radius: 14px;
  padding: 12px 14px;
}
.stat.hot {
  border-color: rgba(61,214,140,0.45);
  box-shadow: 0 0 0 1px rgba(61,214,140,0.08);
}
.stat .si {
  width: 34px; height: 34px;
  border-radius: 10px;
  display: grid;
  place-items: center;
  background: rgba(255,255,255,0.05);
  color: var(--muted);
  flex: 0 0 auto;
}
.stat.hot .si { color: var(--live); }
.stat .si svg { width: 17px; height: 17px; }
.stat .num {
  font-size: 1.28rem;
  font-weight: 700;
  letter-spacing: -0.02em;
  line-height: 1;
  min-width: 2.4ch;
}
.stat .lbl {
  color: var(--muted);
  font-size: 0.9rem;
  margin-left: 2px;
}
.members-h {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 16px 0 8px;
  color: var(--muted);
  font-size: 0.92rem;
  font-weight: 600;
}
.members-h svg { width: 16px; height: 16px; color: var(--accent); }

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
  overflow: hidden;
  flex: 0 0 auto;
  box-shadow: 0 10px 28px rgba(255,122,40,0.18);
}
.brand-lock svg { width: 64px; height: 64px; display: block; }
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
.avatar.a { background: linear-gradient(145deg, #ff7a28, #d45510); }
.avatar.b { background: linear-gradient(145deg, #c0392b, #7a1f18); font-size: 0.72rem; }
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
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:wght@400;500;600;700&amp;display=swap" rel="stylesheet" />
  <style>${styles}</style>
</head>
<body>
  <div class="shell">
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

    <div class="grid">
      <section class="card" aria-labelledby="changelogTitle">
        <div class="card-h">
          <div class="ico" aria-hidden="true">
            <svg viewBox="0 0 24 24" fill="none"><path d="M7 3h8l4 4v14H7V3z" stroke="currentColor" stroke-width="1.8"/><path d="M15 3v4h4M9 12h6M9 16h6" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>
          </div>
          <h2 id="changelogTitle">Changelog</h2>
        </div>
        <div class="date-pill">
          <svg viewBox="0 0 24 24" fill="none" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3" stroke="currentColor" stroke-width="1.8"/><path d="M3 10h18M8 3v4M16 3v4" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>
          Dec 7, 2026
        </div>
        <div class="cl-list">
          <div class="cl-item">
            <span class="cl-dot g" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M4 8h16M4 12h16M4 16h16" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><path d="M8 6v12M16 6v12" stroke="currentColor" stroke-width="2" stroke-linecap="round" opacity="0.55"/></svg></span>
            <div class="cl-copy"><strong>Website FairPlay decrypt is live</strong><span>Search → pick version → phone decrypts → IPA download</span></div>
            <span class="cl-chev" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M9 6l6 6-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
          </div>
          <div class="cl-item">
            <span class="cl-dot p" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M4 20l4.5-1.2L19 8.3a2.2 2.2 0 0 0-3.1-3.1L5.4 15.7 4 20z" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"/></svg></span>
            <div class="cl-copy"><strong>Pin any App Store evid</strong><span>Force-refetch the exact build — no stale IPA reuse</span></div>
            <span class="cl-chev" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M9 6l6 6-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
          </div>
          <div class="cl-item">
            <span class="cl-dot b" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M12 3l8 4.5v9L12 21l-8-4.5v-9L12 3z" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"/></svg></span>
            <div class="cl-copy"><strong>Background worker keep-alive</strong><span>AirShare polls decrypt.team jobs without staying on-screen</span></div>
            <span class="cl-chev" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M9 6l6 6-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
          </div>
          <div class="cl-item">
            <span class="cl-dot o" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M12 19V5M6 11l6-6 6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
            <div class="cl-copy"><strong>Chunked IPA upload</strong><span>Large apps stream back in 4 MiB chunks — no proxy kills</span></div>
            <span class="cl-chev" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M9 6l6 6-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
          </div>
          <div class="cl-item">
            <span class="cl-dot k" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M7 7h10v10H7z" stroke="currentColor" stroke-width="1.8"/><path d="M9 12h6M12 9v6" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></span>
            <div class="cl-copy"><strong>Post-decrypt store cleanup</strong><span>Store app is removed from the phone after upload</span></div>
            <span class="cl-chev" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M9 6l6 6-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
          </div>
        </div>
        <a class="cl-more" href="/decrypt">Open FairPlay decrypt
          <svg viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M5 12h12M13 6l6 6-6 6" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>
        </a>
      </section>

      <section class="card" aria-labelledby="statsTitle">
        <div class="card-h">
          <div class="ico" aria-hidden="true">
            <svg viewBox="0 0 24 24" fill="none"><path d="M4 19V5M4 19h16M8 16V9M12 16V7M16 16v-3" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>
          </div>
          <h2 id="statsTitle">Platform Stats</h2>
          <span class="live"><i></i>LIVE</span>
        </div>
        <div class="stats">
          <div class="stat">
            <span class="si" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><rect x="5" y="11" width="14" height="10" rx="2" stroke="currentColor" stroke-width="1.8"/><path d="M8 11V8a4 4 0 0 1 8 0v3" stroke="currentColor" stroke-width="1.8"/></svg></span>
            <span class="num" id="statDecrypts">0</span>
            <span class="lbl">Total Decrypts</span>
          </div>
          <div class="stat">
            <span class="si" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><path d="M4 8h16M4 12h16M4 16h16" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></span>
            <span class="num" id="statInjects">0</span>
            <span class="lbl">Dylib Injections</span>
          </div>
          <div class="stat">
            <span class="si" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><circle cx="9" cy="9" r="3" stroke="currentColor" stroke-width="1.8"/><circle cx="16" cy="10" r="2.5" stroke="currentColor" stroke-width="1.8"/><path d="M3.5 18c.8-2.4 2.7-3.6 5.5-3.6s4.7 1.2 5.5 3.6M14 14.5c1.7-.3 3.1.3 3.9 1.9" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></span>
            <span class="num" id="statVisitors">0</span>
            <span class="lbl">Total Visitors</span>
          </div>
          <div class="stat">
            <span class="si" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><rect x="3" y="5" width="18" height="16" rx="3" stroke="currentColor" stroke-width="1.8"/><path d="M3 10h18M8 3v4M16 3v4" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></span>
            <span class="num" id="statVisitors24">0</span>
            <span class="lbl">Visitors (24h)</span>
          </div>
          <div class="stat hot">
            <span class="si" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none"><circle cx="12" cy="8" r="3.2" stroke="currentColor" stroke-width="1.8"/><path d="M5.5 19c1.2-3 3.5-4.5 6.5-4.5S17.8 16 19 19M17 7h4M19 5v4" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></span>
            <span class="num" id="statOnline">0</span>
            <span class="lbl">Online Now</span>
          </div>
        </div>
        <div class="members-h">
          <svg viewBox="0 0 24 24" fill="none" aria-hidden="true"><circle cx="9" cy="9" r="3" stroke="currentColor" stroke-width="1.8"/><circle cx="16" cy="10" r="2.5" stroke="currentColor" stroke-width="1.8"/><path d="M3.5 18c.8-2.4 2.7-3.6 5.5-3.6s4.7 1.2 5.5 3.6" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg>
          Members
        </div>
      </section>
    </div>

    <footer class="foot">
      <div class="brand-lock" title="Decrypt.team">${LOCK_SVG}</div>
      <div class="built-by">
        <div class="eyebrow">BUILT BY</div>
        <strong>The Decrypt.team</strong>
        <p>Special thanks to everyone who helps make this possible.</p>
      </div>
      <div class="team">
        <div class="eyebrow">TEAM</div>
        <div class="team-row">
          <div class="person">
            <div class="avatar a" aria-hidden="true">Λ</div>
            <div>
              <div class="name">MRZEFA</div>
              <div class="role">Developer</div>
            </div>
          </div>
          <div class="person">
            <div class="avatar b" aria-hidden="true">×</div>
            <div>
              <div class="name">0xcffaedfe</div>
              <div class="role">Developer</div>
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
      $('statDecrypts').textContent = fmt(data.totalDecrypts);
      $('statInjects').textContent = fmt(data.dylibInjections);
      $('statVisitors').textContent = fmt(data.totalVisitors);
      $('statVisitors24').textContent = fmt(data.visitors24h);
      $('statOnline').textContent = fmt(data.onlineNow);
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
