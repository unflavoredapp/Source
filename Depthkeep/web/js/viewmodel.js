import * as THREE from "three";

/** Dual-arm FPS viewmodel (CMZ-style gloves + held item). */
export class ViewModel {
  constructor(camera) {
    this.root = new THREE.Group();
    camera.add(this.root);

    this.leftArm = this.makeArm(-1);
    this.rightArm = this.makeArm(1);
    this.root.add(this.leftArm, this.rightArm);

    this.held = new THREE.Group();
    this.held.position.set(0.22, -0.28, -0.42);
    this.root.add(this.held);

    this.mode = null;
    this.bob = 0;
    this.kick = 0;
    this.setMode("pick");
  }

  makeArm(side) {
    const g = new THREE.Group();
    g.position.set(side * 0.34, -0.42, -0.38);
    g.rotation.x = 0.25;
    g.rotation.z = side * -0.15;
    const sleeve = new THREE.Mesh(
      new THREE.BoxGeometry(0.13, 0.42, 0.15),
      new THREE.MeshLambertMaterial({ color: 0x2a3a55 })
    );
    sleeve.position.set(0, 0.08, 0.02);
    const glove = new THREE.Mesh(
      new THREE.BoxGeometry(0.12, 0.12, 0.14),
      new THREE.MeshLambertMaterial({ color: 0x22262c })
    );
    glove.position.set(0, -0.14, 0.1);
    g.add(sleeve, glove);
    return g;
  }

  clearHeld() {
    while (this.held.children.length) {
      const c = this.held.children.pop();
      c.traverse((o) => {
        o.geometry?.dispose();
        if (o.material) {
          if (Array.isArray(o.material)) o.material.forEach((m) => m.dispose());
          else o.material.dispose();
        }
      });
    }
  }

  setMode(mode) {
    if (this.mode === mode) return;
    this.mode = mode;
    this.clearHeld();
    if (mode === "pick") this.held.add(this.makePick());
    else if (mode === "pistol") this.held.add(this.makePistol());
    else if (mode === "rifle") this.held.add(this.makeRifle());
    else if (mode === "block") this.held.add(this.makeBlock());
    else if (mode === "hands") {
      /* bare hands — arms only */
    } else this.held.add(this.makePick());
  }

  makePick() {
    const g = new THREE.Group();
    const haft = new THREE.Mesh(
      new THREE.BoxGeometry(0.05, 0.55, 0.05),
      new THREE.MeshLambertMaterial({ color: 0x6b4424 })
    );
    haft.position.y = 0.1;
    haft.rotation.z = 0.4;
    const head = new THREE.Mesh(
      new THREE.BoxGeometry(0.22, 0.08, 0.08),
      new THREE.MeshLambertMaterial({ color: 0x8a8a8a })
    );
    head.position.set(0.12, 0.32, 0);
    head.rotation.z = 0.4;
    g.add(haft, head);
    return g;
  }

  makePistol() {
    const g = new THREE.Group();
    const body = new THREE.Mesh(
      new THREE.BoxGeometry(0.08, 0.14, 0.28),
      new THREE.MeshLambertMaterial({ color: 0x2a2a2a })
    );
    body.position.set(0, 0.02, 0.05);
    const grip = new THREE.Mesh(
      new THREE.BoxGeometry(0.07, 0.16, 0.1),
      new THREE.MeshLambertMaterial({ color: 0x1a1a1a })
    );
    grip.position.set(0, -0.08, -0.02);
    grip.rotation.x = 0.25;
    g.add(body, grip);
    return g;
  }

  makeRifle() {
    const g = new THREE.Group();
    const body = new THREE.Mesh(
      new THREE.BoxGeometry(0.08, 0.12, 0.55),
      new THREE.MeshLambertMaterial({ color: 0x2a2a2a })
    );
    body.position.set(0, 0.04, 0.1);
    const stock = new THREE.Mesh(
      new THREE.BoxGeometry(0.07, 0.1, 0.18),
      new THREE.MeshLambertMaterial({ color: 0x6b4424 })
    );
    stock.position.set(0, 0.0, -0.22);
    const barrel = new THREE.Mesh(
      new THREE.BoxGeometry(0.04, 0.04, 0.28),
      new THREE.MeshLambertMaterial({ color: 0x1a1a1a })
    );
    barrel.position.set(0, 0.06, 0.42);
    g.add(body, stock, barrel);
    return g;
  }

  makeBlock() {
    return new THREE.Mesh(
      new THREE.BoxGeometry(0.18, 0.18, 0.18),
      new THREE.MeshLambertMaterial({ color: 0xa8733d })
    );
  }

  pulseFire() {
    this.kick = 1;
  }

  update(dt, moving) {
    this.bob += dt * (moving ? 10 : 2);
    this.kick = Math.max(0, this.kick - dt * 8);
    const bobY = Math.sin(this.bob) * (moving ? 0.012 : 0.004);
    const bobX = Math.cos(this.bob * 0.5) * (moving ? 0.008 : 0.002);
    this.root.position.set(bobX, bobY - this.kick * 0.03, this.kick * 0.04);
    this.held.rotation.x = -this.kick * 0.28;
  }
}
