'use strict';

/**
 * WebSigner API — multipart POST /sign (+ /api/sign/batch) → zsign → OTA install URLs.
 *
 * Env:
 *   WEBSIGNER_PORT          listen port (default 3020)
 *   WEBSIGNER_PUBLIC_BASE   OTA origin for IPA/manifest URLs (install sheet host)
 *                           (default https://sign.delvek.net)
 *   WEBSIGNER_DATA_DIR      scratch + published signed IPAs (default /var/lib/websigner)
 *   WEBSIGNER_ZSIGN         zsign binary path (default zsign on PATH)
 *   WEBSIGNER_TTL_MINUTES   delete published artifacts after N minutes (default 15)
 *   WEBSIGNER_TTL_HOURS     legacy; used only if WEBSIGNER_TTL_MINUTES is unset
 *   WEBSIGNER_MAX_BYTES     per-file upload cap (default 4 GiB)
 */

const crypto = require('crypto');
const express = require('express');
const fs = require('fs');
const fsp = require('fs/promises');
const multer = require('multer');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');
const { pipeline } = require('stream/promises');
const { Readable } = require('stream');

const PORT = Number(process.env.WEBSIGNER_PORT || 3020);
const PUBLIC_BASE = String(
  process.env.WEBSIGNER_PUBLIC_BASE || 'https://sign.delvek.net'
).replace(/\/$/, '');
const DATA_DIR = process.env.WEBSIGNER_DATA_DIR || '/var/lib/websigner';
const PUB_DIR = path.join(DATA_DIR, 'public');
const ZSIGN = process.env.WEBSIGNER_ZSIGN || 'zsign';
// Prefer minutes (default 1) so signed IPAs do not pile up on disk.
const TTL_MS = (() => {
  if (process.env.WEBSIGNER_TTL_MINUTES != null && process.env.WEBSIGNER_TTL_MINUTES !== '') {
    return Math.max(1, Number(process.env.WEBSIGNER_TTL_MINUTES)) * 60 * 1000;
  }
  if (process.env.WEBSIGNER_TTL_HOURS != null && process.env.WEBSIGNER_TTL_HOURS !== '') {
    return Math.max(1, Number(process.env.WEBSIGNER_TTL_HOURS)) * 3600 * 1000;
  }
  // Default 15 minutes — long enough for large IPA OTA downloads.
  return 15 * 60 * 1000;
})();
const SWEEP_MS = Math.min(60 * 1000, Math.max(15 * 1000, Math.floor(TTL_MS / 4)));
// 4 GiB default — must fit on disk under DATA_DIR (not /tmp; VPS /tmp is often a small tmpfs).
const MAX_BYTES = Number(process.env.WEBSIGNER_MAX_BYTES || 4 * 1024 * 1024 * 1024);
const UPLOAD_DIR = path.join(DATA_DIR, 'incoming');

fs.mkdirSync(PUB_DIR, { recursive: true });
fs.mkdirSync(UPLOAD_DIR, { recursive: true });

const upload = multer({
  storage: multer.diskStorage({
    destination: (_req, _file, cb) => {
      const dir = fs.mkdtempSync(path.join(UPLOAD_DIR, 'websign-'));
      cb(null, dir);
    },
    filename: (_req, file, cb) => {
      const safe = String(file.originalname || 'upload').replace(/[^\w.\-]+/g, '_');
      cb(null, `${Date.now()}-${safe}`);
    },
  }),
  limits: { fileSize: MAX_BYTES, files: 12 },
});

const app = express();
app.disable('x-powered-by');
app.set('trust proxy', true);

function truthy(v) {
  if (v == null || v === false) return false;
  const s = String(v).trim().toLowerCase();
  return s === '1' || s === 'true' || s === 'yes' || s === 'on';
}

function newId() {
  return crypto.randomBytes(12).toString('hex');
}

function escapeXml(s) {
  return String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function buildManifest({ ipaUrl, bundleId, title, version }) {
  const bid = escapeXml(bundleId || 'app.signed');
  const t = escapeXml(title || 'Signed App');
  const ver = escapeXml(version || '1.0');
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key>
          <string>software-package</string>
          <key>url</key>
          <string>${escapeXml(ipaUrl)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key>
        <string>${bid}</string>
        <key>bundle-version</key>
        <string>${ver}</string>
        <key>kind</key>
        <string>software</string>
        <key>title</key>
        <string>${t}</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
`;
}

/** application-identifier is TEAMID.bundle.id — strip team prefix for CFBundleIdentifier. */
function bundleIdFromProvision(provisionPath) {
  const raw = fs.readFileSync(provisionPath);
  const text = raw.toString('latin1');
  const a = text.indexOf('<?xml');
  const b = text.indexOf('</plist>');
  if (a < 0 || b < 0) return null;
  const xml = text.slice(a, b + 8);
  const m = xml.match(
    /application-identifier<\/key>\s*<string>([^<]+)<\/string>/i
  );
  if (!m) return null;
  const full = m[1].trim();
  const dot = full.indexOf('.');
  if (dot <= 0) return full;
  const rest = full.slice(dot + 1);
  // Wildcard TEAM.* → caller must supply bundle_id
  if (rest === '*') return null;
  return rest;
}

/** Read CFBundle* from the main Payload/*.app/Info.plist inside a signed IPA. */
async function readSignedIpaInfo(ipaPath) {
  const script = `
import zipfile, plistlib, json, sys
z = zipfile.ZipFile(sys.argv[1])
cands = [n for n in z.namelist()
         if n.startswith("Payload/") and n.endswith(".app/Info.plist")
         and n.count("/") == 2]
if not cands:
    cands = [n for n in z.namelist()
             if n.endswith(".app/Info.plist") and "/Watch/" not in n]
if not cands:
    print("{}"); raise SystemExit(0)
pl = plistlib.loads(z.read(cands[0]))
print(json.dumps({
  "bundleId": pl.get("CFBundleIdentifier") or "",
  "title": pl.get("CFBundleDisplayName") or pl.get("CFBundleName") or "",
  "version": pl.get("CFBundleShortVersionString") or pl.get("CFBundleVersion") or "1.0",
  "build": pl.get("CFBundleVersion") or "",
}))
`;
  try {
    const { stdout } = await runCmd('python3', ['-c', script, ipaPath]);
    const info = JSON.parse(String(stdout || '{}').trim() || '{}');
    return {
      bundleId: String(info.bundleId || '').trim(),
      title: String(info.title || '').trim(),
      version: String(info.version || '1.0').trim(),
      build: String(info.build || '').trim(),
    };
  } catch {
    return { bundleId: '', title: '', version: '1.0', build: '' };
  }
}

function runCmd(bin, args, envExtra) {
  return new Promise((resolve, reject) => {
    const child = spawn(bin, args, {
      stdio: ['ignore', 'pipe', 'pipe'],
      env: { ...process.env, ...(envExtra || {}) },
    });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (d) => {
      stdout += d.toString();
    });
    child.stderr.on('data', (d) => {
      stderr += d.toString();
    });
    child.on('error', reject);
    child.on('close', (code) => {
      if (code === 0) resolve({ stdout, stderr });
      else {
        const err = new Error(
          (stderr || stdout || `${bin} exited ${code}`).trim().slice(0, 2000) ||
            `${bin} failed (${code})`
        );
        err.code = code;
        err.stdout = stdout;
        err.stderr = stderr;
        reject(err);
      }
    });
  });
}

function runZsign(args) {
  return runCmd(ZSIGN, args);
}

function friendlyP12Error(err) {
  const msg = String(err && err.message ? err.message : err);
  if (/mac verify failure|Mac verify error|invalid password|password/i.test(msg)) {
    return new Error(
      'Wrong .p12 password (or empty password required). PKCS12 MAC verify failed.'
    );
  }
  return err instanceof Error ? err : new Error(msg);
}

/**
 * OpenSSL 3 / zsign often choke on Apple-exported .p12 (RC2 legacy + MAC).
 * Convert to PEM with the openssl CLI (-legacy / dual providers) first, then
 * hand the PEM to zsign as -k.
 */
async function p12ToPem(p12Path, password, destPem) {
  const passin = `pass:${password == null ? '' : String(password)}`;
  const attempts = [
    // OpenSSL 3.x shorthand
    ['pkcs12', '-in', p12Path, '-nodes', '-legacy', '-passin', passin, '-out', destPem],
    // Explicit providers (Debian OpenSSL 3.5)
    [
      'pkcs12',
      '-in',
      p12Path,
      '-nodes',
      '-provider',
      'legacy',
      '-provider',
      'default',
      '-passin',
      passin,
      '-out',
      destPem,
    ],
  ];
  let lastErr;
  for (const args of attempts) {
    try {
      await runCmd('openssl', args);
      const st = await fsp.stat(destPem);
      if (st.size > 0) return destPem;
    } catch (err) {
      lastErr = err;
    }
  }
  throw friendlyP12Error(lastErr || new Error('Failed to decode .p12'));
}

async function downloadToFile(url, dest) {
  const res = await fetch(url, { redirect: 'follow' });
  if (!res.ok) throw new Error(`Failed to download IPA URL (${res.status})`);
  if (!res.body) throw new Error('Empty IPA download body');
  await pipeline(Readable.fromWeb(res.body), fs.createWriteStream(dest));
}

function collectUploadDirs(files) {
  const dirs = new Set();
  for (const list of Object.values(files || {})) {
    for (const f of list || []) {
      if (f && f.destination) dirs.add(f.destination);
    }
  }
  return [...dirs];
}

async function rmQuiet(p) {
  try {
    await fsp.rm(p, { recursive: true, force: true });
  } catch {
    /* ignore */
  }
}

async function signOne({ ipaPath, provisionPath, p12Path, body, filename }) {
  const id = newId();
  const outIpa = path.join(PUB_DIR, `${id}.ipa`);
  const password =
    body.p12_password != null ? String(body.p12_password) : '';

  // Decode .p12 → PEM with openssl -legacy so zsign never hits PKCS12_parse.
  const pemPath = path.join(path.dirname(p12Path), `${id}.pem`);
  try {
    await p12ToPem(p12Path, password, pemPath);
  } catch (err) {
    throw friendlyP12Error(err);
  }

  const args = ['-f', '-k', pemPath, '-m', provisionPath, '-o', outIpa, '-z', '9'];

  // Bundle ID must match the provisioning profile or iOS refuses the install.
  // Prefer explicit UI value; else application-identifier from the .mobileprovision.
  let bundleForSign = body.bundle_id ? String(body.bundle_id).trim() : '';
  if (!bundleForSign) {
    bundleForSign = bundleIdFromProvision(provisionPath) || '';
  }
  if (truthy(body.duplicate_install) && body.bundle_id) {
    // keep explicit id
  } else if (truthy(body.duplicate_install) && !body.bundle_id) {
    // unique id under the same team — only valid for wildcard provisions
    bundleForSign = bundleForSign
      ? `${bundleForSign}.${id.slice(0, 6)}`
      : `signed.${id.slice(0, 8)}.app`;
  }
  if (bundleForSign) args.push('-b', bundleForSign);

  if (body.app_name) args.push('-n', String(body.app_name));
  if (body.app_version) args.push('-r', String(body.app_version));
  if (body.min_os_version) args.push('-M', String(body.min_os_version));
  if (truthy(body.remove_watch)) args.push('-W');
  if (truthy(body.remove_ui_supported_devices)) args.push('-U');
  if (truthy(body.remove_all_extensions)) args.push('-E');
  if (truthy(body.remove_embedded_provision)) args.push('-R');
  if (truthy(body.enable_file_browser) || truthy(body.enable_itunes_file_sharing)) {
    args.push('-S');
  }
  if (body.iconPath) args.push('-I', body.iconPath);
  if (body.tweakPath) args.push('-l', body.tweakPath);

  args.push(ipaPath);
  try {
    await runZsign(args);
  } catch (err) {
    throw friendlyP12Error(err);
  }

  // OTA plist metadata MUST match the signed IPA (not a fake signed.xxx.app id).
  const signedInfo = await readSignedIpaInfo(outIpa);
  const title = String(
    body.app_name || signedInfo.title || filename || 'Signed App'
  ).replace(/\.ipa$/i, '');
  const version = String(
    body.app_version || signedInfo.version || '1.0'
  );
  const bundleId = String(
    signedInfo.bundleId || bundleForSign || `signed.${id.slice(0, 8)}.app`
  );
  const ipaUrl = `${PUBLIC_BASE}/signed/${id}.ipa`;
  const manifestUrl = `${PUBLIC_BASE}/signed/${id}.plist`;
  const manifest = buildManifest({ ipaUrl, bundleId, title, version });
  await fsp.writeFile(path.join(PUB_DIR, `${id}.plist`), manifest, 'utf8');
  await fsp.writeFile(
    path.join(PUB_DIR, `${id}.json`),
    JSON.stringify(
      {
        id,
        createdAt: Date.now(),
        filename: filename || null,
        title,
        bundleId,
        version,
        ipaUrl,
        manifestUrl,
      },
      null,
      2
    )
  );

  const itms = `itms-services://?action=download-manifest&url=${encodeURIComponent(manifestUrl)}`;
  // HTTPS landing page — Safari auto-redirect from http://IP must not jump
  // straight to itms-services (that yields "Open in iTunes?"). The Install
  // button / this page then triggers itms from a secure context.
  const installPage = `<!DOCTYPE html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Install ${escapeXml(title)}</title>
<style>
  body{font-family:-apple-system,system-ui,sans-serif;background:#0b0b0f;color:#f5f5f5;
       display:flex;min-height:100vh;align-items:center;justify-content:center;margin:0}
  a{display:inline-block;background:#f7a71b;color:#111;font-weight:700;text-decoration:none;
    padding:1rem 1.5rem;border-radius:12px}
  p{opacity:.7;text-align:center;max-width:18rem;line-height:1.4}
</style>
</head><body>
<main style="text-align:center">
  <p>Install <strong>${escapeXml(title)}</strong></p>
  <p><a id="go" href="${itms.replace(/&/g, '&amp;')}">Install</a></p>
</main>
<script>
  // Tap-equivalent on load only works well on HTTPS pages; keep the button as fallback.
  try { document.getElementById('go').click(); } catch (e) {}
</script>
</body></html>
`;
  await fsp.writeFile(path.join(PUB_DIR, `${id}.html`), installPage, 'utf8');
  const install_url = `${PUBLIC_BASE}/signed/${id}.html`;
  return {
    filename: filename || `${id}.ipa`,
    success: true,
    install_url,
    download_url: ipaUrl,
    manifest_url: manifestUrl,
    itms_url: itms,
    app_name: title,
  };
}

async function resolveIpaPath(req, workHint) {
  const ipaFile = req.files?.ipa?.[0];
  if (ipaFile) return { path: ipaFile.path, filename: ipaFile.originalname || 'app.ipa' };

  const url = req.body?.ipa_url && String(req.body.ipa_url).trim();
  if (!url) return null;

  const destDir = workHint || fs.mkdtempSync(path.join(os.tmpdir(), 'websign-url-'));
  const dest = path.join(destDir, 'remote.ipa');
  await downloadToFile(url, dest);
  let name = 'app.ipa';
  try {
    name = path.basename(new URL(url).pathname) || name;
  } catch {
    /* keep default */
  }
  return { path: dest, filename: name, tempDir: destDir };
}

function requireCertFiles(req) {
  const provision = req.files?.provision?.[0];
  const p12 = req.files?.p12?.[0];
  const missing = [];
  if (!provision) missing.push({ loc: ['body', 'provision'], msg: 'Field required', type: 'missing' });
  if (!p12) missing.push({ loc: ['body', 'p12'], msg: 'Field required', type: 'missing' });
  return { provision, p12, missing };
}

const fileFields = upload.fields([
  { name: 'ipa', maxCount: 32 },
  { name: 'provision', maxCount: 1 },
  { name: 'p12', maxCount: 1 },
  { name: 'icon', maxCount: 1 },
  { name: 'tweak', maxCount: 1 },
]);

app.get('/health', (_req, res) => {
  res.json({ ok: true, service: 'websigner-api', zsign: ZSIGN, publicBase: PUBLIC_BASE });
});

app.use('/signed', express.static(PUB_DIR, {
  fallthrough: false,
  setHeaders(res, filePath) {
    if (filePath.endsWith('.ipa')) {
      res.setHeader('Content-Type', 'application/octet-stream');
      res.setHeader('Content-Disposition', 'attachment');
    } else if (filePath.endsWith('.plist')) {
      res.setHeader('Content-Type', 'application/xml');
    }
  },
}));

app.post('/sign', fileFields, async (req, res) => {
  const dirs = collectUploadDirs(req.files);
  let urlTemp = null;
  try {
    const { provision, p12, missing } = requireCertFiles(req);
    const ipa = await resolveIpaPath(req);
    if (!ipa) {
      missing.push({ loc: ['body', 'ipa'], msg: 'Field required', type: 'missing' });
    }
    if (missing.length) {
      return res.status(422).json({ detail: missing });
    }
    if (ipa.tempDir) {
      urlTemp = ipa.tempDir;
      dirs.push(urlTemp);
    }

    const result = await signOne({
      ipaPath: ipa.path,
      provisionPath: provision.path,
      p12Path: p12.path,
      body: {
        ...req.body,
        iconPath: req.files?.icon?.[0]?.path,
        tweakPath: req.files?.tweak?.[0]?.path,
      },
      filename: ipa.filename,
    });
    return res.json(result);
  } catch (err) {
    console.error('[sign]', err);
    return res.status(500).json({
      detail: String(err && err.message ? err.message : err),
      error: String(err && err.message ? err.message : err),
    });
  } finally {
    await Promise.all(dirs.map((d) => rmQuiet(d)));
  }
});

app.post('/api/sign/batch', fileFields, async (req, res) => {
  const dirs = collectUploadDirs(req.files);
  try {
    const { provision, p12, missing } = requireCertFiles(req);
    const ipas = req.files?.ipa || [];
    if (!ipas.length) {
      missing.push({ loc: ['body', 'ipa'], msg: 'Field required', type: 'missing' });
    }
    if (missing.length) {
      return res.status(422).json({ detail: missing });
    }

    const results = [];
    for (const ipa of ipas) {
      try {
        const one = await signOne({
          ipaPath: ipa.path,
          provisionPath: provision.path,
          p12Path: p12.path,
          body: {
            ...req.body,
            iconPath: req.files?.icon?.[0]?.path,
            tweakPath: req.files?.tweak?.[0]?.path,
          },
          filename: ipa.originalname || 'app.ipa',
        });
        results.push(one);
      } catch (err) {
        results.push({
          filename: ipa.originalname || 'app.ipa',
          success: false,
          error: String(err && err.message ? err.message : err),
        });
      }
    }
    return res.json({ results });
  } catch (err) {
    console.error('[batch]', err);
    return res.status(500).json({
      detail: String(err && err.message ? err.message : err),
      error: String(err && err.message ? err.message : err),
    });
  } finally {
    await Promise.all(dirs.map((d) => rmQuiet(d)));
  }
});

async function sweepExpired() {
  let entries = [];
  try {
    entries = await fsp.readdir(PUB_DIR);
  } catch {
    return;
  }
  const now = Date.now();
  const expiredIds = new Set();
  for (const name of entries) {
    if (!name.endsWith('.json')) continue;
    const metaPath = path.join(PUB_DIR, name);
    try {
      const meta = JSON.parse(await fsp.readFile(metaPath, 'utf8'));
      if (!meta.createdAt || now - meta.createdAt < TTL_MS) continue;
      const id = meta.id || name.replace(/\.json$/, '');
      expiredIds.add(id);
      await rmQuiet(path.join(PUB_DIR, `${id}.ipa`));
      await rmQuiet(path.join(PUB_DIR, `${id}.plist`));
      await rmQuiet(path.join(PUB_DIR, `${id}.html`));
      await rmQuiet(metaPath);
    } catch {
      /* ignore bad meta */
    }
  }
  // Drop orphan artifacts with no fresh meta (e.g. leftover .html from older builds).
  for (const name of entries) {
    const m = name.match(/^([a-f0-9]+)\.(ipa|plist|html|json)$/i);
    if (!m) continue;
    const id = m[1];
    if (expiredIds.has(id)) continue;
    const full = path.join(PUB_DIR, name);
    try {
      const st = await fsp.stat(full);
      if (now - st.mtimeMs < TTL_MS) continue;
      const metaPath = path.join(PUB_DIR, `${id}.json`);
      try {
        await fsp.access(metaPath);
        continue; // still has meta; leave for the json pass next sweep
      } catch {
        await rmQuiet(full);
      }
    } catch {
      /* ignore */
    }
  }
}

setInterval(() => {
  sweepExpired().catch(() => {});
}, SWEEP_MS);
sweepExpired().catch(() => {});

app.listen(PORT, '127.0.0.1', () => {
  console.log(
    `websigner-api listening on 127.0.0.1:${PORT} publicBase=${PUBLIC_BASE} data=${DATA_DIR} ttlMs=${TTL_MS} sweepMs=${SWEEP_MS}`
  );
});
