/**
 * MYTHRA level / XP — earn from mining, crafting, combat, construction, and nights survived.
 * Levels unlock soft power (max HP/energy, mine speed) without hard gating content.
 */

/** XP required to go from level L → L+1 */
export function xpToNext(level) {
  const L = Math.max(1, level | 0);
  return Math.floor(40 + L * 28 + L * L * 4);
}

export function totalXpForLevel(level) {
  let sum = 0;
  for (let i = 1; i < level; i++) sum += xpToNext(i);
  return sum;
}

/** XP awards by action kind */
export const XP = {
  mine: 2,
  mineHard: 5, // hardness >= 2
  mineOre: 8,
  craft: 6,
  craftBlueprint: 18,
  craftStation: 10,
  killZombie: 12,
  killSkeleton: 16,
  killCrawler: 22,
  killDragon: 60,
  projectStage: 25,
  projectComplete: 80,
  nightSurvived: 35,
  placeBlock: 1,
  exploreBand: 15, // first time crossing distance bands
};

export function xpForKill(kind) {
  if (kind === "dragon") return XP.killDragon;
  if (kind === "crawler") return XP.killCrawler;
  if (kind === "skeleton") return XP.killSkeleton;
  return XP.killZombie;
}

export function xpForMine(blockDef) {
  if (!blockDef) return XP.mine;
  if (blockDef.loot) return XP.mineOre + 6;
  if (blockDef.drops && /ore|gold|iron|blood|copper|mythril|crystal|ruby|emerald/i.test(blockDef.drops))
    return XP.mineOre;
  if ((blockDef.hardness || 1) >= 2) return XP.mineHard;
  return XP.mine;
}

/** Soft bonuses from level */
export function levelBonuses(level) {
  const L = Math.max(1, level | 0);
  return {
    maxHealth: 100 + (L - 1) * 4,
    maxEnergy: 100 + (L - 1) * 3,
    mineSpeed: 1 + (L - 1) * 0.015,
    gunDamage: 1 + (L - 1) * 0.012,
  };
}
