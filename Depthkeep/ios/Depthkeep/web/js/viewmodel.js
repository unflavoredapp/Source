import * as THREE from "three";

/** Dual-arm FPS viewmodel (CMZ-style sleeves + held item). */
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
    this._compassNeedle = null;
    this.setMode("pick");
  }

  makeArm(side) {
    const g = new THREE.Group();
    g.position.set(side * 0.34, -0.42, -0.38);
    g.rotation.x = 0.25;
    g.rotation.z = side * -0.15;
    // Ribbed dark-blue sleeve (CMZ sweater look)
    const sleeveMat = new THREE.MeshLambertMaterial({ color: 0x243552 });
    for (let i = 0; i < 5; i++) {
      const rib = new THREE.Mesh(new THREE.BoxGeometry(0.14, 0.07, 0.16), sleeveMat);
      rib.position.set(0, 0.22 - i * 0.075, 0.02);
      g.add(rib);
    }
    const cuff = new THREE.Mesh(
      new THREE.BoxGeometry(0.145, 0.05, 0.165),
      new THREE.MeshLambertMaterial({ color: 0x1a2840 })
    );
    cuff.position.set(0, -0.08, 0.04);
    // Grey tactical glove
    const glove = new THREE.Mesh(
      new THREE.BoxGeometry(0.125, 0.12, 0.15),
      new THREE.MeshLambertMaterial({ color: 0x6a7078 })
    );
    glove.position.set(0, -0.16, 0.1);
    const knuckle = new THREE.Mesh(
      new THREE.BoxGeometry(0.12, 0.04, 0.08),
      new THREE.MeshLambertMaterial({ color: 0x8a9098 })
    );
    knuckle.position.set(0, -0.14, 0.16);
    g.add(cuff, glove, knuckle);
    return g;
  }

  clearHeld() {
    this._compassNeedle = null;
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
    // Compass is one-handed like CMZ — tuck the left arm
    this.leftArm.visible = mode !== "compass";
    if (mode === "pick") this.held.add(this.makePick());
    else if (mode === "pick_blood") this.held.add(this.makePick(0xc02828));
    else if (mode === "axe") this.held.add(this.makeAxe());
    else if (mode === "axe_blood") this.held.add(this.makeAxe(0xc02828));
    else if (mode === "compass") this.held.add(this.makeCompass());
    else if (mode === "pistol") this.held.add(this.makePistol());
    else if (mode === "shotgun") this.held.add(this.makeShotgun());
    else if (mode === "smg") this.held.add(this.makeSmg());
    else if (mode === "lmg") this.held.add(this.makeLmg());
    else if (mode === "rifle") this.held.add(this.makeRifle());
    else if (mode === "laser") this.held.add(this.makeLaser());
    else if (mode === "grenade") this.held.add(this.makeGrenade());
    else if (mode === "block") this.held.add(this.makeBlock());
    else if (mode === "hands") {
      /* bare hands */
    } else this.held.add(this.makePick());
  }

  makePick(headColor = 0x9a9aa0) {
    const g = new THREE.Group();
    const wood = new THREE.MeshLambertMaterial({ color: 0x8a5a32 });
    const steel = new THREE.MeshLambertMaterial({
      color: headColor,
      emissive: headColor === 0xc02828 ? 0x501010 : 0x222228,
      emissiveIntensity: headColor === 0xc02828 ? 0.35 : 0.15,
    });
    const haft = new THREE.Mesh(new THREE.BoxGeometry(0.045, 0.62, 0.045), wood);
    haft.position.set(0.02, 0.08, 0);
    haft.rotation.z = 0.55;
    // Curved CMZ-style pick head
    const head = new THREE.Mesh(new THREE.BoxGeometry(0.28, 0.09, 0.07), steel);
    head.position.set(0.16, 0.34, 0);
    head.rotation.z = 0.55;
    const tip = new THREE.Mesh(new THREE.BoxGeometry(0.14, 0.06, 0.05), steel);
    tip.position.set(0.3, 0.28, 0);
    tip.rotation.z = 0.95;
    const tip2 = new THREE.Mesh(new THREE.BoxGeometry(0.12, 0.05, 0.05), steel);
    tip2.position.set(0.04, 0.4, 0);
    tip2.rotation.z = 0.15;
    g.add(haft, head, tip, tip2);
    g.rotation.z = -0.15;
    return g;
  }

  /** Wooden haft + steel axe bit (blue default, bloodstone red optional). */
  makeAxe(headColor = 0x5a7ab0) {
    const g = new THREE.Group();
    const wood = new THREE.MeshLambertMaterial({ color: 0x8a5530 });
    const steel = new THREE.MeshLambertMaterial({
      color: headColor,
      emissive: headColor === 0xc02828 ? 0x501010 : 0x203050,
      emissiveIntensity: 0.22,
    });
    const darkSteel = new THREE.MeshLambertMaterial({
      color: headColor === 0xc02828 ? 0x6a2020 : 0x3a5078,
    });
    // Long straight haft
    const haft = new THREE.Mesh(new THREE.BoxGeometry(0.038, 0.72, 0.038), wood);
    haft.position.set(0.04, 0.02, 0);
    haft.rotation.z = 0.42;
    // Socket / eye
    const eye = new THREE.Mesh(new THREE.BoxGeometry(0.07, 0.09, 0.07), darkSteel);
    eye.position.set(0.12, 0.34, 0);
    eye.rotation.z = 0.42;
    // Broad axe blade flaring outward
    const blade = new THREE.Mesh(new THREE.BoxGeometry(0.2, 0.16, 0.035), steel);
    blade.position.set(0.24, 0.3, 0);
    blade.rotation.z = 0.55;
    const flare = new THREE.Mesh(new THREE.BoxGeometry(0.08, 0.22, 0.028), steel);
    flare.position.set(0.34, 0.26, 0);
    flare.rotation.z = 0.75;
    const poll = new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.08, 0.05), darkSteel);
    poll.position.set(0.05, 0.38, 0);
    poll.rotation.z = 0.42;
    g.add(haft, eye, blade, flare, poll);
    g.position.set(0.02, -0.02, 0.02);
    g.rotation.z = -0.08;
    return g;
  }

  /** Pocket compass / watch held in hand — needle tracks yaw. */
  makeCompass() {
    const g = new THREE.Group();
    g.position.set(-0.02, 0.06, 0.12);
    g.rotation.x = -1.05;
    g.rotation.y = 0.05;
    g.scale.setScalar(1.35);

    const silver = new THREE.MeshLambertMaterial({ color: 0xc8ccd2 });
    const dark = new THREE.MeshLambertMaterial({ color: 0x101418 });
    const gold = new THREE.MeshLambertMaterial({
      color: 0xd4a017,
      emissive: 0x664008,
      emissiveIntensity: 0.25,
    });

    const caseOuter = new THREE.Mesh(new THREE.CylinderGeometry(0.11, 0.11, 0.028, 24), silver);
    caseOuter.rotation.x = Math.PI / 2;
    const face = new THREE.Mesh(new THREE.CylinderGeometry(0.095, 0.095, 0.012, 24), dark);
    face.rotation.x = Math.PI / 2;
    face.position.z = 0.012;
    const rim = new THREE.Mesh(new THREE.TorusGeometry(0.1, 0.008, 8, 24), gold);
    rim.position.z = 0.014;

    // Hour marks as small gold boxes
    for (let i = 0; i < 12; i++) {
      const a = (i / 12) * Math.PI * 2;
      const mark = new THREE.Mesh(new THREE.BoxGeometry(0.012, 0.004, 0.018), gold);
      mark.position.set(Math.sin(a) * 0.072, Math.cos(a) * 0.072, 0.02);
      mark.rotation.z = -a;
      g.add(mark);
    }

    const pivot = new THREE.Group();
    pivot.position.z = 0.022;
    const needle = new THREE.Mesh(new THREE.BoxGeometry(0.012, 0.078, 0.006), new THREE.MeshLambertMaterial({ color: 0xf2f2f2 }));
    needle.position.y = 0.03;
    const hub = new THREE.Mesh(new THREE.BoxGeometry(0.02, 0.02, 0.01), gold);
    pivot.add(needle, hub);
    this._compassNeedle = pivot;

    const crown = new THREE.Mesh(new THREE.BoxGeometry(0.03, 0.03, 0.04), silver);
    crown.position.set(0, 0.12, 0);

    g.add(caseOuter, face, rim, pivot, crown);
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

  makeShotgun() {
    const g = this.makeRifle();
    const tube = new THREE.Mesh(
      new THREE.BoxGeometry(0.05, 0.05, 0.35),
      new THREE.MeshLambertMaterial({ color: 0x3a3a3a })
    );
    tube.position.set(0, 0.0, 0.35);
    g.add(tube);
    return g;
  }

  makeSmg() {
    const g = new THREE.Group();
    const body = new THREE.Mesh(
      new THREE.BoxGeometry(0.07, 0.11, 0.36),
      new THREE.MeshLambertMaterial({ color: 0x2a2a2a })
    );
    body.position.set(0, 0.04, 0.08);
    const mag = new THREE.Mesh(
      new THREE.BoxGeometry(0.05, 0.16, 0.08),
      new THREE.MeshLambertMaterial({ color: 0x1a1a1a })
    );
    mag.position.set(0, -0.08, 0.02);
    const barrel = new THREE.Mesh(
      new THREE.BoxGeometry(0.035, 0.035, 0.18),
      new THREE.MeshLambertMaterial({ color: 0x111111 })
    );
    barrel.position.set(0, 0.05, 0.3);
    g.add(body, mag, barrel);
    return g;
  }

  makeLmg() {
    const g = this.makeRifle();
    const box = new THREE.Mesh(
      new THREE.BoxGeometry(0.14, 0.1, 0.2),
      new THREE.MeshLambertMaterial({ color: 0x3a4038 })
    );
    box.position.set(0.08, 0.02, 0.05);
    const bipod = new THREE.Mesh(
      new THREE.BoxGeometry(0.16, 0.02, 0.02),
      new THREE.MeshLambertMaterial({ color: 0x555555 })
    );
    bipod.position.set(0, -0.04, 0.35);
    g.add(box, bipod);
    return g;
  }

  makeLaser() {
    const g = this.makeRifle();
    const glow = new THREE.Mesh(
      new THREE.BoxGeometry(0.04, 0.04, 0.5),
      new THREE.MeshLambertMaterial({ color: 0x40c0ff, emissive: 0x2080ff, emissiveIntensity: 0.85 })
    );
    glow.position.set(0, 0.1, 0.2);
    const stripe = new THREE.Mesh(
      new THREE.BoxGeometry(0.06, 0.02, 0.4),
      new THREE.MeshLambertMaterial({ color: 0xc45c2a })
    );
    stripe.position.set(0, 0.12, 0.1);
    g.add(glow, stripe);
    return g;
  }

  makeGrenade() {
    const g = new THREE.Group();
    const body = new THREE.Mesh(
      new THREE.SphereGeometry(0.07, 10, 10),
      new THREE.MeshLambertMaterial({ color: 0x3a5a30 })
    );
    const pin = new THREE.Mesh(
      new THREE.BoxGeometry(0.02, 0.06, 0.02),
      new THREE.MeshLambertMaterial({ color: 0xc0c0c0 })
    );
    pin.position.y = 0.08;
    g.add(body, pin);
    g.position.set(0.02, 0.04, 0.1);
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

  update(dt, moving, yaw = 0) {
    this.bob += dt * (moving ? 10 : 2);
    this.kick = Math.max(0, this.kick - dt * 8);
    const bobY = Math.sin(this.bob) * (moving ? 0.012 : 0.004);
    const bobX = Math.cos(this.bob * 0.5) * (moving ? 0.008 : 0.002);
    this.root.position.set(bobX, bobY - this.kick * 0.03, this.kick * 0.04);
    this.held.rotation.x = -this.kick * 0.28;

    if (this._compassNeedle) {
      // Needle points north (world -Z); yaw 0 looks -Z so needle sits upright then
      this._compassNeedle.rotation.z = -yaw;
    }
  }
}
