/**
 * Progressive construction projects — craft a blueprint to unlock a build,
 * contribute components by stage, then stamp the finished structure into the world.
 * Uses the procedural catalog for walls, furniture, power, and underground pieces.
 */

import { AIR, BLOCKS, ITEMS } from "./blocks.js";

function blockId(key, fallback = 3) {
  if (key == null) return fallback;
  if (typeof key === "number") return key;
  const it = ITEMS[key];
  if (it?.place != null) return it.place;
  for (const b of Object.values(BLOCKS)) {
    if (b.key === key) return b.id;
  }
  return fallback;
}

/** Prefer a catalog key if it exists, else a stable core id. */
function catalogOr(keys, fallback) {
  for (const k of keys) {
    if (ITEMS[k]?.place != null) return k;
  }
  return fallback;
}

/**
 * Project definitions. `stages` are sequential contribution gates.
 * `stamp` places the finished structure relative to the player.
 */
export const PROJECTS = {
  bunker: {
    id: "bunker",
    name: "Underground Bunker",
    blurb: "Excavate a reinforced underground refuge with ladder access.",
    blueprint: "bp_bunker",
    stages: [
      { id: "excavate", name: "Excavate chamber", need: [{ item: "stone", count: 16 }, { item: "dirt", count: 12 }] },
      { id: "frame", name: "Timber frame", need: [{ item: "timber_support_oak", count: 6 }, { item: "plank", count: 20 }] },
      { id: "seal", name: "Seal & hatch", need: [{ item: "reinforced_door_steel", count: 1 }, { item: "iron", count: 8 }, { item: "mine_ladder_oak", count: 3 }] },
      { id: "outfit", name: "Outfit bunker", need: [{ item: "air_duct_steel", count: 2 }, { item: "lantern", count: 2 }, { item: "crate", count: 2 }] },
    ],
    stamp: stampBunker,
  },
  shelter: {
    id: "shelter",
    name: "Reinforced Shelter",
    blurb: "A hard shell on the surface for night raids.",
    blueprint: "bp_shelter",
    stages: [
      { id: "pad", name: "Stone pad", need: [{ item: "stone", count: 24 }, { item: "brick", count: 16 }] },
      { id: "shell", name: "Reinforced shell", need: [{ item: "iron", count: 12 }, { item: "plank", count: 16 }] },
      { id: "defense", name: "Spikes & hatch", need: [{ item: "door", count: 1 }, { item: "spikes_slate", count: 4 }, { item: "lantern", count: 2 }] },
    ],
    stamp: stampShelter,
  },
  workshop: {
    id: "workshop",
    name: "Underground Workshop",
    blurb: "Carve a station bay for advanced crafting.",
    blueprint: "bp_workshop",
    stages: [
      { id: "cut", name: "Cut the bay", need: [{ item: "stone", count: 20 }, { item: "plank", count: 12 }] },
      { id: "stations", name: "Install stations", need: [{ item: "workbench_oak", count: 1 }, { item: "anvil_iron", count: 1 }, { item: "iron", count: 10 }] },
      { id: "light", name: "Light & vents", need: [{ item: "oil_lamp_bronze", count: 2 }, { item: "air_duct_steel", count: 2 }, { item: "tool_rack_oak", count: 1 }] },
    ],
    stamp: stampWorkshop,
  },
  power: {
    id: "power",
    name: "Generator Bay",
    blurb: "Spin up power, cabling, and flood lights.",
    blueprint: "bp_power",
    stages: [
      { id: "pad", name: "Machine pad", need: [{ item: "stone", count: 16 }, { item: "iron", count: 10 }] },
      { id: "core", name: "Generator core", need: [{ item: "generator_steel", count: 1 }, { item: "coal", count: 16 }, { item: "gold", count: 2 }] },
      { id: "grid", name: "Cable grid", need: [{ item: "power_cable_copper", count: 6 }, { item: "flood_light_steel", count: 2 }, { item: "junction_box_steel", count: 1 }] },
    ],
    stamp: stampPower,
  },
  storage: {
    id: "storage",
    name: "Storage Vault",
    blurb: "Chests, crates, and shelves under one roof.",
    blueprint: "bp_storage",
    stages: [
      { id: "walls", name: "Vault walls", need: [{ item: "plank", count: 24 }, { item: "brick", count: 12 }] },
      { id: "racks", name: "Racks & chests", need: [{ item: "chest", count: 3 }, { item: "crate", count: 4 }, { item: "bookshelf", count: 2 }] },
      { id: "lock", name: "Door & lamp", need: [{ item: "door", count: 1 }, { item: "lantern", count: 2 }, { item: "iron", count: 4 }] },
    ],
    stamp: stampStorage,
  },
  defense: {
    id: "defense",
    name: "Defensive Bastion",
    blurb: "Walls, battlements, and a firing perch.",
    blueprint: "bp_defense",
    stages: [
      { id: "footing", name: "Footing", need: [{ item: "stone", count: 28 }, { item: "brick", count: 20 }] },
      { id: "walls", name: "Curtain walls", need: [{ item: "brick", count: 32 }, { item: "iron", count: 8 }] },
      { id: "arm", name: "Arm the perch", need: [{ item: "spikes_slate", count: 6 }, { item: "railing_oak", count: 4 }, { item: "lantern", count: 2 }] },
    ],
    stamp: stampDefense,
  },
  furnished_base: {
    id: "furnished_base",
    name: "Furnished Base",
    blurb: "A lived-in wing — beds, kitchen, and lounge.",
    blueprint: "bp_furnished_base",
    stages: [
      { id: "shell", name: "Room shell", need: [{ item: "brick", count: 28 }, { item: "plank", count: 24 }, { item: "glass", count: 8 }] },
      { id: "furnish", name: "Furnish rooms", need: [{ item: "bed", count: 2 }, { item: "table", count: 1 }, { item: "chair", count: 4 }, { item: "sofa", count: 1 }] },
      { id: "finish", name: "Finish & light", need: [{ item: "stove", count: 1 }, { item: "lantern", count: 4 }, { item: "carpet_red", count: 4 }, { item: "door", count: 2 }] },
    ],
    stamp: stampFurnishedBase,
  },
  camp: {
    id: "camp",
    name: "Survival Camp",
    blurb: "Tent, fire, and a trail workbench.",
    blueprint: "bp_camp",
    stages: [
      { id: "site", name: "Clear the site", need: [{ item: "plank", count: 8 }, { item: "stick", count: 8 }] },
      { id: "camp", name: "Raise camp", need: [{ item: "tent_canvas", count: 1 }, { item: "firepit_granite", count: 1 }, { item: "bedroll_canvas", count: 2 }] },
      { id: "kit", name: "Camp kit", need: [{ item: "workbench_oak", count: 1 }, { item: "oil_lamp_bronze", count: 2 }, { item: "coal", count: 4 }] },
    ],
    stamp: stampCamp,
  },
  keep_wing: {
    id: "keep_wing",
    name: "Keep Wing",
    blurb: "Extend the keep with a glazed corridor wing.",
    blueprint: "bp_keep_wing",
    stages: [
      { id: "masonry", name: "Masonry", need: [{ item: "brick", count: 32 }, { item: "stone", count: 16 }] },
      { id: "glaze", name: "Glaze & rail", need: [{ item: "glass", count: 10 }, { item: "window_frame", count: 4 }, { item: "railing_oak", count: 6 }] },
      { id: "connect", name: "Connect wing", need: [{ item: "door", count: 2 }, { item: "stairs_umber", count: 4 }, { item: "lantern", count: 4 }] },
    ],
    stamp: stampKeepWing,
  },
};

export function projectByBlueprint(bpKey) {
  return Object.values(PROJECTS).find((p) => p.blueprint === bpKey) || null;
}

export class ConstructionProjects {
  constructor() {
    /** @type {Array<{id:string, projectId:string, stage:number, contributed:Record<string,number>, origin:null|{x:number,y:number,z:number,yaw:number}, complete:boolean}>} */
    this.active = [];
  }

  list() {
    return this.active;
  }

  get(id) {
    return this.active.find((p) => p.id === id) || null;
  }

  unlockFromBlueprint(bpKey) {
    const def = projectByBlueprint(bpKey);
    if (!def) return null;
    if (this.active.some((p) => p.projectId === def.id && !p.complete)) {
      return this.active.find((p) => p.projectId === def.id && !p.complete);
    }
    const entry = {
      id: `${def.id}_${Date.now().toString(36)}`,
      projectId: def.id,
      stage: 0,
      contributed: {},
      origin: null,
      complete: false,
    };
    this.active.push(entry);
    return entry;
  }

  defFor(entry) {
    return PROJECTS[entry.projectId] || null;
  }

  currentStage(entry) {
    const def = this.defFor(entry);
    if (!def || entry.complete) return null;
    return def.stages[entry.stage] || null;
  }

  /** Progress toward current stage needs (0..1). */
  stageProgress(entry) {
    const stage = this.currentStage(entry);
    if (!stage) return 1;
    let have = 0;
    let need = 0;
    for (const n of stage.need) {
      need += n.count;
      have += Math.min(n.count, entry.contributed[n.item] || 0);
    }
    return need ? have / need : 1;
  }

  overallProgress(entry) {
    const def = this.defFor(entry);
    if (!def) return 0;
    if (entry.complete) return 1;
    const stages = def.stages.length;
    return (entry.stage + this.stageProgress(entry)) / stages;
  }

  /**
   * Pull matching components from the player inventory into the current stage.
   * @returns {{ok:boolean, message:string, advanced?:boolean, completed?:boolean}}
   */
  contribute(entryId, player) {
    const entry = this.get(entryId);
    const def = this.defFor(entry);
    const stage = this.currentStage(entry);
    if (!entry || !def || !stage) return { ok: false, message: "No active stage." };

    let moved = 0;
    for (const n of stage.need) {
      const have = entry.contributed[n.item] || 0;
      const missing = n.count - have;
      if (missing <= 0) continue;
      const avail = player.count(n.item);
      const take = Math.min(missing, avail);
      if (take <= 0) continue;
      if (player.takeItem(n.item, take)) {
        entry.contributed[n.item] = have + take;
        moved += take;
      }
    }

    if (!moved) return { ok: false, message: "Need more components for this stage." };

    const done = stage.need.every((n) => (entry.contributed[n.item] || 0) >= n.count);
    if (!done) return { ok: true, message: `Supplied ${stage.name} (${Math.round(this.stageProgress(entry) * 100)}%)`, advanced: false };

    entry.stage += 1;
    entry.contributed = {};
    if (entry.stage >= def.stages.length) {
      entry.complete = true;
      return { ok: true, message: `${def.name} ready to build on site`, advanced: true, completed: true };
    }
    const next = def.stages[entry.stage];
    return { ok: true, message: `${stage.name} done → ${next.name}`, advanced: true };
  }

  /**
   * Stamp a completed project into the world in front of the player.
   */
  buildOnSite(entryId, world, player) {
    const entry = this.get(entryId);
    const def = this.defFor(entry);
    if (!entry || !def) return { ok: false, message: "Unknown project." };
    if (!entry.complete) return { ok: false, message: "Finish all stages first." };

    const yaw = player.yaw || 0;
    const fx = Math.round(-Math.sin(yaw));
    const fz = Math.round(-Math.cos(yaw));
    const ox = Math.floor(player.pos.x) + fx * 4;
    const oz = Math.floor(player.pos.z) + fz * 4;
    const oy = world.surfaceHeight(ox, oz);
    entry.origin = { x: ox, y: oy, z: oz, yaw };

    def.stamp(world, ox, oy, oz, yaw);
    // Keep completed record but mark built
    entry.built = true;
    return { ok: true, message: `${def.name} raised` };
  }

  serialize() {
    return this.active.map((p) => ({ ...p, contributed: { ...p.contributed } }));
  }

  load(data) {
    this.active = Array.isArray(data) ? data.map((p) => ({ ...p, contributed: { ...(p.contributed || {}) } })) : [];
  }
}

function setW(world, x, y, z, keyOrId) {
  const id = keyOrId === AIR || keyOrId === 0 ? AIR : typeof keyOrId === "number" ? keyOrId : blockId(keyOrId, AIR);
  if (typeof world.inBounds === "function" && !world.inBounds(x, y, z)) return;
  world.set(x, y, z, id);
}

function clearBox(world, x0, y0, z0, x1, y1, z1) {
  for (let y = y0; y <= y1; y++) {
    for (let z = z0; z <= z1; z++) {
      for (let x = x0; x <= x1; x++) setW(world, x, y, z, AIR);
    }
  }
}

function stampBunker(world, ox, oy, oz) {
  const wall = catalogOr(["reinforced_door_steel", "brick"], "brick");
  const support = catalogOr(["timber_support_oak"], "plank");
  const floor = catalogOr(["stone_tile"], "stone");
  const ladder = catalogOr(["mine_ladder_oak"], "plank");
  const duct = catalogOr(["air_duct_steel"], "iron");
  const base = oy - 6;
  clearBox(world, ox - 3, base, oz - 3, ox + 3, oy, oz + 3);
  for (let z = oz - 3; z <= oz + 3; z++) {
    for (let x = ox - 3; x <= ox + 3; x++) {
      const edge = x === ox - 3 || x === ox + 3 || z === oz - 3 || z === oz + 3;
      setW(world, x, base, z, floor);
      for (let y = 1; y <= 4; y++) {
        if (edge) setW(world, x, base + y, z, wall);
        else setW(world, x, base + y, z, AIR);
      }
      setW(world, x, base + 5, z, edge ? wall : floor);
    }
  }
  // Hatch shaft + ladder
  for (let y = base + 1; y <= oy; y++) {
    setW(world, ox, y, oz + 3, AIR);
    setW(world, ox, y, oz + 2, ladder);
  }
  setW(world, ox, oy + 1, oz + 3, catalogOr(["reinforced_door_steel", "door"], "door"));
  setW(world, ox - 2, base + 1, oz - 2, support);
  setW(world, ox + 2, base + 1, oz - 2, support);
  setW(world, ox - 2, base + 1, oz + 2, support);
  setW(world, ox + 2, base + 1, oz + 2, support);
  setW(world, ox, base + 3, oz - 2, duct);
  setW(world, ox - 1, base + 1, oz, catalogOr(["crate"], "crate"));
  setW(world, ox + 1, base + 1, oz, catalogOr(["chest"], "chest"));
  setW(world, ox, base + 1, oz - 1, catalogOr(["lantern"], "lantern"));
}

function stampShelter(world, ox, oy, oz) {
  const wall = catalogOr(["brick"], "brick");
  const spikes = catalogOr(["spikes_slate", "spikes_black", "spikes_rust"], "iron");
  clearBox(world, ox - 2, oy + 1, oz - 2, ox + 2, oy + 4, oz + 2);
  for (let z = oz - 2; z <= oz + 2; z++) {
    for (let x = ox - 2; x <= ox + 2; x++) {
      setW(world, x, oy, z, catalogOr(["stone_tile"], "stone"));
      const edge = x === ox - 2 || x === ox + 2 || z === oz - 2 || z === oz + 2;
      const gate = z === oz + 2 && x === ox;
      for (let y = 1; y <= 3; y++) {
        if (edge && !(gate && y <= 2)) setW(world, x, oy + y, z, wall);
      }
      setW(world, x, oy + 4, z, wall);
      if (edge && !gate) setW(world, x, oy + 1, z, spikes);
    }
  }
  setW(world, ox, oy + 1, oz + 2, catalogOr(["door"], "door"));
  setW(world, ox, oy + 1, oz, catalogOr(["lantern"], "lantern"));
  setW(world, ox - 1, oy + 1, oz - 1, catalogOr(["chest"], "chest"));
}

function stampWorkshop(world, ox, oy, oz) {
  const wall = catalogOr(["plaster", "brick"], "brick");
  const base = oy - 5;
  clearBox(world, ox - 3, base, oz - 3, ox + 3, oy, oz + 3);
  for (let z = oz - 3; z <= oz + 3; z++) {
    for (let x = ox - 3; x <= ox + 3; x++) {
      const edge = x === ox - 3 || x === ox + 3 || z === oz - 3 || z === oz + 3;
      setW(world, x, base, z, catalogOr(["stone_tile"], "stone"));
      for (let y = 1; y <= 3; y++) {
        if (edge && !(z === oz + 3 && Math.abs(x - ox) <= 0 && y <= 2)) setW(world, x, base + y, z, wall);
        else if (!edge) setW(world, x, base + y, z, AIR);
      }
      setW(world, x, base + 4, z, wall);
    }
  }
  for (let y = base + 1; y <= oy; y++) setW(world, ox, y, oz + 3, catalogOr(["mine_ladder_oak"], "plank"));
  setW(world, ox - 2, base + 1, oz - 1, catalogOr(["workbench_oak", "table"], "table"));
  setW(world, ox + 2, base + 1, oz - 1, catalogOr(["anvil_iron", "anvil_slate", "anvil_black"], "iron"));
  setW(world, ox, base + 1, oz - 2, catalogOr(["tool_rack_oak", "cabinet"], "cabinet"));
  setW(world, ox - 1, base + 1, oz + 1, catalogOr(["oil_lamp_bronze", "lantern"], "lantern"));
  setW(world, ox + 1, base + 2, oz - 2, catalogOr(["air_duct_steel"], "iron"));
}

function stampPower(world, ox, oy, oz) {
  const pad = catalogOr(["stone_tile"], "stone");
  for (let z = oz - 2; z <= oz + 2; z++) {
    for (let x = ox - 2; x <= ox + 2; x++) setW(world, x, oy, z, pad);
  }
  setW(world, ox, oy + 1, oz, catalogOr(["generator_steel"], "stove"));
  setW(world, ox - 1, oy + 1, oz, catalogOr(["battery_bank_steel", "crate"], "crate"));
  setW(world, ox + 1, oy + 1, oz, catalogOr(["junction_box_steel", "cabinet"], "cabinet"));
  setW(world, ox, oy + 1, oz - 2, catalogOr(["flood_light_steel", "lantern"], "lantern"));
  setW(world, ox, oy + 1, oz + 2, catalogOr(["flood_light_steel", "lantern"], "lantern"));
  for (const [x, z] of [
    [ox - 2, oz],
    [ox + 2, oz],
    [ox, oz - 1],
    [ox, oz + 1],
  ]) {
    setW(world, x, oy + 1, z, catalogOr(["power_cable_copper", "iron"], "iron"));
  }
}

function stampStorage(world, ox, oy, oz) {
  const wall = catalogOr(["wood_panel", "plank"], "plank");
  clearBox(world, ox - 3, oy + 1, oz - 3, ox + 3, oy + 3, oz + 3);
  for (let z = oz - 3; z <= oz + 3; z++) {
    for (let x = ox - 3; x <= ox + 3; x++) {
      setW(world, x, oy, z, catalogOr(["stone_tile"], "stone"));
      const edge = x === ox - 3 || x === ox + 3 || z === oz - 3 || z === oz + 3;
      for (let y = 1; y <= 3; y++) {
        if (edge && !(z === oz + 3 && x === ox && y <= 2)) setW(world, x, oy + y, z, wall);
      }
      setW(world, x, oy + 4, z, wall);
    }
  }
  setW(world, ox, oy + 1, oz + 3, catalogOr(["door"], "door"));
  const chests = ["chest", "crate", "barrel", "cabinet", "bookshelf"];
  let i = 0;
  for (let x = ox - 2; x <= ox + 2; x += 2) {
    for (let z = oz - 2; z <= oz; z += 2) {
      setW(world, x, oy + 1, z, catalogOr([chests[i % chests.length]], "crate"));
      i++;
    }
  }
  setW(world, ox, oy + 1, oz + 1, catalogOr(["lantern"], "lantern"));
}

function stampDefense(world, ox, oy, oz) {
  const wall = catalogOr(["brick"], "brick");
  const spikes = catalogOr(["spikes_slate", "spikes_black", "spikes_rust"], "iron");
  for (let z = oz - 3; z <= oz + 3; z++) {
    for (let x = ox - 3; x <= ox + 3; x++) {
      const edge = x === ox - 3 || x === ox + 3 || z === oz - 3 || z === oz + 3;
      if (!edge) continue;
      const gate = z === oz + 3 && (x === ox || x === ox - 1);
      setW(world, x, oy, z, catalogOr(["stone"], "stone"));
      for (let y = 1; y <= 4; y++) {
        if (gate && y <= 3) setW(world, x, oy + y, z, AIR);
        else setW(world, x, oy + y, z, wall);
      }
      if (!gate && (x + z) % 2 === 0) setW(world, x, oy + 5, z, wall);
    }
  }
  // Corner tower perch
  for (let y = 1; y <= 6; y++) setW(world, ox + 3, oy + y, oz - 3, wall);
  setW(world, ox + 3, oy + 7, oz - 3, catalogOr(["lantern"], "lantern"));
  setW(world, ox + 2, oy + 6, oz - 3, catalogOr(["railing_oak"], "plank"));
  setW(world, ox + 3, oy + 6, oz - 2, catalogOr(["railing_oak"], "plank"));
  for (const [x, z] of [
    [ox - 2, oz + 3],
    [ox + 2, oz + 3],
    [ox - 3, oz],
    [ox + 3, oz],
  ]) {
    setW(world, x, oy + 1, z, spikes);
  }
}

function stampFurnishedBase(world, ox, oy, oz) {
  const wall = catalogOr(["plaster", "brick"], "brick");
  clearBox(world, ox - 4, oy + 1, oz - 4, ox + 4, oy + 4, oz + 4);
  for (let z = oz - 4; z <= oz + 4; z++) {
    for (let x = ox - 4; x <= ox + 4; x++) {
      setW(world, x, oy, z, catalogOr(["carpet_red", "wood_panel"], "plank"));
      const edge = x === ox - 4 || x === ox + 4 || z === oz - 4 || z === oz + 4;
      const door = z === oz + 4 && Math.abs(x - ox) <= 1;
      for (let y = 1; y <= 3; y++) {
        if (door && y <= 2) setW(world, x, oy + y, z, AIR);
        else if (edge) {
          const win = y === 2 && !door && (x === ox - 4 || x === ox + 4) && Math.abs(z - oz) < 3;
          setW(world, x, oy + y, z, win ? catalogOr(["window_frame", "glass"], "glass") : wall);
        }
      }
      setW(world, x, oy + 4, z, catalogOr(["wood_panel", "plank"], "plank"));
    }
  }
  setW(world, ox, oy + 1, oz + 4, catalogOr(["door"], "door"));
  setW(world, ox - 1, oy + 1, oz + 4, catalogOr(["door"], "door"));
  setW(world, ox - 2, oy + 1, oz - 2, catalogOr(["bed"], "bed"));
  setW(world, ox - 3, oy + 1, oz - 2, catalogOr(["bed"], "bed"));
  setW(world, ox + 2, oy + 1, oz - 1, catalogOr(["table"], "table"));
  setW(world, ox + 1, oy + 1, oz - 1, catalogOr(["chair"], "chair"));
  setW(world, ox + 3, oy + 1, oz - 1, catalogOr(["chair"], "chair"));
  setW(world, ox + 2, oy + 1, oz + 1, catalogOr(["sofa"], "sofa"));
  setW(world, ox - 3, oy + 1, oz + 1, catalogOr(["stove"], "stove"));
  setW(world, ox, oy + 1, oz, catalogOr(["lantern"], "lantern"));
  setW(world, ox - 3, oy + 1, oz - 3, catalogOr(["lantern"], "lantern"));
  setW(world, ox + 3, oy + 1, oz + 2, catalogOr(["lantern"], "lantern"));
  setW(world, ox + 3, oy + 1, oz - 3, catalogOr(["chest"], "chest"));
}

function stampCamp(world, ox, oy, oz) {
  setW(world, ox, oy + 1, oz, catalogOr(["tent_canvas"], "plank"));
  setW(world, ox + 2, oy + 1, oz, catalogOr(["firepit_granite", "stove"], "stove"));
  setW(world, ox - 1, oy + 1, oz + 1, catalogOr(["bedroll_canvas", "bed"], "bed"));
  setW(world, ox - 2, oy + 1, oz + 1, catalogOr(["bedroll_canvas", "bed"], "bed"));
  setW(world, ox + 1, oy + 1, oz - 2, catalogOr(["workbench_oak", "table"], "table"));
  setW(world, ox - 2, oy + 1, oz - 1, catalogOr(["oil_lamp_bronze", "lantern"], "lantern"));
  setW(world, ox + 2, oy + 1, oz - 1, catalogOr(["oil_lamp_bronze", "lantern"], "lantern"));
}

function stampKeepWing(world, ox, oy, oz) {
  const wall = catalogOr(["brick"], "brick");
  clearBox(world, ox - 2, oy + 1, oz - 5, ox + 2, oy + 3, oz + 1);
  for (let z = oz - 5; z <= oz + 1; z++) {
    for (let x = ox - 2; x <= ox + 2; x++) {
      setW(world, x, oy, z, catalogOr(["stone_tile"], "stone"));
      const edge = x === ox - 2 || x === ox + 2 || z === oz - 5 || z === oz + 1;
      for (let y = 1; y <= 3; y++) {
        if (edge && !(z === oz + 1 && Math.abs(x - ox) <= 0 && y <= 2)) {
          const win = y === 2 && (x === ox - 2 || x === ox + 2);
          setW(world, x, oy + y, z, win ? catalogOr(["window_frame", "glass"], "glass") : wall);
        }
      }
      setW(world, x, oy + 4, z, wall);
    }
  }
  setW(world, ox, oy + 1, oz + 1, catalogOr(["door"], "door"));
  setW(world, ox, oy + 1, oz - 5, catalogOr(["door"], "door"));
  for (let i = 0; i < 4; i++) setW(world, ox + 2, oy + 1 + i, oz - 2 + i, catalogOr(["stairs_umber", "stairs_oak"], "plank"));
  setW(world, ox - 1, oy + 1, oz - 2, catalogOr(["railing_oak"], "plank"));
  setW(world, ox + 1, oy + 1, oz - 2, catalogOr(["railing_oak"], "plank"));
  setW(world, ox, oy + 1, oz - 3, catalogOr(["lantern"], "lantern"));
  setW(world, ox, oy + 1, oz - 1, catalogOr(["lantern"], "lantern"));
}
