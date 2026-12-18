'use strict';

/** Admin panel styles — kept in JS like public/www/css.js. */
function css(strings, ...values) {
  let out = '';
  for (let i = 0; i < strings.length; i += 1) {
    out += strings[i];
    if (i < values.length) out += values[i] == null ? '' : String(values[i]);
  }
  return out;
}

const styles = css`
  :root {
    --bg: #0a0a0b;
    --panel: #141416;
    --line: rgba(255,255,255,0.08);
    --text: #f4f4f5;
    --muted: #9a9aa2;
    --accent: #ff7a28;
    --ok: #3dd68c;
    --warn: #f5a524;
    --bad: #ff5c5c;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    min-height: 100vh;
    font: 14px/1.45 "IBM Plex Sans", ui-sans-serif, system-ui, -apple-system, sans-serif;
    color: var(--text);
    background:
      radial-gradient(900px 420px at 12% -10%, rgba(255,122,40,0.18), transparent 55%),
      radial-gradient(700px 380px at 100% 0%, rgba(255,122,40,0.08), transparent 50%),
      var(--bg);
  }
  header {
    display: flex; align-items: center; justify-content: space-between; gap: 12px;
    padding: 18px 22px; border-bottom: 1px solid var(--line);
    backdrop-filter: blur(10px);
    position: sticky; top: 0; z-index: 5;
    background: rgba(10,10,11,0.82);
  }
  header h1 { margin: 0; font-size: 18px; letter-spacing: 0.04em; }
  header h1 span { color: var(--accent); }
  main { max-width: 1180px; margin: 0 auto; padding: 22px; }
  .card {
    background: var(--panel);
    border: 1px solid var(--line);
    border-radius: 16px;
    padding: 16px;
  }
  .grid { display: grid; gap: 12px; grid-template-columns: repeat(4, 1fr); }
  @media (max-width: 900px) { .grid { grid-template-columns: repeat(2, 1fr); } }
  .stat .label { color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: 0.06em; }
  .stat .value { font-size: 28px; font-weight: 700; margin-top: 4px; font-variant-numeric: tabular-nums; }
  .row { display: flex; gap: 10px; flex-wrap: wrap; align-items: end; }
  label { display: grid; gap: 4px; color: var(--muted); font-size: 12px; }
  input, select, button, textarea {
    font: inherit; color: var(--text);
    background: #0e0e10;
    border: 1px solid var(--line);
    border-radius: 10px;
    padding: 10px 12px;
  }
  input, select, textarea { min-width: 140px; }
  button {
    background: var(--accent); color: #111; border: none; font-weight: 700; cursor: pointer;
  }
  button.ghost { background: transparent; color: var(--text); border: 1px solid var(--line); font-weight: 600; }
  button:disabled { opacity: 0.5; cursor: wait; }
  table { width: 100%; border-collapse: collapse; }
  th, td { text-align: left; padding: 10px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
  th { color: var(--muted); font-size: 11px; text-transform: uppercase; letter-spacing: 0.06em; font-weight: 600; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
  .pill {
    display: inline-flex; align-items: center; gap: 4px;
    padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 700;
    background: rgba(255,122,40,0.15); color: var(--accent);
  }
  .pill.ok { background: rgba(61,214,140,0.15); color: var(--ok); }
  .pill.muted { background: rgba(255,255,255,0.06); color: var(--muted); }
  .muted { color: var(--muted); }
  .login {
    max-width: 420px; margin: 12vh auto; display: grid; gap: 14px;
  }
  .actions { display: flex; gap: 6px; flex-wrap: wrap; }
  .err { color: var(--bad); min-height: 1.2em; }
  .toolbar { display: flex; justify-content: space-between; gap: 12px; flex-wrap: wrap; margin: 18px 0 10px; }
  details.user {
    border: 1px solid var(--line); border-radius: 14px; background: var(--panel); margin-bottom: 10px; padding: 0 12px;
  }
  details.user > summary {
    cursor: pointer; list-style: none; padding: 14px 4px; display: grid;
    grid-template-columns: 1.4fr 0.7fr 0.7fr 1fr; gap: 8px; align-items: center;
  }
  details.user > summary::-webkit-details-marker { display: none; }
  .detail { padding: 0 4px 14px; display: grid; gap: 12px; }
  a { color: var(--accent); }
  @media (max-width: 800px) {
    details.user > summary { grid-template-columns: 1fr; }
  }
  @media (prefers-reduced-motion: reduce) {
    * { animation: none !important; transition: none !important; }
  }
`;

module.exports = { css, styles };
