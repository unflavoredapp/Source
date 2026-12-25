// Load with: <script src="dylib-library.js" defer></script>
(() => {
document.head.insertAdjacentHTML('beforeend', `<style>
  .dylib-page{padding:8px 16px 12px}
  .dylib-page h1{margin:8px 0 16px;font-size:28px;font-weight:500}
  .dylib-page form{display:flex;gap:8px}
  .dylib-page input{flex:1;min-width:0;padding:12px;border:0;border-radius:10px;background:#2a2a2c;color:#eee;font-size:16px}
  .dylib-page button,.dylib-page .dl,.dylib-page .open{padding:12px 18px;border:0;border-radius:99px;background:#5289f5;color:#fff;font-size:16px;text-decoration:none}
  .dylib-page .dylib-card{display:block;background:#1e1e20;border-radius:12px;padding:14px;margin-top:10px;overflow-wrap:anywhere}
  .dylib-page .dylib-card strong{display:block;overflow:visible;text-overflow:unset;white-space:normal;font-size:16px}
  .dylib-page .dylib-card .meta{display:block;white-space:normal;overflow-wrap:anywhere}
  .dylib-page .meta{color:#999;font-size:13px;margin:6px 0 12px}
  .dylib-page .file{display:block;margin-top:10px;color:#999;font-size:13px}
  .dylib-page #file{display:block;width:100%;margin-top:6px;box-sizing:border-box}
  .dylib-page .pick{display:flex;gap:10px;align-items:flex-start}
  .dylib-page .pick input{width:auto;flex:none;margin-top:4px}
  .dylib-page #add{margin-top:12px}
  .dylib-page #back{margin:12px 0 0;background:#2a2a2c}
  .dylib-page .app{display:block;width:100%;text-align:left;background:#1e1e20;color:#eee;border-radius:12px;padding:14px;margin-top:10px}
  .dylib-page .app strong{display:block;font-size:17px}
  #rail{position:fixed;right:2px;top:46%;transform:translateY(-50%);display:flex;flex-direction:column;align-items:center;gap:2px;z-index:2;touch-action:none;padding:6px 0}
  #rail button{padding:0;width:28px;min-height:22px;border:0;border-radius:6px;background:transparent;color:#5289f5;font-size:14px;font-weight:700;line-height:22px}
  body.grouped{padding-right:36px}
  .dylib-page .repo{margin:18px 0 0;color:#999;font-size:13px;font-weight:700;letter-spacing:.04em;text-transform:uppercase}
  .dylib-page .set{display:block;width:100%;text-align:left;background:#1e1e20;color:#eee;border-radius:12px;padding:14px;margin-top:10px}
  .dylib-page .set strong{display:block;font-size:17px}
  .dylib-page .set[aria-expanded="true"]{border-radius:12px 12px 0 0}
  .dylib-page .drop{background:#18181a;border-radius:0 0 12px 12px;padding:0 10px 10px;margin-top:0}
  .dylib-page .drop .dylib-card{background:#1e1e20}
  .dylib-lock{max-width:420px;margin:48px auto 24px;text-align:center}
  .dylib-lock img{width:72px;height:72px;object-fit:contain}
  .dylib-lock h1{margin:16px 0 8px}
  .dylib-lock p{color:#d1d1d6;font-size:15px;line-height:1.4}
  .dylib-lock a{display:inline-block;margin-top:16px;padding:12px 18px;border-radius:99px;background:#5289f5;color:#fff;text-decoration:none}
</style>`);
const libraryMarkup = `
<h1>Dylib library</h1>
<form id="form">
  <input id="repo" value="dylibs.json" placeholder="JSON URL or dylibs.json" autocapitalize="off" autocorrect="off" required>
  <button>Import</button>
</form>
<label class="file">Import JSON file
  <input id="file" type="file" accept="application/json,.json">
</label>
<p id="status"></p>
<button id="back" type="button" hidden>Apps</button>
<input id="filter" placeholder="Filter apps..." style="width:100%;box-sizing:border-box">
<div id="list"></div>
<div id="rail" hidden></div>
<button id="add" type="button" hidden>Add checked to library</button>
`;
const lockMarkup = `
<div class="dylib-lock">
  <img src="/icons/encrypted.png?v=2" alt="">
  <h1>Dylib library is locked</h1>
  <p>This page is only for admin and staff. Guests and users can add dylibs with Tweak it on the app page.</p>
  <a href="/login">Log in</a>
</div>
`;
const pageRoot = document.getElementById('dylibPage') || document.body;
async function libraryAccess() {
  try {
    const res = await fetch('/api/account/request-status', { credentials: 'same-origin' });
    if (!res.ok) return false;
    const data = await res.json();
    return !!(data.staff || data.founder);
  } catch (err) {
    return false;
  }
}

const $ = id => document.getElementById(id);
let items = [];
let loadId = 0;
let view = 'dylibs';
let inspectId = '';
let inspectApp = null;
let openGroup = '';
let openSets = new Set();
let inspectRepo = '';
let inspectRepoName = '';

function el(tag, text, cls) {
  const node = document.createElement(tag);
  node.textContent = text;
  if (cls) node.className = cls;
  return node;
}

function groupName(item) {
  if (item.app) return item.app;
  if (item.folder) {
    const match = String(item.folder).match(/^(.+) \([^)]+\)$/);
    return match ? match[1] : item.folder;
  }
  return String(item.name || 'Dylib').replace(/\.dylib$/i, '');
}

function groupKey(item) {
  if (item.folder) return 'folder:' + item.folder;
  if (item.app || item.bundleId) return 'app:' + (item.bundleId || item.app);
  return 'file:' + item.name;
}

function letterFor(name) {
  const ch = String(name || '').trim().charAt(0).toUpperCase();
  return /[A-Z]/.test(ch) ? ch : '#';
}

function appGroupKey(item) {
  const bundle = String(item.bundleId || '').trim().toLowerCase();
  if (bundle) return 'bundle:' + bundle;
  const name = groupName(item).trim().toLowerCase();
  if (item.app || item.folder) return 'name:' + name;
  return groupKey(item);
}

function repoSetKey(item) {
  return String(item.set || item.repo || 'saved');
}

function repoSetName(item) {
  return String(item.repoName || item.repo || 'Saved library');
}

function sourceSetName(item) {
  const app = String(item.app || '').trim();
  if (app) return app;
  const folder = String(item.folder || '').trim();
  if (folder) {
    const match = folder.match(/^(.+) \([^)]+\)$/);
    return match ? match[1] : folder;
  }
  return String(item.name || 'Dylib').replace(/\.dylib$/i, '');
}

function sourceSetKey(item) {
  return `${item.folder || item.app || item.bundleId || item.name || 'set'}|${repoSetKey(item)}`;
}

function fileHaystack(item) {
  return `${item.name} ${item.folder || ''} ${item.app || ''} ${item.bundleId || ''} ${item.repoName || ''} ${item.repo || ''}`.toLowerCase();
}

function librarySets(group) {
  const map = new Map();
  (group.rows || []).forEach(item => {
    const key = sourceSetKey(item);
    if (!map.has(key)) {
      map.set(key, {
        key,
        name: sourceSetName(item),
        repoKey: repoSetKey(item),
        repoName: repoSetName(item),
        repo: item.repo || '',
        fromRepo: !!(item.repo || item.repoName || (item.set && item.set !== 'saved')),
        rows: []
      });
    }
    map.get(key).rows.push(item);
  });
  return [...map.values()].sort((a, b) => a.repoName.localeCompare(b.repoName, undefined, { sensitivity: 'base' }) || a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
}

function groups() {
  // Inside an app, the same box filters sets and files. Keep every row so the open group stays put.
  const q = openGroup ? '' : $('filter').value.toLowerCase();
  const map = new Map();
  items.forEach(item => {
    if (item.kind === 'app' || item.pick) return;
    const key = appGroupKey(item);
    const name = groupName(item);
    const hay = `${name} ${item.folder || ''} ${item.bundleId || ''} ${item.repoName || ''} ${item.repo || ''} ${item.name}`.toLowerCase();
    if (q && !hay.includes(q)) return;
    if (!map.has(key)) map.set(key, { key, name, folder: item.folder || '', bundleId: item.bundleId || '', rows: [] });
    const group = map.get(key);
    if (!group.bundleId && item.bundleId) group.bundleId = item.bundleId;
    group.rows.push(item);
  });
  return [...map.values()].sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
}

function jumpLetter(letter) {
  const rows = [...$('list').querySelectorAll('[data-letter]')];
  const target = rows.find(node => node.dataset.letter >= letter) || rows[rows.length - 1];
  if (target) target.scrollIntoView({ block: 'start' });
}

function renderRail(list) {
  const rail = $('rail');
  const letters = [...new Set(list.map(group => letterFor(group.name)))];
  const show = view === 'dylibs' && !openGroup && !inspectId && letters.length > 0;
  rail.hidden = !show;
  document.body.classList.toggle('grouped', show);
  if (!show) {
    rail.replaceChildren();
    return;
  }
  rail.replaceChildren(...letters.map(letter => {
    const button = el('button', letter);
    button.type = 'button';
    button.addEventListener('click', () => jumpLetter(letter));
    return button;
  }));
}

function renderGroups() {
  const list = groups();
  $('back').hidden = true;
  $('filter').placeholder = 'Filter apps...';
  $('status').textContent = list.length === 1 ? '1 app' : `${list.length} apps`;
  $('list').replaceChildren(...list.map(group => {
    const sets = librarySets(group);
    const repos = new Set(sets.map(set => set.repoKey));
    const button = el('button', '', 'app');
    button.type = 'button';
    button.dataset.letter = letterFor(group.name);
    button.append(
      el('strong', group.name),
      el('div', `${sets.length} ${sets.length === 1 ? 'set' : 'sets'} · ${group.rows.length} ${group.rows.length === 1 ? 'dylib' : 'dylibs'}${repos.size > 1 ? ' · ' + repos.size + ' repos' : ''}${group.bundleId ? ' · ' + group.bundleId : ''}`, 'meta')
    );
    button.addEventListener('click', () => {
      openGroup = group.key;
      openSets = new Set();
      $('filter').value = '';
      render();
    });
    return button;
  }));
  renderRail(list);
}

function renderGroupFiles() {
  const group = groups().find(row => row.key === openGroup) || { name: 'App', rows: [] };
  const q = $('filter').value.toLowerCase();
  $('back').hidden = false;
  $('back').textContent = 'Apps';
  renderRail([]);
  $('filter').placeholder = 'Filter sets...';
  const sets = librarySets(group).map(set => {
    const nameHit = `${set.name} ${set.repoName} ${set.repo}`.toLowerCase().includes(q);
    const rows = !q || nameHit ? set.rows : set.rows.filter(item => fileHaystack(item).includes(q));
    return { ...set, rows };
  }).filter(set => set.rows.length);
  const repoCount = new Set(sets.map(set => set.repoKey)).size;
  $('status').textContent = sets.length === 1 ? `${group.name} · 1 set` : `${group.name} · ${sets.length} sets`;
  const nodes = [];
  let lastRepo = '';
  sets.forEach(set => {
    if (repoCount > 1 && set.repoName !== lastRepo) {
      nodes.push(el('div', set.repoName, 'repo'));
      lastRepo = set.repoName;
    }
    const expanded = openSets.has(set.key);
    const button = el('button', '', 'set');
    button.type = 'button';
    button.setAttribute('aria-expanded', expanded ? 'true' : 'false');
    button.append(
      el('strong', set.name),
      el('div', `${set.rows.length} ${set.rows.length === 1 ? 'dylib' : 'dylibs'}${set.fromRepo ? ' · ' + set.repoName : ''}`, 'meta')
    );
    button.addEventListener('click', () => {
      if (openSets.has(set.key)) openSets.delete(set.key);
      else openSets.add(set.key);
      render();
    });
    nodes.push(button);
    if (expanded) {
      const drop = el('div', '', 'drop');
      set.rows
        .slice()
        .sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }))
        .forEach(item => drop.append(dylibCard(item)));
      nodes.push(drop);
    }
  });
  if (!nodes.length) nodes.push(el('p', 'No sets match that filter.', 'meta'));
  $('list').replaceChildren(...nodes);
}

function dylibCard(i) {
  const card = el('div', '', 'dylib-card');
  const link = el('a', 'Download', 'dl');
  link.href = i.url;
  const body = el('div', '');
  body.append(
    el('strong', i.name),
    el('div', `${groupName(i)} · ${i.version} · ${(i.size / 1024).toFixed(0)} KB`, 'meta'),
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
}

function render() {
  if (view === 'dylibs' && !inspectId && items.some(i => i.kind !== 'app')) {
    if (openGroup) renderGroupFiles();
    else renderGroups();
    return;
  }
  $('back').hidden = true;
  $('filter').placeholder = view === 'apps' ? 'Filter apps...' : 'Filter files...';
  renderRail([]);
  const q = $('filter').value.toLowerCase();
  if (view === 'apps') {
    $('list').replaceChildren(...items
      .filter(i => `${i.name} ${i.folder || ''} ${i.bundleId || ''}`.toLowerCase().includes(q))
      .map(i => {
        const card = el('div', '', 'dylib-card');
        const open = el('button', 'Open IPA', 'open');
        open.type = 'button';
        open.addEventListener('click', () => openApp(i));
        card.append(
          el('strong', i.name),
          el('div', `${i.bundleId || 'No bundle ID'} · ${i.version} · ${i.size >= 1024 * 1024 ? (i.size / 1024 / 1024).toFixed(1) + ' MB' : Math.max(1, Math.round(i.size / 1024)) + ' KB'}`, 'meta'),
          open
        );
        return card;
      }));
    return;
  }
  $('list').replaceChildren(...items
    .filter(i => `${i.name} ${i.folder || ''} ${i.bundleId || ''} ${i.license || ''}`.toLowerCase().includes(q))
    .map(i => {
      const card = el('div', '', 'dylib-card');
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
    openGroup = '';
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
      app: row.app || '',
      bundleId: row.bundleId || '',
      repo: row.repo || '',
      repoName: row.repoName || '',
      set: row.set || '',
      digest: row.sha256 || 'No checksum available',
      kind: 'dylib',
      url: url.href
    }];
  });
  inspectId = '';
  openGroup = '';
  openSets = new Set();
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
    inspectRepo = src.origin === location.origin ? '' : src.href;
    inspectRepoName = String((data && (data.name || data.repoName || data.title)) || '');
    show(data, base, src.origin === location.origin);
  } catch (err) {
    if (id !== loadId) return;
    $('status').textContent = err.message;
  }
}

function startLibrary() {
  pageRoot.insertAdjacentHTML('beforeend', libraryMarkup);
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
    inspectRepo = 'file:' + file.name;
    inspectRepoName = file.name;
    show(data, location.href, false);
  } catch (err) {
    if (id !== loadId) return;
    $('status').textContent = err.message;
  }
});

$('filter').addEventListener('input', render);
$('back').addEventListener('click', () => {
  openGroup = '';
  openSets = new Set();
  $('filter').value = '';
  render();
});
$('rail').addEventListener('pointerdown', event => {
  const rail = $('rail');
  rail.setPointerCapture(event.pointerId);
  const pick = clientY => {
    const buttons = [...rail.querySelectorAll('button')];
    if (!buttons.length) return;
    const box = rail.getBoundingClientRect();
    const index = Math.max(0, Math.min(buttons.length - 1, Math.floor((clientY - box.top) / box.height * buttons.length)));
    jumpLetter(buttons[index].textContent);
  };
  pick(event.clientY);
  const move = moveEvent => pick(moveEvent.clientY);
  const stop = () => {
    rail.removeEventListener('pointermove', move);
    rail.removeEventListener('pointerup', stop);
    rail.removeEventListener('pointercancel', stop);
  };
  rail.addEventListener('pointermove', move);
  rail.addEventListener('pointerup', stop);
  rail.addEventListener('pointercancel', stop);
});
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
        bundleId: inspectApp && inspectApp.bundleId,
        repo: inspectRepo,
        repoName: inspectRepoName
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
}

libraryAccess().then(allowed => {
  if (!allowed) {
    pageRoot.innerHTML = lockMarkup;
    return;
  }
  startLibrary();
});
})();
