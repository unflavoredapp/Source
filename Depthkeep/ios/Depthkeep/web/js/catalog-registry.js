/**
 * Catalog expansion helpers — built on SHAPE_REGISTRY + MATERIAL_REGISTRY.
 * Shape geometry is defined once; material/variant combos are data only.
 */

export {
  MATERIAL_REGISTRY,
  VARIANT_REGISTRY,
  ENVIRONMENTAL_STATES,
  MATERIALS,
  VARIANTS,
  getMaterial,
  getVariant,
  resolveColor,
  materialPalette,
  variantsForMaterial,
  craftNeedForMaterial,
  shadeHex,
  blendHex,
} from "./material-registry.js";

export {
  SHAPE_REGISTRY,
  getShape,
  shapesByFamily,
  allRegistryShapes,
} from "./shape-registry.js";

import { shadeHex } from "./material-registry.js";

export function title(s) {
  return s.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
}

/** Terrain formations (non-mesh cubes) + environmental state overlays */
export const NATURAL_FORMATIONS = [
  { key: "limestone_formation", name: "Limestone Formation", color: 0xc4b8a0, style: "stone", hardness: 1.05 },
  { key: "stalactite_rock", name: "Stalactite Rock", color: 0xb0a890, style: "stone", hardness: 0.9 },
  { key: "stalagmite_rock", name: "Stalagmite Rock", color: 0xa89880, style: "stone", hardness: 0.9 },
  { key: "cave_crystal", name: "Cave Crystal", color: 0xa080e0, style: "crystal", hardness: 0.7, opaque: false },
  { key: "root_soil", name: "Root Soil", color: 0x5a4030, style: "dirt", hardness: 0.35 },
  { key: "frozen_dirt", name: "Frozen Dirt", color: 0x8a9aaa, style: "dirt", hardness: 0.55 },
  { key: "permafrost", name: "Permafrost", color: 0x9ab0c0, style: "snow", hardness: 0.7 },
  { key: "wet_stone", name: "Wet Stone", color: 0x4a5860, style: "stone", hardness: 1.0 },
  { key: "moss_log", name: "Moss Log", color: 0x4a6a40, style: "plank", hardness: 0.5 },
  { key: "volcanic_glass", name: "Volcanic Glass", color: 0x1a0a18, style: "glass", hardness: 1.4, opaque: false },
  { key: "lava_crust", name: "Lava Crust", color: 0x3a2020, style: "ash", hardness: 1.1 },
  { key: "coral_block", name: "Coral", color: 0xe08090, style: "stone", hardness: 0.6 },
  { key: "salt_formation", name: "Salt Formation", color: 0xe8e4d8, style: "stone", hardness: 0.45 },
  { key: "fossil_block", name: "Fossil Block", color: 0x8a7a60, style: "stone", hardness: 1.0 },
  { key: "ruin_stone", name: "Ancient Ruin Stone", color: 0x7a7060, style: "cracked", hardness: 1.15 },
  { key: "cave_mushroom", name: "Cave Mushroom Block", color: 0x6a4080, style: "dirt", hardness: 0.3 },
];

/** Vegetation species — all reuse SHAPE_REGISTRY tree/bush templates via shape key */
const TREE_SPECIES = [
  "oak", "pine", "birch", "cedar", "maple", "willow", "ash", "elm", "spruce", "fir",
  "redwood", "cypress", "baobab", "acacia", "palm", "mangrove", "ebony", "teak", "mahogany", "holly",
  "rowan", "yew", "beech", "poplar", "aspen", "hemlock", "larch", "juniper", "olive", "fig",
];

export const VEGETATION_SPECIES = [
  ...TREE_SPECIES.map((s) => ({
    key: `tree_${s}`,
    shape: "tree",
    name: `${title(s)} Tree`,
    color: 0x3f6b4a,
    hardness: 0.6,
    tags: ["vegetation", "tree"],
  })),
  ...Array.from({ length: 20 }, (_, i) => ({
    key: `bush_${i}`,
    shape: "bush",
    name: `Bush ${i + 1}`,
    color: shadeHex(0x4a7a40, (i - 10) * 6),
    hardness: 0.25,
    tags: ["vegetation", "bush"],
  })),
  { key: "fern", shape: "fern", name: "Fern", color: 0x3a8a48, hardness: 0.15, tags: ["vegetation"] },
  { key: "reed", shape: "reed", name: "Reed", color: 0x6a8a40, hardness: 0.15, tags: ["vegetation"] },
  { key: "tall_grass", shape: "tall_grass", name: "Tall Grass", color: 0x6a9848, hardness: 0.1, tags: ["vegetation"] },
  { key: "vine", shape: "vine", name: "Vine", color: 0x2f6a38, hardness: 0.15, tags: ["vegetation"] },
  { key: "hanging_root", shape: "hanging_root", name: "Hanging Root", color: 0x6a4a28, hardness: 0.2, tags: ["vegetation"] },
  { key: "fallen_tree", shape: "fallen_tree", name: "Fallen Tree", color: 0x6a4a28, hardness: 0.55, tags: ["vegetation"] },
  { key: "tree_stump", shape: "tree_stump", name: "Tree Stump", color: 0x6a4a28, hardness: 0.5, tags: ["vegetation"] },
  { key: "mushroom_cap", shape: "mushroom_cap", name: "Mushroom", color: 0xc85040, hardness: 0.2, tags: ["vegetation"] },
  { key: "flower_patch", shape: "flower_patch", name: "Flower Patch", color: 0xd46080, hardness: 0.1, tags: ["vegetation"] },
  { key: "dead_branch", shape: "dead_branch", name: "Dead Branch", color: 0x5a4838, hardness: 0.2, tags: ["vegetation"] },
  { key: "cattail", shape: "cattail", name: "Cattail", color: 0x6a7840, hardness: 0.15, tags: ["vegetation"] },
  { key: "lily_pad", shape: "lily_pad", name: "Lily Pad", color: 0x3a7a40, hardness: 0.1, tags: ["vegetation"] },
  { key: "driftwood", shape: "driftwood", name: "Driftwood", color: 0x8a7860, hardness: 0.35, tags: ["vegetation"] },
  { key: "pine_needles", shape: "pine_needles", name: "Pine Needles", color: 0x3a5a30, hardness: 0.1, tags: ["vegetation"] },
  { key: "hanging_moss", shape: "hanging_moss", name: "Hanging Moss", color: 0x4a7a48, hardness: 0.12, tags: ["vegetation"] },
];

/** Families that expand via shape × material × variant (mesh placeables) */
export const MESH_FAMILIES = [
  "underground",
  "survival",
  "industrial",
  "architecture",
  "decor",
  "electrical",
  "structural",
  "furniture",
];
