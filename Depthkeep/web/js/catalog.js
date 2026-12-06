/**
 * Procedural Depthkeep catalog — thousands of placeable blocks / meshes.
 * Styles share atlas patterns; color + shape create visual variety.
 */

/** Named dye / material hues used across walls, carpets, furniture */
export const DYES = [
  ["white", 0xe8e4dc],
  ["ash", 0x9a968e],
  ["slate", 0x5c6068],
  ["black", 0x222428],
  ["crimson", 0xa82828],
  ["scarlet", 0xd04030],
  ["rust", 0x8a4028],
  ["copper", 0xb86838],
  ["amber", 0xd49828],
  ["gold", 0xd4b038],
  ["olive", 0x6a7840],
  ["moss", 0x3f6b4a],
  ["jade", 0x2f8a6a],
  ["teal", 0x2a7a8a],
  ["azure", 0x3a6aaa],
  ["navy", 0x2a3a6a],
  ["indigo", 0x4a3a8a],
  ["violet", 0x6a3a8a],
  ["plum", 0x6a2a5a],
  ["rose", 0xb85a7a],
  ["blush", 0xd4a0a8],
  ["sand", 0xc4a878],
  ["tan", 0xa88858],
  ["umber", 0x6a4a28],
  ["blood", 0x6a1818],
  ["hell", 0x8a2820],
  ["ember", 0xc45c2a],
  ["bone", 0xd8d0c0],
  ["mint", 0x78b898],
  ["sky", 0x7eb3c9],
  ["steel", 0x7a8490],
  ["bronze", 0x8a6a3a],
];

const WALL_STYLES = [
  { style: "brick", name: "Brick", hardness: 1.3, category: "walls" },
  { style: "plaster", name: "Plaster", hardness: 0.7, category: "walls" },
  { style: "stone_tile", name: "Tile", hardness: 1.1, category: "walls" },
  { style: "marble", name: "Marble", hardness: 1.25, category: "walls" },
  { style: "glass", name: "Glass", hardness: 0.25, opaque: false, category: "walls" },
  { style: "wallpaper", name: "Wallpaper", hardness: 0.45, category: "walls" },
  { style: "plank", name: "Panel", hardness: 0.55, category: "walls" },
  { style: "half_timber", name: "Half-Timber", hardness: 0.75, category: "walls" },
  { style: "castle", name: "Ashlar", hardness: 1.2, category: "walls" },
  { style: "metal", name: "Plate", hardness: 1.8, category: "walls" },
  { style: "crystal", name: "Crystal", hardness: 0.9, opaque: false, category: "walls" },
  { style: "hell", name: "Hellstone", hardness: 1.5, category: "walls" },
];

const TERRAIN_BASES = [
  { key: "sand", name: "Sand", style: "sand", color: 0xc2a66a, hardness: 0.25 },
  { key: "red_sand", name: "Red Sand", style: "sand", color: 0xb86a3a, hardness: 0.25 },
  { key: "gravel", name: "Gravel", style: "gravel", color: 0x7a766e, hardness: 0.35 },
  { key: "clay", name: "Clay", style: "dirt", color: 0x8a6a58, hardness: 0.4 },
  { key: "mud", name: "Mud", style: "dirt", color: 0x4a3a28, hardness: 0.28 },
  { key: "snow", name: "Snow", style: "snow", color: 0xe8eef4, hardness: 0.2 },
  { key: "ice", name: "Ice", style: "glass", color: 0xa8d0e8, hardness: 0.45, opaque: false },
  { key: "ash", name: "Ash", style: "ash", color: 0x5a5450, hardness: 0.3 },
  { key: "basalt", name: "Basalt", style: "stone", color: 0x2a2a30, hardness: 1.4 },
  { key: "granite", name: "Granite", style: "stone", color: 0x8a6a5a, hardness: 1.35 },
  { key: "limestone", name: "Limestone", style: "stone", color: 0xc4b8a0, hardness: 1.05 },
  { key: "sandstone", name: "Sandstone", style: "sand", color: 0xb89858, hardness: 0.9 },
  { key: "cobble", name: "Cobble", style: "cracked", color: 0x6a6660, hardness: 1.15 },
  { key: "moss_stone", name: "Moss Stone", style: "stone", color: 0x4a6a48, hardness: 1.1 },
  { key: "cracked_earth", name: "Cracked Earth", style: "cracked", color: 0x6a5040, hardness: 0.5 },
  { key: "blood_rock", name: "Blood Rock", style: "hell", color: 0x6a1820, hardness: 1.6, drops: "bloodstone" },
  { key: "voidstone", name: "Voidstone", style: "stone", color: 0x1a1028, hardness: 1.7 },
  { key: "obsidian", name: "Obsidian", style: "glass", color: 0x1a0a28, hardness: 2.2 },
  { key: "pumice", name: "Pumice", style: "ash", color: 0x9a9088, hardness: 0.55 },
  { key: "shale", name: "Shale", style: "stone", color: 0x4a4848, hardness: 0.95 },
];

const ORES = [
  ["copper", 0x8a5a32, 0xc4783a],
  ["tin", 0x6a6a6a, 0xb0b8b8],
  ["silver", 0x6a6a70, 0xd0d4d8],
  ["mythril", 0x3a5a6a, 0x60d0e0],
  ["blood_ore", 0x4a2020, 0xc03030],
  ["crystal_ore", 0x4a3a6a, 0xb080ff],
  ["emerald_ore", 0x3a5a40, 0x40e080],
  ["ruby_ore", 0x5a3030, 0xff4060],
  ["sapphire_ore", 0x303a5a, 0x4080ff],
  ["uranium", 0x3a4a30, 0xa0ff40],
];

const FURNITURE_SHAPES = [
  { shape: "chair", name: "Chair", hardness: 0.4 },
  { shape: "stool", name: "Stool", hardness: 0.35 },
  { shape: "table", name: "Table", hardness: 0.5 },
  { shape: "desk", name: "Desk", hardness: 0.55 },
  { shape: "bed", name: "Bed", hardness: 0.55 },
  { shape: "sofa", name: "Sofa", hardness: 0.55 },
  { shape: "chest", name: "Chest", hardness: 0.7 },
  { shape: "cabinet", name: "Cabinet", hardness: 0.6 },
  { shape: "bookshelf", name: "Bookshelf", hardness: 0.65 },
  { shape: "barrel", name: "Barrel", hardness: 0.55 },
  { shape: "crate", name: "Crate", hardness: 0.45 },
  { shape: "throne", name: "Throne", hardness: 0.9 },
  { shape: "lantern", name: "Lantern", hardness: 0.25, solid: false },
  { shape: "plant", name: "Planter", hardness: 0.3 },
  { shape: "stove", name: "Stove", hardness: 0.85 },
  { shape: "curtain", name: "Curtain", hardness: 0.2, solid: false },
  { shape: "banner", name: "Banner", hardness: 0.25, solid: false },
  { shape: "door", name: "Door", hardness: 0.55, solid: false },
  { shape: "window", name: "Window", hardness: 0.4 },
  { shape: "stairs", name: "Stairs", hardness: 0.6 },
  { shape: "slab", name: "Slab", hardness: 0.5, solid: true },
  { shape: "fence", name: "Fence", hardness: 0.45, opaque: false },
  { shape: "pillar", name: "Pillar", hardness: 0.9 },
  { shape: "lamp_post", name: "Lamp Post", hardness: 0.5, solid: false },
  { shape: "bench", name: "Bench", hardness: 0.45 },
  { shape: "anvil", name: "Anvil", hardness: 1.5 },
  { shape: "altar", name: "Altar", hardness: 1.0 },
  { shape: "statue", name: "Statue", hardness: 1.1 },
  { shape: "spikes", name: "Spikes", hardness: 0.6, opaque: false },
  { shape: "shelf", name: "Shelf", hardness: 0.4, opaque: false },
];

function title(s) {
  return s.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
}

function shadeHex(hex, t) {
  const r = Math.min(255, Math.max(0, ((hex >> 16) & 255) + t));
  const g = Math.min(255, Math.max(0, ((hex >> 8) & 255) + t));
  const b = Math.min(255, Math.max(0, (hex & 255) + t));
  return (r << 16) | (g << 8) | b;
}

/**
 * Expand BLOCKS / ITEMS / RECIPES in place starting at nextId.
 * @returns {{ blocks:number, items:number, recipes:number, nextId:number }}
 */
export function expandCatalog(BLOCKS, ITEMS, RECIPES, startId = 100) {
  let id = startId;
  let items = 0;
  let recipes = 0;
  let blocks = 0;

  const addBlock = (def) => {
    const bid = id++;
    const key = def.key;
    BLOCKS[bid] = {
      id: bid,
      key,
      name: def.name,
      color: def.color,
      solid: def.solid !== false,
      opaque: def.opaque !== false,
      hardness: def.hardness ?? 0.5,
      drops: key,
      dropCount: 1,
      shape: def.shape || undefined,
      style: def.style || "grit",
      category: def.category || "walls",
      catalog: true,
    };
    ITEMS[key] = {
      key,
      name: def.name,
      glyph: def.glyph || "▢",
      place: bid,
      stack: def.stack ?? (def.shape ? 16 : 64),
      category: def.category || "walls",
      catalog: true,
    };
    blocks++;
    items++;
    return bid;
  };

  const addRecipe = (key, name, outItem, need, category) => {
    RECIPES.push({
      id: key,
      name,
      out: { item: outItem, count: 1 },
      need,
      category,
      catalog: true,
    });
    recipes++;
  };

  // —— Dyed wall families (DYES × styles) ——
  for (const [dye, color] of DYES) {
    for (const ws of WALL_STYLES) {
      const key = `${ws.style}_${dye}`;
      if (ITEMS[key] || [...Object.values(BLOCKS)].some((b) => b.key === key)) continue;
      addBlock({
        key,
        name: `${title(dye)} ${ws.name}`,
        color,
        style: ws.style,
        hardness: ws.hardness,
        opaque: ws.opaque !== false,
        category: "walls",
        glyph: "▣",
      });
      // Cheap craft: base material + coal/dirt as "pigment"
      const pigment = dye === "black" || dye === "slate" ? "coal" : dye === "gold" || dye === "amber" ? "gold" : "dirt";
      const base =
        ws.style === "plank" || ws.style === "half_timber"
          ? "plank"
          : ws.style === "glass" || ws.style === "crystal"
            ? "glass"
            : ws.style === "metal"
              ? "iron"
              : "stone";
      addRecipe(key, `${title(dye)} ${ws.name}`, key, [{ item: base, count: 1 }, { item: pigment, count: 1 }], "walls");
    }
  }

  // —— Terrain families + shade variants ——
  for (const t of TERRAIN_BASES) {
    for (let v = 0; v < 8; v++) {
      const key = v === 0 ? t.key : `${t.key}_v${v}`;
      if (ITEMS[key]) continue;
      const bid = addBlock({
        key,
        name: v === 0 ? t.name : `${t.name} ${v + 1}`,
        color: shadeHex(t.color, (v - 3) * 12),
        style: t.style,
        hardness: t.hardness + v * 0.02,
        opaque: t.opaque !== false,
        category: "terrain",
        glyph: "◼",
      });
      if (t.drops && BLOCKS[bid]) {
        BLOCKS[bid].drops = t.drops;
        // Keep placeable item as the rock; craft resource is separate
      }
    }
  }

  // —— Hell / deep variants (CMZ-style fleshy terrain) ——
  for (let i = 0; i < 64; i++) {
    const key = `hellflesh_${i}`;
    const hue = 0x4a1010 + ((i * 0x030101) & 0x3f3f3f);
    addBlock({
      key,
      name: `Hellflesh ${i + 1}`,
      color: hue,
      style: "hell",
      hardness: 1.4 + (i % 5) * 0.05,
      category: "terrain",
      glyph: "♨",
    });
  }

  // —— Ore veins ——
  for (const [name, base, fleck] of ORES) {
    for (let grade = 0; grade < 4; grade++) {
      const key = grade === 0 ? name : `${name}_g${grade}`;
      addBlock({
        key,
        name: `${title(name)}${grade ? ` ${["", "Rich", "Dense", "Pure"][grade]}` : ""}`.trim(),
        color: shadeHex(base, grade * 8),
        style: "ore",
        hardness: 1.3 + grade * 0.2,
        category: "terrain",
        glyph: "◆",
        fleck,
      });
      BLOCKS[id - 1].fleck = fleck;
    }
  }

  // —— Carpet / runner dyes ——
  for (const [dye, color] of DYES) {
    const key = `carpet_${dye}`;
    if (ITEMS[key]) continue;
    addBlock({
      key,
      name: `${title(dye)} Carpet`,
      color,
      style: "plaster",
      shape: "carpet",
      hardness: 0.2,
      solid: false,
      opaque: false,
      category: "furniture",
      stack: 32,
      glyph: "▬",
    });
    addRecipe(key, `${title(dye)} Carpet`, key, [{ item: "plank", count: 1 }, { item: "dirt", count: 1 }], "furniture");
  }

  // —— Furniture colorways (shapes × all dyes) ——
  for (const shapeDef of FURNITURE_SHAPES) {
    for (const [dye, color] of DYES) {
      const key = `${shapeDef.shape}_${dye}`;
      if (ITEMS[key]) continue;
      addBlock({
        key,
        name: `${title(dye)} ${shapeDef.name}`,
        color,
        style: "plank",
        shape: shapeDef.shape,
        hardness: shapeDef.hardness,
        solid: shapeDef.solid !== false,
        opaque: shapeDef.opaque !== false,
        category: "furniture",
        stack: 16,
        glyph: "🪑",
      });
      addRecipe(
        key,
        `${title(dye)} ${shapeDef.name}`,
        key,
        [{ item: "plank", count: 2 }, { item: "stick", count: 1 }],
        "furniture"
      );
    }
  }

  // —— Metal / tech blocks ——
  for (let i = 0; i < 48; i++) {
    const key = `alloy_${i}`;
    addBlock({
      key,
      name: `Alloy ${i + 1}`,
      color: shadeHex(0x6a7080, (i - 24) * 4),
      style: "metal",
      hardness: 1.6 + (i % 6) * 0.05,
      category: "walls",
      glyph: "▦",
    });
    addRecipe(key, `Alloy ${i + 1}`, key, [{ item: "iron", count: 1 }, { item: "coal", count: 1 }], "walls");
  }

  // —— Crystal / lucky glow cubes ——
  for (let i = 0; i < 32; i++) {
    const key = `glowcube_${i}`;
    const colors = [0x40e0ff, 0xff60a0, 0xa0ff40, 0xffc040, 0x8060ff, 0xffffff];
    addBlock({
      key,
      name: `Glowcube ${i + 1}`,
      color: colors[i % colors.length],
      style: "crystal",
      hardness: 0.5,
      opaque: false,
      category: "walls",
      glyph: "✦",
    });
  }

  // —— Extra biome rock / soil shades to push past 2k unique placeables ——
  const biomeExtras = [
    ["tundra", 0xb8c4d0, "snow"],
    ["savanna", 0xb89050, "sand"],
    ["swamp", 0x3a4a28, "dirt"],
    ["volcanic", 0x3a2828, "ash"],
    ["coral", 0xe08090, "stone"],
    ["fungal", 0x6a4080, "dirt"],
    ["salt", 0xe8e4d8, "stone"],
    ["peat", 0x3a2a18, "dirt"],
  ];
  for (const [name, color, style] of biomeExtras) {
    for (let v = 0; v < 32; v++) {
      const key = `${name}_${v}`;
      addBlock({
        key,
        name: `${title(name)} ${v + 1}`,
        color: shadeHex(color, (v - 12) * 5),
        style,
        hardness: 0.4 + (v % 5) * 0.08,
        category: "terrain",
        glyph: "◼",
      });
    }
  }

  return { blocks, items, recipes, nextId: id };
}

/** IDs useful for worldgen biomes (filled after expand). */
export function catalogKeysByPrefix(BLOCKS, prefix) {
  return Object.values(BLOCKS)
    .filter((b) => b.key?.startsWith(prefix))
    .map((b) => b.id);
}
