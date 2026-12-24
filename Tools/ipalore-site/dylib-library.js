// Load with: <script src="dylib-library.js" defer></script>
(() => {
document.head.insertAdjacentHTML('beforeend', `<meta name="viewport" content="width=device-width,initial-scale=1"><style>
body{font:16px -apple-system,system-ui,sans-serif;background:#121212;color:#eee;margin:0;padding:16px}
  form{display:flex;gap:8px}
  input{flex:1;min-width:0;padding:12px;border:0;border-radius:10px;background:#2a2a2c;color:#eee;font-size:16px}
  button,.dl{padding:12px 18px;border:0;border-radius:99px;background:#5289f5;color:#fff;font-size:16px;text-decoration:none}
  .card{background:#1e1e20;border-radius:12px;padding:14px;margin-top:10px;overflow-wrap:anywhere}
  .meta{color:#999;font-size:13px;margin:6px 0 12px}
  .file{display:block;margin-top:10px;color:#999;font-size:13px}
  #file{display:block;width:100%;margin-top:6px;box-sizing:border-box}
</style>`);
document.body.insertAdjacentHTML('beforeend', `
<h1>Dylib library</h1>
<form id="form">
  <input id="repo" value="dylibs.json" autocapitalize="off" autocorrect="off" required>
  <button>Import</button>
</form>
<label class="file">Import JSON file
  <input id="file" type="file" accept="application/json,.json">
</label>
<p id="status"></p>
<input id="filter" placeholder="Filter files..." style="width:100%;box-sizing:border-box">
<div id="list"></div>
`);

const $ = id => document.getElementById(id);
let items = [];

function el(tag, text, cls) {
  const node = document.createElement(tag);
  node.textContent = text;
  if (cls) node.className = cls;
  return node;
}

function render() {
  const q = $('filter').value.toLowerCase();
  $('list').replaceChildren(...items
    .filter(i => i.name.toLowerCase().includes(q))
    .map(i => {
      const card = el('div', '', 'card');
      const link = el('a', 'Download', 'dl');
      link.href = i.url;
      card.append(
        el('strong', i.name),
        el('div', `${i.version} · ${(i.size / 1024).toFixed(0)} KB · ${i.license}`, 'meta'),
        el('div', i.digest, 'meta'),
        link
      );
      return card;
    }));
}

function show(data, src) {
  items = (data.dylibs || [])
    .map(d => ({ ...d, url: new URL(d.url, src) }))
    .filter(d => d.url.origin === location.origin && d.url.pathname.endsWith('.dylib'))
    .map(d => ({
      name: String(d.name), version: d.version || '?', size: d.size || 0,
      license: d.license || 'No license listed',
      digest: d.sha256 || 'No checksum available', url: d.url.href
    }));
  $('status').textContent = `${items.length} dylibs`;
  render();
}

$('form').addEventListener('submit', async e => {
  e.preventDefault();
  items = [];
  render();
  $('status').textContent = 'Loading...';
  try {
    // Only your own site's manifest and files are listed
    const src = new URL($('repo').value.trim(), location.href);
    if (src.origin !== location.origin) throw new Error('Use a JSON file hosted on this site');
    const res = await fetch(src);
    if (!res.ok) throw new Error('Server returned ' + res.status);
    show(await res.json(), src);
  } catch (err) {
    $('status').textContent = err.message;
  }
});

$('file').addEventListener('change', async () => {
  const file = $('file').files[0];
  if (!file) return;
  items = [];
  render();
  $('status').textContent = 'Loading...';
  try {
    show(JSON.parse(await file.text()), location.href);
  } catch (err) {
    $('status').textContent = err.message;
  }
});

$('filter').addEventListener('input', render);
$('form').requestSubmit();
})();
