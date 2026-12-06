import { expandCatalog } from "./catalog.js";

export const AIR = 0;

/** @typedef {{ id:number, key:string, name:string, color:number, solid?:boolean, opaque?:boolean, hardness:number, drops:string|null, dropCount:number, shape?:string, style?:string, category?:string }} BlockDef */

/** @type {Record<number, BlockDef>} */
export const BLOCKS = {
  // Terrain
  1: { id: 1, key: "grass", name: "Turf", color: 0x4f7a45, solid: true, opaque: true, hardness: 0.35, drops: "dirt", dropCount: 1, category: "terrain", style: "grass" },
  2: { id: 2, key: "dirt", name: "Dirt", color: 0x6b4a2e, solid: true, opaque: true, hardness: 0.3, drops: "dirt", dropCount: 1, category: "terrain", style: "dirt" },
  3: { id: 3, key: "stone", name: "Stone", color: 0x6e6a66, solid: true, opaque: true, hardness: 1.0, drops: "stone", dropCount: 1, category: "terrain", style: "stone" },
  4: { id: 4, key: "wood", name: "Wood", color: 0x8a5a32, solid: true, opaque: true, hardness: 0.55, drops: "wood", dropCount: 1, category: "terrain", style: "plank" },
  5: { id: 5, key: "leaves", name: "Leaves", color: 0x3d6b3a, solid: true, opaque: true, hardness: 0.15, drops: null, dropCount: 0, category: "terrain", style: "leaves" },
  6: { id: 6, key: "coal", name: "Coal Ore", color: 0x2f2f2f, solid: true, opaque: true, hardness: 1.2, drops: "coal", dropCount: 1, category: "terrain", style: "ore" },
  7: { id: 7, key: "iron", name: "Iron Ore", color: 0x8d7355, solid: true, opaque: true, hardness: 1.6, drops: "iron", dropCount: 1, category: "terrain", style: "ore" },
  8: { id: 8, key: "gold", name: "Gold Ore", color: 0xb8963b, solid: true, opaque: true, hardness: 1.9, drops: "gold", dropCount: 1, category: "terrain", style: "ore" },
  9: { id: 9, key: "brick", name: "Keep Brick", color: 0x8b4e3a, solid: true, opaque: true, hardness: 1.4, drops: "brick", dropCount: 1, category: "walls", style: "brick" },
  10: { id: 10, key: "plank", name: "Planks", color: 0xa8733d, solid: true, opaque: true, hardness: 0.5, drops: "plank", dropCount: 1, category: "walls", style: "plank" },
  11: { id: 11, key: "bedrock", name: "Bedrock", color: 0x22201e, solid: true, opaque: true, hardness: 99, drops: null, dropCount: 0, category: "terrain", style: "stone" },

  // Interior walls & finishes
  12: { id: 12, key: "plaster", name: "Plaster Wall", color: 0xd8cbb5, solid: true, opaque: true, hardness: 0.7, drops: "plaster", dropCount: 1, category: "walls", style: "plaster" },
  13: { id: 13, key: "wood_panel", name: "Wood Panel", color: 0x7a4e2e, solid: true, opaque: true, hardness: 0.6, drops: "wood_panel", dropCount: 1, category: "walls", style: "plank" },
  14: { id: 14, key: "stone_tile", name: "Stone Tile", color: 0x8a8680, solid: true, opaque: true, hardness: 1.1, drops: "stone_tile", dropCount: 1, category: "walls", style: "stone_tile" },
  15: { id: 15, key: "marble", name: "Marble", color: 0xe8e2d6, solid: true, opaque: true, hardness: 1.3, drops: "marble", dropCount: 1, category: "walls", style: "marble" },
  16: { id: 16, key: "glass", name: "Glass Pane", color: 0x9ec9d4, solid: true, opaque: false, hardness: 0.25, drops: "glass", dropCount: 1, category: "walls", style: "glass" },
  17: { id: 17, key: "wallpaper_rose", name: "Rose Wallpaper", color: 0xb87a7a, solid: true, opaque: true, hardness: 0.45, drops: "wallpaper_rose", dropCount: 1, category: "walls", style: "wallpaper" },
  18: { id: 18, key: "wallpaper_sage", name: "Sage Wallpaper", color: 0x7f9478, solid: true, opaque: true, hardness: 0.45, drops: "wallpaper_sage", dropCount: 1, category: "walls", style: "wallpaper" },
  19: { id: 19, key: "half_timber", name: "Half-Timber", color: 0xc4b49a, solid: true, opaque: true, hardness: 0.75, drops: "half_timber", dropCount: 1, category: "walls", style: "half_timber" },
  20: { id: 20, key: "castle_trim", name: "Castle Trim", color: 0x5c564e, solid: true, opaque: true, hardness: 1.2, drops: "castle_trim", dropCount: 1, category: "walls", style: "castle" },

  // Furniture & decor (custom meshes)
  21: { id: 21, key: "chair", name: "Chair", color: 0x8b5a2b, solid: true, opaque: false, hardness: 0.4, drops: "chair", dropCount: 1, shape: "chair", category: "furniture" },
  22: { id: 22, key: "table", name: "Table", color: 0x6e4524, solid: true, opaque: false, hardness: 0.5, drops: "table", dropCount: 1, shape: "table", category: "furniture" },
  23: { id: 23, key: "bed", name: "Bed", color: 0x6b3a4a, solid: true, opaque: false, hardness: 0.55, drops: "bed", dropCount: 1, shape: "bed", category: "furniture" },
  24: { id: 24, key: "chest", name: "Chest", color: 0x9a6a2e, solid: true, opaque: false, hardness: 0.7, drops: "chest", dropCount: 1, shape: "chest", category: "furniture" },
  25: { id: 25, key: "bookshelf", name: "Bookshelf", color: 0x6a4428, solid: true, opaque: false, hardness: 0.65, drops: "bookshelf", dropCount: 1, shape: "bookshelf", category: "furniture" },
  26: { id: 26, key: "sofa", name: "Sofa", color: 0x4a5e72, solid: true, opaque: false, hardness: 0.55, drops: "sofa", dropCount: 1, shape: "sofa", category: "furniture" },
  27: { id: 27, key: "cabinet", name: "Cabinet", color: 0x5c3b22, solid: true, opaque: false, hardness: 0.6, drops: "cabinet", dropCount: 1, shape: "cabinet", category: "furniture" },
  28: { id: 28, key: "throne", name: "Throne", color: 0x8a6b2e, solid: true, opaque: false, hardness: 0.9, drops: "throne", dropCount: 1, shape: "throne", category: "furniture" },
  29: { id: 29, key: "carpet_red", name: "Red Carpet", color: 0x8e2f2f, solid: false, opaque: false, hardness: 0.2, drops: "carpet_red", dropCount: 1, shape: "carpet", category: "furniture" },
  30: { id: 30, key: "carpet_blue", name: "Blue Carpet", color: 0x2f4f8e, solid: false, opaque: false, hardness: 0.2, drops: "carpet_blue", dropCount: 1, shape: "carpet", category: "furniture" },
  31: { id: 31, key: "lantern", name: "Lantern", color: 0xd4a35c, solid: false, opaque: false, hardness: 0.25, drops: "lantern", dropCount: 1, shape: "lantern", category: "furniture" },
  32: { id: 32, key: "plant_pot", name: "Plant Pot", color: 0x7a4a32, solid: true, opaque: false, hardness: 0.3, drops: "plant_pot", dropCount: 1, shape: "plant", category: "furniture" },
  33: { id: 33, key: "barrel", name: "Barrel", color: 0x6b4a28, solid: true, opaque: false, hardness: 0.55, drops: "barrel", dropCount: 1, shape: "barrel", category: "furniture" },
  34: { id: 34, key: "stove", name: "Stove", color: 0x3a3a3a, solid: true, opaque: false, hardness: 0.85, drops: "stove", dropCount: 1, shape: "stove", category: "furniture" },
  35: { id: 35, key: "desk", name: "Writing Desk", color: 0x5a3a22, solid: true, opaque: false, hardness: 0.55, drops: "desk", dropCount: 1, shape: "desk", category: "furniture" },
  36: { id: 36, key: "stool", name: "Stool", color: 0x7a5230, solid: true, opaque: false, hardness: 0.35, drops: "stool", dropCount: 1, shape: "stool", category: "furniture" },
  37: { id: 37, key: "curtain", name: "Curtain", color: 0x6a2f4a, solid: false, opaque: false, hardness: 0.2, drops: "curtain", dropCount: 1, shape: "curtain", category: "furniture" },
  38: { id: 38, key: "window_frame", name: "Window", color: 0x9eb8c4, solid: true, opaque: false, hardness: 0.4, drops: "window_frame", dropCount: 1, shape: "window", category: "furniture" },
  39: { id: 39, key: "door", name: "Door", color: 0x6b3f1f, solid: false, opaque: false, hardness: 0.55, drops: "door", dropCount: 1, shape: "door", category: "furniture" },
  40: { id: 40, key: "banner", name: "Banner", color: 0xa83828, solid: false, opaque: false, hardness: 0.25, drops: "banner", dropCount: 1, shape: "banner", category: "furniture" },
  41: { id: 41, key: "carpet_gold", name: "Gold Runner", color: 0xb8963b, solid: false, opaque: false, hardness: 0.2, drops: "carpet_gold", dropCount: 1, shape: "carpet", category: "furniture" },
  42: { id: 42, key: "crate", name: "Crate", color: 0x8a6238, solid: true, opaque: false, hardness: 0.45, drops: "crate", dropCount: 1, shape: "crate", category: "furniture" },
  43: { id: 43, key: "loot", name: "Lucky Loot Block", color: 0xd4a017, solid: true, opaque: false, hardness: 0.35, drops: null, dropCount: 0, shape: "loot", category: "furniture", loot: true },
};

export const ITEMS = {
  dirt: { key: "dirt", name: "Dirt", glyph: "🟫", place: 2, stack: 64, category: "terrain" },
  stone: { key: "stone", name: "Stone", glyph: "🪨", place: 3, stack: 64, category: "terrain" },
  wood: { key: "wood", name: "Wood", glyph: "🪵", place: 4, stack: 64, category: "terrain" },
  coal: { key: "coal", name: "Coal", glyph: "⬤", place: null, stack: 64, category: "terrain" },
  iron: { key: "iron", name: "Iron", glyph: "⬜", place: null, stack: 64, category: "terrain" },
  gold: { key: "gold", name: "Gold", glyph: "✦", place: null, stack: 64, category: "terrain" },
  brick: { key: "brick", name: "Brick", glyph: "🧱", place: 9, stack: 64, category: "walls" },
  plank: { key: "plank", name: "Planks", glyph: "▤", place: 10, stack: 64, category: "walls" },
  stick: { key: "stick", name: "Stick", glyph: "/", place: null, stack: 64, category: "tools" },
  plaster: { key: "plaster", name: "Plaster", glyph: "⬜", place: 12, stack: 64, category: "walls" },
  wood_panel: { key: "wood_panel", name: "Wood Panel", glyph: "▥", place: 13, stack: 64, category: "walls" },
  stone_tile: { key: "stone_tile", name: "Stone Tile", glyph: "▢", place: 14, stack: 64, category: "walls" },
  marble: { key: "marble", name: "Marble", glyph: "◇", place: 15, stack: 64, category: "walls" },
  glass: { key: "glass", name: "Glass", glyph: "⬚", place: 16, stack: 64, category: "walls" },
  wallpaper_rose: { key: "wallpaper_rose", name: "Rose Paper", glyph: "▤", place: 17, stack: 64, category: "walls" },
  wallpaper_sage: { key: "wallpaper_sage", name: "Sage Paper", glyph: "▤", place: 18, stack: 64, category: "walls" },
  half_timber: { key: "half_timber", name: "Half-Timber", glyph: "▦", place: 19, stack: 64, category: "walls" },
  castle_trim: { key: "castle_trim", name: "Castle Trim", glyph: "▣", place: 20, stack: 64, category: "walls" },
  chair: { key: "chair", name: "Chair", glyph: "🪑", place: 21, stack: 16, category: "furniture" },
  table: { key: "table", name: "Table", glyph: "🪵", place: 22, stack: 16, category: "furniture" },
  bed: { key: "bed", name: "Bed", glyph: "🛏", place: 23, stack: 8, category: "furniture" },
  chest: { key: "chest", name: "Chest", glyph: "📦", place: 24, stack: 8, category: "furniture" },
  bookshelf: { key: "bookshelf", name: "Bookshelf", glyph: "📚", place: 25, stack: 8, category: "furniture" },
  sofa: { key: "sofa", name: "Sofa", glyph: "🛋", place: 26, stack: 8, category: "furniture" },
  cabinet: { key: "cabinet", name: "Cabinet", glyph: "🗄", place: 27, stack: 8, category: "furniture" },
  throne: { key: "throne", name: "Throne", glyph: "👑", place: 28, stack: 4, category: "furniture" },
  carpet_red: { key: "carpet_red", name: "Red Carpet", glyph: "🟥", place: 29, stack: 32, category: "furniture" },
  carpet_blue: { key: "carpet_blue", name: "Blue Carpet", glyph: "🟦", place: 30, stack: 32, category: "furniture" },
  carpet_gold: { key: "carpet_gold", name: "Gold Runner", glyph: "🟨", place: 41, stack: 32, category: "furniture" },
  lantern: { key: "lantern", name: "Lantern", glyph: "🏮", place: 31, stack: 16, category: "furniture" },
  plant_pot: { key: "plant_pot", name: "Plant Pot", glyph: "🪴", place: 32, stack: 16, category: "furniture" },
  barrel: { key: "barrel", name: "Barrel", glyph: "🛢", place: 33, stack: 16, category: "furniture" },
  stove: { key: "stove", name: "Stove", glyph: "♨", place: 34, stack: 4, category: "furniture" },
  desk: { key: "desk", name: "Desk", glyph: "🖥", place: 35, stack: 8, category: "furniture" },
  stool: { key: "stool", name: "Stool", glyph: "▪", place: 36, stack: 16, category: "furniture" },
  curtain: { key: "curtain", name: "Curtain", glyph: "🎀", place: 37, stack: 16, category: "furniture" },
  window_frame: { key: "window_frame", name: "Window", glyph: "🪟", place: 38, stack: 16, category: "furniture" },
  door: { key: "door", name: "Door", glyph: "🚪", place: 39, stack: 8, category: "furniture" },
  banner: { key: "banner", name: "Banner", glyph: "🏴", place: 40, stack: 16, category: "furniture" },
  crate: { key: "crate", name: "Crate", glyph: "☐", place: 42, stack: 16, category: "furniture" },
  loot: { key: "loot", name: "Lucky Loot", glyph: "✦", place: 43, stack: 16, category: "furniture" },
  pick_wood: { key: "pick_wood", name: "Wood Pick", glyph: "⛏", tool: "pick", power: 1.0, place: null, stack: 1, category: "tools", view: "pick", icon: "pick", tier: 0 },
  pick_stone: { key: "pick_stone", name: "Stone Pick", glyph: "⛏", tool: "pick", power: 1.6, place: null, stack: 1, category: "tools", view: "pick", icon: "pick", tier: 1 },
  pick_iron: { key: "pick_iron", name: "Iron Pick", glyph: "⛏", tool: "pick", power: 2.3, place: null, stack: 1, category: "tools", view: "pick", icon: "pick", tier: 2 },
  pick_gold: { key: "pick_gold", name: "Gold Pick", glyph: "⛏", tool: "pick", power: 2.9, place: null, stack: 1, category: "tools", view: "pick", icon: "pick", tier: 3 },
  pick_bloodstone: { key: "pick_bloodstone", name: "BloodStone PickAxe", glyph: "⛏", tool: "pick", power: 4.2, place: null, stack: 1, category: "tools", view: "pick_blood", icon: "pick", tier: 4 },
  axe: { key: "axe", name: "Steel Axe", glyph: "🪓", tool: "axe", power: 1.4, place: null, stack: 1, category: "tools", view: "axe", icon: "axe", tier: 2 },
  axe_bloodstone: { key: "axe_bloodstone", name: "BloodStone Axe", glyph: "🪓", tool: "axe", power: 3.2, place: null, stack: 1, category: "tools", view: "axe_blood", icon: "axe", tier: 4 },
  compass: { key: "compass", name: "Compass", glyph: "◎", tool: null, power: 0, place: null, stack: 1, category: "tools", view: "compass", icon: "compass" },
  sword_wood: { key: "sword_wood", name: "Wood Blade", glyph: "⚔", tool: "sword", power: 1.2, place: null, stack: 1, category: "tools", view: "pick", icon: "knife", tier: 0 },
  sword_iron: { key: "sword_iron", name: "Iron Blade", glyph: "⚔", tool: "sword", power: 2.0, place: null, stack: 1, category: "tools", view: "pick", icon: "knife", tier: 2 },
  sword_bloodstone: { key: "sword_bloodstone", name: "BloodStone Blade", glyph: "⚔", tool: "sword", power: 3.6, place: null, stack: 1, category: "tools", view: "pick", icon: "knife", tier: 4 },
  // Firearms ladder
  pistol: { key: "pistol", name: "Pistol", glyph: "🔫", tool: "gun", power: 12, place: null, stack: 1, category: "tools", view: "pistol", clip: 12, fireRate: 0.28, ammoItem: "ammo", icon: "pistol" },
  shotgun: { key: "shotgun", name: "Shotgun", glyph: "︻", tool: "gun", power: 9, pellets: 6, place: null, stack: 1, category: "tools", view: "shotgun", clip: 6, fireRate: 0.75, ammoItem: "ammo", icon: "rifle" },
  rifle: { key: "rifle", name: "Assault Rifle", glyph: "︻", tool: "gun", power: 18, place: null, stack: 1, category: "tools", view: "rifle", clip: 30, fireRate: 0.11, ammoItem: "ammo", icon: "rifle" },
  smg: { key: "smg", name: "SMG", glyph: "⌁", tool: "gun", power: 10, place: null, stack: 1, category: "tools", view: "smg", clip: 40, fireRate: 0.07, ammoItem: "ammo", icon: "pistol" },
  lmg: { key: "lmg", name: "LMG", glyph: "☷", tool: "gun", power: 16, place: null, stack: 1, category: "tools", view: "lmg", clip: 80, fireRate: 0.09, ammoItem: "ammo", icon: "rifle" },
  bolt_rifle: { key: "bolt_rifle", name: "Combat Rifle", glyph: "┊", tool: "gun", power: 34, place: null, stack: 1, category: "tools", view: "rifle", clip: 8, fireRate: 0.55, ammoItem: "ammo", icon: "rifle" },
  laser_rifle: { key: "laser_rifle", name: "Laser Assault Rifle", glyph: "⧫", tool: "gun", power: 28, place: null, stack: 1, category: "tools", view: "laser", clip: 50, fireRate: 0.1, ammoItem: "ammo", icon: "rifle" },
  // Explosives
  grenade: { key: "grenade", name: "Grenade", glyph: "◎", tool: "explosive", power: 55, place: null, stack: 16, category: "tools", view: "grenade", icon: "grenade" },
  c4: { key: "c4", name: "C4", glyph: "▤", tool: "explosive", power: 90, place: null, stack: 8, category: "tools", view: "block", icon: "grenade" },
  ammo: { key: "ammo", name: "Ammo", glyph: "▮", place: null, stack: 999, category: "tools" },
  bloodstone: { key: "bloodstone", name: "Bloodstone", glyph: "♦", place: null, stack: 64, category: "terrain" },
  torch: { key: "torch", name: "Torch Kit", glyph: "🔥", place: 31, stack: 16, category: "tools", view: "block" },
  // Blueprint tokens — craft unlocks a progressive construction project
  bp_bunker: { key: "bp_bunker", name: "Bunker Blueprint", glyph: "▤", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_camp: { key: "bp_camp", name: "Camp Blueprint", glyph: "⛺", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_keep_wing: { key: "bp_keep_wing", name: "Keep Wing Blueprint", glyph: "⌂", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_shelter: { key: "bp_shelter", name: "Shelter Blueprint", glyph: "▣", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_workshop: { key: "bp_workshop", name: "Workshop Blueprint", glyph: "⚒", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_power: { key: "bp_power", name: "Power Bay Blueprint", glyph: "⚡", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_storage: { key: "bp_storage", name: "Storage Vault Blueprint", glyph: "▣", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_defense: { key: "bp_defense", name: "Bastion Blueprint", glyph: "♜", place: null, stack: 8, category: "tools", family: "blueprint" },
  bp_furnished_base: { key: "bp_furnished_base", name: "Furnished Base Blueprint", glyph: "⌂", place: null, stack: 8, category: "tools", family: "blueprint" },
};

function R(id, name, out, need, category, extra = {}) {
  return { id, name, out, need, category, ...extra };
}

export const RECIPES = [
  // Tools / basics
  R("plank", "Planks x4", { item: "plank", count: 4 }, [{ item: "wood", count: 1 }], "tools"),
  R("stick", "Sticks x4", { item: "stick", count: 4 }, [{ item: "plank", count: 2 }], "tools"),
  R("brick", "Keep Brick x2", { item: "brick", count: 2 }, [{ item: "stone", count: 2 }, { item: "coal", count: 1 }], "walls"),
  R("pick_wood", "Wood Pick", { item: "pick_wood", count: 1 }, [{ item: "plank", count: 3 }, { item: "stick", count: 2 }], "tools"),
  R("pick_stone", "Stone Pick", { item: "pick_stone", count: 1 }, [{ item: "stone", count: 3 }, { item: "stick", count: 2 }], "tools"),
  R("pick_iron", "Iron Pick", { item: "pick_iron", count: 1 }, [{ item: "iron", count: 3 }, { item: "stick", count: 2 }], "tools", { station: "workbench" }),
  R("pick_gold", "Gold Pick", { item: "pick_gold", count: 1 }, [{ item: "gold", count: 3 }, { item: "stick", count: 2 }], "tools", { station: "workbench" }),
  R("pick_bloodstone", "BloodStone PickAxe", { item: "pick_bloodstone", count: 1 }, [{ item: "bloodstone", count: 5 }, { item: "iron", count: 2 }, { item: "stick", count: 2 }], "tools", { station: "anvil" }),
  R("axe", "Steel Axe", { item: "axe", count: 1 }, [{ item: "iron", count: 2 }, { item: "stick", count: 2 }], "tools", { station: "workbench" }),
  R("axe_bloodstone", "BloodStone Axe", { item: "axe_bloodstone", count: 1 }, [{ item: "bloodstone", count: 4 }, { item: "stick", count: 2 }], "tools", { station: "anvil" }),
  R("compass", "Compass", { item: "compass", count: 1 }, [{ item: "iron", count: 1 }, { item: "gold", count: 1 }], "tools", { station: "workbench" }),
  R("sword_wood", "Wood Blade", { item: "sword_wood", count: 1 }, [{ item: "plank", count: 2 }, { item: "stick", count: 1 }], "tools"),
  R("sword_iron", "Iron Blade", { item: "sword_iron", count: 1 }, [{ item: "iron", count: 2 }, { item: "stick", count: 1 }], "tools", { station: "anvil" }),
  R("sword_bloodstone", "BloodStone Blade", { item: "sword_bloodstone", count: 1 }, [{ item: "bloodstone", count: 4 }, { item: "stick", count: 1 }], "tools", { station: "anvil" }),
  R("pistol", "Pistol", { item: "pistol", count: 1 }, [{ item: "iron", count: 4 }, { item: "plank", count: 1 }], "tools", { station: "workbench" }),
  R("shotgun", "Shotgun", { item: "shotgun", count: 1 }, [{ item: "iron", count: 6 }, { item: "plank", count: 2 }], "tools", { station: "workbench" }),
  R("rifle", "Assault Rifle", { item: "rifle", count: 1 }, [{ item: "iron", count: 8 }, { item: "wood", count: 4 }], "tools", { station: "workbench" }),
  R("smg", "SMG", { item: "smg", count: 1 }, [{ item: "iron", count: 7 }, { item: "gold", count: 1 }], "tools", { station: "workbench" }),
  R("lmg", "LMG", { item: "lmg", count: 1 }, [{ item: "iron", count: 12 }, { item: "gold", count: 2 }], "tools", { station: "workbench" }),
  R("bolt_rifle", "Combat Rifle", { item: "bolt_rifle", count: 1 }, [{ item: "iron", count: 10 }, { item: "gold", count: 1 }], "tools", { station: "workbench" }),
  R("laser_rifle", "Laser Assault Rifle", { item: "laser_rifle", count: 1 }, [{ item: "iron", count: 10 }, { item: "gold", count: 3 }, { item: "bloodstone", count: 2 }], "tools", { station: "anvil" }),
  R("grenade", "Grenade x2", { item: "grenade", count: 2 }, [{ item: "iron", count: 2 }, { item: "coal", count: 2 }], "tools", { station: "workbench" }),
  R("c4", "C4", { item: "c4", count: 1 }, [{ item: "iron", count: 4 }, { item: "coal", count: 4 }, { item: "gold", count: 1 }], "tools", { station: "workbench" }),
  R("ammo", "Ammo x20", { item: "ammo", count: 20 }, [{ item: "iron", count: 1 }, { item: "coal", count: 1 }], "tools", { station: "furnace" }),
  R("torch", "Lantern", { item: "lantern", count: 1 }, [{ item: "coal", count: 1 }, { item: "stick", count: 1 }], "tools"),
  // Smelt / furnace stage
  R("smelt_brick", "Fire Brick x4", { item: "brick", count: 4 }, [{ item: "stone", count: 4 }, { item: "coal", count: 2 }], "tools", { station: "furnace" }),
  R("smelt_glass", "Glass x6", { item: "glass", count: 6 }, [{ item: "stone", count: 2 }, { item: "coal", count: 2 }], "tools", { station: "furnace" }),
  // Construction blueprints — unlock progressive build projects (see construction-projects.js)
  R("bp_bunker", "Blueprint: Underground Bunker", { item: "bp_bunker", count: 1 }, [{ item: "plank", count: 12 }, { item: "iron", count: 4 }, { item: "stone", count: 8 }], "furniture", { blueprint: true, project: "bunker" }),
  R("bp_camp", "Blueprint: Survival Camp", { item: "bp_camp", count: 1 }, [{ item: "plank", count: 8 }, { item: "stick", count: 6 }, { item: "coal", count: 2 }], "furniture", { blueprint: true, project: "camp" }),
  R("bp_keep_wing", "Blueprint: Keep Wing", { item: "bp_keep_wing", count: 1 }, [{ item: "brick", count: 16 }, { item: "plank", count: 10 }, { item: "glass", count: 4 }], "furniture", { blueprint: true, project: "keep_wing", station: "workbench" }),
  R("bp_shelter", "Blueprint: Reinforced Shelter", { item: "bp_shelter", count: 1 }, [{ item: "brick", count: 12 }, { item: "iron", count: 6 }, { item: "stone", count: 10 }], "furniture", { blueprint: true, project: "shelter" }),
  R("bp_workshop", "Blueprint: Underground Workshop", { item: "bp_workshop", count: 1 }, [{ item: "plank", count: 14 }, { item: "iron", count: 8 }, { item: "stone", count: 10 }], "furniture", { blueprint: true, project: "workshop", station: "workbench" }),
  R("bp_power", "Blueprint: Generator Bay", { item: "bp_power", count: 1 }, [{ item: "iron", count: 12 }, { item: "copper", count: 6 }, { item: "coal", count: 8 }], "furniture", { blueprint: true, project: "power", station: "workbench" }),
  R("bp_storage", "Blueprint: Storage Vault", { item: "bp_storage", count: 1 }, [{ item: "plank", count: 16 }, { item: "brick", count: 8 }, { item: "iron", count: 4 }], "furniture", { blueprint: true, project: "storage" }),
  R("bp_defense", "Blueprint: Defensive Bastion", { item: "bp_defense", count: 1 }, [{ item: "brick", count: 20 }, { item: "stone", count: 16 }, { item: "iron", count: 8 }], "furniture", { blueprint: true, project: "defense", station: "workbench" }),
  R("bp_furnished_base", "Blueprint: Furnished Base", { item: "bp_furnished_base", count: 1 }, [{ item: "brick", count: 18 }, { item: "plank", count: 16 }, { item: "glass", count: 6 }], "furniture", { blueprint: true, project: "furnished_base", station: "workbench" }),

  // Interior walls
  R("plaster", "Plaster x4", { item: "plaster", count: 4 }, [{ item: "dirt", count: 2 }, { item: "stone", count: 1 }], "walls"),
  R("wood_panel", "Wood Panel x4", { item: "wood_panel", count: 4 }, [{ item: "plank", count: 2 }], "walls"),
  R("stone_tile", "Stone Tile x4", { item: "stone_tile", count: 4 }, [{ item: "stone", count: 2 }], "walls"),
  R("marble", "Marble x2", { item: "marble", count: 2 }, [{ item: "stone", count: 2 }, { item: "gold", count: 1 }], "walls"),
  R("glass", "Glass x4", { item: "glass", count: 4 }, [{ item: "stone", count: 1 }, { item: "coal", count: 1 }], "walls"),
  R("wallpaper_rose", "Rose Paper x4", { item: "wallpaper_rose", count: 4 }, [{ item: "plank", count: 1 }, { item: "dirt", count: 1 }], "walls"),
  R("wallpaper_sage", "Sage Paper x4", { item: "wallpaper_sage", count: 4 }, [{ item: "plank", count: 1 }, { item: "leaves", count: 1 }], "walls"),
  R("half_timber", "Half-Timber x4", { item: "half_timber", count: 4 }, [{ item: "plank", count: 1 }, { item: "plaster", count: 1 }], "walls"),
  R("castle_trim", "Castle Trim x2", { item: "castle_trim", count: 2 }, [{ item: "brick", count: 1 }, { item: "stone", count: 1 }], "walls"),

  // Furniture
  R("chair", "Chair", { item: "chair", count: 1 }, [{ item: "plank", count: 3 }, { item: "stick", count: 1 }], "furniture"),
  R("stool", "Stool", { item: "stool", count: 1 }, [{ item: "plank", count: 2 }, { item: "stick", count: 1 }], "furniture"),
  R("table", "Table", { item: "table", count: 1 }, [{ item: "plank", count: 5 }, { item: "stick", count: 2 }], "furniture"),
  R("desk", "Writing Desk", { item: "desk", count: 1 }, [{ item: "plank", count: 6 }, { item: "stick", count: 2 }], "furniture"),
  R("bed", "Bed", { item: "bed", count: 1 }, [{ item: "plank", count: 4 }, { item: "wallpaper_rose", count: 2 }], "furniture"),
  R("sofa", "Sofa", { item: "sofa", count: 1 }, [{ item: "plank", count: 4 }, { item: "wallpaper_sage", count: 2 }], "furniture"),
  R("chest", "Chest", { item: "chest", count: 1 }, [{ item: "plank", count: 6 }, { item: "iron", count: 1 }], "furniture"),
  R("cabinet", "Cabinet", { item: "cabinet", count: 1 }, [{ item: "plank", count: 6 }, { item: "stick", count: 2 }], "furniture"),
  R("bookshelf", "Bookshelf", { item: "bookshelf", count: 1 }, [{ item: "plank", count: 6 }, { item: "stick", count: 2 }], "furniture"),
  R("barrel", "Barrel", { item: "barrel", count: 1 }, [{ item: "plank", count: 5 }, { item: "iron", count: 1 }], "furniture"),
  R("crate", "Crate", { item: "crate", count: 1 }, [{ item: "plank", count: 4 }], "furniture"),
  R("stove", "Stove", { item: "stove", count: 1 }, [{ item: "stone", count: 6 }, { item: "coal", count: 2 }, { item: "iron", count: 1 }], "furniture"),
  R("throne", "Throne", { item: "throne", count: 1 }, [{ item: "plank", count: 6 }, { item: "gold", count: 2 }, { item: "brick", count: 2 }], "furniture"),
  R("plant_pot", "Plant Pot", { item: "plant_pot", count: 1 }, [{ item: "dirt", count: 2 }, { item: "stone", count: 1 }], "furniture"),
  R("carpet_red", "Red Carpet x2", { item: "carpet_red", count: 2 }, [{ item: "plank", count: 1 }, { item: "dirt", count: 1 }], "furniture"),
  R("carpet_blue", "Blue Carpet x2", { item: "carpet_blue", count: 2 }, [{ item: "plank", count: 1 }, { item: "coal", count: 1 }], "furniture"),
  R("carpet_gold", "Gold Runner x2", { item: "carpet_gold", count: 2 }, [{ item: "plank", count: 1 }, { item: "gold", count: 1 }], "furniture"),
  R("curtain", "Curtain", { item: "curtain", count: 1 }, [{ item: "stick", count: 2 }, { item: "wallpaper_rose", count: 1 }], "furniture"),
  R("window_frame", "Window", { item: "window_frame", count: 1 }, [{ item: "plank", count: 2 }, { item: "glass", count: 2 }], "furniture"),
  R("door", "Door", { item: "door", count: 1 }, [{ item: "plank", count: 4 }, { item: "stick", count: 1 }], "furniture"),
  R("banner", "Banner", { item: "banner", count: 1 }, [{ item: "stick", count: 2 }, { item: "wallpaper_rose", count: 1 }], "furniture"),
  R("lantern", "Lantern", { item: "lantern", count: 1 }, [{ item: "iron", count: 1 }, { item: "coal", count: 1 }], "furniture"),
];

// Fake leaf drop for sage wallpaper recipe convenience
ITEMS.leaves = { key: "leaves", name: "Leaves", glyph: "🍃", place: null, stack: 64, category: "terrain" };
BLOCKS[5].drops = "leaves";
BLOCKS[5].dropCount = 1;

/** Expand to thousands of dyed walls, terrain, ores, furniture meshes */
export const CATALOG_STATS = expandCatalog(BLOCKS, ITEMS, RECIPES, 100);

export function blockColor(id) {
  return BLOCKS[id]?.color ?? 0x000000;
}

export function blockCount() {
  return Object.keys(BLOCKS).length;
}

export function itemCount() {
  return Object.keys(ITEMS).length;
}

export function isSolid(id) {
  return !!(BLOCKS[id]?.solid);
}

export function isOpaque(id) {
  return !!(BLOCKS[id]?.opaque);
}

export function isShaped(id) {
  return !!(BLOCKS[id]?.shape);
}

export function emptyInventory() {
  const inv = {};
  for (const key of Object.keys(ITEMS)) inv[key] = 0;
  return inv;
}
