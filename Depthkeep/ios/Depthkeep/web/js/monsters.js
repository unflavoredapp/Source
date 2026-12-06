import * as THREE from "three";
import { isSolid } from "./blocks.js";
import { getMode } from "./modes.js";
import { xpForKill } from "./leveling.js";

/**
 * Threats scale with distance from keep + nights survived.
 * Types: zombie (near), skeleton (mid), crawler (deep/hell), dragon (far).
 * Mode rules (Endurance / Dragon Endurance / Creative) live in modes.js.
 */
export class MonsterSystem {
  constructor(scene, world) {
    this.scene = scene;
    this.world = world;
    this.mobs = [];
    this.group = new THREE.Group();
    this.scene.add(this.group);
    this.spawnAcc = 0;
    this.nightActive = false;
  }

  clear() {
    for (const m of this.mobs) this.group.remove(m.mesh);
    this.mobs = [];
  }

  setNight(active) {
    // Only clear the accumulator on a night→day transition (not every daytime frame)
    if (this.nightActive && !active) this.spawnAcc = 0;
    this.nightActive = active;
  }

  /** Prefer kind by how far / how deep the player has pushed (+ mode bias). */
  pickKind(dist, depth = 0, modeId = "survival", biome = null) {
    const mode = getMode(modeId);
    if (mode.forceDragon && Math.random() < 0.55) return "dragon";
    if (mode.forceDragon && Math.random() < 0.75) return Math.random() < 0.5 ? "dragon" : "crawler";
    // Hell / ruins biomes lean harder
    const hellish = biome === "hell" || biome === "ruins";
    if ((dist > 200 || hellish) && Math.random() < (hellish ? 0.32 : 0.22)) return "dragon";
    if ((dist > 110 || depth > 10 || biome === "caves") && Math.random() < 0.38 + (depth > 10 ? 0.15 : 0))
      return "crawler";
    if ((dist > 45 || depth > 6 || biome === "snow") && Math.random() < 0.48) return "skeleton";
    return "zombie";
  }

  statsFor(kind, dist, nights, modeId = "survival") {
    const mode = getMode(modeId);
    const scale = (1 + nights * 0.08 + dist / 200) * (mode.nightScale || 1);
    // Classic-feel: zombies tankier/slower, skeletons glass cannons, dragons dive hard
    if (kind === "dragon") {
      return { hp: 130 * scale, speed: 3.4, dmg: 24 + nights * 2, reach: 2.5, color: 0x6a1a28 };
    }
    if (kind === "crawler") {
      return { hp: 48 * scale, speed: 3.0, dmg: 15 + nights, reach: 1.35, color: 0x4a2030 };
    }
    if (kind === "skeleton") {
      return { hp: 28 * scale, speed: 2.55, dmg: 12 + nights, reach: 1.5, color: 0xd8d0c0 };
    }
    return { hp: 34 * scale, speed: 1.55 + Math.random() * 0.35, dmg: 10 + nights, reach: 1.25, color: 0x2a3328 };
  }

  spawnNear(player, count = 1) {
    const mode = getMode(player.gameMode);
    if (mode.noMonsters) return;
    const dist = player.distanceFromOrigin();
    const depth = Math.max(0, 18 - player.pos.y);
    const biome = this.world.pickBiome?.(Math.floor(player.pos.x), Math.floor(player.pos.z));
    for (let i = 0; i < count; i++) {
      const kind = this.pickKind(dist, depth, player.gameMode, biome);
      const stats = this.statsFor(kind, dist, player.nightsSurvived, player.gameMode);
      const ang = Math.random() * Math.PI * 2;
      const range = kind === "dragon" ? 28 + Math.random() * 18 : 14 + Math.random() * 16;
      let x = Math.floor(player.pos.x + Math.cos(ang) * range);
      let z = Math.floor(player.pos.z + Math.sin(ang) * range);
      let y = this.world.sizeY - 2;
      for (; y > 1; y--) {
        if (isSolid(this.world.get(x, y, z)) && !isSolid(this.world.get(x, y + 1, z))) {
          y += 1;
          break;
        }
      }
      if (kind === "dragon") y += 6 + Math.floor(Math.random() * 4);
      const mesh = this.makeMesh(kind, stats.color);
      mesh.position.set(x + 0.5, y, z + 0.5);
      this.group.add(mesh);
      this.mobs.push({
        mesh,
        kind,
        hp: stats.hp,
        maxHp: stats.hp,
        speed: stats.speed,
        dmg: stats.dmg,
        reach: stats.reach,
        hitCd: 0,
        flying: kind === "dragon",
      });
    }
  }

  makeMesh(kind, color) {
    if (kind === "dragon") return this.makeDragon(color);
    if (kind === "skeleton") return this.makeSkeleton(color);
    if (kind === "crawler") return this.makeCrawler(color);
    return this.makeZombie(color);
  }

  makeZombie(color) {
    const body = new THREE.Group();
    const skin = new THREE.MeshLambertMaterial({ color });
    const dark = new THREE.MeshLambertMaterial({ color: 0x151910 });
    const eyeMat = new THREE.MeshBasicMaterial({ color: 0xffe56a });
    const torso = new THREE.Mesh(new THREE.BoxGeometry(0.55, 0.85, 0.3), skin);
    torso.position.y = 1.05;
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.42, 0.48, 0.4), dark);
    head.position.y = 1.7;
    const eyeL = new THREE.Mesh(new THREE.SphereGeometry(0.06, 6, 6), eyeMat);
    eyeL.position.set(-0.1, 1.72, 0.2);
    const eyeR = eyeL.clone();
    eyeR.position.x = 0.1;
    const armL = new THREE.Mesh(new THREE.BoxGeometry(0.14, 0.7, 0.14), skin);
    armL.position.set(-0.4, 1.05, 0.05);
    armL.rotation.z = 0.4;
    const armR = armL.clone();
    armR.position.x = 0.4;
    armR.rotation.z = -0.4;
    const legL = new THREE.Mesh(new THREE.BoxGeometry(0.18, 0.65, 0.18), dark);
    legL.position.set(-0.14, 0.32, 0);
    const legR = legL.clone();
    legR.position.x = 0.14;
    body.add(torso, head, eyeL, eyeR, armL, armR, legL, legR);
    return body;
  }

  makeSkeleton(color) {
    const body = new THREE.Group();
    const bone = new THREE.MeshLambertMaterial({ color });
    const dark = new THREE.MeshLambertMaterial({ color: 0x3a3834 });
    const eyeMat = new THREE.MeshBasicMaterial({ color: 0x80ffc0 });
    const torso = new THREE.Mesh(new THREE.BoxGeometry(0.4, 0.7, 0.22), bone);
    torso.position.y = 1.1;
    const rib = new THREE.Mesh(new THREE.BoxGeometry(0.38, 0.08, 0.08), dark);
    rib.position.set(0, 1.15, 0.12);
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.4, 0.36), bone);
    head.position.y = 1.65;
    const eyeL = new THREE.Mesh(new THREE.SphereGeometry(0.05, 5, 5), eyeMat);
    eyeL.position.set(-0.08, 1.68, 0.18);
    const eyeR = eyeL.clone();
    eyeR.position.x = 0.08;
    const armL = new THREE.Mesh(new THREE.BoxGeometry(0.1, 0.75, 0.1), bone);
    armL.position.set(-0.32, 1.1, 0);
    const armR = armL.clone();
    armR.position.x = 0.32;
    // Bow
    const bow = new THREE.Mesh(new THREE.BoxGeometry(0.08, 0.55, 0.08), dark);
    bow.position.set(0.42, 1.15, 0.1);
    const legL = new THREE.Mesh(new THREE.BoxGeometry(0.12, 0.7, 0.12), bone);
    legL.position.set(-0.12, 0.35, 0);
    const legR = legL.clone();
    legR.position.x = 0.12;
    body.add(torso, rib, head, eyeL, eyeR, armL, armR, bow, legL, legR);
    return body;
  }

  makeCrawler(color) {
    const body = new THREE.Group();
    const mat = new THREE.MeshLambertMaterial({ color });
    const dark = new THREE.MeshLambertMaterial({ color: 0x1a0810 });
    const eyeMat = new THREE.MeshBasicMaterial({ color: 0xff4060 });
    const torso = new THREE.Mesh(new THREE.BoxGeometry(0.7, 0.35, 0.9), mat);
    torso.position.y = 0.45;
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.4, 0.32, 0.4), dark);
    head.position.set(0, 0.55, 0.45);
    const eyeL = new THREE.Mesh(new THREE.SphereGeometry(0.07, 5, 5), eyeMat);
    eyeL.position.set(-0.1, 0.58, 0.65);
    const eyeR = eyeL.clone();
    eyeR.position.x = 0.1;
    for (let i = 0; i < 4; i++) {
      const leg = new THREE.Mesh(new THREE.BoxGeometry(0.1, 0.12, 0.55), dark);
      const side = i < 2 ? -1 : 1;
      const fore = i % 2 === 0 ? 0.25 : -0.25;
      leg.position.set(side * 0.35, 0.2, fore);
      leg.rotation.y = side * 0.4;
      body.add(leg);
    }
    body.add(torso, head, eyeL, eyeR);
    return body;
  }

  makeDragon(color) {
    const body = new THREE.Group();
    const scale = new THREE.MeshLambertMaterial({ color });
    const dark = new THREE.MeshLambertMaterial({ color: 0x2a0a10 });
    const eyeMat = new THREE.MeshBasicMaterial({ color: 0xffaa20 });
    const torso = new THREE.Mesh(new THREE.BoxGeometry(1.2, 0.7, 2.2), scale);
    torso.position.y = 1.2;
    const neck = new THREE.Mesh(new THREE.BoxGeometry(0.45, 0.4, 0.9), scale);
    neck.position.set(0, 1.5, 1.3);
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.55, 0.45, 0.7), dark);
    head.position.set(0, 1.55, 1.9);
    const eyeL = new THREE.Mesh(new THREE.SphereGeometry(0.08, 6, 6), eyeMat);
    eyeL.position.set(-0.18, 1.62, 2.2);
    const eyeR = eyeL.clone();
    eyeR.position.x = 0.18;
    const wingL = new THREE.Mesh(new THREE.BoxGeometry(2.2, 0.08, 0.9), dark);
    wingL.position.set(-1.4, 1.5, 0.2);
    wingL.rotation.z = 0.35;
    const wingR = wingL.clone();
    wingR.position.x = 1.4;
    wingR.rotation.z = -0.35;
    const tail = new THREE.Mesh(new THREE.BoxGeometry(0.25, 0.25, 1.4), scale);
    tail.position.set(0, 1.1, -1.5);
    body.add(torso, neck, head, eyeL, eyeR, wingL, wingR, tail);
    return body;
  }

  rayHit(origin, dir, maxDist = 48) {
    let best = null;
    let bestT = maxDist;
    for (const m of this.mobs) {
      const aimY = m.flying ? 1.2 : m.kind === "crawler" ? 0.4 : 1.1;
      const to = new THREE.Vector3().subVectors(m.mesh.position, origin);
      to.y += aimY;
      const t = to.dot(dir);
      if (t < 0 || t > bestT) continue;
      const closest = origin.clone().addScaledVector(dir, t);
      const center = m.mesh.position.clone().add(new THREE.Vector3(0, aimY, 0));
      const hitR = m.kind === "dragon" ? 1.8 : 0.9;
      if (closest.distanceTo(center) < hitR) {
        bestT = t;
        best = m;
      }
    }
    return best;
  }

  /** Area damage for grenades / explosives */
  damageRadius(center, radius, amount) {
    for (const m of this.mobs) {
      const d = m.mesh.position.distanceTo(center);
      if (d < radius) m.hp -= amount * (1 - d / radius);
    }
  }

  update(dt, player, isNight) {
    this.setNight(isNight);
    const mode = getMode(player.gameMode);
    if (mode.noMonsters) {
      if (this.mobs.length) this.clear();
      return;
    }

    const dist = player.distanceFromOrigin();
    const depth = Math.max(0, 18 - player.pos.y);
    const danger = this.world.dangerAt?.(player.pos.x, player.pos.z) ?? Math.min(1, dist / 260);
    const threaten = mode.alwaysThreat || isNight || dist > 90 || depth > 8 || danger > 0.35;

    if (threaten) {
      this.spawnAcc += dt;
      const distScale = Math.min(3.4, 1 + dist / 65 + depth / 18) * (mode.spawnMult || 1);
      const cap = Math.min(32, Math.floor((5 + player.nightsSurvived * 2) * distScale));
      let interval = Math.max(0.55, (2.8 - player.nightsSurvived * 0.12 - dist / 380) / (mode.spawnMult || 1));
      // Endurance / Dragon Endurance — first wave lands quickly so the mode reads
      if (mode.alwaysThreat && this.mobs.length === 0) interval = Math.min(interval, 0.85);
      if (this.mobs.length < cap && this.spawnAcc > interval) {
        this.spawnAcc = 0;
        const burst = mode.forceDragon ? 1 + (Math.random() > 0.55 ? 1 : 0) : 1 + (Math.random() > 0.7 ? 1 : 0);
        this.spawnNear(player, burst);
      }
    } else if (this.mobs.length && !isNight && !mode.alwaysThreat && Math.random() < dt * 0.1) {
      // Day near keep — weaker mobs despawn (Endurance keeps pressure)
      const idx = this.mobs.findIndex((m) => m.kind === "zombie");
      if (idx >= 0) {
        this.group.remove(this.mobs[idx].mesh);
        this.mobs.splice(idx, 1);
      }
    }

    for (let i = this.mobs.length - 1; i >= 0; i--) {
      const m = this.mobs[i];
      if (m.hp <= 0) {
        this.group.remove(m.mesh);
        this.mobs.splice(i, 1);
        this.lootDrop(player, m.kind);
        continue;
      }

      m.hitCd = Math.max(0, m.hitCd - dt);
      const to = new THREE.Vector3().subVectors(player.pos, m.mesh.position);
      if (!m.flying) to.y = 0;
      const d = to.length();
      if (d > 0.001) to.normalize();

      const step = m.speed * dt;
      if (m.flying) {
        // Dragon dive: close the gap then climb
        const dive = d < 14 ? 1.35 : 1;
        m.mesh.position.x += to.x * step * dive;
        m.mesh.position.z += to.z * step * dive;
        const targetY = d < 10 ? player.pos.y + 1.2 : player.pos.y + 5;
        m.mesh.position.y += (targetY - m.mesh.position.y) * Math.min(1, dt * (d < 10 ? 2.4 : 1.5));
        m.mesh.rotation.z = Math.sin(performance.now() * 0.006) * 0.12;
      } else {
        // Mild zig-zag so zombies don't bee-line perfectly
        const sway = Math.sin(performance.now() * 0.003 + i) * 0.35;
        const side = new THREE.Vector3(-to.z, 0, to.x).multiplyScalar(sway * step);
        const nx = m.mesh.position.x + to.x * step + side.x;
        const nz = m.mesh.position.z + to.z * step + side.z;
        if (!this.blocked(nx, m.mesh.position.y, m.mesh.position.z)) m.mesh.position.x = nx;
        if (!this.blocked(m.mesh.position.x, m.mesh.position.y, nz)) m.mesh.position.z = nz;
        const gx = Math.floor(m.mesh.position.x);
        const gz = Math.floor(m.mesh.position.z);
        let gy = Math.floor(m.mesh.position.y);
        if (!isSolid(this.world.get(gx, gy - 1, gz))) m.mesh.position.y -= 8 * dt;
        else m.mesh.position.y = gy;
      }

      m.mesh.lookAt(player.pos.x, m.mesh.position.y, player.pos.z);

      // Skeleton snipes from range (classic mid-fight pressure)
      if (m.kind === "skeleton" && d < 20 && d > 3 && m.hitCd <= 0) {
        player.hurt(Math.floor(m.dmg * 0.7));
        m.hitCd = 1.45;
      } else if (d < m.reach && m.hitCd <= 0) {
        const bonus = Math.floor(dist / 35);
        player.hurt(m.dmg + bonus);
        m.hitCd = m.kind === "dragon" ? 0.75 : m.kind === "crawler" ? 0.9 : 1.05;
      }

      if (!player.holdingGun() && !player.holdingExplosive?.() && player.wantMine && d < 2.6) {
        const origin = player.camera.position;
        const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(player.camera.quaternion);
        const toM = new THREE.Vector3().subVectors(m.mesh.position, origin).normalize();
        if (dir.dot(toM) > 0.7) m.hp -= player.attackPower() * 10 * dt;
      }
    }
  }

  lootDrop(player, kind) {
    player.gainXp?.(xpForKill(kind));
    if (kind === "dragon") {
      player.addItem("ammo", 20 + Math.floor(Math.random() * 30));
      player.addItem("bloodstone", 1 + Math.floor(Math.random() * 2));
      if (Math.random() < 0.4) player.addItem("gold", 2);
      return;
    }
    if (kind === "crawler") {
      if (Math.random() < 0.5) player.addItem("bloodstone", 1);
      player.addItem("ammo", 6 + Math.floor(Math.random() * 8));
      return;
    }
    if (kind === "skeleton") {
      player.addItem("ammo", 8 + Math.floor(Math.random() * 10));
      if (Math.random() < 0.35) player.addItem("iron", 1);
      return;
    }
    if (Math.random() < 0.45) player.addItem("ammo", 4 + Math.floor(Math.random() * 6));
    else if (Math.random() < 0.4) player.addItem("coal", 1);
  }

  blocked(x, y, z) {
    const bx = Math.floor(x);
    const by = Math.floor(y);
    const bz = Math.floor(z);
    return isSolid(this.world.get(bx, by, bz)) || isSolid(this.world.get(bx, by + 1, bz));
  }
}

/** @deprecated alias */
export { MonsterSystem as ZombieSystem };
