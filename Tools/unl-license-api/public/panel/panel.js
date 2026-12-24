'use strict';

/**
 * FairDump admin panel — Node render (same pattern as public/www/decrypt.js).
 * Styles: ./css.js · vault: ./pageCrypto.js (AES-GCM when pageKey set).
 */

const { styles } = require('./css');
const pageCrypto = require('./pageCrypto');

/** Browser script for the unlocked app (string concat only). */
const CLIENT = `
(function () {
  const API = location.origin;
  const TOKEN_KEY = 'unl_admin_token';
  let users = [];

  const $ = (id) => document.getElementById(id);
  const token = () => sessionStorage.getItem(TOKEN_KEY) || '';

  async function api(method, path, body) {
    const res = await fetch(API + path, {
      method: method,
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ' + token()
      },
      body: body ? JSON.stringify(body) : undefined
    });
    const text = await res.text();
    let data;
    try { data = JSON.parse(text); } catch (_) { data = { raw: text }; }
    if (!res.ok) throw new Error(data.error || data.message || ('HTTP ' + res.status));
    return data;
  }

  function showApp(loggedIn) {
    const login = $('loginView');
    if (login) login.hidden = loggedIn;
    $('appView').hidden = !loggedIn;
    $('headerActions').hidden = !loggedIn;
  }

  function fmtRemaining(sec) {
    if (sec == null) return '—';
    if (sec < 60) return sec + 's';
    if (sec < 3600) return Math.floor(sec / 60) + 'm';
    if (sec < 86400) return Math.floor(sec / 3600) + 'h';
    return Math.floor(sec / 86400) + 'd';
  }

  function renderStats(payload) {
    const cards = [
      ['Unique installs', payload.uniqueInstalls != null ? payload.uniqueInstalls : 0],
      ['Licensed codes', payload.licensedCodes != null ? payload.licensedCodes : 0],
      ['Apple ID binds', payload.appleIdBindings != null ? payload.appleIdBindings : 0],
      ['Listed', payload.count != null ? payload.count : 0]
    ];
    $('stats').innerHTML = cards.map(function (pair) {
      return '<div class="card stat"><div class="label">' + pair[0]
        + '</div><div class="value">' + pair[1] + '</div></div>';
    }).join('');
  }

  function setBagProxyPill(ok, label) {
    const el = $('bagProxyPill');
    if (!el) return;
    el.className = ok ? 'pill ok' : 'pill muted';
    el.textContent = label;
  }

  async function refreshBagProxy() {
    const meta = $('bagProxyMeta');
    const grid = $('bagProxyStats');
    if (!grid) return;
    try {
      const res = await fetch(API + '/v1/store/bag/health', { headers: { Accept: 'application/json' } });
      const st = await res.json();
      if (!res.ok || !st.ok) throw new Error(st.error || ('HTTP ' + res.status));
      const m = st.metrics || {};
      const cards = [
        ['Requests', m.requests != null ? m.requests : 0],
        ['2xx', m.success2xx != null ? m.success2xx : 0],
        ['Upstream 4xx', m.upstream4xx != null ? m.upstream4xx : 0],
        ['Rejected', m.rejected != null ? m.rejected : 0]
      ];
      grid.innerHTML = cards.map(function (pair) {
        return '<div class="card stat"><div class="label">' + pair[0]
          + '</div><div class="value">' + pair[1] + '</div></div>';
      }).join('');
      setBagProxyPill(true, 'v' + (st.version != null ? st.version : '?'));
      const started = m.startedAt ? new Date(m.startedAt).toLocaleString() : '—';
      const errN = m.errors != null ? m.errors : 0;
      const up5 = m.upstream5xx != null ? m.upstream5xx : 0;
      if (meta) {
        meta.textContent = 'Since ' + started + ' · errors ' + errN + ' · upstream 5xx ' + up5
          + ' · cap ' + (st.maxRequestsPerMin || 40) + '/min · inflight '
          + (st.maxInflightPerCode || 4);
      }
    } catch (e) {
      setBagProxyPill(false, 'down');
      if (meta) meta.textContent = e.message || String(e);
      grid.innerHTML = '';
    }
  }

  function premiumBadge(item) {
    if (item.premiumLifetime) return '<span class="pill ok">lifetime</span>';
    if (item.premium) {
      return '<span class="pill ok">premium · ' + fmtRemaining(item.remainingSeconds) + '</span>';
    }
    return '<span class="pill muted">standard</span>';
  }

  function filtered() {
    const q = ($('search').value || '').trim().toLowerCase();
    if (!q) return users;
    return users.filter(function (u) {
      const hay = [
        u.code,
        u.role,
        u.note,
        (u.appleIds || []).map(function (a) { return a.email || a; }),
        u.install && u.install.deviceModel,
        u.install && u.install.version,
        u.install && u.install.lastAppleID
      ].flat().filter(Boolean).join(' ').toLowerCase();
      return hay.indexOf(q) !== -1;
    });
  }

  function roleOptions(selected) {
    return ['standard', 'vip', 'licensed', 'operator'].map(function (r) {
      return '<option value="' + r + '"' + (selected === r ? ' selected' : '') + '>' + r + '</option>';
    }).join('');
  }

  function renderList() {
    const items = filtered();
    if (!items.length) {
      $('list').innerHTML = '<p class="muted">No installs match.</p>';
      return;
    }
    $('list').innerHTML = items.map(function (u) {
      const emails = (u.appleIds || []).map(function (a) { return a.email || a; }).join(', ') || '—';
      const device = (u.install && u.install.deviceModel) || '—';
      const seen = (u.install && u.install.lastSeenAt)
        ? new Date(u.install.lastSeenAt).toLocaleString()
        : '—';
      const heartbeats = (u.install && u.install.heartbeatCount != null) ? u.install.heartbeatCount : 0;
      const status = (u.install && u.install.status) || '—';
      return ''
        + '<details class="user">'
        + '<summary>'
        + '<div><code>' + u.code + '</code>'
        + '<div class="muted" style="font-size:12px;margin-top:2px">' + emails + '</div></div>'
        + '<div><span class="pill">' + (u.role || 'standard') + '</span></div>'
        + '<div>' + premiumBadge(u) + '</div>'
        + '<div class="muted" style="font-size:12px">' + device + '<br/>' + seen + '</div>'
        + '</summary>'
        + '<div class="detail">'
        + '<div class="muted">Status: ' + status + ' · heartbeats: ' + heartbeats
        + ' · expires: ' + (u.premiumExpiresAt || '—') + '</div>'
        + '<div class="row">'
        + '<label>Role<select data-role="' + u.code + '">' + roleOptions(u.role) + '</select></label>'
        + '<button type="button" data-set-role="' + u.code + '">Save role</button>'
        + '</div>'
        + '<div class="row">'
        + '<label>Amount<input data-amount="' + u.code + '" type="number" min="1" value="3" style="width:88px" /></label>'
        + '<label>Unit<select data-unit="' + u.code + '">'
        + '<option value="minutes">minutes</option>'
        + '<option value="hours">hours</option>'
        + '<option value="days" selected>days</option>'
        + '<option value="weeks">weeks</option>'
        + '<option value="months">months</option>'
        + '<option value="years">years</option>'
        + '<option value="lifetime">lifetime</option>'
        + '</select></label>'
        + '<button type="button" data-grant="' + u.code + '">Grant premium</button>'
        + '<button class="ghost" type="button" data-revoke="' + u.code + '">Revoke premium</button>'
        + '<button class="ghost" type="button" data-delete="' + u.code + '" style="color:#f87171">Delete account</button>'
        + '</div>'
        + '<div class="muted" style="font-size:12px; margin-top:4px">' + workerLine(u) + '</div>'
        + '<div class="muted" style="font-size:12px; margin-top:4px">Device actions (phone pulls these on heartbeat / SSE)</div>'
        + '<div class="actions">'
        + '<button class="ghost" type="button" data-action-ping="' + u.code + '">Ping phone</button>'
        + '<button class="ghost" type="button" data-action-wake="' + u.code + '">Wake worker</button>'
        + '<button class="ghost" type="button" data-action-cancel="' + u.code + '">Cancel job</button>'
        + '<button class="ghost" type="button" data-action-force="' + u.code + '">Force update</button>'
        + '<button class="ghost" type="button" data-action-popup="' + u.code + '">Push popup</button>'
        + '<button class="ghost" type="button" data-action-retry="' + u.code + '">Retry last job</button>'
        + '</div>'
        + '</div>'
        + '</details>';
    }).join('');
  }

  function setTgPill(status, authorized) {
    const el = $('tgStatusPill');
    el.className = 'pill muted';
    if (authorized) {
      el.className = 'pill ok';
      el.textContent = 'connected';
    } else if (status === 'code_sent' || status === 'need_2fa') {
      el.className = 'pill';
      el.textContent = status === 'need_2fa' ? 'need 2FA' : 'code sent';
    } else if (status === 'configured') {
      el.textContent = 'configured';
    } else {
      el.textContent = status || 'disconnected';
    }
  }

  async function refreshTelegram() {
    $('tgErr').textContent = '';
    try {
      const st = await api('GET', '/admin/telegram/status');
      setTgPill(st.status, st.authorized === true);
      $('tgCodeRow').hidden = !(st.pendingCode || st.status === 'code_sent' || st.status === 'need_2fa');
      if (st.apiId && !$('tgApiId').value) $('tgApiId').value = String(st.apiId);
      if (st.apiHashSet) $('tgApiHash').placeholder = '(saved on VPS — leave blank to reuse)';
      if (st.channel && !$('tgChannel').value) $('tgChannel').value = st.channel;
      const bits = [];
      if (st.phoneMasked) bits.push('phone ' + st.phoneMasked);
      if (st.username) bits.push('@' + st.username);
      if (st.premium != null) bits.push(st.premium ? 'Premium' : 'not Premium');
      if (st.apiIdSet) bits.push('api id set');
      if (st.apiHashSet) bits.push('api hash saved');
      if (st.channel) bits.push('channel ' + st.channel);
      $('tgMeta').textContent = bits.join(' · ') || 'Not connected yet.';
      return st;
    } catch (e) {
      setTgPill('error', false);
      $('tgErr').textContent = e.message || String(e);
      return null;
    }
  }

  async function refresh() {
    $('listErr').textContent = '';
    const data = await api('GET', '/admin/users');
    users = data.items || [];
    renderStats(data);
    renderList();
    await Promise.all([refreshTelegram(), refreshBagProxy()]);
  }

  async function grant(target, amount, unit) {
    const body = target.indexOf('@') !== -1 ? { email: target } : { code: target };
    if (unit === 'lifetime') body.lifetime = true;
    else {
      body.amount = Number(amount);
      body.unit = unit;
    }
    return api('PUT', '/admin/premium', body);
  }

  const loginBtn = $('loginBtn');
  if (loginBtn) {
    loginBtn.onclick = async function () {
      $('loginErr').textContent = '';
      const value = $('tokenInput').value.trim();
      if (!value) { $('loginErr').textContent = 'Token required'; return; }
      sessionStorage.setItem(TOKEN_KEY, value);
      try {
        await refresh();
        showApp(true);
      } catch (e) {
        sessionStorage.removeItem(TOKEN_KEY);
        $('loginErr').textContent = e.message || String(e);
      }
    };
  }

  $('logoutBtn').onclick = function () {
    sessionStorage.removeItem(TOKEN_KEY);
    showApp(false);
    if ($('lockToken')) {
      location.reload();
    }
  };
  $('refreshBtn').onclick = function () {
    refresh().catch(function (e) { $('listErr').textContent = e.message; });
  };
  $('search').oninput = function () { renderList(); };

  $('tgRefreshBtn').onclick = function () { refreshTelegram(); };
  $('tgConnectBtn').onclick = async function () {
    $('tgErr').textContent = '';
    try {
      const apiIdRaw = ($('tgApiId').value || '').trim();
      const body = {
        phone: ($('tgPhone').value || '').trim(),
        channel: ($('tgChannel').value || '').trim()
      };
      if (apiIdRaw) body.apiId = Number(apiIdRaw);
      const apiHash = ($('tgApiHash').value || '').trim();
      if (apiHash) body.apiHash = apiHash;
      const res = await api('POST', '/admin/telegram/connect', body);
      $('tgCodeRow').hidden = res.status !== 'code_sent' && res.status !== 'need_2fa';
      await refreshTelegram();
      if (res.status === 'code_sent') {
        $('tgMeta').textContent = res.message
          || ('Code sent for ' + (res.phone || res.phoneMasked || 'your number') + '. Open Telegram app — not SMS.');
        if (res.phone) $('tgPhone').value = res.phone;
      }
    } catch (e) {
      $('tgErr').textContent = e.message || String(e);
    }
  };
  $('tgCodeBtn').onclick = async function () {
    $('tgErr').textContent = '';
    try {
      const body = {
        code: ($('tgCode').value || '').trim(),
        password: ($('tgPassword').value || '').trim()
      };
      const res = await api('POST', '/admin/telegram/code', body);
      if (res.status === 'need_2fa') {
        $('tgCodeRow').hidden = false;
        $('tgMeta').textContent = 'Account has 2FA — enter cloud password.';
        return;
      }
      $('tgCode').value = '';
      $('tgPassword').value = '';
      await refreshTelegram();
    } catch (e) {
      $('tgErr').textContent = e.message || String(e);
    }
  };
  $('tgDisconnectBtn').onclick = async function () {
    $('tgErr').textContent = '';
    try {
      await api('POST', '/admin/telegram/disconnect', {});
      await refreshTelegram();
    } catch (e) {
      $('tgErr').textContent = e.message || String(e);
    }
  };

  $('quickGrantBtn').onclick = async function () {
    $('quickErr').textContent = '';
    try {
      await grant($('quickTarget').value.trim(), $('quickAmount').value, $('quickUnit').value);
      await refresh();
    } catch (e) {
      $('quickErr').textContent = e.message || String(e);
    }
  };

  function workerLine(u) {
    const w = u && u.install && u.install.worker;
    if (!w || !w.lastBeatAt) return 'Phone worker: never checked in';
    const bits = [];
    bits.push(w.online ? 'online' : 'offline');
    if (w.armed) bits.push('armed');
    if (w.busy) bits.push('busy');
    if (w.link) bits.push(w.link);
    if (w.appState) bits.push(w.appState);
    if (w.battery != null && w.battery >= 0) bits.push(w.battery + '%');
    if (w.lowPower) bits.push('low power');
    if (w.freeDiskMB != null) bits.push(w.freeDiskMB + ' MB free');
    if (w.jobId) bits.push('job ' + w.jobId);
    if (w.version) bits.push('v' + w.version + (w.build ? ' (' + w.build + ')' : ''));
    bits.push('beat ' + w.lastBeatAt);
    return 'Phone worker: ' + bits.join(' · ');
  }

  $('list').onclick = async function (ev) {
    const t = ev.target;
    if (!(t instanceof HTMLElement)) return;
    try {
      if (t.dataset.setRole) {
        const code = t.dataset.setRole;
        const role = document.querySelector('select[data-role="' + code + '"]').value;
        await api('PUT', '/admin/licenses/' + encodeURIComponent(code), { role: role });
        await refresh();
      }
      if (t.dataset.grant) {
        const code = t.dataset.grant;
        const amount = document.querySelector('input[data-amount="' + code + '"]').value;
        const unit = document.querySelector('select[data-unit="' + code + '"]').value;
        await grant(code, amount, unit);
        await refresh();
      }
      if (t.dataset.revoke) {
        await api('PUT', '/admin/licenses/' + encodeURIComponent(t.dataset.revoke) + '/premium', { premium: false });
        await refresh();
      }
      if (t.dataset.delete) {
        const code = t.dataset.delete;
        if (!confirm('Permanently delete ' + code + '? Install, role, Apple IDs, certs, and jobs will be removed.')) {
          return;
        }
        await api('DELETE', '/admin/users/' + encodeURIComponent(code));
        await refresh();
      }
      if (t.dataset.actionPing) {
        await api('POST', '/admin/actions', {
          code: t.dataset.actionPing,
          type: 'ping',
          title: 'FairDump ping',
          body: 'Admin asked this phone to check in.'
        });
        alert('Ping queued for ' + t.dataset.actionPing);
      }
      if (t.dataset.actionWake) {
        await api('POST', '/admin/actions', {
          code: t.dataset.actionWake,
          type: 'wake',
          title: 'Worker wake',
          body: 'Admin asked this phone to pick up waiting jobs.'
        });
        alert('Wake queued for ' + t.dataset.actionWake);
      }
      if (t.dataset.actionCancel) {
        await api('POST', '/admin/actions', {
          code: t.dataset.actionCancel,
          type: 'cancel_job'
        });
        alert('Cancel queued for ' + t.dataset.actionCancel);
      }
      if (t.dataset.actionForce) {
        await api('POST', '/admin/actions', {
          code: t.dataset.actionForce,
          type: 'force_update',
          title: 'Update available',
          body: 'Admin requested a check for the latest FairDump build.'
        });
        $('listErr').textContent = '';
        alert('Force update queued for ' + t.dataset.actionForce);
      }
      if (t.dataset.actionPopup) {
        const text = prompt('Popup body for ' + t.dataset.actionPopup + ':', 'Please open Settings → Check for Updates.');
        if (!text) return;
        await api('POST', '/admin/actions', {
          code: t.dataset.actionPopup,
          type: 'popup',
          title: 'FairDump',
          body: text
        });
        alert('Popup queued for ' + t.dataset.actionPopup);
      }
      if (t.dataset.actionRetry) {
        await api('POST', '/admin/actions', {
          code: t.dataset.actionRetry,
          type: 'retry_job'
        });
        alert('Retry queued for last failed job on ' + t.dataset.actionRetry);
      }
    } catch (e) {
      $('listErr').textContent = e.message || String(e);
    }
  };

  if (token()) {
    refresh().then(function () { showApp(true); }).catch(function () {
      sessionStorage.removeItem(TOKEN_KEY);
      showApp(false);
    });
  }
})();
`;

function appViewHtml() {
  return `
    <section id="appView" hidden>
      <div class="grid" id="stats"></div>

      <div class="card" id="bagProxyCard" style="margin-top:16px">
        <div class="toolbar" style="margin:0 0 12px">
          <div>
            <div class="muted" style="font-size:12px; text-transform:uppercase; letter-spacing:0.06em">Store bag proxy</div>
            <h2 style="margin:4px 0 0; font-size:18px">VPS egress health</h2>
          </div>
          <div id="bagProxyPill" class="pill muted">…</div>
        </div>
        <div class="grid" id="bagProxyStats"></div>
        <div class="muted" id="bagProxyMeta" style="margin-top:10px; font-size:12px"></div>
      </div>

      <div class="card" id="tgCard" style="margin-top:16px">
        <div class="toolbar" style="margin:0 0 12px">
          <div>
            <div class="muted" style="font-size:12px; text-transform:uppercase; letter-spacing:0.06em">Telegram</div>
            <h2 style="margin:4px 0 0; font-size:18px">Channel / Premium connect</h2>
          </div>
          <div id="tgStatusPill" class="pill muted">checking…</div>
        </div>
        <p class="muted" style="margin-top:0">Connect the Premium account that uploads IPAs to your staging channel. API id/hash from <a href="https://my.telegram.org" target="_blank" rel="noopener">my.telegram.org</a>. Login codes arrive <strong style="color:var(--text); font-weight:600">inside the Telegram app</strong> — not as SMS.</p>
        <div class="row" style="align-items:end">
          <label>API id
            <input id="tgApiId" inputmode="numeric" placeholder="12345678" />
          </label>
          <label style="flex:1; min-width:220px">API hash
            <input id="tgApiHash" type="password" autocomplete="off" placeholder="app api_hash" />
          </label>
          <label>Phone (+country)
            <input id="tgPhone" placeholder="+1567…" />
          </label>
          <label style="flex:1; min-width:180px">Channel
            <input id="tgChannel" placeholder="-100… / invite / @name" />
          </label>
        </div>
        <div class="row" id="tgCodeRow" style="margin-top:10px" hidden>
          <label>Login code
            <input id="tgCode" inputmode="numeric" placeholder="12345" />
          </label>
          <label>2FA password (if asked)
            <input id="tgPassword" type="password" autocomplete="off" placeholder="optional" />
          </label>
          <button type="button" id="tgCodeBtn">Verify code</button>
        </div>
        <div class="actions" style="margin-top:12px">
          <button type="button" id="tgConnectBtn">Send login code</button>
          <button class="ghost" type="button" id="tgRefreshBtn">Refresh status</button>
          <button class="ghost" type="button" id="tgDisconnectBtn">Disconnect</button>
        </div>
        <div class="muted" id="tgMeta" style="margin-top:10px; font-size:12px"></div>
        <div class="err" id="tgErr"></div>
      </div>

      <div class="toolbar">
        <label style="flex:1; min-width:220px">Search
          <input id="search" placeholder="loreID, email, device…" />
        </label>
        <div class="card" style="padding:12px; flex:1.2">
          <div class="muted" style="margin-bottom:8px; font-size:12px; text-transform:uppercase; letter-spacing:0.06em">Quick grant</div>
          <div class="row">
            <label>Code or email
              <input id="quickTarget" placeholder="IL-… or email" />
            </label>
            <label>Amount
              <input id="quickAmount" type="number" min="1" value="3" style="width:88px" />
            </label>
            <label>Unit
              <select id="quickUnit">
                <option value="minutes">minutes</option>
                <option value="hours">hours</option>
                <option value="days" selected>days</option>
                <option value="weeks">weeks</option>
                <option value="months">months</option>
                <option value="years">years</option>
                <option value="lifetime">lifetime</option>
              </select>
            </label>
            <button type="button" id="quickGrantBtn">Grant premium</button>
          </div>
          <div class="err" id="quickErr"></div>
        </div>
      </div>

      <div id="list"></div>
      <div class="err" id="listErr"></div>
    </section>`;
}

function loginViewHtml() {
  return `
    <section class="card login" id="loginView">
      <div>
        <div class="label muted">Admin bearer token</div>
        <h2 style="margin:4px 0 0">Sign in to manage installs</h2>
      </div>
      <label>Admin token
        <input id="tokenInput" type="password" autocomplete="off" placeholder="Paste admin token" />
      </label>
      <button type="button" id="loginBtn">Open panel</button>
      <div class="err" id="loginErr"></div>
      <p class="muted">Token stays in this browser only (sessionStorage). Same token as <code>/opt/unl-license-api/.env</code>.</p>
    </section>`;
}

function documentShell({ mainInner, scriptInner, extraHead = '' }) {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta name="theme-color" content="#0a0a0b" />
  <meta name="robots" content="noindex,nofollow" />
  <title>FairDump Admin</title>
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:wght@400;600;700&display=swap" rel="stylesheet" />
  <style>
${styles}
  </style>
  ${extraHead}
</head>
<body>
  <header>
    <h1>ipa<span>Lore</span> Admin</h1>
    <div class="row" id="headerActions" hidden>
      <button class="ghost" type="button" id="refreshBtn">Refresh</button>
      <button class="ghost" type="button" id="logoutBtn">Log out</button>
    </div>
  </header>

  <main>
${mainInner}
  </main>

  <script>
${scriptInner}
  </script>
</body>
</html>`;
}

function plaintextPage() {
  return documentShell({
    mainInner: loginViewHtml() + appViewHtml(),
    scriptInner: CLIENT,
  });
}

/** Browser bootstrap that unlocks the AES vault with the admin token. */
function lockBootstrap() {
  return `
(function () {
  const TOKEN_KEY = 'unl_admin_token';
  const vaultEl = document.getElementById('panelVault');
  const errEl = document.getElementById('lockErr');
  const input = document.getElementById('lockToken');
  const btn = document.getElementById('lockBtn');

  function b64ToBytes(b64) {
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  async function deriveKey(password, salt, iter) {
    const enc = new TextEncoder();
    const base = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveKey']);
    return crypto.subtle.deriveKey(
      { name: 'PBKDF2', salt: salt, iterations: iter, hash: 'SHA-256' },
      base,
      { name: 'AES-GCM', length: 256 },
      false,
      ['decrypt']
    );
  }

  async function unlock(password) {
    const payload = JSON.parse(vaultEl.textContent);
    const key = await deriveKey(password, b64ToBytes(payload.salt), payload.iter || 120000);
    const iv = b64ToBytes(payload.iv);
    const data = b64ToBytes(payload.data);
    const tag = b64ToBytes(payload.tag);
    const packed = new Uint8Array(data.length + tag.length);
    packed.set(data, 0);
    packed.set(tag, data.length);
    const plainBuf = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: iv }, key, packed);
    const plain = new TextDecoder().decode(plainBuf);
    sessionStorage.setItem(TOKEN_KEY, password);
    document.open();
    document.write(plain);
    document.close();
  }

  async function tryStored() {
    const stored = sessionStorage.getItem(TOKEN_KEY) || '';
    if (!stored) return;
    try {
      await unlock(stored);
    } catch (_) {
      sessionStorage.removeItem(TOKEN_KEY);
    }
  }

  btn.onclick = async function () {
    errEl.textContent = '';
    const value = (input.value || '').trim();
    if (!value) { errEl.textContent = 'Token required'; return; }
    btn.disabled = true;
    try {
      await unlock(value);
    } catch (e) {
      errEl.textContent = 'Could not unlock — wrong token or damaged vault.';
      btn.disabled = false;
    }
  };
  input.addEventListener('keydown', function (ev) {
    if (ev.key === 'Enter') btn.click();
  });
  tryStored();
})();
`;
}

function lockedPage(vaultJson) {
  const safeJson = JSON.stringify(vaultJson).replace(/</g, '\\u003c');
  const main = `
    <section class="card login" id="lockView">
      <div>
        <div class="label muted">Encrypted admin panel</div>
        <h2 style="margin:4px 0 0">Unlock with admin token</h2>
      </div>
      <label>Admin token
        <input id="lockToken" type="password" autocomplete="off" placeholder="Paste admin token" />
      </label>
      <button type="button" id="lockBtn">Unlock panel</button>
      <div class="err" id="lockErr"></div>
      <p class="muted">Page body is AES-256-GCM encrypted. The same <code>UNL_ADMIN_TOKEN</code> unlocks the UI and authorizes API calls.</p>
    </section>
    <script type="application/json" id="panelVault">${safeJson}</script>
  `;
  return documentShell({
    mainInner: main,
    scriptInner: lockBootstrap(),
  });
}

/**
 * @param {{ pageKey?: string }} [opts]
 * pageKey — usually UNL_ADMIN_TOKEN. Empty → plaintext (local/dev).
 */
function render(opts = {}) {
  const pageKey = String(opts.pageKey != null ? opts.pageKey : '').trim();
  const plain = plaintextPage();
  if (!pageKey) return plain;
  const vault = pageCrypto.encryptUtf8(plain, pageKey);
  return lockedPage(vault);
}

module.exports = { render, styles, plaintextPage };
