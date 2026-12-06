import * as THREE from "three";
import { AIR, BLOCKS, blockColor, isOpaque, isShaped, isSolid } from "./blocks.js";
import { createFurnitureMesh } from "./furniture.js";

export const WORLD_W = 56;
export const WORLD_H = 40;
export const WORLD_D = 56;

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

export class World {
  constructor(scene) {
    this.scene = scene;
    this.sizeX = WORLD_W;
    this.sizeY = WORLD_H;
    this.sizeZ = WORLD_D;
    this.blocks = new Uint8Array(this.sizeX * this.sizeY * this.sizeZ);
    this.mesh = null;
    this.furnitureGroup = new THREE.Group();
    this.scene.add(this.furnitureGroup);
    this.dirty = true;
    this.spawn = { x: WORLD_W / 2, y: 20, z: WORLD_D / 2 };
  }

  idx(x, y, z) {
    return y * this.sizeX * this.sizeZ + z * this.sizeX + x;
  }

  inBounds(x, y, z) {
    return x >= 0 && y >= 0 && z >= 0 && x < this.sizeX && y < this.sizeY && z < this.sizeZ;
  }

  get(x, y, z) {
    if (!this.inBounds(x, y, z)) return 11; // bedrock-like outside
    return this.blocks[this.idx(x, y, z)];
  }

  set(x, y, z, id) {
    if (!this.inBounds(x, y, z)) return false;
    if (this.get(x, y, z) === 11 && id === AIR) return false;
    this.blocks[this.idx(x, y, z)] = id;
    this.dirty = true;
    return true;
  }

  generate(seed = 1) {
    const sx = seed * 17.13;
    const sz = seed * 29.71;
    const cx0 = this.sizeX / 2;
    const cz0 = this.sizeZ / 2;
    for (let z = 0; z < this.sizeZ; z++) {
      for (let x = 0; x < this.sizeX; x++) {
        // Mountain ridges + deep central valley (CMZ-style verticality)
        const hNoise = fbm(x + sx, z + sz);
        const ridge = Math.abs(fbm(x * 0.7 + sx * 2, z * 0.7 + sz * 2) - 0.5) * 2;
        const dx = (x - cx0) / cx0;
        const dz = (z - cz0) / cz0;
        const valley = Math.min(1, Math.hypot(dx * 1.1, dz * 0.85));
        const surface = Math.floor(
          6 + hNoise * 10 + ridge * 18 + valley * 12
        );
        const capped = Math.min(this.sizeY - 6, surface);
        for (let y = 0; y < this.sizeY; y++) {
          let id = AIR;
          if (y === 0) id = 11;
          else if (y < capped - 5) {
            const oreRoll = hash2(x * 3.1 + y, z * 5.7 + seed);
            if (y < 10 && oreRoll > 0.97) id = 8;
            else if (y < 16 && oreRoll > 0.93) id = 7;
            else if (oreRoll > 0.88) id = 6;
            else id = 3;
          } else if (y < capped) id = 2;
          else if (y === capped) id = capped > 28 ? 3 : 1; // rocky peaks
          this.blocks[this.idx(x, y, z)] = id;
        }

        // Forested slopes
        const distCenter = Math.hypot(x - cx0, z - cz0);
        if (
          distCenter > 10 &&
          capped < 30 &&
          capped + 5 < this.sizeY &&
          hash2(x + seed, z - seed) > 0.965
        ) {
          const trunkH = 3 + Math.floor(hash2(z, x) * 3);
          for (let t = 1; t <= trunkH; t++) {
            if (capped + t < this.sizeY) this.blocks[this.idx(x, capped + t, z)] = 4;
          }
          const top = capped + trunkH;
          for (let ly = -1; ly <= 2; ly++) {
            const r = ly > 0 ? 1 : 2;
            for (let lz = -r; lz <= r; lz++) {
              for (let lx = -r; lx <= r; lx++) {
                if (Math.abs(lx) === r && Math.abs(lz) === r && ly !== 0) continue;
                const tx = x + lx;
                const ty = top + ly;
                const tz = z + lz;
                if (this.inBounds(tx, ty, tz) && this.blocks[this.idx(tx, ty, tz)] === AIR) {
                  this.blocks[this.idx(tx, ty, tz)] = 5;
                }
              }
            }
          }
        }
      }
    }

    // Floating cloud plates
    for (let i = 0; i < 18; i++) {
      const bx = 4 + Math.floor(hash2(i, seed) * (this.sizeX - 10));
      const bz = 4 + Math.floor(hash2(seed, i + 3) * (this.sizeZ - 10));
      const by = Math.min(this.sizeY - 3, 30 + Math.floor(hash2(i * 2, seed) * 6));
      const rw = 2 + Math.floor(hash2(i, i) * 2);
      for (let oz = -rw; oz <= rw; oz++) {
        for (let ox = -rw; ox <= rw; ox++) {
          if (Math.hypot(ox, oz) > rw + 0.2) continue;
          if (this.inBounds(bx + ox, by, bz + oz) && this.blocks[this.idx(bx + ox, by, bz + oz)] === AIR) {
            this.blocks[this.idx(bx + ox, by, bz + oz)] = 15;
          }
        }
      }
    }

    // Flatten a keep courtyard and carve air above it
    const cx = Math.floor(this.sizeX / 2);
    const cz = Math.floor(this.sizeZ / 2);
    let padY = 12;
    for (let y = this.sizeY - 1; y >= 0; y--) {
      if (isSolid(this.get(cx, y, cz))) {
        padY = y;
        break;
      }
    }
    for (let z = cz - 4; z <= cz + 4; z++) {
      for (let x = cx - 4; x <= cx + 4; x++) {
        if (!this.inBounds(x, padY, z)) continue;
        this.set(x, padY, z, 1);
        for (let y = padY + 1; y < Math.min(this.sizeY, padY + 8); y++) {
          this.set(x, y, z, AIR);
        }
        // dirt under pad
        for (let y = padY - 1; y >= padY - 3 && y > 0; y--) {
          if (this.get(x, y, z) === AIR) this.set(x, y, z, 2);
        }
      }
    }
    // Starter keep shell + furnished interior showcase
    const roomMinX = cx - 3;
    const roomMaxX = cx + 3;
    const roomMinZ = cz - 3;
    const roomMaxZ = cz + 1;
    for (let z = roomMinZ; z <= roomMaxZ; z++) {
      for (let x = roomMinX; x <= roomMaxX; x++) {
        this.set(x, padY, z, 10); // plank floor
        const edge =
          x === roomMinX || x === roomMaxX || z === roomMinZ || z === roomMaxZ;
        const doorway = z === roomMaxZ && x >= cx - 1 && x <= cx;
        for (let y = 1; y <= 3; y++) {
          if (edge && !doorway) {
            // Glass windows at mid-height on side walls
            const windowSlot =
              y === 2 && (x === roomMinX || x === roomMaxX) && z > roomMinZ && z < roomMaxZ;
            this.set(x, padY + y, z, windowSlot ? 16 : 12);
          } else {
            this.set(x, padY + y, z, AIR);
          }
        }
        this.set(x, padY + 4, z, 13); // wood panel ceiling
      }
    }
    // Door in the entry gap
    this.set(cx - 1, padY + 1, roomMaxZ, 39);

    // Furniture layout inside
    this.set(cx, padY + 1, cz - 1, 29); // red carpet
    this.set(cx + 1, padY + 1, cz - 1, 29);
    this.set(cx - 1, padY + 1, cz - 2, 22); // table
    this.set(cx - 2, padY + 1, cz - 2, 21); // chair
    this.set(cx, padY + 1, cz - 2, 36); // stool
    this.set(cx + 2, padY + 1, cz - 2, 23); // bed
    this.set(cx + 2, padY + 1, cz - 1, 24); // chest
    this.set(cx - 2, padY + 1, cz - 1, 25); // bookshelf
    this.set(cx - 2, padY + 1, roomMinZ + 1, 32); // plant
    this.set(cx + 1, padY + 1, roomMinZ + 1, 31); // lantern
    this.set(cx, padY + 1, roomMinZ + 1, 35); // desk
    this.set(roomMinX + 1, padY + 1, roomMinZ + 1, 40); // banner
    this.set(cx + 2, padY + 1, roomMinZ + 1, 33); // barrel
    this.set(cx - 1, padY + 1, cz - 1, 42); // crate

    // Lucky loot blocks scattered near ridges
    for (let i = 0; i < 6; i++) {
      const lx = 6 + Math.floor(hash2(i + 9, seed + 1) * (this.sizeX - 12));
      const lz = 6 + Math.floor(hash2(seed + 2, i + 4) * (this.sizeZ - 12));
      let ly = 8;
      for (let y = this.sizeY - 2; y >= 1; y--) {
        if (isSolid(this.get(lx, y, lz))) {
          ly = y + 1;
          break;
        }
      }
      if (ly < this.sizeY - 1) this.set(lx, ly, lz, 43);
    }

    // Outer keep towers
    this.set(cx - 4, padY + 1, cz - 4, 9);
    this.set(cx - 4, padY + 2, cz - 4, 9);
    this.set(cx + 4, padY + 1, cz - 4, 9);
    this.set(cx + 4, padY + 2, cz - 4, 9);

    // Distant landmark tower (vista)
    const tx = Math.min(this.sizeX - 8, cx + 18);
    const tz = Math.max(8, cz - 20);
    let baseY = 8;
    for (let y = this.sizeY - 1; y >= 0; y--) {
      if (isSolid(this.get(tx, y, tz))) {
        baseY = y;
        break;
      }
    }
    for (let ty = 1; ty <= 18; ty++) {
      const r = ty < 6 ? 2 : ty < 12 ? 1 : 0;
      for (let oz = -r; oz <= r; oz++) {
        for (let ox = -r; ox <= r; ox++) {
          if (Math.abs(ox) === r || Math.abs(oz) === r || r === 0) {
            this.set(tx + ox, baseY + ty, tz + oz, 20);
          }
        }
      }
      if (ty % 5 === 0) this.set(tx, baseY + ty, tz, 8); // gold accent
    }

    // Spawn on a ridge overlooking the keep/valley
    const spawnX = Math.max(4, cx - 10);
    const spawnZ = Math.min(this.sizeZ - 4, cz + 12);
    let spawnY = padY + 1;
    for (let y = this.sizeY - 2; y >= 1; y--) {
      if (isSolid(this.get(spawnX, y, spawnZ)) && !isSolid(this.get(spawnX, y + 1, spawnZ))) {
        spawnY = y + 1;
        break;
      }
    }
    // Clear lookout pad
    for (let oz = -2; oz <= 2; oz++) {
      for (let ox = -2; ox <= 2; ox++) {
        this.set(spawnX + ox, spawnY - 1, spawnZ + oz, 14);
        for (let oy = 0; oy < 4; oy++) this.set(spawnX + ox, spawnY + oy, spawnZ + oz, AIR);
      }
    }
    this.spawn = { x: spawnX + 0.5, y: spawnY + 0.05, z: spawnZ + 0.5 };
    this.dirty = true;
  }

  rebuildMesh() {
    if (!this.dirty && this.mesh) return;
    const positions = [];
    const normals = [];
    const colors = [];
    const indices = [];
    let v = 0;

    const faces = [
      { n: [0, 1, 0], e: [[0, 1, 0], [1, 1, 0], [1, 1, 1], [0, 1, 1]], dir: [0, 1, 0] },
      { n: [0, -1, 0], e: [[0, 0, 0], [0, 0, 1], [1, 0, 1], [1, 0, 0]], dir: [0, -1, 0] },
      { n: [0, 0, 1], e: [[0, 0, 1], [0, 1, 1], [1, 1, 1], [1, 0, 1]], dir: [0, 0, 1] },
      { n: [0, 0, -1], e: [[1, 0, 0], [1, 1, 0], [0, 1, 0], [0, 0, 0]], dir: [0, 0, -1] },
      { n: [1, 0, 0], e: [[1, 0, 0], [1, 0, 1], [1, 1, 1], [1, 1, 0]], dir: [1, 0, 0] },
      { n: [-1, 0, 0], e: [[0, 0, 1], [0, 0, 0], [0, 1, 0], [0, 1, 1]], dir: [-1, 0, 0] },
    ];

    // Clear prior furniture meshes
    while (this.furnitureGroup.children.length) {
      const child = this.furnitureGroup.children.pop();
      child.traverse((o) => {
        if (o.geometry) o.geometry.dispose();
        if (o.material) {
          if (Array.isArray(o.material)) o.material.forEach((m) => m.dispose());
          else o.material.dispose();
        }
      });
    }

    for (let y = 0; y < this.sizeY; y++) {
      for (let z = 0; z < this.sizeZ; z++) {
        for (let x = 0; x < this.sizeX; x++) {
          const id = this.get(x, y, z);
          if (!id || !BLOCKS[id]) continue;

          if (isShaped(id)) {
            const def = BLOCKS[id];
            const prop = createFurnitureMesh(def.shape, def.color);
            prop.position.set(x + 0.5, y, z + 0.5);
            this.furnitureGroup.add(prop);
            continue;
          }

          const base = blockColor(id);
          const cr = ((base >> 16) & 255) / 255;
          const cg = ((base >> 8) & 255) / 255;
          const cb = (base & 255) / 255;
          const glass = id === 16;

          for (const face of faces) {
            const nx = x + face.dir[0];
            const ny = y + face.dir[1];
            const nz = z + face.dir[2];
            const neighbor = this.inBounds(nx, ny, nz) ? this.get(nx, ny, nz) : AIR;
            if (isOpaque(neighbor)) continue;

            const shade = 0.65 + 0.35 * Math.max(0, face.n[1]) + 0.12 * Math.max(0, face.n[0]);
            const alphaBoost = glass ? 0.85 : 1;
            for (const [ex, ey, ez] of face.e) {
              positions.push(x + ex, y + ey, z + ez);
              normals.push(face.n[0], face.n[1], face.n[2]);
              colors.push(cr * shade * alphaBoost, cg * shade * alphaBoost, cb * shade * alphaBoost);
            }
            indices.push(v, v + 1, v + 2, v, v + 2, v + 3);
            v += 4;
          }
        }
      }
    }

    const geo = new THREE.BufferGeometry();
    geo.setAttribute("position", new THREE.Float32BufferAttribute(positions, 3));
    geo.setAttribute("normal", new THREE.Float32BufferAttribute(normals, 3));
    geo.setAttribute("color", new THREE.Float32BufferAttribute(colors, 3));
    geo.setIndex(indices);
    geo.computeBoundingSphere();

    const mat = new THREE.MeshLambertMaterial({ vertexColors: true });
    if (this.mesh) {
      this.scene.remove(this.mesh);
      this.mesh.geometry.dispose();
      this.mesh.material.dispose();
    }
    this.mesh = new THREE.Mesh(geo, mat);
    this.mesh.castShadow = false;
    this.mesh.receiveShadow = true;
    this.scene.add(this.mesh);
    this.dirty = false;
  }

  /**
   * DDA raycast through voxel grid.
   */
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
        // Hit solid walls and any placed prop (furniture/carpet/lantern)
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
      w: this.sizeX,
      h: this.sizeY,
      d: this.sizeZ,
      blocks: Array.from(this.blocks),
      spawn: this.spawn,
    };
  }

  load(data) {
    if (!data?.blocks) return false;
    this.blocks = Uint8Array.from(data.blocks);
    this.spawn = data.spawn || this.spawn;
    this.dirty = true;
    return true;
  }
}
