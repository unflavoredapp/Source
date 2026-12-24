'use strict';

const { styles: landingStyles } = require('./css');
const { snailBrandHtml } = require('../../workerCliBanner');

const pageStyles = `
${landingStyles}
:root {
  /* Extra lift for iOS Safari’s floating URL bar (safe-area alone is often 0). */
  --safari-toolbar: 72px;
  --dock-pad-bottom: calc(14px + env(safe-area-inset-bottom, 0px) + var(--vv-bottom, var(--safari-toolbar)));
  --dock-clearance: calc(96px + var(--dock-pad-bottom));
}
html, body {
  height: auto;
  min-height: 100%;
}
html {
  scroll-padding-top: calc(12px + env(safe-area-inset-top, 0px));
  scroll-padding-bottom: var(--dock-clearance);
}
body {
  place-items: stretch;
  align-items: start;
  grid-template-columns: minmax(0, 1fr);
  width: 100%;
  max-width: 100%;
  overflow-x: hidden;
  padding: 0;
  padding-top: env(safe-area-inset-top, 0px);
  /* Clear the fixed Decrypt/Download dock + Safari bottom chrome. */
  padding-bottom: var(--dock-clearance);
  scroll-padding-bottom: var(--dock-clearance);
}
main.decrypt {
  width: min(720px, 100%);
  max-width: 100%;
  min-width: 0;
  margin: 0 auto;
  text-align: left;
  padding: 16px 16px 28px;
  box-sizing: border-box;
  /* Landing main rise animation leaves a transform and breaks fixed dock. */
  animation: none !important;
  transform: none !important;
}
.decrypt .top {
  position: sticky;
  top: 0;
  z-index: 40;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  margin: 0 calc(-1 * 16px) 16px;
  padding: 10px 16px;
  padding-top: calc(10px + env(safe-area-inset-top, 0px));
  background: rgba(0, 0, 0, 0.78);
  backdrop-filter: blur(14px);
  -webkit-backdrop-filter: blur(14px);
  border-bottom: 1px solid var(--line);
}
.decrypt .top .mark {
  width: 36px;
  height: 36px;
  margin: 0;
  border-radius: 10px;
  animation: none;
  overflow: hidden;
  background: transparent;
  box-shadow: none;
  display: grid;
  place-items: center;
  flex: 0 0 auto;
}
.decrypt .top .mark svg { width: 20px; height: 20px; }
.decrypt .top .mark img {
  width: 100%;
  height: 100%;
  object-fit: contain;
  display: block;
  background: transparent;
}
.decrypt .brand {
  font-family: "Bebas Neue", Impact, sans-serif;
  font-size: 1.4rem;
  letter-spacing: 0.05em;
  line-height: 1;
  text-align: center;
}
.decrypt .brand span { color: var(--accent); }
.decrypt #downloadBtn {
  display: none !important;
}
.decrypt .back {
  border: 0;
  background: transparent;
  color: var(--accent);
  font: inherit;
  font-weight: 600;
  font-size: 0.92rem;
  padding: 0;
  cursor: pointer;
  margin-bottom: 14px;
}
.decrypt .search-panel {
  border: 1px solid var(--line);
  border-radius: 18px;
  background: rgba(255,255,255,0.03);
  padding: 14px;
  margin-bottom: 14px;
}
/* Decrypt.team browse keeps the floating top bar; hero is the large brand under it. */
.decrypt .team-hero {
  display: none;
  justify-items: center;
  gap: 10px;
  padding: 6px 0 8px;
  text-align: center;
}
.decrypt.team-browse .team-hero { display: grid; }
.decrypt .team-hero img {
  width: min(220px, 56vw);
  height: auto;
  display: block;
}
.decrypt .team-hero p {
  margin: 0;
  color: var(--muted);
  font-size: 0.92rem;
  line-height: 1.45;
  max-width: 36ch;
}
.decrypt.team-browse .search-panel {
  border: 0;
  background: transparent;
  padding: 0;
  margin: 0 0 14px;
}
.decrypt.team-browse .search-panel label { display: none; }
.decrypt.team-browse .search-panel .hint { text-align: center; }
.decrypt.team-browse .search-panel .row {
  border: 1px solid var(--line);
  border-radius: 16px;
  background: #161618;
  padding: 8px;
  align-items: center;
}
.decrypt.team-browse .search-panel input {
  border: 0;
  background: transparent;
  box-shadow: none;
  padding: 10px 12px;
}
.decrypt.team-browse .search-panel .btn {
  flex: 0 0 auto;
  min-width: 96px;
}
.decrypt label {
  display: block;
  font-size: 0.7rem;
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
.decrypt input {
  flex: 1 1 200px;
  min-width: 0;
  border: 1px solid var(--line);
  background: rgba(0,0,0,0.35);
  color: var(--ink);
  border-radius: 14px;
  padding: 13px 14px;
  font: inherit;
  font-size: 0.96rem;
}
.decrypt input:focus {
  outline: 2px solid rgba(255,122,40,0.45);
  outline-offset: 1px;
}
.decrypt .btn {
  border: 0;
  cursor: pointer;
  text-decoration: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  background: var(--accent);
  color: #111;
  font: inherit;
  font-weight: 700;
  border-radius: 14px;
  padding: 13px 18px;
  white-space: nowrap;
  max-width: 100%;
  box-sizing: border-box;
}
.decrypt .btn[hidden],
.decrypt [hidden] {
  display: none !important;
}
.decrypt .btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}
.decrypt .hint {
  margin: 10px 0 0;
  color: var(--muted);
  font-size: 0.84rem;
  line-height: 1.4;
}
.decrypt .err {
  color: #ffb087;
  font-size: 0.9rem;
  margin-top: 10px;
}
.decrypt .apps {
  display: grid;
  gap: 10px;
}
.decrypt .app {
  display: grid;
  grid-template-columns: 64px 1fr auto;
  gap: 12px;
  align-items: center;
  padding: 12px;
  border-radius: 18px;
  border: 1px solid var(--line);
  background: rgba(0,0,0,0.28);
  cursor: pointer;
  text-align: left;
  color: inherit;
  font: inherit;
  width: 100%;
}
.decrypt .app:hover {
  border-color: rgba(255,122,40,0.55);
  background: rgba(255,122,40,0.08);
}
.decrypt .app img {
  width: 64px;
  height: 64px;
  border-radius: 14px;
  object-fit: cover;
  background: #222;
}
.decrypt .app .name {
  font-weight: 600;
  font-size: 1rem;
}
.decrypt .app .meta {
  color: var(--muted);
  font-size: 0.82rem;
  margin-top: 3px;
}
.decrypt .pill {
  font-size: 0.72rem;
  font-weight: 700;
  letter-spacing: 0.04em;
  text-transform: uppercase;
  padding: 7px 10px;
  border-radius: 999px;
  background: rgba(255,122,40,0.18);
  color: var(--accent);
}

/* ── Detail (matches iOS RepoAppDetailSheet info card) ─ */
.decrypt .detail-card {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 76px;
  gap: 12px;
  align-items: start;
  margin-bottom: 18px;
}
.decrypt .detail-main { min-width: 0; }
.decrypt .detail-hero {
  display: grid;
  grid-template-columns: 64px minmax(0, 1fr);
  gap: 14px;
  align-items: start;
  margin-bottom: 14px;
}
.decrypt .detail-hero img.icon {
  width: 64px;
  height: 64px;
  border-radius: 14px;
  object-fit: cover;
  background: #1a1a1c;
  box-shadow: 0 10px 24px rgba(0,0,0,0.35);
}
.decrypt .detail-title {
  margin: 0;
  font-size: 1.15rem;
  font-weight: 700;
  line-height: 1.2;
}
.decrypt .detail-seller {
  margin: 4px 0 0;
  color: var(--accent);
  font-size: 0.78rem;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-weight: 600;
}
.decrypt .detail-bundle {
  margin: 3px 0 0;
  color: var(--accent);
  font-size: 0.68rem;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  opacity: 0.85;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.decrypt .stats {
  display: grid;
  gap: 2px;
  width: 76px;
}
.decrypt .stat {
  text-align: center;
  padding: 8px 2px;
}
.decrypt .stat .v {
  color: var(--accent);
  font-weight: 700;
  font-size: 0.8rem;
  line-height: 1.1;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.decrypt .stat .k {
  margin-top: 3px;
  color: var(--muted);
  font-size: 0.58rem;
  font-weight: 600;
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.decrypt .edition {
  margin: 0 0 8px;
  color: var(--accent);
  font-size: 0.72rem;
  font-weight: 800;
  letter-spacing: 0.1em;
  text-transform: uppercase;
}
.decrypt .bullets {
  margin: 0;
  padding: 0;
  list-style: none;
  color: #f0ebe3;
  font-size: 0.86rem;
  line-height: 1.45;
}
.decrypt .bullets li {
  display: grid;
  grid-template-columns: 12px 1fr;
  gap: 6px;
  margin: 0 0 8px;
}
.decrypt .bullets li::before {
  content: "•";
  color: var(--accent);
  font-weight: 700;
}
.decrypt .section-label {
  margin: 0 0 10px;
  color: var(--muted);
  font-size: 0.72rem;
  font-weight: 700;
  letter-spacing: 0.1em;
  text-transform: uppercase;
}
.decrypt .shots {
  display: flex;
  gap: 10px;
  align-items: flex-start;
  overflow-x: auto;
  overflow-y: visible;
  max-width: 100%;
  min-width: 0;
  padding-bottom: 8px;
  margin-bottom: 22px;
  scroll-snap-type: x mandatory;
  -webkit-overflow-scrolling: touch;
}
.decrypt .shots img {
  flex: 0 0 auto;
  width: min(46vw, 200px);
  height: auto;
  max-height: min(70vh, 560px);
  /* Show the full App Store shot — never crop with cover/forced aspect. */
  object-fit: contain;
  object-position: top center;
  border-radius: 16px;
  background: #151518;
  border: 1px solid var(--line);
  scroll-snap-align: start;
}
.decrypt .versions {
  --ver-row: 58px;
  display: grid;
  gap: 8px;
  margin-bottom: 18px;
  /* Show ~5 version rows; scroll the rest so Download/Decrypt stay on-screen. */
  max-height: calc((var(--ver-row) * 5) + (8px * 4));
  overflow-x: hidden;
  overflow-y: auto;
  overscroll-behavior: contain;
  -webkit-overflow-scrolling: touch;
  padding-right: 2px;
  scrollbar-width: thin;
  scrollbar-color: rgba(255,122,40,0.45) transparent;
}
.decrypt .versions::-webkit-scrollbar {
  width: 6px;
}
.decrypt .versions::-webkit-scrollbar-thumb {
  background: rgba(255,122,40,0.45);
  border-radius: 999px;
}
.decrypt .ver {
  display: grid;
  grid-template-columns: 28px 1fr auto;
  gap: 10px;
  align-items: center;
  min-height: var(--ver-row);
  box-sizing: border-box;
  padding: 10px 14px;
  border-radius: 14px;
  border: 1px solid var(--line);
  background: rgba(0,0,0,0.28);
  cursor: pointer;
  text-align: left;
  color: inherit;
  font: inherit;
  width: 100%;
}
.decrypt .ver:hover, .decrypt .ver.active {
  border-color: rgba(255,122,40,0.55);
  background: rgba(255,122,40,0.08);
}
.decrypt .ver .dot {
  width: 18px;
  height: 18px;
  border-radius: 50%;
  border: 2px solid var(--accent);
  box-shadow: inset 0 0 0 3px transparent;
}
.decrypt .ver.active .dot {
  background: var(--accent);
  box-shadow: inset 0 0 0 3px rgba(10,10,11,0.85);
}
.decrypt .ver .name { font-weight: 700; font-size: 0.95rem; }
.decrypt .ver .meta { color: var(--muted); font-size: 0.78rem; margin-top: 2px; }
.decrypt .picked-version {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  margin: 0 0 14px;
  padding: 12px 12px;
  border-radius: 14px;
  border: 1px solid rgba(255,122,40,0.45);
  background: rgba(255,122,40,0.08);
  width: 100%;
  max-width: 100%;
  min-width: 0;
  box-sizing: border-box;
  overflow: hidden;
}
.decrypt .picked-version > div:first-child {
  min-width: 0;
  flex: 1 1 auto;
  overflow: hidden;
}
.decrypt .picked-version .label {
  font-weight: 700;
  font-size: 0.95rem;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.decrypt .picked-version .meta {
  color: var(--muted);
  font-size: 0.76rem;
  margin-top: 2px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.decrypt .picked-version .change {
  border: 1px solid var(--line);
  background: transparent;
  color: var(--accent);
  border-radius: 999px;
  padding: 6px 12px;
  font: inherit;
  font-size: 0.78rem;
  font-weight: 600;
  cursor: pointer;
  flex: 0 0 auto;
  white-space: nowrap;
  box-sizing: border-box;
}
.decrypt .upload-meter {
  margin-top: 10px;
  padding: 10px 12px;
  border-radius: 12px;
  border: 1px solid var(--line);
  background: rgba(0,0,0,0.35);
}
.decrypt .upload-meter .row {
  display: flex;
  justify-content: space-between;
  gap: 8px;
  align-items: baseline;
  font-size: 0.78rem;
  font-weight: 700;
  color: var(--accent);
  margin-bottom: 8px;
}
.decrypt .upload-meter .track {
  height: 6px;
  border-radius: 999px;
  background: rgba(255,255,255,0.08);
  overflow: hidden;
}
.decrypt .upload-meter .fill {
  height: 100%;
  width: 0%;
  border-radius: 999px;
  background: var(--accent);
  transition: width 0.25s ease-out;
}
.decrypt .phone-license {
  border: 1px solid var(--line);
  border-radius: 14px;
  background: rgba(255,255,255,0.03);
  padding: 12px 14px;
  margin: 0 0 14px;
}
.decrypt .phone-license label {
  display: block;
  font-size: 0.72rem;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--muted, #8f8a82);
  margin-bottom: 8px;
}
.decrypt .phone-license .row {
  display: flex;
  gap: 8px;
  align-items: center;
}
.decrypt .phone-license input {
  flex: 1;
  min-width: 0;
  border: 1px solid var(--line);
  border-radius: 10px;
  background: #0a0a0b;
  color: #fff;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.92rem;
  padding: 10px 12px;
}
.decrypt .phone-license .hint {
  margin: 8px 0 0;
  font-size: 0.78rem;
  color: var(--muted, #8f8a82);
  line-height: 1.4;
}
.decrypt .phone-license .hint strong {
  color: #d7d2c8;
  font-weight: 600;
}
.decrypt .license-card {
  border: 1px solid var(--line);
  border-radius: 16px;
  background: rgba(255,255,255,0.03);
  padding: 14px;
  /* Extra space so the fixed dock never covers the last log lines. */
  margin-bottom: calc(28px + env(safe-area-inset-bottom, 0px));
}
.decrypt .license-card:not(:has(:not([hidden]))),
.decrypt .license-card.is-empty {
  display: none !important;
  border: 0;
  padding: 0;
  margin: 0;
  background: transparent;
}
.decrypt .status {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.82rem;
  line-height: 1.5;
  white-space: pre-wrap;
  color: #d7d2c8;
  margin-top: 10px;
}
.decrypt .stages-panel {
  margin-top: 12px;
  margin-bottom: 10px;
  border: 1px solid var(--line);
  border-radius: 14px;
  background: rgba(255,255,255,0.03);
  padding: 12px 14px 10px;
}
.decrypt .stages-panel .stages-head {
  display: flex;
  justify-content: space-between;
  gap: 10px;
  align-items: baseline;
  margin-bottom: 10px;
}
.decrypt .stages-panel .stages-title {
  font-size: 0.72rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--muted);
}
.decrypt .stages-panel .stages-pct {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.92rem;
  font-weight: 650;
  color: var(--accent);
}
.decrypt .stages-panel .stages-track {
  height: 4px;
  border-radius: 999px;
  background: rgba(255,255,255,0.08);
  overflow: hidden;
  margin-bottom: 12px;
}
.decrypt .stages-panel .stages-fill {
  height: 100%;
  width: 0%;
  border-radius: inherit;
  background: var(--accent);
  transition: width 220ms ease;
}
.decrypt .stages-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: 8px;
}
.decrypt .stages-list li {
  display: grid;
  grid-template-columns: 18px 1fr;
  gap: 10px;
  align-items: start;
  color: var(--muted);
  font-size: 0.88rem;
  line-height: 1.35;
}
.decrypt .stages-list li .mark {
  width: 18px;
  height: 18px;
  margin-top: 1px;
  border-radius: 999px;
  border: 1.5px solid rgba(255,255,255,0.18);
  display: grid;
  place-items: center;
  font-size: 0.7rem;
  line-height: 1;
  box-sizing: border-box;
}
.decrypt .stages-list li.done {
  color: var(--ink);
}
.decrypt .stages-list li.done .mark {
  border-color: var(--accent);
  background: var(--accent);
  color: #111;
  font-weight: 800;
}
.decrypt .stages-list li.active {
  color: var(--ink);
  font-weight: 600;
}
.decrypt .stages-list li.active .mark {
  border-color: var(--accent);
  box-shadow: 0 0 0 3px color-mix(in srgb, var(--accent) 22%, transparent);
}
.decrypt .stages-list li.active .mark::after {
  content: "";
  width: 6px;
  height: 6px;
  border-radius: 999px;
  background: var(--accent);
  animation: stage-pulse 1s ease-in-out infinite;
}
.decrypt .stages-list li.failed {
  color: #ff8f8f;
}
.decrypt .stages-list li.failed .mark {
  border-color: #ff8f8f;
  color: #ff8f8f;
  font-weight: 800;
}
.decrypt .stages-note {
  margin: 10px 0 0;
  color: var(--muted);
  font-size: 0.78rem;
  line-height: 1.4;
}
@keyframes stage-pulse {
  0%, 100% { opacity: 0.35; transform: scale(0.85); }
  50% { opacity: 1; transform: scale(1); }
}
.decrypt .run-view {
  display: grid;
  gap: 12px;
  animation: rise 420ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
}
.decrypt .run-view.hidden { display: none !important; }
.decrypt .run-card {
  position: relative;
  border: 1px solid var(--line);
  border-radius: 24px;
  background:
    radial-gradient(120% 80% at 50% -10%, color-mix(in srgb, var(--accent) 16%, transparent), transparent 55%),
    #121214;
  padding: 26px 18px 18px;
  display: grid;
  gap: 18px;
  justify-items: stretch;
  text-align: center;
  overflow: hidden;
  transition: border-color 220ms ease, background 220ms ease;
}
.decrypt .run-card.is-done {
  border-color: color-mix(in srgb, var(--accent) 42%, var(--line));
  background:
    radial-gradient(120% 80% at 50% -10%, color-mix(in srgb, var(--accent) 22%, transparent), transparent 58%),
    #121214;
}
.decrypt .run-card.is-failed {
  border-color: color-mix(in srgb, #ff8f8f 45%, var(--line));
  background:
    radial-gradient(120% 80% at 50% -10%, rgba(255,143,143,0.14), transparent 58%),
    #121214;
}
.decrypt .run-hero {
  display: grid;
  justify-items: center;
  gap: 12px;
  width: 100%;
}
.decrypt .run-icon-wrap {
  position: relative;
  width: 104px;
  height: 104px;
  display: grid;
  place-items: center;
}
.decrypt .run-icon-wrap::before {
  content: "";
  position: absolute;
  inset: -2px;
  border-radius: 30px;
  background: var(--accent);
  filter: blur(28px);
  opacity: 0.28;
  transition: opacity 220ms ease;
  z-index: 0;
}
.decrypt .run-card.is-running .run-icon-wrap::before {
  animation: run-glow 2s ease-in-out infinite;
}
.decrypt .run-card.is-done .run-icon-wrap::before {
  opacity: 0.42;
  animation: none;
}
.decrypt .run-card.is-failed .run-icon-wrap::before {
  background: #ff8f8f;
  opacity: 0.28;
  animation: none;
}
.decrypt .run-ring {
  position: absolute;
  inset: 0;
  width: 104px;
  height: 104px;
  pointer-events: none;
  z-index: 2;
  overflow: visible;
}
.decrypt .run-ring .track,
.decrypt .run-ring .fill {
  fill: none;
  stroke-width: 3.5;
  stroke-linecap: square;
  stroke-linejoin: miter;
}
.decrypt .run-ring .track {
  stroke: rgba(255,255,255,0.14);
}
.decrypt .run-ring .fill {
  stroke: var(--accent);
  stroke-dasharray: 100;
  stroke-dashoffset: 100;
  filter:
    drop-shadow(0 0 4px color-mix(in srgb, var(--accent) 95%, #fff))
    drop-shadow(0 0 12px color-mix(in srgb, var(--accent) 70%, transparent));
  transition: stroke 180ms ease;
}
.decrypt .run-card.is-failed .run-ring .fill {
  stroke: #ff8f8f;
  filter:
    drop-shadow(0 0 4px #ff8f8f)
    drop-shadow(0 0 12px rgba(255,143,143,0.55));
}
.decrypt .run-hero img {
  position: relative;
  z-index: 1;
  /* Sit flush against the inner edge of the square progress stroke. */
  width: 92px;
  height: 92px;
  border-radius: 22px;
  object-fit: cover;
  background: #1c1c1f;
  box-shadow:
    0 10px 28px rgba(0,0,0,0.4),
    0 0 0 1px rgba(255,255,255,0.04);
}
.decrypt .run-card.is-running .run-hero img {
  box-shadow:
    0 10px 28px rgba(0,0,0,0.4),
    0 0 24px color-mix(in srgb, var(--accent) 45%, transparent),
    0 0 0 1px color-mix(in srgb, var(--accent) 30%, transparent);
}
.decrypt .run-badge {
  position: absolute;
  z-index: 2;
  right: 4px;
  bottom: 4px;
  width: 28px;
  height: 28px;
  border-radius: 999px;
  display: grid;
  place-items: center;
  background: var(--accent);
  color: #111;
  font-size: 0.85rem;
  font-weight: 800;
  box-shadow: 0 4px 14px rgba(0,0,0,0.35);
  transform: scale(0.7);
  opacity: 0;
  transition: transform 220ms cubic-bezier(0.2, 0.8, 0.2, 1), opacity 180ms ease;
}
.decrypt .run-card.is-done .run-badge {
  opacity: 1;
  transform: scale(1);
}
.decrypt .run-card.is-failed .run-badge {
  opacity: 1;
  transform: scale(1);
  background: #ff8f8f;
  color: #2a1010;
}
.decrypt .run-hero h2 {
  margin: 0;
  font-size: 1.28rem;
  font-weight: 700;
  letter-spacing: -0.03em;
  line-height: 1.2;
  max-width: 22ch;
}
.decrypt .run-hero .meta {
  margin: 0;
  color: var(--muted);
  font-size: 0.9rem;
  line-height: 1.35;
}
.decrypt .run-status {
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  gap: 12px;
  width: 100%;
  text-align: left;
}
.decrypt .run-status .label {
  margin: 0;
  font-size: 1.05rem;
  font-weight: 650;
  letter-spacing: -0.02em;
  color: var(--ink);
  min-width: 0;
}
.decrypt .run-card.is-failed .run-status .label {
  color: #ff8f8f;
}
.decrypt .run-status .big {
  color: var(--accent);
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 1.05rem;
  font-weight: 700;
  flex: 0 0 auto;
}
.decrypt .run-card.is-failed .run-status .big {
  color: #ff8f8f;
}
.decrypt .run-progress {
  width: 100%;
  text-align: left;
  display: grid;
  gap: 10px;
}
.decrypt .run-progress .track {
  height: 8px;
  border-radius: 999px;
  background: rgba(255,255,255,0.08);
  overflow: hidden;
}
.decrypt .run-progress .fill {
  height: 100%;
  width: 0%;
  border-radius: inherit;
  background: linear-gradient(90deg, color-mix(in srgb, var(--accent) 70%, #fff), var(--accent));
  box-shadow:
    0 0 10px color-mix(in srgb, var(--accent) 70%, transparent),
    0 0 22px color-mix(in srgb, var(--accent) 40%, transparent);
  /* Width is tweened in JS so it can keep flowing between phone progress batches. */
}
.decrypt .run-card.is-failed .run-progress .fill {
  background: #ff8f8f;
  box-shadow: 0 0 12px rgba(255,143,143,0.45);
}
.decrypt .run-progress .chunk {
  display: grid;
  gap: 6px;
}
.decrypt .run-progress .chunk[hidden] {
  display: none !important;
}
.decrypt .run-progress .chunk .row {
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  gap: 10px;
}
.decrypt .run-progress .chunk .k {
  color: var(--muted);
  font-size: 0.72rem;
  font-weight: 650;
  letter-spacing: 0.04em;
  text-transform: uppercase;
  min-width: 0;
}
.decrypt .run-progress .chunk .big {
  color: var(--accent);
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.82rem;
  font-weight: 700;
  flex: 0 0 auto;
}
.decrypt .run-progress .chunk .track {
  height: 5px;
  border-radius: 999px;
  background: rgba(255,255,255,0.08);
}
.decrypt .run-progress .chunk .fill {
  background: color-mix(in srgb, var(--accent) 82%, #fff);
  box-shadow: 0 0 10px color-mix(in srgb, var(--accent) 45%, transparent);
}
.decrypt .run-progress .file {
  margin: 0;
  color: var(--muted);
  font-size: 0.74rem;
  line-height: 1.4;
  word-break: break-word;
  min-height: 1.2em;
}
.decrypt .run-progress .file:empty {
  display: none;
}
.decrypt .run-view .stages-panel {
  margin: 0;
  width: 100%;
  border: 0;
  background: transparent;
  padding: 2px 2px 0;
  border-radius: 0;
  text-align: left;
}
.decrypt .run-view .stages-panel .stages-head,
.decrypt .run-view .stages-panel .stages-track {
  display: none;
}
.decrypt .run-view .stages-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: 0;
  position: relative;
}
.decrypt .run-view .stages-list li {
  position: relative;
  display: grid;
  grid-template-columns: 28px 1fr;
  gap: 12px;
  align-items: center;
  min-height: 40px;
  padding: 6px 0;
  color: rgba(255,255,255,0.38);
  font-size: 0.92rem;
  font-weight: 550;
  line-height: 1.3;
}
.decrypt .run-view .stages-list li:not(:last-child)::after {
  content: "";
  position: absolute;
  left: 13px;
  top: 34px;
  bottom: -2px;
  width: 2px;
  border-radius: 999px;
  background: rgba(255,255,255,0.1);
  z-index: 0;
}
.decrypt .run-view .stages-list li.done:not(:last-child)::after {
  background: color-mix(in srgb, var(--accent) 70%, transparent);
}
.decrypt .run-view .stages-list li .mark {
  position: relative;
  z-index: 1;
  margin: 0;
  width: 28px;
  height: 28px;
  border-width: 2px;
  border-color: rgba(255,255,255,0.16);
  background: #161618;
  color: transparent;
  font-size: 0;
  box-shadow: none;
  transition: border-color 180ms ease, background 180ms ease, box-shadow 180ms ease, color 180ms ease, transform 180ms ease;
}
.decrypt .run-view .stages-list li .mark::before,
.decrypt .run-view .stages-list li .mark::after {
  content: none;
  animation: none;
}
.decrypt .run-view .stages-list li .stage-copy {
  display: grid;
  gap: 2px;
  min-width: 0;
}
.decrypt .run-view .stages-list li .stage-title {
  color: inherit;
}
.decrypt .run-view .stages-list li .stage-sub {
  color: rgba(255,255,255,0.32);
  font-size: 0.72rem;
  font-weight: 500;
  line-height: 1.25;
}
.decrypt .run-view .stages-list li.active {
  color: var(--ink);
  font-weight: 700;
}
.decrypt .run-view .stages-list li.active .mark {
  border-color: var(--accent);
  background: color-mix(in srgb, var(--accent) 18%, #161618);
  box-shadow:
    0 0 0 4px color-mix(in srgb, var(--accent) 18%, transparent),
    0 0 14px color-mix(in srgb, var(--accent) 45%, transparent);
  color: transparent;
  font-size: 0;
}
.decrypt .run-view .stages-list li.active .mark::before {
  content: none;
}
.decrypt .run-view .stages-list li.active .mark::after {
  content: "";
  width: 8px;
  height: 8px;
  border-radius: 999px;
  background: var(--accent);
  box-shadow: 0 0 10px color-mix(in srgb, var(--accent) 80%, transparent);
  animation: stage-pulse 1s ease-in-out infinite;
}
.decrypt .run-view .stages-list li.active .stage-sub {
  color: color-mix(in srgb, var(--accent) 70%, #fff);
}
.decrypt .run-view .stages-list li.done {
  color: var(--ink);
  font-weight: 650;
}
.decrypt .run-view .stages-list li.done .mark {
  border-color: var(--accent);
  background: var(--accent);
  color: transparent;
  font-size: 0;
  box-shadow:
    0 0 0 1px color-mix(in srgb, var(--accent) 40%, transparent),
    0 0 12px color-mix(in srgb, var(--accent) 40%, transparent);
}
.decrypt .run-view .stages-list li.done .mark::before {
  content: "";
  width: 7px;
  height: 12px;
  border: solid #111;
  border-width: 0 2.5px 2.5px 0;
  transform: rotate(45deg) translateY(-1px);
  box-sizing: border-box;
}
.decrypt .run-view .stages-list li.done .mark::after {
  content: none;
  animation: none;
}
.decrypt .run-view .stages-list li.done .stage-sub {
  color: rgba(255,255,255,0.42);
}
.decrypt .run-view .stages-list li.failed {
  color: #ff8f8f;
  font-weight: 700;
}
.decrypt .run-view .stages-list li.failed .mark {
  border-color: #ff8f8f;
  background: color-mix(in srgb, #ff8f8f 18%, #161618);
  color: transparent;
  font-size: 0;
  box-shadow: 0 0 0 4px color-mix(in srgb, #ff8f8f 14%, transparent);
}
.decrypt .run-view .stages-list li.failed .mark::before {
  content: "";
  position: absolute;
  width: 12px;
  height: 2.5px;
  background: #ff8f8f;
  border-radius: 999px;
  transform: rotate(45deg);
  box-shadow: none;
}
.decrypt .run-view .stages-list li.failed .mark::after {
  content: "";
  position: absolute;
  width: 12px;
  height: 2.5px;
  background: #ff8f8f;
  border-radius: 999px;
  transform: rotate(-45deg);
  animation: none;
}
.decrypt .run-view .stages-list li.failed .stage-sub {
  color: color-mix(in srgb, #ff8f8f 75%, #fff);
}
.decrypt .run-view .stages-note {
  margin: 14px 0 0;
  text-align: left;
  font-size: 0.8rem;
  color: var(--muted);
  line-height: 1.45;
  padding: 12px 14px;
  border-radius: 14px;
  background: rgba(255,255,255,0.03);
  border: 1px solid rgba(255,255,255,0.05);
}
.decrypt .run-view .stages-note .note-title {
  display: block;
  color: var(--ink);
  font-weight: 700;
  font-size: 0.88rem;
  margin-bottom: 4px;
}
.decrypt .run-view .stages-note .note-advice {
  display: block;
  color: inherit;
}
.decrypt .run-card.is-done .stages-note {
  color: var(--ink);
  border-color: color-mix(in srgb, var(--accent) 28%, transparent);
  background: color-mix(in srgb, var(--accent) 10%, transparent);
}
.decrypt .run-card.is-failed .stages-note {
  color: #ffc2c2;
  border-color: rgba(255,143,143,0.28);
  background: rgba(255,143,143,0.08);
}
.decrypt .run-card.is-failed .stages-note .note-title {
  color: #ffd0d0;
}
.decrypt .log-head {
  gap: 10px;
}
.decrypt .log-copy {
  border: 0;
  background: transparent;
  color: var(--muted);
  font: inherit;
  font-size: 0.68rem;
  font-weight: 700;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  cursor: pointer;
  padding: 0;
}
.decrypt .log-copy:hover { color: var(--accent); }
.decrypt .history-panel,
.decrypt .help-panel {
  margin: 18px 0 0;
  padding: 14px 16px;
  border-radius: 16px;
  border: 1px solid rgba(255,255,255,0.06);
  background: rgba(255,255,255,0.03);
}
.decrypt .history-panel h3,
.decrypt .help-panel h3 {
  margin: 0 0 10px;
  font-size: 0.78rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--muted);
}
.decrypt .history-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: 8px;
}
.decrypt .history-list li {
  display: grid;
  grid-template-columns: 1fr auto;
  gap: 4px 12px;
  align-items: center;
  padding: 10px 12px;
  border-radius: 12px;
  border: 1px solid rgba(255,255,255,0.05);
  background: rgba(0,0,0,0.18);
  cursor: pointer;
}
.decrypt .history-list li:hover {
  border-color: color-mix(in srgb, var(--accent) 35%, transparent);
}
.decrypt .history-list .ht {
  font-weight: 650;
  color: var(--ink);
  font-size: 0.92rem;
}
.decrypt .history-list .hm {
  grid-column: 1 / -1;
  color: var(--muted);
  font-size: 0.72rem;
}
.decrypt .history-list .hs {
  font-size: 0.68rem;
  font-weight: 700;
  letter-spacing: 0.04em;
  text-transform: uppercase;
  color: var(--muted);
}
.decrypt .history-list .hs.ok { color: var(--accent); }
.decrypt .history-list .hs.bad { color: #ff8f8f; }
.decrypt .history-empty {
  margin: 0;
  color: var(--muted);
  font-size: 0.8rem;
}
.decrypt .help-panel details {
  border-top: 1px solid rgba(255,255,255,0.05);
  padding: 8px 0;
}
.decrypt .help-panel details:first-of-type { border-top: 0; }
.decrypt .help-panel summary {
  cursor: pointer;
  font-weight: 650;
  color: var(--ink);
  font-size: 0.88rem;
  list-style: none;
}
.decrypt .help-panel summary::-webkit-details-marker { display: none; }
.decrypt .help-panel summary::before {
  content: '›';
  display: inline-block;
  margin-right: 8px;
  color: var(--accent);
  transition: transform 0.15s ease;
}
.decrypt .help-panel details[open] summary::before { transform: rotate(90deg); }
.decrypt .help-panel details p {
  margin: 6px 0 0;
  color: var(--muted);
  font-size: 0.8rem;
  line-height: 1.45;
}
@keyframes run-glow {
  0%, 100% { opacity: 0.22; transform: scale(0.92); }
  50% { opacity: 0.55; transform: scale(1.08); }
}
.decrypt .run-view .upload-meter {
  display: none !important;
}
.decrypt .run-advanced {
  border: 1px solid var(--line);
  border-radius: 18px;
  background: #121214;
  overflow: hidden;
}
.decrypt .run-log-toggle {
  width: 100%;
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 10px;
  border: 0;
  border-radius: 0;
  background: transparent;
  color: var(--ink);
  padding: 14px 16px;
  font: inherit;
  font-size: 0.9rem;
  font-weight: 600;
  cursor: pointer;
  text-align: left;
}
.decrypt .run-log-toggle .left {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}
.decrypt .run-log-toggle .ico {
  width: 18px;
  height: 18px;
  color: var(--muted);
  flex: 0 0 auto;
}
.decrypt .run-log-toggle .chev {
  color: var(--muted);
  transition: transform 160ms ease;
}
.decrypt .run-log-toggle[aria-expanded="true"] .chev {
  transform: rotate(90deg);
}
.decrypt .run-view .log-panel {
  margin: 0;
  border: 0;
  border-top: 1px solid var(--line);
  border-radius: 0;
  background: #0a0a0b;
}
.decrypt .run-view.is-log-open .log-panel {
  display: block;
}
.decrypt .run-view:not(.is-log-open) .log-panel {
  display: none !important;
}
.decrypt .run-view .btn {
  width: 100%;
}
.decrypt .dock-btn.is-ready {
  color: var(--accent);
  animation: dock-ready 1.6s ease-in-out infinite;
}
@keyframes dock-ready {
  0%, 100% { filter: brightness(1); transform: translateY(0); }
  50% { filter: brightness(1.18); transform: translateY(-1px); }
}
.decrypt .detailView-run .detail-chrome {
  display: none !important;
}
.decrypt .detailView-run .license-card {
  border: 0;
  background: transparent;
  padding: 0;
  margin-bottom: calc(28px + env(safe-area-inset-bottom, 0px));
}
.decrypt .detailView-run .license-card.is-empty {
  display: grid !important;
}
.decrypt .log-panel {
  margin-top: 12px;
  margin-bottom: 8px;
  border: 1px solid var(--line);
  border-radius: 14px;
  background: #070708;
  overflow: visible;
}
.decrypt .log-panel .log-head {
  display: flex;
  justify-content: flex-start;
  gap: 8px;
  align-items: center;
  padding: 8px 12px;
  border-bottom: 1px solid var(--line);
  border-radius: 14px 14px 0 0;
  color: var(--muted);
  font-size: 0.68rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
}
.decrypt .log-panel .log-head .live {
  color: var(--accent);
  flex: 0 1 auto;
  min-width: 0;
  margin-left: auto;
  text-align: right;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.decrypt .log-panel .log-head .log-copy {
  margin-left: 4px;
}
.decrypt .log-brand {
  margin: 0;
  padding: 14px 14px 12px;
  border-bottom: 1px solid var(--line);
  background: #050506;
  color: var(--accent);
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 0.72rem;
  line-height: 1.15;
  letter-spacing: 0;
  white-space: pre;
  overflow-x: auto;
  -webkit-overflow-scrolling: touch;
  tab-size: 2;
}
.decrypt .log-brand .art {
  color: var(--accent);
  font-weight: 700;
  letter-spacing: 0;
}
.decrypt .log-brand .wordmark {
  color: var(--accent);
  font-weight: 800;
  letter-spacing: 0.08em;
}
.decrypt .log-brand .tag {
  color: var(--muted);
  font-weight: 500;
  letter-spacing: 0.02em;
}
.decrypt .log-brand .rule {
  color: rgba(255,255,255,0.14);
}
.decrypt .log {
  margin: 0;
  min-height: 4.5em;
  max-height: min(52vh, 480px);
  overflow: auto;
  -webkit-overflow-scrolling: touch;
  padding: 10px 12px 16px;
  border-radius: 0 0 14px 14px;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.72rem;
  line-height: 1.45;
  color: #d7d2c8;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  word-break: break-word;
}
/* Fixed bottom bar — keep both #dock and .decrypt .dock so it cannot miss.
   Extra bottom pad lifts Decrypt/Download above iOS Safari’s floating URL bar. */
#dock.dock,
.decrypt .dock {
  position: fixed;
  left: 0;
  right: 0;
  bottom: 0;
  z-index: 50;
  width: 100%;
  max-width: 100vw;
  box-sizing: border-box;
  background: #000;
  border-top: 1px solid var(--line);
  padding: 10px 12px var(--dock-pad-bottom);
  padding-left: max(12px, env(safe-area-inset-left, 0px));
  padding-right: max(12px, env(safe-area-inset-right, 0px));
}
#dock .dock-inner,
.decrypt .dock-inner {
  width: min(720px, 100%);
  max-width: 100%;
  margin: 0 auto;
  display: grid;
  grid-template-columns: 72px minmax(0, 1fr) 72px;
  gap: 8px;
  align-items: center;
  box-sizing: border-box;
}
#dock .dock-btn,
.decrypt .dock-btn {
  width: 72px;
  max-width: 100%;
  border: 0;
  background: transparent;
  color: var(--accent);
  display: grid;
  justify-items: center;
  gap: 4px;
  cursor: pointer;
  text-decoration: none;
  padding: 4px 0;
  font: inherit;
  appearance: none;
  -webkit-appearance: none;
}
/* Always show Download; muted until the IPA is ready, then accent color. */
#dock #dockDownload:disabled,
.decrypt #dockDownload:disabled {
  color: #6b6760;
  opacity: 1;
  cursor: default;
  pointer-events: none;
}
#dock #dockDownload:disabled .cap,
.decrypt #dockDownload:disabled .cap {
  color: #6b6760;
}
#dock #dockDownload:not(:disabled),
.decrypt #dockDownload:not(:disabled) {
  color: var(--accent);
}
#dock .dock-btn:disabled:not(#dockDownload),
.decrypt .dock-btn:disabled:not(#dockDownload) {
  opacity: 0.4;
  cursor: not-allowed;
}
#dock .dock-btn svg,
.decrypt .dock-btn svg {
  width: 26px;
  height: 26px;
  display: block;
}
#dock .dock-btn .cap,
.decrypt .dock-btn .cap {
  font-size: 0.78rem;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  line-height: 1.15;
  color: inherit;
  padding-bottom: 2px;
}
#dock .dock-center,
.decrypt .dock-center {
  text-align: center;
  min-width: 0;
  padding: 0 2px;
}
#dock .dock-center .powered,
.decrypt .dock-center .powered {
  color: var(--accent);
  font-size: 0.72rem;
  font-weight: 600;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
@media (min-width: 420px) {
  #dock .dock-inner,
  .decrypt .dock-inner {
    grid-template-columns: 100px minmax(0, 1fr) 100px;
  }
  #dock .dock-btn,
  .decrypt .dock-btn { width: 100px; }
  #dock .dock-center .powered,
  .decrypt .dock-center .powered { font-size: 0.78rem; }
}
.decrypt .hidden { display: none !important; }
@media (max-width: 640px) {
  main.decrypt { padding: 16px 14px 24px; }
  .decrypt .app { grid-template-columns: 56px 1fr; }
  .decrypt .app .pill { display: none; }
  .decrypt .detail-card { grid-template-columns: minmax(0, 1fr) 70px; gap: 8px; }
  .decrypt .stats { width: 70px; }
  .decrypt .detail-hero { grid-template-columns: 56px minmax(0, 1fr); gap: 10px; }
  .decrypt .detail-hero img.icon { width: 56px; height: 56px; border-radius: 12px; }
  .decrypt .detail-title { font-size: 1.02rem; }
  .decrypt .versions { max-width: 100%; }
  .decrypt .ver { min-width: 0; }
}
`;

const MARK_SVG = `
  <svg viewBox="0 0 48 48" fill="none" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
    <path d="M10 28c6-14 22-18 28-8" stroke="#fff" stroke-width="3.2" stroke-linecap="round"/>
    <path d="M14 34c8-10 18-12 24-6" stroke="#fff" stroke-width="3.2" stroke-linecap="round" opacity="0.7"/>
    <circle cx="36" cy="18" r="3.2" fill="#fff"/>
  </svg>
`.trim();

const ICON_DOWNLOAD = `
<svg viewBox="0 0 24 24" fill="none" aria-hidden="true">
  <path d="M12 3v12" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
  <path d="M7 11l5 5 5-5" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M5 20h14" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
</svg>`.trim();

const ICON_DECRYPT = `
<svg viewBox="0 0 24 24" fill="none" aria-hidden="true">
  <rect x="5" y="11" width="14" height="10" rx="2" stroke="currentColor" stroke-width="2"/>
  <path d="M8 11V8a4 4 0 0 1 8 0" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
  <circle cx="12" cy="16" r="1.5" fill="currentColor"/>
</svg>`.trim();

function render(opts = {}) {
  // brand: 'ipalore' (default) | legacy 'delvek' | 'decryptTeam' | 'airshare'
  const brand = opts.brand
    || (opts.decryptTeam === true ? 'decryptTeam' : 'ipalore');
  const ipalore = brand === 'ipalore';
  const decryptTeam = brand === 'decryptTeam';
  const delvekBot = brand === 'delvek';
  const teamBrowse = decryptTeam || delvekBot || ipalore;
  const pageTitle = ipalore
    ? 'Web decrypt · iFetch'
    : (delvekBot
      ? 'Decrypt · Delvek.bot'
      : (decryptTeam ? 'Decrypt · Decrypt.team' : 'Decrypt · AirShare.lol'));
  const brandHtml = ipalore
    ? 'i<span>Fetch</span>'
    : (delvekBot
      ? 'DELvEK<span>.bot</span>'
      : (decryptTeam ? 'Decrypt<span>.team</span>' : 'Air<span>Share</span>.lol'));
  const editionLabel = ipalore
    ? 'iFetch web decrypt'
    : (delvekBot
      ? 'Delvek.bot edition'
      : (decryptTeam ? 'Decrypt.team edition' : 'AirShare edition'));
  const poweredBy = ipalore
    ? 'iFetch · FairDump.com'
    : (delvekBot
      ? 'Powered by Delvek.bot'
      : (decryptTeam ? 'Powered by Decrypt.Team' : 'Powered by AirShare.lol'));
  const themeColor = teamBrowse ? '#000000' : '#0a0a0b';
  const teamBlack = teamBrowse
    ? `
html, body { background: #000 !important; }
body {
  background: #000 !important;
}
.mark {
  box-shadow: none !important;
  filter: none !important;
  background: transparent !important;
}
`
    : '';
  const markHtml = decryptTeam
    ? '<img src="/assets/decrypt-team-logo.png?v=8" width="42" height="42" alt="Decrypt.team" />'
    : (ipalore
      ? '<img src="/icon.png?v=ifetch" width="42" height="42" alt="iFetch" />'
      : MARK_SVG);
  const logBrandHtml = snailBrandHtml({ brand: ipalore ? 'ipalore' : brand });
  const logBrandJson = JSON.stringify(logBrandHtml);
  const phoneReadyHelp = ipalore
    ? `<details>
          <summary>Keep the phone ready</summary>
          <p>Leave FairDump open on Wi‑Fi until this page says the IPA is ready. The phone has to stay awake to decrypt and send the file back.</p>
        </details>`
    : '';
  const heroHtml = ipalore
    ? `
      <header class="team-hero">
        <img class="ifetch-logo" src="/icon.png?v=ifetch" width="112" height="112" alt="" />
        <p class="ifetch-kicker">Beta</p>
        <h1 class="delvek-hero-title">Web <span>decrypt</span></h1>
        <p>Search an App Store app. Our servers download it, your phone decrypts it, and you save the IPA here.</p>
      </header>
      <ol class="how-steps">
        <li><strong>Download</strong><span>We fetch the package on our servers.</span></li>
        <li><strong>Decrypt</strong><span>Your phone strips FairPlay.</span></li>
        <li><strong>Save</strong><span>Download the finished IPA.</span></li>
      </ol>`
    : (decryptTeam
    ? `
      <header class="team-hero">
        <img src="/assets/decrypt-team-logo.png?v=8" width="320" height="320" alt="Decrypt.team" />
        <p>Search any App Store app — decrypt from the web. No Apple ID on the site.</p>
      </header>`
    : (delvekBot
      ? `
      <header class="team-hero">
        <div class="delvek-hero-mark" aria-hidden="true">${MARK_SVG}</div>
        <h1 class="delvek-hero-title">DELvEK<span>.bot</span></h1>
        <p>Search any App Store app — decrypt from the web. No Apple ID on the site.</p>
      </header>`
      : ''));
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, interactive-widget=resizes-content" />
  <title>${pageTitle}</title>
  <meta name="description" content="${ipalore ? 'Search an App Store app, decrypt it with iFetch, and download the IPA.' : 'Search any App Store app, open its detail page, decrypt on your phone, and download the IPA.'}" />
  <meta name="theme-color" content="${ipalore ? '#000000' : themeColor}" />
  ${decryptTeam ? '<link rel="icon" type="image/png" href="/assets/decrypt-team-favicon.png?v=8" />' : ''}
  ${ipalore ? '<link rel="icon" type="image/png" href="/icon.png?v=ifetch" />' : ''}
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Bebas+Neue&amp;family=IBM+Plex+Sans:wght@400;500;600;700&amp;display=swap" rel="stylesheet" />
  <style>${pageStyles}${teamBlack}
.delvek-hero-mark { width: 96px; height: 96px; margin: 0 auto 0.75rem; color: #38f259; }
.delvek-hero-mark svg { width: 100%; height: 100%; display: block; }
.delvek-hero-title {
  margin: 0 0 0.65rem;
  font-family: "Bebas Neue", Impact, sans-serif;
  font-size: clamp(2.4rem, 12vw, 3.6rem);
  letter-spacing: 0.06em;
  color: #fff;
  text-align: center;
}
.delvek-hero-title span { color: #38f259; }
${ipalore ? `
:root { --bg: #000; --ink: #f3f3f3; --muted: #8d8d8d; --accent: #39ff8a; --line: rgba(255,255,255,0.1); }
html, body { background: #000 !important; }
body {
  background: #000 !important;
  font-family: "IBM Plex Sans", ui-sans-serif, system-ui, sans-serif;
}
.decrypt.ifetch-web .top { background: rgba(0,0,0,0.82); }
.decrypt.ifetch-web .home-link {
  position: absolute;
  left: 16px;
  color: var(--muted);
  text-decoration: none;
  font-size: 0.72rem;
  font-weight: 600;
  letter-spacing: 0.14em;
  text-transform: uppercase;
}
.decrypt.ifetch-web .home-link:hover { color: #fff; }
.decrypt.ifetch-web .top .mark { width: 32px; height: 32px; border-radius: 8px; }
.decrypt.ifetch-web .team-hero img.ifetch-logo {
  width: min(112px, 30vw);
  height: auto;
  display: block;
}
.decrypt.ifetch-web .ifetch-kicker {
  margin: 0;
  color: var(--accent);
  font-size: 0.72rem;
  font-weight: 700;
  letter-spacing: 0.18em;
  text-transform: uppercase;
}
.decrypt.ifetch-web .delvek-hero-title { font-size: clamp(2.2rem, 10vw, 3.2rem); }
.decrypt.ifetch-web .delvek-hero-title span { color: var(--accent); }
.decrypt.ifetch-web .how-steps {
  list-style: none;
  margin: 4px 0 18px;
  padding: 0;
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
}
.decrypt.ifetch-web .how-steps li {
  border: 1px solid var(--line);
  border-radius: 14px;
  background: #101012;
  padding: 12px 10px;
  text-align: left;
}
.decrypt.ifetch-web .how-steps strong {
  display: block;
  color: #fff;
  font-size: 0.82rem;
  margin-bottom: 4px;
}
.decrypt.ifetch-web .how-steps span {
  display: block;
  color: var(--muted);
  font-size: 0.74rem;
  line-height: 1.35;
}
.decrypt.ifetch-web .search-panel .btn { color: #04140a; }
.decrypt.ifetch-web input:focus {
  outline: 2px solid rgba(57,255,138,0.45);
}
.decrypt.ifetch-web .app:hover {
  border-color: rgba(57,255,138,0.55);
  background: rgba(57,255,138,0.08);
}
.decrypt.ifetch-web .pill {
  background: rgba(57,255,138,0.14);
  color: var(--accent);
}
@media (max-width: 640px) {
  .decrypt.ifetch-web .how-steps { grid-template-columns: 1fr; }
  .decrypt.ifetch-web .home-link { left: 14px; }
}
` : ''}
</style>
</head>
<body>
  <main class="decrypt${teamBrowse ? ' team-browse' : ''}${ipalore ? ' ifetch-web' : ''}" id="decryptMain">
    <div class="top">
      ${ipalore ? '<a class="home-link" href="/">FairDump</a>' : ''}
      <div class="mark">${markHtml}</div>
      <div class="brand">${brandHtml}</div>
    </div>

    <section id="browseView">
      ${heroHtml}
      <div class="search-panel">
        <label for="query">Find an app</label>
        <div class="row">
          <input id="query" type="search" placeholder="${teamBrowse ? 'Search App Store apps' : 'App name or App Store URL'}" autocomplete="off" />
          <button class="btn" id="searchBtn" type="button">Search</button>
        </div>
        <p class="hint">${ipalore
    ? 'Tap an app, pick a version, then decrypt. Keep FairDump open on the phone.'
    : (teamBrowse
    ? 'Tap an app for versions and decrypt.'
    : 'Shows matching apps — tap one for the full detail page, versions, and decrypt.')}</p>
        <div id="searchErr" class="err" hidden></div>
      </div>
      <div id="apps" class="apps" hidden></div>
      <div class="history-panel" id="historyPanel" hidden>
        <h3>Recent decrypts</h3>
        <ul class="history-list" id="historyList"></ul>
        <p class="history-empty" id="historyEmpty" hidden>${ipalore ? 'No decrypts yet.' : 'No jobs yet for this phone license.'}</p>
      </div>
      <div class="help-panel" id="helpPanel">
        <h3>${ipalore ? 'If something fails' : 'Help'}</h3>
        ${phoneReadyHelp}
        <details>
          <summary>FairPlay ticket mismatch</summary>
          <p>Sign into the system App Store with the Apple ID that downloaded the app (App Store → profile → Media &amp; Purchases), complete the side-button confirm if prompted, then decrypt again. Family Sharing and a different storefront are common causes.</p>
        </details>
        <details>
          <summary>ENOMEM / FairPlay context failed</summary>
          <p>The kernel could not build a FairPlay context. This is not proof the Apple ID is wrong. Retry once; if it keeps failing, keep the IPA and logs for that sample.</p>
        </details>
        <details>
          <summary>Missing dynamic-codesigning</summary>
          <p>Re-sign the phone worker with a developer certificate that includes dynamic-codesigning. Without it the kernel will not decrypt any page.</p>
        </details>
        <details>
          <summary>Verify failed / still encrypted</summary>
          <p>Decrypt packed an IPA, but cryptid or plaintext checks failed. Re-download a complete original IPA and retry. Do not treat a failed verify as a usable build.</p>
        </details>
        <details>
          <summary>Upload failed</summary>
          <p>The phone finished decrypt work but could not ship the IPA. Keep ${ipalore ? 'FairDump' : (delvekBot ? 'Delvek' : (decryptTeam ? 'the phone app' : 'AirShare'))} open on Wi‑Fi and tap Decrypt again.</p>
        </details>
        <details>
          <summary>Logs &amp; privacy</summary>
          <p>Technical logs stay on this page. Copy redacts tokens, emails, and license-looking secrets before they hit the clipboard. App names and binary paths may still appear — review before sharing.</p>
        </details>
      </div>
    </section>

    <section id="detailView" class="hidden">
      <button type="button" class="back" id="backBtn">← Apps</button>
      <div class="detail-chrome" id="detailChrome">
        <div class="detail-card">
          <div class="detail-main">
            <div class="detail-hero">
              <img class="icon" id="detailIcon" alt="" />
              <div>
                <h1 class="detail-title" id="detailTitle"></h1>
                <p class="detail-seller" id="detailSeller"></p>
                <p class="detail-bundle" id="detailBundle"></p>
              </div>
            </div>
            <div class="edition">${editionLabel}</div>
            <ul class="bullets" id="detailBullets"></ul>
          </div>
          <div class="stats">
            <div class="stat"><div class="v" id="statVersion">—</div><div class="k">Version</div></div>
            <div class="stat"><div class="v" id="statSize">—</div><div class="k">Size</div></div>
            <div class="stat"><div class="v" id="statUpdated">—</div><div class="k">Updated</div></div>
            <div class="stat"><div class="v" id="statDownloads">—</div><div class="k">Downloads</div></div>
          </div>
        </div>
        <div id="shotsBlock">
          <div class="section-label">Screenshots</div>
          <div class="shots" id="detailShots"></div>
        </div>
        <div class="section-label" id="versionsLabel">Versions</div>
        <div id="versions" class="versions"></div>
        <div id="pickedVersion" class="picked-version" hidden>
          <div>
            <div class="label" id="pickedVersionLabel">Version picked</div>
            <div class="meta" id="pickedVersionMeta"></div>
          </div>
          <button type="button" class="change" id="changeVersionBtn">Change</button>
        </div>
        <div id="versionsErr" class="err" hidden></div>
      </div>
      <div class="license-card" id="licenseCard">
        <div id="runView" class="run-view hidden">
          <div class="run-card is-running" id="runCard">
            <div class="run-hero">
              <div class="run-icon-wrap">
                <svg class="run-ring" viewBox="0 0 100 100" aria-hidden="true">
                  <!-- Square path hugging the icon edge (icon ≈ 88% of wrap). -->
                  <path class="track" pathLength="100" d="M 16 6 H 84 A 10 10 0 0 1 94 16 V 84 A 10 10 0 0 1 84 94 H 16 A 10 10 0 0 1 6 84 V 16 A 10 10 0 0 1 16 6 Z"></path>
                  <path class="fill" id="runRingFill" pathLength="100" d="M 16 6 H 84 A 10 10 0 0 1 94 16 V 84 A 10 10 0 0 1 84 94 H 16 A 10 10 0 0 1 6 84 V 16 A 10 10 0 0 1 16 6 Z"></path>
                </svg>
                <img id="runIcon" alt="" />
                <span class="run-badge" id="runBadge" aria-hidden="true">✓</span>
              </div>
              <h2 id="runTitle"></h2>
              <p class="meta" id="runMeta"></p>
            </div>
            <div class="run-status">
              <p class="label" id="runPhaseLabel">Preparing</p>
              <span class="big" id="runPct">~0%</span>
            </div>
            <div class="run-progress">
              <div class="track"><div class="fill" id="runFill"></div></div>
              <div class="chunk" id="runChunk" hidden>
                <div class="row">
                  <span class="k" id="runChunkLabel">Chunks</span>
                  <span class="big" id="runChunkPct">0%</span>
                </div>
                <div class="track"><div class="fill" id="runChunkFill"></div></div>
              </div>
              <p class="file" id="runFile"></p>
            </div>
            <div class="stages-panel" id="stagesPanel" hidden>
              <div class="stages-head">
                <span class="stages-title">Steps</span>
                <span class="stages-pct" id="stagesPct">~0%</span>
              </div>
              <div class="stages-track"><div class="stages-fill" id="stagesFill"></div></div>
              <ul class="stages-list" id="stagesList">
                <li data-stage="prepare">
                  <span class="mark" aria-hidden="true"></span>
                  <span class="stage-copy">
                    <span class="stage-title">${ipalore ? 'Download' : 'Prepare'}</span>
                    <span class="stage-sub">${ipalore ? 'Our servers fetch the package' : 'Queue &amp; download package'}</span>
                  </span>
                </li>
                <li data-stage="decrypt">
                  <span class="mark" aria-hidden="true"></span>
                  <span class="stage-copy">
                    <span class="stage-title">Decrypt</span>
                    <span class="stage-sub">${ipalore ? 'FairPlay decrypt on your phone' : 'Strip FairPlay on device'}</span>
                  </span>
                </li>
                <li data-stage="pack">
                  <span class="mark" aria-hidden="true"></span>
                  <span class="stage-copy">
                    <span class="stage-title">${ipalore ? 'Package' : 'Repackage'}</span>
                    <span class="stage-sub">${ipalore ? 'Build the decrypted IPA' : 'Build decrypted IPA'}</span>
                  </span>
                </li>
                <li data-stage="verify">
                  <span class="mark" aria-hidden="true"></span>
                  <span class="stage-copy">
                    <span class="stage-title">${ipalore ? 'Ready' : 'Verify'}</span>
                    <span class="stage-sub">${ipalore ? 'Our servers fetch the decrypted IPA' : 'Cryptid check &amp; upload'}</span>
                  </span>
                </li>
              </ul>
              <p class="stages-note" id="stagesNote">${ipalore ? 'Keep FairDump open on the phone until the IPA is ready.' : 'You can leave this page — packaging finishes on the phone.'}</p>
            </div>
          </div>
          <div class="upload-meter" id="uploadMeter" hidden>
            <div class="row">
              <span id="uploadMeterLabel">Upload</span>
              <span id="uploadMeterPct">0%</span>
            </div>
            <div class="track"><div class="fill" id="uploadMeterFill"></div></div>
          </div>
          <div class="run-advanced">
            <button type="button" class="run-log-toggle" id="logToggle" aria-expanded="false">
              <span class="left">
                <svg class="ico" viewBox="0 0 24 24" fill="none" aria-hidden="true">
                  <path d="M8 7h11M8 12h11M8 17h11" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
                  <path d="M5 7h.01M5 12h.01M5 17h.01" stroke="currentColor" stroke-width="3" stroke-linecap="round"/>
                </svg>
                <span>Technical logs &amp; details</span>
              </span>
              <span class="chev" aria-hidden="true">›</span>
            </button>
            <div class="log-panel" id="logPanel" hidden>
              <div class="log-head">
                <span>Live</span>
                <button type="button" class="log-copy" id="logCopyBtn" title="Copy redacted logs">Copy</button>
                <span class="live" id="logLive">idle</span>
              </div>
              <pre class="log-brand" id="logBrand" aria-hidden="true">${logBrandHtml}</pre>
              <pre class="log" id="decryptLog"></pre>
            </div>
          </div>
          <!-- Hidden download hook for the dock — no visible Save IPA button. -->
          <a id="downloadBtn" hidden href="#" download></a>
        </div>
        <div id="syncErr" class="err" hidden></div>
      </div>
    </section>
  </main>

    <div class="dock" id="dock" hidden>
      <div class="dock-inner">
        <button type="button" class="dock-btn" id="dockDecrypt" title="Decrypt">
          ${ICON_DECRYPT}
          <span class="cap">Decrypt</span>
        </button>
        <div class="dock-center">
          <div class="powered" id="dockPowered">${poweredBy}</div>
        </div>
        <button type="button" class="dock-btn" id="dockDownload" title="Download" disabled>
          ${ICON_DOWNLOAD}
          <span class="cap">Download</span>
        </button>
      </div>
    </div>

  <script>
(function () {
  // Keep the fixed dock above iOS Safari’s floating URL bar.
  function syncViewportBottom() {
    try {
      const vv = window.visualViewport;
      if (!vv) return;
      const inset = Math.max(0, window.innerHeight - vv.height - vv.offsetTop);
      document.documentElement.style.setProperty('--vv-bottom', Math.round(inset) + 'px');
    } catch (_) {}
  }
  syncViewportBottom();
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', syncViewportBottom);
    window.visualViewport.addEventListener('scroll', syncViewportBottom);
  }
  window.addEventListener('orientationchange', syncViewportBottom);
  window.addEventListener('resize', syncViewportBottom);

  const $ = (id) => document.getElementById(id);
  const isDecryptTeam = ${decryptTeam ? 'true' : 'false'};
  const isDelvekBot = ${delvekBot ? 'true' : 'false'};
  const isTeamBrowse = ${teamBrowse ? 'true' : 'false'};
  const isIpalore = ${ipalore ? 'true' : 'false'};
  const POWERED_BY = ${JSON.stringify(poweredBy)};
  const browseView = $('browseView');
  const detailView = $('detailView');
  const appsEl = $('apps');
  const versionsEl = $('versions');
  const versionsLabel = $('versionsLabel');
  const pickedVersionEl = $('pickedVersion');
  const downloadBtn = $('downloadBtn');
  const dock = $('dock');
  const dockDecrypt = $('dockDecrypt');
  const dockDownload = $('dockDownload');
  const dockPowered = $('dockPowered');
  const logPanel = $('logPanel');
  const logBrand = $('logBrand');
  const decryptLog = $('decryptLog');
  const logLive = $('logLive');
  // Same snail + wordmark as ./scripts/decrypt and GET /cli (injected server-side).
  const LOG_BRAND_HTML = ${logBrandJson};
  function paintLogBrand() {
    if (!logBrand) return;
    logBrand.innerHTML = LOG_BRAND_HTML;
  }
  const stagesPanel = $('stagesPanel');
  const stagesList = $('stagesList');
  const stagesPct = $('stagesPct');
  const stagesFill = $('stagesFill');
  const stagesNote = $('stagesNote');
  const runView = $('runView');
  const runCard = $('runCard');
  const runIcon = $('runIcon');
  const runTitle = $('runTitle');
  const runMeta = $('runMeta');
  const runPct = $('runPct');
  const runFill = $('runFill');
  const runRingFill = $('runRingFill');
  const runBadge = $('runBadge');
  const runPhaseLabel = $('runPhaseLabel');
  const runFile = $('runFile');
  const runChunk = $('runChunk');
  const runChunkLabel = $('runChunkLabel');
  const runChunkPct = $('runChunkPct');
  const runChunkFill = $('runChunkFill');
  const logToggle = $('logToggle');
  const backBtn = $('backBtn');
  const uploadMeter = $('uploadMeter');
  const uploadMeterFill = $('uploadMeterFill');
  const uploadMeterPct = $('uploadMeterPct');
  const uploadMeterLabel = $('uploadMeterLabel');
  // Site owner phone worker — every visitor queues to this loreID.
  // Set UNL_OWNER_WORKER_CODE on the API (IL-… from FairDump Settings).
  const OWNER_WORKER_CODE = ${JSON.stringify(
    String(opts.ownerCode || (delvekBot ? 'DB-EGXLBK-00' : (decryptTeam || ipalore ? '' : 'AS-A914F-5A4-51'))).trim().toUpperCase()
  )};
  const STAGE_ORDER = ['prepare', 'decrypt', 'pack', 'verify'];
  const STAGE_LABELS = isIpalore ? {
    prepare: 'Downloading package',
    decrypt: 'Decrypting on your phone',
    pack: 'Packaging IPA',
    verify: 'Fetching IPA'
  } : {
    prepare: 'Preparing package',
    decrypt: 'Decrypting binary',
    pack: 'Repackaging IPA',
    verify: 'Verifying output'
  };
  const RING_LEN = 100;
  let selectedApp = null;
  let selectedVersion = null;
  let versionLocked = false;
  let versionsCache = [];
  let pollTimer = null;
  let logSource = null;
  let jobId = null;
  let didAutoDownload = false;
  let jobReady = false;
  let seenLogKeys = new Set();
  let lastShownPercent = -1;
  let lastUploadPercent = -1;
  let decryptStartedAt = 0;
  let didLogTotalTime = false;
  let stagesActive = 'prepare';
  let runMode = false;
  let displayPct = 0;
  let targetPct = 0;
  let progressRaf = 0;
  let progressLastTs = 0;
  let progressCreep = true;
  // Soft caps for creep between phone batches. Pack stays below the upload
  // stretch so chunk uploads can visibly finish the overall bar.
  const STAGE_SOFT_CAP = { prepare: 11, decrypt: 94, pack: 96.5, verify: 100 };
  const HISTORY_KEY = 'decrypt.team.jobHistory.v1';
  const HISTORY_LIMIT = 20;

  function showErr(id, msg) {
    const el = $(id);
    if (!msg) { el.hidden = true; el.textContent = ''; return; }
    el.hidden = false;
    el.textContent = msg;
  }
  function escapeHtml(value) {
    return String(value == null ? '' : value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }
  // Map phone/worker error text into title + next-step advice (iPadn-style).
  function explainDecryptFailure(raw) {
    const text = String(raw || '').trim();
    const lower = text.toLowerCase();
    if (!text) {
      return {
        title: 'Decrypt stopped',
        advice: 'Open technical logs for the kernel return codes, then retry once.'
      };
    }
    if (/cancel/.test(lower)) {
      return { title: 'Cancelled', advice: 'Start again whenever you are ready — the original IPA was not changed.' };
    }
    if (/upload/.test(lower)) {
      return {
        title: 'Upload failed',
        advice: 'The phone finished decrypt work but could not ship the IPA. Retry the job; check the worker’s network if it keeps failing.'
      };
    }
    if (/dynamic-codesigning|entitlement|no decryption permission|eperm/.test(lower) && !/ticket|apple id|app store/.test(lower)) {
      return {
        title: 'Missing decrypt entitlement',
        advice: 'Re-sign the phone worker with a developer certificate that includes dynamic-codesigning, then retry.'
      };
    }
    if (/ticket|apple id|app store|media & purchases|family sharing|fairplay rejected/.test(lower)
        || (/operation not permitted|errno 1\b/.test(lower) && /ticket|account|device/.test(lower))) {
      return {
        title: 'FairPlay ticket mismatch',
        advice: 'Sign into the system App Store with the Apple ID that downloaded this app (App Store → profile → Media & Purchases), complete the first-time side-button confirm if prompted, then decrypt again. Family Sharing and a different storefront are common causes.'
      };
    }
    if (/enomem|cannot allocate memory|errno 12\b|fairplay context/.test(lower)) {
      return {
        title: 'FairPlay context failed (ENOMEM)',
        advice: 'This is not proof the Apple ID is wrong. Retry once; if it keeps failing, keep the IPA and logs for that sample.'
      };
    }
    if (/space|enospc|disk/.test(lower)) {
      return {
        title: 'Not enough storage',
        advice: 'Free space on the phone (roughly one extra IPA size), then retry.'
      };
    }
    if (/corrupt|zip|payload|malformed|parse/.test(lower)) {
      return {
        title: 'IPA looks damaged',
        advice: 'Re-download a complete original IPA and run decrypt again.'
      };
    }
    if (/already.?plain|cryptid\s*=\s*0|无需解密|無需解密/.test(lower)) {
      return {
        title: 'Already decrypted',
        advice: 'Every Mach-O reports cryptid = 0 — you can use this IPA as-is.'
      };
    }
    if (/verify|cryptid|host verification|encrypted remaining|残留|殘留/.test(lower)) {
      return {
        title: 'Output still encrypted',
        advice: 'Decrypt finished but verification found cryptid ≠ 0. Re-download the IPA and retry; keep logs if it repeats.'
      };
    }
    return {
      title: 'Decrypt did not finish',
      advice: text.length > 220 ? (text.slice(0, 217) + '…') : text
    };
  }
  function setStagesNote(opts) {
    if (!stagesNote) return;
    if (!opts) {
      stagesNote.textContent = '';
      return;
    }
    if (opts.html) {
      stagesNote.innerHTML = opts.html;
      return;
    }
    if (opts.title && opts.advice) {
      stagesNote.innerHTML =
        '<span class="note-title">' + escapeHtml(opts.title) + '</span>'
        + '<span class="note-advice">' + escapeHtml(opts.advice) + '</span>';
      return;
    }
    stagesNote.textContent = opts.text || '';
  }
  function redactDiagnosticText(text, secrets) {
    let value = String(text || '');
    const list = (secrets || []).filter((s) => s && String(s).length >= 4)
      .map(String)
      .sort((a, b) => b.length - a.length);
    for (const secret of list) {
      value = value.split(secret).join('[REDACTED]');
    }
    // Double-escaped: this script lives inside a Node template string.
    const sensitive = /(authorization|(?:set[-_]?)?cookie|password|passwd|\\bpwd\\b|token|secret|credential|apple[ _-]?id|\\bdsid\\b|session[-_ ]?(?:id|key)|x-apple-|bearer\\s+\\S+)/i;
    value = value.split(/\\n/).map((line) => (sensitive.test(line) ? '[REDACTED]' : line)).join('\\n');
    value = value
      .replace(/[A-Z0-9._%+\\-]+@[A-Z0-9.\\-]+\\.[A-Z]{2,}/gi, '[REDACTED]')
      .replace(/https?:\\/\\/[^\\s/]+:[^\\s@]+@[^\\s]+/gi, '[REDACTED]')
      .replace(/\\bBearer\\s+\\S+/gi, '[REDACTED]')
      .replace(/\\beyJ[A-Za-z0-9_\\-]+\\.[A-Za-z0-9_\\-]+\\.[A-Za-z0-9_\\-]+\\b/g, '[REDACTED]');
    return value;
  }
  async function copyRedactedLogs() {
    const btn = $('logCopyBtn');
    const raw = (decryptLog && decryptLog.textContent) || '';
    if (!raw.trim()) {
      if (btn) btn.textContent = 'Empty';
      setTimeout(() => { if (btn) btn.textContent = 'Copy'; }, 1200);
      return;
    }
    const secrets = [OWNER_WORKER_CODE, jobId].filter(Boolean);
    const clean = redactDiagnosticText(raw, secrets);
    try {
      await navigator.clipboard.writeText(clean);
      if (btn) btn.textContent = 'Copied';
    } catch (_) {
      if (btn) btn.textContent = 'Failed';
    }
    setTimeout(() => { if (btn) btn.textContent = 'Copy'; }, 1400);
  }

  function readLocalHistory() {
    try {
      const raw = localStorage.getItem(HISTORY_KEY);
      const list = raw ? JSON.parse(raw) : [];
      return Array.isArray(list) ? list : [];
    } catch (_) {
      return [];
    }
  }
  function writeLocalHistory(list) {
    try {
      localStorage.setItem(HISTORY_KEY, JSON.stringify((list || []).slice(0, HISTORY_LIMIT)));
    } catch (_) {}
  }
  function rememberHistory(job, downloadPath) {
    if (!job || !job.id) return;
    const meta = job.meta || {};
    const entry = {
      id: job.id,
      status: job.status || null,
      phase: job.phase || null,
      error: job.error || null,
      trackName: meta.trackName || null,
      versionString: meta.versionString || null,
      adamId: meta.adamId || null,
      artworkUrl: meta.artworkUrl || null,
      verification: meta.verification || null,
      updatedAt: job.updatedAt || new Date().toISOString(),
      downloadPath: downloadPath || null
    };
    const next = [entry].concat(readLocalHistory().filter((row) => row && row.id !== entry.id));
    writeLocalHistory(next);
    renderHistory(next);
  }
  function renderHistory(items) {
    const panel = $('historyPanel');
    const list = $('historyList');
    const empty = $('historyEmpty');
    if (!panel || !list) return;
    const rows = Array.isArray(items) ? items : [];
    panel.hidden = false;
    list.innerHTML = '';
    if (!rows.length) {
      if (empty) empty.hidden = false;
      return;
    }
    if (empty) empty.hidden = true;
    rows.slice(0, HISTORY_LIMIT).forEach((row) => {
      const li = document.createElement('li');
      li.tabIndex = 0;
      const status = String(row.status || '').toLowerCase();
      const ok = status === 'completed';
      const bad = status === 'failed' || status === 'cancelled';
      const title = [row.trackName || 'App', row.versionString ? ('v' + row.versionString) : null]
        .filter(Boolean).join(' · ');
      const when = row.updatedAt ? String(row.updatedAt).replace('T', ' ').slice(0, 16) : '';
      const hs = document.createElement('span');
      hs.className = 'hs' + (ok ? ' ok' : (bad ? ' bad' : ''));
      hs.textContent = ok ? 'Ready' : (bad ? 'Failed' : (status || 'Running'));
      const ht = document.createElement('span');
      ht.className = 'ht';
      ht.textContent = title;
      const hm = document.createElement('span');
      hm.className = 'hm';
      hm.textContent = [when, row.verification ? ('verify ' + row.verification) : null]
        .filter(Boolean).join(' · ');
      li.appendChild(ht);
      li.appendChild(hs);
      li.appendChild(hm);
      li.addEventListener('click', () => reopenHistoryJob(row));
      li.addEventListener('keydown', (ev) => {
        if (ev.key === 'Enter' || ev.key === ' ') {
          ev.preventDefault();
          reopenHistoryJob(row);
        }
      });
      list.appendChild(li);
    });
  }
  async function refreshHistoryFromServer() {
    try {
      const data = await api(
        '/v1/web/decrypt/history?code=' + encodeURIComponent(OWNER_WORKER_CODE) + '&limit=' + HISTORY_LIMIT
      );
      const items = (data && data.items) || [];
      const mapped = items.map((job) => ({
        id: job.id,
        status: job.status,
        phase: job.phase,
        error: job.error,
        trackName: job.meta && job.meta.trackName,
        versionString: job.meta && job.meta.versionString,
        adamId: job.meta && job.meta.adamId,
        artworkUrl: job.meta && job.meta.artworkUrl,
        verification: job.meta && job.meta.verification,
        updatedAt: job.updatedAt || job.createdAt,
        downloadPath: job.downloadPath || null
      }));
      if (mapped.length) {
        writeLocalHistory(mapped);
        renderHistory(mapped);
        return;
      }
    } catch (_) {
      // Fall back to local cache when the phone license has no server history yet.
    }
    renderHistory(readLocalHistory());
  }
  async function reopenHistoryJob(row) {
    if (!row || !row.id) return;
    jobId = row.id;
    jobReady = false;
    didAutoDownload = false;
    didLogTotalTime = false;
    didLogStageDurations = false;
    decryptStartedAt = Date.now();
    showErr('syncErr', '');
    resetLog();
    resetUploadMeter();
    if (row.trackName || row.adamId) {
      selectedApp = selectedApp || {
        trackName: row.trackName,
        adamId: row.adamId,
        artworkUrl512: row.artworkUrl
      };
    }
    if (!detailView || detailView.classList.contains('hidden')) {
      if (selectedApp && selectedApp.adamId) {
        try { await openApp(selectedApp); } catch (_) {}
      } else {
        showDetail();
      }
    }
    enterRunMode();
    if (runTitle && row.trackName) runTitle.textContent = row.trackName;
    if (runMeta && row.versionString) runMeta.textContent = 'v' + row.versionString;
    startPoll();
    try {
      const data = await api('/v1/web/decrypt/' + encodeURIComponent(jobId));
      applyJobUpdate(data);
    } catch (err) {
      showErr('syncErr', (err && err.message) || 'Could not reopen that job');
    }
  }
  dockPowered.textContent = POWERED_BY;

  function parseChunkProgress(msg) {
    const text = String(msg || '');
    const chunk = text.match(/chunk\\s+(\\d+)\\s*\\/\\s*(\\d+)/i);
    const upload = text.match(/upload\\s+(\\d+(?:\\.\\d+)?)\\s*%/i);
    let pct = upload ? Number(upload[1]) : null;
    let label = null;
    if (chunk) {
      const cur = Number(chunk[1]);
      const total = Number(chunk[2]);
      label = 'Chunk ' + cur + '/' + total;
      if (pct == null && total > 0) pct = Math.round((cur / total) * 100);
    }
    return { pct: pct, label: label };
  }

  function setUploadMeter(pct, label, opts) {
    opts = opts || {};
    if (pct == null || !Number.isFinite(Number(pct))) {
      uploadMeter.hidden = true;
      if (runChunk) runChunk.hidden = true;
      return;
    }
    let n = Math.max(0, Math.min(100, Math.round(Number(pct))));
    if (lastUploadPercent >= 0) n = Math.max(lastUploadPercent, n);
    lastUploadPercent = n;
    const text = label || 'Upload';
    // Legacy meter stays available outside focused run layout.
    uploadMeter.hidden = !!runMode;
    uploadMeterLabel.textContent = text;
    uploadMeterPct.textContent = n + '%';
    uploadMeterFill.style.width = n + '%';
    // Second bar inside the run card — overall bar above, chunk/upload below.
    if (runChunk) {
      runChunk.hidden = false;
      if (runChunkLabel) runChunkLabel.textContent = text;
      if (runChunkPct) runChunkPct.textContent = n + '%';
      if (runChunkFill) runChunkFill.style.width = n + '%';
    }
    // Drive the overall bar through the final stretch with real upload %.
    if (!opts.skipOverall) {
      const overall = n >= 100 ? 99.6 : (96 + (n / 100) * 3.4);
      setProgressTarget(overall, { force: true });
    }
  }

  function resetUploadMeter() {
    lastUploadPercent = -1;
    uploadMeter.hidden = true;
    uploadMeterFill.style.width = '0%';
    uploadMeterPct.textContent = '0%';
    if (runChunk) runChunk.hidden = true;
    if (runChunkLabel) runChunkLabel.textContent = 'Chunks';
    if (runChunkPct) runChunkPct.textContent = '0%';
    if (runChunkFill) runChunkFill.style.width = '0%';
  }

  function syncLicenseCardEmpty() {
    const card = document.querySelector('.license-card');
    if (!card) return;
    if (runMode) {
      card.classList.remove('is-empty');
      return;
    }
    const visible = Array.from(card.children).some((el) => !el.hidden);
    card.classList.toggle('is-empty', !visible);
  }

  function setLogOpen(open) {
    if (!runView || !logToggle) return;
    runView.classList.toggle('is-log-open', !!open);
    logToggle.setAttribute('aria-expanded', open ? 'true' : 'false');
    if (open) logPanel.hidden = false;
  }

  function setRunCardState(state) {
    if (!runCard) return;
    runCard.classList.remove('is-running', 'is-done', 'is-failed');
    runCard.classList.add(state === 'done' ? 'is-done' : (state === 'failed' ? 'is-failed' : 'is-running'));
    if (runBadge) {
      runBadge.textContent = state === 'failed' ? '×' : '✓';
    }
    if (dockDownload) {
      dockDownload.classList.toggle('is-ready', state === 'done' && !dockDownload.disabled);
    }
  }

  function enterRunMode() {
    runMode = true;
    detailView.classList.add('detailView-run');
    runView.classList.remove('hidden');
    setLogOpen(false);
    setRunCardState('running');
    const app = selectedApp || {};
    const ver = selectedVersion || {};
    runIcon.src = app.artworkUrl512 || $('detailIcon').src || '';
    runTitle.textContent = app.trackName || $('detailTitle').textContent || 'App';
    runMeta.textContent = [
      ver.versionString ? ('v' + ver.versionString) : (app.version ? ('v' + app.version) : null),
      formatBytes(app.fileSizeBytes)
    ].filter(Boolean).join(' · ');
    resetProgressTween();
    runPhaseLabel.textContent = 'Preparing package';
    if (runFile) runFile.textContent = '';
    backBtn.textContent = '← App';
    syncLicenseCardEmpty();
    try { window.scrollTo({ top: 0, behavior: 'smooth' }); } catch (_) { window.scrollTo(0, 0); }
  }

  function exitRunMode() {
    runMode = false;
    detailView.classList.remove('detailView-run');
    runView.classList.add('hidden');
    setLogOpen(false);
    backBtn.textContent = '← Apps';
    syncLicenseCardEmpty();
  }

  function paintProgress(n) {
    const shown = Math.max(0, Math.min(100, Number(n) || 0));
    const label = Math.round(shown);
    if (runPct) runPct.textContent = (label >= 100 ? '' : '~') + label + '%';
    if (runFill) runFill.style.width = shown.toFixed(2) + '%';
    if (runRingFill) {
      const offset = RING_LEN * (1 - (shown / 100));
      runRingFill.style.strokeDasharray = String(RING_LEN);
      runRingFill.style.strokeDashoffset = offset.toFixed(2);
    }
    if (stagesPct) stagesPct.textContent = (label >= 100 ? '' : '~') + label + '%';
    if (stagesFill) stagesFill.style.width = shown.toFixed(2) + '%';
  }

  function stopProgressTween() {
    if (progressRaf) cancelAnimationFrame(progressRaf);
    progressRaf = 0;
    progressLastTs = 0;
  }

  function resetProgressTween() {
    stopProgressTween();
    displayPct = 0;
    targetPct = 0;
    progressCreep = true;
    paintProgress(0);
  }

  function setProgressTarget(raw, opts) {
    opts = opts || {};
    if (raw == null || !Number.isFinite(Number(raw))) return;
    const n = Math.max(0, Math.min(100, Number(raw)));
    if (opts.force) {
      // Let upload-driven overall % replace a stale soft-cap (~99) from the API.
      targetPct = n;
      if (displayPct > n) displayPct = n;
      lastShownPercent = Math.round(n);
    } else {
      targetPct = Math.max(targetPct, n);
      lastShownPercent = Math.max(lastShownPercent, Math.round(targetPct));
    }
    if (opts.done) {
      targetPct = 100;
      progressCreep = false;
    }
    if (opts.stop) progressCreep = false;
    startProgressTween();
  }

  function startProgressTween() {
    if (progressRaf) return;
    progressLastTs = 0;
    const tick = (ts) => {
      progressRaf = requestAnimationFrame(tick);
      if (!progressLastTs) progressLastTs = ts;
      const dt = Math.min(0.05, (ts - progressLastTs) / 1000);
      progressLastTs = ts;

      // Keep the bar moving between phone progress batches.
      if (progressCreep && runMode && !jobReady) {
        const cap = STAGE_SOFT_CAP[stagesActive] != null ? STAGE_SOFT_CAP[stagesActive] : 98;
        if (targetPct < cap) {
          const rate = stagesActive === 'decrypt' ? 2.6
            : (stagesActive === 'pack' ? 0.55 : 1.35);
          targetPct = Math.min(cap, targetPct + rate * dt);
        }
      }

      const gap = targetPct - displayPct;
      if (gap <= 0.04) {
        displayPct = targetPct;
        paintProgress(displayPct);
        if (!progressCreep && displayPct >= 99.95) {
          displayPct = 100;
          paintProgress(100);
          stopProgressTween();
        }
        return;
      }
      // Ease toward the latest known target so batch jumps become a smooth climb.
      const catchUp = Math.max(4, gap * 5);
      displayPct = Math.min(targetPct, displayPct + catchUp * dt);
      paintProgress(displayPct);
    };
    progressRaf = requestAnimationFrame(tick);
  }

  function updateDock() {
    const ready = jobReady && downloadBtn.href && downloadBtn.href !== '#';
    dock.classList.toggle('dock-ready', ready);
    // Always visible; muted + inert until the IPA is ready, then accent color.
    dockDownload.disabled = !ready;
    dockDownload.classList.toggle('is-ready', ready);
    const live = String(logLive.textContent || '');
    const running = !!jobId && !ready
      && live.indexOf('failed') === -1
      && live.indexOf('cancelled') === -1
      && live.indexOf('completed') === -1
      && live !== 'idle';
    // Decrypt stays on the left; disabled until a version is locked, and while running.
    dockDecrypt.disabled = running || !selectedVersion || !versionLocked;
    syncLicenseCardEmpty();
  }

  function hideVersionsList() {
    versionsEl.hidden = true;
    versionsLabel.hidden = true;
    pickedVersionEl.hidden = false;
    const v = selectedVersion || {};
    $('pickedVersionLabel').textContent = 'Picked v' + (v.versionString || v.versionId || '?');
    $('pickedVersionMeta').textContent = [
      v.releaseDate ? formatUpdated(v.releaseDate) : null,
      v.versionId ? ('evid ' + v.versionId) : null
    ].filter(Boolean).join(' · ') || 'Locked for decrypt';
    versionLocked = true;
    updateDock();
  }

  function showVersionsList() {
    if (jobId && !jobReady) return;
    versionsEl.hidden = false;
    versionsLabel.hidden = false;
    pickedVersionEl.hidden = true;
    versionLocked = false;
    updateDock();
  }

  function pickVersion(v, btn) {
    selectedVersion = v;
    Array.from(versionsEl.querySelectorAll('.ver')).forEach((el) => el.classList.remove('active'));
    if (btn) btn.classList.add('active');
    if (v.versionString) $('statVersion').textContent = 'v' + v.versionString;
    downloadBtn.hidden = true;
    jobReady = false;
    didAutoDownload = false;
    hideVersionsList();
  }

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

  /** Delvek: uN + app + version + [DELvEK.BoT].ipa (no “decrypted”, no bundle id). */
  function ipaDownloadName(jobOrMeta) {
    // Double-escape regexes: this script is emitted from a Node template string.
    const meta = (jobOrMeta && jobOrMeta.meta) ? jobOrMeta.meta : (jobOrMeta || {});
    const app = String(meta.trackName || '').replace(/[^\\w.\\-]+/g, '').replace(/\\.+$/g, '');
    const version = String(meta.versionString || '').replace(/[^\\w.\\-]+/g, '');
    ${delvekBot ? `return 'uN' + app + version + '[DELvEK.BoT].ipa';` : `
    let name = String(meta.fileName || ((app || 'app') + version + '[FairDumpBot].ipa'))
      .replace(/^uN/, '')
      .replace(/\\[(?:FairDump|ipaLore|iFetch_Bot)\\]/gi, '[FairDumpBot]')
      .replace(/\\[DELvEK\\.BoT\\]/gi, '')
      .replace(/[^\\w.\\[\\]\\-]+/g, '_')
      .replace(/\\.json$/i, '');
    if (!/\\.ipa$/i.test(name)) name += '.ipa';
    return name.replace(/(\\.ipa)+$/i, '.ipa') || 'app.ipa';
    `}
  }

  function rewriteBrandedIpaText(text, jobOrMeta) {
    if (text == null || text === '') return text;
    const branded = ipaDownloadName(jobOrMeta);
    let out = String(text);
    const meta = (jobOrMeta && jobOrMeta.meta) ? jobOrMeta.meta : (jobOrMeta || {});
    const metaName = meta.fileName ? String(meta.fileName) : '';
    if (metaName && metaName !== branded) out = out.split(metaName).join(branded);
    // Phone upload names: bundle_version_evid-decrypted.ipa
    out = out.replace(/[\\w.\\-]+-decrypted\\.ipa(?:\\.json)?/gi, branded);
    return out;
  }

  async function triggerIpaDownload(downloadPath, jobOrName) {
    const fileName = (typeof jobOrName === 'string' && jobOrName)
      ? jobOrName
      : ipaDownloadName(jobOrName);
    const res = await fetch(downloadPath, {
      headers: { Accept: 'application/octet-stream' },
      credentials: 'same-origin'
    });
    if (!res.ok) {
      let message = 'HTTP ' + res.status;
      try {
        const errBody = await res.clone().json();
        message = errBody.message || errBody.error || message;
      } catch (_) {}
      throw new Error(message);
    }
    const type = String(res.headers.get('content-type') || '').toLowerCase();
    if (type.includes('application/json') || type.includes('text/')) {
      throw new Error('Download returned JSON/text instead of an IPA — retry');
    }
    const buf = await res.arrayBuffer();
    if (!buf || buf.byteLength < 4) throw new Error('Download was empty');
    const bytes = new Uint8Array(buf);
    // ZIP local header / empty archive — real IPAs start with PK.
    if (!(bytes[0] === 0x50 && bytes[1] === 0x4b)) {
      throw new Error('Download was not a zip/IPA');
    }
    const blob = new Blob([buf], { type: 'application/octet-stream' });
    const objectUrl = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = objectUrl;
    a.setAttribute('download', fileName);
    a.rel = 'noopener';
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => { try { URL.revokeObjectURL(objectUrl); } catch (_) {} }, 30_000);
    return fileName;
  }

  function formatBytes(n) {
    const num = Number(n);
    if (!Number.isFinite(num) || num <= 0) return '—';
    if (num < 1024) return num + ' B';
    if (num < 1024 * 1024) return (num / 1024).toFixed(1) + ' KB';
    if (num < 1024 * 1024 * 1024) return (num / (1024 * 1024)).toFixed(1) + ' MB';
    return (num / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
  }

  function formatUpdated(iso) {
    if (!iso) return '—';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return String(iso).slice(0, 10);
    const days = Math.round((Date.now() - d.getTime()) / 86400000);
    if (days <= 0) return 'today';
    if (days === 1) return '1 day ago';
    if (days < 30) return days + ' days ago';
    if (days < 365) return Math.max(1, Math.round(days / 30)) + ' mo ago';
    return Math.max(1, Math.round(days / 365)) + ' yr ago';
  }

  function descriptionBullets(app) {
    const text = String(app.description || '').trim();
    if (!text) {
      return [
        ${ipalore ? "'Decrypt on your FairDump phone'," : (delvekBot ? "'Decrypt on your Delvek phone'," : (decryptTeam ? "'Decrypt on your phone'," : "'Decrypt on your AirShare phone',"))}
        'Pick any listed version',
        'IPA uploads back here when finished'
      ];
    }
    const parts = text
      // Double-escaped: this script lives inside a Node template string.
      .split(/\\r?\\n|[•●▪︎]|\\.\\s+/)
      .map((s) => s.trim())
      .filter((s) => s.length > 12)
      .slice(0, 4);
    return parts.length ? parts : [text.slice(0, 180)];
  }

  function showBrowse() {
    selectedApp = null;
    selectedVersion = null;
    versionLocked = false;
    versionsCache = [];
    jobId = null;
    jobReady = false;
    stopPoll();
    resetLog();
    resetUploadMeter();
    exitRunMode();
    browseView.classList.remove('hidden');
    detailView.classList.add('hidden');
    if (isTeamBrowse) document.getElementById('decryptMain')?.classList.add('team-browse');
    dock.hidden = true;
    pickedVersionEl.hidden = true;
    versionsEl.hidden = false;
    versionsLabel.hidden = false;
  }

  function showDetail() {
    browseView.classList.add('hidden');
    detailView.classList.remove('hidden');
    // Detail / run screens use the compact top bar, not the landing hero.
    document.getElementById('decryptMain')?.classList.remove('team-browse');
    if (!jobId) exitRunMode();
    dock.hidden = false;
    updateDock();
  }

  function resetLog() {
    seenLogKeys = new Set();
    lastShownPercent = -1;
    decryptStartedAt = 0;
    didLogTotalTime = false;
    didLogStageDurations = false;
    stagesActive = 'prepare';
    paintLogBrand();
    decryptLog.textContent = '';
    logPanel.hidden = true;
    logLive.textContent = 'idle';
    resetStages();
    resetProgressTween();
    if (runPhaseLabel) runPhaseLabel.textContent = 'Preparing package';
    if (runFile) runFile.textContent = '';
  }

  function resetStages() {
    stagesPanel.hidden = true;
    stagesPct.textContent = '~0%';
    stagesFill.style.width = '0%';
    setStagesNote({ text: isIpalore ? 'Our servers are starting the download.' : 'Phone worker is handling this job.' });
    setRunCardState('running');
    stagesList.querySelectorAll('li').forEach((li) => {
      li.classList.remove('done', 'active', 'failed');
      li.removeAttribute('aria-current');
      const mark = li.querySelector('.mark');
      if (mark) {
        mark.textContent = '';
        mark.setAttribute('aria-hidden', 'true');
      }
    });
  }

  function stageIndexFromJob(job) {
    const status = String((job && job.status) || '').toLowerCase();
    const phase = String((job && job.phase) || '').toLowerCase();
    const msg = String((job && job.meta && job.meta.progressMessage) || '').toLowerCase();
    const blob = phase + ' ' + msg;
    if (status === 'completed') return 3;
    if (status === 'failed' || status === 'cancelled' || phase === 'failed' || phase === 'upload_failed' || phase === 'verify_failed') {
      if (phase === 'verify_failed' || /verify|cryptid/.test(blob)) return 3;
      if (phase === 'upload_failed' || /upload|repack|pack/.test(blob)) return 2;
      if (/decrypt|fairplay|binary|extract|sinf/.test(blob)) return 1;
      return Math.max(0, STAGE_ORDER.indexOf(stagesActive));
    }
    if (phase === 'verifying' || phase === 'uploaded' || phase === 'ready_for_pull' || phase === 'pulling' || /verif(y|ication)|cryptid check|sending|grabbing/.test(msg)) return 3;
    if (phase === 'uploading' || phase === 'pack' || /upload|repack|pack/.test(msg)) return 2;
    // Prefer prepare while still downloading / queued — don't let "binary" in older
    // phase labels keep the checklist on Decrypt during App Store fetch.
    if (
      status === 'pending' || status === 'claimed' || status === 'preparing'
      || phase === 'queued' || phase === 'claimed' || phase === 'downloading'
      || /fetch|download|store|queue|claim/.test(msg)
    ) return 0;
    if (phase === 'decrypting' || /decrypt|extract|sinf|fairplay|\\[decrypted\\]/.test(msg)) return 1;
    return Math.max(0, STAGE_ORDER.indexOf(stagesActive));
  }

  function updateStages(job) {
    if (!job) return;
    stagesPanel.hidden = false;
    const failed = ['failed', 'cancelled'].includes(String(job.status || '').toLowerCase())
      || ['failed', 'upload_failed'].includes(String(job.phase || '').toLowerCase());
    const idx = stageIndexFromJob(job);
    stagesActive = STAGE_ORDER[idx] || 'prepare';
    let uploadPct = null;
    if (job.meta && job.meta.uploadPercent != null && Number.isFinite(Number(job.meta.uploadPercent))) {
      uploadPct = Math.max(0, Math.min(100, Number(job.meta.uploadPercent)));
    } else if (job.meta && job.meta.progressMessage) {
      const parsed = parseChunkProgress(job.meta.progressMessage);
      if (parsed.pct != null) uploadPct = parsed.pct;
    }
    let pct = lastShownPercent >= 0 ? lastShownPercent : 0;
    // API pins progressPercent at 99 during chunk upload — ignore it when we
    // have a real uploadPercent so the overall bar can track chunks 96→100.
    if (uploadPct == null && job.meta && job.meta.progressPercent != null && Number.isFinite(Number(job.meta.progressPercent))) {
      pct = Math.max(pct, Math.round(Number(job.meta.progressPercent)));
    }
    let forcePct = false;
    if (String(job.status || '') === 'completed') pct = 100;
    else if (uploadPct != null) {
      pct = uploadPct >= 100 ? 99.6 : (96 + (uploadPct / 100) * 3.4);
      forcePct = true;
    } else if (idx === 0) pct = Math.max(pct, 4);
    else if (idx === 1) pct = Math.max(pct, 12);
    else if (idx === 2) pct = Math.max(pct, 88);
    else if (idx >= 3) pct = Math.max(pct, 97);
    pct = Math.max(0, Math.min(100, pct));
    setProgressTarget(pct, {
      done: String(job.status || '') === 'completed',
      stop: failed,
      force: forcePct
    });
    const completed = !failed && String(job.status || '') === 'completed';
    setRunCardState(failed ? 'failed' : (completed ? 'done' : 'running'));

    if (runPhaseLabel) {
      if (failed) runPhaseLabel.textContent = 'Decrypt failed';
      else if (completed) runPhaseLabel.textContent = 'IPA ready';
      else runPhaseLabel.textContent = STAGE_LABELS[stagesActive] || 'Working';
    }
    if (runFile) {
      const branded = ipaDownloadName(job);
      if (completed) {
        runFile.textContent = branded;
      } else if (!failed && job.meta && job.meta.progressMessage) {
        runFile.textContent = rewriteBrandedIpaText(String(job.meta.progressMessage), job);
      } else if (!failed && (job.meta && (job.meta.trackName || job.meta.versionString))) {
        runFile.textContent = 'Uploading ' + branded + '…';
      } else {
        runFile.textContent = '';
      }
    }

    STAGE_ORDER.forEach((id, i) => {
      const li = stagesList.querySelector('[data-stage="' + id + '"]');
      if (!li) return;
      const mark = li.querySelector('.mark');
      li.classList.remove('done', 'active', 'failed');
      li.removeAttribute('aria-current');
      if (mark) mark.textContent = '';
      if (failed && i === idx) {
        li.classList.add('failed');
        li.setAttribute('aria-current', 'step');
      } else if (i < idx || (completed && i <= idx)) {
        // CSS draws the checkmark via ::before — more reliable than glyph text.
        li.classList.add('done');
      } else if (!failed && i === idx) {
        li.classList.add('active');
        li.setAttribute('aria-current', 'step');
      }
    });

    if (failed) {
      const explained = explainDecryptFailure(job.error);
      setStagesNote({ title: explained.title, advice: explained.advice });
    } else if (completed) {
      setStagesNote({
        title: 'Ready to download',
        advice: 'All set — tap Download in the dock to save your IPA.'
      });
    } else if (idx >= 2) {
      const phaseNow = String(job.phase || '').toLowerCase();
      setStagesNote({ text: isIpalore
        ? (phaseNow === 'pulling' || phaseNow === 'ready_for_pull'
          ? 'Our servers are fetching the decrypted IPA. Keep FairDump open.'
          : 'Almost there — the phone is finishing the IPA.')
        : 'Almost there — the phone is finishing the IPA upload.' });
    } else if (idx === 1) {
      setStagesNote({ text: isIpalore
        ? 'Your phone is decrypting the package. Keep FairDump open.'
        : 'FairPlay decrypt is running on the phone worker.' });
    } else {
      const downloading = String(job.status || '') === 'preparing'
        || String(job.phase || '') === 'downloading'
        || !(job.meta && job.meta.encryptedReady);
      setStagesNote({ text: isIpalore
        ? (downloading
          ? 'Our servers are downloading the App Store package.'
          : 'Package is ready. Waiting for your phone to decrypt it.')
        : 'Queued on a phone worker — you can leave this page open.' });
    }
  }

  function formatDuration(ms) {
    const total = Math.max(0, Math.round(Number(ms) || 0));
    const sec = Math.floor(total / 1000);
    if (sec < 60) {
      const tenths = Math.floor((total % 1000) / 100);
      return tenths ? (sec + '.' + tenths + 's') : (sec + 's');
    }
    const m = Math.floor(sec / 60);
    const s = sec % 60;
    if (m < 60) return m + 'm ' + String(s).padStart(2, '0') + 's';
    const h = Math.floor(m / 60);
    const rm = m % 60;
    return h + 'h ' + String(rm).padStart(2, '0') + 'm ' + String(s).padStart(2, '0') + 's';
  }

  let didLogStageDurations = false;

  function formatStageSeconds(sec) {
    const n = Number(sec);
    if (!Number.isFinite(n) || n < 0) return null;
    if (n < 1) return Math.round(n * 1000) + 'ms';
    if (n < 60) return (Math.round(n * 10) / 10) + 's';
    const m = Math.floor(n / 60);
    const s = Math.round(n % 60);
    return m + 'm ' + String(s).padStart(2, '0') + 's';
  }

  /** Phone worker meta: Store / FairPlay / Verify / Pack / Upload wall clocks. */
  function logStageDurations(meta) {
    if (didLogStageDurations || !meta) return;
    const summary = meta.timingSummary && String(meta.timingSummary).trim();
    if (summary) {
      didLogStageDurations = true;
      appendLogLines([{ at: new Date().toISOString(), message: summary }]);
      return;
    }
    const d = meta.stageDurations;
    if (!d || typeof d !== 'object') return;
    const order = ['store', 'fairplay', 'verify', 'pack', 'upload'];
    const labels = {
      store: 'Store',
      fairplay: 'FairPlay',
      verify: 'Verify',
      pack: 'Pack',
      upload: 'Upload'
    };
    const parts = [];
    order.forEach((key) => {
      if (d[key] == null) return;
      const fmt = formatStageSeconds(d[key]);
      if (fmt) parts.push(labels[key] + ' ' + fmt);
    });
    if (!parts.length) return;
    didLogStageDurations = true;
    const totalFmt = d.total != null ? formatStageSeconds(d.total) : null;
    appendLogLines([{
      at: new Date().toISOString(),
      message: parts.join(' · ') + (totalFmt ? (' · Total ' + totalFmt) : '')
    }]);
  }

  function logTotalTime(suffix) {
    if (didLogTotalTime || !decryptStartedAt) return;
    didLogTotalTime = true;
    const elapsed = Date.now() - decryptStartedAt;
    appendLogLines([{
      at: new Date().toISOString(),
      message: 'Total time · ' + formatDuration(elapsed) + (suffix ? (' · ' + suffix) : '')
    }]);
  }

  function monotonicPercent(raw) {
    if (raw == null || !Number.isFinite(Number(raw))) return null;
    let n = Math.max(0, Math.min(100, Math.round(Number(raw))));
    if (lastShownPercent >= 0) n = Math.max(lastShownPercent, n);
    lastShownPercent = n;
    setProgressTarget(n);
    return n;
  }

  function appendLogLines(logs, jobForBrand) {
    if (!Array.isArray(logs) || !logs.length) return;
    logPanel.hidden = false;
    let added = false;
    logs.forEach((row) => {
      if (!row) return;
      let msg = row.message || row.error || [row.phase, row.status].filter(Boolean).join(' · ');
      if (!msg) return;
      if (jobForBrand) msg = rewriteBrandedIpaText(msg, jobForBrand);
      const key = [row.at || '', row.phase || '', row.status || '', msg].join('|');
      if (seenLogKeys.has(key)) return;
      seenLogKeys.add(key);
      const time = row.at ? String(row.at).slice(11, 19) : '';
      // Keep coarse progress %; FairPlay slice lines already carry their own detail.
      // Double-escaped: this script lives inside a Node template string.
      const looksDetailed = /slice\\[|\\[DECRYPTED\\]|Frameworks\\/|cryptoff=|entropy /i.test(msg);
      const msgHasPct = /\\d+\\s*%/.test(msg);
      let pct = '';
      if (!looksDetailed && !msgHasPct && row.percent != null) {
        const mono = monotonicPercent(row.percent);
        if (mono != null) pct = ' · ' + mono + '%';
      } else if (row.percent != null) {
        monotonicPercent(row.percent);
      }
      if (row.uploadPercent != null) {
        const parsed = parseChunkProgress(msg);
        setUploadMeter(row.uploadPercent, parsed.label || 'Upload');
      } else {
        const parsed = parseChunkProgress(msg);
        if (parsed.pct != null) setUploadMeter(parsed.pct, parsed.label || 'Upload');
      }
      const line = (time ? ('[' + time + '] ') : '') + msg + pct;
      decryptLog.textContent += (decryptLog.textContent ? '\\n' : '') + line;
      added = true;
    });
    if (added) decryptLog.scrollTop = decryptLog.scrollHeight;
  }

  function applyJobUpdate(data) {
    const job = (data && data.job) || {};
    appendLogLines(job.logs || [], job);
    if (job.meta && job.meta.progressMessage) {
      appendLogLines([{
        at: job.updatedAt,
        phase: job.phase,
        status: job.status,
        message: rewriteBrandedIpaText(job.meta.progressMessage, job),
        // Skip overall % while chunk-uploading — API reports a pinned 99.
        percent: job.meta.uploadPercent != null ? null : job.meta.progressPercent,
        uploadPercent: job.meta.uploadPercent
      }], job);
    } else if (job.meta && job.meta.uploadPercent == null && job.meta.progressPercent != null) {
      monotonicPercent(job.meta.progressPercent);
    }
    // Chunk bar must use upload/chunk % only — never the overall job percent
    // (that was pinning both bars at ~99% while chunks were still mid-upload).
    if (job.meta && job.meta.uploadPercent != null) {
      const parsed = parseChunkProgress(rewriteBrandedIpaText(job.meta.progressMessage || '', job));
      setUploadMeter(job.meta.uploadPercent, parsed.label || 'Upload');
    } else if (job.meta && job.meta.progressMessage) {
      const parsed = parseChunkProgress(rewriteBrandedIpaText(job.meta.progressMessage, job));
      if (parsed.pct != null) setUploadMeter(parsed.pct, parsed.label || 'Upload');
    }
    const phase = job.phase || job.status || '…';
    logLive.textContent = (job.status || 'running') + (phase ? (' · ' + phase) : '');
    updateStages(job);
    if (job.meta) logStageDurations(job.meta);
    if (job.error) {
      appendLogLines([{
        at: job.updatedAt || new Date().toISOString(),
        phase: job.phase,
        status: job.status,
        message: 'Error · ' + job.error
      }]);
    }

    if (job.status === 'completed' && data.downloadPath) {
      const fileName = ipaDownloadName(job);
      downloadBtn.hidden = true;
      downloadBtn.href = data.downloadPath;
      downloadBtn.setAttribute('download', fileName);
      downloadBtn.dataset.fileName = fileName;
      jobReady = true;
      setUploadMeter(100, 'Upload complete');
      monotonicPercent(100);
      updateDock();
      rememberHistory(job, data.downloadPath);
      if (!didAutoDownload) {
        didAutoDownload = true;
        triggerIpaDownload(data.downloadPath, fileName)
          .then(() => {
            appendLogLines([{ at: new Date().toISOString(), message: 'IPA ready — use Download in the dock' }]);
          })
          .catch((err) => {
            appendLogLines([{
              at: new Date().toISOString(),
              message: 'Auto-download failed · ' + (err && err.message ? err.message : err) + ' — tap Download'
            }]);
          });
      }
      logTotalTime('done');
      stopPoll();
    } else if (job.status === 'failed' || job.status === 'cancelled') {
      const explained = explainDecryptFailure(job.error);
      if ((job.phase || '') === 'upload_failed' || /upload/i.test(job.error || '')) {
        showErr('syncErr', explained.advice);
      } else if (job.error) {
        showErr('syncErr', explained.title + ' — ' + explained.advice);
      }
      rememberHistory(job, null);
      logTotalTime(job.status === 'cancelled' ? 'cancelled' : 'failed');
      jobReady = false;
      updateDock();
      stopPoll();
    } else {
      rememberHistory(job, data.downloadPath || null);
      updateDock();
    }
  }

  function renderApps(items) {
    appsEl.hidden = !items.length;
    appsEl.innerHTML = '';
    items.forEach((app) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'app';
      const art = app.artworkUrl512
        ? '<img src="' + String(app.artworkUrl512).replace(/"/g, '') + '" alt="" />'
        : '<div style="width:64px;height:64px;border-radius:14px;background:#222"></div>';
      btn.innerHTML = art
        + '<div><div class="name"></div><div class="meta"></div></div>'
        + '<span class="pill">Open</span>';
      btn.querySelector('.name').textContent = app.trackName || 'App';
      btn.querySelector('.meta').textContent = [
        app.artistName || app.sellerName || null,
        app.version ? ('v' + app.version) : null
      ].filter(Boolean).join(' · ');
      btn.addEventListener('click', () => openApp(app));
      appsEl.appendChild(btn);
    });
  }

  async function openApp(app) {
    selectedApp = app;
    selectedVersion = null;
    versionLocked = false;
    jobId = null;
    jobReady = false;
    didAutoDownload = false;
    downloadBtn.hidden = true;
    downloadBtn.href = '#';
    stopPoll();
    resetLog();
    resetUploadMeter();
    exitRunMode();
    showErr('syncErr', '');
    showErr('versionsErr', '');
    pickedVersionEl.hidden = true;
    versionsEl.hidden = false;
    versionsLabel.hidden = false;
    showDetail();

    $('detailIcon').src = app.artworkUrl512 || '';
    $('detailTitle').textContent = app.trackName || 'App';
    $('detailSeller').textContent = app.sellerName || app.artistName || 'App Store';
    $('detailBundle').textContent = app.bundleId || '';
    $('statVersion').textContent = app.version ? ('v' + app.version) : '—';
    $('statSize').textContent = formatBytes(app.fileSizeBytes);
    $('statUpdated').textContent = formatUpdated(app.currentVersionReleaseDate);
    // Store apps have no download counter — show rating count as activity signal.
    $('statDownloads').textContent = app.userRatingCount != null
      ? Number(app.userRatingCount).toLocaleString()
      : '0';

    const bullets = $('detailBullets');
    bullets.innerHTML = '';
    descriptionBullets(app).forEach((line) => {
      const li = document.createElement('li');
      li.textContent = line;
      bullets.appendChild(li);
    });

    const shots = Array.isArray(app.screenshotUrls) ? app.screenshotUrls : [];
    const shotsEl = $('detailShots');
    shotsEl.innerHTML = '';
    if (shots.length) {
      $('shotsBlock').classList.remove('hidden');
      shots.forEach((url) => {
        const img = document.createElement('img');
        img.src = url;
        img.alt = '';
        img.loading = 'lazy';
        shotsEl.appendChild(img);
      });
    } else {
      $('shotsBlock').classList.add('hidden');
    }

    versionsEl.innerHTML = '<p class="hint">Loading versions…</p>';
    versionsEl.classList.remove('many');
    versionsLabel.textContent = 'Versions';
    try {
      // Prefer a full lookup so screenshots/size land even if search was thin.
      if ((!shots.length || !app.fileSizeBytes) && !app._enriched) {
        try {
          const looked = await api('/v1/store/lookup?id=' + encodeURIComponent(app.trackId));
          if (looked && looked.app) {
            selectedApp = Object.assign({}, app, looked.app, { _enriched: true });
            return openApp(selectedApp);
          }
        } catch (_) {}
      }
      const data = await api('/v1/store/versions?id=' + encodeURIComponent(app.trackId));
      versionsCache = (data.versions || []).filter((v) => v && (v.versionId || v.versionString));
      // Only keep rows we can actually decrypt (need App Store evid).
      const withEvid = versionsCache.filter((v) => v.versionId);
      if (withEvid.length) versionsCache = withEvid;
      if (!versionsCache.length) {
        showErr('versionsErr', 'No App Store evid found for this app — try again in a moment');
        versionsEl.innerHTML = '<p class="hint">Version history returned no evid — cannot decrypt yet.</p>';
        updateDock();
        return;
      }
      versionsEl.innerHTML = '';
      versionsEl.classList.toggle('many', versionsCache.length > 5);
      versionsLabel.textContent = versionsCache.length + ' Versions Available'
        + (versionsCache.length > 5 ? ' · scroll for more' : '');
      selectedVersion = null;
      versionsCache.forEach((v, idx) => {
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'ver';
        btn.innerHTML = '<span class="dot" aria-hidden="true"></span>'
          + '<div><div class="name"></div><div class="meta"></div></div>'
          + '<span class="pill">' + (v.isCurrent || idx === 0 ? 'Current' : 'Pick') + '</span>';
        btn.querySelector('.name').textContent = 'v' + (v.versionString || (v.versionId || ''));
        btn.querySelector('.meta').textContent = [
          v.releaseDate ? formatUpdated(v.releaseDate) : null,
          v.versionId ? ('evid ' + v.versionId) : 'no evid'
        ].filter(Boolean).join(' · ') || 'App Store build';
        btn.addEventListener('click', () => pickVersion(v, btn));
        versionsEl.appendChild(btn);
      });
      // Auto-lock the current/first evid-backed version so Decrypt is one tap.
      const auto = versionsCache.find((v) => v.isCurrent && v.versionId) || versionsCache[0];
      if (auto && auto.versionId) {
        const firstBtn = versionsEl.querySelector('button.ver');
        if (firstBtn) pickVersion(auto, firstBtn);
      }
      updateDock();
    } catch (err) {
      showErr('versionsErr', err.message || 'Could not load versions');
      versionsEl.innerHTML = '';
      updateDock();
    }
  }

  async function doSearch() {
    const q = $('query').value.trim();
    showErr('searchErr', '');
    appsEl.hidden = true;
    appsEl.innerHTML = '';
    if (!q) return;
    $('searchBtn').disabled = true;
    try {
      const data = await api('/v1/store/search?q=' + encodeURIComponent(q));
      const items = data.items || (data.app ? [data.app] : []);
      if (!items.length) {
        showErr('searchErr', 'No apps found');
        return;
      }
      showBrowse();
      renderApps(items);
      // Direct URL / single hit → open detail immediately.
      if (data.resolved || items.length === 1) {
        await openApp(items[0]);
      }
    } catch (err) {
      showErr('searchErr', err.message || 'Lookup failed');
    } finally {
      $('searchBtn').disabled = false;
    }
  }

  function stopPoll() {
    if (pollTimer) clearInterval(pollTimer);
    pollTimer = null;
    if (logSource) {
      try { logSource.close(); } catch (_) {}
      logSource = null;
    }
    if (logLive.textContent.indexOf('completed') === -1
        && logLive.textContent.indexOf('failed') === -1
        && logLive.textContent.indexOf('cancelled') === -1) {
      logLive.textContent = 'idle';
    }
  }

  async function pollJob() {
    if (!jobId) return;
    try {
      const data = await api('/v1/web/decrypt/' + encodeURIComponent(jobId));
      applyJobUpdate(data);
    } catch (err) {
      appendLogLines([{ at: new Date().toISOString(), message: 'Poll error · ' + (err.message || 'failed') }]);
    }
  }

  function startLogStream(id) {
    stopPoll();
    logLive.textContent = 'live';
    if (typeof EventSource !== 'undefined') {
      try {
        logSource = new EventSource('/v1/web/decrypt/' + encodeURIComponent(id) + '/stream');
        logSource.onmessage = (ev) => {
          try {
            const data = JSON.parse(ev.data || '{}');
            applyJobUpdate(data);
          } catch (_) {}
        };
        logSource.onerror = () => {
          // Fall back to polling if SSE drops (proxies sometimes buffer/kill it).
          if (logSource) {
            try { logSource.close(); } catch (_) {}
            logSource = null;
          }
          if (!pollTimer) pollTimer = setInterval(pollJob, 1200);
        };
        return;
      } catch (_) {}
    }
    pollTimer = setInterval(pollJob, 1200);
    pollJob();
  }

  async function callPhone() {
    showErr('syncErr', '');
    downloadBtn.hidden = true;
    downloadBtn.href = '#';
    jobReady = false;
    didAutoDownload = false;
    resetLog();
    resetUploadMeter();
    stopPoll();
    if (!selectedApp) {
      showErr('syncErr', 'Pick an app first');
      return;
    }
    if (!selectedVersion || !versionLocked) {
      showErr('syncErr', 'Pick a version first');
      appendLogLines([{ at: new Date().toISOString(), message: 'Pick a version to lock it, then tap Decrypt' }]);
      showVersionsList();
      return;
    }
    const code = OWNER_WORKER_CODE;
    const versionString = (selectedVersion && selectedVersion.versionString)
      || selectedApp.version
      || null;
    const versionId = (selectedVersion && selectedVersion.versionId)
      ? String(selectedVersion.versionId)
      : null;
    if (!versionId) {
      showErr('syncErr', 'Pick a version with an App Store evid before decrypting');
      appendLogLines([{ at: new Date().toISOString(), message: 'Missing version evid — pick a version row first' }]);
      showVersionsList();
      return;
    }
    hideVersionsList();
    dockDecrypt.disabled = true;
    dockDownload.disabled = true;
    enterRunMode();
    updateDock();
    decryptStartedAt = Date.now();
    didLogTotalTime = false;
    didLogStageDurations = false;
    updateStages(isIpalore
      ? { status: 'preparing', phase: 'downloading', meta: { progressPercent: 2 } }
      : { status: 'pending', phase: 'queued', meta: { progressPercent: 2 } });
    appendLogLines([{
      at: new Date().toISOString(),
      message: 'Queuing decrypt · v' + (versionString || '?') + ' · evid ' + versionId
    }]);
    try {
      const body = {
        code,
        adamId: selectedApp.trackId,
        bundleId: selectedApp.bundleId,
        trackName: selectedApp.trackName,
        artworkUrl: selectedApp.artworkUrl512,
        versionString,
        versionId
      };
      const data = await api('/v1/web/decrypt', {
        method: 'POST',
        body: JSON.stringify(body)
      });
      jobId = data.job && data.job.id;
      appendLogLines((data.job && data.job.logs) || []);
      appendLogLines([{
        at: new Date().toISOString(),
        message: 'Queued · ' + jobId + ' · v' + (versionString || '?') + ' · evid ' + versionId + ' — VPS is downloading the package'
      }]);
      updateStages((data && data.job) || { status: 'pending', phase: 'queued', meta: { progressPercent: 4 } });
      startLogStream(jobId);
      updateDock();
    } catch (err) {
      jobId = null;
      showErr('syncErr', err.message || 'Could not queue decrypt');
      appendLogLines([{ at: new Date().toISOString(), message: err.message || 'Could not queue decrypt' }]);
      updateStages({ status: 'failed', phase: 'failed', error: err.message || 'Could not queue decrypt' });
      logTotalTime('failed');
      updateDock();
    }
  }

  $('searchBtn').addEventListener('click', doSearch);
  $('query').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') doSearch();
  });
  backBtn.addEventListener('click', () => {
    if (runMode) {
      if (jobId && !jobReady) {
        // Stay on the job — just reveal app detail again without cancelling.
        exitRunMode();
        return;
      }
      exitRunMode();
      return;
    }
    showBrowse();
    if (appsEl.children.length) appsEl.hidden = false;
  });
  $('changeVersionBtn').addEventListener('click', () => {
    if (jobId && !jobReady) {
      showErr('syncErr', 'Wait for the current decrypt to finish before changing version');
      return;
    }
    jobId = null;
    jobReady = false;
    downloadBtn.hidden = true;
    downloadBtn.href = '#';
    resetLog();
    resetUploadMeter();
    exitRunMode();
    showVersionsList();
  });
  logToggle.addEventListener('click', () => {
    const open = logToggle.getAttribute('aria-expanded') !== 'true';
    setLogOpen(open);
  });
  const logCopyBtn = $('logCopyBtn');
  if (logCopyBtn) logCopyBtn.addEventListener('click', () => { copyRedactedLogs(); });
  dockDecrypt.addEventListener('click', () => {
    if (jobReady) return;
    if (jobId && !jobReady) {
      enterRunMode();
      return;
    }
    callPhone();
  });
  dockDownload.addEventListener('click', () => {
    if (!jobReady || !downloadBtn.href || downloadBtn.href === '#') return;
    const href = downloadBtn.getAttribute('href') || downloadBtn.href;
    const name = downloadBtn.dataset.fileName || downloadBtn.getAttribute('download') || 'decrypted.ipa';
    dockDownload.disabled = true;
    triggerIpaDownload(href, name)
      .catch((err) => {
        showErr('syncErr', err && err.message ? err.message : 'Download failed');
        appendLogLines([{
          at: new Date().toISOString(),
          message: 'Download failed · ' + (err && err.message ? err.message : err)
        }]);
      })
      .finally(() => {
        dockDownload.disabled = false;
        updateDock();
      });
  });
  updateDock();
  refreshHistoryFromServer();

  // Deep-link from Decrypt.team landing: /decrypt?id=<adamId> or ?q=<name>
  // Always resolve the app and open detail — never leave the user on the search screen with a raw id.
  (async function bootFromQuery() {
    try {
      const params = new URLSearchParams(window.location.search || '');
      const id = (params.get('id') || params.get('adamId') || '').trim();
      const q = (params.get('q') || params.get('query') || '').trim();
      if (id) {
        $('query').value = id;
        showErr('searchErr', '');
        $('searchBtn').disabled = true;
        try {
          let app = { trackId: id, trackName: 'App', artworkUrl512: '', version: '' };
          try {
            const looked = await api('/v1/store/lookup?id=' + encodeURIComponent(id));
            if (looked && looked.app) app = Object.assign({}, app, looked.app, { trackId: looked.app.trackId || id });
          } catch (_) {
            // Fall through — openApp still loads versions for the adam id.
          }
          await openApp(app);
        } catch (err) {
          showBrowse();
          showErr('searchErr', (err && err.message) || 'Could not open that app');
        } finally {
          $('searchBtn').disabled = false;
        }
        return;
      }
      if (q) {
        $('query').value = q;
        await doSearch();
      }
    } catch (_) {}
  })();
})();
  </script>
</body>
</html>`;
}

module.exports = { render };
