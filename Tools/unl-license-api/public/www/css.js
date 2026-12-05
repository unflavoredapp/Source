'use strict';

/** Minimal tagged-template helper — keeps landing styles in JS, not a .css/.html file. */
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
    --ink: #f4f1ec;
    --muted: #9a958c;
    --accent: #ff7a28;
    --line: rgba(255, 255, 255, 0.08);
  }
  * { box-sizing: border-box; }
  html, body { height: 100%; }
  body {
    margin: 0;
    color: var(--ink);
    font-family: "IBM Plex Sans", ui-sans-serif, system-ui, sans-serif;
    background:
      radial-gradient(1100px 520px at 12% -8%, rgba(255, 122, 40, 0.22), transparent 55%),
      radial-gradient(900px 480px at 100% 8%, rgba(255, 122, 40, 0.08), transparent 50%),
      linear-gradient(180deg, #121214 0%, var(--bg) 48%, #070708 100%);
    min-height: 100vh;
    display: grid;
    place-items: center;
    padding: 28px 20px 40px;
  }
  main {
    width: min(720px, 100%);
    text-align: center;
    animation: rise 700ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
  }
  .mark {
    width: 72px;
    height: 72px;
    margin: 0 auto 22px;
    border-radius: 18px;
    background:
      linear-gradient(145deg, rgba(255,122,40,0.95), rgba(255,90,20,0.55) 55%, rgba(20,20,22,0.9));
    box-shadow: 0 18px 50px rgba(255, 122, 40, 0.22);
    display: grid;
    place-items: center;
    animation: pulse 3.2s ease-in-out infinite;
  }
  .mark svg { width: 38px; height: 38px; }
  h1 {
    margin: 0;
    font-family: "Bebas Neue", Impact, sans-serif;
    font-size: clamp(3.4rem, 14vw, 6.4rem);
    letter-spacing: 0.04em;
    line-height: 0.92;
    font-weight: 400;
  }
  h1 span { color: var(--accent); }
  .credit {
    margin: 18px 0 0;
    font-size: 1.05rem;
    color: var(--muted);
    letter-spacing: 0.02em;
  }
  .credit strong {
    color: var(--ink);
    font-weight: 600;
  }
  .line {
    width: min(220px, 40%);
    height: 1px;
    margin: 28px auto;
    background: linear-gradient(90deg, transparent, var(--accent), transparent);
    opacity: 0.7;
  }
  p.tag {
    margin: 0 auto;
    color: var(--muted);
    font-size: 0.98rem;
    line-height: 1.5;
    max-width: 28rem;
  }
  .cta {
    margin-top: 28px;
    display: inline-flex;
    gap: 10px;
    flex-wrap: wrap;
    justify-content: center;
  }
  a.btn {
    appearance: none;
    text-decoration: none;
    color: #111;
    background: var(--accent);
    font-weight: 600;
    font-size: 0.92rem;
    padding: 12px 18px;
    border-radius: 999px;
    transition: transform 160ms ease, filter 160ms ease;
  }
  a.btn:hover { transform: translateY(-1px); filter: brightness(1.05); }
  a.ghost {
    color: var(--ink);
    background: transparent;
    border: 1px solid var(--line);
  }
  footer {
    margin-top: 48px;
    color: var(--muted);
    font-size: 0.78rem;
    letter-spacing: 0.04em;
    text-transform: uppercase;
  }
  @keyframes rise {
    from { opacity: 0; transform: translateY(14px); }
    to { opacity: 1; transform: none; }
  }
  @keyframes pulse {
    0%, 100% { transform: scale(1); }
    50% { transform: scale(1.03); }
  }
  @media (prefers-reduced-motion: reduce) {
    * { animation: none !important; transition: none !important; }
  }
`;

module.exports = { css, styles };
