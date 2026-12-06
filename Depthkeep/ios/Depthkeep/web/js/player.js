import * as THREE from "three";
import { AIR, BLOCKS, ITEMS, emptyInventory, isSolid } from "./blocks.js";
import { getMode } from "./modes.js";
import { levelBonuses, xpForMine, xpToNext } from "./leveling.js";

const PLAYER_H = 1.7;
const PLAYER_R = 0.28;
const EYE = 1.52;

export class Player {
  constructor(camera, world) {
    this.camera = camera;
    this.world = world;
    this.pos = new THREE.Vector3();
    this.vel = new THREE.Vector3();
    this.yaw = 0;
    this.pitch = -0.05;
    this.onGround = false;
    this.health = 100;
    this.maxHealth = 100;
    this.energy = 100;
    this.maxEnergy = 100;
    this.gameMode = "survival";
    this.flying = false;
    this.inventory = emptyInventory();
    Object.assign(this.inventory, {
      dirt: 12,
      wood: 16,
      plank: 8,
      stone: 12,
      coal: 4,
      iron: 6,
      brick: 16,
      plaster: 12,
      stick: 8,
      pick_wood: 1,
      axe: 1,
      pistol: 1,
      ammo: 60,
      lantern: 4,
      chair: 2,
      loot: 3,
    });
    // CMZ-style dual rows: tools/weapons + building blocks — basic start, craft up
    this.toolBar = ["pick_wood", "axe", "pistol", "compass", null, null, null, null, null, null];
    this.blockBar = ["brick", "plaster", "lantern", "stone", "loot", "chair", null, null, null, null];
    this.activeRow = "tools"; // tools | blocks
    this.selected = 0;
    /** Keep storage crate — CMZ-style 40-slot grid */
    this.crate = Array(40).fill(null);
    this.mining = null;
    this.mineProgress = 0;
    this.wantMine = false;
    this.wantPlace = false;
    this.wantJump = false;
    this.wantFire = false;
    this.move = { x: 0, z: 0 };
    this.speed = 5.2;
    this.dead = false;
    this.nightsSurvived = 0;
    this.blocksMined = 0;
    this.level = 1;
    this.xp = 0;
    this._pendingLevelUps = 0;
    this._exploreBands = new Set();
    this.invuln = 0;
    this._applyLevelStats();
    this.origin = new THREE.Vector3();
    this.fireCd = 0;
    this.clips = {
      pistol: 12,
      shotgun: 6,
      rifle: 30,
      smg: 40,
      lmg: 80,
      bolt_rifle: 8,
      laser_rifle: 50,
    };
    this.lastShot = null;
    this.grenades = [];
  }

  spawnAt(spawn) {
    this.pos.set(spawn.x, spawn.y, spawn.z);
    this.origin.set(spawn.x, spawn.y, spawn.z);
    this.vel.set(0, 0, 0);
    this.health = this.maxHealth;
    this.dead = false;
    this.invuln = 1.5;
    this.syncCamera();
  }

  distanceFromOrigin() {
    return Math.floor(this.pos.distanceTo(this.origin));
  }

  viewMode() {
    const item = ITEMS[this.selectedItem];
    if (!item) return "hands";
    if (item?.view) return item.view;
    if (item?.place) return "block";
    return "pick";
  }

  holdingGun() {
    return ITEMS[this.selectedItem]?.tool === "gun";
  }

  holdingExplosive() {
    return ITEMS[this.selectedItem]?.tool === "explosive";
  }

  /** True if a matching station block is within reach (workbench / furnace / anvil). */
  nearStation(station) {
    if (!station) return true;
    const aliases = {
      workbench: (d) => d.interactive === "craft" || d.shape === "workbench" || d.key?.includes("workbench"),
      furnace: (d) => d.interactive === "cook" || d.shape === "stove" || d.shape === "wood_stove" || d.shape === "fireplace" || d.key === "stove",
      anvil: (d) => d.shape === "anvil" || d.key === "anvil" || d.key?.startsWith("anvil_"),
    };
    const match = aliases[station];
    if (!match) return true;
    const cx = Math.floor(this.pos.x);
    const cy = Math.floor(this.pos.y);
    const cz = Math.floor(this.pos.z);
    for (let dy = -1; dy <= 2; dy++) {
      for (let dz = -3; dz <= 3; dz++) {
        for (let dx = -3; dx <= 3; dx++) {
          const id = this.world.get(cx + dx, cy + dy, cz + dz);
          const def = BLOCKS[id];
          if (def && match(def)) return true;
        }
      }
    }
    return false;
  }

  /**
   * Use aimed interactive block — doors, lights, storage, sleep, machinery.
   * @returns {{ ok:boolean, kind?:string, message?:string, openStorage?:boolean }}
   */
  tryInteract() {
    const origin = this.camera.position.clone();
    const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(this.camera.quaternion).normalize();
    const hit = this.world.raycast(origin, dir, 5.5);
    if (!hit) return { ok: false, message: "Nothing in reach." };
    const id = this.world.get(hit.x, hit.y, hit.z);
    const def = BLOCKS[id];
    if (!def) return { ok: false, message: "Nothing in reach." };

    const key = `${hit.x},${hit.y},${hit.z}`;
    const state = this.world.interactState || (this.world.interactState = new Map());
    const interactive = def.interactive || (def.shape === "door" || def.key === "door" || def.key?.includes("door") ? "door" : null);

    if (interactive === "storage" || def.shape === "chest" || def.shape === "crate" || def.key === "chest" || def.key === "crate") {
      return { ok: true, kind: "storage", openStorage: true, message: `Opened ${def.name}` };
    }
    if (interactive === "sleep" || def.shape === "bed" || def.shape === "bedroll" || def.shape === "cot") {
      this.health = Math.min(this.maxHealth, this.health + 35);
      this.energy = Math.min(this.maxEnergy, this.energy + 40);
      return { ok: true, kind: "sleep", message: `Rested at ${def.name}` };
    }
    if (interactive === "light" || def.shape === "lantern" || def.shape === "lamp_post" || def.shape === "oil_lamp") {
      const on = !(state.get(key)?.on);
      state.set(key, { ...(state.get(key) || {}), on, kind: "light" });
      this.world.toggleInteractLight?.(hit.x, hit.y, hit.z, on);
      return { ok: true, kind: "light", message: `${def.name}: ${on ? "on" : "off"}` };
    }
    if (interactive === "door" || def.shape === "door" || def.shape === "reinforced_door" || def.shape === "bulkhead_door") {
      const open = !(state.get(key)?.open);
      state.set(key, { ...(state.get(key) || {}), open, kind: "door" });
      return { ok: true, kind: "door", message: `${def.name}: ${open ? "open" : "closed"}` };
    }
    if (interactive === "power" || interactive === "panel" || interactive === "pump" || interactive === "drill" || interactive === "conveyor") {
      const on = !(state.get(key)?.on);
      state.set(key, { ...(state.get(key) || {}), on, kind: interactive });
      return { ok: true, kind: interactive, message: `${def.name}: ${on ? "running" : "idle"}` };
    }
    if (interactive === "craft") {
      return { ok: true, kind: "craft", openCraft: true, message: `${def.name} — advanced crafting` };
    }
    if (interactive === "cook") {
      return { ok: true, kind: "cook", openCraft: true, message: `${def.name} — furnace recipes` };
    }
    if (interactive === "water" || interactive === "vent") {
      return { ok: true, kind: interactive, message: `${def.name} ready (${interactive})` };
    }
    if (def.climb) {
      return { ok: true, kind: "climb", message: `${def.name} — hold forward to climb` };
    }
    return { ok: false, message: `${def.name} — no interaction` };
  }

  get activeBar() {
    return this.activeRow === "blocks" ? this.blockBar : this.toolBar;
  }

  get selectedItem() {
    return this.activeBar[this.selected];
  }

  get hotbar() {
    return this.activeBar;
  }

  set hotbar(v) {
    // allow assign during load/start
    if (Array.isArray(v)) this.toolBar = v;
  }

  distanceBand() {
    const d = this.distanceFromOrigin();
    const lo = d;
    const hi = d + 8 + Math.floor(d * 0.05);
    return { lo, hi, max: true };
  }

  count(item) {
    return this.inventory[item] || 0;
  }

  addItem(item, n = 1) {
    if (!ITEMS[item]) return;
    const stack = ITEMS[item].stack || 64;
    this.inventory[item] = Math.min(stack, (this.inventory[item] || 0) + n);
    if (ITEMS[item].place && !this.blockBar.includes(item) && !this.toolBar.includes(item)) {
      const empty = this.blockBar.findIndex((h) => !h || this.count(h) <= 0);
      if (empty >= 0) this.blockBar[empty] = item;
    }
  }

  takeItem(item, n = 1) {
    if (getMode(this.gameMode).infiniteItems) return true;
    if (this.count(item) < n) return false;
    this.inventory[item] -= n;
    return true;
  }

  applyGameMode(modeId) {
    this.gameMode = getMode(modeId).id;
    const mode = getMode(this.gameMode);
    this.flying = !!mode.flight;
    this._applyLevelStats();
    if (mode.invulnerable) {
      this.health = this.maxHealth;
      this.energy = this.maxEnergy;
    }
  }

  _applyLevelStats() {
    const b = levelBonuses(this.level);
    const hpRatio = this.maxHealth > 0 ? this.health / this.maxHealth : 1;
    const enRatio = this.maxEnergy > 0 ? this.energy / this.maxEnergy : 1;
    this.maxHealth = b.maxHealth;
    this.maxEnergy = b.maxEnergy;
    this.health = Math.min(this.maxHealth, Math.round(hpRatio * this.maxHealth));
    this.energy = Math.min(this.maxEnergy, Math.round(enRatio * this.maxEnergy));
    this.mineSpeedBonus = b.mineSpeed;
    this.gunDamageBonus = b.gunDamage;
  }

  /**
   * Grant XP; returns { leveled: boolean, levels: number, level: number } when done.
   */
  gainXp(amount) {
    if (!amount || amount <= 0) return { leveled: false, levels: 0, level: this.level };
    if (getMode(this.gameMode).id === "creative") {
      // Still track XP in creative so builds/systems can be tested, but softer
      amount = Math.max(1, Math.floor(amount * 0.35));
    }
    this.xp += amount;
    let gained = 0;
    while (this.xp >= xpToNext(this.level)) {
      this.xp -= xpToNext(this.level);
      this.level += 1;
      gained += 1;
    }
    if (gained) {
      this._pendingLevelUps += gained;
      this._applyLevelStats();
      this.health = this.maxHealth;
      this.energy = Math.min(this.maxEnergy, this.energy + 20 * gained);
    }
    return { leveled: gained > 0, levels: gained, level: this.level, amount };
  }

  consumeLevelUps() {
    const n = this._pendingLevelUps;
    this._pendingLevelUps = 0;
    return n;
  }

  xpProgress() {
    const need = xpToNext(this.level);
    return { xp: this.xp, need, pct: need ? this.xp / need : 0, level: this.level };
  }

  /** First time crossing a distance band grants explore XP. */
  noteExploreDistance() {
    const d = this.distanceFromOrigin();
    const band = Math.floor(d / 50) * 50;
    if (band < 50) return null;
    if (this._exploreBands.has(band)) return null;
    this._exploreBands.add(band);
    return this.gainXp(15 + Math.floor(band / 25));
  }

  toolPower() {
    const key = this.selectedItem;
    const item = ITEMS[key];
    if (item?.tool === "pick" || item?.tool === "axe") return item.power;
    if (this.count("pick_iron")) return 2.3;
    if (this.count("pick_stone")) return 1.6;
    if (this.count("axe")) return 1.4;
    if (this.count("pick_wood")) return 1.0;
    return 0.55;
  }

  swordPower() {
    const key = this.selectedItem;
    const item = ITEMS[key];
    if (item?.tool === "sword") return item.power;
    if (this.count("sword_iron")) return 2.0;
    if (this.count("sword_wood")) return 1.2;
    return 0.7;
  }

  syncCamera() {
    this.camera.position.set(this.pos.x, this.pos.y + EYE, this.pos.z);
    const q = new THREE.Quaternion().setFromEuler(
      new THREE.Euler(this.pitch, this.yaw, 0, "YXZ")
    );
    this.camera.quaternion.copy(q);
  }

  lookDelta(dx, dy) {
    this.yaw -= dx * 0.005;
    this.pitch -= dy * 0.004;
    this.pitch = Math.max(-1.4, Math.min(1.4, this.pitch));
  }

  collide(nx, ny, nz) {
    const minX = nx - PLAYER_R;
    const maxX = nx + PLAYER_R;
    const minY = ny;
    const maxY = ny + PLAYER_H;
    const minZ = nz - PLAYER_R;
    const maxZ = nz + PLAYER_R;

    const x0 = Math.floor(minX);
    const x1 = Math.floor(maxX);
    const y0 = Math.floor(minY);
    const y1 = Math.floor(maxY);
    const z0 = Math.floor(minZ);
    const z1 = Math.floor(maxZ);

    for (let y = y0; y <= y1; y++) {
      for (let z = z0; z <= z1; z++) {
        for (let x = x0; x <= x1; x++) {
          if (isSolid(this.world.get(x, y, z))) return true;
        }
      }
    }
    return false;
  }

  update(dt) {
    if (this.dead) return;
    this.invuln = Math.max(0, this.invuln - dt);

    const forward = new THREE.Vector3(-Math.sin(this.yaw), 0, -Math.cos(this.yaw));
    const right = new THREE.Vector3(Math.cos(this.yaw), 0, -Math.sin(this.yaw));
    const wish = new THREE.Vector3()
      .addScaledVector(forward, this.move.z)
      .addScaledVector(right, this.move.x);
    if (wish.lengthSq() > 1) wish.normalize();

    const sprinting = wish.lengthSq() > 0.01 && this.energy > 0 && (this._sprint || false);
    const spd = this.speed * (sprinting ? 1.35 : 1);
    if (sprinting) this.energy = Math.max(0, this.energy - 18 * dt);
    else this.energy = Math.min(this.maxEnergy, this.energy + 12 * dt);

    this.vel.x = wish.x * spd;
    this.vel.z = wish.z * spd;

    // Climb shafts / mine ladders (blocks tagged climb)
    const footId = this.world.get(Math.floor(this.pos.x), Math.floor(this.pos.y), Math.floor(this.pos.z));
    const bodyId = this.world.get(Math.floor(this.pos.x), Math.floor(this.pos.y + 1), Math.floor(this.pos.z));
    const onLadder = !!(BLOCKS[footId]?.climb || BLOCKS[bodyId]?.climb);
    if (this.flying) {
      this.vel.y = 0;
      if (this.wantJump) this.vel.y = 7.5;
      else if (this._sprint) this.vel.y = -7.5;
      this.onGround = false;
      this.wantJump = false;
      this.energy = this.maxEnergy;
    } else if (onLadder) {
      this.vel.y = 0;
      if (this.wantJump || this.move.z > 0.2) this.vel.y = 4.2;
      else if (this.move.z < -0.2) this.vel.y = -4.2;
      this.onGround = true;
      this.wantJump = false;
    } else {
      this.vel.y -= 18 * dt;
      if (this.wantJump && this.onGround && this.energy > 8) {
        this.vel.y = 7.4;
        this.onGround = false;
        this.wantJump = false;
        this.energy = Math.max(0, this.energy - 8);
      }
    }

    // axis-separated collision
    let nx = this.pos.x + this.vel.x * dt;
    if (!this.collide(nx, this.pos.y, this.pos.z)) this.pos.x = nx;
    else this.vel.x = 0;

    let ny = this.pos.y + this.vel.y * dt;
    if (!this.collide(this.pos.x, ny, this.pos.z)) {
      this.pos.y = ny;
      this.onGround = false;
    } else {
      if (this.vel.y < 0) this.onGround = true;
      this.vel.y = 0;
    }

    let nz = this.pos.z + this.vel.z * dt;
    if (!this.collide(this.pos.x, this.pos.y, nz)) this.pos.z = nz;
    else this.vel.z = 0;

    // Keep player inside streamed area; chunks load ahead as you walk
    if (this.pos.y < -5) this.hurt(100);

    this.handleMinePlace(dt);
    this.syncCamera();
  }

  tryFire(monsters) {
    const key = this.selectedItem;
    const def = ITEMS[key];
    if (!def || this.fireCd > 0) return false;

    // Explosives: throw grenade / detonate C4 pack at aim point
    if (def.tool === "explosive") {
      if (this.count(key) <= 0) return false;
      this.takeItem(key, 1);
      this.fireCd = 0.85;
      this.lastShot = { t: 0.08 };
      const origin = this.camera.position.clone();
      const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(this.camera.quaternion).normalize();
      if (key === "grenade") {
        this.grenades.push({
          pos: origin.clone().addScaledVector(dir, 0.6),
          vel: dir.clone().multiplyScalar(14).add(new THREE.Vector3(0, 3, 0)),
          life: 1.35,
          power: def.power,
          radius: 5.5,
        });
      } else {
        // C4 — explode on impact / short fuse at aim block
        const hit = this.world.raycast(origin, dir, 8);
        const center = hit
          ? new THREE.Vector3(hit.x + 0.5, hit.y + 0.5, hit.z + 0.5)
          : origin.clone().addScaledVector(dir, 6);
        this.grenades.push({
          pos: center,
          vel: new THREE.Vector3(0, 0, 0),
          life: 0.45,
          power: def.power,
          radius: 7,
          blastBlocks: true,
        });
      }
      return true;
    }

    if (def.tool !== "gun") return false;
    const creative = getMode(this.gameMode).infiniteItems;
    if ((this.clips[key] || 0) <= 0) {
      if (!creative) {
        if (this.count("ammo") <= 0) return false;
        const need = def.clip || 12;
        const take = Math.min(need, this.count("ammo"));
        this.takeItem("ammo", take);
        this.clips[key] = take;
      } else {
        this.clips[key] = def.clip || 12;
      }
    }
    if (!creative) this.clips[key] -= 1;
    // Classic-feel pacing: pistols snappy, rifles slightly heavier recovery
    const rate = def.fireRate ?? 0.2;
    this.fireCd = key === "pistol" ? rate * 0.92 : key === "bolt_rifle" ? rate * 1.05 : rate;
    this.lastShot = { t: 0.05 };

    const origin = this.camera.position.clone();
    const baseDir = new THREE.Vector3(0, 0, -1).applyQuaternion(this.camera.quaternion).normalize();
    const pellets = def.pellets || 1;
    const range = key === "shotgun" ? 24 : key === "bolt_rifle" ? 72 : key === "pistol" ? 36 : 52;
    for (let i = 0; i < pellets; i++) {
      const dir = baseDir.clone();
      if (pellets > 1) {
        // Tighter classic scatter vs wide cone
        dir.x += (Math.random() - 0.5) * 0.14;
        dir.y += (Math.random() - 0.5) * 0.09;
        dir.z += (Math.random() - 0.5) * 0.14;
        dir.normalize();
      } else if (key === "smg" || key === "lmg") {
        dir.x += (Math.random() - 0.5) * 0.04;
        dir.y += (Math.random() - 0.5) * 0.03;
        dir.z += (Math.random() - 0.5) * 0.04;
        dir.normalize();
      }
      if (monsters?.rayHit) {
        const m = monsters.rayHit(origin, dir, range);
        if (m) m.hp -= def.power * (this.gunDamageBonus || 1);
      }
    }
    return true;
  }

  updateGrenades(dt, monsters) {
    for (let i = this.grenades.length - 1; i >= 0; i--) {
      const g = this.grenades[i];
      g.life -= dt;
      g.vel.y -= 18 * dt;
      g.pos.addScaledVector(g.vel, dt);
      if (g.life > 0) continue;
      monsters?.damageRadius?.(g.pos, g.radius, g.power);
      if (g.blastBlocks) {
        const cx = Math.floor(g.pos.x);
        const cy = Math.floor(g.pos.y);
        const cz = Math.floor(g.pos.z);
        for (let dy = -2; dy <= 2; dy++) {
          for (let dz = -2; dz <= 2; dz++) {
            for (let dx = -2; dx <= 2; dx++) {
              if (dx * dx + dy * dy + dz * dz > 6) continue;
              const id = this.world.get(cx + dx, cy + dy, cz + dz);
              if (id && id !== 11 && BLOCKS[id]?.hardness < 90) {
                this.world.set(cx + dx, cy + dy, cz + dz, AIR);
              }
            }
          }
        }
      }
      this.grenades.splice(i, 1);
    }
  }

  handleMinePlace(dt) {
    this.fireCd = Math.max(0, this.fireCd - dt);
    const origin = this.camera.position.clone();
    const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(this.camera.quaternion).normalize();
    const hit = this.world.raycast(origin, dir, 6.5);

    if (this.holdingGun() || this.holdingExplosive()) {
      // guns / explosives don't mine
      this.mining = null;
      this.mineProgress = 0;
      return;
    }

    if (this.wantMine && hit) {
      const key = `${hit.x},${hit.y},${hit.z}`;
      if (this.mining !== key) {
        this.mining = key;
        this.mineProgress = 0;
      }
      const block = BLOCKS[this.world.get(hit.x, hit.y, hit.z)];
      if (!block || block.hardness >= 90) {
        this.mineProgress = 0;
        return;
      }
      let rate = (this.toolPower() * (this.mineSpeedBonus || 1)) / block.hardness;
      // Axe chops timber / leaves faster
      if (ITEMS[this.selectedItem]?.tool === "axe" && (block.key === "wood" || block.key === "leaves")) {
        rate *= 1.8;
      }
      this.mineProgress += rate * dt;
      if (this.mineProgress >= 1) {
        const id = this.world.get(hit.x, hit.y, hit.z);
        const def = BLOCKS[id];
        this.world.set(hit.x, hit.y, hit.z, AIR);
        if (def?.loot) {
          this.addItem("ammo", 12 + Math.floor(Math.random() * 20));
          this.addItem("iron", 1 + Math.floor(Math.random() * 3));
          if (Math.random() > 0.5) this.addItem("gold", 1);
          if (Math.random() > 0.6) this.addItem("brick", 4);
        } else if (def?.drops) {
          this.addItem(def.drops, def.dropCount || 1);
        }
        this.blocksMined += 1;
        this.gainXp(xpForMine(def));
        this.energy = Math.max(0, this.energy - 2);
        this.mining = null;
        this.mineProgress = 0;
      }
    } else {
      this.mining = null;
      this.mineProgress = 0;
    }

    if (this.wantPlace) {
      this.wantPlace = false;
      if (!hit) return;
      const itemKey = this.selectedItem;
      const item = ITEMS[itemKey];
      if (!item?.place || this.count(itemKey) <= 0) return;
      const px = hit.x + hit.face[0];
      const py = hit.y + hit.face[1];
      const pz = hit.z + hit.face[2];
      if (!this.world.inBounds(px, py, pz)) return;
      if (this.world.get(px, py, pz) !== AIR) return;
      // don't place inside player
      const solidBox =
        px + 1 > this.pos.x - PLAYER_R &&
        px < this.pos.x + PLAYER_R &&
        py + 1 > this.pos.y &&
        py < this.pos.y + PLAYER_H &&
        pz + 1 > this.pos.z - PLAYER_R &&
        pz < this.pos.z + PLAYER_R;
      if (solidBox) return;
      if (this.takeItem(itemKey, 1)) {
        this.world.set(px, py, pz, item.place);
        this.gainXp(1);
      }
    }
  }

  hurt(amount) {
    if (this.dead || this.invuln > 0) return;
    if (getMode(this.gameMode).invulnerable) return;
    this.health -= amount;
    this.invuln = 0.7;
    if (this.health <= 0) {
      this.health = 0;
      this.dead = true;
    }
  }

  serialize() {
    return {
      pos: [this.pos.x, this.pos.y, this.pos.z],
      origin: [this.origin.x, this.origin.y, this.origin.z],
      yaw: this.yaw,
      pitch: this.pitch,
      health: this.health,
      inventory: { ...this.inventory },
      hotbar: [...this.hotbar],
      selected: this.selected,
      nightsSurvived: this.nightsSurvived,
      blocksMined: this.blocksMined,
      level: this.level,
      xp: this.xp,
      exploreBands: [...(this._exploreBands || [])],
      clips: { ...this.clips },
      energy: this.energy,
      toolBar: [...this.toolBar],
      blockBar: [...this.blockBar],
      activeRow: this.activeRow,
      crate: (this.crate || []).map((c) => (c ? { key: c.key, count: c.count } : null)),
      gameMode: this.gameMode,
      flying: this.flying,
    };
  }

  load(data) {
    if (!data) return;
    this.pos.fromArray(data.pos || [0, 20, 0]);
    if (data.origin) this.origin.fromArray(data.origin);
    else this.origin.copy(this.pos);
    this.yaw = data.yaw ?? 0;
    this.pitch = data.pitch ?? -0.15;
    this.health = data.health ?? 100;
    this.energy = data.energy ?? 100;
    this.inventory = { ...emptyInventory(), ...this.inventory, ...(data.inventory || {}) };
    if (data.toolBar) this.toolBar = data.toolBar;
    else if (data.hotbar) this.toolBar = data.hotbar;
    if (data.blockBar) this.blockBar = data.blockBar;
    this.activeRow = data.activeRow || "tools";
    this.selected = data.selected || 0;
    this.nightsSurvived = data.nightsSurvived || 0;
    this.blocksMined = data.blocksMined || 0;
    this.level = Math.max(1, data.level || 1);
    this.xp = Math.max(0, data.xp || 0);
    this._exploreBands = new Set(data.exploreBands || []);
    this.clips = { pistol: 12, rifle: 30, ...(data.clips || {}) };
    this.crate = Array(40)
      .fill(null)
      .map((_, i) => (data.crate?.[i] ? { key: data.crate[i].key, count: data.crate[i].count } : null));
    this.applyGameMode(data.gameMode || "survival");
    if (typeof data.flying === "boolean") this.flying = data.flying;
    this._applyLevelStats();
    this.dead = false;
    this.syncCamera();
  }
}
