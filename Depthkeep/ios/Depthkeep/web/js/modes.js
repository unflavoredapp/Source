/**
 * Classic-style Depthkeep modes (CMZ-inspired naming, original rules).
 * Survival · Creative · Endurance · Dragon Endurance
 */

export const MODES = {
  survival: {
    id: "survival",
    label: "Survival",
    blurb: "Mine, craft, fortify. Threats rise with distance and night.",
    alwaysThreat: false,
    noMonsters: false,
    forceDragon: false,
    spawnMult: 1,
    nightScale: 1,
    infiniteItems: false,
    invulnerable: false,
    flight: false,
  },
  creative: {
    id: "creative",
    label: "Creative",
    blurb: "Build freely — infinite blocks, flight, no combat.",
    alwaysThreat: false,
    noMonsters: true,
    forceDragon: false,
    spawnMult: 0,
    nightScale: 0,
    infiniteItems: true,
    invulnerable: true,
    flight: true,
  },
  endurance: {
    id: "endurance",
    label: "Endurance",
    blurb: "Waves never fully stop. Hold the keep as far as you can.",
    alwaysThreat: true,
    noMonsters: false,
    forceDragon: false,
    spawnMult: 1.75,
    nightScale: 1.35,
    infiniteItems: false,
    invulnerable: false,
    flight: false,
  },
  dragon_endurance: {
    id: "dragon_endurance",
    label: "Dragon Endurance",
    blurb: "Dragons prefer you. Survive the far sky.",
    alwaysThreat: true,
    noMonsters: false,
    forceDragon: true,
    spawnMult: 2.1,
    nightScale: 1.5,
    infiniteItems: false,
    invulnerable: false,
    flight: false,
  },
};

export const MODE_ORDER = ["survival", "creative", "endurance", "dragon_endurance"];

export function getMode(id) {
  return MODES[id] || MODES.survival;
}
