import * as THREE from "three";
import { AIR, BLOCKS, ITEMS, emptyInventory, isSolid } from "./blocks.js";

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
    this.pitch = -0.15;
    this.onGround = false;
    this.health = 100;
    this.maxHealth = 100;
    this.inventory = emptyInventory();
    Object.assign(this.inventory, {
      dirt: 12,
      wood: 16,
      plank: 8,
      stone: 8,
      coal: 2,
      brick: 8,
      plaster: 12,
      stick: 8,
      pick_wood: 1,
      chair: 2,
      table: 1,
      lantern: 2,
      carpet_red: 4,
    });
    this.hotbar = ["pick_wood", "plaster", "chair", "table", "lantern", "carpet_red"];
    this.selected = 0;
    this.mining = null;
    this.mineProgress = 0;
    this.wantMine = false;
    this.wantPlace = false;
    this.wantJump = false;
    this.move = { x: 0, z: 0 };
    this.speed = 5.2;
    this.dead = false;
    this.nightsSurvived = 0;
    this.blocksMined = 0;
    this.invuln = 0;
  }

  spawnAt(spawn) {
    this.pos.set(spawn.x, spawn.y, spawn.z);
    this.vel.set(0, 0, 0);
    this.health = this.maxHealth;
    this.dead = false;
    this.invuln = 1.5;
    this.syncCamera();
  }

  get selectedItem() {
    return this.hotbar[this.selected];
  }

  count(item) {
    return this.inventory[item] || 0;
  }

  addItem(item, n = 1) {
    if (!ITEMS[item]) return;
    const stack = ITEMS[item].stack || 64;
    this.inventory[item] = Math.min(stack, (this.inventory[item] || 0) + n);
    if (!this.hotbar.includes(item) && ITEMS[item].place) {
      const empty = this.hotbar.findIndex((h) => !h || this.count(h) <= 0);
      if (empty >= 0) this.hotbar[empty] = item;
    }
  }

  takeItem(item, n = 1) {
    if (this.count(item) < n) return false;
    this.inventory[item] -= n;
    return true;
  }

  toolPower() {
    const key = this.selectedItem;
    const item = ITEMS[key];
    if (item?.tool === "pick") return item.power;
    if (this.count("pick_iron")) return 2.3;
    if (this.count("pick_stone")) return 1.6;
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

    this.vel.x = wish.x * this.speed;
    this.vel.z = wish.z * this.speed;
    this.vel.y -= 18 * dt;
    if (this.wantJump && this.onGround) {
      this.vel.y = 7.4;
      this.onGround = false;
      this.wantJump = false;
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

    // world bounds soft clamp
    this.pos.x = Math.max(1.2, Math.min(this.world.sizeX - 1.2, this.pos.x));
    this.pos.z = Math.max(1.2, Math.min(this.world.sizeZ - 1.2, this.pos.z));
    if (this.pos.y < -5) this.hurt(100);

    this.handleMinePlace(dt);
    this.syncCamera();
  }

  handleMinePlace(dt) {
    const origin = this.camera.position.clone();
    const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(this.camera.quaternion).normalize();
    const hit = this.world.raycast(origin, dir, 6.5);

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
      this.mineProgress += (this.toolPower() / block.hardness) * dt;
      if (this.mineProgress >= 1) {
        const id = this.world.get(hit.x, hit.y, hit.z);
        const def = BLOCKS[id];
        this.world.set(hit.x, hit.y, hit.z, AIR);
        if (def?.drops) this.addItem(def.drops, def.dropCount || 1);
        this.blocksMined += 1;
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
      if (this.takeItem(itemKey, 1)) this.world.set(px, py, pz, item.place);
    }
  }

  hurt(amount) {
    if (this.dead || this.invuln > 0) return;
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
      yaw: this.yaw,
      pitch: this.pitch,
      health: this.health,
      inventory: { ...this.inventory },
      hotbar: [...this.hotbar],
      selected: this.selected,
      nightsSurvived: this.nightsSurvived,
      blocksMined: this.blocksMined,
    };
  }

  load(data) {
    if (!data) return;
    this.pos.fromArray(data.pos || [0, 20, 0]);
    this.yaw = data.yaw ?? 0;
    this.pitch = data.pitch ?? -0.15;
    this.health = data.health ?? 100;
    this.inventory = { ...emptyInventory(), ...this.inventory, ...(data.inventory || {}) };
    this.hotbar = data.hotbar || this.hotbar;
    this.selected = data.selected || 0;
    this.nightsSurvived = data.nightsSurvived || 0;
    this.blocksMined = data.blocksMined || 0;
    this.dead = false;
    this.syncCamera();
  }
}
