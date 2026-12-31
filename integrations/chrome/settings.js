export const DEFAULT_SETTINGS = {
  destination: "local",
  offlineAssets: true,
  pdfLayout: "a4",
  longImageFormat: "png",
  afterSave: "toast",
  toolbarClick: "quick",
  contextMenu: true,
  theme: "auto",
};

const SETTINGS_KEY = "folioClipperSettings";
const CLIPS_KEY = "folioClipperSessionClips";
let settingsChain = Promise.resolve();
let clipsChain = Promise.resolve();

function serialize(chainGetter, chainSetter, task) {
  const next = chainGetter().then(task, task);
  chainSetter(next.catch(() => {}));
  return next;
}

function storageArea() {
  return globalThis.chrome?.storage?.local;
}

export async function loadSettings() {
  const area = storageArea();
  if (!area) return { ...DEFAULT_SETTINGS };
  try {
    const data = await area.get(SETTINGS_KEY);
    return { ...DEFAULT_SETTINGS, ...(data?.[SETTINGS_KEY] || {}) };
  } catch {
    return { ...DEFAULT_SETTINGS };
  }
}

export function saveSettings(patch) {
  return serialize(
    () => settingsChain,
    (next) => { settingsChain = next; },
    async () => {
      const current = await loadSettings();
      const next = { ...current, ...patch };
      const area = storageArea();
      if (area) {
        await area.set({ [SETTINGS_KEY]: next }).catch(() => {});
      }
      return next;
    },
  );
}

export async function loadSessionClips() {
  const area = storageArea();
  if (!area) return [];
  try {
    const data = await area.get(CLIPS_KEY);
    return Array.isArray(data?.[CLIPS_KEY]) ? data[CLIPS_KEY] : [];
  } catch {
    return [];
  }
}

export function recordSessionClip(entry) {
  return serialize(
    () => clipsChain,
    (next) => { clipsChain = next; },
    async () => {
      const existing = await loadSessionClips();
      const next = [{ ...entry, savedAt: Date.now() }, ...existing].slice(0, 20);
      const area = storageArea();
      if (area) {
        await area.set({ [CLIPS_KEY]: next }).catch(() => {});
      }
      return next;
    },
  );
}

export function applyTheme(theme) {
  const root = document.documentElement;
  if (theme === "light" || theme === "dark") {
    root.dataset.theme = theme;
  } else {
    delete root.dataset.theme;
  }
}

export function formatRelativeTime(timestamp) {
  const seconds = Math.max(0, Math.floor((Date.now() - timestamp) / 1000));
  if (seconds < 45) return "just now";
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return minutes + "m";
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return hours + "h";
  return Math.floor(hours / 24) + "d";
}
