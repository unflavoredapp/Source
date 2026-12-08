'use strict';

const { styles: landingStyles } = require('./css');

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
  border: 1px solid var(--line);
  border-radius: 20px;
  background: #121214;
  padding: 22px 18px 18px;
  display: grid;
  gap: 16px;
  justify-items: center;
  text-align: center;
}
.decrypt .run-hero {
  display: grid;
  justify-items: center;
  gap: 10px;
  width: 100%;
}
.decrypt .run-hero img {
  width: 88px;
  height: 88px;
  border-radius: 22px;
  object-fit: cover;
  background: #1c1c1f;
}
.decrypt .run-hero h2 {
  margin: 0;
  font-size: 1.18rem;
  font-weight: 700;
  letter-spacing: -0.02em;
  line-height: 1.25;
  max-width: 28ch;
}
.decrypt .run-hero .meta {
  margin: 0;
  color: var(--muted);
  font-size: 0.88rem;
  line-height: 1.35;
}
.decrypt .run-phase {
  display: grid;
  justify-items: center;
  gap: 6px;
}
.decrypt .run-phase .lock {
  width: 28px;
  height: 28px;
  color: var(--ink);
  opacity: 0.9;
}
.decrypt .run-phase .label {
  margin: 0;
  font-size: 1.02rem;
  font-weight: 650;
  letter-spacing: -0.01em;
}
.decrypt .run-progress {
  width: 100%;
  text-align: left;
}
.decrypt .run-progress .row {
  display: flex;
  justify-content: space-between;
  gap: 10px;
  align-items: baseline;
  margin-bottom: 8px;
}
.decrypt .run-progress .k {
  color: var(--muted);
  font-size: 0.78rem;
  font-weight: 650;
  letter-spacing: 0.04em;
  text-transform: uppercase;
}
.decrypt .run-progress .big {
  color: var(--accent);
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.95rem;
  font-weight: 700;
}
.decrypt .run-progress .track {
  height: 5px;
  border-radius: 999px;
  background: rgba(255,255,255,0.08);
  overflow: hidden;
}
.decrypt .run-progress .fill {
  height: 100%;
  width: 0%;
  border-radius: inherit;
  background: var(--accent);
  /* Width is tweened in JS so it can keep flowing between phone progress batches. */
}
.decrypt .run-progress .file {
  margin: 8px 0 0;
  color: var(--muted);
  font-size: 0.72rem;
  line-height: 1.35;
  word-break: break-word;
}
.decrypt .run-view .stages-panel {
  margin: 0;
  width: 100%;
  border: 0;
  background: transparent;
  padding: 0;
  border-radius: 0;
}
.decrypt .run-view .stages-panel .stages-head,
.decrypt .run-view .stages-panel .stages-track {
  display: none;
}
.decrypt .run-view .stages-list {
  --stage-rail: rgba(255,255,255,0.12);
  --stage-rail-done: color-mix(in srgb, var(--accent) 72%, #fff 8%);
  position: relative;
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 0;
  align-items: start;
  padding: 2px 2px 0;
}
.decrypt .run-view .stages-list::before {
  content: "";
  position: absolute;
  left: 12.5%;
  right: 12.5%;
  top: 13px;
  height: 2px;
  border-radius: 999px;
  background: var(--stage-rail);
  z-index: 0;
  pointer-events: none;
}
.decrypt .run-view .stages-list::after {
  content: "";
  position: absolute;
  left: 12.5%;
  top: 13px;
  height: 2px;
  width: var(--stage-progress, 0%);
  border-radius: 999px;
  background: var(--stage-rail-done);
  z-index: 0;
  pointer-events: none;
  transition: width 320ms ease;
}
.decrypt .run-view .stages-list li {
  position: relative;
  z-index: 1;
  display: grid;
  justify-items: center;
  gap: 9px;
  text-align: center;
  font-size: 0.7rem;
  line-height: 1.2;
  color: rgba(255,255,255,0.38);
  font-weight: 600;
  letter-spacing: 0.01em;
}
.decrypt .run-view .stages-list li .mark {
  margin: 0;
  width: 26px;
  height: 26px;
  border-width: 2px;
  border-color: rgba(255,255,255,0.18);
  background: #121214;
  color: transparent;
  font-size: 0;
  box-shadow: none;
  transition: border-color 180ms ease, background 180ms ease, box-shadow 180ms ease, color 180ms ease;
}
.decrypt .run-view .stages-list li .mark::after {
  content: none;
  animation: none;
}
.decrypt .run-view .stages-list li span:last-child {
  max-width: 10ch;
}
.decrypt .run-view .stages-list li.active {
  color: var(--ink);
  font-weight: 700;
}
.decrypt .run-view .stages-list li.active .mark {
  border-color: var(--accent);
  background: color-mix(in srgb, var(--accent) 16%, #121214);
  box-shadow: 0 0 0 4px color-mix(in srgb, var(--accent) 18%, transparent);
  color: transparent;
}
.decrypt .run-view .stages-list li.active .mark::after {
  content: "";
  width: 8px;
  height: 8px;
  border-radius: 999px;
  background: var(--accent);
  animation: stage-pulse 1s ease-in-out infinite;
}
.decrypt .run-view .stages-list li.done {
  color: var(--ink);
  font-weight: 650;
}
.decrypt .run-view .stages-list li.done .mark {
  border-color: var(--accent);
  background: var(--accent);
  color: #111;
  box-shadow: none;
  font-size: 0.78rem;
  font-weight: 800;
  line-height: 1;
}
.decrypt .run-view .stages-list li.done .mark::after {
  content: none;
  animation: none;
}
.decrypt .run-view .stages-list li.failed {
  color: #ff8f8f;
  font-weight: 700;
}
.decrypt .run-view .stages-list li.failed .mark {
  border-color: #ff8f8f;
  background: color-mix(in srgb, #ff8f8f 18%, #121214);
  color: #ff8f8f;
  font-size: 0.85rem;
  font-weight: 800;
  box-shadow: 0 0 0 4px color-mix(in srgb, #ff8f8f 16%, transparent);
}
.decrypt .run-view .stages-list li.failed .mark::after {
  content: none;
  animation: none;
}
.decrypt .run-view .stages-note {
  margin: 14px 0 0;
  text-align: center;
  font-size: 0.78rem;
}
.decrypt .run-view .upload-meter {
  display: none !important;
}
.decrypt .run-advanced {
  border: 1px solid var(--line);
  border-radius: 16px;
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
  justify-content: space-between;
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
  text-align: right;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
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
  const decryptTeam = opts.decryptTeam === true;
  const pageTitle = decryptTeam ? 'Decrypt · Decrypt.team' : 'Decrypt · AirShare.lol';
  const brandHtml = decryptTeam
    ? 'Decrypt<span>.team</span>'
    : 'Air<span>Share</span>.lol';
  const editionLabel = decryptTeam ? 'Decrypt.team edition' : 'AirShare edition';
  const themeColor = decryptTeam ? '#000000' : '#0a0a0b';
  const teamBlack = decryptTeam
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
    : MARK_SVG;
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, interactive-widget=resizes-content" />
  <title>${pageTitle}</title>
  <meta name="description" content="Search any App Store app, open its detail page, decrypt on your phone, and download the IPA." />
  <meta name="theme-color" content="${themeColor}" />
  ${decryptTeam ? '<link rel="icon" type="image/png" href="/assets/decrypt-team-favicon.png?v=8" />' : ''}
  <link rel="preconnect" href="https://fonts.googleapis.com" />
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
  <link href="https://fonts.googleapis.com/css2?family=Bebas+Neue&amp;family=IBM+Plex+Sans:wght@400;500;600;700&amp;display=swap" rel="stylesheet" />
  <style>${pageStyles}${teamBlack}</style>
</head>
<body>
  <main class="decrypt${decryptTeam ? ' team-browse' : ''}" id="decryptMain">
    <div class="top">
      <div class="mark">${markHtml}</div>
      <div class="brand">${brandHtml}</div>
    </div>

    <section id="browseView">
      ${decryptTeam ? `
      <header class="team-hero">
        <img src="/assets/decrypt-team-logo.png?v=8" width="320" height="320" alt="Decrypt.team" />
        <p>Search any App Store app — decrypt from the web. No Apple ID on the site.</p>
      </header>` : ''}
      <div class="search-panel">
        <label for="query">Find an app</label>
        <div class="row">
          <input id="query" type="search" placeholder="${decryptTeam ? 'Search App Store apps' : 'App name or App Store URL'}" autocomplete="off" />
          <button class="btn" id="searchBtn" type="button">Search</button>
        </div>
        <p class="hint">${decryptTeam
    ? 'Tap an app for versions and decrypt.'
    : 'Shows matching apps — tap one for the full detail page, versions, and decrypt.'}</p>
        <div id="searchErr" class="err" hidden></div>
      </div>
      <div id="apps" class="apps" hidden></div>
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
          <div class="run-card">
            <div class="run-hero">
              <img id="runIcon" alt="" />
              <h2 id="runTitle"></h2>
              <p class="meta" id="runMeta"></p>
            </div>
            <div class="run-phase">
              <svg class="lock" viewBox="0 0 24 24" fill="none" aria-hidden="true">
                <rect x="5" y="11" width="14" height="10" rx="2" stroke="currentColor" stroke-width="2"/>
                <path d="M8 11V8a4 4 0 0 1 8 0" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
                <circle cx="12" cy="16" r="1.5" fill="currentColor"/>
              </svg>
              <p class="label" id="runPhaseLabel">Preparing</p>
            </div>
            <div class="run-progress">
              <div class="row">
                <span class="k">Progress</span>
                <span class="big" id="runPct">~0%</span>
              </div>
              <div class="track"><div class="fill" id="runFill"></div></div>
              <p class="file" id="runFile"></p>
            </div>
            <div class="stages-panel" id="stagesPanel" hidden>
              <div class="stages-head">
                <span class="stages-title">Steps</span>
                <span class="stages-pct" id="stagesPct">~0%</span>
              </div>
              <div class="stages-track"><div class="stages-fill" id="stagesFill"></div></div>
              <ul class="stages-list" id="stagesList">
                <li data-stage="prepare"><span class="mark" aria-hidden="true"></span><span>Prepare</span></li>
                <li data-stage="decrypt"><span class="mark" aria-hidden="true"></span><span>Decrypt</span></li>
                <li data-stage="pack"><span class="mark" aria-hidden="true"></span><span>Repackage</span></li>
                <li data-stage="verify"><span class="mark" aria-hidden="true"></span><span>Verify</span></li>
              </ul>
              <p class="stages-note" id="stagesNote">You can leave this page — packaging finishes on the phone.</p>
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
                <span class="live" id="logLive">idle</span>
              </div>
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
          <div class="powered" id="dockPowered">Powered by Decrypt.Team</div>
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
  const decryptLog = $('decryptLog');
  const logLive = $('logLive');
  const stagesPanel = $('stagesPanel');
  const stagesList = $('stagesList');
  const stagesPct = $('stagesPct');
  const stagesFill = $('stagesFill');
  const stagesNote = $('stagesNote');
  const runView = $('runView');
  const runIcon = $('runIcon');
  const runTitle = $('runTitle');
  const runMeta = $('runMeta');
  const runPct = $('runPct');
  const runFill = $('runFill');
  const runPhaseLabel = $('runPhaseLabel');
  const runFile = $('runFile');
  const logToggle = $('logToggle');
  const backBtn = $('backBtn');
  const uploadMeter = $('uploadMeter');
  const uploadMeterFill = $('uploadMeterFill');
  const uploadMeterPct = $('uploadMeterPct');
  const uploadMeterLabel = $('uploadMeterLabel');
  // Fixed phone AS License for this site — no UI prompt.
  const HARDCODED_AS_CODE = 'AS-A914F-5A4-51';
  const STAGE_ORDER = ['prepare', 'decrypt', 'pack', 'verify'];
  const STAGE_LABELS = {
    prepare: 'Prepare package',
    decrypt: 'Decrypt binary',
    pack: 'Repackage',
    verify: 'Verify output'
  };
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
  const STAGE_SOFT_CAP = { prepare: 11, decrypt: 96, pack: 99.2, verify: 100 };

  function showErr(id, msg) {
    const el = $(id);
    if (!msg) { el.hidden = true; el.textContent = ''; return; }
    el.hidden = false;
    el.textContent = msg;
  }
  dockPowered.textContent = 'Powered by Decrypt.Team';

  function setUploadMeter(pct, label) {
    if (pct == null || !Number.isFinite(Number(pct))) {
      uploadMeter.hidden = true;
      return;
    }
    let n = Math.max(0, Math.min(100, Math.round(Number(pct))));
    if (lastUploadPercent >= 0) n = Math.max(lastUploadPercent, n);
    lastUploadPercent = n;
    uploadMeter.hidden = false;
    uploadMeterLabel.textContent = label || 'Upload';
    uploadMeterPct.textContent = n + '%';
    uploadMeterFill.style.width = n + '%';
  }

  function resetUploadMeter() {
    lastUploadPercent = -1;
    uploadMeter.hidden = true;
    uploadMeterFill.style.width = '0%';
    uploadMeterPct.textContent = '0%';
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

  function enterRunMode() {
    runMode = true;
    detailView.classList.add('detailView-run');
    runView.classList.remove('hidden');
    setLogOpen(false);
    const app = selectedApp || {};
    const ver = selectedVersion || {};
    runIcon.src = app.artworkUrl512 || $('detailIcon').src || '';
    runTitle.textContent = app.trackName || $('detailTitle').textContent || 'App';
    runMeta.textContent = [
      ver.versionString ? ('v' + ver.versionString) : (app.version ? ('v' + app.version) : null),
      formatBytes(app.fileSizeBytes)
    ].filter(Boolean).join(' · ');
    resetProgressTween();
    runPhaseLabel.textContent = 'Prepare package';
    if (runFile) {
      runFile.textContent = [
        app.bundleId || null,
        ver.versionId ? ('evid ' + ver.versionId) : null
      ].filter(Boolean).join(' · ');
    }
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
    if (runPct) runPct.textContent = '~' + label + '%';
    if (runFill) runFill.style.width = shown.toFixed(2) + '%';
    if (stagesPct) stagesPct.textContent = '~' + label + '%';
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
    targetPct = Math.max(targetPct, n);
    lastShownPercent = Math.max(lastShownPercent, Math.round(targetPct));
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
        'Decrypt on your AirShare phone',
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
    if (isDecryptTeam) document.getElementById('decryptMain')?.classList.add('team-browse');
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
    stagesActive = 'prepare';
    decryptLog.textContent = '';
    logPanel.hidden = true;
    logLive.textContent = 'idle';
    resetStages();
    resetProgressTween();
    if (runPhaseLabel) runPhaseLabel.textContent = 'Prepare package';
    if (runFile) runFile.textContent = '';
  }

  function setStageRailProgress(doneCount, total, failed) {
    if (!stagesList) return;
    const n = Math.max(1, total || STAGE_ORDER.length);
    const capped = Math.max(0, Math.min(n, doneCount || 0));
    // Rail fills from first mark center toward the last completed / active mark.
    const pct = failed
      ? ((Math.max(0, capped) / (n - 1)) * 100)
      : (capped <= 0 ? 0 : ((capped - 1) / (n - 1)) * 100);
    stagesList.style.setProperty('--stage-progress', Math.max(0, Math.min(100, pct)).toFixed(2) + '%');
  }

  function resetStages() {
    stagesPanel.hidden = true;
    stagesPct.textContent = '~0%';
    stagesFill.style.width = '0%';
    stagesNote.textContent = 'Phone worker is handling this job.';
    setStageRailProgress(0, STAGE_ORDER.length, false);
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
    if (status === 'completed') return 3;
    if (status === 'failed' || status === 'cancelled' || phase === 'failed' || phase === 'upload_failed') {
      if (phase === 'upload_failed' || /upload|repack|pack/.test(phase + ' ' + msg)) return 2;
      if (/decrypt|fairplay|binary|extract|sinf/.test(phase + ' ' + msg)) return 1;
      return Math.max(0, STAGE_ORDER.indexOf(stagesActive));
    }
    if (phase === 'uploading' || phase === 'pack' || /upload|repack|pack/.test(msg)) return 2;
    if (phase === 'decrypting' || /decrypt|extract|sinf|fairplay|binary|\\[decrypted\\]/.test(msg)) return 1;
    // Queue + App Store download both count as prepare.
    if (
      status === 'pending' || status === 'claimed'
      || phase === 'queued' || phase === 'claimed' || phase === 'downloading'
      || /fetch|download|store|queue|claim/.test(msg)
    ) return 0;
    return Math.max(0, STAGE_ORDER.indexOf(stagesActive));
  }

  function updateStages(job) {
    if (!job) return;
    stagesPanel.hidden = false;
    const failed = ['failed', 'cancelled'].includes(String(job.status || '').toLowerCase())
      || ['failed', 'upload_failed'].includes(String(job.phase || '').toLowerCase());
    const idx = stageIndexFromJob(job);
    stagesActive = STAGE_ORDER[idx] || 'prepare';
    let pct = lastShownPercent >= 0 ? lastShownPercent : 0;
    if (job.meta && job.meta.progressPercent != null && Number.isFinite(Number(job.meta.progressPercent))) {
      pct = Math.max(pct, Math.round(Number(job.meta.progressPercent)));
    }
    if (String(job.status || '') === 'completed') pct = 100;
    else if (idx === 0) pct = Math.max(pct, 4);
    else if (idx === 1) pct = Math.max(pct, 12);
    else if (idx === 2) pct = Math.max(pct, 99);
    pct = Math.max(0, Math.min(100, pct));
    setProgressTarget(pct, {
      done: String(job.status || '') === 'completed',
      stop: failed
    });
    if (runPhaseLabel) {
      if (failed) runPhaseLabel.textContent = 'Failed';
      else if (String(job.status || '') === 'completed') runPhaseLabel.textContent = 'Verify output';
      else runPhaseLabel.textContent = STAGE_LABELS[stagesActive] || 'Working';
    }
    if (runFile) {
      const bits = [];
      if (job.id) bits.push(String(job.id));
      if (job.meta && job.meta.fileName) bits.push(String(job.meta.fileName));
      else if (job.meta && (job.meta.trackName || job.meta.versionString)) {
        bits.push([job.meta.trackName, job.meta.versionString].filter(Boolean).join('_') + '.ipa');
      }
      if (bits.length) runFile.textContent = bits.join(' · ');
    }

    const completed = !failed && String(job.status || '') === 'completed';
    let doneCount = 0;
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
        if (mark) mark.textContent = '×';
        doneCount = i;
      } else if (i < idx || (completed && i <= idx)) {
        li.classList.add('done');
        if (mark) mark.textContent = '✓';
        doneCount = Math.max(doneCount, i + 1);
      } else if (!failed && i === idx) {
        li.classList.add('active');
        li.setAttribute('aria-current', 'step');
        doneCount = Math.max(doneCount, i + 1);
      }
    });
    if (completed) doneCount = STAGE_ORDER.length;
    setStageRailProgress(doneCount, STAGE_ORDER.length, failed);

    if (failed) {
      stagesNote.textContent = job.error
        ? ('Stopped · ' + job.error)
        : 'Stopped before this stage finished. Open the technical log.';
    } else if (completed) {
      stagesNote.textContent = 'IPA ready — use Download in the dock.';
    } else if (idx >= 3) {
      stagesNote.textContent = 'Decrypt finished on the phone — uploading the IPA now.';
    } else {
      stagesNote.textContent = 'Phone worker is handling this job.';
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

  function appendLogLines(logs) {
    if (!Array.isArray(logs) || !logs.length) return;
    logPanel.hidden = false;
    let added = false;
    logs.forEach((row) => {
      if (!row) return;
      const msg = row.message || row.error || [row.phase, row.status].filter(Boolean).join(' · ');
      if (!msg) return;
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
      if (row.uploadPercent != null) setUploadMeter(row.uploadPercent, 'Upload');
      const line = (time ? ('[' + time + '] ') : '') + msg + pct;
      decryptLog.textContent += (decryptLog.textContent ? '\\n' : '') + line;
      added = true;
    });
    if (added) decryptLog.scrollTop = decryptLog.scrollHeight;
  }

  function applyJobUpdate(data) {
    const job = (data && data.job) || {};
    appendLogLines(job.logs || []);
    if (job.meta && job.meta.progressMessage) {
      appendLogLines([{
        at: job.updatedAt,
        phase: job.phase,
        status: job.status,
        message: job.meta.progressMessage,
        percent: job.meta.progressPercent,
        uploadPercent: job.meta.uploadPercent
      }]);
    } else if (job.meta && job.meta.progressPercent != null) {
      monotonicPercent(job.meta.progressPercent);
    }
    if (job.meta && job.meta.uploadPercent != null) {
      setUploadMeter(job.meta.uploadPercent, 'Upload');
    } else if ((job.phase || '') === 'uploading' && job.meta && job.meta.progressPercent != null) {
      setUploadMeter(job.meta.progressPercent, 'Upload');
    }
    const phase = job.phase || job.status || '…';
    logLive.textContent = (job.status || 'running') + (phase ? (' · ' + phase) : '');
    updateStages(job);
    if (job.error) {
      appendLogLines([{
        at: job.updatedAt || new Date().toISOString(),
        phase: job.phase,
        status: job.status,
        message: 'Error · ' + job.error
      }]);
    }

    if (job.status === 'completed' && data.downloadPath) {
      const fileName = (job.meta && job.meta.fileName) || 'decrypted.ipa';
      downloadBtn.hidden = true;
      downloadBtn.href = data.downloadPath;
      downloadBtn.setAttribute('download', fileName);
      jobReady = true;
      setUploadMeter(100, 'Upload complete');
      monotonicPercent(100);
      updateDock();
      if (!didAutoDownload) {
        didAutoDownload = true;
        const a = document.createElement('a');
        a.href = data.downloadPath;
        a.setAttribute('download', fileName);
        a.rel = 'noopener';
        document.body.appendChild(a);
        a.click();
        a.remove();
        appendLogLines([{ at: new Date().toISOString(), message: 'IPA ready — use Download in the dock' }]);
      }
      logTotalTime('done');
      stopPoll();
    } else if (job.status === 'failed' || job.status === 'cancelled') {
      if ((job.phase || '') === 'upload_failed' || /upload/i.test(job.error || '')) {
        showErr('syncErr', 'Phone decrypted the app but the IPA upload failed. Keep AirShare open on Wi‑Fi and tap Decrypt again.');
      }
      logTotalTime(job.status === 'cancelled' ? 'cancelled' : 'failed');
      jobReady = false;
      updateDock();
      stopPoll();
    } else {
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
    const code = HARDCODED_AS_CODE;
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
    updateStages({ status: 'pending', phase: 'queued', meta: { progressPercent: 2 } });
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
        message: 'Queued · ' + jobId + ' · v' + (versionString || '?') + ' · evid ' + versionId + ' — waiting for phone to claim'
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
    downloadBtn.click();
  });
  updateDock();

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
