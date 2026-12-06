import * as THREE from "three";
import { World } from "./world.js";
import { Player } from "./player.js";
import { MonsterSystem } from "./monsters.js";
import { UI, blockLookName } from "./ui.js";
import { ViewModel } from "./viewmodel.js";
import { emptyInventory, CATALOG_STATS, ITEMS } from "./blocks.js";
import { unifyItemDefinitions } from "./item-catalog.js";
import { ConstructionProjects } from "./construction-projects.js";
import { XP } from "./leveling.js";
import { getMode } from "./modes.js";
import { hasSave, loadSave, writeSave, clearSave } from "./save.js";
import { getBlockAtlas } from "./textures.js";

// One item def feeds craft / inventory / storage / building / drops / worldgen
unifyItemDefinitions();
// Warm grit atlas once (CMZ-inspired procedural tops — original art)
getBlockAtlas();

const canvas = document.getElementById("game");
// No AA + capped DPR keeps fill-rate down on older phones while chunks stream in
const renderer = new THREE.WebGLRenderer({ canvas, antialias: false, powerPreference: "high-performance" });
renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.5));
renderer.setSize(window.innerWidth, window.innerHeight, false);
renderer.outputColorSpace = THREE.SRGBColorSpace;

const scene = new THREE.Scene();
// Sky slightly distinct from fog so fading ground doesn't read as empty void
scene.background = new THREE.Color(0x7aa7bc);
// Fog starts past the solid load ring (~LOAD_RADIUS * 16) so turf stays under trees
scene.fog = new THREE.Fog(0x6e9a8a, 52, 110);

const camera = new THREE.PerspectiveCamera(70, window.innerWidth / window.innerHeight, 0.08, 130);
camera.rotation.order = "YXZ";
scene.add(camera); // required so FPS viewmodel children render
const hemi = new THREE.HemisphereLight(0xc5d8e4, 0x4a3a28, 1.05);
scene.add(hemi);
const sun = new THREE.DirectionalLight(0xffe6c4, 1.2);
sun.position.set(40, 70, 20);
scene.add(sun);
const fill = new THREE.AmbientLight(0x6a7580, 0.38);
scene.add(fill);
const moon = new THREE.DirectionalLight(0x6e87b5, 0.0);
moon.position.set(-30, 40, -20);
scene.add(moon);
const flash = new THREE.AmbientLight(0xffffff, 0);
scene.add(flash);

const world = new World(scene);
const player = new Player(camera, world);
const monsters = new MonsterSystem(scene, world);
const zombies = monsters; // alias for fire/melee call sites
const projects = new ConstructionProjects();
const ui = new UI(player, projects);
const viewmodel = new ViewModel(camera);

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
window.addEventListener("orientationchange", () => setTimeout(resize, 80));

async function preferLandscape() {
  try {
    const o = screen.orientation;
    if (o?.lock) await o.lock("landscape");
  } catch {
    // Browsers often block lock outside fullscreen; iOS uses Info.plist instead.
  }
}

function isNight() {
  return dayTime > 0.62 || dayTime < 0.18;
}

let lightningT = 0;

function applySky() {
  const night = isNight();
  const dayCol = new THREE.Color(0x6a92a8);
  const duskCol = new THREE.Color(0xc47a4a);
  const nightCol = new THREE.Color(0x0a1018);
  let col = dayCol;
  if (dayTime > 0.55 && dayTime < 0.7) col = dayCol.clone().lerp(duskCol, (dayTime - 0.55) / 0.15);
  else if (night) col = nightCol;
  scene.background.copy(col);
  scene.fog.color.copy(col);
  scene.fog.near = night ? 28 : 55;
  scene.fog.far = night ? 110 : 160;
  sun.intensity = night ? 0.04 : 1.15;
  moon.intensity = night ? 0.45 : 0.0;
  hemi.intensity = night ? 0.18 : 0.95;
  fill.intensity = night ? 0.08 : 0.22;
}

function selectedModeId() {
  const el = document.querySelector('input[name="game-mode"]:checked');
  return el?.value || "survival";
}

function startNew() {
  clearSave();
  const modeId = selectedModeId();
  const mode = getMode(modeId);
  const playBtn = document.getElementById("btn-play");
  playBtn.disabled = true;
  playBtn.textContent = "Carving world…";
  // Yield so the button label paints before heavy generation
  requestAnimationFrame(() => {
    setTimeout(() => {
      world.generate(Math.floor(Math.random() * 100000));
      player.spawnAt(world.spawn);
      // Prefer spawn facing (inside keep); else look toward origin
      player.yaw =
        world.spawn.yaw ?? Math.atan2(-world.spawn.x, -world.spawn.z);
      player.pitch = world.spawn.pitch ?? -0.08;
      player.syncCamera();
      player.applyGameMode(modeId);
      player.inventory = emptyInventory();
      Object.assign(player.inventory, {
        dirt: 12,
        wood: 16,
        plank: 32,
        stone: 32,
        coal: 16,
        iron: 16,
        gold: 4,
        brick: 24,
        plaster: 12,
        stick: 24,
        glass: 16,
        // Start basic — progress through firearms & BloodStone by mining farther/deeper
        pick_wood: 1,
        axe: 1,
        compass: 1,
        pistol: 1,
        ammo: mode.forceDragon ? 120 : 60,
        lantern: 4,
        chair: 2,
        table: 1,
        brick: 32,
        loot: 2,
      });
      // Sample build blocks for fortifying
      const sampleKeys = Object.keys(ITEMS).filter((k) => ITEMS[k].catalog && ITEMS[k].place && ITEMS[k].category === "walls");
      for (let i = 0; i < Math.min(40, sampleKeys.length); i += 3) {
        const k = sampleKeys[i];
        player.inventory[k] = (player.inventory[k] || 0) + (mode.infiniteItems ? 64 : 12);
      }
      player.toolBar = ["pick_wood", "axe", "pistol", "compass", "workbench_oak", null, null, null, null, null];
      player.blockBar = [
        "timber_support_oak",
        "mine_ladder_oak",
        "tent_canvas",
        "firepit_granite",
        "generator_steel",
        "railing_oak",
        "brick",
        "lantern",
        "door",
        "loot",
      ].map((k) => (k && ITEMS[k] ? k : null));
      if (mode.infiniteItems) {
        player.toolBar = ["pick_bloodstone", "axe_bloodstone", "rifle", "laser_rifle", "compass", "grenade", null, null, null, null].map(
          (k) => (k && ITEMS[k] ? k : null)
        );
        for (const k of Object.keys(ITEMS)) {
          if (ITEMS[k].place || ITEMS[k].tool) player.inventory[k] = ITEMS[k].stack || 64;
        }
        player.clips = { pistol: 99, shotgun: 99, rifle: 99, smg: 99, lmg: 99, bolt_rifle: 99, laser_rifle: 99 };
      } else {
        player.clips = { pistol: 12, shotgun: 0, rifle: 0, smg: 0, lmg: 0, bolt_rifle: 0, laser_rifle: 0 };
      }
      console.info(
        `[MYTHRA] mode=${mode.id} · catalog: ${CATALOG_STATS.blocks} blocks · ${CATALOG_STATS.shapes || "?"} shapes · ${CATALOG_STATS.materials} materials · biomes + projects`
      );
      projects.load([]);
      // Sample bunker + camp kit so the new systems are immediately placeable
      for (const k of [
        "timber_support_oak",
        "mine_ladder_oak",
        "air_duct_steel",
        "rail_track_iron",
        "firepit_granite",
        "tent_canvas",
        "workbench_oak",
        "generator_steel",
        "railing_oak",
        "fern",
      ]) {
        if (ITEMS[k]) player.inventory[k] = (player.inventory[k] || 0) + 8;
      }
      player.activeRow = "tools";
      player.selected = 0;
      player.energy = 100;
      player.nightsSurvived = 0;
      player.blocksMined = 0;
      player.level = 1;
      player.xp = 0;
      player._exploreBands = new Set();
      player._pendingLevelUps = 0;
      player._applyLevelStats?.();
      zombies.clear();
      dayTime = 0.28;
      playBtn.disabled = false;
      playBtn.textContent = "Drop in";
      enterPlay();
      ui.toast(`${mode.label}: ${mode.blurb}`);
    }, 30);
  });
}

function continueSave() {
  const data = loadSave();
  if (!data) return startNew();
  world.load(data.world || { seed: 1 });
  player.load(data.player);
  if (data.gameMode && !data.player?.gameMode) player.applyGameMode(data.gameMode);
  projects.load(data.projects || []);
  world.ensureRadius(player.pos.x, player.pos.z, 2);
  world.rebuildDirty(99);
  dayTime = data.dayTime ?? 0.22;
  zombies.clear();
  enterPlay();
  const mode = getMode(player.gameMode);
  ui.toast(`Welcome back to MYTHRA · ${mode.label}`);
}

function enterPlay() {
  playing = true;
  document.body.classList.add("playing");
  document.getElementById("title-screen").hidden = true;
  document.getElementById("death-screen").hidden = true;
  preferLandscape();
  resize();
  applySky();
}

function persist() {
  writeSave({
    world: world.serialize(),
    player: player.serialize(),
    dayTime,
    gameMode: player.gameMode,
    projects: projects.serialize(),
  });
}

// Title buttons + mode picker
const continueBtn = document.getElementById("btn-continue");
if (hasSave()) continueBtn.hidden = false;
document.getElementById("btn-play").addEventListener("click", startNew);
continueBtn.addEventListener("click", continueSave);
const modeBlurb = document.getElementById("mode-blurb");
document.querySelectorAll('input[name="game-mode"]').forEach((input) => {
  input.addEventListener("change", () => {
    if (modeBlurb) modeBlurb.textContent = getMode(input.value).blurb;
  });
});
if (modeBlurb) modeBlurb.textContent = getMode(selectedModeId()).blurb;
document.getElementById("btn-respawn").addEventListener("click", () => {
  player.spawnAt(world.spawn);
  if (world.spawn.yaw != null) player.yaw = world.spawn.yaw;
  if (world.spawn.pitch != null) player.pitch = world.spawn.pitch;
  player.syncCamera();
  player.health = player.maxHealth;
  player.dead = false;
  document.getElementById("death-screen").hidden = true;
  ui.toast("Back to the keep.");
});

// Desktop look / move
const keys = new Set();
window.addEventListener("keydown", (e) => {
  keys.add(e.code);
  if (!playing) return;
  if (e.code === "Escape" && ui.panelOpen) {
    e.preventDefault();
    ui.hidePanel();
    return;
  }
  if (e.code === "KeyE" || e.code === "Tab") {
    e.preventDefault();
    ui.panelOpen && ui.mode === "craft" ? ui.hidePanel() : ui.showPanel("craft");
    return;
  }
  if (e.code === "KeyC") {
    e.preventDefault();
    ui.panelOpen && ui.mode === "inv" ? ui.hidePanel() : ui.showPanel("inv");
    return;
  }
  if (e.code === "KeyF") {
    e.preventDefault();
    if (!ui.panelOpen) ui.handleInteract();
    return;
  }
  if (ui.panelOpen) return;
  if (e.code === "Digit1") player.selected = 0;
  if (e.code === "Digit2") player.selected = 1;
  if (e.code === "Digit3") player.selected = 2;
  if (e.code === "Digit4") player.selected = 3;
  if (e.code === "Digit5") player.selected = 4;
  if (e.code === "Digit6") player.selected = 5;
  if (e.code === "Digit7") player.selected = 6;
  if (e.code === "Digit8") player.selected = 7;
  if (e.code === "Digit9") player.selected = 8;
  if (e.code === "Digit0") player.selected = 9;
  if (e.code === "Space") player.wantJump = true;
  if (e.code === "KeyQ") {
    player.activeRow = player.activeRow === "tools" ? "blocks" : "tools";
  }
  if (e.code === "ShiftLeft" || e.code === "ShiftRight") player._sprint = true;
});
window.addEventListener("keyup", (e) => {
  keys.delete(e.code);
  if (e.code === "ShiftLeft" || e.code === "ShiftRight") player._sprint = false;
});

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
  if (e.button === 0) {
    player.wantMine = true;
    player.wantFire = true;
  }
  if (e.button === 2) player.wantPlace = true;
});
window.addEventListener("mouseup", (e) => {
  if (e.button === 0) {
    player.wantMine = false;
    player.wantFire = false;
  }
});
window.addEventListener("contextmenu", (e) => e.preventDefault());
window.addEventListener("wheel", (e) => {
  if (!playing) return;
  player.selected = (player.selected + (e.deltaY > 0 ? 1 : -1) + 10) % 10;
});

// Touch controls
const joyEl = document.getElementById("joystick");
const knobEl = document.getElementById("joystick-knob");
const btnMine = document.getElementById("btn-mine");
const btnPlace = document.getElementById("btn-place");
const btnJump = document.getElementById("btn-jump");
const btnUse = document.getElementById("btn-use");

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
  player.wantFire = true;
});
btnMine.addEventListener("pointerup", () => {
  player.wantMine = false;
  player.wantFire = false;
});
btnMine.addEventListener("pointercancel", () => {
  player.wantMine = false;
  player.wantFire = false;
});
btnPlace.addEventListener("pointerdown", (e) => {
  e.preventDefault();
  player.wantPlace = true;
});
btnJump.addEventListener("pointerdown", (e) => {
  e.preventDefault();
  player.wantJump = true;
});
btnUse?.addEventListener("pointerdown", (e) => {
  e.preventDefault();
  if (playing && !ui.panelOpen && !player.dead) ui.handleInteract();
});

// Look: right-side drag on canvas / touch layer
function onLookStart(e) {
  if (!playing || ui.panelOpen) return;
  if (e.target.closest?.("#joystick, #action-pad, #hotbar, #menu-rail, .sheet")) return;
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
    if (night && !wasNight) ui.toast("Night falls. Zombies, skeletons, worse…");
    if (!night && wasNight) {
      player.nightsSurvived += 1;
      player.gainXp?.(XP.nightSurvived);
      ui.toast(`Dawn. Nights endured: ${player.nightsSurvived}`);
      player.health = Math.min(player.maxHealth, player.health + 20);
    }
    wasNight = night;
    applySky();
    player.noteExploreDistance?.();

    // Storm flashes at night
    if (night) {
      lightningT -= dt;
      if (lightningT <= 0) {
        flash.intensity = 1.8;
        lightningT = 4 + Math.random() * 8;
      }
      flash.intensity = Math.max(0, flash.intensity - dt * 6);
    } else {
      flash.intensity = 0;
    }

    if ((player.wantFire || player.wantMine) && (player.holdingGun() || player.holdingExplosive())) {
      if (player.tryFire(monsters)) viewmodel.pulseFire();
    }

    // Stream before physics so the stand ring exists for collision
    world.updateChunks(player.pos.x, player.pos.z);
    player.update(dt);
    player.updateGrenades(dt, monsters);
    viewmodel.setMode(player.viewMode());
    viewmodel.update(dt, Math.hypot(player.move.x, player.move.z) > 0.1, player.yaw);
    monsters.update(dt, player, night);

    // Look-at target label (CMZ style)
    const origin = camera.position;
    const dir = new THREE.Vector3(0, 0, -1).applyQuaternion(camera.quaternion);
    const aim = world.raycast(origin, dir, 7);
    ui.setLookAt(aim ? blockLookName(world.get(aim.x, aim.y, aim.z)) : "");
    ui.update(dt);

    saveAcc += dt;
    if (saveAcc > 8) {
      saveAcc = 0;
      persist();
    }

    if (player.dead) {
      document.getElementById("death-screen").hidden = false;
      document.getElementById("death-msg").textContent =
        `Lv ${player.level} · Distance ${player.distanceFromOrigin()} · nights ${player.nightsSurvived}`;
      persist();
    }
  } else if (playing) {
    ui.update(dt);
  }

  renderer.render(scene, camera);
  requestAnimationFrame(frame);
}

// Lightweight probe for streaming tests / Safari remote debug
window.__mythra = {
  world,
  player,
  projects,
  chunkCount: () => world.chunks.size,
  genQueued: () => world._genQueue.length,
  meshQueued: () => world._meshQueue.length,
  gainXp: (n) => player.gainXp(n),
};
window.__depthkeep = window.__mythra;

resize();
requestAnimationFrame(frame);
