import { BLOCKS, ITEMS, RECIPES } from "./blocks.js";
import { blockTopIconDataUrl } from "./textures.js";

/** CMZ-style craft categories → recipe groups */
const CRAFT_TABS = [
  { id: "materials", label: "Materials", icon: "▣" },
  { id: "tools", label: "Tools", icon: "⛏" },
  { id: "weapons", label: "Weapons", icon: "🔫" },
  { id: "structures", label: "Structures", icon: "⌂" },
];

const WEAPON_SUBS = [
  { id: "ammo", label: "Ammo", match: (r) => r.id === "ammo" },
  { id: "knives", label: "Knives", match: (r) => r.id.startsWith("sword_") },
  { id: "pistols", label: "Pistols", match: (r) => r.id === "pistol" },
  { id: "rifles", label: "Rifles", match: (r) => r.id === "rifle" },
];

const TOOL_SUBS = [
  { id: "picks", label: "Picks", match: (r) => r.id.startsWith("pick_") },
  { id: "light", label: "Light", match: (r) => r.id === "torch" || r.out?.item === "lantern" },
  { id: "basics", label: "Basics", match: (r) => ["plank", "stick", "brick"].includes(r.id) },
];

const MATERIAL_SUBS = [
  { id: "walls", label: "Walls", match: (r) => r.category === "walls" },
  { id: "basics", label: "Basics", match: (r) => ["plank", "stick", "brick"].includes(r.id) },
];

const STRUCTURE_SUBS = [
  { id: "furniture", label: "Furniture", match: (r) => r.category === "furniture" },
  { id: "doors", label: "Doors / Windows", match: (r) => ["door", "window_frame", "curtain", "banner"].includes(r.id) },
];

function tabRecipes(tabId) {
  if (tabId === "materials") {
    return RECIPES.filter((r) => r.category === "walls" || ["plank", "stick", "brick"].includes(r.id));
  }
  if (tabId === "tools") {
    return RECIPES.filter(
      (r) =>
        r.id.startsWith("pick_") ||
        r.id === "torch" ||
        r.out?.item === "lantern" ||
        ["plank", "stick"].includes(r.id)
    );
  }
  if (tabId === "weapons") {
    return RECIPES.filter(
      (r) => r.id.startsWith("sword_") || r.id === "pistol" || r.id === "rifle" || r.id === "ammo"
    );
  }
  // structures
  return RECIPES.filter((r) => r.category === "furniture" || r.category === "walls");
}

function subsFor(tabId) {
  if (tabId === "weapons") return WEAPON_SUBS;
  if (tabId === "tools") return TOOL_SUBS;
  if (tabId === "materials") return MATERIAL_SUBS;
  return STRUCTURE_SUBS;
}

function itemIconHtml(key) {
  const item = key ? ITEMS[key] : null;
  if (!item) return "";
  const grit = item.place ? blockTopIconDataUrl(item.place) : null;
  if (grit) return `<img class="grit-icon" alt="" src="${grit}" width="28" height="28" />`;
  return `<span class="glyph">${item.glyph || "?"}</span>`;
}

const CRATE_SLOTS = 40;

export class UI {
  constructor(player) {
    this.player = player;
    this.toolsEl = document.getElementById("hotbar-tools");
    this.blocksEl = document.getElementById("hotbar-blocks");
    this.hpFill = document.getElementById("hp-fill");
    this.hpPct = document.getElementById("hp-pct");
    this.energyFill = document.getElementById("energy-fill");
    this.energyPct = document.getElementById("energy-pct");
    this.distanceLabel = document.getElementById("distance-label");
    this.lookatLabel = document.getElementById("lookat-label");
    this.weaponReadout = document.getElementById("weapon-readout");
    this.toastEl = document.getElementById("toast");
    this.panel = document.getElementById("panel");
    this.craftBody = document.getElementById("tab-craft");
    this.invBody = document.getElementById("tab-inv");
    this.mineBtn = document.getElementById("btn-mine");
    this.toastTimer = 0;
    this._hotbarSig = "";
    this.lookAtName = "";
    this.mode = "craft"; // craft | inv
    this.craftTab = "weapons";
    this.craftSub = "rifles";
    this.selectedRecipeId = "rifle";
    this.invCursor = null; // { side: 'crate'|'inv', index }
    if (!player.crate) player.crate = Array(CRATE_SLOTS).fill(null);
    this.bindPanel();
    this.renderHotbar(true);
  }

  bindPanel() {
    document.querySelectorAll(".sheet-tabs .tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll(".sheet-tabs .tab").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        const tab = btn.dataset.tab;
        this.mode = tab === "inv" ? "inv" : tab === "help" ? "help" : "craft";
        document.getElementById("tab-craft").hidden = this.mode !== "craft";
        document.getElementById("tab-inv").hidden = this.mode !== "inv";
        document.getElementById("tab-help").hidden = this.mode !== "help";
        if (this.mode === "craft") this.renderCraft();
        if (this.mode === "inv") this.renderInv();
      });
    });
    document.getElementById("close-panel").addEventListener("click", () => this.hidePanel());
    document.getElementById("btn-menu").addEventListener("click", () => this.showPanel("craft"));
  }

  showPanel(mode = "craft") {
    this.panel.hidden = false;
    this.mode = mode === "inv" ? "inv" : "craft";
    document.querySelectorAll(".sheet-tabs .tab").forEach((b) => {
      b.classList.toggle("active", b.dataset.tab === (this.mode === "inv" ? "inv" : "craft"));
    });
    document.getElementById("tab-craft").hidden = this.mode !== "craft";
    document.getElementById("tab-inv").hidden = this.mode !== "inv";
    document.getElementById("tab-help").hidden = true;
    if (this.mode === "craft") this.renderCraft();
    else this.renderInv();
  }

  hidePanel() {
    this.panel.hidden = true;
  }

  get panelOpen() {
    return !this.panel.hidden;
  }

  toast(msg) {
    this.toastEl.hidden = false;
    this.toastEl.textContent = msg;
    this.toastTimer = 2.2;
  }

  setLookAt(name) {
    this.lookAtName = name || "";
  }

  update(dt) {
    if (this.toastTimer > 0) {
      this.toastTimer -= dt;
      if (this.toastTimer <= 0) this.toastEl.hidden = true;
    }
    const p = this.player;
    const hp = Math.max(0, Math.min(1, p.health / p.maxHealth));
    const en = Math.max(0, Math.min(1, p.energy / p.maxEnergy));
    this.hpFill.style.transform = `scaleX(${hp})`;
    this.energyFill.style.transform = `scaleX(${en})`;
    // Light individual segments for CMZ look
    this._paintSegments("hp-segs", hp, "hp");
    this._paintSegments("energy-segs", en, "energy");
    this.hpPct.textContent = `${Math.max(0, Math.round(p.health))}%`;
    this.energyPct.textContent = `${Math.max(0, Math.round(p.energy))}%`;

    const band = p.distanceBand();
    this.distanceLabel.textContent = `${band.lo}-${band.hi}${band.max ? " Max" : ""}`;
    this.lookatLabel.textContent = this.lookAtName;

    const item = ITEMS[p.selectedItem];
    if (item?.tool === "gun") {
      const clip = p.clips[p.selectedItem] || 0;
      const reserve = p.count("ammo");
      this.weaponReadout.textContent = `${item.name} ${clip}/${reserve}`;
      this.mineBtn?.classList.add("fire-mode");
      if (this.mineBtn) this.mineBtn.textContent = "🔫";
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
      slot.innerHTML = `${itemIconHtml(key)}${
        count > 1 ? `<span class="count">${count}</span>` : ""
      }${item?.tool ? `<span class="dura"></span>` : ""}`;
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

  renderCraft() {
    const p = this.player;
    const root = this.craftBody;
    root.innerHTML = "";
    root.className = "tab-body cmz-craft";

    const layout = document.createElement("div");
    layout.className = "cmz-craft-layout";

    // LEFT — crafting
    const left = document.createElement("div");
    left.className = "cmz-pane craft-pane";
    left.innerHTML = `<div class="cmz-pane-title">CRAFTING</div>`;

    const cats = document.createElement("div");
    cats.className = "cmz-cats";
    for (const t of CRAFT_TABS) {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "cmz-cat" + (this.craftTab === t.id ? " active" : "");
      b.innerHTML = `<span class="cmz-cat-ico">${t.icon}</span><span>${t.label}</span>`;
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
    left.appendChild(cats);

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

    const detail = document.createElement("div");
    detail.className = "cmz-detail";
    if (recipe) {
      const out = ITEMS[recipe.out.item];
      const ok = recipe.need.every((n) => p.count(n.item) >= n.count);
      const needStr = recipe.need.map((n) => ITEMS[n.item]?.name || n.item).join(", ");
      detail.innerHTML = `
        <div class="cmz-detail-preview">${itemIconHtml(recipe.out.item)}</div>
        <div class="cmz-detail-name">${recipe.name}</div>
        <div class="cmz-detail-desc">${out?.tool === "gun" ? "High power. Uses Ammo." : out?.tool ? "Mining & melee gear." : "Build & fortify your keep."}</div>
        <div class="cmz-detail-need"><span>Components</span> ${needStr}</div>
      `;
      const craftBtn = document.createElement("button");
      craftBtn.type = "button";
      craftBtn.className = ok ? "cmz-craft-btn" : "cmz-craft-btn disabled";
      craftBtn.textContent = ok ? "CRAFT" : "NEED PARTS";
      craftBtn.disabled = !ok;
      craftBtn.addEventListener("click", () => this._doCraft(recipe));
      detail.appendChild(craftBtn);

      // recipe picker chips
      const chips = document.createElement("div");
      chips.className = "cmz-recipe-chips";
      for (const r of recipes) {
        const c = document.createElement("button");
        c.type = "button";
        c.className = "cmz-chip" + (r.id === recipe.id ? " active" : "");
        c.innerHTML = itemIconHtml(r.out.item);
        c.title = r.name;
        c.addEventListener("click", () => {
          this.selectedRecipeId = r.id;
          this.renderCraft();
        });
        chips.appendChild(c);
      }
      detail.appendChild(chips);
    } else {
      detail.innerHTML = `<p class="cmz-empty">No recipes in this group.</p>`;
    }
    mid.appendChild(detail);
    left.appendChild(mid);

    // RIGHT — inventory grid
    const right = document.createElement("div");
    right.className = "cmz-pane inv-pane";
    right.innerHTML = `<div class="cmz-pane-title">INVENTORY</div>`;
    right.appendChild(this._buildInvGrid("inv", this._invSlots(), false));

    layout.appendChild(left);
    layout.appendChild(right);
    root.appendChild(layout);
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
    for (const n of recipe.need) p.takeItem(n.item, n.count);
    p.addItem(recipe.out.item, recipe.out.count);
    const out = ITEMS[recipe.out.item];
    if (out?.tool) {
      const t = p.toolBar.findIndex((h) => !h);
      if (t >= 0) p.toolBar[t] = recipe.out.item;
      else p.toolBar[0] = recipe.out.item;
      p.activeRow = "tools";
    }
    this.toast(`Crafted ${recipe.name}`);
    this.renderCraft();
    this.renderHotbar(true);
  }

  /** Flatten inventory into grid cells {key, count} */
  _invSlots() {
    const p = this.player;
    const keys = Object.keys(p.inventory)
      .filter((k) => p.count(k) > 0)
      .sort((a, b) => (ITEMS[a]?.name || a).localeCompare(ITEMS[b]?.name || b));
    const slots = keys.map((key) => ({ key, count: p.count(key) }));
    while (slots.length < CRATE_SLOTS) slots.push(null);
    return slots.slice(0, CRATE_SLOTS);
  }

  _crateSlots() {
    const p = this.player;
    if (!p.crate) p.crate = Array(CRATE_SLOTS).fill(null);
    const slots = [...p.crate];
    while (slots.length < CRATE_SLOTS) slots.push(null);
    return slots.slice(0, CRATE_SLOTS);
  }

  _buildInvGrid(side, slots, isCrate) {
    const grid = document.createElement("div");
    grid.className = "cmz-grid";
    slots.forEach((cell, index) => {
      const btn = document.createElement("button");
      btn.type = "button";
      const selected =
        this.invCursor?.side === side && this.invCursor?.index === index;
      btn.className = "cmz-cell" + (selected ? " selected" : "");
      if (cell?.key) {
        btn.innerHTML = `${itemIconHtml(cell.key)}${
          cell.count > 1 ? `<span class="count">${cell.count}</span>` : ""
        }${ITEMS[cell.key]?.tool ? `<span class="dura"></span>` : ""}`;
        btn.title = ITEMS[cell.key]?.name || cell.key;
      }
      btn.addEventListener("click", () => this._onGridClick(side, index, isCrate));
      grid.appendChild(btn);
    });
    return grid;
  }

  _onGridClick(side, index, isCrate) {
    const p = this.player;
    const cursor = this.invCursor;

    // First click selects; second click on other side transfers; same cell equips
    if (!cursor) {
      const slots = isCrate ? this._crateSlots() : this._invSlots();
      if (!slots[index]?.key) return;
      this.invCursor = { side, index };
      this.renderInv();
      return;
    }

    if (cursor.side === side && cursor.index === index) {
      // Equip to hotbar
      const slots = isCrate ? this._crateSlots() : this._invSlots();
      const cell = slots[index];
      if (cell?.key) {
        const item = ITEMS[cell.key];
        if (item?.tool) {
          p.toolBar[p.selected] = cell.key;
          p.activeRow = "tools";
        } else if (item?.place) {
          p.blockBar[p.selected] = cell.key;
          p.activeRow = "blocks";
        }
        this.toast(`${item.name} → hotbar`);
        this.renderHotbar(true);
      }
      this.invCursor = null;
      this.renderInv();
      return;
    }

    // Transfer between crate ↔ inventory
    if (cursor.side !== side) {
      this._transfer(cursor.side, cursor.index, side, index);
      this.invCursor = null;
      this.renderInv();
      this.renderHotbar(true);
      return;
    }

    this.invCursor = { side, index };
    this.renderInv();
  }

  _transfer(fromSide, fromIndex, toSide, toIndex) {
    const p = this.player;
    if (!p.crate) p.crate = Array(CRATE_SLOTS).fill(null);

    const takeFromInv = (key, count) => {
      p.takeItem(key, count);
    };
    const addToInv = (key, count) => {
      p.addItem(key, count);
    };

    let fromCell;
    if (fromSide === "crate") {
      fromCell = p.crate[fromIndex];
      if (!fromCell) return;
      p.crate[fromIndex] = null;
    } else {
      const slots = this._invSlots();
      fromCell = slots[fromIndex];
      if (!fromCell) return;
      takeFromInv(fromCell.key, fromCell.count);
    }

    if (toSide === "crate") {
      const existing = p.crate[toIndex];
      if (existing?.key === fromCell.key) {
        p.crate[toIndex] = { key: fromCell.key, count: existing.count + fromCell.count };
      } else if (!existing) {
        p.crate[toIndex] = { ...fromCell };
      } else {
        // swap
        p.crate[toIndex] = { ...fromCell };
        if (fromSide === "crate") p.crate[fromIndex] = existing;
        else addToInv(existing.key, existing.count);
        return;
      }
    } else {
      addToInv(fromCell.key, fromCell.count);
      // if destination had something and we came from crate empty slot intent — ignore grid dest packing
    }
  }

  renderInv() {
    const root = this.invBody;
    root.innerHTML = "";
    root.className = "tab-body cmz-inv";

    const layout = document.createElement("div");
    layout.className = "cmz-inv-layout";

    const cratePane = document.createElement("div");
    cratePane.className = "cmz-pane";
    cratePane.innerHTML = `<div class="cmz-pane-title">CRATE</div>`;
    cratePane.appendChild(this._buildInvGrid("crate", this._crateSlots(), true));
    const hint = document.createElement("p");
    hint.className = "cmz-hint";
    hint.textContent = "Tap item, then tap other side to move. Double-tap to hotbar.";
    cratePane.appendChild(hint);

    const invPane = document.createElement("div");
    invPane.className = "cmz-pane";
    invPane.innerHTML = `<div class="cmz-pane-title">INVENTORY</div>`;
    invPane.appendChild(this._buildInvGrid("inv", this._invSlots(), false));

    layout.appendChild(cratePane);
    layout.appendChild(invPane);
    root.appendChild(layout);
  }
}

export function blockLookName(id) {
  return BLOCKS[id]?.name || "";
}
