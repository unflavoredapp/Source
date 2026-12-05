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
      const dist = 14 + Math.random() * 12;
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
        hp: 12,
        speed: 1.55 + Math.random() * 0.45,
        hitCd: 0,
      });
    }
  }

  makeMesh() {
    const body = new THREE.Group();
    const torsoMat = new THREE.MeshLambertMaterial({ color: 0x4a6b45 });
    const darkMat = new THREE.MeshLambertMaterial({ color: 0x2d3b2c });
    const torso = new THREE.Mesh(new THREE.BoxGeometry(0.5, 0.75, 0.28), torsoMat);
    torso.position.y = 0.95;
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.38, 0.38, 0.38), darkMat);
    head.position.y = 1.5;
    const legL = new THREE.Mesh(new THREE.BoxGeometry(0.18, 0.55, 0.18), darkMat);
    legL.position.set(-0.12, 0.28, 0);
    const legR = legL.clone();
    legR.position.x = 0.12;
    body.add(torso, head, legL, legR);
    return body;
  }

  update(dt, player, isNight) {
    this.setNight(isNight);
    if (isNight) {
      this.spawnAcc += dt;
      const cap = Math.min(18, 4 + player.nightsSurvived * 2);
      if (this.zombies.length < cap && this.spawnAcc > Math.max(1.2, 3.5 - player.nightsSurvived * 0.2)) {
        this.spawnAcc = 0;
        this.spawnNear(player, 1 + (Math.random() > 0.7 ? 1 : 0));
      }
    } else if (this.zombies.length && Math.random() < dt * 0.15) {
      // dawn burn-off
      const z = this.zombies.pop();
      this.group.remove(z.mesh);
    }

    for (let i = this.zombies.length - 1; i >= 0; i--) {
      const z = this.zombies[i];
      z.hitCd = Math.max(0, z.hitCd - dt);
      const to = new THREE.Vector3().subVectors(player.pos, z.mesh.position);
      to.y = 0;
      const dist = to.length();
      if (dist > 0.001) to.normalize();

      // simple step movement with collision
      const step = z.speed * dt;
      const nx = z.mesh.position.x + to.x * step;
      const nz = z.mesh.position.z + to.z * step;
      if (!this.blocked(nx, z.mesh.position.y, z.mesh.position.z)) z.mesh.position.x = nx;
      if (!this.blocked(z.mesh.position.x, z.mesh.position.y, nz)) z.mesh.position.z = nz;

      // gravity / ground snap
      const gx = Math.floor(z.mesh.position.x);
      const gz = Math.floor(z.mesh.position.z);
      let gy = Math.floor(z.mesh.position.y);
      if (!isSolid(this.world.get(gx, gy - 1, gz))) {
        z.mesh.position.y -= 8 * dt;
      } else {
        z.mesh.position.y = gy;
      }

      z.mesh.lookAt(player.pos.x, z.mesh.position.y, player.pos.z);

      if (dist < 1.15 && z.hitCd <= 0) {
        player.hurt(8 + player.nightsSurvived);
        z.hitCd = 1.1;
      }

      // player melee
      if (player.wantMine && dist < 2.4) {
        const origin = player.camera.position;
        const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(player.camera.quaternion);
        const toZ = new THREE.Vector3().subVectors(z.mesh.position, origin).normalize();
        if (dir.dot(toZ) > 0.72) {
          z.hp -= player.attackPower() * 8 * dt;
          if (z.hp <= 0) {
            this.group.remove(z.mesh);
            this.zombies.splice(i, 1);
            if (Math.random() < 0.35) player.addItem("coal", 1);
          }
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
