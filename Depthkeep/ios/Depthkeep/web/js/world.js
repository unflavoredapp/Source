import * as THREE from "three";
import { AIR, BLOCKS, isOpaque, isShaped, isSolid } from "./blocks.js";
import { createFurnitureMesh, disposeFurnitureProp } from "./furniture.js";
import { faceTileIndex, getBlockAtlas, tileUVs } from "./textures.js";

export const CHUNK = 16;
export const WORLD_H = 40;
/** How many chunks around the player stay loaded (radius). 3 => 7×7 — fills the view with ground. */
export const LOAD_RADIUS = 3;
/** Generate at most this many new chunks per frame while walking. */
export const GEN_PER_FRAME = 2;
/** Build dirty chunk meshes per frame (outer ring); stand 3×3 is sync. */
export const MESHES_PER_FRAME = 2;

function hash2(x, z) {
  let n = Math.sin(x * 127.1 + z * 311.7) * 43758.5453;
  return n - Math.floor(n);
}

function smoothNoise(x, z) {
  const x0 = Math.floor(x);
  const z0 = Math.floor(z);
  const fx = x - x0;
  const fz = z - z0;
  const a = hash2(x0, z0);
  const b = hash2(x0 + 1, z0);
  const c = hash2(x0, z0 + 1);
  const d = hash2(x0 + 1, z0 + 1);
  const ux = fx * fx * (3 - 2 * fx);
  const uz = fz * fz * (3 - 2 * fz);
  return a * (1 - ux) * (1 - uz) + b * ux * (1 - uz) + c * (1 - ux) * uz + d * ux * uz;
}

function fbm(x, z) {
  return (
    smoothNoise(x * 0.03, z * 0.03) * 0.55 +
    smoothNoise(x * 0.08, z * 0.08) * 0.3 +
    smoothNoise(x * 0.2, z * 0.2) * 0.15
  );
}

function chunkKey(cx, cz) {
  return `${cx},${cz}`;
}

// Quad corners are CCW when viewed along the outward normal (Three.js FrontSide).
const FACES = [
  { n: [0, 1, 0], e: [[0, 1, 0], [0, 1, 1], [1, 1, 1], [1, 1, 0]], dir: [0, 1, 0] }, // +Y
  { n: [0, -1, 0], e: [[0, 0, 0], [1, 0, 0], [1, 0, 1], [0, 0, 1]], dir: [0, -1, 0] }, // -Y
  { n: [0, 0, 1], e: [[0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1]], dir: [0, 0, 1] }, // +Z
  { n: [0, 0, -1], e: [[1, 0, 0], [0, 0, 0], [0, 1, 0], [1, 1, 0]], dir: [0, 0, -1] }, // -Z
  { n: [1, 0, 0], e: [[1, 0, 0], [1, 1, 0], [1, 1, 1], [1, 0, 1]], dir: [1, 0, 0] }, // +X
  { n: [-1, 0, 0], e: [[0, 0, 1], [0, 1, 1], [0, 1, 0], [0, 0, 0]], dir: [-1, 0, 0] }, // -X
];

class Chunk {
  constructor(cx, cz) {
    this.cx = cx;
    this.cz = cz;
    this.blocks = new Uint16Array(CHUNK * WORLD_H * CHUNK);
    this.mesh = null;
    this.furniture = new THREE.Group();
    this.dirty = true;
    this.generated = false;
  }

  idx(lx, y, lz) {
    return y * CHUNK * CHUNK + lz * CHUNK + lx;
  }
}

export class World {
  constructor(scene) {
    this.scene = scene;
    this.sizeY = WORLD_H;
    // Soft bounds for legacy callers (zombies / clamps) — streaming world is effectively open
    this.sizeX = 4096;
    this.sizeZ = 4096;
    this.chunks = new Map();
    this.chunkGroup = new THREE.Group();
    this.scene.add(this.chunkGroup);
    this.seed = 1;
    this.spawn = { x: 0.5, y: 20, z: 0.5 };
    this._originChunk = { cx: 0, cz: 0 };
    this._edited = new Map(); // "x,y,z" -> block id
    this._editsByChunk = new Map(); // "cx,cz" -> [[x,y,z,id], ...]
    this._meshQueue = [];
    this._genQueue = [];
    this._lastPlayerChunk = { cx: NaN, cz: NaN };
    /** World interaction toggles (lights, doors, machinery) keyed "x,y,z" */
    this.interactState = new Map();
    this._interactLights = new Map();
  }

  toggleInteractLight(x, y, z, on) {
    const key = `${x},${y},${z}`;
    let light = this._interactLights.get(key);
    if (on) {
      if (!light) {
        light = new THREE.PointLight(0xffc56e, 1.15, 10);
        light.position.set(x + 0.5, y + 0.85, z + 0.5);
        this.scene.add(light);
        this._interactLights.set(key, light);
      }
      light.intensity = 1.15;
    } else if (light) {
      light.intensity = 0;
    }
  }

  _rememberEdit(xi, yi, zi, id) {
    const key = `${xi},${yi},${zi}`;
    this._edited.set(key, id);
    const { cx, cz } = this.worldToChunk(xi, zi);
    const ck = chunkKey(cx, cz);
    let list = this._editsByChunk.get(ck);
    if (!list) {
      list = [];
      this._editsByChunk.set(ck, list);
    }
    const existing = list.findIndex((e) => e[0] === xi && e[1] === yi && e[2] === zi);
    if (existing >= 0) list[existing][3] = id;
    else list.push([xi, yi, zi, id]);
  }

  _rebuildEditIndex(edits) {
    this._edited = new Map(edits);
    this._editsByChunk.clear();
    for (const [key, id] of edits) {
      const [ex, ey, ez] = key.split(",").map(Number);
      const { cx, cz } = this.worldToChunk(ex, ez);
      const ck = chunkKey(cx, cz);
      let list = this._editsByChunk.get(ck);
      if (!list) {
        list = [];
        this._editsByChunk.set(ck, list);
      }
      list.push([ex, ey, ez, id]);
    }
  }

  worldToChunk(x, z) {
    return { cx: Math.floor(x / CHUNK), cz: Math.floor(z / CHUNK) };
  }

  getChunk(cx, cz, create = false) {
    const k = chunkKey(cx, cz);
    let c = this.chunks.get(k);
    if (!c && create) {
      c = new Chunk(cx, cz);
      this.chunks.set(k, c);
      this.chunkGroup.add(c.furniture);
    }
    return c || null;
  }

  inBounds(x, y, z) {
    return y >= 0 && y < this.sizeY;
  }

  get(x, y, z) {
    const xi = Math.floor(x);
    const yi = Math.floor(y);
    const zi = Math.floor(z);
    if (yi < 0) return 11;
    if (yi >= this.sizeY) return AIR;
    const { cx, cz } = this.worldToChunk(xi, zi);
    const chunk = this.getChunk(cx, cz, false);
    // Unloaded / still-queued chunks must not be empty air — otherwise the
    // player falls through the world while the streamer catches up.
    if (!chunk || !chunk.generated) {
      return yi <= this.surfaceHeight(xi, zi) ? 2 : AIR;
    }
    const lx = ((xi % CHUNK) + CHUNK) % CHUNK;
    const lz = ((zi % CHUNK) + CHUNK) % CHUNK;
    return chunk.blocks[chunk.idx(lx, yi, lz)];
  }

  set(x, y, z, id, opts = {}) {
    const xi = Math.floor(x);
    const yi = Math.floor(y);
    const zi = Math.floor(z);
    if (yi < 0 || yi >= this.sizeY) return false;
    if (this.get(xi, yi, zi) === 11 && id === AIR) return false;
    const { cx, cz } = this.worldToChunk(xi, zi);
    const chunk = this.getChunk(cx, cz, true);
    if (!chunk.generated) this.generateChunk(chunk);
    const lx = ((xi % CHUNK) + CHUNK) % CHUNK;
    const lz = ((zi % CHUNK) + CHUNK) % CHUNK;
    chunk.blocks[chunk.idx(lx, yi, lz)] = id;
    chunk.dirty = true;
    this._queueMesh(chunk);
    // Neighbor faces may change
    if (lx === 0) this._dirtyChunk(cx - 1, cz);
    if (lx === CHUNK - 1) this._dirtyChunk(cx + 1, cz);
    if (lz === 0) this._dirtyChunk(cx, cz - 1);
    if (lz === CHUNK - 1) this._dirtyChunk(cx, cz + 1);
    if (!opts.skipEditLog) {
      this._rememberEdit(xi, yi, zi, id);
    }
    return true;
  }

  _dirtyChunk(cx, cz) {
    const c = this.getChunk(cx, cz, false);
    if (c) {
      c.dirty = true;
      this._queueMesh(c);
    }
  }

  _queueMesh(chunk) {
    if (!this._meshQueue.includes(chunk)) this._meshQueue.push(chunk);
  }

  surfaceHeight(x, z) {
    // Continuous rolling ground (CMZ outdoor feel) — always a solid floor under trees
    const a = fbm(x * 0.035 + this.seed * 17.13, z * 0.035 + this.seed * 29.71);
    const b = fbm(x * 0.09 + this.seed * 3.1, z * 0.09 + this.seed * 7.7);
    const c = Math.abs(fbm(x * 0.18 + this.seed, z * 0.18) - 0.5) * 2;
    let h = 9 + a * 6 + b * 4 + c * 3;
    const biome = this.pickBiome(x, z);
    if (biome === "desert") h -= 1.5;
    else if (biome === "snow") h += 2.2;
    else if (biome === "hell") h += 1.0;
    return Math.min(this.sizeY - 8, Math.max(7, Math.floor(h)));
  }

  /**
   * Named biomes across the infinite stream.
   * Near-spawn plains stay safe; desert/snow appear mid-range; hell dominates far out.
   * Distance from world origin (0,0) also ramps dungeon/cave density.
   */
  pickBiome(x, z) {
    const dist = Math.hypot(x, z);
    if (dist < 28) return "plains";
    if (dist > 200) return "hell";
    const n = fbm(x * 0.0075 + this.seed * 1.7, z * 0.0075 + this.seed * 2.3);
    const ridge = fbm(x * 0.018 + 11.1, z * 0.018 + this.seed);
    // Mid-ring biomes appear often enough that travel from the keep pays off
    if (dist > 40 && n > 0.6) return "snow";
    if (dist > 36 && n < 0.4) return "desert";
    if (dist > 70 && ridge > 0.68) return "caves"; // rocky highland — denser caverns below
    if (dist > 95 && n > 0.44 && n < 0.56) return "ruins"; // dungeon-prone belt
    return "plains";
  }

  /** Danger 0..1 for HUD / spawners — rises with distance from origin. */
  dangerAt(x, z) {
    const dist = Math.hypot(x, z);
    return Math.min(1, dist / 260 + (this.pickBiome(x, z) === "hell" ? 0.25 : 0));
  }

  _catalogId(key) {
    if (!this._keyToId) {
      this._keyToId = new Map();
      for (const b of Object.values(BLOCKS)) this._keyToId.set(b.key, b.id);
      this._hellfleshIds = [...this._keyToId.entries()]
        .filter(([k]) => k.startsWith("hellflesh_"))
        .map(([, id]) => id);
      this._oreIds = [...this._keyToId.entries()]
        .filter(([k]) =>
          ["copper", "tin", "silver", "mythril", "blood_ore", "crystal_ore", "emerald_ore", "ruby_ore"].some(
            (p) => k === p || k.startsWith(p + "_")
          )
        )
        .map(([, id]) => id);
      this._formationIds = {
        limestone: this._keyToId.get("limestone_formation") || this._keyToId.get("limestone") || 3,
        wet_stone: this._keyToId.get("wet_stone") || 3,
        root_soil: this._keyToId.get("root_soil") || 2,
        permafrost: this._keyToId.get("permafrost") || this._keyToId.get("snow") || 2,
        frozen_dirt: this._keyToId.get("frozen_dirt") || 2,
        volcanic_glass: this._keyToId.get("volcanic_glass") || 3,
        lava_crust: this._keyToId.get("lava_crust") || 2,
        fossil: this._keyToId.get("fossil_block") || 3,
        cave_crystal: this._keyToId.get("cave_crystal") || 3,
        coral: this._keyToId.get("coral_block") || this._keyToId.get("coral_0") || 3,
        salt: this._keyToId.get("salt_formation") || this._keyToId.get("salt_0") || 3,
        ruin: this._keyToId.get("ruin_stone") || 3,
        mushroom: this._keyToId.get("cave_mushroom") || 2,
      };
      this._cavePropIds = ["stalactite", "stalagmite", "crystal_cluster", "ruin_pillar", "mushroom_stalk"]
        .map((k) => this._keyToId.get(k))
        .filter(Boolean);
      this._supportIds = ["timber_support_oak", "timber_brace_oak", "support_frame_oak", "rail_track_iron"]
        .map((k) => this._keyToId.get(k))
        .filter(Boolean);
      this._vegIds = ["fern", "tall_grass", "bush_0", "flower_patch", "mushroom_cap", "reed", "cattail"]
        .map((k) => this._keyToId.get(k))
        .filter(Boolean);
      this._desertVegIds = ["dead_branch", "reed", "tall_grass", "driftwood"]
        .map((k) => this._keyToId.get(k))
        .filter(Boolean);
      this._snowVegIds = ["dead_branch", "pine_needles", "fern"]
        .map((k) => this._keyToId.get(k))
        .filter(Boolean);
      this._dungeonWall = this._keyToId.get("ruin_stone") || this._keyToId.get("brick") || 9;
      this._dungeonFloor = this._keyToId.get("stone_tile") || 3;
    }
    return this._keyToId.get(key) || 0;
  }

  _hellSurfaceId(x, z) {
    const list = this._hellfleshIds || [];
    if (!list.length) return this._catalogId("blood_rock") || 3;
    return list[Math.abs((x * 17 + z * 31) | 0) % list.length];
  }

  generateChunk(chunk) {
    if (chunk.generated) return;
    const baseX = chunk.cx * CHUNK;
    const baseZ = chunk.cz * CHUNK;
    this._catalogId("sand"); // warm key cache

    for (let lz = 0; lz < CHUNK; lz++) {
      for (let lx = 0; lx < CHUNK; lx++) {
        const x = baseX + lx;
        const z = baseZ + lz;
        const capped = this.surfaceHeight(x, z);
        const dist = Math.hypot(x, z);
        const biome = this.pickBiome(x, z);
        const hellBand = biome === "hell";
        const desert = biome === "desert";
        const snow = biome === "snow";
        const caveBiome = biome === "caves" || biome === "ruins";
        // Cave density ramps with distance; cave/ruins biomes carve more
        const caveLo = caveBiome ? 0.72 : 0.78 - Math.min(0.06, dist / 2000);
        const caveHi = caveBiome ? 0.94 : 0.92;
        for (let y = 0; y < this.sizeY; y++) {
          let id = AIR;
          if (y === 0) id = 11;
          else if (y < capped - 5) {
            const oreRoll = hash2(x * 3.1 + y, z * 5.7 + this.seed);
            const caveRoll = hash2(x * 0.11 + this.seed, z * 0.11 + y * 0.07);
            const inCave = y > 3 && y < capped - 7 && caveRoll > caveLo && caveRoll < caveHi;
            if (inCave) {
              id = AIR;
            } else if (hellBand) {
              if (oreRoll > 0.96 && this._oreIds?.length) {
                id = this._oreIds[Math.abs(x + z + y) % this._oreIds.length];
              } else if (oreRoll > 0.9) id = this._formationIds?.lava_crust || this._catalogId("lava_crust") || 2;
              else if (oreRoll > 0.88 && this._hellfleshIds?.length) {
                id = this._hellfleshIds[Math.abs(x * 3 + y) % this._hellfleshIds.length];
              } else if (oreRoll > 0.85) id = this._formationIds?.volcanic_glass || 3;
              else id = this._catalogId("basalt") || 3;
            } else if (snow && oreRoll > 0.86) {
              id = this._formationIds?.permafrost || this._catalogId("packed_ice") || this._catalogId("ice") || 3;
            } else if (desert && oreRoll > 0.87) {
              id = this._catalogId("sandstone") || this._catalogId("sand") || 3;
            } else if (y < 8 && oreRoll > 0.94 && dist > 30) {
              // Deep blood rock veins — mine for Bloodstone gear
              id = this._catalogId("blood_rock") || this._catalogId("blood_rock_v1") || 8;
            } else if (y < 10 && oreRoll > 0.97) id = 8;
            else if (y < 12 && oreRoll > 0.95) id = this._formationIds?.fossil || 3;
            else if (y < 14 && oreRoll > 0.93) id = this._formationIds?.limestone || 3;
            else if (y < 16 && oreRoll > 0.93) id = 7;
            else if (oreRoll > 0.9) id = this._formationIds?.wet_stone || 3;
            else if (oreRoll > 0.88) id = 6;
            else if (oreRoll > 0.84 && dist > 40) id = this._catalogId("basalt") || 3;
            else id = 3;
          } else if (y < capped) {
            if (hellBand) id = this._catalogId("blood_rock") || 2;
            else if (desert) id = this._catalogId("sand") || 2;
            else if (snow) id = this._formationIds?.frozen_dirt || this._formationIds?.permafrost || 2;
            else if (dist > 70 && hash2(x, z + this.seed) > 0.7) id = this._formationIds?.root_soil || 2;
            else if (capped > 26 && hash2(x + 3, z) > 0.75) id = this._formationIds?.permafrost || 2;
            else id = 2;
          } else if (y === capped) {
            if (hellBand) id = this._hellSurfaceId(x, z);
            else if (desert) id = this._catalogId("red_sand") || this._catalogId("sand") || 1;
            else if (snow) id = this._catalogId("snow") || this._formationIds?.permafrost || 1;
            else if (capped > 28) id = this._catalogId("gravel") || 3;
            else if (dist > 100 && hash2(x * 0.3, z * 0.3) > 0.6) id = this._formationIds?.coral || 1;
            else if (dist > 60 && hash2(z * 0.2, x * 0.2) > 0.85) id = this._formationIds?.salt || 1;
            else id = 1;
          }
          chunk.blocks[chunk.idx(lx, y, lz)] = id;
        }

        // Cave props: denser farther out / in cave biomes
        const propChance = caveBiome ? 0.94 : 0.97 - Math.min(0.03, dist / 4000);
        for (let y = 4; y < capped - 6; y++) {
          if (chunk.blocks[chunk.idx(lx, y, lz)] !== AIR) continue;
          const below = chunk.blocks[chunk.idx(lx, y - 1, lz)];
          const above = y + 1 < this.sizeY ? chunk.blocks[chunk.idx(lx, y + 1, lz)] : AIR;
          const pr = hash2(x * 7.1 + y, z * 9.3 + this.seed);
          if (above && above !== AIR && pr > propChance && this._cavePropIds?.length) {
            chunk.blocks[chunk.idx(lx, y, lz)] = this._keyToId.get("stalactite") || this._cavePropIds[0];
          } else if (below && below !== AIR && pr > propChance - 0.01 && this._cavePropIds?.length) {
            const prop =
              pr > 0.985
                ? this._keyToId.get("crystal_cluster") || this._cavePropIds[2]
                : this._keyToId.get("stalagmite") || this._cavePropIds[1];
            chunk.blocks[chunk.idx(lx, y, lz)] = prop;
          } else if (pr > 0.992 && this._supportIds?.length && dist > 25) {
            chunk.blocks[chunk.idx(lx, y, lz)] = this._supportIds[Math.abs(x + z) % this._supportIds.length];
          }
        }

        // Trees — plains/forest only (not desert/snow/hell)
        const distOrigin = Math.hypot(x, z);
        if (
          !desert &&
          !snow &&
          !hellBand &&
          distOrigin > 14 &&
          capped < 22 &&
          hash2(x + this.seed, z - this.seed) > 0.975
        ) {
          const trunkH = 3 + Math.floor(hash2(z, x) * 2);
          for (let t = 1; t <= trunkH && capped + t < this.sizeY; t++) {
            chunk.blocks[chunk.idx(lx, capped + t, lz)] = 4;
          }
          const top = capped + trunkH;
          for (let ly = 0; ly <= 1; ly++) {
            for (let oz = -1; oz <= 1; oz++) {
              for (let ox = -1; ox <= 1; ox++) {
                const nlx = lx + ox;
                const nlz = lz + oz;
                const ny = top + ly;
                if (nlx < 0 || nlx >= CHUNK || nlz < 0 || nlz >= CHUNK) continue;
                if (ny >= this.sizeY) continue;
                if (chunk.blocks[chunk.idx(nlx, ny, nlz)] === AIR) {
                  chunk.blocks[chunk.idx(nlx, ny, nlz)] = 5;
                }
              }
            }
          }
        }

        // Biome vegetation
        const surfaceId = chunk.blocks[chunk.idx(lx, capped, lz)];
        const vegList = desert ? this._desertVegIds : snow ? this._snowVegIds : this._vegIds;
        const vegOk =
          desert || snow
            ? surfaceId === this._catalogId("sand") ||
              surfaceId === this._catalogId("red_sand") ||
              surfaceId === this._catalogId("snow") ||
              surfaceId === this._formationIds?.permafrost
            : surfaceId === 1;
        if (
          distOrigin > 10 &&
          capped < 26 &&
          vegList?.length &&
          vegOk &&
          chunk.blocks[chunk.idx(lx, capped + 1, lz)] === AIR &&
          hash2(x * 1.7 + this.seed, z * 2.3) > (desert || snow ? 0.975 : 0.982)
        ) {
          chunk.blocks[chunk.idx(lx, capped + 1, lz)] =
            vegList[Math.abs(x * 13 + z * 7) % vegList.length];
        }

        // Sparse loot on surface (lucky blocks with grit top) — denser in ruins belt
        const lootChance = biome === "ruins" ? 0.988 : 0.995;
        if (hash2(x + 9, z + this.seed) > lootChance) {
          const ly = capped + 1;
          if (ly < this.sizeY) chunk.blocks[chunk.idx(lx, ly, lz)] = 43;
        }
      }
    }

    this._maybePlaceDungeon(chunk);

    // Re-apply saved edits for this chunk only
    const edits = this._editsByChunk.get(chunkKey(chunk.cx, chunk.cz));
    if (edits) {
      for (const [ex, ey, ez, id] of edits) {
        const lx = ((ex % CHUNK) + CHUNK) % CHUNK;
        const lz = ((ez % CHUNK) + CHUNK) % CHUNK;
        if (ey >= 0 && ey < this.sizeY) chunk.blocks[chunk.idx(lx, ey, lz)] = id;
      }
    }

    chunk.generated = true;
    chunk.dirty = true;
    // Neighbor borders need a remesh once this side exists
    this._dirtyChunk(chunk.cx - 1, chunk.cz);
    this._dirtyChunk(chunk.cx + 1, chunk.cz);
    this._dirtyChunk(chunk.cx, chunk.cz - 1);
    this._dirtyChunk(chunk.cx, chunk.cz + 1);
  }

  /**
   * Rare underground dungeon / ruin chamber. Density rises with distance;
   * ruins biome and hell belt place more often.
   */
  _maybePlaceDungeon(chunk) {
    const wx = chunk.cx * CHUNK + 8;
    const wz = chunk.cz * CHUNK + 8;
    const dist = Math.hypot(wx, wz);
    if (dist < 65) return;
    const biome = this.pickBiome(wx, wz);
    const roll = hash2(chunk.cx * 19.1 + this.seed * 0.01, chunk.cz * 23.7);
    const threshold = biome === "ruins" ? 0.82 : biome === "hell" ? 0.86 : biome === "caves" ? 0.9 : 0.935;
    if (roll < threshold) return;

    this._catalogId("sand");
    const wall = this._dungeonWall || 9;
    const floor = this._dungeonFloor || 3;
    const surface = this.surfaceHeight(wx, wz);
    const baseY = Math.max(4, Math.min(surface - 10, surface - 6));
    const half = 3 + Math.floor(hash2(chunk.cx, chunk.cz) * 2); // 3..4
    const h = 4;

    for (let dz = -half; dz <= half; dz++) {
      for (let dx = -half; dx <= half; dx++) {
        const x = wx + dx;
        const z = wz + dz;
        const lx = ((x % CHUNK) + CHUNK) % CHUNK;
        const lz = ((z % CHUNK) + CHUNK) % CHUNK;
        // Only edit cells that belong to this chunk
        if (Math.floor(x / CHUNK) !== chunk.cx || Math.floor(z / CHUNK) !== chunk.cz) continue;
        const edge = Math.abs(dx) === half || Math.abs(dz) === half;
        for (let dy = 0; dy <= h; dy++) {
          const y = baseY + dy;
          if (y < 1 || y >= this.sizeY) continue;
          const idx = chunk.idx(lx, y, lz);
          if (dy === 0) chunk.blocks[idx] = floor;
          else if (dy === h || edge) chunk.blocks[idx] = wall;
          else chunk.blocks[idx] = AIR;
        }
        // Corner pillars + loot
        if (Math.abs(dx) === half && Math.abs(dz) === half) {
          const py = baseY + 1;
          if (py < this.sizeY) chunk.blocks[chunk.idx(lx, py, lz)] = this._keyToId.get("ruin_pillar") || wall;
        }
      }
    }
    // Center loot + torch-ish light prop
    const clx = ((wx % CHUNK) + CHUNK) % CHUNK;
    const clz = ((wz % CHUNK) + CHUNK) % CHUNK;
    if (Math.floor(wx / CHUNK) === chunk.cx && Math.floor(wz / CHUNK) === chunk.cz) {
      const ly = baseY + 1;
      if (ly < this.sizeY) {
        chunk.blocks[chunk.idx(clx, ly, clz)] = 43; // lucky loot
        if (ly + 1 < this.sizeY) {
          const lamp = this._keyToId.get("lantern") || this._keyToId.get("oil_lamp_bronze");
          if (lamp) chunk.blocks[chunk.idx(clx, ly + 1, clz)] = lamp;
        }
      }
    }
  }

  /** Place hollow furnished keep + spawn inside once origin chunks exist. */
  decorateSpawn() {
    const cx = 0;
    const cz = 0;
    let padY = this.surfaceHeight(cx, cz);

    // Courtyard turf cleared above
    for (let z = cz - 6; z <= cz + 6; z++) {
      for (let x = cx - 6; x <= cx + 6; x++) {
        this.set(x, padY, z, 1, { skipEditLog: true });
        for (let y = padY + 1; y < Math.min(this.sizeY, padY + 10); y++) {
          this.set(x, y, z, AIR, { skipEditLog: true });
        }
      }
    }

    // Low brick courtyard wall (open toward +Z approach)
    for (let z = cz - 6; z <= cz + 5; z++) {
      for (let x = cx - 6; x <= cx + 6; x++) {
        const rim = x === cx - 6 || x === cx + 6 || z === cz - 6 || z === cz + 5;
        const gate = z === cz + 5 && x >= cx - 1 && x <= cx + 1;
        if (rim && !gate) {
          this.set(x, padY + 1, z, 9, { skipEditLog: true });
          if ((x + z) % 3 === 0) this.set(x, padY + 2, z, 9, { skipEditLog: true });
        }
      }
    }

    // Hollow keep shell — brick outside language, plaster / wallpaper / timber inside
    const roomMinX = cx - 4;
    const roomMaxX = cx + 4;
    const roomMinZ = cz - 4;
    const roomMaxZ = cz + 2;
    for (let z = roomMinZ; z <= roomMaxZ; z++) {
      for (let x = roomMinX; x <= roomMaxX; x++) {
        const edge = x === roomMinX || x === roomMaxX || z === roomMinZ || z === roomMaxZ;
        const corner =
          (x === roomMinX || x === roomMaxX) && (z === roomMinZ || z === roomMaxZ);
        // Open doorway on +Z wall (2 wide × 2 high)
        const doorway = z === roomMaxZ && x >= cx - 1 && x <= cx;

        // Floor: stone threshold near door, planks inside
        const nearDoor = z >= roomMaxZ - 1;
        this.set(x, padY, z, nearDoor ? 14 : 10, { skipEditLog: true });

        for (let y = 1; y <= 4; y++) {
          if (doorway && y <= 2) {
            this.set(x, padY + y, z, AIR, { skipEditLog: true });
            continue;
          }
          if (!edge) {
            this.set(x, padY + y, z, AIR, { skipEditLog: true });
            continue;
          }
          // Windows mid-height on side walls
          const sideWindow =
            y === 2 &&
            (x === roomMinX || x === roomMaxX) &&
            z > roomMinZ + 1 &&
            z < roomMaxZ - 1;
          const backWindow =
            y === 2 && z === roomMinZ && x !== roomMinX && x !== roomMaxX && x % 2 === 0;

          let wallId = 12; // plaster
          if (corner) wallId = 19; // half-timber posts
          else if (y === 1) wallId = 13; // wood wainscot
          else if (y === 3 && !sideWindow && !backWindow) wallId = 17; // rose wallpaper band
          else if (y === 4) wallId = 9; // brick eaves course
          if (sideWindow || backWindow) wallId = 16;

          this.set(x, padY + y, z, wallId, { skipEditLog: true });
        }
        // Roof + battlement ring
        this.set(x, padY + 5, z, edge ? 20 : 13, { skipEditLog: true });
        if (corner) {
          this.set(x, padY + 6, z, 9, { skipEditLog: true });
        }
      }
    }

    // Door leaf (non-solid) against jamb — walk straight in
    this.set(cx - 1, padY + 1, roomMaxZ, 39, { skipEditLog: true });

    // Interior furniture — readable room when you spawn inside
    this.set(cx, padY + 1, cz, 41, { skipEditLog: true }); // gold runner center
    this.set(cx, padY + 1, cz - 1, 29, { skipEditLog: true });
    this.set(cx, padY + 1, cz + 1, 29, { skipEditLog: true });
    this.set(cx - 1, padY + 1, cz, 30, { skipEditLog: true });
    this.set(cx + 1, padY + 1, cz, 30, { skipEditLog: true });

    this.set(cx - 2, padY + 1, cz - 1, 22, { skipEditLog: true }); // table
    this.set(cx - 3, padY + 1, cz - 1, 21, { skipEditLog: true }); // chair
    this.set(cx - 2, padY + 1, cz, 36, { skipEditLog: true }); // stool
    this.set(cx + 2, padY + 1, cz - 2, 23, { skipEditLog: true }); // bed
    this.set(cx + 3, padY + 1, cz - 2, 23, { skipEditLog: true });
    this.set(cx + 3, padY + 1, cz - 1, 24, { skipEditLog: true }); // chest
    this.set(cx - 3, padY + 1, cz - 2, 25, { skipEditLog: true }); // bookshelf
    this.set(cx - 3, padY + 1, cz + 1, 34, { skipEditLog: true }); // stove
    this.set(cx + 3, padY + 1, cz + 1, 27, { skipEditLog: true }); // cabinet
    this.set(cx + 2, padY + 1, cz + 1, 42, { skipEditLog: true }); // crate
    this.set(cx - 1, padY + 1, cz - 2, 35, { skipEditLog: true }); // desk
    this.set(cx, padY + 1, cz - 2, 36, { skipEditLog: true });
    this.set(cx + 1, padY + 1, roomMinZ + 1, 31, { skipEditLog: true }); // lantern
    this.set(cx - 2, padY + 1, roomMaxZ - 1, 31, { skipEditLog: true });
    this.set(cx + 3, padY + 1, cz - 3, 32, { skipEditLog: true }); // plant
    this.set(roomMinX + 1, padY + 1, roomMinZ + 1, 40, { skipEditLog: true }); // banner
    this.set(roomMaxX - 1, padY + 1, roomMinZ + 1, 40, { skipEditLog: true });
    this.set(roomMinX + 1, padY + 1, cz + 1, 37, { skipEditLog: true }); // curtains by windows
    this.set(roomMaxX - 1, padY + 1, cz + 1, 37, { skipEditLog: true });
    this.set(cx + 1, padY + 1, cz - 3, 28, { skipEditLog: true }); // throne accent

    // Corner brick pillars outside keep
    for (const [px, pz] of [
      [roomMinX - 1, roomMinZ - 1],
      [roomMaxX + 1, roomMinZ - 1],
      [roomMinX - 1, roomMaxZ + 1],
      [roomMaxX + 1, roomMaxZ + 1],
    ]) {
      for (let h = 1; h <= 5; h++) this.set(px, padY + h, pz, 9, { skipEditLog: true });
      this.set(px, padY + 6, pz, 20, { skipEditLog: true });
    }

    // Stone path from door into courtyard
    for (let z = roomMaxZ + 1; z <= cz + 5; z++) {
      this.set(cx - 1, padY, z, 14, { skipEditLog: true });
      this.set(cx, padY, z, 14, { skipEditLog: true });
      this.set(cx + 1, padY, z, 14, { skipEditLog: true });
    }

    // Showcase loot just outside
    this.set(cx + 3, padY + 1, cz + 4, 43, { skipEditLog: true });
    this.set(cx - 3, padY + 1, cz + 4, 43, { skipEditLog: true });

    // Landmark tower — hollow with doorway + floors so you can enter
    const tx = 18;
    const tz = -16;
    const baseY = this.surfaceHeight(tx, tz);
    for (let ty = 1; ty <= 16; ty++) {
      const r = ty < 5 ? 2 : ty < 11 ? 1 : 0;
      for (let oz = -r; oz <= r; oz++) {
        for (let ox = -r; ox <= r; ox++) {
          const onShell = Math.abs(ox) === r || Math.abs(oz) === r || r === 0;
          const doorCut = ty <= 2 && r === 2 && oz === r && Math.abs(ox) <= 0;
          if (onShell && !doorCut) {
            this.set(tx + ox, baseY + ty, tz + oz, 20, { skipEditLog: true });
          } else if (!onShell && (ty === 1 || ty === 6 || ty === 11)) {
            this.set(tx + ox, baseY + ty, tz + oz, 14, { skipEditLog: true });
          }
        }
      }
      if (ty % 5 === 0) this.set(tx, baseY + ty, tz, 8, { skipEditLog: true });
    }
    this.set(tx, baseY + 1, tz + 2, 39, { skipEditLog: true });

    // Suburban house + attached garage showcase (east of keep)
    this.buildHouseWithGarage(12, 8);

    // Spawn inside the keep, facing the furnished back wall (yaw 0 → -Z)
    this.spawn = {
      x: cx + 0.5,
      y: padY + 1.05,
      z: cz + 0.5,
      yaw: 0,
      pitch: -0.05,
    };
  }

  /**
   * Hollow cottage with attached open-bay garage.
   * Origin (hx, hz) is roughly the front-left of the house footprint.
   */
  buildHouseWithGarage(hx, hz) {
    const baseY = this.surfaceHeight(hx + 3, hz + 2);
    const opt = { skipEditLog: true };

    // Clear pad + driveway yard
    for (let z = hz - 2; z <= hz + 10; z++) {
      for (let x = hx - 2; x <= hx + 12; x++) {
        this.set(x, baseY, z, 1, opt);
        for (let y = baseY + 1; y < Math.min(this.sizeY, baseY + 9); y++) {
          this.set(x, y, z, AIR, opt);
        }
      }
    }

    // —— House body (living + bedroom) ——
    // Footprint: x hx..hx+6, z hz..hz+5
    const hMinX = hx;
    const hMaxX = hx + 6;
    const hMinZ = hz;
    const hMaxZ = hz + 5;
    for (let z = hMinZ; z <= hMaxZ; z++) {
      for (let x = hMinX; x <= hMaxX; x++) {
        const edge = x === hMinX || x === hMaxX || z === hMinZ || z === hMaxZ;
        const corner =
          (x === hMinX || x === hMaxX) && (z === hMinZ || z === hMaxZ);
        // Front door on +Z, living-room side (left half)
        const frontDoor = z === hMaxZ && x >= hx + 1 && x <= hx + 2;
        // Interior doorway into garage wall (right wall cut later via garage join)
        const garageJoin = x === hMaxX && z >= hz + 2 && z <= hz + 3;

        this.set(x, baseY, z, 10, opt); // plank floor

        for (let y = 1; y <= 3; y++) {
          if ((frontDoor && y <= 2) || (garageJoin && y <= 2)) {
            this.set(x, baseY + y, z, AIR, opt);
            continue;
          }
          if (!edge) {
            this.set(x, baseY + y, z, AIR, opt);
            continue;
          }
          const frontWin =
            y === 2 && z === hMaxZ && (x === hx + 4 || x === hx + 5);
          const sideWin =
            y === 2 &&
            x === hMinX &&
            (z === hz + 1 || z === hz + 3);
          const backWin = y === 2 && z === hMinZ && x === hx + 3;

          let wallId = 12; // plaster
          if (corner) wallId = 19;
          else if (y === 1) wallId = 13;
          else if (y === 3) wallId = 18; // sage wallpaper band
          if (frontWin || sideWin || backWin) wallId = 16;
          this.set(x, baseY + y, z, wallId, opt);
        }

        // Simple pitched roof (stepped wood + brick ridge)
        const roofY = baseY + 4;
        this.set(x, roofY, z, 13, opt);
        if (!edge || corner) this.set(x, roofY + 1, z, 9, opt);
        if (x === hx + 3) this.set(x, roofY + 2, z, 9, opt); // ridge
      }
    }

    // Front door leaf
    this.set(hx + 1, baseY + 1, hMaxZ, 39, opt);

    // Living room (left / front)
    this.set(hx + 1, baseY + 1, hz + 3, 30, opt); // blue carpet
    this.set(hx + 2, baseY + 1, hz + 3, 30, opt);
    this.set(hx + 1, baseY + 1, hz + 2, 22, opt); // table
    this.set(hx + 2, baseY + 1, hz + 2, 21, opt); // chair
    this.set(hx + 1, baseY + 1, hz + 1, 26, opt); // sofa
    this.set(hx + 3, baseY + 1, hz + 1, 31, opt); // lantern
    this.set(hx + 1, baseY + 1, hz + 4, 32, opt); // plant by door

    // Bedroom / back-right of house
    this.set(hx + 4, baseY + 1, hz + 1, 29, opt); // red carpet
    this.set(hx + 5, baseY + 1, hz + 1, 29, opt);
    this.set(hx + 5, baseY + 1, hz + 2, 23, opt); // bed
    this.set(hx + 4, baseY + 1, hz + 2, 24, opt); // chest
    this.set(hx + 5, baseY + 1, hz + 3, 27, opt); // cabinet
    this.set(hx + 4, baseY + 1, hz + 3, 25, opt); // bookshelf
    this.set(hx + 3, baseY + 1, hz + 4, 35, opt); // desk near front window
    this.set(hx + 5, baseY + 1, hz + 4, 37, opt); // curtain

    // Partial interior divider (half wall between living & bedroom)
    this.set(hx + 3, baseY + 1, hz + 2, 13, opt);
    this.set(hx + 3, baseY + 2, hz + 2, 13, opt);

    // —— Attached garage (right of house) ——
    // Footprint: x hx+6..hx+10, z hz+1..hz+5  (shares wall at hx+6)
    const gMinX = hx + 6;
    const gMaxX = hx + 10;
    const gMinZ = hz + 1;
    const gMaxZ = hz + 5;
    for (let z = gMinZ; z <= gMaxZ; z++) {
      for (let x = gMinX; x <= gMaxX; x++) {
        const edge = x === gMinX || x === gMaxX || z === gMinZ || z === gMaxZ;
        // Wide garage bay on +Z
        const bay = z === gMaxZ && x >= hx + 7 && x <= hx + 9;
        // Opening into house
        const toHouse = x === gMinX && z >= hz + 2 && z <= hz + 3;

        this.set(x, baseY, z, 14, opt); // stone-tile "concrete" floor

        for (let y = 1; y <= 3; y++) {
          if ((bay && y <= 2) || (toHouse && y <= 2)) {
            this.set(x, baseY + y, z, AIR, opt);
            continue;
          }
          if (!edge) {
            this.set(x, baseY + y, z, AIR, opt);
            continue;
          }
          const sideWin =
            y === 2 && x === gMaxX && (z === hz + 2 || z === hz + 3);
          let wallId = 9; // keep brick garage shell
          if (y === 3) wallId = 20; // castle trim eaves
          if (sideWin) wallId = 16;
          // Don't double-fill shared house wall cells that are already plaster —
          // overwrite join wall with brick except the doorway cut (already AIR).
          this.set(x, baseY + y, z, wallId, opt);
        }
        // Flat garage roof (lower than house ridge)
        this.set(x, baseY + 4, z, 20, opt);
      }
    }

    // Garage door rails (visual lintel + side posts)
    this.set(hx + 7, baseY + 3, gMaxZ, 20, opt);
    this.set(hx + 8, baseY + 3, gMaxZ, 20, opt);
    this.set(hx + 9, baseY + 3, gMaxZ, 20, opt);
    this.set(hx + 6, baseY + 1, gMaxZ, 20, opt);
    this.set(hx + 6, baseY + 2, gMaxZ, 20, opt);
    this.set(hx + 10, baseY + 1, gMaxZ, 20, opt);
    this.set(hx + 10, baseY + 2, gMaxZ, 20, opt);

    // Garage clutter
    this.set(hx + 7, baseY + 1, hz + 2, 33, opt); // barrel
    this.set(hx + 7, baseY + 1, hz + 3, 42, opt); // crate
    this.set(hx + 9, baseY + 1, hz + 2, 42, opt);
    this.set(hx + 9, baseY + 1, hz + 3, 33, opt);
    this.set(hx + 8, baseY + 1, hz + 2, 34, opt); // stove / workbench stand-in
    this.set(hx + 8, baseY + 1, hz + 4, 31, opt); // lantern
    this.set(hx + 9, baseY + 1, hz + 4, 43, opt); // loot on the bench shelf vibe

    // Driveway apron + path to house door
    for (let z = gMaxZ + 1; z <= gMaxZ + 3; z++) {
      for (let x = hx + 7; x <= hx + 9; x++) {
        this.set(x, baseY, z, 14, opt);
      }
    }
    for (let z = hMaxZ + 1; z <= hMaxZ + 2; z++) {
      this.set(hx + 1, baseY, z, 14, opt);
      this.set(hx + 2, baseY, z, 14, opt);
    }
    // Connect drive to door with a short walk
    for (let x = hx + 3; x <= hx + 6; x++) {
      this.set(x, baseY, hMaxZ + 1, 14, opt);
    }

    // Porch lanterns
    this.set(hx, baseY + 1, hMaxZ + 1, 31, opt);
    this.set(hx + 3, baseY + 1, hMaxZ + 1, 31, opt);

    // Strip leftover trees around the lot so the facade reads clean
    for (let z = hz - 4; z <= hz + 14; z++) {
      for (let x = hx - 4; x <= hx + 14; x++) {
        for (let y = baseY + 1; y < baseY + 14; y++) {
          const id = this.get(x, y, z);
          if (id === 4 || id === 5) this.set(x, y, z, AIR, opt);
        }
      }
    }
  }

  generate(seed = 1) {
    this.seed = seed;
    this.clearAllChunks();
    this._edited.clear();
    this._editsByChunk.clear();
    // Bootstrap chunks around the keep (sync for first paint)
    this.ensureRadius(0, 0, LOAD_RADIUS, true);
    this.decorateSpawn();
    this.ensureRadius(this.spawn.x, this.spawn.z, LOAD_RADIUS, true);
    this.rebuildDirty(99);
  }

  clearAllChunks() {
    for (const chunk of this.chunks.values()) {
      this._disposeChunk(chunk);
    }
    this.chunks.clear();
    this._meshQueue = [];
    this._genQueue = [];
    this._lastPlayerChunk = { cx: NaN, cz: NaN };
  }

  _disposeChunk(chunk) {
    if (chunk.mesh) {
      this.chunkGroup.remove(chunk.mesh);
      chunk.mesh.geometry.dispose();
      // Shared terrain atlas material — never dispose here
      chunk.mesh = null;
    }
    while (chunk.furniture.children.length) {
      const child = chunk.furniture.children.pop();
      disposeFurnitureProp(child);
    }
    this.chunkGroup.remove(chunk.furniture);
  }

  _queueGen(chunk) {
    if (!chunk.generated && !this._genQueue.includes(chunk)) this._genQueue.push(chunk);
  }

  /**
   * @param {boolean} sync when true, generate immediately (title → play).
   */
  ensureRadius(wx, wz, radius, sync = false) {
    const { cx, cz } = this.worldToChunk(wx, wz);
    for (let dz = -radius; dz <= radius; dz++) {
      for (let dx = -radius; dx <= radius; dx++) {
        const chunk = this.getChunk(cx + dx, cz + dz, true);
        if (!chunk.generated) {
          if (sync) this.generateChunk(chunk);
          else this._queueGen(chunk);
        }
        if (chunk.generated && chunk.dirty) this._queueMesh(chunk);
      }
    }
  }

  /**
   * Stream chunks as the player walks. Call every frame.
   * Spreads generation + meshing so low-end devices don't hitch.
   */
  updateChunks(wx, wz) {
    const { cx, cz } = this.worldToChunk(wx, wz);

    // Sync + mesh a 3×3 under the player so ground is never invisible
    this.ensureRadius(wx, wz, 1, true);
    for (let dz = -1; dz <= 1; dz++) {
      for (let dx = -1; dx <= 1; dx++) {
        const near = this.getChunk(cx + dx, cz + dz, false);
        if (!near?.dirty) continue;
        this._buildChunkMesh(near);
        near.dirty = false;
        this._meshQueue = this._meshQueue.filter((c) => c !== near);
      }
    }

    if (cx !== this._lastPlayerChunk.cx || cz !== this._lastPlayerChunk.cz) {
      this._lastPlayerChunk = { cx, cz };
      // Outer ring streams in over subsequent frames
      this.ensureRadius(wx, wz, LOAD_RADIUS, false);

      // Drop anything outside the live ring so RAM stays flat on phones
      for (const [key, chunk] of [...this.chunks]) {
        if (Math.abs(chunk.cx - cx) > LOAD_RADIUS || Math.abs(chunk.cz - cz) > LOAD_RADIUS) {
          this._disposeChunk(chunk);
          this.chunks.delete(key);
          this._meshQueue = this._meshQueue.filter((c) => c !== chunk);
          this._genQueue = this._genQueue.filter((c) => c !== chunk);
        }
      }
    } else {
      this.ensureRadius(wx, wz, LOAD_RADIUS, false);
    }

    this.rebuildGen(GEN_PER_FRAME);
    this.rebuildDirty(MESHES_PER_FRAME);
  }

  rebuildGen(budget = GEN_PER_FRAME) {
    let n = 0;
    while (n < budget && this._genQueue.length) {
      const chunk = this._genQueue.shift();
      if (!chunk || !this.chunks.has(chunkKey(chunk.cx, chunk.cz))) continue;
      if (chunk.generated) continue;
      this.generateChunk(chunk);
      this._queueMesh(chunk);
      n++;
    }
  }

  /** @deprecated use updateChunks — kept so old calls don't crash */
  rebuildMesh() {
    this.rebuildDirty(99);
  }

  rebuildDirty(budget = MESHES_PER_FRAME) {
    let built = 0;
    while (built < budget && this._meshQueue.length) {
      const chunk = this._meshQueue.shift();
      if (!chunk || !this.chunks.has(chunkKey(chunk.cx, chunk.cz))) continue;
      if (!chunk.dirty) continue;
      this._buildChunkMesh(chunk);
      chunk.dirty = false;
      built++;
    }
  }

  _neighborId(chunk, lx, y, lz, dx, dy, dz) {
    const ny = y + dy;
    if (ny < 0) return 11;
    if (ny >= this.sizeY) return AIR;
    const nlx = lx + dx;
    const nlz = lz + dz;
    if (nlx >= 0 && nlx < CHUNK && nlz >= 0 && nlz < CHUNK) {
      return chunk.blocks[chunk.idx(nlx, ny, nlz)];
    }
    return this.get(chunk.cx * CHUNK + nlx, ny, chunk.cz * CHUNK + nlz);
  }

  _buildChunkMesh(chunk) {
    const positions = [];
    const normals = [];
    const colors = [];
    const uvs = [];
    const indices = [];
    let v = 0;
    const baseX = chunk.cx * CHUNK;
    const baseZ = chunk.cz * CHUNK;

    // Clear furniture — shared geo/mats must not be disposed
    while (chunk.furniture.children.length) {
      const child = chunk.furniture.children.pop();
      disposeFurnitureProp(child);
    }

    for (let y = 0; y < this.sizeY; y++) {
      for (let lz = 0; lz < CHUNK; lz++) {
        for (let lx = 0; lx < CHUNK; lx++) {
          const id = chunk.blocks[chunk.idx(lx, y, lz)];
          if (!id || !BLOCKS[id]) continue;
          const wx = baseX + lx;
          const wz = baseZ + lz;

          if (isShaped(id)) {
            const def = BLOCKS[id];
            const prop = createFurnitureMesh(def.shape, def.color, def.material || null);
            prop.position.set(wx + 0.5, y, wz + 0.5);
            chunk.furniture.add(prop);
            continue;
          }

          const def = BLOCKS[id];
          const glass = !def.opaque;
          const tileBase = faceTileIndex(id, [0, 1, 0]);
          const cr = ((def.color >> 16) & 255) / 255;
          const cg = ((def.color >> 8) & 255) / 255;
          const cb = (def.color & 255) / 255;

          for (const face of FACES) {
            const neighbor = this._neighborId(chunk, lx, y, lz, face.dir[0], face.dir[1], face.dir[2]);
            if (isOpaque(neighbor)) continue;

            const shade = 0.72 + 0.28 * Math.max(0, face.n[1]) + 0.1 * Math.max(0, face.n[0]);
            const alphaBoost = glass ? 0.85 : 1;
            const tile = faceTileIndex(id, face.dir) || tileBase;
            const faceUV = tileUVs(tile);
            const tr = shade * alphaBoost * cr;
            const tg = shade * alphaBoost * cg;
            const tb = shade * alphaBoost * cb;
            for (let i = 0; i < 4; i++) {
              const [ex, ey, ez] = face.e[i];
              positions.push(wx + ex, y + ey, wz + ez);
              normals.push(face.n[0], face.n[1], face.n[2]);
              colors.push(tr, tg, tb);
              uvs.push(faceUV[i][0], faceUV[i][1]);
            }
            indices.push(v, v + 1, v + 2, v, v + 2, v + 3);
            v += 4;
          }
        }
      }
    }

    if (chunk.mesh) {
      this.chunkGroup.remove(chunk.mesh);
      chunk.mesh.geometry.dispose();
      // Shared atlas material — do not dispose the map
      chunk.mesh = null;
    }

    if (!positions.length) return;

    const geo = new THREE.BufferGeometry();
    geo.setAttribute("position", new THREE.Float32BufferAttribute(positions, 3));
    geo.setAttribute("normal", new THREE.Float32BufferAttribute(normals, 3));
    geo.setAttribute("color", new THREE.Float32BufferAttribute(colors, 3));
    geo.setAttribute("uv", new THREE.Float32BufferAttribute(uvs, 2));
    geo.setIndex(indices);
    geo.computeBoundingSphere();
    if (!this._terrainMat) {
      this._terrainMat = new THREE.MeshLambertMaterial({
        map: getBlockAtlas(),
        vertexColors: true,
        // Keep FrontSide once windings are CCW; DoubleSide as safety for atlas UVs
        side: THREE.FrontSide,
      });
    }
    chunk.mesh = new THREE.Mesh(geo, this._terrainMat);
    this.chunkGroup.add(chunk.mesh);
  }

  raycast(origin, direction, maxDist = 7) {
    let x = Math.floor(origin.x);
    let y = Math.floor(origin.y);
    let z = Math.floor(origin.z);

    const stepX = direction.x > 0 ? 1 : direction.x < 0 ? -1 : 0;
    const stepY = direction.y > 0 ? 1 : direction.y < 0 ? -1 : 0;
    const stepZ = direction.z > 0 ? 1 : direction.z < 0 ? -1 : 0;

    const tDeltaX = stepX !== 0 ? Math.abs(1 / direction.x) : Infinity;
    const tDeltaY = stepY !== 0 ? Math.abs(1 / direction.y) : Infinity;
    const tDeltaZ = stepZ !== 0 ? Math.abs(1 / direction.z) : Infinity;

    let tMaxX =
      stepX > 0
        ? (Math.floor(origin.x) + 1 - origin.x) * tDeltaX
        : stepX < 0
          ? (origin.x - Math.floor(origin.x)) * tDeltaX
          : Infinity;
    let tMaxY =
      stepY > 0
        ? (Math.floor(origin.y) + 1 - origin.y) * tDeltaY
        : stepY < 0
          ? (origin.y - Math.floor(origin.y)) * tDeltaY
          : Infinity;
    let tMaxZ =
      stepZ > 0
        ? (Math.floor(origin.z) + 1 - origin.z) * tDeltaZ
        : stepZ < 0
          ? (origin.z - Math.floor(origin.z)) * tDeltaZ
          : Infinity;

    let dist = 0;
    let face = [0, 0, 0];

    for (let i = 0; i < 80; i++) {
      if (this.inBounds(x, y, z)) {
        const id = this.get(x, y, z);
        if (id && (isSolid(id) || isShaped(id))) {
          return { x, y, z, face, dist };
        }
      }
      if (tMaxX < tMaxY) {
        if (tMaxX < tMaxZ) {
          dist = tMaxX;
          tMaxX += tDeltaX;
          x += stepX;
          face = [-stepX, 0, 0];
        } else {
          dist = tMaxZ;
          tMaxZ += tDeltaZ;
          z += stepZ;
          face = [0, 0, -stepZ];
        }
      } else if (tMaxY < tMaxZ) {
        dist = tMaxY;
        tMaxY += tDeltaY;
        y += stepY;
        face = [0, -stepY, 0];
      } else {
        dist = tMaxZ;
        tMaxZ += tDeltaZ;
        z += stepZ;
        face = [0, 0, -stepZ];
      }
      if (dist > maxDist) break;
    }
    return null;
  }

  serialize() {
    return {
      seed: this.seed,
      spawn: this.spawn,
      edits: Array.from(this._edited.entries()),
      streaming: true,
    };
  }

  load(data) {
    if (!data) return false;
    this.seed = data.seed || 1;
    this.spawn = data.spawn || this.spawn;
    const edits = new Map(data.edits || []);
    this.clearAllChunks();
    this._edited.clear();
    this._editsByChunk.clear();
    this.ensureRadius(this.spawn.x, this.spawn.z, LOAD_RADIUS, true);
    this.decorateSpawn();
    // Player edits win over procedural keep
    for (const [key, id] of edits) {
      const [ex, ey, ez] = key.split(",").map(Number);
      this.set(ex, ey, ez, id);
    }
    this._rebuildEditIndex(edits);
    this.rebuildDirty(99);
    return true;
  }
}
