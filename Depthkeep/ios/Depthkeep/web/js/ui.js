import { BLOCKS, ITEMS, RECIPES } from "./blocks.js";
import { blockTopIconDataUrl } from "./textures.js";

const CRAFT_FILTERS = [
  { id: "all", label: "All" },
  { id: "walls", label: "Walls" },
  { id: "furniture", label: "Furnish" },
  { id: "tools", label: "Arms" },
];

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
    this.craftFilter = "all";
    this.lookAtName = "";
    this.bindPanel();
    this.renderHotbar(true);
  }

  bindPanel() {
    document.querySelectorAll(".sheet-tabs .tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll(".sheet-tabs .tab").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        const tab = btn.dataset.tab;
        document.getElementById("tab-craft").hidden = tab !== "craft";
        document.getElementById("tab-inv").hidden = tab !== "inv";
        document.getElementById("tab-help").hidden = tab !== "help";
        if (tab === "craft") this.renderCraft();
        if (tab === "inv") this.renderInv();
      });
    });
    document.getElementById("close-panel").addEventListener("click", () => this.hidePanel());
    document.getElementById("btn-menu").addEventListener("click", () => this.showPanel());
  }

  showPanel() {
    this.panel.hidden = false;
    this.renderCraft();
    this.renderInv();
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
    const hp = p.health / p.maxHealth;
    const en = p.energy / p.maxEnergy;
    this.hpFill.style.transform = `scaleX(${Math.max(0, hp)})`;
    this.energyFill.style.transform = `scaleX(${Math.max(0, en)})`;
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
      slot.className = "slot" + (active ? " selected" : "");
      const item = key ? ITEMS[key] : null;
      const count = key ? this.player.count(key) : 0;
      const placeId = item?.place;
      const gritIcon = placeId ? blockTopIconDataUrl(placeId) : null;
      const glyphHtml = gritIcon
        ? `<img class="grit-icon" alt="" src="${gritIcon}" width="28" height="28" />`
        : `<span class="glyph">${item?.glyph || ""}</span>`;
      slot.innerHTML = `${glyphHtml}${
        count > 1 ? `<span class="count">${count}</span>` : ""
      }`;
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
    this.craftBody.innerHTML = "";
    const filters = document.createElement("div");
    filters.className = "craft-filters";
    for (const f of CRAFT_FILTERS) {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "filter-chip" + (this.craftFilter === f.id ? " active" : "");
      b.textContent = f.label;
      b.addEventListener("click", () => {
        this.craftFilter = f.id;
        this.renderCraft();
      });
      filters.appendChild(b);
    }
    this.craftBody.appendChild(filters);

    const list = RECIPES.filter(
      (r) => this.craftFilter === "all" || r.category === this.craftFilter
    );
    for (const recipe of list) {
      const ok = recipe.need.every((n) => p.count(n.item) >= n.count);
      const row = document.createElement("div");
      row.className = "craft-row";
      const needStr = recipe.need
        .map((n) => `${ITEMS[n.item]?.glyph || ""} ${n.count} ${ITEMS[n.item]?.name || n.item}`)
        .join(" · ");
      row.innerHTML = `
        <div class="craft-meta">
          <strong>${ITEMS[recipe.out.item]?.glyph || ""} ${recipe.name}</strong>
          <small>${needStr}</small>
        </div>
      `;
      const btn = document.createElement("button");
      btn.className = ok ? "primary-btn" : "ghost-btn";
      btn.textContent = ok ? "Craft" : "Need";
      btn.disabled = !ok;
      btn.style.padding = "8px 14px";
      btn.style.fontSize = "0.85rem";
      btn.addEventListener("click", () => {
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
      });
      row.appendChild(btn);
      this.craftBody.appendChild(row);
    }
  }

  renderInv() {
    const p = this.player;
    this.invBody.innerHTML = "";
    const keys = Object.keys(p.inventory).filter((k) => p.count(k) > 0);
    if (!keys.length) {
      this.invBody.innerHTML = "<p>Pack is empty. Dig.</p>";
      return;
    }
    for (const key of keys) {
      const row = document.createElement("div");
      row.className = "inv-row";
      row.innerHTML = `<span>${ITEMS[key]?.glyph || ""} ${ITEMS[key]?.name || key}</span><strong>×${p.count(key)}</strong>`;
      if (ITEMS[key]?.place || ITEMS[key]?.tool) {
        const btn = document.createElement("button");
        btn.className = "ghost-btn";
        btn.textContent = "Hotbar";
        btn.style.padding = "6px 10px";
        btn.style.fontSize = "0.8rem";
        btn.addEventListener("click", () => {
          if (ITEMS[key]?.tool) {
            p.toolBar[p.selected] = key;
            p.activeRow = "tools";
          } else {
            p.blockBar[p.selected] = key;
            p.activeRow = "blocks";
          }
          this.renderHotbar(true);
          this.toast(`${ITEMS[key].name} equipped`);
        });
        row.appendChild(btn);
      }
      this.invBody.appendChild(row);
    }
  }
}

export function blockLookName(id) {
  return BLOCKS[id]?.name || "";
}
