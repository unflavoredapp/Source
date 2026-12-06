/**
 * Curated material × shape × variant registry for Depthkeep 2.0 catalog.
 * Generates valid combinations (not every dye × cube), with reusable shape keys.
 */

export const MATERIALS = [
  { key: "oak", name: "Oak", color: 0x8a6238, style: "plank", tags: ["wood"] },
  { key: "pine", name: "Pine", color: 0x9a7840, style: "plank", tags: ["wood"] },
  { key: "birch", name: "Birch", color: 0xc8b898, style: "plank", tags: ["wood"] },
  { key: "cedar", name: "Cedar", color: 0x8a4a28, style: "plank", tags: ["wood"] },
  { key: "iron", name: "Iron", color: 0x8a9098, style: "metal", tags: ["metal"] },
  { key: "steel", name: "Steel", color: 0x5a6068, style: "metal", tags: ["metal"] },
  { key: "copper", name: "Copper", color: 0xb86838, style: "metal", tags: ["metal"] },
  { key: "bronze", name: "Bronze", color: 0x8a6a3a, style: "metal", tags: ["metal"] },
  { key: "granite", name: "Granite", color: 0x8a6a5a, style: "stone", tags: ["stone"] },
  { key: "limestone", name: "Limestone", color: 0xc4b8a0, style: "stone", tags: ["stone"] },
  { key: "marble", name: "Marble", color: 0xe0d8d0, style: "marble", tags: ["stone"] },
  { key: "slate", name: "Slate", color: 0x4a5058, style: "stone", tags: ["stone"] },
  { key: "concrete", name: "Concrete", color: 0x8a8884, style: "stone", tags: ["stone", "industrial"] },
  { key: "mud", name: "Mud", color: 0x4a3a28, style: "dirt", tags: ["earth"] },
  { key: "thatch", name: "Thatch", color: 0xb89848, style: "plank", tags: ["organic"] },
  { key: "canvas", name: "Canvas", color: 0xc8b890, style: "plaster", tags: ["fabric"] },
];

export const VARIANTS = [
  { key: "plain", name: "", shade: 0 },
  { key: "weathered", name: "Weathered", shade: -18 },
  { key: "cracked", name: "Cracked", shade: -10 },
  { key: "mossy", name: "Mossy", shade: 8, tint: 0x2a4a20 },
  { key: "burnt", name: "Burnt", shade: -28 },
  { key: "reinforced", name: "Reinforced", shade: 6 },
  { key: "ornate", name: "Ornate", shade: 14 },
];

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

/** Underground / bunker construction — priority family */
export const UNDERGROUND_SHAPES = [
  { shape: "timber_support", name: "Timber Support", hardness: 0.7, tags: ["wood", "support", "underground"], mats: ["oak", "pine", "cedar", "iron", "steel"] },
  { shape: "timber_brace", name: "Timber Brace", hardness: 0.65, tags: ["wood", "support", "underground"], mats: ["oak", "pine", "cedar", "iron"] },
  { shape: "stone_arch", name: "Stone Arch", hardness: 1.1, tags: ["stone", "support", "underground"], mats: ["granite", "limestone", "slate", "concrete"] },
  { shape: "reinforced_arch", name: "Reinforced Arch", hardness: 1.5, tags: ["metal", "support", "underground"], mats: ["iron", "steel", "concrete"] },
  { shape: "tunnel_wall", name: "Tunnel Wall", hardness: 1.0, solid: true, tags: ["stone", "underground"], mats: ["granite", "limestone", "concrete", "slate"] },
  { shape: "tunnel_ceiling", name: "Tunnel Ceiling", hardness: 1.0, solid: true, tags: ["stone", "underground"], mats: ["granite", "limestone", "concrete"] },
  { shape: "shaft_ladder", name: "Shaft Ladder", hardness: 0.45, solid: false, opaque: false, climb: true, tags: ["access", "underground"], mats: ["oak", "iron", "steel"] },
  { shape: "mine_ladder", name: "Mine Ladder", hardness: 0.4, solid: false, opaque: false, climb: true, tags: ["access", "underground"], mats: ["oak", "pine", "iron"] },
  { shape: "trapdoor", name: "Trapdoor", hardness: 0.5, solid: false, opaque: false, tags: ["access", "underground"], mats: ["oak", "pine", "iron", "steel"] },
  { shape: "steel_hatch", name: "Steel Hatch", hardness: 1.2, solid: false, opaque: false, tags: ["access", "underground", "metal"], mats: ["steel", "iron"] },
  { shape: "drain_grate", name: "Drain Grate", hardness: 0.55, solid: false, opaque: false, tags: ["infra", "underground"], mats: ["iron", "steel", "bronze"] },
  { shape: "ventilation_fan", name: "Ventilation Fan", hardness: 0.7, solid: false, opaque: false, interactive: "vent", tags: ["infra", "underground"], mats: ["iron", "steel", "copper"] },
  { shape: "air_duct", name: "Air Duct", hardness: 0.5, solid: false, opaque: false, tags: ["infra", "underground"], mats: ["iron", "steel", "copper"] },
  { shape: "water_pipe", name: "Water Pipe", hardness: 0.55, solid: false, opaque: false, tags: ["infra", "underground"], mats: ["iron", "copper", "bronze"] },
  { shape: "cable_conduit", name: "Cable Conduit", hardness: 0.45, solid: false, opaque: false, tags: ["infra", "electrical"], mats: ["iron", "steel", "copper"] },
  { shape: "reinforced_door", name: "Reinforced Door", hardness: 1.4, solid: false, opaque: false, tags: ["access", "underground"], mats: ["iron", "steel", "oak"] },
  { shape: "bulkhead_door", name: "Bulkhead Door", hardness: 1.8, solid: false, opaque: false, tags: ["access", "underground"], mats: ["steel", "iron"] },
  { shape: "mine_cart", name: "Mine Cart", hardness: 0.9, solid: false, opaque: false, interactive: "cart", tags: ["transport", "underground"], mats: ["iron", "steel", "oak"] },
  { shape: "rail_track", name: "Rail Track", hardness: 0.5, solid: false, opaque: false, tags: ["transport", "underground"], mats: ["iron", "steel"] },
  { shape: "support_frame", name: "Support Frame", hardness: 1.0, tags: ["support", "underground"], mats: ["oak", "iron", "steel", "concrete"] },
];

export const SURVIVAL_SHAPES = [
  { shape: "fireplace", name: "Fireplace", hardness: 0.9, interactive: "cook", tags: ["camp", "cook"], mats: ["granite", "slate", "brick"] },
  { shape: "wood_stove", name: "Wood Stove", hardness: 1.0, interactive: "cook", tags: ["camp", "cook"], mats: ["iron", "steel"] },
  { shape: "cooking_pot", name: "Cooking Pot", hardness: 0.5, solid: false, interactive: "cook", tags: ["camp", "cook"], mats: ["iron", "copper", "bronze"] },
  { shape: "grill", name: "Grill", hardness: 0.7, interactive: "cook", tags: ["camp", "cook"], mats: ["iron", "steel"] },
  { shape: "bedroll", name: "Bedroll", hardness: 0.25, solid: false, opaque: false, interactive: "sleep", tags: ["camp", "sleep"], mats: ["canvas", "thatch"] },
  { shape: "sleeping_bag", name: "Sleeping Bag", hardness: 0.25, solid: false, opaque: false, interactive: "sleep", tags: ["camp", "sleep"], mats: ["canvas"] },
  { shape: "cot", name: "Cot", hardness: 0.4, interactive: "sleep", tags: ["camp", "sleep"], mats: ["oak", "pine", "canvas"] },
  { shape: "hammock", name: "Hammock", hardness: 0.3, solid: false, opaque: false, interactive: "sleep", tags: ["camp", "sleep"], mats: ["canvas", "oak"] },
  { shape: "rucksack", name: "Rucksack", hardness: 0.3, solid: false, opaque: false, interactive: "storage", tags: ["camp", "storage"], mats: ["canvas"] },
  { shape: "supply_crate", name: "Supply Crate", hardness: 0.55, interactive: "storage", tags: ["camp", "storage"], mats: ["oak", "pine", "cedar"] },
  { shape: "food_barrel", name: "Food Barrel", hardness: 0.55, interactive: "storage", tags: ["camp", "storage"], mats: ["oak", "pine"] },
  { shape: "oil_lamp", name: "Oil Lamp", hardness: 0.25, solid: false, opaque: false, interactive: "light", tags: ["camp", "light"], mats: ["bronze", "iron", "copper"] },
  { shape: "torch_holder", name: "Torch Holder", hardness: 0.35, solid: false, opaque: false, interactive: "light", tags: ["camp", "light"], mats: ["iron", "bronze", "oak"] },
  { shape: "candle", name: "Candle", hardness: 0.15, solid: false, opaque: false, interactive: "light", tags: ["camp", "light"], mats: ["thatch"] },
  { shape: "wall_lantern", name: "Wall Lantern", hardness: 0.3, solid: false, opaque: false, interactive: "light", tags: ["camp", "light"], mats: ["iron", "bronze", "copper"] },
  { shape: "workbench", name: "Workbench", hardness: 0.7, interactive: "craft", tags: ["camp", "tools"], mats: ["oak", "pine", "cedar"] },
  { shape: "chopping_block", name: "Chopping Block", hardness: 0.6, tags: ["camp", "tools"], mats: ["oak", "cedar"] },
  { shape: "tool_rack", name: "Tool Rack", hardness: 0.45, solid: false, opaque: false, tags: ["camp", "tools"], mats: ["oak", "iron"] },
  { shape: "tent", name: "Tent", hardness: 0.35, solid: false, opaque: false, tags: ["camp"], mats: ["canvas", "thatch"] },
  { shape: "canvas_shelter", name: "Canvas Shelter", hardness: 0.35, solid: false, opaque: false, tags: ["camp"], mats: ["canvas"] },
  { shape: "firepit", name: "Firepit", hardness: 0.5, interactive: "cook", tags: ["camp", "cook"], mats: ["granite", "slate", "mud"] },
  { shape: "drying_rack", name: "Drying Rack", hardness: 0.4, solid: false, opaque: false, tags: ["camp"], mats: ["oak", "pine"] },
  { shape: "rain_barrel", name: "Rain Barrel", hardness: 0.55, interactive: "water", tags: ["camp", "utility"], mats: ["oak", "iron"] },
  { shape: "water_collector", name: "Water Collector", hardness: 0.45, solid: false, opaque: false, interactive: "water", tags: ["camp", "utility"], mats: ["copper", "iron", "canvas"] },
  { shape: "wash_basin", name: "Wash Basin", hardness: 0.45, interactive: "water", tags: ["camp", "utility"], mats: ["copper", "iron", "marble"] },
];

export const INDUSTRIAL_SHAPES = [
  { shape: "generator", name: "Generator", hardness: 1.4, interactive: "power", tags: ["industrial", "power"], mats: ["steel", "iron", "copper"] },
  { shape: "battery_bank", name: "Battery Bank", hardness: 1.0, interactive: "power", tags: ["industrial", "power"], mats: ["steel", "copper"] },
  { shape: "transformer", name: "Transformer", hardness: 1.3, interactive: "power", tags: ["industrial", "power"], mats: ["steel", "copper"] },
  { shape: "electric_motor", name: "Electric Motor", hardness: 1.1, interactive: "power", tags: ["industrial", "power"], mats: ["steel", "iron", "copper"] },
  { shape: "gear_assembly", name: "Gear Assembly", hardness: 1.0, tags: ["industrial"], mats: ["steel", "iron", "bronze"] },
  { shape: "piston", name: "Piston", hardness: 1.0, tags: ["industrial"], mats: ["steel", "iron"] },
  { shape: "hydraulic_cylinder", name: "Hydraulic Cylinder", hardness: 1.2, tags: ["industrial"], mats: ["steel", "iron"] },
  { shape: "conveyor_belt", name: "Conveyor Belt", hardness: 0.7, solid: false, opaque: false, interactive: "conveyor", tags: ["industrial", "transport"], mats: ["steel", "iron"] },
  { shape: "industrial_fan", name: "Industrial Fan", hardness: 0.8, solid: false, opaque: false, tags: ["industrial"], mats: ["steel", "iron"] },
  { shape: "pressure_gauge", name: "Pressure Gauge", hardness: 0.3, solid: false, opaque: false, tags: ["industrial"], mats: ["bronze", "copper", "steel"] },
  { shape: "control_panel", name: "Control Panel", hardness: 0.7, interactive: "panel", tags: ["industrial", "electrical"], mats: ["steel", "iron"] },
  { shape: "switchboard", name: "Switchboard", hardness: 0.8, interactive: "panel", tags: ["industrial", "electrical"], mats: ["steel", "copper"] },
  { shape: "elevator_cage", name: "Elevator Cage", hardness: 1.3, solid: false, opaque: false, interactive: "elevator", tags: ["industrial", "access"], mats: ["steel", "iron"] },
  { shape: "mining_drill", name: "Mining Drill", hardness: 1.6, interactive: "drill", tags: ["industrial", "mining"], mats: ["steel", "iron"] },
  { shape: "pump", name: "Pump", hardness: 1.0, interactive: "pump", tags: ["industrial"], mats: ["steel", "iron", "copper"] },
  { shape: "water_wheel", name: "Water Wheel", hardness: 0.9, solid: false, opaque: false, interactive: "power", tags: ["industrial", "power"], mats: ["oak", "iron"] },
  { shape: "steam_boiler", name: "Steam Boiler", hardness: 1.5, interactive: "power", tags: ["industrial", "power"], mats: ["steel", "iron"] },
  { shape: "fuel_tank", name: "Fuel Tank", hardness: 1.1, interactive: "storage", tags: ["industrial"], mats: ["steel", "iron"] },
];

export const ARCHITECTURE_SHAPES = [
  { shape: "inner_corner", name: "Inner Corner", hardness: 0.8, tags: ["architecture"], mats: ["oak", "brick", "granite", "limestone", "concrete", "marble"] },
  { shape: "outer_corner", name: "Outer Corner", hardness: 0.8, tags: ["architecture"], mats: ["oak", "brick", "granite", "limestone", "concrete", "marble"] },
  { shape: "rounded_corner", name: "Rounded Corner", hardness: 0.8, tags: ["architecture"], mats: ["granite", "limestone", "marble", "concrete"] },
  { shape: "sloped_wall", name: "Sloped Wall", hardness: 0.85, tags: ["architecture"], mats: ["oak", "granite", "limestone", "concrete"] },
  { shape: "roof_ridge", name: "Roof Ridge", hardness: 0.7, tags: ["architecture", "roof"], mats: ["oak", "slate", "thatch", "copper"] },
  { shape: "roof_corner", name: "Roof Corner", hardness: 0.7, tags: ["architecture", "roof"], mats: ["oak", "slate", "thatch", "copper"] },
  { shape: "roof_tile", name: "Roof Tile", hardness: 0.55, solid: false, tags: ["architecture", "roof"], mats: ["slate", "thatch", "copper", "clay"] },
  { shape: "dome", name: "Dome Cap", hardness: 0.9, tags: ["architecture"], mats: ["marble", "copper", "limestone"] },
  { shape: "archway", name: "Archway", hardness: 1.0, solid: false, opaque: false, tags: ["architecture"], mats: ["granite", "limestone", "marble", "oak"] },
  { shape: "balcony", name: "Balcony", hardness: 0.75, tags: ["architecture"], mats: ["oak", "iron", "stone"] },
  { shape: "window_shutter", name: "Shutter", hardness: 0.35, solid: false, opaque: false, tags: ["architecture"], mats: ["oak", "pine", "cedar"] },
  { shape: "railing", name: "Railing", hardness: 0.45, solid: false, opaque: false, tags: ["architecture"], mats: ["oak", "iron", "steel", "bronze"] },
  { shape: "chimney", name: "Chimney", hardness: 0.95, tags: ["architecture"], mats: ["brick", "granite", "slate"] },
  { shape: "gutter", name: "Gutter", hardness: 0.35, solid: false, opaque: false, tags: ["architecture"], mats: ["copper", "iron", "steel"] },
  { shape: "facade_panel", name: "Facade Panel", hardness: 0.7, tags: ["architecture"], mats: ["marble", "limestone", "oak", "bronze"] },
];

/** Extra material aliases used only by architecture */
export const EXTRA_MATS = {
  brick: { key: "brick", name: "Brick", color: 0xa85840, style: "brick", tags: ["stone"] },
  clay: { key: "clay", name: "Clay", color: 0x8a6a58, style: "dirt", tags: ["earth"] },
  stone: { key: "stone", name: "Stone", color: 0x7a766e, style: "stone", tags: ["stone"] },
};

export const VEGETATION = [
  // Trees (species)
  ...[
    "oak", "pine", "birch", "cedar", "maple", "willow", "ash", "elm", "spruce", "fir",
    "redwood", "cypress", "baobab", "acacia", "palm", "mangrove", "ebony", "teak", "mahogany", "holly",
    "rowan", "yew", "beech", "poplar", "aspen", "hemlock", "larch", "juniper", "olive", "fig",
  ].map((s) => ({ shape: `tree_${s}`, name: `${titleWord(s)} Tree`, hardness: 0.6, solid: false, opaque: false, tags: ["vegetation", "tree"], color: 0x3f6b4a })),
  // Bushes
  ...Array.from({ length: 20 }, (_, i) => ({
    shape: `bush_${i}`,
    name: `Bush ${i + 1}`,
    hardness: 0.25,
    solid: false,
    opaque: false,
    tags: ["vegetation", "bush"],
    color: shade(0x4a7a40, (i - 10) * 6),
  })),
  { shape: "fern", name: "Fern", hardness: 0.15, solid: false, opaque: false, tags: ["vegetation"], color: 0x3a8a48 },
  { shape: "reed", name: "Reed", hardness: 0.15, solid: false, opaque: false, tags: ["vegetation"], color: 0x6a8a40 },
  { shape: "tall_grass", name: "Tall Grass", hardness: 0.1, solid: false, opaque: false, tags: ["vegetation"], color: 0x6a9848 },
  { shape: "vine", name: "Vine", hardness: 0.15, solid: false, opaque: false, tags: ["vegetation"], color: 0x2f6a38 },
  { shape: "hanging_root", name: "Hanging Root", hardness: 0.2, solid: false, opaque: false, tags: ["vegetation"], color: 0x6a4a28 },
  { shape: "fallen_tree", name: "Fallen Tree", hardness: 0.55, tags: ["vegetation"], color: 0x6a4a28 },
  { shape: "tree_stump", name: "Tree Stump", hardness: 0.5, tags: ["vegetation"], color: 0x6a4a28 },
  { shape: "mushroom_cap", name: "Mushroom", hardness: 0.2, solid: false, opaque: false, tags: ["vegetation"], color: 0xc85040 },
  { shape: "flower_patch", name: "Flower Patch", hardness: 0.1, solid: false, opaque: false, tags: ["vegetation"], color: 0xd46080 },
  { shape: "dead_branch", name: "Dead Branch", hardness: 0.2, solid: false, opaque: false, tags: ["vegetation"], color: 0x5a4838 },
  { shape: "cattail", name: "Cattail", hardness: 0.15, solid: false, opaque: false, tags: ["vegetation"], color: 0x6a7840 },
  { shape: "lily_pad", name: "Lily Pad", hardness: 0.1, solid: false, opaque: false, tags: ["vegetation"], color: 0x3a7a40 },
  { shape: "driftwood", name: "Driftwood", hardness: 0.35, tags: ["vegetation"], color: 0x8a7860 },
  { shape: "pine_needles", name: "Pine Needles", hardness: 0.1, solid: false, opaque: false, tags: ["vegetation"], color: 0x3a5a30 },
  { shape: "hanging_moss", name: "Hanging Moss", hardness: 0.12, solid: false, opaque: false, tags: ["vegetation"], color: 0x4a7a48 },
];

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

/** Shaped cave props (mesh) */
export const CAVE_PROPS = [
  { shape: "stalactite", name: "Stalactite", hardness: 0.7, solid: false, opaque: false, tags: ["cave"], color: 0xb0a890 },
  { shape: "stalagmite", name: "Stalagmite", hardness: 0.7, solid: false, opaque: false, tags: ["cave"], color: 0xa89880 },
  { shape: "crystal_cluster", name: "Crystal Cluster", hardness: 0.6, solid: false, opaque: false, tags: ["cave"], color: 0xa080e0 },
  { shape: "ruin_pillar", name: "Ruin Pillar", hardness: 1.1, tags: ["cave", "ruins"], color: 0x7a7060 },
  { shape: "mushroom_stalk", name: "Giant Mushroom", hardness: 0.35, solid: false, opaque: false, tags: ["cave"], color: 0x8a50a0 },
];

export const DECOR_SHAPES = [
  { shape: "book_stack", name: "Book Stack", hardness: 0.25, solid: false, opaque: false, tags: ["decor", "library"], mats: ["oak"] },
  { shape: "scroll_pile", name: "Scroll Pile", hardness: 0.2, solid: false, opaque: false, tags: ["decor", "library"], mats: ["canvas"] },
  { shape: "wall_map", name: "Wall Map", hardness: 0.2, solid: false, opaque: false, tags: ["decor", "library"], mats: ["canvas"] },
  { shape: "globe", name: "Globe", hardness: 0.35, solid: false, opaque: false, tags: ["decor", "library"], mats: ["oak", "bronze"] },
  { shape: "hammer_prop", name: "Hammer", hardness: 0.3, solid: false, opaque: false, tags: ["decor", "workshop"], mats: ["iron", "oak"] },
  { shape: "toolbox", name: "Toolbox", hardness: 0.5, interactive: "storage", tags: ["decor", "workshop"], mats: ["iron", "oak"] },
  { shape: "broken_chair", name: "Broken Chair", hardness: 0.3, solid: false, opaque: false, tags: ["decor", "debris"], mats: ["oak", "pine"] },
  { shape: "rubble", name: "Rubble", hardness: 0.4, solid: false, opaque: false, tags: ["decor", "debris"], mats: ["granite", "brick", "concrete"] },
  { shape: "debris_pile", name: "Debris Pile", hardness: 0.35, solid: false, opaque: false, tags: ["decor", "debris"], mats: ["oak", "iron"] },
  { shape: "artifact", name: "Artifact", hardness: 0.5, solid: false, opaque: false, tags: ["decor", "relic"], mats: ["bronze", "copper"] },
  { shape: "relic_statue", name: "Relic Statue", hardness: 1.0, tags: ["decor", "relic"], mats: ["marble", "limestone", "bronze"] },
  { shape: "pedestal", name: "Pedestal", hardness: 0.8, tags: ["decor", "relic"], mats: ["marble", "granite", "limestone"] },
];

export const LIGHTING_SHAPES = [
  { shape: "flood_light", name: "Flood Light", hardness: 0.4, solid: false, opaque: false, interactive: "light", tags: ["electrical", "light"], mats: ["steel", "iron"] },
  { shape: "neon_tube", name: "Neon Tube", hardness: 0.25, solid: false, opaque: false, interactive: "light", tags: ["electrical", "light"], mats: ["steel", "copper"] },
  { shape: "junction_box", name: "Junction Box", hardness: 0.5, solid: false, opaque: false, tags: ["electrical"], mats: ["steel", "iron"] },
  { shape: "power_cable", name: "Power Cable", hardness: 0.2, solid: false, opaque: false, tags: ["electrical"], mats: ["copper", "steel"] },
  { shape: "wall_outlet", name: "Wall Outlet", hardness: 0.25, solid: false, opaque: false, tags: ["electrical"], mats: ["steel"] },
  { shape: "signal_lamp", name: "Signal Lamp", hardness: 0.3, solid: false, opaque: false, interactive: "light", tags: ["electrical", "light"], mats: ["iron", "bronze"] },
];

function titleWord(s) {
  return s.replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
}

function shade(hex, t) {
  const r = Math.min(255, Math.max(0, ((hex >> 16) & 255) + t));
  const g = Math.min(255, Math.max(0, ((hex >> 8) & 255) + t));
  const b = Math.min(255, Math.max(0, (hex & 255) + t));
  return (r << 16) | (g << 8) | b;
}

export function materialByKey(key) {
  return MATERIALS.find((m) => m.key === key) || EXTRA_MATS[key] || null;
}

export function shadeHex(hex, t) {
  return shade(hex, t);
}

export function title(s) {
  return titleWord(s);
}

/** Blend two hex colors (0..1 toward b) */
export function blendHex(a, b, t) {
  const ar = (a >> 16) & 255;
  const ag = (a >> 8) & 255;
  const ab = a & 255;
  const br = (b >> 16) & 255;
  const bg = (b >> 8) & 255;
  const bb = b & 255;
  const r = Math.round(ar + (br - ar) * t);
  const g = Math.round(ag + (bg - ag) * t);
  const bl = Math.round(ab + (bb - ab) * t);
  return (r << 16) | (g << 8) | bl;
}
