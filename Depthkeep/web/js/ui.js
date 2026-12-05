import { ITEMS, RECIPES } from "./blocks.js";

const CRAFT_FILTERS = [
  { id: "all", label: "All" },
  { id: "walls", label: "Walls" },
  { id: "furniture", label: "Furnish" },
  { id: "tools", label: "Tools" },
];

export class UI {
  constructor(player) {
    this.player = player;
    this.hotbarEl = document.getElementById("hotbar");
    this.hpFill = document.getElementById("hp-fill");
    this.timeFill = document.getElementById("time-fill");
    this.timeLabel = document.getElementById("time-label");
    this.depthLabel = document.getElementById("depth-label");
    this.toastEl = document.getElementById("toast");
    this.panel = document.getElementById("panel");
    this.craftBody = document.getElementById("tab-craft");
    this.invBody = document.getElementById("tab-inv");
    this.toastTimer = 0;
    this._hotbarSig = "";
    this.craftFilter = "all";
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

  update(dt, dayT, isNight, depthY) {
    if (this.toastTimer > 0) {
      this.toastTimer -= dt;
      if (this.toastTimer <= 0) this.toastEl.hidden = true;
    }
    const hp = this.player.health / this.player.maxHealth;
    this.hpFill.style.transform = `scaleX(${Math.max(0, hp)})`;
    this.timeFill.style.transform = `scaleX(${dayT})`;
    this.timeLabel.textContent = isNight ? "Night" : "Day";
    const depth = Math.max(0, Math.floor(20 - depthY));
    this.depthLabel.textContent = depth <= 0 ? "Surface keep" : `Depth ${depth}m`;
    this.renderHotbar();
  }

  hotbarSignature() {
    const p = this.player;
    return p.hotbar.map((k) => `${k}:${p.count(k) || 0}`).join("|") + `#${p.selected}`;
  }

  renderHotbar(force = false) {
    const sig = this.hotbarSignature();
    if (!force && sig === this._hotbarSig) return;
    this._hotbarSig = sig;
    const p = this.player;
    this.hotbarEl.innerHTML = "";
    p.hotbar.forEach((key, i) => {
      const slot = document.createElement("button");
      slot.type = "button";
      slot.className = "slot" + (i === p.selected ? " selected" : "");
      const item = ITEMS[key];
      const count = key ? p.count(key) : 0;
      slot.innerHTML = `<span class="glyph">${item?.glyph || ""}</span>${
        count > 1 ? `<span class="count">${count}</span>` : ""
      }`;
      slot.addEventListener("click", (e) => {
        e.stopPropagation();
        p.selected = i;
        this.renderHotbar(true);
      });
      this.hotbarEl.appendChild(slot);
    });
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
      const tag = recipe.category ? `<em class="tag">${recipe.category}</em>` : "";
      row.innerHTML = `
        <div class="craft-meta">
          <strong>${ITEMS[recipe.out.item]?.glyph || ""} ${recipe.name} ${tag}</strong>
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
        if (out?.tool || out?.place) {
          const idx = p.hotbar.findIndex((h) => !h || (!ITEMS[h]?.tool && p.count(h) <= 0));
          if (out.tool) {
            const t = p.hotbar.findIndex((h) => !h || !ITEMS[h]?.tool);
            if (t >= 0) p.hotbar[t] = recipe.out.item;
            else p.hotbar[0] = recipe.out.item;
          } else if (idx >= 0 && !p.hotbar.includes(recipe.out.item)) {
            p.hotbar[idx] = recipe.out.item;
          }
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
    const order = ["furniture", "walls", "tools", "terrain"];
    keys.sort((a, b) => {
      const ca = order.indexOf(ITEMS[a]?.category || "terrain");
      const cb = order.indexOf(ITEMS[b]?.category || "terrain");
      return ca - cb || a.localeCompare(b);
    });
    for (const key of keys) {
      const row = document.createElement("div");
      row.className = "inv-row";
      const cat = ITEMS[key]?.category || "";
      row.innerHTML = `<span>${ITEMS[key]?.glyph || ""} ${ITEMS[key]?.name || key} <em class="tag">${cat}</em></span><strong>×${p.count(key)}</strong>`;
      if (ITEMS[key]?.place || ITEMS[key]?.tool) {
        const btn = document.createElement("button");
        btn.className = "ghost-btn";
        btn.textContent = "Hotbar";
        btn.style.padding = "6px 10px";
        btn.style.fontSize = "0.8rem";
        btn.addEventListener("click", () => {
          p.hotbar[p.selected] = key;
          this.renderHotbar(true);
          this.toast(`${ITEMS[key].name} equipped`);
        });
        row.appendChild(btn);
      }
      this.invBody.appendChild(row);
    }
  }
}
