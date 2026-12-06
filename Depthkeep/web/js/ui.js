import { BLOCKS, ITEMS, RECIPES } from "./blocks.js";
import { filterItemEntries, formatInspect, sortItemEntries } from "./item-catalog.js";
import { PROJECTS } from "./construction-projects.js";
import { XP } from "./leveling.js";
import { blockTopIconDataUrl } from "./textures.js";

/** Exact CMZ craft categories (4 tall buttons with silhouette icons) */
const CRAFT_TABS = [
  {
    id: "materials",
    label: "Materials",
    icon: `<svg viewBox="0 0 32 32" class="cat-svg"><rect x="4" y="14" width="10" height="10" fill="#c8e4ff"/><rect x="12" y="8" width="10" height="10" fill="#9ed4ff"/><rect x="18" y="16" width="10" height="10" fill="#7eb8e8"/></svg>`,
  },
  {
    id: "tools",
    label: "Tools",
    icon: `<svg viewBox="0 0 32 32" class="cat-svg"><path fill="#c8e4ff" d="M14 8h4v20h-4z" transform="rotate(-28 16 18)"/><path fill="#e8f4ff" d="M5 9l22 7-3 5-9-3-6 3z"/></svg>`,
  },
  {
    id: "weapons",
    label: "Weapons",
    icon: `<svg viewBox="0 0 32 32" class="cat-svg"><rect x="3" y="13" width="20" height="7" rx="1" fill="#c8e4ff"/><rect x="8" y="19" width="7" height="9" fill="#9ed4ff"/><rect x="22" y="14" width="7" height="4" fill="#e8f4ff"/></svg>`,
  },
  {
    id: "structures",
    label: "Structures",
    icon: `<svg viewBox="0 0 32 32" class="cat-svg"><path fill="#c8e4ff" d="M6 22h6V12l4-4 4 4v10h6v2H6z"/><rect x="14" y="16" width="4" height="8" fill="#0a1828"/></svg>`,
  },
];

const WEAPON_SUBS = [
  { id: "ammo", label: "Ammo", match: (r) => r.id === "ammo" },
  { id: "knives", label: "Knives", match: (r) => r.id.startsWith("sword_") && !r.id.includes("bloodstone") },
  { id: "pistols", label: "Pistols", match: (r) => r.id === "pistol" },
  { id: "shotguns", label: "Shotguns", match: (r) => r.id === "shotgun" },
  { id: "rifles", label: "Rifles", match: (r) => r.id === "bolt_rifle" },
  { id: "assault", label: "Assault Rifles", match: (r) => r.id === "rifle" || r.id === "laser_rifle" },
  { id: "smg", label: "SMG's", match: (r) => r.id === "smg" },
  { id: "lmg", label: "LMG's", match: (r) => r.id === "lmg" },
  { id: "rpg", label: "Explosives", match: (r) => r.id === "grenade" || r.id === "c4" },
  { id: "laser", label: "Laser Swords", match: (r) => r.id === "sword_bloodstone" },
];

const TOOL_SUBS = [
  { id: "picks", label: "Picks", match: (r) => r.id.startsWith("pick_") },
  { id: "axes", label: "Axes", match: (r) => r.id.startsWith("axe") },
  { id: "blood", label: "BloodStone", match: (r) => r.id.includes("bloodstone") },
  { id: "nav", label: "Navigation", match: (r) => r.id === "compass" },
  { id: "light", label: "Light", match: (r) => r.id === "torch" || r.out?.item === "lantern" },
  { id: "furnace", label: "Furnace", match: (r) => r.station === "furnace" || r.id.startsWith("smelt_") },
  { id: "basics", label: "Basics", match: (r) => ["plank", "stick", "brick"].includes(r.id) },
];

const MATERIAL_SUBS = [
  { id: "basics", label: "Basics", match: (r) => ["plank", "stick", "brick", "plaster", "glass", "stone_tile", "marble"].includes(r.id) },
  { id: "brick", label: "Brick Dyes", match: (r) => r.id.startsWith("brick_") },
  { id: "plaster", label: "Plaster Dyes", match: (r) => r.id.startsWith("plaster_") },
  { id: "glass", label: "Glass / Crystal", match: (r) => r.id.startsWith("glass_") || r.id.startsWith("crystal_") || r.id.startsWith("glowcube_") },
  { id: "metal", label: "Metal / Alloy", match: (r) => r.id.startsWith("metal_") || r.id.startsWith("alloy_") || r.id.startsWith("castle_") },
  { id: "hell", label: "Hell / Blood", match: (r) => r.id.startsWith("hell_") || r.id.startsWith("hellflesh_") || r.id.includes("blood") },
  {
    id: "formations",
    label: "Natural Formations",
    match: (r) =>
      /^(limestone_formation|stalactite_rock|stalagmite_rock|cave_crystal|root_soil|frozen_dirt|permafrost|wet_stone|moss_log|volcanic_glass|lava_crust|coral_block|salt_formation|fossil_block|ruin_stone|cave_mushroom)/.test(
        r.id
      ),
  },
  { id: "wallpaper", label: "Wallpaper", match: (r) => r.id.startsWith("wallpaper_") },
  { id: "panel", label: "Panels", match: (r) => r.id.startsWith("plank_") || r.id.startsWith("half_timber_") },
];

const STRUCTURE_SUBS = [
  { id: "blueprints", label: "Blueprints", match: (r) => !!(r.blueprint || r.id.startsWith("bp_")) },
  { id: "core", label: "Core Set", match: (r) => r.category === "furniture" && !r.id.includes("_") && !r.blueprint },
  {
    id: "underground",
    label: "Underground",
    match: (r) =>
      /^(timber_support|timber_brace|stone_arch|reinforced_arch|tunnel_|shaft_ladder|mine_ladder|trapdoor|steel_hatch|drain_grate|ventilation|air_duct|water_pipe|cable_conduit|reinforced_door|bulkhead|mine_cart|rail_track|support_frame)/.test(
        r.id
      ),
  },
  {
    id: "survival",
    label: "Survival / Camp",
    match: (r) =>
      /^(fireplace|wood_stove|cooking_pot|grill|bedroll|sleeping_bag|cot|hammock|rucksack|supply_crate|food_barrel|oil_lamp|torch_holder|candle|wall_lantern|workbench|chopping_block|tool_rack|tent|canvas_shelter|firepit|drying_rack|rain_barrel|water_collector|wash_basin)/.test(
        r.id
      ),
  },
  {
    id: "industrial",
    label: "Industrial",
    match: (r) =>
      /^(generator|battery_bank|transformer|electric_motor|gear_assembly|piston|hydraulic|conveyor|industrial_fan|pressure_gauge|control_panel|switchboard|elevator|mining_drill|pump|water_wheel|steam_boiler|fuel_tank)/.test(
        r.id
      ),
  },
  {
    id: "architecture",
    label: "Architecture",
    match: (r) =>
      /^(inner_corner|outer_corner|rounded_corner|sloped_wall|roof_|dome|archway|balcony|window_shutter|railing|chimney|gutter|facade_panel|beam_|panel_|hatch_)/.test(
        r.id
      ),
  },
  {
    id: "vegetation",
    label: "Vegetation",
    match: (r) =>
      /^(tree_|bush_|fern|reed|tall_grass|vine|hanging_|fallen_tree|tree_stump|mushroom|flower_|dead_branch|cattail|lily_pad|driftwood|pine_needles)/.test(
        r.id
      ),
  },
  { id: "chairs", label: "Seating", match: (r) => /^(chair|stool|sofa|bench|throne)_/.test(r.id) || ["chair", "stool", "sofa", "throne"].includes(r.id) },
  { id: "tables", label: "Tables", match: (r) => /^(table|desk|altar)_/.test(r.id) || ["table", "desk"].includes(r.id) },
  { id: "storage", label: "Storage", match: (r) => /^(chest|cabinet|barrel|crate|bookshelf|shelf)_/.test(r.id) || ["chest", "cabinet", "barrel", "crate", "bookshelf"].includes(r.id) },
  { id: "build", label: "Stairs / Fence", match: (r) => /^(stairs|slab|fence|pillar)_/.test(r.id) },
  { id: "doors", label: "Doors / Windows", match: (r) => /^(door|window|curtain|banner)_/.test(r.id) || ["door", "window_frame", "curtain", "banner"].includes(r.id) },
  { id: "carpets", label: "Carpets", match: (r) => r.id.startsWith("carpet_") },
  {
    id: "decor",
    label: "Decor / Relics",
    match: (r) =>
      /^(lantern|lamp_post|plant|statue|spikes|anvil|stove|book_stack|scroll|wall_map|globe|hammer_prop|toolbox|broken_chair|rubble|debris|artifact|relic|pedestal|stalactite|stalagmite|crystal_cluster|ruin_pillar)/.test(
        r.id
      ),
  },
  {
    id: "electrical",
    label: "Lighting / Power",
    match: (r) => /^(flood_light|neon_tube|junction_box|power_cable|wall_outlet|signal_lamp)/.test(r.id),
  },
];

function tabRecipes(tabId) {
  if (tabId === "materials") {
    return RECIPES.filter(
      (r) =>
        r.category === "walls" ||
        r.category === "terrain" ||
        ["plank", "stick", "brick"].includes(r.id)
    );
  }
  if (tabId === "tools") {
    return RECIPES.filter(
      (r) =>
        r.id.startsWith("pick_") ||
        r.id.startsWith("axe") ||
        r.id === "compass" ||
        r.id === "torch" ||
        r.out?.item === "lantern" ||
        r.station === "furnace" ||
        r.id.startsWith("smelt_") ||
        ["plank", "stick"].includes(r.id)
    );
  }
  if (tabId === "weapons") {
    return RECIPES.filter(
      (r) =>
        r.id.startsWith("sword_") ||
        ["pistol", "shotgun", "rifle", "smg", "lmg", "bolt_rifle", "laser_rifle", "grenade", "c4", "ammo"].includes(
          r.id
        )
    );
  }
  // Structures — furniture + carpets + build pieces (catalog included)
  return RECIPES.filter((r) => r.category === "furniture");
}

function subsFor(tabId) {
  if (tabId === "weapons") return WEAPON_SUBS;
  if (tabId === "tools") return TOOL_SUBS;
  if (tabId === "materials") return MATERIAL_SUBS;
  return STRUCTURE_SUBS;
}

function toolSvg(kind) {
  if (kind === "axe") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><path fill="#7a4a28" d="M14 4h4v22h-4z"/><path fill="#4a6a9a" d="M8 6l14 4-2 6-8-2-6 4z"/><path fill="#6a8ab8" d="M18 8l6 2-1 4-5-1z"/></svg>`;
  }
  if (kind === "pick") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><path fill="#8a5a32" d="M14 8h4v20h-4z" transform="rotate(-25 16 18)"/><path fill="#9a9aa0" d="M6 10l20 6-3 5-8-2-6 3z"/></svg>`;
  }
  if (kind === "compass") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><circle cx="16" cy="16" r="12" fill="#c8ccd2" stroke="#d4a017" stroke-width="2"/><circle cx="16" cy="16" r="9" fill="#101418"/><path fill="#f2f2f2" d="M15 7h2v12h-2z"/><path fill="#c03030" d="M15 7h2v5h-2z"/><circle cx="16" cy="16" r="2" fill="#d4a017"/></svg>`;
  }
  if (kind === "pistol") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><rect x="4" y="12" width="20" height="8" rx="1" fill="#2a2a2a"/><rect x="8" y="18" width="7" height="10" fill="#1a1a1a"/><rect x="22" y="13" width="6" height="4" fill="#444"/></svg>`;
  }
  if (kind === "rifle") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><rect x="2" y="14" width="24" height="6" fill="#2a2a2a"/><rect x="0" y="12" width="8" height="5" fill="#6b4424"/><rect x="24" y="15" width="8" height="3" fill="#1a1a1a"/><rect x="10" y="11" width="10" height="2" fill="#c45c2a"/></svg>`;
  }
  if (kind === "knife") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><path fill="#c0c4c8" d="M10 26L22 6l4 2-12 20z"/><rect x="8" y="24" width="8" height="4" fill="#2a2a2a"/></svg>`;
  }
  if (kind === "grenade") {
    return `<svg class="tool-ico" viewBox="0 0 32 32" aria-hidden="true"><ellipse cx="16" cy="19" rx="8" ry="9" fill="#3a5a38"/><rect x="13" y="8" width="6" height="5" rx="1" fill="#2a2a2a"/><path fill="#c8a020" d="M16 5c2 0 4 2 4 3h-2c0-.5-1-1.5-2-1.5S14 7.5 14 8h-2c0-1 2-3 4-3z"/></svg>`;
  }
  return "";
}

function itemIconHtml(key) {
  const item = key ? ITEMS[key] : null;
  if (!item) return "";
  if (item.icon) return toolSvg(item.icon);
  const grit = item.place ? blockTopIconDataUrl(item.place) : null;
  if (grit) return `<img class="grit-icon" alt="" src="${grit}" width="28" height="28" />`;
  return `<span class="glyph">${item.glyph || "?"}</span>`;
}

const CRATE_SLOTS = 30; // 5×6 fits above hotbar
const INV_SLOTS_CRAFT = 24; // 4×6 fits above hotbar
const INV_SLOTS_CRATE = 30; // 5×6

export class UI {
  constructor(player, projects = null) {
    this.player = player;
    this.projects = projects;
    this.toolsEl = document.getElementById("hotbar-tools");
    this.blocksEl = document.getElementById("hotbar-blocks");
    this.hpPct = document.getElementById("hp-pct");
    this.energyPct = document.getElementById("energy-pct");
    this.distanceLabel = document.getElementById("distance-label");
    this.levelLabel = document.getElementById("level-label");
    this.xpFill = document.getElementById("xp-fill");
    this.fpsLabel = document.getElementById("fps-label");
    this.weaponReadout = document.getElementById("weapon-readout");
    this.toastEl = document.getElementById("toast");
    this.panel = document.getElementById("panel");
    this.craftBody = document.getElementById("tab-craft");
    this.invBody = document.getElementById("tab-inv");
    this.mineBtn = document.getElementById("btn-mine");
    this.toastTimer = 0;
    this._hotbarSig = "";
    this._fpsAcc = 0;
    this._fpsFrames = 0;
    this.mode = "craft";
    this.craftTab = "weapons";
    this.craftSub = "assault";
    this.selectedRecipeId = "rifle";
    this.invCursor = null;
    this.invQuery = "";
    this.invSort = "name";
    this.inspectKey = null;
    if (!player.crate) player.crate = Array(CRATE_SLOTS).fill(null);
    this._seedCrateIfEmpty();
    this.bindPanel();
    this.renderHotbar(true);
  }

  _seedCrateIfEmpty() {
    const p = this.player;
    if (!p.crate) p.crate = Array(CRATE_SLOTS).fill(null);
    if (p.crate.some((c) => c)) return;
    const seed = [
      { key: "rifle", count: 1 },
      { key: "pistol", count: 1 },
      { key: "pick_wood", count: 1 },
      { key: "axe", count: 1 },
      { key: "compass", count: 1 },
      { key: "ammo", count: 2500 },
      { key: "iron", count: 42 },
      { key: "gold", count: 24 },
      { key: "wood", count: 64 },
      { key: "stone", count: 80 },
      { key: "brick", count: 48 },
      { key: "loot", count: 3 },
      { key: "coal", count: 16 },
      { key: "dirt", count: 32 },
      { key: "plank", count: 40 },
      { key: "stick", count: 32 },
      { key: "glass", count: 16 },
      { key: "workbench_oak", count: 1 },
      { key: "lantern", count: 2 },
      { key: "oil_lamp_bronze", count: 1 },
    ];
    seed.forEach((s, i) => {
      p.crate[i] = { key: s.key, count: s.count };
    });
  }

  bindPanel() {
    document.getElementById("close-panel").addEventListener("click", () => this.hidePanel());
    document.getElementById("btn-craft").addEventListener("click", () => {
      if (this.panelOpen && this.mode === "craft") this.hidePanel();
      else this.showPanel("craft");
    });
    document.getElementById("btn-crate").addEventListener("click", () => {
      if (this.panelOpen && this.mode === "inv") this.hidePanel();
      else this.showPanel("inv");
    });
    this.panel.addEventListener("click", (e) => {
      if (e.target === this.panel) this.hidePanel();
    });
  }

  showPanel(mode = "craft") {
    this.panel.hidden = false;
    this.mode = mode === "inv" ? "inv" : "craft";
    document.body.classList.add("menu-open");
    document.getElementById("tab-craft").hidden = this.mode !== "craft";
    document.getElementById("tab-inv").hidden = this.mode !== "inv";
    if (this.mode === "craft") this.renderCraft();
    else this.renderInv();
  }

  hidePanel() {
    this.panel.hidden = true;
    document.body.classList.remove("menu-open");
    this.invCursor = null;
    this.inspectKey = null;
  }

  get panelOpen() {
    return !this.panel.hidden;
  }

  toast(msg) {
    this.toastEl.hidden = false;
    this.toastEl.textContent = msg;
    this.toastTimer = 2.2;
  }

  setLookAt(_name) {
    /* CMZ HUD has no look-at label */
  }

  update(dt) {
    if (this.toastTimer > 0) {
      this.toastTimer -= dt;
      if (this.toastTimer <= 0) this.toastEl.hidden = true;
    }
    const p = this.player;
    const hp = Math.max(0, Math.min(1, p.health / p.maxHealth));
    const en = Math.max(0, Math.min(1, p.energy / p.maxEnergy));
    this._paintSegments("hp-segs", hp, "hp");
    this._paintSegments("energy-segs", en, "energy");
    this.hpPct.textContent = `${Math.max(0, Math.round(hp * 100))}%`;
    this.energyPct.textContent = `${Math.max(0, Math.round(en * 100))}%`;

    const band = p.distanceBand();
    const biome = this.player.world?.pickBiome?.(Math.floor(this.player.pos.x), Math.floor(this.player.pos.z));
    const modeTag = this.player.gameMode && this.player.gameMode !== "survival" ? ` · ${this.player.gameMode.replace("_", " ")}` : "";
    const biomeTag = biome && biome !== "plains" ? ` · ${biome}` : "";
    this.distanceLabel.textContent = `${band.lo}-${band.hi} Max${biomeTag}${modeTag}`;

    const progress = p.xpProgress?.() || { level: 1, xp: 0, need: 40, pct: 0 };
    if (this.levelLabel) this.levelLabel.textContent = `Lv ${progress.level}`;
    if (this.xpFill) this.xpFill.style.width = `${Math.round(Math.max(0, Math.min(1, progress.pct)) * 100)}%`;

    const ups = p.consumeLevelUps?.() || 0;
    if (ups) this.toast(ups > 1 ? `Level up ×${ups} → ${p.level}` : `Level up → ${p.level}`);

    this._fpsAcc += dt;
    this._fpsFrames += 1;
    if (this._fpsAcc >= 0.5) {
      const fps = Math.round(this._fpsFrames / this._fpsAcc);
      if (this.fpsLabel) this.fpsLabel.textContent = String(fps);
      this._fpsAcc = 0;
      this._fpsFrames = 0;
    }

    const item = ITEMS[p.selectedItem];
    if (item?.tool === "gun") {
      const clip = p.clips[p.selectedItem] || 0;
      const reserve = p.count("ammo");
      this.weaponReadout.textContent = `${item.name} ${clip}/${reserve}`;
      this.mineBtn?.classList.add("fire-mode");
      if (this.mineBtn) this.mineBtn.textContent = "🔫";
    } else if (item?.tool === "explosive") {
      this.weaponReadout.textContent = `${item.name} ×${p.count(p.selectedItem)}`;
      this.mineBtn?.classList.add("fire-mode");
      if (this.mineBtn) this.mineBtn.textContent = "💣";
    } else {
      this.weaponReadout.textContent = item?.name || "Bare Hands";
      this.mineBtn?.classList.remove("fire-mode");
      if (this.mineBtn) this.mineBtn.textContent = "⛏";
    }

    this.renderHotbar();
  }

  _paintSegments(id, ratio, kind) {
    const el = document.getElementById(id);
    if (!el) return;
    const n = 10;
    const lit = Math.round(ratio * n);
    if (el.childElementCount !== n) {
      el.innerHTML = "";
      for (let i = 0; i < n; i++) {
        const s = document.createElement("span");
        s.className = `seg ${kind}`;
        el.appendChild(s);
      }
    }
    [...el.children].forEach((s, i) => s.classList.toggle("on", i < lit));
  }

  hotbarSignature() {
    const p = this.player;
    return (
      p.toolBar.join(",") +
      "|" +
      p.blockBar.join(",") +
      `#${p.activeRow}:${p.selected}` +
      `#${p.count("ammo")}`
    );
  }

  renderRow(el, rowKeys, rowName) {
    el.innerHTML = "";
    rowKeys.forEach((key, i) => {
      const slot = document.createElement("button");
      slot.type = "button";
      const active = this.player.activeRow === rowName && this.player.selected === i;
      slot.className = "slot cmz-slot" + (active ? " selected" : "");
      const item = key ? ITEMS[key] : null;
      const count = key ? this.player.count(key) : 0;
      const showDura =
        item?.tool === "pick" || item?.tool === "axe" || item?.tool === "sword" || item?.tool === "gun";
      slot.innerHTML = `${itemIconHtml(key)}${
        count > 1 ? `<span class="count">${count}</span>` : ""
      }${showDura ? `<span class="dura"></span>` : ""}`;
      slot.addEventListener("click", (e) => {
        e.stopPropagation();
        this.player.activeRow = rowName;
        this.player.selected = i;
        this.renderHotbar(true);
      });
      el.appendChild(slot);
    });
  }

  renderHotbar(force = false) {
    const sig = this.hotbarSignature();
    if (!force && sig === this._hotbarSig) return;
    this._hotbarSig = sig;
    this.renderRow(this.toolsEl, this.player.toolBar, "tools");
    this.renderRow(this.blocksEl, this.player.blockBar, "blocks");
  }

  /** Exact CRAFTING dual-pane from CMZ craft screenshot */
  renderCraft() {
    const p = this.player;
    const root = this.craftBody;
    root.innerHTML = "";
    root.className = "tab-body cmz-craft";

    const layout = document.createElement("div");
    layout.className = "cmz-craft-layout exact";

    const left = document.createElement("div");
    left.className = "cmz-pane craft-pane";
    left.innerHTML = `<div class="cmz-pane-title orange">CRAFTING</div>`;

    const upper = document.createElement("div");
    upper.className = "cmz-craft-upper";

    const cats = document.createElement("div");
    cats.className = "cmz-cats";
    for (const t of CRAFT_TABS) {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "cmz-cat" + (this.craftTab === t.id ? " active" : "");
      b.innerHTML = `<span class="cmz-cat-ico">${t.icon}</span><span class="cmz-cat-label">${t.label}</span>`;
      b.addEventListener("click", () => {
        this.craftTab = t.id;
        const subs = subsFor(t.id);
        this.craftSub = subs[0]?.id || null;
        const list = this._filteredRecipes();
        this.selectedRecipeId = list[0]?.id || null;
        this.renderCraft();
      });
      cats.appendChild(b);
    }

    const mid = document.createElement("div");
    mid.className = "cmz-craft-mid";

    const subList = document.createElement("div");
    subList.className = "cmz-sublist";
    for (const s of subsFor(this.craftTab)) {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "cmz-sub" + (this.craftSub === s.id ? " active" : "");
      b.textContent = s.label;
      b.addEventListener("click", () => {
        this.craftSub = s.id;
        const list = this._filteredRecipes();
        this.selectedRecipeId = list[0]?.id || null;
        this.renderCraft();
      });
      subList.appendChild(b);
    }
    mid.appendChild(subList);

    const recipes = this._filteredRecipes();
    if (!this.selectedRecipeId || !recipes.find((r) => r.id === this.selectedRecipeId)) {
      this.selectedRecipeId = recipes[0]?.id || null;
    }
    const recipe = recipes.find((r) => r.id === this.selectedRecipeId) || recipes[0];

    const recipeCol = document.createElement("div");
    recipeCol.className = "cmz-recipe-col";
    // CMZ shows a tall vertical strip of ~8 silhouette slots
    const pad = Math.max(8, recipes.length);
    for (let i = 0; i < pad; i++) {
      const r = recipes[i];
      const c = document.createElement("button");
      c.type = "button";
      if (r) {
        c.className = "cmz-chip" + (r.id === recipe?.id ? " active" : "");
        c.innerHTML = itemIconHtml(r.out.item);
        c.title = r.name;
        c.addEventListener("click", () => {
          this.selectedRecipeId = r.id;
          this.renderCraft();
        });
      } else {
        c.className = "cmz-chip empty";
        c.disabled = true;
      }
      recipeCol.appendChild(c);
    }
    mid.appendChild(recipeCol);

    upper.appendChild(cats);
    upper.appendChild(mid);
    left.appendChild(upper);

    const detail = document.createElement("div");
    detail.className = "cmz-detail";
    if (recipe) {
      const out = ITEMS[recipe.out.item];
      const stationOk = !recipe.station || p.nearStation?.(recipe.station);
      const partsOk = recipe.need.every((n) => p.count(n.item) >= n.count);
      const ok = partsOk && stationOk;
      const needStr = recipe.need.map((n) => ITEMS[n.item]?.name || n.item).join(", ");
      const inspect = formatInspect(recipe.out.item);
      const stationLine = recipe.station
        ? stationOk
          ? `Station: ${recipe.station} (nearby)`
          : `Requires nearby ${recipe.station}`
        : null;
      const proj = recipe.project ? PROJECTS[recipe.project] : null;
      const projectLine = proj
        ? `Project: ${proj.name} · ${proj.stages.length} stages — ${proj.blurb}`
        : recipe.blueprint && recipe.grants?.length
          ? `Kit: ${recipe.grants.map((g) => `${ITEMS[g.item]?.name || g.item}×${g.count}`).join(", ")}`
          : null;
      const desc =
        projectLine ||
        inspect.lines.find((l) => l.startsWith("Used in:") || l.startsWith("World use:") || l.startsWith("Hardness:")) ||
        this._recipeDesc(recipe, out);
      detail.innerHTML = `
        <button type="button" class="cmz-detail-preview" title="${ok ? "Craft" : stationOk ? "Need parts" : "Need station"}">${itemIconHtml(recipe.out.item)}</button>
        <div class="cmz-detail-copy">
          <div class="cmz-detail-name">${recipe.name.replace(/ x\d+$/, "")}</div>
          <div class="cmz-detail-need">Components: ${needStr}</div>
          ${stationLine ? `<div class="cmz-detail-station${stationOk ? "" : " locked"}">${stationLine}</div>` : ""}
          <div class="cmz-detail-desc">${desc}</div>
          <button type="button" class="cmz-inspect-btn">Inspect material</button>
        </div>
      `;
      detail.querySelector(".cmz-detail-preview")?.addEventListener("click", () => {
        if (!partsOk) this.toast("Need parts");
        else if (!stationOk) this.toast(`Stand near a ${recipe.station}`);
        else this._doCraft(recipe);
      });
      detail.querySelector(".cmz-inspect-btn")?.addEventListener("click", () => {
        this.inspectKey = recipe.out.item;
        this._showInspect(recipe.out.item);
      });
    } else {
      detail.innerHTML = `<p class="cmz-empty">No recipes in this group.</p>`;
    }
    left.appendChild(detail);
    if (this.inspectKey) left.appendChild(this._buildInspectCard(this.inspectKey));
    const projectCard = this._buildProjectCard();
    if (projectCard) left.appendChild(projectCard);

    const foot = document.createElement("div");
    foot.className = "cmz-ingredients";
    const prev = document.createElement("button");
    prev.type = "button";
    prev.className = "cmz-ing-nav";
    prev.textContent = "‹";
    prev.addEventListener("click", () => this._cycleRecipe(-1));
    foot.appendChild(prev);
    if (recipe) {
      for (const n of recipe.need) {
        const chip = document.createElement("div");
        chip.className = "cmz-ing";
        chip.innerHTML = `${itemIconHtml(n.item)}<span>${p.count(n.item)}</span>`;
        foot.appendChild(chip);
      }
    }
    const next = document.createElement("button");
    next.type = "button";
    next.className = "cmz-ing-nav";
    next.textContent = "›";
    next.addEventListener("click", () => this._cycleRecipe(1));
    foot.appendChild(next);
    left.appendChild(foot);

    const right = document.createElement("div");
    right.className = "cmz-pane inv-pane";
    right.innerHTML = `<div class="cmz-pane-title orange">INVENTORY</div>`;
    right.appendChild(this._buildSearchSortBar());
    right.appendChild(this._buildInvGrid("inv", this._invSlots(INV_SLOTS_CRAFT), false, 4));

    layout.appendChild(left);
    layout.appendChild(right);
    root.appendChild(layout);
  }

  _recipeDesc(recipe, out) {
    const block = out?.place != null ? BLOCKS[out.place] : null;
    const family = block?.family || out?.family;
    if (out?.tool === "explosive") return "Thrown or placed charge. Clears mobs and soft rock.";
    if (out?.tool === "gun") {
      if (out.pellets) return "Close-range scatter. Uses Bullets.";
      if (out.fireRate < 0.12) return "High power full auto. Uses Bullets.";
      return "Aimed fire. Uses Bullets.";
    }
    if (out?.tool === "axe") return out.tier >= 4 ? "BloodStone edge — chops timber and soft rock fast." : "Chops timber fast.";
    if (out?.view === "compass") return "Shows heading. Needle points north.";
    if (out?.tool === "pick") return out.tier >= 4 ? "BloodStone tip — mines deep veins and hell rock." : "Mines stone, ore, and walls.";
    if (out?.tool === "sword") return "Melee blade for close threats.";
    if (out?.tool) return "Mining & melee gear.";
    if (block?.climb) return "Climbable shaft access. Hold forward/jump to ascend.";
    if (block?.interactive === "cook") return "Camp cooking station.";
    if (block?.interactive === "sleep") return "Rest site for long nights.";
    if (block?.interactive === "power") return "Industrial power equipment.";
    if (block?.interactive === "light") return "Provides light in dark tunnels.";
    if (block?.interactive === "storage") return "Stash supplies on the trail.";
    if (block?.interactive === "craft") return "Crafting station — stand nearby for advanced recipes.";
    if (family === "underground") return "Bunker / mine structure — supports, ducts, access.";
    if (family === "survival") return "Camp & survival prop.";
    if (family === "industrial") return "Machinery with interaction hooks.";
    if (family === "architecture") return "Architectural shape — corners, roofs, railings.";
    if (family === "vegetation") return "Natural vegetation prop.";
    if (family === "formation") return "Environmental terrain material.";
    if (family === "electrical") return "Lighting & electrical infrastructure.";
    if (recipe?.blueprint) return "Construction blueprint — crafts a full structure kit.";
    return "Build & fortify your keep.";
  }

  _buildSearchSortBar() {
    const bar = document.createElement("div");
    bar.className = "cmz-search-bar";
    const input = document.createElement("input");
    input.type = "search";
    input.className = "cmz-search";
    input.placeholder = "Search items…";
    input.value = this.invQuery;
    // Refresh grids only — full re-render would steal focus mid-type
    input.addEventListener("input", () => {
      this.invQuery = input.value;
      this._refreshItemGrids();
    });
    const sort = document.createElement("select");
    sort.className = "cmz-sort";
    for (const [value, label] of [
      ["name", "A–Z"],
      ["qty", "Qty"],
      ["category", "Category"],
      ["material", "Material"],
    ]) {
      const opt = document.createElement("option");
      opt.value = value;
      opt.textContent = label;
      if (this.invSort === value) opt.selected = true;
      sort.appendChild(opt);
    }
    sort.addEventListener("change", () => {
      this.invSort = sort.value;
      this._refreshItemGrids();
    });
    bar.appendChild(input);
    bar.appendChild(sort);
    return bar;
  }

  /** Update inventory/crate grids in place so the search field keeps focus. */
  _refreshItemGrids() {
    if (this.mode === "craft") {
      const pane = this.craftBody?.querySelector(".inv-pane");
      const grid = pane?.querySelector(".cmz-grid");
      if (grid) grid.replaceWith(this._buildInvGrid("inv", this._invSlots(INV_SLOTS_CRAFT), false, 4));
      return;
    }
    const panes = this.invBody?.querySelectorAll(".cmz-pane");
    if (!panes?.length) return;
    const crateGrid = panes[0]?.querySelector(".cmz-grid");
    const invGrid = panes[1]?.querySelector(".cmz-grid");
    if (crateGrid) crateGrid.replaceWith(this._buildInvGrid("crate", this._crateSlots(), true, 5));
    if (invGrid) invGrid.replaceWith(this._buildInvGrid("inv", this._invSlots(INV_SLOTS_CRATE), false, 5));
  }

  _buildInspectCard(key) {
    const info = formatInspect(key);
    const card = document.createElement("div");
    card.className = "cmz-inspect";
    card.innerHTML = `
      <div class="cmz-inspect-head">
        <span class="cmz-inspect-ico">${itemIconHtml(key)}</span>
        <strong>${info.title}</strong>
        <button type="button" class="cmz-inspect-close" aria-label="Close inspect">×</button>
      </div>
      <ul class="cmz-inspect-lines">${info.lines.map((l) => `<li>${l}</li>`).join("")}</ul>
    `;
    card.querySelector(".cmz-inspect-close")?.addEventListener("click", () => {
      this.inspectKey = null;
      if (this.mode === "craft") this.renderCraft();
      else this.renderInv();
    });
    return card;
  }

  _showInspect(key) {
    this.inspectKey = key;
    this.toast(formatInspect(key).title);
    if (this.mode === "craft") this.renderCraft();
    else this.renderInv();
  }

  /** Use aimed world prop — doors, lights, storage, stations. */
  handleInteract() {
    const result = this.player.tryInteract?.();
    if (!result) return;
    if (result.message) this.toast(result.message);
    if (result.openStorage) this.showPanel("inv");
    else if (result.openCraft || result.kind === "craft" || result.kind === "cook") this.showPanel("craft");
  }

  _cycleRecipe(dir) {
    const list = this._filteredRecipes();
    if (!list.length) return;
    let i = list.findIndex((r) => r.id === this.selectedRecipeId);
    if (i < 0) i = 0;
    i = (i + dir + list.length) % list.length;
    this.selectedRecipeId = list[i].id;
    this.renderCraft();
  }

  _filteredRecipes() {
    let list = tabRecipes(this.craftTab);
    const sub = subsFor(this.craftTab).find((s) => s.id === this.craftSub);
    if (sub) list = list.filter(sub.match);
    return list;
  }

  _doCraft(recipe) {
    const p = this.player;
    if (!recipe.need.every((n) => p.count(n.item) >= n.count)) return;
    if (recipe.station && !p.nearStation?.(recipe.station)) {
      this.toast(`Need a ${recipe.station} nearby`);
      return;
    }
    for (const n of recipe.need) p.takeItem(n.item, n.count);
    p.addItem(recipe.out.item, recipe.out.count);
    const craftXp = recipe.blueprint
      ? XP.craftBlueprint
      : recipe.station
        ? XP.craftStation
        : XP.craft;
    p.gainXp?.(craftXp);
    if (recipe.blueprint && this.projects) {
      const unlocked = this.projects.unlockFromBlueprint(recipe.out.item);
      const def = unlocked ? this.projects.defFor(unlocked) : null;
      this.toast(def ? `Project unlocked: ${def.name}` : `Unlocked ${recipe.name}`);
    } else if (recipe.blueprint && Array.isArray(recipe.grants)) {
      for (const g of recipe.grants) {
        if (ITEMS[g.item]) p.addItem(g.item, g.count);
      }
      this.toast(`Unlocked ${recipe.name}`);
    } else {
      this.toast(`Crafted ${recipe.name}`);
    }
    const out = ITEMS[recipe.out.item];
    if (out?.tool || out?.view === "compass" || out?.view === "axe" || out?.view === "pick") {
      const t = p.toolBar.findIndex((h) => !h);
      if (t >= 0) p.toolBar[t] = recipe.out.item;
      else p.toolBar[0] = recipe.out.item;
      p.activeRow = "tools";
    }
    this.renderCraft();
    this.renderHotbar(true);
  }

  _buildProjectCard() {
    if (!this.projects) return null;
    const open = this.projects.list().filter((p) => !p.built);
    if (!open.length) return null;
    const entry = open.find((p) => !p.complete) || open[0];
    const def = this.projects.defFor(entry);
    if (!def) return null;
    const stage = this.projects.currentStage(entry);
    const pct = Math.round(this.projects.overallProgress(entry) * 100);
    const card = document.createElement("div");
    card.className = "cmz-project";
    const needHtml = stage
      ? stage.need
          .map((n) => {
            const have = entry.contributed[n.item] || 0;
            const inv = this.player.count(n.item);
            return `<li class="${have >= n.count ? "done" : ""}">${ITEMS[n.item]?.name || n.item}: ${have}/${n.count} <span class="inv">(${inv})</span></li>`;
          })
          .join("")
      : "<li>Ready to raise on site</li>";
    card.innerHTML = `
      <div class="cmz-project-head">
        <strong>${def.name}</strong>
        <span class="cmz-project-pct">${pct}%</span>
      </div>
      <div class="cmz-project-stage">${entry.complete ? "Complete — build on site" : `Stage ${entry.stage + 1}/${def.stages.length}: ${stage?.name || ""}`}</div>
      <ul class="cmz-project-need">${needHtml}</ul>
      <div class="cmz-project-actions">
        ${entry.complete ? `<button type="button" class="cmz-project-build">Build on site</button>` : `<button type="button" class="cmz-project-supply">Supply stage</button>`}
      </div>
    `;
    card.querySelector(".cmz-project-supply")?.addEventListener("click", () => {
      const res = this.projects.contribute(entry.id, this.player);
      if (res.ok) {
        this.player.gainXp?.(res.advanced ? XP.projectStage : Math.ceil(XP.projectStage / 3));
        if (res.completed) this.player.gainXp?.(XP.projectComplete);
      }
      this.toast(res.message);
      this.renderCraft();
      this.renderHotbar(true);
    });
    card.querySelector(".cmz-project-build")?.addEventListener("click", () => {
      const res = this.projects.buildOnSite(entry.id, this.player.world, this.player);
      if (res.ok) this.player.gainXp?.(XP.projectComplete);
      this.toast(res.message);
      this.hidePanel();
      this.renderHotbar(true);
    });
    return card;
  }

  _invSlots(n = INV_SLOTS_CRAFT) {
    const p = this.player;
    let entries = Object.keys(p.inventory)
      .filter((k) => p.count(k) > 0)
      .map((key) => ({ key, count: p.count(key) }));
    entries = filterItemEntries(entries, this.invQuery);
    entries = sortItemEntries(entries, this.invSort);
    const slots = [...entries];
    while (slots.length < n) slots.push(null);
    return slots.slice(0, n);
  }

  _crateSlots() {
    const p = this.player;
    if (!p.crate) p.crate = Array(CRATE_SLOTS).fill(null);
    const filled = [];
    p.crate.forEach((cell, index) => {
      if (cell?.key) filled.push({ ...cell, _index: index });
    });
    let entries = filterItemEntries(filled, this.invQuery);
    entries = sortItemEntries(entries, this.invSort);
    const slots = [...entries];
    while (slots.length < CRATE_SLOTS) slots.push(null);
    return slots.slice(0, CRATE_SLOTS);
  }

  _buildInvGrid(side, slots, isCrate, cols) {
    const grid = document.createElement("div");
    grid.className = "cmz-grid cols-" + cols;
    slots.forEach((cell, viewIndex) => {
      const physical = cell?._index ?? viewIndex;
      const btn = document.createElement("button");
      btn.type = "button";
      const selected = this.invCursor?.side === side && this.invCursor?.index === physical;
      btn.className = "cmz-cell" + (selected ? " selected" : "");
      if (cell?.key) {
        const it = ITEMS[cell.key];
        const showDura =
          it?.tool === "pick" || it?.tool === "axe" || it?.tool === "sword" || it?.tool === "gun";
        btn.innerHTML = `${itemIconHtml(cell.key)}${
          cell.count > 0 ? `<span class="count">${cell.count}</span>` : ""
        }${showDura ? `<span class="dura"></span>` : ""}`;
        btn.title = `${it?.name || cell.key} — tap again to equip, hold Inspect`;
        btn.addEventListener("contextmenu", (e) => {
          e.preventDefault();
          this._showInspect(cell.key);
        });
      }
      btn.addEventListener("click", () => this._onGridClick(side, physical, isCrate, cell?.key));
      grid.appendChild(btn);
    });
    return grid;
  }

  _onGridClick(side, index, isCrate, knownKey = null) {
    const p = this.player;
    const cursor = this.invCursor;

    if (!cursor) {
      const key = knownKey || (isCrate ? p.crate?.[index]?.key : this._invSlots(INV_SLOTS_CRATE).find((c) => c?._index === index)?.key);
      // For inv side, index is view index when not using _index — resolve key
      let resolvedKey = knownKey;
      if (!resolvedKey) {
        if (isCrate) resolvedKey = p.crate?.[index]?.key;
        else {
          const slots = this._invSlots(this.mode === "craft" ? INV_SLOTS_CRAFT : INV_SLOTS_CRATE);
          resolvedKey = slots[index]?.key;
        }
      }
      if (!resolvedKey) return;
      this.invCursor = { side, index, key: resolvedKey };
      this.inspectKey = resolvedKey;
      if (this.mode === "craft") this.renderCraft();
      else this.renderInv();
      return;
    }

    if (cursor.side === side && cursor.index === index) {
      const itemKey = cursor.key || knownKey || (isCrate ? p.crate?.[index]?.key : null);
      if (itemKey) {
        const item = ITEMS[itemKey];
        if (item?.tool || item?.view === "compass" || item?.view === "axe" || item?.view === "pick") {
          p.toolBar[p.selected] = itemKey;
          p.activeRow = "tools";
        } else if (item?.place) {
          p.blockBar[p.selected] = itemKey;
          p.activeRow = "blocks";
        }
        this.toast(`${item?.name || itemKey} → hotbar`);
        this.renderHotbar(true);
      }
      this.invCursor = null;
      if (this.mode === "craft") this.renderCraft();
      else this.renderInv();
      return;
    }

    if (cursor.side !== side) {
      this._transfer(cursor.side, cursor.index, side, index, cursor.key);
      this.invCursor = null;
      this.renderInv();
      this.renderHotbar(true);
      return;
    }

    this.invCursor = { side, index, key: knownKey };
    this.inspectKey = knownKey;
    if (this.mode === "craft") this.renderCraft();
    else this.renderInv();
  }

  _transfer(fromSide, fromIndex, toSide, toIndex, fromKeyHint = null) {
    const p = this.player;
    if (!p.crate) p.crate = Array(CRATE_SLOTS).fill(null);

    const takeFromInv = (key, count) => p.takeItem(key, count);
    const addToInv = (key, count) => p.addItem(key, count);

    let fromCell;
    if (fromSide === "crate") {
      fromCell = p.crate[fromIndex];
      if (!fromCell) return;
      p.crate[fromIndex] = null;
    } else {
      const key = fromKeyHint;
      const count = key ? p.count(key) : 0;
      if (!key || count <= 0) return;
      fromCell = { key, count };
      takeFromInv(fromCell.key, fromCell.count);
    }

    if (toSide === "crate") {
      // Prefer destination index; if occupied by other item, find first empty
      let dest = toIndex;
      if (p.crate[dest] && p.crate[dest].key !== fromCell.key) {
        const empty = p.crate.findIndex((c) => !c);
        if (empty >= 0) dest = empty;
      }
      const existing = p.crate[dest];
      if (existing?.key === fromCell.key) {
        p.crate[dest] = { key: fromCell.key, count: existing.count + fromCell.count };
      } else if (!existing) {
        p.crate[dest] = { key: fromCell.key, count: fromCell.count };
      } else {
        p.crate[dest] = { key: fromCell.key, count: fromCell.count };
        if (fromSide === "crate") p.crate[fromIndex] = existing;
        else addToInv(existing.key, existing.count);
      }
    } else {
      addToInv(fromCell.key, fromCell.count);
    }
  }

  /** Exact CRATE + INVENTORY dual pane from CMZ crate screenshot */
  renderInv() {
    const root = this.invBody;
    root.innerHTML = "";
    root.className = "tab-body cmz-inv";

    const layout = document.createElement("div");
    layout.className = "cmz-inv-layout";

    const cratePane = document.createElement("div");
    cratePane.className = "cmz-pane";
    cratePane.innerHTML = `<div class="cmz-pane-title crimson">CRATE</div>`;
    cratePane.appendChild(this._buildSearchSortBar());
    cratePane.appendChild(this._buildInvGrid("crate", this._crateSlots(), true, 5));

    const invPane = document.createElement("div");
    invPane.className = "cmz-pane";
    invPane.innerHTML = `<div class="cmz-pane-title crimson">INVENTORY</div>`;
    invPane.appendChild(this._buildInvGrid("inv", this._invSlots(INV_SLOTS_CRATE), false, 5));
    if (this.inspectKey) invPane.appendChild(this._buildInspectCard(this.inspectKey));

    layout.appendChild(cratePane);
    layout.appendChild(invPane);
    root.appendChild(layout);
  }
}

export function blockLookName(id) {
  return BLOCKS[id]?.name || "";
}
