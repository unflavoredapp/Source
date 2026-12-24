// Load with: <script src="dylib-library.js" defer></script>
(() => {
document.head.insertAdjacentHTML('beforeend', `<meta name="viewport" content="width=device-width,initial-scale=1"><style>
body{font:16px -apple-system,system-ui,sans-serif;background:#121212;color:#eee;margin:0;padding:16px}
  form{display:flex;gap:8px}
  input{flex:1;min-width:0;padding:12px;border:0;border-radius:10px;background:#2a2a2c;color:#eee;font-size:16px}
  button,.dl,.open{padding:12px 18px;border:0;border-radius:99px;background:#5289f5;color:#fff;font-size:16px;text-decoration:none}
  .card{background:#1e1e20;border-radius:12px;padding:14px;margin-top:10px;overflow-wrap:anywhere}
  .meta{color:#999;font-size:13px;margin:6px 0 12px}
  .file{display:block;margin-top:10px;color:#999;font-size:13px}
  #file{display:block;width:100%;margin-top:6px;box-sizing:border-box}
  .pick{display:flex;gap:10px;align-items:flex-start}
  .pick input{width:auto;flex:none;margin-top:4px}
  #add{margin-top:12px}
</style>`);
document.body.insertAdjacentHTML('beforeend', `
<h1>Dylib library</h1>
<form id="form">
  <input id="repo" value="dylibs.json" placeholder="JSON URL or dylibs.json" autocapitalize="off" autocorrect="off" required>
  <button>Import</button>
</form>
<label class="file">Import JSON file
  <input id="file" type="file" accept="application/json,.json">
</label>
<p id="status"></p>
<input id="filter" placeholder="Filter files..." style="width:100%;box-sizing:border-box">
<div id="list"></div>
<button id="add" type="button" hidden>Add checked to library</button>
`);

const $ = id => document.getElementById(id);
let items = [];
let loadId = 0;
let view = 'dylibs';
let inspectId = '';
let inspectApp = null;

function el(tag, text, cls) {
  const node = document.createElement(tag);
  node.textContent = text;
  if (cls) node.className = cls;
  return node;
}

function render() {
  const q = $('filter').value.toLowerCase();
  $('list').replaceChildren(...items
    .filter(i => `${i.name} ${i.folder || ''} ${i.bundleId || ''}`.toLowerCase().includes(q))
    .map(i => {
      const card = el('div', '', 'card');
      if (i.kind === 'app') {
        const open = el('button', 'Open IPA', 'open');
        open.type = 'button';
        open.addEventListener('click', () => openApp(i));
        card.append(
          el('strong', i.name),
          el('div', `${i.bundleId || 'No bundle ID'} · ${i.version} · ${i.size >= 1024 * 1024 ? (i.size / 1024 / 1024).toFixed(1) + ' MB' : Math.max(1, Math.round(i.size / 1024)) + ' KB'}`, 'meta'),
          open
        );
        return card;
      }
      const link = el('a', 'Download', 'dl');
      link.href = i.url;
      const body = el('div', '');
      body.append(
        el('strong', i.name),
        el('div', `${i.folder || i.license} · ${i.version} · ${(i.size / 1024).toFixed(0)} KB`, 'meta'),
        el('div', i.digest, 'meta'),
        link
      );
      if (i.pick) {
        const row = el('div', '', 'pick');
        const box = document.createElement('input');
        box.type = 'checkbox';
        box.checked = !!i.checked;
        box.addEventListener('change', () => { i.checked = box.checked; });
        row.append(box, body);
        card.append(row);
      } else {
        card.append(body);
      }
      return card;
    }));
}

function entryUrl(row) {
  return row && (row.url || row.file || row.downloadURL || row.downloadUrl);
}

function collect(data) {
  if (Array.isArray(data)) return data;
  if (data && Array.isArray(data.dylibs)) return data.dylibs;
  const found = [];
  const walk = node => {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) {
      node.forEach(walk);
      return;
    }
    const raw = entryUrl(node);
    if (typeof raw === 'string' && raw.split('?')[0].toLowerCase().endsWith('.dylib')) found.push(node);
    Object.values(node).forEach(walk);
  };
  walk(data);
  return found;
}

function collectApps(data, src) {
  const rows = Array.isArray(data) ? data : (data && Array.isArray(data.apps) ? data.apps : []);
  return rows.flatMap(row => {
    if (!row || typeof row !== 'object') return [];
    const raw = row.downloadURL || row.downloadUrl || row.url;
    if (!raw) return [];
    let url;
    try {
      url = new URL(String(raw), src);
    } catch {
      return [];
    }
    const path = url.pathname.toLowerCase();
    if (!path.endsWith('.ipa') && !url.href.toLowerCase().includes('.ipa')) return [];
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return [];
    return [{
      kind: 'app',
      name: String(row.name || 'App'),
      bundleId: String(row.bundleIdentifier || row.bundleID || row.bundleId || ''),
      version: row.version || '?',
      size: row.size || 0,
      url: url.href
    }];
  });
}

async function openApp(app) {
  const id = ++loadId;
  $('status').textContent = 'Downloading IPA...';
  try {
    const res = await fetch('/api/dylibs/inspect', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ url: app.url })
    });
    const payload = await res.json();
    if (!res.ok) throw new Error(payload.error || ('Server returned ' + res.status));
    if (id !== loadId) return;
    view = 'dylibs';
    inspectId = payload.id || '';
    inspectApp = app;
    items = (payload.dylibs || []).map(row => ({
      kind: 'dylib',
      pick: true,
      checked: true,
      name: String(row.name),
      version: app.version || '?',
      size: row.size || 0,
      license: app.name,
      digest: row.sha256 || row.path || 'No checksum available',
      url: row.url
    }));
    $('add').hidden = !items.length;
    $('status').textContent = items.length
      ? `${items.length} dylibs in ${app.name}`
      : `No dylibs in ${app.name}. App deleted.`;
    render();
  } catch (err) {
    if (id !== loadId) return;
    $('status').textContent = err.message;
  }
}

function show(data, src, sameSiteOnly) {
  const dylibs = collect(data).flatMap(row => {
    if (!row || typeof row !== 'object') return [];
    const raw = entryUrl(row);
    if (!raw) return [];
    let url;
    try {
      url = new URL(String(raw), src);
    } catch {
      return [];
    }
    if (!url.pathname.toLowerCase().endsWith('.dylib')) return [];
    if (sameSiteOnly && url.origin !== location.origin) return [];
    if (!sameSiteOnly && url.protocol !== 'https:' && url.protocol !== 'http:') return [];
    const name = row.name || decodeURIComponent(url.pathname.split('/').pop() || 'Dylib');
    return [{
      name: String(name),
      version: row.version || '?',
      size: row.size || 0,
      license: row.license || 'No license listed',
      folder: row.folder || '',
      digest: row.sha256 || 'No checksum available',
      kind: 'dylib',
      url: url.href
    }];
  });
  inspectId = '';
  $('add').hidden = true;
  if (dylibs.length) {
    view = 'dylibs';
    items = dylibs;
    $('status').textContent = `${items.length} dylibs`;
  } else {
    view = 'apps';
    items = collectApps(data, src);
    $('status').textContent = items.length ? `${items.length} ${items.length === 1 ? 'app' : 'apps'}` : '0 dylibs';
  }
  render();
}

async function loadUrl() {
  const id = ++loadId;
  items = [];
  render();
  $('status').textContent = 'Loading...';
  try {
    const src = new URL($('repo').value.trim(), location.href);
    let data;
    let base = src;
    if (src.origin === location.origin) {
      const res = await fetch(src);
      if (!res.ok) throw new Error('Server returned ' + res.status);
      data = await res.json();
    } else {
      if (src.protocol !== 'https:') throw new Error('Use an https JSON URL');
      const res = await fetch('/api/dylibs/import', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: src.href })
      });
      const payload = await res.json();
      if (!res.ok) throw new Error(payload.error || ('Server returned ' + res.status));
      data = payload.data;
      base = payload.url || src.href;
    }
    if (id !== loadId) return;
    show(data, base, src.origin === location.origin);
  } catch (err) {
    if (id !== loadId) return;
    $('status').textContent = err.message;
  }
}

$('form').addEventListener('submit', e => {
  e.preventDefault();
  loadUrl();
});

$('file').addEventListener('change', async () => {
  const file = $('file').files[0];
  if (!file) return;
  const id = ++loadId;
  items = [];
  render();
  $('status').textContent = 'Loading...';
  try {
    const data = JSON.parse(await file.text());
    if (id !== loadId) return;
    show(data, location.href, false);
  } catch (err) {
    if (id !== loadId) return;
    $('status').textContent = err.message;
  }
});

$('filter').addEventListener('input', render);
$('add').addEventListener('click', async () => {
  const names = items.filter(i => i.pick && i.checked).map(i => i.name);
  if (!names.length) {
    $('status').textContent = 'Check at least one dylib to add.';
    return;
  }
  $('status').textContent = 'Adding to library...';
  try {
    const res = await fetch('/api/dylibs/add', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        id: inspectId,
        names,
        app: inspectApp && inspectApp.name,
        bundleId: inspectApp && inspectApp.bundleId
      })
    });
    const payload = await res.json();
    if (!res.ok) throw new Error(payload.error || ('Server returned ' + res.status));
    inspectId = '';
    inspectApp = null;
    $('add').hidden = true;
    $('repo').value = 'dylibs.json';
    await loadUrl();
    $('status').textContent = `Added ${payload.count} ${payload.count === 1 ? 'dylib' : 'dylibs'}. App deleted.`;
  } catch (err) {
    $('status').textContent = err.message;
  }
});
loadUrl();
})();
