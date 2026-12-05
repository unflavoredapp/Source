export const AIR = 0;

export const BLOCKS = {
  1: { id: 1, key: "grass", name: "Turf", color: 0x4f7a45, solid: true, hardness: 0.35, drops: "dirt", dropCount: 1 },
  2: { id: 2, key: "dirt", name: "Dirt", color: 0x6b4a2e, solid: true, hardness: 0.3, drops: "dirt", dropCount: 1 },
  3: { id: 3, key: "stone", name: "Stone", color: 0x6e6a66, solid: true, hardness: 1.0, drops: "stone", dropCount: 1 },
  4: { id: 4, key: "wood", name: "Timber", color: 0x8a5a32, solid: true, hardness: 0.55, drops: "wood", dropCount: 1 },
  5: { id: 5, key: "leaves", name: "Leaves", color: 0x3d6b3a, solid: true, hardness: 0.15, drops: null, dropCount: 0 },
  6: { id: 6, key: "coal", name: "Coal Ore", color: 0x2f2f2f, solid: true, hardness: 1.2, drops: "coal", dropCount: 1 },
  7: { id: 7, key: "iron", name: "Iron Ore", color: 0x8d7355, solid: true, hardness: 1.6, drops: "iron", dropCount: 1 },
  8: { id: 8, key: "gold", name: "Gold Ore", color: 0xb8963b, solid: true, hardness: 1.9, drops: "gold", dropCount: 1 },
  9: { id: 9, key: "brick", name: "Keep Brick", color: 0x8b4e3a, solid: true, hardness: 1.4, drops: "brick", dropCount: 1 },
  10: { id: 10, key: "plank", name: "Planks", color: 0xa8733d, solid: true, hardness: 0.5, drops: "plank", dropCount: 1 },
  11: { id: 11, key: "bedrock", name: "Bedrock", color: 0x22201e, solid: true, hardness: 99, drops: null, dropCount: 0 },
};

export const ITEMS = {
  dirt: { key: "dirt", name: "Dirt", glyph: "🟫", place: 2, stack: 64 },
  stone: { key: "stone", name: "Stone", glyph: "🪨", place: 3, stack: 64 },
  wood: { key: "wood", name: "Timber", glyph: "🪵", place: 4, stack: 64 },
  coal: { key: "coal", name: "Coal", glyph: "⬤", place: null, stack: 64 },
  iron: { key: "iron", name: "Iron", glyph: "⬜", place: null, stack: 64 },
  gold: { key: "gold", name: "Gold", glyph: "✦", place: null, stack: 64 },
  brick: { key: "brick", name: "Brick", glyph: "🧱", place: 9, stack: 64 },
  plank: { key: "plank", name: "Planks", glyph: "▤", place: 10, stack: 64 },
  stick: { key: "stick", name: "Stick", glyph: "/", place: null, stack: 64 },
  pick_wood: { key: "pick_wood", name: "Wood Pick", glyph: "⛏", tool: "pick", power: 1.0, place: null, stack: 1 },
  pick_stone: { key: "pick_stone", name: "Stone Pick", glyph: "⛏", tool: "pick", power: 1.6, place: null, stack: 1 },
  pick_iron: { key: "pick_iron", name: "Iron Pick", glyph: "⛏", tool: "pick", power: 2.3, place: null, stack: 1 },
  sword_wood: { key: "sword_wood", name: "Wood Blade", glyph: "⚔", tool: "sword", power: 1.2, place: null, stack: 1 },
  sword_iron: { key: "sword_iron", name: "Iron Blade", glyph: "⚔", tool: "sword", power: 2.0, place: null, stack: 1 },
  torch: { key: "torch", name: "Torch Kit", glyph: "🔥", place: null, stack: 16 },
};

export const RECIPES = [
  {
    id: "plank",
    name: "Planks x4",
    out: { item: "plank", count: 4 },
    need: [{ item: "wood", count: 1 }],
  },
  {
    id: "stick",
    name: "Sticks x4",
    out: { item: "stick", count: 4 },
    need: [{ item: "plank", count: 2 }],
  },
  {
    id: "brick",
    name: "Keep Brick x2",
    out: { item: "brick", count: 2 },
    need: [{ item: "stone", count: 2 }, { item: "coal", count: 1 }],
  },
  {
    id: "pick_wood",
    name: "Wood Pick",
    out: { item: "pick_wood", count: 1 },
    need: [{ item: "plank", count: 3 }, { item: "stick", count: 2 }],
  },
  {
    id: "pick_stone",
    name: "Stone Pick",
    out: { item: "pick_stone", count: 1 },
    need: [{ item: "stone", count: 3 }, { item: "stick", count: 2 }],
  },
  {
    id: "pick_iron",
    name: "Iron Pick",
    out: { item: "pick_iron", count: 1 },
    need: [{ item: "iron", count: 3 }, { item: "stick", count: 2 }],
  },
  {
    id: "sword_wood",
    name: "Wood Blade",
    out: { item: "sword_wood", count: 1 },
    need: [{ item: "plank", count: 2 }, { item: "stick", count: 1 }],
  },
  {
    id: "sword_iron",
    name: "Iron Blade",
    out: { item: "sword_iron", count: 1 },
    need: [{ item: "iron", count: 2 }, { item: "stick", count: 1 }],
  },
  {
    id: "torch",
    name: "Torch Kit",
    out: { item: "torch", count: 1 },
    need: [{ item: "coal", count: 1 }, { item: "stick", count: 1 }],
  },
];

export function blockColor(id) {
  return BLOCKS[id]?.color ?? 0x000000;
}

export function isSolid(id) {
  return !!(BLOCKS[id]?.solid);
}
