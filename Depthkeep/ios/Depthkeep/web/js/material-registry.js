/**
 * MATERIAL_REGISTRY — shared material definitions for Depthkeep placeables.
 * One material entry tints any shape; variants are shade/tint overlays, not new meshes.
 */

export const MATERIAL_REGISTRY = {
  oak: { key: "oak", name: "Oak", color: 0x8a6238, dark: 0x3a2a1c, style: "plank", tags: ["wood"] },
  pine: { key: "pine", name: "Pine", color: 0x9a7840, dark: 0x4a3820, style: "plank", tags: ["wood"] },
  birch: { key: "birch", name: "Birch", color: 0xc8b898, dark: 0x6a5a48, style: "plank", tags: ["wood"] },
  cedar: { key: "cedar", name: "Cedar", color: 0x8a4a28, dark: 0x4a2818, style: "plank", tags: ["wood"] },
  iron: { key: "iron", name: "Iron", color: 0x8a9098, dark: 0x3a3a40, style: "metal", tags: ["metal"] },
  steel: { key: "steel", name: "Steel", color: 0x5a6068, dark: 0x2a2e34, style: "metal", tags: ["metal"] },
  copper: { key: "copper", name: "Copper", color: 0xb86838, dark: 0x5a3018, style: "metal", tags: ["metal"] },
  bronze: { key: "bronze", name: "Bronze", color: 0x8a6a3a, dark: 0x4a3818, style: "metal", tags: ["metal"] },
  granite: { key: "granite", name: "Granite", color: 0x8a6a5a, dark: 0x4a3a32, style: "stone", tags: ["stone"] },
  limestone: { key: "limestone", name: "Limestone", color: 0xc4b8a0, dark: 0x6a6458, style: "stone", tags: ["stone"] },
  marble: { key: "marble", name: "Marble", color: 0xe0d8d0, dark: 0x7a7470, style: "marble", tags: ["stone"] },
  slate: { key: "slate", name: "Slate", color: 0x4a5058, dark: 0x22262c, style: "stone", tags: ["stone"] },
  concrete: { key: "concrete", name: "Concrete", color: 0x8a8884, dark: 0x404040, style: "stone", tags: ["stone", "industrial"] },
  mud: { key: "mud", name: "Mud", color: 0x4a3a28, dark: 0x2a1a10, style: "dirt", tags: ["earth"] },
  thatch: { key: "thatch", name: "Thatch", color: 0xb89848, dark: 0x5a4820, style: "plank", tags: ["organic"] },
  canvas: { key: "canvas", name: "Canvas", color: 0xc8b890, dark: 0x6a5a40, style: "plaster", tags: ["fabric"] },
  brick: { key: "brick", name: "Brick", color: 0xa85840, dark: 0x4a2818, style: "brick", tags: ["stone"] },
  clay: { key: "clay", name: "Clay", color: 0x8a6a58, dark: 0x4a3a30, style: "dirt", tags: ["earth"] },
  stone: { key: "stone", name: "Stone", color: 0x7a766e, dark: 0x3a3834, style: "stone", tags: ["stone"] },
};

export const VARIANT_REGISTRY = {
  plain: { key: "plain", name: "", shade: 0 },
  weathered: { key: "weathered", name: "Weathered", shade: -18 },
  cracked: { key: "cracked", name: "Cracked", shade: -10 },
  mossy: { key: "mossy", name: "Mossy", shade: 8, tint: 0x2a4a20 },
  burnt: { key: "burnt", name: "Burnt", shade: -28 },
  reinforced: { key: "reinforced", name: "Reinforced", shade: 6 },
  ornate: { key: "ornate", name: "Ornate", shade: 14 },
};

export const ENVIRONMENTAL_STATES = [
  "wet",
  "frozen",
  "mossy",
  "cracked",
  "weathered",
  "burnt",
  "overgrown",
  "moldy",
  "dusty",
  "ancient",
];

export function shadeHex(hex, t) {
  const r = Math.min(255, Math.max(0, ((hex >> 16) & 255) + t));
  const g = Math.min(255, Math.max(0, ((hex >> 8) & 255) + t));
  const b = Math.min(255, Math.max(0, (hex & 255) + t));
  return (r << 16) | (g << 8) | b;
}

export function blendHex(a, b, t) {
  const ar = (a >> 16) & 255;
  const ag = (a >> 8) & 255;
  const ab = a & 255;
  const br = (b >> 16) & 255;
  const bg = (b >> 8) & 255;
  const bb = b & 255;
  return (
    (Math.round(ar + (br - ar) * t) << 16) |
    (Math.round(ag + (bg - ag) * t) << 8) |
    Math.round(ab + (bb - ab) * t)
  );
}

export function getMaterial(key) {
  return MATERIAL_REGISTRY[key] || null;
}

export function getVariant(key) {
  return VARIANT_REGISTRY[key] || VARIANT_REGISTRY.plain;
}

/** Resolve display color for a material + optional variant overlay. */
export function resolveColor(materialKey, variantKey = "plain", fallback = 0x8a6238) {
  const mat = getMaterial(materialKey);
  const v = getVariant(variantKey);
  let color = mat?.color ?? fallback;
  color = shadeHex(color, v.shade || 0);
  if (v.tint) color = blendHex(color, v.tint, 0.35);
  return color;
}

/** Palette roles used by SHAPE_REGISTRY parts — all derived from one material color. */
export function materialPalette(color, materialKey = null) {
  const mat = materialKey ? getMaterial(materialKey) : null;
  const primary = color ?? mat?.color ?? 0x8a6238;
  const dark = mat?.dark ?? shadeHex(primary, -40);
  return {
    primary,
    secondary: dark,
    accent: shadeHex(primary, 20),
    metal: mat?.tags?.includes("metal") ? primary : 0x6a6a6a,
    cloth: 0x6b3a4a,
    emissive: 0xffc56e,
    emissiveColor: 0xffa040,
    glow: 0x2a8a40,
    water: 0x3a6a8a,
    leaf: shadeHex(primary, 10),
  };
}

export function variantsForMaterial(materialKey) {
  const mat = getMaterial(materialKey);
  const tags = mat?.tags || [];
  if (tags.includes("wood") || tags.includes("fabric") || tags.includes("organic")) {
    return ["plain", "weathered", "burnt", "reinforced"].map(getVariant);
  }
  if (tags.includes("metal") || tags.includes("industrial")) {
    return ["plain", "weathered", "reinforced"].map(getVariant);
  }
  if (tags.includes("stone") || tags.includes("earth")) {
    return ["plain", "weathered", "cracked", "mossy", "ornate"].map(getVariant);
  }
  return ["plain", "weathered", "burnt"].map(getVariant);
}

export function craftNeedForMaterial(materialKey, shapeTags = []) {
  const mat = getMaterial(materialKey);
  const tags = mat?.tags || [];
  if (tags.includes("metal")) return [{ item: "iron", count: 2 }, { item: "coal", count: 1 }];
  if (tags.includes("stone")) return [{ item: "stone", count: 2 }, { item: "coal", count: 1 }];
  if (tags.includes("fabric") || tags.includes("organic")) return [{ item: "plank", count: 1 }, { item: "stick", count: 2 }];
  if (shapeTags.includes("industrial")) return [{ item: "iron", count: 3 }, { item: "coal", count: 2 }];
  return [{ item: "plank", count: 2 }, { item: "stick", count: 1 }];
}

/** Flat list for catalog expand (compat with older MATERIALS array usage). */
export const MATERIALS = Object.values(MATERIAL_REGISTRY);
export const VARIANTS = Object.values(VARIANT_REGISTRY);
