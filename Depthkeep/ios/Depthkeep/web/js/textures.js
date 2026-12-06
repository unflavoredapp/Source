/**
 * Original Depthkeep grit atlas — CMZ-inspired noisy tops / sides.
 * Procedural only; no ripped CastleMiner assets.
 */
import * as THREE from "three";
import { BLOCKS } from "./blocks.js";

export const TILE = 32;
export const ATLAS_COLS = 8;
export const ATLAS_ROWS = 8;

let _atlas = null;
let _lootTop = null;
/** blockId -> { top, side, bottom } tile indices */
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

function setPx(data, x, y, w, r, g, b, a = 255) {
  const i = (y * w + x) * 4;
  data[i] = r;
  data[i + 1] = g;
  data[i + 2] = b;
  data[i + 3] = a;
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
      // Edge grit / bevel
      const edge = Math.min(x, y, TILE - 1 - x, TILE - 1 - y);
      if (edge === 0) t -= 0.12;
      else if (edge === 1) t -= 0.05;

      let r = mix(0, 255, Math.min(1, Math.max(0, br / 255 + t)));
      let g = mix(0, 255, Math.min(1, Math.max(0, bg / 255 + t)));
      let b = mix(0, 255, Math.min(1, Math.max(0, bb / 255 + t)));

      if (hash(x * 19 + y * 31 + seed * 2) < speck) {
        const s = hash(x + y * 99 + seed) > 0.5 ? 40 : -35;
        r = Math.min(255, Math.max(0, r + s));
        g = Math.min(255, Math.max(0, g + s));
        b = Math.min(255, Math.max(0, b + s));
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
  // Center gem / mark (diamond + cross sparkle)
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
  // Corner studs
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

function assignTiles() {
  TILE_MAP.clear();
  let next = 0;
  const take = () => next++;

  // Shared blanks
  const blank = take();

  const defs = [
    { id: 1, top: "grass", side: 0x6b4a2e, bottom: 0x6b4a2e },
    { id: 2, top: 0x6b4a2e, side: 0x5a3c24, bottom: 0x4a301c },
    { id: 3, top: 0x6e6a66, side: 0x5c5854, bottom: 0x4a4642, veins: true },
    { id: 4, top: 0x8a5a32, side: 0x8a5a32, bottom: 0x6a4424, stripe: true },
    { id: 5, top: 0x3d6b3a, side: 0x2f5530, bottom: 0x2a4a28 },
    { id: 6, ore: [0x2f2f2f, 0x111111] },
    { id: 7, ore: [0x8d7355, 0xc4c4c8] },
    { id: 8, ore: [0xb8963b, 0xffe066] },
    { id: 9, top: 0x8b4e3a, side: 0x7a3e2e, bottom: 0x6a3020 },
    { id: 10, top: 0xa8733d, side: 0x966432, bottom: 0x7a5228, stripe: true },
    { id: 11, top: 0x22201e, side: 0x1a1816, bottom: 0x121010 },
    { id: 12, top: 0xd8cbb5, side: 0xc4b8a2, bottom: 0xb0a490 },
    { id: 13, top: 0x7a4e2e, side: 0x6a4024, bottom: 0x5a341c, stripe: true },
    { id: 14, top: 0x8a8680, side: 0x7a7670, bottom: 0x6a665e },
    { id: 15, top: 0xe8e2d6, side: 0xd4cec2, bottom: 0xc0baae },
    { id: 16, top: 0x9ec9d4, side: 0x8ab8c4, bottom: 0x7aa8b4 },
    { id: 17, top: 0xb87a7a, side: 0xa86a6a, bottom: 0x985a5a },
    { id: 18, top: 0x7f9478, side: 0x6f8468, bottom: 0x5f7458 },
    { id: 19, top: 0xc4b49a, side: 0xb4a48a, bottom: 0xa4947a },
    { id: 20, top: 0x5c564e, side: 0x4c463e, bottom: 0x3c362e },
  ];

  for (const d of defs) {
    if (d.ore) {
      const top = take();
      const side = take();
      TILE_MAP.set(d.id, { top, side, bottom: side });
      continue;
    }
    const top = take();
    const side = take();
    const bottom = d.bottom !== d.side && d.bottom !== d.top ? take() : side;
    TILE_MAP.set(d.id, { top, side, bottom: bottom === side ? side : bottom });
  }

  // Loot top tile (also used by furniture overlay)
  const lootTop = take();
  TILE_MAP.set(43, { top: lootTop, side: take(), bottom: take() });

  return { blank, lootTop, count: next };
}

function buildAtlasImageData() {
  const meta = assignTiles();
  const w = ATLAS_COLS * TILE;
  const h = ATLAS_ROWS * TILE;
  const canvas = document.createElement("canvas");
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext("2d");
  const img = ctx.createImageData(w, h);
  const data = img.data;

  // Fill dark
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

  for (const [id, tiles] of TILE_MAP) {
    const def = BLOCKS[id];
    if (!def) continue;
    if (id === 1) {
      paintAt(tiles.top, paintGrassTop);
      paintAt(tiles.side, (d, ox, oy, aw) =>
        paintGrit(d, ox, oy, aw, 0x6b4a2e, { contrast: 0.24, speck: 0.14, seed: 22 })
      );
      continue;
    }
    if (id === 6) {
      paintAt(tiles.top, (d, ox, oy, aw) => paintOre(d, ox, oy, aw, 0x2f2f2f, 0x111111, 60));
      paintAt(tiles.side, (d, ox, oy, aw) => paintOre(d, ox, oy, aw, 0x2a2a2a, 0x0a0a0a, 61));
      continue;
    }
    if (id === 7) {
      paintAt(tiles.top, (d, ox, oy, aw) => paintOre(d, ox, oy, aw, 0x8d7355, 0xc8c8cc, 70));
      paintAt(tiles.side, (d, ox, oy, aw) => paintOre(d, ox, oy, aw, 0x7d6345, 0xb0b0b4, 71));
      continue;
    }
    if (id === 8) {
      paintAt(tiles.top, (d, ox, oy, aw) => paintOre(d, ox, oy, aw, 0xb8963b, 0xffe066, 80));
      paintAt(tiles.side, (d, ox, oy, aw) => paintOre(d, ox, oy, aw, 0xa8862b, 0xe8d050, 81));
      continue;
    }
    if (id === 43) {
      paintAt(tiles.top, paintLootTop);
      paintAt(tiles.side, (d, ox, oy, aw) =>
        paintGrit(d, ox, oy, aw, 0x6b2a1a, { contrast: 0.2, speck: 0.1, seed: 43 })
      );
      paintAt(tiles.bottom, (d, ox, oy, aw) =>
        paintGrit(d, ox, oy, aw, 0x4a1a10, { contrast: 0.15, speck: 0.08, seed: 44 })
      );
      continue;
    }

    const stripe = id === 4 || id === 10 || id === 13;
    const veins = id === 3 || id === 14 || id === 20;
    paintAt(tiles.top, (d, ox, oy, aw) =>
      paintGrit(d, ox, oy, aw, def.color, { contrast: 0.24, speck: 0.14, seed: id * 3, stripe, veins })
    );
    paintAt(tiles.side, (d, ox, oy, aw) =>
      paintGrit(d, ox, oy, aw, def.color, {
        contrast: 0.2,
        speck: 0.12,
        seed: id * 3 + 1,
        stripe,
        veins,
      })
    );
    if (tiles.bottom !== tiles.side) {
      paintAt(tiles.bottom, (d, ox, oy, aw) =>
        paintGrit(d, ox, oy, aw, def.color, { contrast: 0.18, speck: 0.1, seed: id * 3 + 2 })
      );
    }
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
  const tiles = TILE_MAP.get(blockId);
  if (!tiles) {
    // Ensure atlas built
    getBlockAtlas();
  }
  const t = TILE_MAP.get(blockId);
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
  // CanvasTexture: v=0 at bottom; tiles packed top-down in image → flip rows
  const v1 = 1 - row / ATLAS_ROWS;
  const v0 = 1 - (row + 1) / ATLAS_ROWS;
  // Corners follow remapped face.e (0,1,2,3) — keep UVs axis-aligned
  return [
    [u0, v0],
    [u0, v1],
    [u1, v1],
    [u1, v0],
  ];
}

/** Data-URL for hotbar / UI preview of a block top. */
export function blockTopIconDataUrl(blockId) {
  getBlockAtlas();
  const t = TILE_MAP.get(blockId);
  if (!t) return null;
  const { ox, oy } = tileOrigin(t.top);
  const src = getBlockAtlas().image;
  const c = document.createElement("canvas");
  c.width = TILE;
  c.height = TILE;
  const ctx = c.getContext("2d");
  ctx.imageSmoothingEnabled = false;
  ctx.drawImage(src, ox, oy, TILE, TILE, 0, 0, TILE, TILE);
  return c.toDataURL("image/png");
}
