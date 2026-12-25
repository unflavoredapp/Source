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
  #back{margin:12px 0 0;background:#2a2a2c}
  .app{display:block;width:100%;text-align:left;background:#1e1e20;color:#eee;border-radius:12px;padding:14px;margin-top:10px}
  .app strong{display:block;font-size:17px}
  #rail{position:fixed;right:2px;top:46%;transform:translateY(-50%);display:flex;flex-direction:column;align-items:center;gap:2px;z-index:2;touch-action:none;padding:6px 0}
  #rail button{padding:0;width:28px;min-height:22px;border-radius:6px;background:transparent;color:#5289f5;font-size:14px;font-weight:700;line-height:22px}
  body.grouped{padding-right:36px}
  #cats{display:flex;gap:8px;overflow-x:auto;margin-top:12px;padding-bottom:2px}
  #cats[hidden]{display:none}
  #cats button{padding:8px 14px;background:#2a2a2c;color:#eee;white-space:nowrap}
  #cats button.on{background:#5289f5;color:#fff}
  .cat{margin:18px 0 0;color:#999;font-size:13px;font-weight:700;letter-spacing:.04em;text-transform:uppercase}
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
<button id="back" type="button" hidden>Apps</button>
<input id="filter" placeholder="Filter apps..." style="width:100%;box-sizing:border-box">
<div id="cats" hidden></div>
<div id="list"></div>
<div id="rail" hidden></div>
<button id="add" type="button" hidden>Add checked to library</button>
`);

const $ = id => document.getElementById(id);
let items = [];
let loadId = 0;
let view = 'dylibs';
let inspectId = '';
let inspectApp = null;
let openGroup = '';
let openSet = '';
let openCategory = '';
let inspectRepo = '';
let inspectRepoName = '';
const CATEGORY_ORDER = ['Appearance', 'Audio', 'Video', 'Interface', 'Fixes', 'Helpers', 'Other'];
const CATEGORY_RULES = [
  ['Helpers', ['appgroups', 'appgroup', 'inject', 'loader', 'substrate', 'substitute', 'ellekit', 'helper', 'support', 'plugin']],
  ['Fixes', ['crashfix', 'crash', 'hotfix']],
  ['Audio', ['audio', 'sound', 'music', 'equalizer', 'volume']],
  ['Video', ['video', 'subtitle', 'caption']],
  ['Appearance', ['shader', 'glass', 'theme', 'blur', 'liquid', 'font', 'icon']],
  ['Interface', ['menu', 'settings', 'setting']]
];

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

function dylibWords(name) {
  return String(name || '')
    .replace(/\.dylib$/i, '')
    .replace(/([a-z0-9])([A-Z])/g, '$1 $2')
    .replace(/[^A-Za-z0-9]+/g, ' ')
    .toLowerCase()
    .trim();
}

function dylibCategory(item) {
  const explicit = String(item && item.category || '').trim();
  if (explicit) return explicit;
  const text = dylibWords(item && item.name);
  const compact = text.replace(/ /g, '');
  for (const [category, keys] of CATEGORY_RULES) {
    if (keys.some(key => compact.includes(key) || text.split(' ').includes(key))) return category;
  }
  return 'Other';
}

function categoryRank(name) {
  if (name === 'Other') return 1000;
  const index = CATEGORY_ORDER.indexOf(name);
  return index >= 0 ? index : 500;
}

function fileHaystack(item) {
  return `${item.name} ${item.folder || ''} ${item.bundleId || ''} ${dylibCategory(item)}`.toLowerCase();
}

function categorySections(rows) {
  const map = new Map();
  rows.forEach(item => {
    const category = dylibCategory(item);
    if (!map.has(category)) map.set(category, []);
    map.get(category).push(item);
  });
  return [...map.entries()]
    .map(([category, sectionRows]) => ({
      category,
      rows: sectionRows.slice().sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }))
    }))
    .sort((a, b) => categoryRank(a.category) - categoryRank(b.category) || a.category.localeCompare(b.category));
}

function renderCategoryChips(rows) {
  const cats = $('cats');
  const names = [];
  rows.forEach(item => {
    const category = dylibCategory(item);
    if (!names.includes(category)) names.push(category);
  });
  names.sort((a, b) => categoryRank(a) - categoryRank(b) || a.localeCompare(b));
  if (openCategory && !names.includes(openCategory)) openCategory = '';
  const show = names.length > 1;
  cats.hidden = !show;
  if (!show) {
    cats.replaceChildren();
    return;
  }
  cats.replaceChildren(...['All', ...names].map(name => {
    const button = el('button', name);
    button.type = 'button';
    const active = name === 'All' ? !openCategory : openCategory === name;
    if (active) button.className = 'on';
    button.setAttribute('aria-pressed', active ? 'true' : 'false');
    button.addEventListener('click', () => {
      openCategory = name === 'All' ? '' : name;
      render();
    });
    return button;
  }));
}

function renderCategorizedFiles(rows) {
  renderCategoryChips(rows);
  const visible = openCategory ? rows.filter(item => dylibCategory(item) === openCategory) : rows;
  const nodes = [];
  categorySections(visible).forEach(section => {
    nodes.push(el('div', section.category, 'cat'));
    section.rows.forEach(item => nodes.push(dylibCard(item)));
  });
  if (!nodes.length) nodes.push(el('p', 'No files match that filter.', 'meta'));
  $('list').replaceChildren(...nodes);
}

function groups() {
  // Inside an app, the same box filters files. Keep every row so a category
  // query such as "helpers" still finds the open group.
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

function repoSets(group) {
  const map = new Map();
  (group.rows || []).forEach(item => {
    const key = repoSetKey(item);
    if (!map.has(key)) map.set(key, { key, name: repoSetName(item), repo: item.repo || '', rows: [] });
    map.get(key).rows.push(item);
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
  $('cats').hidden = true;
  $('cats').replaceChildren();
  openCategory = '';
  $('filter').placeholder = 'Filter apps...';
  $('status').textContent = list.length === 1 ? '1 app' : `${list.length} apps`;
  $('list').replaceChildren(...list.map(group => {
    const button = el('button', '', 'app');
    button.type = 'button';
    button.dataset.letter = letterFor(group.name);
    button.append(
      el('strong', group.name),
      el('div', `${group.rows.length} ${group.rows.length === 1 ? 'dylib' : 'dylibs'}${repoSets(group).length > 1 ? ' · ' + repoSets(group).length + ' repos' : ''}${group.bundleId ? ' · ' + group.bundleId : ''}`, 'meta')
    );
    button.addEventListener('click', () => {
      openGroup = group.key;
      openSet = '';
      openCategory = '';
      $('filter').value = '';
      render();
    });
    return button;
  }));
  renderRail(list);
}

function renderGroupFiles() {
  const group = groups().find(row => row.key === openGroup) || { name: 'App', rows: [] };
  const sets = repoSets(group);
  const q = $('filter').value.toLowerCase();
  $('back').hidden = false;
  renderRail([]);
  if (sets.length > 1 && !openSet) {
    $('cats').hidden = true;
    $('cats').replaceChildren();
    openCategory = '';
    $('filter').placeholder = 'Filter repos...';
    $('status').textContent = `${group.name} · choose a repo`;
    $('list').replaceChildren(...sets
      .filter(set => `${set.name} ${set.repo}`.toLowerCase().includes(q))
      .map(set => {
        const button = el('button', '', 'app');
        button.type = 'button';
        button.append(
          el('strong', set.name),
          el('div', `${set.rows.length} ${set.rows.length === 1 ? 'dylib' : 'dylibs'}${set.repo ? ' · ' + set.repo : ''}`, 'meta')
        );
        button.addEventListener('click', () => {
          openSet = set.key;
          openCategory = '';
          $('filter').value = '';
          render();
        });
        return button;
      }));
    return;
  }
  const chosen = sets.find(set => set.key === openSet) || sets[0] || { name: group.name, rows: group.rows };
  $('filter').placeholder = 'Filter files...';
  $('status').textContent = sets.length > 1 ? `${group.name} · ${chosen.name}` : group.name;
  const rows = chosen.rows.filter(i => fileHaystack(i).includes(q));
  renderCategorizedFiles(rows);
}

function dylibCard(i) {
  const card = el('div', '', 'card');
  const link = el('a', 'Download', 'dl');
  link.href = i.url;
  const body = el('div', '');
  body.append(
    el('strong', i.name),
    el('div', `${groupName(i)} · ${dylibCategory(i)} · ${i.version} · ${(i.size / 1024).toFixed(0)} KB`, 'meta'),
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
    $('cats').hidden = true;
    $('cats').replaceChildren();
    openCategory = '';
    $('list').replaceChildren(...items
      .filter(i => `${i.name} ${i.folder || ''} ${i.bundleId || ''}`.toLowerCase().includes(q))
      .map(i => {
        const card = el('div', '', 'card');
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
  const rows = items.filter(i => fileHaystack(i).includes(q) || `${i.license || ''}`.toLowerCase().includes(q));
  renderCategoryChips(rows);
  const visible = openCategory ? rows.filter(item => dylibCategory(item) === openCategory) : rows;
  const nodes = [];
  categorySections(visible).forEach(section => {
    nodes.push(el('div', section.category, 'cat'));
    section.rows.forEach(item => {
      const card = el('div', '', 'card');
      const link = el('a', 'Download', 'dl');
      link.href = item.url;
      const body = el('div', '');
      body.append(
        el('strong', item.name),
        el('div', `${item.folder || item.license} · ${dylibCategory(item)} · ${item.version} · ${(item.size / 1024).toFixed(0)} KB`, 'meta'),
        el('div', item.digest, 'meta'),
        link
      );
      if (item.pick) {
        const row = el('div', '', 'pick');
        const box = document.createElement('input');
        box.type = 'checkbox';
        box.checked = !!item.checked;
        box.addEventListener('change', () => { item.checked = box.checked; });
        row.append(box, body);
        card.append(row);
      } else {
        card.append(body);
      }
      nodes.push(card);
    });
  });
  if (!nodes.length) nodes.push(el('p', 'No files match that filter.', 'meta'));
  $('list').replaceChildren(...nodes);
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
      category: row.category || '',
      digest: row.sha256 || 'No checksum available',
      kind: 'dylib',
      url: url.href
    }];
  });
  inspectId = '';
  openGroup = '';
  openSet = '';
  openCategory = '';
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
  if (openSet) openSet = '';
  else openGroup = '';
  openCategory = '';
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
})();
