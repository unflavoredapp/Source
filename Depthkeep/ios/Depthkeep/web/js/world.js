import * as THREE from "three";
import { AIR, BLOCKS, isOpaque, isShaped, isSolid } from "./blocks.js";
import { createFurnitureMesh } from "./furniture.js";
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
    this.blocks = new Uint8Array(CHUNK * WORLD_H * CHUNK);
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
    return Math.min(this.sizeY - 8, Math.max(7, Math.floor(9 + a * 6 + b * 4 + c * 3)));
  }

  generateChunk(chunk) {
    if (chunk.generated) return;
    const sx = this.seed * 17.13;
    const sz = this.seed * 29.71;
    const baseX = chunk.cx * CHUNK;
    const baseZ = chunk.cz * CHUNK;

    for (let lz = 0; lz < CHUNK; lz++) {
      for (let lx = 0; lx < CHUNK; lx++) {
        const x = baseX + lx;
        const z = baseZ + lz;
        const capped = this.surfaceHeight(x, z);
        for (let y = 0; y < this.sizeY; y++) {
          let id = AIR;
          if (y === 0) id = 11;
          else if (y < capped - 5) {
            const oreRoll = hash2(x * 3.1 + y, z * 5.7 + this.seed);
            if (y < 10 && oreRoll > 0.97) id = 8;
            else if (y < 16 && oreRoll > 0.93) id = 7;
            else if (oreRoll > 0.88) id = 6;
            else id = 3;
          } else if (y < capped) id = 2;
          else if (y === capped) id = capped > 28 ? 3 : 1;
          chunk.blocks[chunk.idx(lx, y, lz)] = id;
        }

        // Trees sit on solid turf (no floating canopy over empty air)
        const distOrigin = Math.hypot(x, z);
        if (distOrigin > 14 && capped < 22 && hash2(x + this.seed, z - this.seed) > 0.975) {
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

        // Sparse loot on surface (lucky blocks with grit top)
        if (hash2(x + 9, z + this.seed) > 0.995) {
          const ly = capped + 1;
          if (ly < this.sizeY) chunk.blocks[chunk.idx(lx, ly, lz)] = 43;
        }
      }
    }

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

  /** Place keep + spawn once origin chunks exist. */
  decorateSpawn() {
    const cx = 0;
    const cz = 0;
    let padY = this.surfaceHeight(cx, cz);
    // Courtyard
    for (let z = cz - 4; z <= cz + 4; z++) {
      for (let x = cx - 4; x <= cx + 4; x++) {
        this.set(x, padY, z, 1, { skipEditLog: true });
        for (let y = padY + 1; y < Math.min(this.sizeY, padY + 8); y++) {
          this.set(x, y, z, AIR, { skipEditLog: true });
        }
      }
    }
    const roomMinX = cx - 3;
    const roomMaxX = cx + 3;
    const roomMinZ = cz - 3;
    const roomMaxZ = cz + 1;
    for (let z = roomMinZ; z <= roomMaxZ; z++) {
      for (let x = roomMinX; x <= roomMaxX; x++) {
        this.set(x, padY, z, 10, { skipEditLog: true });
        const edge = x === roomMinX || x === roomMaxX || z === roomMinZ || z === roomMaxZ;
        const doorway = z === roomMaxZ && x >= cx - 1 && x <= cx;
        for (let y = 1; y <= 3; y++) {
          if (edge && !doorway) {
            const windowSlot =
              y === 2 && (x === roomMinX || x === roomMaxX) && z > roomMinZ && z < roomMaxZ;
            this.set(x, padY + y, z, windowSlot ? 16 : 12, { skipEditLog: true });
          } else {
            this.set(x, padY + y, z, AIR, { skipEditLog: true });
          }
        }
        this.set(x, padY + 4, z, 13, { skipEditLog: true });
      }
    }
    this.set(cx - 1, padY + 1, roomMaxZ, 39, { skipEditLog: true });
    this.set(cx, padY + 1, cz - 1, 29, { skipEditLog: true });
    this.set(cx + 1, padY + 1, cz - 1, 29, { skipEditLog: true });
    this.set(cx - 1, padY + 1, cz - 2, 22, { skipEditLog: true });
    this.set(cx - 2, padY + 1, cz - 2, 21, { skipEditLog: true });
    this.set(cx + 2, padY + 1, cz - 2, 23, { skipEditLog: true });
    this.set(cx + 2, padY + 1, cz - 1, 24, { skipEditLog: true });
    this.set(cx - 2, padY + 1, cz - 1, 25, { skipEditLog: true });
    this.set(cx + 1, padY + 1, roomMinZ + 1, 31, { skipEditLog: true });
    this.set(cx - 4, padY + 1, cz - 4, 9, { skipEditLog: true });
    this.set(cx - 4, padY + 2, cz - 4, 9, { skipEditLog: true });
    this.set(cx + 4, padY + 1, cz - 4, 9, { skipEditLog: true });
    this.set(cx + 4, padY + 2, cz - 4, 9, { skipEditLog: true });

    // Showcase loot blocks near keep (detail texture on top)
    this.set(cx + 2, padY + 1, cz + 3, 43, { skipEditLog: true });
    this.set(cx - 2, padY + 1, cz + 3, 43, { skipEditLog: true });

    // Landmark tower
    const tx = 18;
    const tz = -16;
    const baseY = this.surfaceHeight(tx, tz);
    for (let ty = 1; ty <= 16; ty++) {
      const r = ty < 5 ? 2 : ty < 11 ? 1 : 0;
      for (let oz = -r; oz <= r; oz++) {
        for (let ox = -r; ox <= r; ox++) {
          if (Math.abs(ox) === r || Math.abs(oz) === r || r === 0) {
            this.set(tx + ox, baseY + ty, tz + oz, 20, { skipEditLog: true });
          }
        }
      }
      if (ty % 5 === 0) this.set(tx, baseY + ty, tz, 8, { skipEditLog: true });
    }

    // Lookout spawn
    const spawnX = -8;
    const spawnZ = 10;
    let spawnY = this.surfaceHeight(spawnX, spawnZ) + 1;
    for (let oz = -2; oz <= 2; oz++) {
      for (let ox = -2; ox <= 2; ox++) {
        this.set(spawnX + ox, spawnY - 1, spawnZ + oz, 14, { skipEditLog: true });
        for (let oy = 0; oy < 4; oy++) {
          this.set(spawnX + ox, spawnY + oy, spawnZ + oz, AIR, { skipEditLog: true });
        }
      }
    }
    this.spawn = { x: spawnX + 0.5, y: spawnY + 0.05, z: spawnZ + 0.5 };
  }

  generate(seed = 1) {
    this.seed = seed;
    this.clearAllChunks();
    this._edited.clear();
    this._editsByChunk.clear();
    // Bootstrap chunks around origin / spawn ridge (sync for first paint)
    this.ensureRadius(-8, 10, LOAD_RADIUS, true);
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
      child.traverse((o) => {
        o.geometry?.dispose();
        if (o.material) {
          if (Array.isArray(o.material)) o.material.forEach((m) => m.dispose());
          else o.material.dispose();
        }
      });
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

    // Clear furniture
    while (chunk.furniture.children.length) {
      const child = chunk.furniture.children.pop();
      child.traverse((o) => {
        o.geometry?.dispose();
        if (o.material) {
          if (Array.isArray(o.material)) o.material.forEach((m) => m.dispose());
          else o.material.dispose();
        }
      });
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
            const prop = createFurnitureMesh(def.shape, def.color);
            prop.position.set(wx + 0.5, y, wz + 0.5);
            chunk.furniture.add(prop);
            continue;
          }

          const glass = id === 16;
          const tileBase = faceTileIndex(id, [0, 1, 0]);

          for (const face of FACES) {
            const neighbor = this._neighborId(chunk, lx, y, lz, face.dir[0], face.dir[1], face.dir[2]);
            if (isOpaque(neighbor)) continue;

            const shade = 0.72 + 0.28 * Math.max(0, face.n[1]) + 0.1 * Math.max(0, face.n[0]);
            const alphaBoost = glass ? 0.85 : 1;
            const tile = faceTileIndex(id, face.dir) || tileBase;
            const faceUV = tileUVs(tile);
            for (let i = 0; i < 4; i++) {
              const [ex, ey, ez] = face.e[i];
              positions.push(wx + ex, y + ey, wz + ez);
              normals.push(face.n[0], face.n[1], face.n[2]);
              colors.push(shade * alphaBoost, shade * alphaBoost, shade * alphaBoost);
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
