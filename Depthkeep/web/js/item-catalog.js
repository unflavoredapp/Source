/**
 * Unified item definitions — one source for craft, inventory, storage,
 * building, mining drops, and worldgen. Catalog expansion writes BLOCKS/ITEMS;
 * this module is the read API every system should use.
 */

import { BLOCKS, ITEMS, RECIPES } from "./blocks.js";

/** Infer world-use kind from shape / key when not declared. */
export function inferInteractive(def) {
  if (!def) return null;
  if (def.interactive) return def.interactive;
  const shape = def.shape || "";
  const key = def.key || "";
  if (shape === "chest" || shape === "crate" || shape === "barrel" || shape === "cabinet" || key === "chest" || key === "crate") return "storage";
  if (shape === "bed" || shape === "bedroll" || shape === "cot" || shape === "hammock" || key === "bed") return "sleep";
  if (shape === "lantern" || shape === "lamp_post" || shape === "oil_lamp" || shape === "torch_holder" || key === "lantern" || key === "torch") return "light";
  if (shape === "door" || shape === "reinforced_door" || shape === "bulkhead_door" || key === "door" || key.includes("door")) return "door";
  if (shape === "workbench" || shape === "chopping_block" || shape === "anvil") return "craft";
  if (shape === "stove" || shape === "wood_stove" || shape === "fireplace" || shape === "firepit" || shape === "grill" || key === "stove") return "cook";
  if (shape === "generator" || shape === "pump" || shape === "mining_drill" || shape === "conveyor") return "power";
  if (def.climb) return "climb";
  return null;
}

/** Merge item + placed block metadata into one definition. */
export function getItemDef(key) {
  const item = ITEMS[key];
  if (!item) return null;
  const block = item.place != null ? BLOCKS[item.place] : null;
  const shape = block?.shape || item.shape || null;
  const interactive = inferInteractive({
    interactive: block?.interactive || item.interactive || null,
    shape,
    key: item.key,
    climb: block?.climb || item.climb,
  });
  return {
    key: item.key,
    name: item.name,
    glyph: item.glyph,
    icon: item.icon,
    stack: item.stack ?? 64,
    category: item.category || block?.category || "misc",
    family: item.family || block?.family || null,
    material: item.material || block?.material || null,
    variant: item.variant || block?.variant || null,
    tags: item.tags || block?.tags || [],
    place: item.place ?? null,
    tool: item.tool || null,
    power: item.power || 0,
    tier: item.tier ?? null,
    view: item.view || null,
    hardness: block?.hardness ?? item.hardness ?? null,
    solid: block?.solid,
    opaque: block?.opaque,
    interactive,
    climb: block?.climb || item.climb || false,
    shape,
    style: block?.style || item.style || null,
    drops: block?.drops || null,
    catalog: !!(item.catalog || block?.catalog),
  };
}

/** Recipes that consume this item as a component. */
export function recipesUsing(key) {
  return RECIPES.filter((r) => r.need?.some((n) => n.item === key));
}

/** Recipes that produce this item. */
export function recipesProducing(key) {
  return RECIPES.filter((r) => r.out?.item === key);
}

/** Station id required nearby, if any. */
export function recipeStation(recipe) {
  return recipe?.station || null;
}

export function formatInspect(key) {
  const d = getItemDef(key);
  if (!d) return { title: "Unknown", lines: ["No definition."] };
  const lines = [];
  lines.push(`Category: ${d.category}${d.family ? ` · ${d.family}` : ""}`);
  if (d.material) lines.push(`Material: ${d.material}${d.variant && d.variant !== "plain" ? ` (${d.variant})` : ""}`);
  if (d.hardness != null) lines.push(`Hardness: ${d.hardness.toFixed?.(2) ?? d.hardness}`);
  if (d.tool) lines.push(`Tool: ${d.tool}${d.tier != null ? ` · tier ${d.tier}` : ""}${d.power ? ` · power ${d.power}` : ""}`);
  if (d.interactive) lines.push(`World use: ${d.interactive}`);
  if (d.climb) lines.push("Climbable access");
  if (d.place != null) lines.push("Placeable in world");
  if (d.tags?.length) lines.push(`Tags: ${d.tags.slice(0, 8).join(", ")}`);
  const uses = recipesUsing(key);
  if (uses.length) {
    lines.push(`Used in: ${uses.slice(0, 6).map((r) => r.name).join(", ")}${uses.length > 6 ? "…" : ""}`);
  }
  const made = recipesProducing(key);
  if (made.length) {
    const st = made[0].station ? ` @ ${made[0].station}` : "";
    lines.push(`Crafted via: ${made[0].name}${st}`);
  }
  return { title: d.name, lines, def: d };
}

/** After catalog expand — mirror block gameplay fields onto ITEMS (single def). */
export function unifyItemDefinitions() {
  for (const b of Object.values(BLOCKS)) {
    const it = ITEMS[b.key];
    if (!it) continue;
    if (it.place == null) it.place = b.id;
    if (b.hardness != null) it.hardness = b.hardness;
    if (b.family) it.family = b.family;
    if (b.material) it.material = b.material;
    if (b.variant) it.variant = b.variant;
    if (b.tags) it.tags = b.tags;
    if (b.climb) it.climb = b.climb;
    if (b.shape) it.shape = b.shape;
    if (b.style) it.style = b.style;
    if (b.solid != null) it.solid = b.solid;
    const interactive = inferInteractive({
      interactive: b.interactive || it.interactive || null,
      shape: b.shape || it.shape,
      key: b.key,
      climb: b.climb || it.climb,
    });
    if (interactive) {
      it.interactive = interactive;
      if (!b.interactive) b.interactive = interactive;
    }
  }
}

/** Sort helpers for inventory / crate lists */
export function sortItemEntries(entries, mode = "name") {
  const copy = [...entries];
  const nameOf = (e) => ITEMS[e.key]?.name || e.key;
  if (mode === "qty") copy.sort((a, b) => b.count - a.count || nameOf(a).localeCompare(nameOf(b)));
  else if (mode === "category") {
    copy.sort((a, b) => {
      const ca = getItemDef(a.key)?.category || "";
      const cb = getItemDef(b.key)?.category || "";
      return ca.localeCompare(cb) || nameOf(a).localeCompare(nameOf(b));
    });
  } else if (mode === "material") {
    copy.sort((a, b) => {
      const ma = getItemDef(a.key)?.material || "";
      const mb = getItemDef(b.key)?.material || "";
      return ma.localeCompare(mb) || nameOf(a).localeCompare(nameOf(b));
    });
  } else copy.sort((a, b) => nameOf(a).localeCompare(nameOf(b)));
  return copy;
}

export function filterItemEntries(entries, query) {
  const q = (query || "").trim().toLowerCase();
  if (!q) return entries;
  return entries.filter((e) => {
    const d = getItemDef(e.key);
    if (!d) return false;
    return (
      d.name.toLowerCase().includes(q) ||
      d.key.toLowerCase().includes(q) ||
      d.category?.toLowerCase().includes(q) ||
      d.family?.toLowerCase().includes(q) ||
      d.material?.toLowerCase().includes(q) ||
      (d.tags || []).some((t) => t.toLowerCase().includes(q))
    );
  });
}
