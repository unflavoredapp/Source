'use strict';

const { styles: landingStyles } = require('./css');

const pageStyles = `
${landingStyles}
body {
  place-items: stretch;
  align-items: start;
  padding: 28px 16px 56px;
}
main.decrypt {
  width: min(920px, 100%);
  margin: 0 auto;
  text-align: left;
}
.decrypt .top {
  display: flex;
  align-items: center;
  gap: 14px;
  margin-bottom: 28px;
}
.decrypt .top .mark {
  width: 48px;
  height: 48px;
  margin: 0;
  border-radius: 14px;
  animation: none;
}
.decrypt .top .mark svg { width: 26px; height: 26px; }
.decrypt .brand {
  font-family: "Bebas Neue", Impact, sans-serif;
  font-size: 1.7rem;
  letter-spacing: 0.05em;
  line-height: 1;
}
.decrypt .brand span { color: var(--accent); }
.decrypt h2 {
  margin: 0 0 8px;
  font-family: "Bebas Neue", Impact, sans-serif;
  font-size: clamp(2.2rem, 7vw, 3.4rem);
  letter-spacing: 0.03em;
  line-height: 0.95;
  font-weight: 400;
}
.decrypt .lede {
  margin: 0 0 22px;
  color: var(--muted);
  font-size: 1rem;
  max-width: 42rem;
  line-height: 1.5;
}
.decrypt .panel {
  border: 1px solid var(--line);
  border-radius: 22px;
  background: rgba(255,255,255,0.03);
  padding: 18px;
  margin-bottom: 18px;
}
.decrypt label {
  display: block;
  font-size: 0.72rem;
  font-weight: 600;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--muted);
  margin-bottom: 8px;
}
.decrypt .row {
  display: flex;
  gap: 10px;
  flex-wrap: wrap;
}
.decrypt input, .decrypt select {
  flex: 1 1 220px;
  min-width: 0;
  border: 1px solid var(--line);
  background: rgba(0,0,0,0.35);
  color: var(--ink);
  border-radius: 14px;
  padding: 14px 16px;
  font: inherit;
  font-size: 0.98rem;
}
.decrypt input:focus, .decrypt select:focus {
  outline: 2px solid rgba(255,122,40,0.45);
  outline-offset: 1px;
}
.decrypt .btn {
  border: 0;
  cursor: pointer;
  text-decoration: none;
}
.decrypt .btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}
.decrypt .hint {
  margin: 10px 0 0;
  color: var(--muted);
  font-size: 0.86rem;
  line-height: 1.4;
}
.decrypt .err {
  color: #ffb087;
  font-size: 0.9rem;
  margin-top: 10px;
}
.decrypt .apps, .decrypt .versions {
  display: grid;
  gap: 10px;
  margin-top: 14px;
}
.decrypt .app, .decrypt .ver {
  display: grid;
  grid-template-columns: 56px 1fr auto;
  gap: 12px;
  align-items: center;
  padding: 12px;
  border-radius: 16px;
  border: 1px solid transparent;
  background: rgba(0,0,0,0.28);
  cursor: pointer;
  text-align: left;
  color: inherit;
  font: inherit;
  width: 100%;
}
.decrypt .ver { grid-template-columns: 1fr auto; }
.decrypt .app:hover, .decrypt .ver:hover,
.decrypt .app.active, .decrypt .ver.active {
  border-color: rgba(255,122,40,0.55);
  background: rgba(255,122,40,0.08);
}
.decrypt .app img {
  width: 56px;
  height: 56px;
  border-radius: 12px;
  object-fit: cover;
  background: #222;
}
.decrypt .app .name, .decrypt .ver .name {
  font-weight: 600;
  font-size: 0.98rem;
}
.decrypt .app .meta, .decrypt .ver .meta {
  color: var(--muted);
  font-size: 0.82rem;
  margin-top: 3px;
}
.decrypt .pill {
  font-size: 0.72rem;
  font-weight: 700;
  letter-spacing: 0.04em;
  text-transform: uppercase;
  padding: 6px 10px;
  border-radius: 999px;
  background: rgba(255,122,40,0.18);
  color: var(--accent);
}
.decrypt .status {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.86rem;
  line-height: 1.55;
  white-space: pre-wrap;
  color: #d7d2c8;
}
.decrypt .footer-nav {
  margin-top: 28px;
  display: flex;
  gap: 12px;
  flex-wrap: wrap;
}
@media (max-width: 640px) {
  .decrypt .app { grid-template-columns: 48px 1fr; }
  .decrypt .app .pill { grid-column: 2; justify-self: start; }
}
`;

const MARK_SVG = `
  <svg viewBox="0 0 48 48" fill="none" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
    <path d="M10 28c6-14 22-18 28-8" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/>
    <path d="M14 34c8-10 18-12 24-6" stroke="#fff" stroke-width="3.2" stroke-linecap="round" opacity="0.7"/>
    <circle cx="36" cy="18" r="3.2" fill="#fff"/>
  </svg>
`.trim();

function render() {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Decrypt · AirShare.lol</title>
  <meta name="description" content="Look up any App Store URL or app name, list versions, and decrypt on your AirShare phone." />
  <meta name="theme-color" content="#0a0a0b" />
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Bebas+Neue&amp;family=IBM+Plex+Sans:wght@400;500;600&amp;display=swap" rel="stylesheet" />
  <style>${pageStyles}</style>
</head>
<body>
  <main class="decrypt">
    <div class="top">
      <div class="mark">${MARK_SVG}</div>
      <div class="brand">Air<span>Share</span>.lol</div>
    </div>
    <h2>Decrypt</h2>
    <p class="lede">Paste an App Store URL or app name, pick a version, then sync to your phone. AirShare grabs it natively, decrypts on-device, and posts the IPA back here.</p>

    <section class="panel">
      <label for="query">App Store URL or name</label>
      <div class="row">
        <input id="query" type="search" placeholder="https://apps.apple.com/…/id389801252 or Instagram" autocomplete="off" />
        <button class="btn" id="searchBtn" type="button">Look up</button>
      </div>
      <p class="hint">Same catalog sources as the app — iTunes search plus version history.</p>
      <div id="searchErr" class="err" hidden></div>
      <div id="apps" class="apps" hidden></div>
    </section>

    <section class="panel" id="versionsPanel" hidden>
      <label>Versions</label>
      <div id="versions" class="versions"></div>
      <div id="versionsErr" class="err" hidden></div>
    </section>

    <section class="panel" id="syncPanel" hidden>
      <label for="code">AS License on your phone</label>
      <div class="row">
        <input id="code" type="text" placeholder="AS-XXXXX-XXX-XX" autocomplete="off" spellcheck="false" />
        <button class="btn" id="decryptBtn" type="button">Call phone</button>
      </div>
      <p class="hint">Copy your AS License from AirShare → Settings. Keep the app open (signed into App Store). Prefer AppStoreCTL if you use native install+export.</p>
      <div id="syncErr" class="err" hidden></div>
      <pre id="status" class="status" hidden></pre>
      <div class="row" style="margin-top:14px">
        <a class="btn" id="downloadBtn" hidden href="#">Download decrypted IPA</a>
      </div>
    </section>

    <div class="footer-nav">
      <a class="btn ghost" href="/">Home</a>
      <a class="btn ghost" href="/panel/">AS Admin</a>
    </div>
  </main>
  <script>
(function () {
  const $ = (id) => document.getElementById(id);
  const queryEl = $('query');
  const appsEl = $('apps');
  const versionsEl = $('versions');
  const versionsPanel = $('versionsPanel');
  const syncPanel = $('syncPanel');
  const statusEl = $('status');
  const downloadBtn = $('downloadBtn');
  let selectedApp = null;
  let selectedVersion = null;
  let pollTimer = null;
  let jobId = null;
  let didAutoDownload = false;

  function showErr(id, msg) {
    const el = $(id);
    if (!msg) { el.hidden = true; el.textContent = ''; return; }
    el.hidden = false;
    el.textContent = msg;
  }

  function saveCode(code) {
    try { localStorage.setItem('airshare.asCode', code); } catch (_) {}
  }
  function loadCode() {
    try { return localStorage.getItem('airshare.asCode') || ''; } catch (_) { return ''; }
  }
  $('code').value = loadCode();

  async function api(path, opts) {
    const res = await fetch(path, Object.assign({
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' }
    }, opts || {}));
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const err = new Error(data.message || data.error || ('HTTP ' + res.status));
      err.data = data;
      throw err;
    }
    return data;
  }

  function renderApps(items) {
    appsEl.hidden = !items.length;
    appsEl.innerHTML = items.map((app) => {
      const art = app.artworkUrl512
        ? '<img src="' + app.artworkUrl512.replace(/"/g, '') + '" alt="" />'
        : '<div style="width:56px;height:56px;border-radius:12px;background:#222"></div>';
      return '<button type="button" class="app" data-id="' + app.trackId + '">'
        + art
        + '<div><div class="name"></div><div class="meta"></div></div>'
        + '<span class="pill">Select</span></button>';
    }).join('');
    Array.from(appsEl.children).forEach((btn, i) => {
      const app = items[i];
      btn.querySelector('.name').textContent = app.trackName;
      btn.querySelector('.meta').textContent = (app.artistName || '') + (app.bundleId ? ' · ' + app.bundleId : '');
      btn.addEventListener('click', () => selectApp(app, btn));
    });
  }

  async function selectApp(app, btn) {
    selectedApp = app;
    selectedVersion = null;
    Array.from(appsEl.querySelectorAll('.app')).forEach((el) => el.classList.remove('active'));
    if (btn) btn.classList.add('active');
    versionsPanel.hidden = false;
    syncPanel.hidden = true;
    versionsEl.innerHTML = '<p class="hint">Loading versions…</p>';
    showErr('versionsErr', '');
    try {
      const data = await api('/v1/store/versions?id=' + encodeURIComponent(app.trackId));
      const versions = data.versions || [];
      if (!versions.length) {
        versionsEl.innerHTML = '<p class="hint">No version history found — you can still call the current build.</p>';
        selectedVersion = {
          versionString: app.version || 'current',
          versionId: null,
          isCurrent: true
        };
        syncPanel.hidden = false;
        return;
      }
      versionsEl.innerHTML = versions.map((v, idx) => {
        return '<button type="button" class="ver" data-idx="' + idx + '">'
          + '<div><div class="name"></div><div class="meta"></div></div>'
          + '<span class="pill">' + (v.isCurrent ? 'Current' : 'Pick') + '</span></button>';
      }).join('');
      Array.from(versionsEl.children).forEach((btn2, i) => {
        const v = versions[i];
        btn2.querySelector('.name').textContent = v.versionString || ('build ' + (v.versionId || ''));
        btn2.querySelector('.meta').textContent = [
          v.versionId ? ('evid ' + v.versionId) : null,
          v.releaseDate ? String(v.releaseDate).slice(0, 10) : null
        ].filter(Boolean).join(' · ');
        btn2.addEventListener('click', () => {
          selectedVersion = v;
          Array.from(versionsEl.querySelectorAll('.ver')).forEach((el) => el.classList.remove('active'));
          btn2.classList.add('active');
          syncPanel.hidden = false;
          downloadBtn.hidden = true;
          statusEl.hidden = true;
        });
      });
    } catch (err) {
      showErr('versionsErr', err.message || 'Could not load versions');
    }
  }

  async function doSearch() {
    const q = queryEl.value.trim();
    showErr('searchErr', '');
    appsEl.hidden = true;
    versionsPanel.hidden = true;
    syncPanel.hidden = true;
    selectedApp = null;
    selectedVersion = null;
    if (!q) return;
    $('searchBtn').disabled = true;
    try {
      const data = await api('/v1/store/search?q=' + encodeURIComponent(q));
      const items = data.items || (data.app ? [data.app] : []);
      if (!items.length) {
        showErr('searchErr', 'No apps found');
        return;
      }
      renderApps(items);
      if (data.resolved || items.length === 1) {
        await selectApp(items[0], appsEl.children[0]);
      }
    } catch (err) {
      showErr('searchErr', err.message || 'Lookup failed');
    } finally {
      $('searchBtn').disabled = false;
    }
  }

  function setStatus(lines) {
    statusEl.hidden = false;
    statusEl.textContent = Array.isArray(lines) ? lines.join('\\n') : String(lines || '');
  }

  function stopPoll() {
    if (pollTimer) clearInterval(pollTimer);
    pollTimer = null;
  }

  async function pollJob() {
    if (!jobId) return;
    try {
      const data = await api('/v1/web/decrypt/' + encodeURIComponent(jobId));
      const job = data.job || {};
      const phase = job.phase || job.status || '…';
      const lines = [
        'Job ' + job.id,
        'Status · ' + (job.status || 'unknown'),
        'Phase · ' + phase,
        job.meta && job.meta.progressMessage ? ('Phone · ' + job.meta.progressMessage) : null,
        job.error ? ('Error · ' + job.error) : null
      ].filter(Boolean);
      setStatus(lines);
      if (job.status === 'completed' && data.downloadPath) {
        const fileName = (job.meta && job.meta.fileName) || 'decrypted.ipa';
        downloadBtn.hidden = false;
        downloadBtn.href = data.downloadPath;
        downloadBtn.setAttribute('download', fileName);
        downloadBtn.textContent = 'Download decrypted IPA · ' + fileName;
        if (!didAutoDownload) {
          didAutoDownload = true;
          // Kick the IPA download as soon as the phone finishes uploading.
          const a = document.createElement('a');
          a.href = data.downloadPath;
          a.setAttribute('download', fileName);
          a.rel = 'noopener';
          document.body.appendChild(a);
          a.click();
          a.remove();
          setStatus(lines.concat(['IPA ready — download started.']));
        }
        stopPoll();
      } else if (job.status === 'failed' || job.status === 'cancelled') {
        if ((job.phase || '') === 'upload_failed' || /upload/i.test(job.error || '')) {
          showErr('syncErr', 'Phone decrypted the app but the IPA upload failed. Keep AirShare open on Wi‑Fi and tap Call phone again.');
        }
        stopPoll();
      }
    } catch (err) {
      setStatus('Poll error · ' + (err.message || 'failed'));
    }
  }

  async function callPhone() {
    showErr('syncErr', '');
    downloadBtn.hidden = true;
    didAutoDownload = false;
    stopPoll();
    if (!selectedApp) {
      showErr('syncErr', 'Pick an app first');
      return;
    }
    const code = $('code').value.trim().toUpperCase();
    if (!/^AS-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2}$/i.test(code)
        && !/^UNL-[0-9A-F]{5}-[0-9A-F]{3}-[0-9A-F]{2}$/i.test(code)) {
      showErr('syncErr', 'Enter a valid AS License from your phone');
      return;
    }
    saveCode(code);
    $('decryptBtn').disabled = true;
    setStatus('Queuing decrypt on ' + code + '…');
    try {
      const body = {
        code,
        adamId: selectedApp.trackId,
        bundleId: selectedApp.bundleId,
        trackName: selectedApp.trackName,
        artworkUrl: selectedApp.artworkUrl512,
        versionString: (selectedVersion && selectedVersion.versionString) || selectedApp.version || null,
        versionId: (selectedVersion && selectedVersion.versionId) || null
      };
      const data = await api('/v1/web/decrypt', {
        method: 'POST',
        body: JSON.stringify(body)
      });
      jobId = data.job && data.job.id;
      setStatus([
        'Queued · ' + jobId,
        'Waiting for AirShare on this license to claim the job…',
        'Keep the app open and signed into the App Store.'
      ]);
      pollTimer = setInterval(pollJob, 2500);
      pollJob();
    } catch (err) {
      showErr('syncErr', err.message || 'Could not queue decrypt');
      statusEl.hidden = true;
    } finally {
      $('decryptBtn').disabled = false;
    }
  }

  $('searchBtn').addEventListener('click', doSearch);
  queryEl.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') doSearch();
  });
  $('decryptBtn').addEventListener('click', callPhone);
})();
  </script>
</body>
</html>`;
}

module.exports = { render };
