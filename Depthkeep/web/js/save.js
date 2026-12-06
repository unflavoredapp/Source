const KEY = "mythra.save.v1";
const LEGACY_KEYS = ["depthkeep.save.v4"];

export function hasSave() {
  try {
    if (localStorage.getItem(KEY)) return true;
    return LEGACY_KEYS.some((k) => !!localStorage.getItem(k));
  } catch {
    return false;
  }
}

export function loadSave() {
  try {
    let raw = localStorage.getItem(KEY);
    if (!raw) {
      for (const k of LEGACY_KEYS) {
        raw = localStorage.getItem(k);
        if (raw) break;
      }
    }
    if (!raw) return null;
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

export function writeSave(data) {
  try {
    localStorage.setItem(KEY, JSON.stringify(data));
    return true;
  } catch {
    return false;
  }
}

export function clearSave() {
  try {
    localStorage.removeItem(KEY);
    for (const k of LEGACY_KEYS) localStorage.removeItem(k);
  } catch {
    /* ignore */
  }
}
