/**
 * Original Depthkeep grit atlas — CMZ-inspired noisy tops / sides.
 * Procedural only; no ripped CastleMiner assets.
 */
import * as THREE from "three";
import { BLOCKS } from "./blocks.js";

export const TILE = 32;
export const ATLAS_COLS = 16;
export const ATLAS_ROWS = 8;

let _atlas = null;
let _lootTop = null;
/** style name -> { top, side, bottom } tile indices (grayscale patterns, tinted in mesh) */
const STYLE_TILES = new Map();
/** legacy per-block overrides (loot) */
const TILE_MAP = new Map();

function hash(n) {
  const x = Math.sin(n * 127.1) * 43758.5453;
  return x - Math.floor(x);
}

function hexToRgb(hex) {
  return [(hex >> 16) & 255, (hex >> 8) & 255, hex & 255];
}

function mix(a, b, t) {
  return (a + (b - a) * t) | 0;
}

function clampByte(v) {
  return Math.min(255, Math.max(0, v | 0));
}

function setPx(data, x, y, w, r, g, b, a = 255) {
  const i = (y * w + x) * 4;
  data[i] = r;
  data[i + 1] = g;
  data[i + 2] = b;
  data[i + 3] = a;
}

function shadeRgb(r, g, b, t) {
  return [
    clampByte(r + t * 255),
    clampByte(g + t * 255),
    clampByte(b + t * 255),
  ];
}

/** Fill a tile with CMZ-like grit: base noise + speckles + edge darkening. */
function paintGrit(data, ox, oy, w, baseHex, opts = {}) {
  const [br, bg, bb] = hexToRgb(baseHex);
  const contrast = opts.contrast ?? 0.22;
  const speck = opts.speck ?? 0.12;
  const veins = opts.veins ?? false;
  const stripe = opts.stripe ?? false;
  const seed = opts.seed ?? 1;

  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const n =
        hash(x * 12.9898 + y * 78.233 + seed * 4.1) * 0.55 +
        hash((x >> 1) * 4.1 + (y >> 1) * 9.7 + seed) * 0.3 +
        hash((x >> 2) + (y >> 2) * 17 + seed * 3) * 0.15;
      let t = (n - 0.5) * 2 * contrast;
      if (stripe) {
        const band = Math.sin((y + seed) * 0.9) * 0.08;
        t += band;
      }
      if (veins && hash(x * 3.1 + y * 7.7 + seed) > 0.82) {
        t -= 0.18;
      }
      const edge = Math.min(x, y, TILE - 1 - x, TILE - 1 - y);
      if (edge === 0) t -= 0.12;
      else if (edge === 1) t -= 0.05;

      let r = mix(0, 255, Math.min(1, Math.max(0, br / 255 + t)));
      let g = mix(0, 255, Math.min(1, Math.max(0, bg / 255 + t)));
      let b = mix(0, 255, Math.min(1, Math.max(0, bb / 255 + t)));

      if (hash(x * 19 + y * 31 + seed * 2) < speck) {
        const s = hash(x + y * 99 + seed) > 0.5 ? 40 : -35;
        r = clampByte(r + s);
        g = clampByte(g + s);
        b = clampByte(b + s);
      }
      setPx(data, ox + x, oy + y, w, r, g, b);
    }
  }
}

/** Grass top: green grit with dirt flecks like worn turf. */
function paintGrassTop(data, ox, oy, w) {
  paintGrit(data, ox, oy, w, 0x4f7a45, { contrast: 0.28, speck: 0.18, seed: 11 });
  for (let i = 0; i < 28; i++) {
    const x = (hash(i * 3.7 + 2) * TILE) | 0;
    const y = (hash(i * 8.1 + 5) * TILE) | 0;
    const [dr, dg, db] = hexToRgb(0x6b4a2e);
    setPx(data, ox + x, oy + y, w, dr, dg, db);
    if (x + 1 < TILE) setPx(data, ox + x + 1, oy + y, w, dr, dg, db);
  }
}

/** Dirt with packed clumps. */
function paintDirt(data, ox, oy, w, baseHex, seed) {
  paintGrit(data, ox, oy, w, baseHex, { contrast: 0.26, speck: 0.2, seed });
  for (let i = 0; i < 18; i++) {
    const x = 2 + ((hash(i * 4.2 + seed) * (TILE - 6)) | 0);
    const y = 2 + ((hash(i * 7.7 + seed) * (TILE - 6)) | 0);
    const [pr, pg, pb] = shadeRgb(...hexToRgb(baseHex), hash(i + seed) > 0.5 ? 0.12 : -0.14);
    for (let dy = 0; dy < 2; dy++) {
      for (let dx = 0; dx < 2; dx++) {
        setPx(data, ox + x + dx, oy + y + dy, w, pr, pg, pb);
      }
    }
  }
}

/** Keep / masonry brick with mortar grid. */
function paintBrick(data, ox, oy, w, brickHex, mortarHex, seed, staggered = true) {
  const [mr, mg, mb] = hexToRgb(mortarHex);
  const [br, bg, bb] = hexToRgb(brickHex);
  const bw = 10;
  const bh = 5;
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const row = Math.floor(y / bh);
      const shift = staggered && row % 2 ? bw >> 1 : 0;
      const lx = (x + shift) % bw;
      const ly = y % bh;
      const mortar = lx === 0 || ly === 0;
      let t =
        (hash(x * 9.1 + y * 4.7 + seed + row) - 0.5) * 0.22 +
        (hash((x >> 1) + (y >> 1) * 3 + seed) - 0.5) * 0.1;
      if (mortar) t -= 0.08;
      const base = mortar ? [mr, mg, mb] : [br, bg, bb];
      const [r, g, b] = shadeRgb(base[0], base[1], base[2], t);
      setPx(data, ox + x, oy + y, w, r, g, b);
    }
  }
}

/** Vertical wood grain / planks. */
function paintPlanks(data, ox, oy, w, baseHex, seed, boardW = 8) {
  const [br, bg, bb] = hexToRgb(baseHex);
  const dark = shadeRgb(br, bg, bb, -0.22);
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const board = Math.floor(x / boardW);
      const lx = x % boardW;
      let t =
        (hash(y * 3.3 + board * 11 + seed) - 0.5) * 0.18 +
        Math.sin((y + seed * 2) * 0.55 + board) * 0.04;
      if (lx === 0) {
        setPx(data, ox + x, oy + y, w, dark[0], dark[1], dark[2]);
        continue;
      }
      if (hash(x * 17 + y * 2 + seed) > 0.88) t -= 0.12; // knot fleck
      const [r, g, b] = shadeRgb(br, bg, bb, t + board * 0.015);
      setPx(data, ox + x, oy + y, w, r, g, b);
    }
  }
}

/** Horizontal floor boards. */
function paintFloorBoards(data, ox, oy, w, baseHex, seed) {
  const [br, bg, bb] = hexToRgb(baseHex);
  const dark = shadeRgb(br, bg, bb, -0.2);
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const board = Math.floor(y / 6);
      const ly = y % 6;
      let t = (hash(x * 2.4 + board * 9 + seed) - 0.5) * 0.2;
      if (ly === 0) {
        setPx(data, ox + x, oy + y, w, dark[0], dark[1], dark[2]);
        continue;
      }
      const [r, g, b] = shadeRgb(br, bg, bb, t);
      setPx(data, ox + x, oy + y, w, r, g, b);
    }
  }
}

/** Stone tiles with grout. */
function paintStoneTile(data, ox, oy, w, baseHex, seed) {
  paintGrit(data, ox, oy, w, baseHex, { contrast: 0.18, speck: 0.1, veins: true, seed });
  const [gr, gg, gb] = shadeRgb(...hexToRgb(baseHex), -0.28);
  for (let i = 0; i < TILE; i++) {
    setPx(data, ox + i, oy + 15, w, gr, gg, gb);
    setPx(data, ox + i, oy + 16, w, gr, gg, gb);
    setPx(data, ox + 15, oy + i, w, gr, gg, gb);
    setPx(data, ox + 16, oy + i, w, gr, gg, gb);
  }
}

/** Soft marble veins. */
function paintMarble(data, ox, oy, w, baseHex, seed) {
  const [br, bg, bb] = hexToRgb(baseHex);
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const n =
        hash(x * 0.35 + y * 0.12 + seed) * 0.5 +
        hash(x * 0.08 + y * 0.4 + seed * 2) * 0.5;
      let t = (n - 0.5) * 0.16;
      const vein = Math.abs(Math.sin((x * 0.4 + y * 0.7 + seed) * 0.55) + n * 0.3);
      if (vein < 0.18) t += 0.22;
      if (vein < 0.08) t += 0.12;
      const [r, g, b] = shadeRgb(br, bg, bb, t);
      setPx(data, ox + x, oy + y, w, r, g, b);
    }
  }
}

/** Glass with frame + soft pane. */
function paintGlass(data, ox, oy, w, paneHex, seed) {
  const [pr, pg, pb] = hexToRgb(paneHex);
  const [fr, fg, fb] = hexToRgb(0x5a4a38);
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const edge = Math.min(x, y, TILE - 1 - x, TILE - 1 - y);
      const mullion = x === 15 || x === 16 || y === 15 || y === 16;
      if (edge < 3 || mullion) {
        const t = (hash(x + y * 3 + seed) - 0.5) * 0.15;
        const [r, g, b] = shadeRgb(fr, fg, fb, t);
        setPx(data, ox + x, oy + y, w, r, g, b);
      } else {
        const t = (hash(x * 2.1 + y * 5.5 + seed) - 0.5) * 0.12 + 0.08;
        const [r, g, b] = shadeRgb(pr, pg, pb, t);
        setPx(data, ox + x, oy + y, w, r, g, b, 220);
      }
    }
  }
}

/** Wallpaper with faint damask-ish dots. */
function paintWallpaper(data, ox, oy, w, baseHex, accentHex, seed) {
  paintGrit(data, ox, oy, w, baseHex, { contrast: 0.12, speck: 0.05, seed });
  const [ar, ag, ab] = hexToRgb(accentHex);
  for (let gy = 4; gy < TILE; gy += 8) {
    for (let gx = 4; gx < TILE; gx += 8) {
      const ox2 = (gy / 8) % 2 ? 4 : 0;
      const cx = gx + ox2;
      const cy = gy;
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          if (Math.abs(dx) + Math.abs(dy) > 3) continue;
          const px = cx + dx;
          const py = cy + dy;
          if (px < 2 || py < 2 || px >= TILE - 2 || py >= TILE - 2) continue;
          const t = 0.08 + hash(px + py * 9 + seed) * 0.1;
          setPx(data, ox + px, oy + py, w, clampByte(ar + t * 40), clampByte(ag + t * 20), clampByte(ab));
        }
      }
    }
  }
}

/** Half-timber: dark beams on plaster. */
function paintHalfTimber(data, ox, oy, w, plasterHex, beamHex, seed) {
  paintGrit(data, ox, oy, w, plasterHex, { contrast: 0.14, speck: 0.08, seed });
  const [tr, tg, tb] = hexToRgb(beamHex);
  const beam = (x, y) => {
    if (x < 0 || y < 0 || x >= TILE || y >= TILE) return;
    const t = (hash(x * 3 + y + seed) - 0.5) * 0.12;
    const [r, g, b] = shadeRgb(tr, tg, tb, t);
    setPx(data, ox + x, oy + y, w, r, g, b);
  };
  for (let i = 0; i < TILE; i++) {
    for (let t = 0; t < 3; t++) {
      beam(t, i);
      beam(TILE - 1 - t, i);
      beam(i, t);
      beam(i, TILE - 1 - t);
    }
  }
  for (let i = 0; i < TILE; i++) {
    const y = ((i * 0.95) | 0);
    beam(i, y);
    beam(i, y + 1);
    beam(i, TILE - 1 - y);
    beam(i, TILE - 2 - y);
  }
}

/** Rough castle ashlar. */
function paintCastle(data, ox, oy, w, baseHex, seed) {
  paintBrick(data, ox, oy, w, baseHex, shadeHex(baseHex, -0.25), seed, true);
  // Chip corners
  for (let i = 0; i < 12; i++) {
    const x = ((hash(i * 6 + seed) * TILE) | 0);
    const y = ((hash(i * 9 + seed * 2) * TILE) | 0);
    const [r, g, b] = shadeRgb(...hexToRgb(baseHex), -0.2);
    setPx(data, ox + x, oy + y, w, r, g, b);
  }
}

function shadeHex(hex, t) {
  const [r, g, b] = shadeRgb(...hexToRgb(hex), t);
  return (r << 16) | (g << 8) | b;
}

/** Leaf canopy mottling. */
function paintLeaves(data, ox, oy, w, baseHex, seed) {
  paintGrit(data, ox, oy, w, baseHex, { contrast: 0.3, speck: 0.22, seed });
  for (let i = 0; i < 40; i++) {
    const x = (hash(i * 2.2 + seed) * TILE) | 0;
    const y = (hash(i * 5.1 + seed) * TILE) | 0;
    const [r, g, b] = shadeRgb(...hexToRgb(baseHex), hash(i + seed) > 0.5 ? 0.18 : -0.2);
    setPx(data, ox + x, oy + y, w, r, g, b);
  }
}

/** Ore speckles on stone. */
function paintOre(data, ox, oy, w, base, oreHex, seed) {
  paintGrit(data, ox, oy, w, base, { contrast: 0.2, speck: 0.1, seed });
  const [or, og, ob] = hexToRgb(oreHex);
  for (let i = 0; i < 22; i++) {
    const x = 2 + ((hash(i * 5.5 + seed) * (TILE - 4)) | 0);
    const y = 2 + ((hash(i * 9.1 + seed * 2) * (TILE - 4)) | 0);
    const s = 1 + ((hash(i + seed) * 2) | 0);
    for (let dy = 0; dy < s; dy++) {
      for (let dx = 0; dx < s; dx++) {
        if (x + dx < TILE && y + dy < TILE) {
          setPx(data, ox + x + dx, oy + y + dy, w, or, og, ob);
        }
      }
    }
  }
}

/**
 * Lucky loot top — gold frame + dark plate + glowing mark.
 * Original emblem (not copied from CMZ).
 */
function paintLootTop(data, ox, oy, w) {
  const [fr, fg, fb] = hexToRgb(0xd4a017);
  const [dr, dg, db] = hexToRgb(0x1a2030);
  const [gr, gg, gb] = hexToRgb(0xffc040);
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const edge = Math.min(x, y, TILE - 1 - x, TILE - 1 - y);
      const n = hash(x * 7 + y * 13 + 99);
      if (edge < 3) {
        const t = (n - 0.5) * 0.25;
        setPx(
          data,
          ox + x,
          oy + y,
          w,
          mix(0, 255, fr / 255 + t),
          mix(0, 255, fg / 255 + t),
          mix(0, 255, fb / 255 + t)
        );
      } else if (edge < 5) {
        setPx(data, ox + x, oy + y, w, 0x3a2a12, 0x2a1e0c, 0x1a1208);
      } else {
        const t = (n - 0.5) * 0.15;
        setPx(
          data,
          ox + x,
          oy + y,
          w,
          mix(0, 255, dr / 255 + t),
          mix(0, 255, dg / 255 + t),
          mix(0, 255, db / 255 + t)
        );
      }
    }
  }
  const cx = TILE / 2;
  const cy = TILE / 2;
  for (let y = 0; y < TILE; y++) {
    for (let x = 0; x < TILE; x++) {
      const dx = Math.abs(x - cx + 0.5);
      const dy = Math.abs(y - cy + 0.5);
      const diamond = dx + dy < 7;
      const cross = (dx < 1.2 && dy < 9) || (dy < 1.2 && dx < 9);
      if (diamond || (cross && dx + dy < 11)) {
        const glow = diamond ? 1 : 0.75;
        setPx(
          data,
          ox + x,
          oy + y,
          w,
          mix(0, 255, (gr / 255) * glow + 0.15),
          mix(0, 255, (gg / 255) * glow + 0.1),
          mix(0, 255, (gb / 255) * glow)
        );
      }
    }
  }
  for (const [sx, sy] of [
    [5, 5],
    [TILE - 6, 5],
    [5, TILE - 6],
    [TILE - 6, TILE - 6],
  ]) {
    setPx(data, ox + sx, oy + sy, w, 255, 220, 120);
    setPx(data, ox + sx + 1, oy + sy, w, 255, 200, 80);
  }
}

function tileOrigin(index) {
  const col = index % ATLAS_COLS;
  const row = Math.floor(index / ATLAS_COLS);
  return { ox: col * TILE, oy: row * TILE, col, row };
}

/** Paint grayscale pattern (near-white) so mesh vertex colors supply hue. */
function paintGrayStyle(data, ox, oy, w, style, face, seed) {
  const white = 0xf2f2f2;
  const mortar = 0x6a6a6a;
  if (style === "grass" && face === "top") {
    paintGrit(data, ox, oy, w, white, { contrast: 0.28, speck: 0.2, seed });
    for (let i = 0; i < 24; i++) {
      const x = (hash(i * 3.7 + seed) * TILE) | 0;
      const y = (hash(i * 8.1 + seed) * TILE) | 0;
      setPx(data, ox + x, oy + y, w, 0x88, 0x88, 0x88);
    }
    return;
  }
  if (style === "dirt" || (style === "grass" && face !== "top")) {
    return paintDirt(data, ox, oy, w, white, seed);
  }
  if (style === "leaves") return paintLeaves(data, ox, oy, w, white, seed);
  if (style === "brick") return paintBrick(data, ox, oy, w, white, mortar, seed, face !== "top");
  if (style === "plank") {
    if (face === "top") return paintFloorBoards(data, ox, oy, w, white, seed);
    return paintPlanks(data, ox, oy, w, white, seed, 8);
  }
  if (style === "stone_tile") return paintStoneTile(data, ox, oy, w, white, seed);
  if (style === "marble") return paintMarble(data, ox, oy, w, white, seed);
  if (style === "glass" || style === "crystal") return paintGlass(data, ox, oy, w, white, seed);
  if (style === "wallpaper") return paintWallpaper(data, ox, oy, w, white, mortar, seed);
  if (style === "half_timber") return paintHalfTimber(data, ox, oy, w, white, 0x404040, seed);
  if (style === "castle") return paintCastle(data, ox, oy, w, white, seed);
  if (style === "ore") return paintOre(data, ox, oy, w, 0xc8c8c8, 0xffffff, seed);
  if (style === "sand") return paintGrit(data, ox, oy, w, white, { contrast: 0.2, speck: 0.22, seed });
  if (style === "snow") return paintGrit(data, ox, oy, w, white, { contrast: 0.1, speck: 0.06, seed });
  if (style === "ash") return paintGrit(data, ox, oy, w, 0xd0d0d0, { contrast: 0.26, speck: 0.18, seed });
  if (style === "gravel") return paintGrit(data, ox, oy, w, white, { contrast: 0.3, speck: 0.25, veins: true, seed });
  if (style === "cracked") return paintGrit(data, ox, oy, w, white, { contrast: 0.28, speck: 0.12, veins: true, seed });
  if (style === "hell") {
    paintGrit(data, ox, oy, w, 0xe8e0e0, { contrast: 0.32, speck: 0.16, veins: true, seed });
    for (let i = 0; i < 20; i++) {
      const x = 2 + ((hash(i * 5 + seed) * (TILE - 4)) | 0);
      const y = 2 + ((hash(i * 9 + seed) * (TILE - 4)) | 0);
      setPx(data, ox + x, oy + y, w, 0xff, 0xff, 0xff);
    }
    return;
  }
  if (style === "metal") {
    paintGrit(data, ox, oy, w, white, { contrast: 0.12, speck: 0.05, seed });
    for (let i = 4; i < TILE - 4; i++) {
      setPx(data, ox + i, oy + 8, w, 0x90, 0x90, 0x90);
      setPx(data, ox + i, oy + 24, w, 0x90, 0x90, 0x90);
    }
    return;
  }
  if (style === "stone") {
    return paintGrit(data, ox, oy, w, white, { contrast: 0.24, speck: 0.14, veins: true, seed });
  }
  if (style === "plaster") {
    return paintGrit(data, ox, oy, w, white, { contrast: 0.12, speck: 0.06, seed });
  }
  return paintGrit(data, ox, oy, w, white, { contrast: 0.22, speck: 0.12, seed });
}

function assignStyleTiles() {
  STYLE_TILES.clear();
  TILE_MAP.clear();
  let next = 0;
  const take = () => next++;
  take(); // blank 0

  const styles = [
    "grass",
    "dirt",
    "stone",
    "plank",
    "leaves",
    "ore",
    "brick",
    "plaster",
    "stone_tile",
    "marble",
    "glass",
    "wallpaper",
    "half_timber",
    "castle",
    "sand",
    "snow",
    "ash",
    "gravel",
    "cracked",
    "hell",
    "metal",
    "crystal",
    "grit",
  ];

  for (const style of styles) {
    const top = take();
    const side = take();
    const bottom = style === "grass" || style === "plank" ? take() : side;
    STYLE_TILES.set(style, { top, side, bottom });
  }

  // Lucky loot keeps unique colored art
  const lootTop = take();
  TILE_MAP.set(43, { top: lootTop, side: take(), bottom: take(), special: "loot" });

  return { lootTop, count: next, styles };
}

function buildAtlasImageData() {
  const meta = assignStyleTiles();
  const w = ATLAS_COLS * TILE;
  const h = ATLAS_ROWS * TILE;
  const canvas = document.createElement("canvas");
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext("2d");
  const img = ctx.createImageData(w, h);
  const data = img.data;

  for (let i = 0; i < data.length; i += 4) {
    data[i] = 20;
    data[i + 1] = 18;
    data[i + 2] = 16;
    data[i + 3] = 255;
  }

  const paintAt = (index, fn) => {
    const { ox, oy } = tileOrigin(index);
    fn(data, ox, oy, w);
  };

  let si = 0;
  for (const [style, tiles] of STYLE_TILES) {
    paintAt(tiles.top, (d, ox, oy, aw) => paintGrayStyle(d, ox, oy, aw, style, "top", 10 + si));
    paintAt(tiles.side, (d, ox, oy, aw) => paintGrayStyle(d, ox, oy, aw, style, "side", 20 + si));
    if (tiles.bottom !== tiles.side) {
      paintAt(tiles.bottom, (d, ox, oy, aw) => paintGrayStyle(d, ox, oy, aw, style, "bottom", 30 + si));
    }
    si++;
  }

  const loot = TILE_MAP.get(43);
  if (loot) {
    paintAt(loot.top, paintLootTop);
    paintAt(loot.side, (d, ox, oy, aw) => paintBrick(d, ox, oy, aw, 0x6b2a1a, 0x3a1810, 43, true));
    paintAt(loot.bottom, (d, ox, oy, aw) =>
      paintGrit(d, ox, oy, aw, 0x4a1a10, { contrast: 0.15, speck: 0.08, seed: 44 })
    );
  }

  ctx.putImageData(img, 0, 0);
  return { canvas, meta };
}

export function getBlockAtlas() {
  if (_atlas) return _atlas;
  const { canvas } = buildAtlasImageData();
  const tex = new THREE.CanvasTexture(canvas);
  tex.magFilter = THREE.NearestFilter;
  tex.minFilter = THREE.NearestFilter;
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.needsUpdate = true;
  _atlas = tex;
  return _atlas;
}

/** Standalone loot-top texture for furniture lid (same art as atlas tile). */
export function getLootTopTexture() {
  if (_lootTop) return _lootTop;
  const canvas = document.createElement("canvas");
  canvas.width = TILE;
  canvas.height = TILE;
  const ctx = canvas.getContext("2d");
  const img = ctx.createImageData(TILE, TILE);
  paintLootTop(img.data, 0, 0, TILE);
  ctx.putImageData(img, 0, 0);
  const tex = new THREE.CanvasTexture(canvas);
  tex.magFilter = THREE.NearestFilter;
  tex.minFilter = THREE.NearestFilter;
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.needsUpdate = true;
  _lootTop = tex;
  return _lootTop;
}

export function faceTileIndex(blockId, faceDir) {
  getBlockAtlas();
  // Unique loot art
  const special = TILE_MAP.get(blockId);
  if (special) {
    if (faceDir[1] > 0) return special.top;
    if (faceDir[1] < 0) return special.bottom;
    return special.side;
  }
  const style = BLOCKS[blockId]?.style || "grit";
  const t = STYLE_TILES.get(style) || STYLE_TILES.get("grit");
  if (!t) return 0;
  if (faceDir[1] > 0) return t.top;
  if (faceDir[1] < 0) return t.bottom;
  return t.side;
}

/** Quad UVs for a tile (matches FACES edge order: 4 corners, CCW). */
export function tileUVs(tileIndex) {
  getBlockAtlas();
  const col = tileIndex % ATLAS_COLS;
  const row = Math.floor(tileIndex / ATLAS_COLS);
  const u0 = col / ATLAS_COLS;
  const u1 = (col + 1) / ATLAS_COLS;
  const v1 = 1 - row / ATLAS_ROWS;
  const v0 = 1 - (row + 1) / ATLAS_ROWS;
  return [
    [u0, v0],
    [u0, v1],
    [u1, v1],
    [u1, v0],
  ];
}

/** Data-URL for hotbar / UI preview of a block top (pattern × block tint). */
export function blockTopIconDataUrl(blockId) {
  getBlockAtlas();
  const def = BLOCKS[blockId];
  if (!def) return null;
  const tile = faceTileIndex(blockId, [0, 1, 0]);
  const { ox, oy } = tileOrigin(tile);
  const src = getBlockAtlas().image;
  const c = document.createElement("canvas");
  c.width = TILE;
  c.height = TILE;
  const ctx = c.getContext("2d");
  ctx.imageSmoothingEnabled = false;
  ctx.drawImage(src, ox, oy, TILE, TILE, 0, 0, TILE, TILE);
  // Tint grayscale pattern with block color (loot keeps painted art)
  if (blockId !== 43) {
    const img = ctx.getImageData(0, 0, TILE, TILE);
    const cr = ((def.color >> 16) & 255) / 255;
    const cg = ((def.color >> 8) & 255) / 255;
    const cb = (def.color & 255) / 255;
    for (let i = 0; i < img.data.length; i += 4) {
      const lum = img.data[i] / 255;
      img.data[i] = (lum * cr * 255) | 0;
      img.data[i + 1] = (lum * cg * 255) | 0;
      img.data[i + 2] = (lum * cb * 255) | 0;
    }
    ctx.putImageData(img, 0, 0);
  }
  return c.toDataURL("image/png");
}
