import * as THREE from "three";
import { World } from "./world.js";
import { Player } from "./player.js";
import { ZombieSystem } from "./zombies.js";
import { UI } from "./ui.js";
import { emptyInventory } from "./blocks.js";
import { hasSave, loadSave, writeSave, clearSave } from "./save.js";

const canvas = document.getElementById("game");
const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: "high-performance" });
renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
renderer.setSize(window.innerWidth, window.innerHeight, false);
renderer.outputColorSpace = THREE.SRGBColorSpace;

const scene = new THREE.Scene();
scene.background = new THREE.Color(0x7eb3c9);
scene.fog = new THREE.Fog(0x7eb3c9, 42, 95);

const camera = new THREE.PerspectiveCamera(72, window.innerWidth / window.innerHeight, 0.08, 140);
const hemi = new THREE.HemisphereLight(0xc5e0ef, 0x4a3a28, 1.15);
scene.add(hemi);
const sun = new THREE.DirectionalLight(0xfff2dc, 1.35);
sun.position.set(40, 60, 20);
scene.add(sun);
const fill = new THREE.AmbientLight(0x6a7a88, 0.28);
scene.add(fill);
const moon = new THREE.DirectionalLight(0x6e87b5, 0.0);
moon.position.set(-30, 40, -20);
scene.add(moon);

const world = new World(scene);
const player = new Player(camera, world);
const zombies = new ZombieSystem(scene, world);
const ui = new UI(player);

let playing = false;
let dayTime = 0.22; // 0..1
let wasNight = false;
let saveAcc = 0;
let pointerLocked = false;

const lookState = { active: false, id: null, x: 0, y: 0 };
const joy = {
  active: false,
  id: null,
  ox: 0,
  oy: 0,
  dx: 0,
  dy: 0,
};

function resize() {
  const w = window.innerWidth;
  const h = window.innerHeight;
  renderer.setSize(w, h, false);
  camera.aspect = w / h;
  camera.updateProjectionMatrix();
}
window.addEventListener("resize", resize);

function isNight() {
  return dayTime > 0.62 || dayTime < 0.18;
}

function applySky() {
  const night = isNight();
  const t = night ? 1 : Math.max(0, (dayTime - 0.5) / 0.12);
  const dayCol = new THREE.Color(0x7eb3c9);
  const duskCol = new THREE.Color(0xc47a4a);
  const nightCol = new THREE.Color(0x10151c);
  let col = dayCol;
  if (dayTime > 0.55 && dayTime < 0.7) col = dayCol.clone().lerp(duskCol, (dayTime - 0.55) / 0.15);
  else if (night) col = nightCol;
  scene.background.copy(col);
  scene.fog.color.copy(col);
  sun.intensity = night ? 0.05 : 1.05;
  moon.intensity = night ? 0.55 : 0.0;
  hemi.intensity = night ? 0.25 : 0.85;
}

function startNew() {
  clearSave();
  world.generate(Math.floor(Math.random() * 100000));
  world.rebuildMesh();
  player.spawnAt(world.spawn);
  player.yaw = 0; // look toward -Z into the keep doorway
  player.pitch = -0.12;
  player.syncCamera();
  player.inventory = emptyInventory();
  Object.assign(player.inventory, {
    dirt: 12,
    wood: 16,
    plank: 8,
    stone: 8,
    coal: 2,
    brick: 8,
    plaster: 12,
    wood_panel: 8,
    stick: 8,
    pick_wood: 1,
    chair: 2,
    table: 1,
    bed: 1,
    lantern: 2,
    carpet_red: 4,
    door: 1,
  });
  player.hotbar = ["pick_wood", "plaster", "chair", "table", "lantern", "carpet_red"];
  player.nightsSurvived = 0;
  player.blocksMined = 0;
  zombies.clear();
  dayTime = 0.22;
  enterPlay();
  ui.toast("Furnish the keep — walls, chairs, lanterns.");
}

function continueSave() {
  const data = loadSave();
  if (!data) return startNew();
  world.generate(1);
  world.load(data.world);
  world.rebuildMesh();
  player.load(data.player);
  dayTime = data.dayTime ?? 0.22;
  zombies.clear();
  enterPlay();
  ui.toast("Welcome back, keeper.");
}

function enterPlay() {
  playing = true;
  document.body.classList.add("playing");
  document.getElementById("title-screen").hidden = true;
  document.getElementById("death-screen").hidden = true;
  applySky();
}

function persist() {
  writeSave({
    world: world.serialize(),
    player: player.serialize(),
    dayTime,
  });
}

// Title buttons
const continueBtn = document.getElementById("btn-continue");
if (hasSave()) continueBtn.hidden = false;
document.getElementById("btn-play").addEventListener("click", startNew);
continueBtn.addEventListener("click", continueSave);
document.getElementById("btn-respawn").addEventListener("click", () => {
  player.spawnAt(world.spawn);
  player.health = player.maxHealth;
  player.dead = false;
  document.getElementById("death-screen").hidden = true;
  ui.toast("Back to the keep.");
});

// Desktop look / move
const keys = new Set();
window.addEventListener("keydown", (e) => {
  keys.add(e.code);
  if (!playing || ui.panelOpen) return;
  if (e.code === "Digit1") player.selected = 0;
  if (e.code === "Digit2") player.selected = 1;
  if (e.code === "Digit3") player.selected = 2;
  if (e.code === "Digit4") player.selected = 3;
  if (e.code === "Digit5") player.selected = 4;
  if (e.code === "Digit6") player.selected = 5;
  if (e.code === "KeyE" || e.code === "Tab") {
    e.preventDefault();
    ui.panelOpen ? ui.hidePanel() : ui.showPanel();
  }
  if (e.code === "Space") player.wantJump = true;
});
window.addEventListener("keyup", (e) => keys.delete(e.code));

canvas.addEventListener("click", () => {
  if (!playing || ui.panelOpen) return;
  if (!("ontouchstart" in window)) canvas.requestPointerLock?.();
});
document.addEventListener("pointerlockchange", () => {
  pointerLocked = document.pointerLockElement === canvas;
});
window.addEventListener("mousemove", (e) => {
  if (!playing || ui.panelOpen) return;
  if (pointerLocked) player.lookDelta(e.movementX, e.movementY);
});
window.addEventListener("mousedown", (e) => {
  if (!playing || ui.panelOpen || "ontouchstart" in window) return;
  if (e.button === 0) player.wantMine = true;
  if (e.button === 2) player.wantPlace = true;
});
window.addEventListener("mouseup", (e) => {
  if (e.button === 0) player.wantMine = false;
});
window.addEventListener("contextmenu", (e) => e.preventDefault());
window.addEventListener("wheel", (e) => {
  if (!playing) return;
  player.selected = (player.selected + (e.deltaY > 0 ? 1 : -1) + 6) % 6;
});

// Touch controls
const joyEl = document.getElementById("joystick");
const knobEl = document.getElementById("joystick-knob");
const btnMine = document.getElementById("btn-mine");
const btnPlace = document.getElementById("btn-place");
const btnJump = document.getElementById("btn-jump");

function joyReset() {
  joy.active = false;
  joy.id = null;
  joy.dx = 0;
  joy.dy = 0;
  knobEl.style.transform = "translate(0,0)";
}

joyEl.addEventListener("pointerdown", (e) => {
  joy.active = true;
  joy.id = e.pointerId;
  const rect = joyEl.getBoundingClientRect();
  joy.ox = rect.left + rect.width / 2;
  joy.oy = rect.top + rect.height / 2;
  joyEl.setPointerCapture(e.pointerId);
});
joyEl.addEventListener("pointermove", (e) => {
  if (!joy.active || e.pointerId !== joy.id) return;
  let dx = e.clientX - joy.ox;
  let dy = e.clientY - joy.oy;
  const max = 42;
  const len = Math.hypot(dx, dy) || 1;
  if (len > max) {
    dx = (dx / len) * max;
    dy = (dy / len) * max;
  }
  joy.dx = dx / max;
  joy.dy = dy / max;
  knobEl.style.transform = `translate(${dx}px,${dy}px)`;
});
joyEl.addEventListener("pointerup", joyReset);
joyEl.addEventListener("pointercancel", joyReset);

btnMine.addEventListener("pointerdown", (e) => {
  e.preventDefault();
  player.wantMine = true;
});
btnMine.addEventListener("pointerup", () => (player.wantMine = false));
btnMine.addEventListener("pointercancel", () => (player.wantMine = false));
btnPlace.addEventListener("pointerdown", (e) => {
  e.preventDefault();
  player.wantPlace = true;
});
btnJump.addEventListener("pointerdown", (e) => {
  e.preventDefault();
  player.wantJump = true;
});

// Look: right-side drag on canvas / touch layer
function onLookStart(e) {
  if (!playing || ui.panelOpen) return;
  if (e.target.closest?.("#joystick, #action-pad, #hotbar, #btn-menu, .sheet")) return;
  // left half reserved for joystick on touch
  if (e.pointerType === "touch" && e.clientX < window.innerWidth * 0.42) return;
  lookState.active = true;
  lookState.id = e.pointerId;
  lookState.x = e.clientX;
  lookState.y = e.clientY;
}
function onLookMove(e) {
  if (!lookState.active || e.pointerId !== lookState.id) return;
  const dx = e.clientX - lookState.x;
  const dy = e.clientY - lookState.y;
  lookState.x = e.clientX;
  lookState.y = e.clientY;
  player.lookDelta(dx, dy);
}
function onLookEnd(e) {
  if (e.pointerId === lookState.id) lookState.active = false;
}
window.addEventListener("pointerdown", onLookStart);
window.addEventListener("pointermove", onLookMove);
window.addEventListener("pointerup", onLookEnd);
window.addEventListener("pointercancel", onLookEnd);

let last = performance.now();
function frame(now) {
  const dt = Math.min(0.05, (now - last) / 1000);
  last = now;

  if (playing && !ui.panelOpen && !player.dead) {
    // keyboard move
    let mx = 0;
    let mz = 0;
    if (keys.has("KeyW") || keys.has("ArrowUp")) mz += 1;
    if (keys.has("KeyS") || keys.has("ArrowDown")) mz -= 1;
    if (keys.has("KeyA") || keys.has("ArrowLeft")) mx -= 1;
    if (keys.has("KeyD") || keys.has("ArrowRight")) mx += 1;
    if (joy.active) {
      mx += joy.dx;
      mz += -joy.dy;
    }
    player.move.x = mx;
    player.move.z = mz;

    dayTime = (dayTime + dt / 180) % 1; // ~3 min full cycle
    const night = isNight();
    if (night && !wasNight) ui.toast("Night falls. Hold the keep.");
    if (!night && wasNight) {
      player.nightsSurvived += 1;
      ui.toast(`Dawn. Nights endured: ${player.nightsSurvived}`);
      player.health = Math.min(player.maxHealth, player.health + 20);
    }
    wasNight = night;
    applySky();

    player.update(dt);
    zombies.update(dt, player, night);
    world.rebuildMesh();

    ui.update(dt, dayTime, night, player.pos.y);

    saveAcc += dt;
    if (saveAcc > 8) {
      saveAcc = 0;
      persist();
    }

    if (player.dead) {
      document.getElementById("death-screen").hidden = false;
      document.getElementById("death-msg").textContent =
        `Mined ${player.blocksMined} blocks · survived ${player.nightsSurvived} nights`;
      persist();
    }
  } else if (playing) {
    ui.update(dt, dayTime, isNight(), player.pos.y);
  }

  renderer.render(scene, camera);
  requestAnimationFrame(frame);
}

resize();
requestAnimationFrame(frame);

// Preload a quiet empty mesh so first play feels faster
world.generate(42);
world.rebuildMesh();
