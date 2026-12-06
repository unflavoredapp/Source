import * as THREE from "three";
import { isSolid } from "./blocks.js";

export class ZombieSystem {
  constructor(scene, world) {
    this.scene = scene;
    this.world = world;
    this.zombies = [];
    this.group = new THREE.Group();
    this.scene.add(this.group);
    this.spawnAcc = 0;
    this.nightActive = false;
  }

  clear() {
    for (const z of this.zombies) this.group.remove(z.mesh);
    this.zombies = [];
  }

  setNight(active) {
    this.nightActive = active;
    if (!active) this.spawnAcc = 0;
  }

  spawnNear(player, count = 1) {
    for (let i = 0; i < count; i++) {
      const ang = Math.random() * Math.PI * 2;
      const dist = 16 + Math.random() * 14;
      let x = Math.floor(player.pos.x + Math.cos(ang) * dist);
      let z = Math.floor(player.pos.z + Math.sin(ang) * dist);
      x = Math.max(2, Math.min(this.world.sizeX - 3, x));
      z = Math.max(2, Math.min(this.world.sizeZ - 3, z));
      let y = this.world.sizeY - 2;
      for (; y > 1; y--) {
        if (isSolid(this.world.get(x, y, z)) && !isSolid(this.world.get(x, y + 1, z))) {
          y += 1;
          break;
        }
      }
      const mesh = this.makeMesh();
      mesh.position.set(x + 0.5, y, z + 0.5);
      this.group.add(mesh);
      this.zombies.push({
        mesh,
        hp: 28,
        speed: 1.7 + Math.random() * 0.5,
        hitCd: 0,
      });
    }
  }

  makeMesh() {
    const body = new THREE.Group();
    const skin = new THREE.MeshLambertMaterial({ color: 0x2a3328 });
    const dark = new THREE.MeshLambertMaterial({ color: 0x151910 });
    const eyeMat = new THREE.MeshBasicMaterial({ color: 0xffe56a });

    const torso = new THREE.Mesh(new THREE.BoxGeometry(0.55, 0.85, 0.3), skin);
    torso.position.y = 1.05;
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.42, 0.48, 0.4), dark);
    head.position.y = 1.7;
    const hair = new THREE.Mesh(new THREE.BoxGeometry(0.44, 0.35, 0.2), dark);
    hair.position.set(0, 1.9, -0.05);
    const rib = new THREE.Mesh(new THREE.BoxGeometry(0.4, 0.35, 0.08), new THREE.MeshLambertMaterial({ color: 0x4a4038 }));
    rib.position.set(0, 1.05, 0.16);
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
    body.add(torso, head, hair, rib, eyeL, eyeR, armL, armR, legL, legR);
    return body;
  }

  rayHit(origin, dir, maxDist = 40) {
    let best = null;
    let bestT = maxDist;
    for (const z of this.zombies) {
      const to = new THREE.Vector3().subVectors(z.mesh.position, origin);
      to.y += 1.1;
      const t = to.dot(dir);
      if (t < 0 || t > bestT) continue;
      const closest = origin.clone().addScaledVector(dir, t);
      const dist = closest.distanceTo(z.mesh.position.clone().add(new THREE.Vector3(0, 1.1, 0)));
      if (dist < 0.85) {
        bestT = t;
        best = z;
      }
    }
    return best;
  }

  update(dt, player, isNight) {
    this.setNight(isNight);
    if (isNight) {
      this.spawnAcc += dt;
      const distScale = Math.min(2.5, 1 + player.distanceFromOrigin() / 80);
      const cap = Math.min(22, Math.floor((4 + player.nightsSurvived * 2) * distScale));
      if (this.zombies.length < cap && this.spawnAcc > Math.max(0.9, 3.2 - player.nightsSurvived * 0.15)) {
        this.spawnAcc = 0;
        this.spawnNear(player, 1 + (Math.random() > 0.65 ? 1 : 0));
      }
    } else if (this.zombies.length && Math.random() < dt * 0.12) {
      const z = this.zombies.pop();
      this.group.remove(z.mesh);
    }

    for (let i = this.zombies.length - 1; i >= 0; i--) {
      const z = this.zombies[i];
      if (z.hp <= 0) {
        this.group.remove(z.mesh);
        this.zombies.splice(i, 1);
        if (Math.random() < 0.45) player.addItem("ammo", 4 + Math.floor(Math.random() * 6));
        else if (Math.random() < 0.4) player.addItem("coal", 1);
        continue;
      }

      z.hitCd = Math.max(0, z.hitCd - dt);
      const to = new THREE.Vector3().subVectors(player.pos, z.mesh.position);
      to.y = 0;
      const dist = to.length();
      if (dist > 0.001) to.normalize();

      const step = z.speed * dt;
      const nx = z.mesh.position.x + to.x * step;
      const nz = z.mesh.position.z + to.z * step;
      if (!this.blocked(nx, z.mesh.position.y, z.mesh.position.z)) z.mesh.position.x = nx;
      if (!this.blocked(z.mesh.position.x, z.mesh.position.y, nz)) z.mesh.position.z = nz;

      const gx = Math.floor(z.mesh.position.x);
      const gz = Math.floor(z.mesh.position.z);
      let gy = Math.floor(z.mesh.position.y);
      if (!isSolid(this.world.get(gx, gy - 1, gz))) {
        z.mesh.position.y -= 8 * dt;
      } else {
        z.mesh.position.y = gy;
      }

      z.mesh.lookAt(player.pos.x, z.mesh.position.y, player.pos.z);

      if (dist < 1.2 && z.hitCd <= 0) {
        const dmg = 9 + player.nightsSurvived + Math.floor(player.distanceFromOrigin() / 40);
        player.hurt(dmg);
        z.hitCd = 1.05;
      }

      if (!player.holdingGun() && player.wantMine && dist < 2.4) {
        const origin = player.camera.position;
        const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(player.camera.quaternion);
        const toZ = new THREE.Vector3().subVectors(z.mesh.position, origin).normalize();
        if (dir.dot(toZ) > 0.72) {
          z.hp -= player.attackPower() * 10 * dt;
        }
      }
    }
  }

  blocked(x, y, z) {
    const bx = Math.floor(x);
    const by = Math.floor(y);
    const bz = Math.floor(z);
    return isSolid(this.world.get(bx, by, bz)) || isSolid(this.world.get(bx, by + 1, bz));
  }
}
