import { mediaClip, mediaTitle } from "./clip.js";
import { applyTheme, loadSettings } from "./settings.js";
import {
  bindSettingsPanel,
  destIconId,
  extractArticleMarkdown,
  extractPrintableHtml,
  iconSvg,
  inspectActiveTab,
  populateDestinations,
  renderSessionClips,
  runtimeSend,
  setIcon,
} from "./ui-shared.js";

const spMain = document.querySelector("#sp-main");
const spSettings = document.querySelector("#sp-settings");
const spBody = document.querySelector("#sp-body");
const spRestricted = document.querySelector("#sp-restricted");
const spFoot = document.querySelector("#sp-foot");
const titleInput = document.querySelector("#title");
const hostEl = document.querySelector("#sp-host");
const fmtIc = document.querySelector("#sp-fmt-ic");
const fmtText = document.querySelector("#sp-fmt-text");
const mdPreview = document.querySelector("#sp-md-preview");
const pdfOpts = document.querySelector("#sp-pdf-opts");
const longOpts = document.querySelector("#sp-long-opts");
const mediaCountEl = document.querySelector("#sp-media-count");
const clipsCountEl = document.querySelector("#sp-clips-count");
const mediaGrid = document.querySelector("#sp-media-grid");
const mediaSelectedEl = document.querySelector("#sp-media-selected");
const mediaTotalEl = document.querySelector("#sp-media-total");
const panePage = document.querySelector("#pane-page");
const paneMedia = document.querySelector("#pane-media");
const paneClips = document.querySelector("#pane-clips");
const destSelect = document.querySelector("#sp-destination");
const destIcon = document.querySelector("#sp-dest-icon");
const saveBtn = document.querySelector("#sp-save");
const saveSpinner = document.querySelector("#sp-spinner");
const saveIcon = document.querySelector("#sp-save-icon");
const saveLabel = document.querySelector("#sp-save-label");
const statusBanner = document.querySelector("#sp-status-banner");
const statusText = document.querySelector("#sp-status");
const openSavedBtn = document.querySelector("#sp-open-saved");

let page = null;
let loadGeneration = 0;
let cachedMarkdown = "";
let cachedMarkdownPageKey = "";
let settings;
let destinations = [{ id: "local", label: "Inbox · On This Mac", kind: "inbox" }];
let activeTab = "page";
let activeFormat = "article";
let pdfLayout = "a4";
let longFormat = "png";
let selectedMedia = new Set();
let allMedia = [];
let saving = false;
let lastSaved = null;

function setStatus(kind, message, savedFile = null) {
  statusText.textContent = message || "";
  statusBanner.hidden = !message;
  statusBanner.className = "status-banner " + kind;
  lastSaved = savedFile;
  openSavedBtn.hidden = !savedFile;
}

function updateSaveButton(state = "idle") {
  saveBtn.classList.toggle("is-saved", state === "saved");
  saveSpinner.hidden = state !== "saving";
  saveIcon.hidden = state === "saving";
  saveBtn.disabled = state === "saving" || (activeTab === "media" && selectedMedia.size === 0);

  if (state === "saving") {
    saveLabel.textContent =
      activeTab === "media" ? "Saving media…" :
      activeFormat === "pdf" ? "Rendering PDF…" :
      activeFormat === "longshot" ? "Capturing…" : "Saving…";
    return;
  }
  if (state === "saved") {
    setIcon(saveIcon, "i-check");
    saveLabel.textContent = "Saved";
    return;
  }
  if (activeTab === "media") {
    setIcon(saveIcon, "i-image");
    saveLabel.textContent = `Save ${selectedMedia.size} Selected`;
    return;
  }
  const destShort = destSelect.value === "icloud" ? "iCloud Inbox" : "Inbox";
  if (activeFormat === "pdf") {
    setIcon(saveIcon, "i-pdf");
    saveLabel.textContent = "Save PDF to " + destShort;
  } else if (activeFormat === "longshot") {
    setIcon(saveIcon, "i-longshot");
    saveLabel.textContent = "Save Long Image";
  } else {
    setIcon(saveIcon, destIconId(destSelect.value));
    saveLabel.textContent = "Save to " + destShort;
  }
}

function switchTab(tab) {
  activeTab = tab;
  document.querySelectorAll(".sp-tab").forEach((b) => {
    b.setAttribute("aria-selected", String(b.dataset.tab === tab));
  });
  panePage.hidden = tab !== "page";
  paneMedia.hidden = tab !== "media";
  paneClips.hidden = tab !== "clips";
  spFoot.hidden = tab === "clips" || !page;
  if (tab === "clips") {
    refreshClips();
  } else {
    updateSaveButton("idle");
  }
}

function switchFormat(fmt) {
  activeFormat = fmt;
  document.querySelectorAll("[data-fmt]").forEach((b) => {
    b.setAttribute("aria-pressed", String(b.dataset.fmt === fmt));
  });
  mdPreview.hidden = fmt !== "article";
  pdfOpts.hidden = fmt !== "pdf";
  longOpts.hidden = fmt !== "longshot";
  if (fmt === "article") {
    setIcon(fmtIc, "i-assets");
    fmtText.textContent = settings.offlineAssets !== false ? "Offline .assets" : "Markdown only";
  } else if (fmt === "pdf") {
    setIcon(fmtIc, "i-pdf");
    fmtText.textContent = pdfLayout === "single" ? "Vector PDF · Single" : "Vector PDF · A4";
  } else {
    setIcon(fmtIc, "i-longshot");
    fmtText.textContent = longFormat === "webp" ? "Full-page WebP" : "Full-page PNG";
  }
  updateSaveButton("idle");
}

function renderMediaGrid() {
  mediaGrid.replaceChildren();
  selectedMedia.clear();
  mediaCountEl.textContent = String(allMedia.length);
  mediaTotalEl.textContent = `${allMedia.length} detected`;

  allMedia.forEach((item, idx) => {
    const tile = document.createElement("button");
    tile.type = "button";
    tile.className = "media-tile";
    if (idx === 0) {
      tile.classList.add("selected");
      selectedMedia.add(idx);
    }

    const art = document.createElement("div");
    art.className = "media-art";
    const fallbackIcon = iconSvg(item.kind === "video" ? "i-video" : "i-image", "ic ic-lg");
    art.append(fallbackIcon);

    if (item.kind === "image" && /^https?:\/\//i.test(item.url)) {
      const img = document.createElement("img");
      img.alt = "";
      img.referrerPolicy = "no-referrer";
      img.hidden = true;
      img.onload = () => {
        fallbackIcon.hidden = true;
        img.hidden = false;
      };
      img.src = item.url;
      art.append(img);
    }

    const check = document.createElement("span");
    check.className = "media-check";
    check.append(iconSvg("i-check", "ic ic-sm"));
    art.append(check);

    const cap = document.createElement("span");
    cap.className = "media-cap";
    cap.textContent = item.label || mediaTitle(item.url, `${item.kind} ${idx + 1}`);

    tile.append(art, cap);
    tile.addEventListener("click", () => {
      if (selectedMedia.has(idx)) {
        selectedMedia.delete(idx);
        tile.classList.remove("selected");
      } else {
        selectedMedia.add(idx);
        tile.classList.add("selected");
      }
      mediaSelectedEl.textContent = `${selectedMedia.size} selected`;
      updateSaveButton("idle");
    });
    mediaGrid.append(tile);
  });
  mediaSelectedEl.textContent = `${selectedMedia.size} selected`;
}

async function refreshClips() {
  const count = await renderSessionClips(paneClips, async (clip) => {
    await runtimeSend({ type: "clip:open", filename: clip.filename, destination: clip.destination }).catch(() => {});
  });
  clipsCountEl.textContent = String(count);
}

async function loadPage() {
  const generation = ++loadGeneration;
  setStatus("info", "");
  cachedMarkdown = "";
  cachedMarkdownPageKey = "";
  const inspected = await inspectActiveTab();
  if (generation !== loadGeneration) return;
  if (inspected.restricted) {
    page = null;
    spBody.hidden = true;
    spFoot.hidden = true;
    spRestricted.hidden = false;
    return;
  }
  spRestricted.hidden = true;
  spBody.hidden = false;
  spFoot.hidden = activeTab === "clips";

  const loadedPage = inspected.page;
  const loadedPageKey = `${loadedPage.tabId}:${loadedPage.url}`;
  page = loadedPage;
  titleInput.value = loadedPage.title.trim() || new URL(loadedPage.url).hostname;
  hostEl.textContent = new URL(loadedPage.url).hostname;

  allMedia = [
    ...(loadedPage.image || []).map((m) => ({ ...m, kind: "image" })),
    ...(loadedPage.video || []).map((m) => ({ ...m, kind: "video" })),
  ];
  renderMediaGrid();
  updateSaveButton("idle");

  mdPreview.textContent = "Extracting clean Markdown preview…";
  try {
    const extracted = await extractArticleMarkdown(loadedPage);
    if (generation !== loadGeneration) return;
    cachedMarkdown = extracted;
    cachedMarkdownPageKey = loadedPageKey;
    mdPreview.textContent = cachedMarkdown.slice(0, 2400) || "(Empty article body)";
  } catch (error) {
    if (generation !== loadGeneration) return;
    mdPreview.textContent = error.message;
  }
}

const settingsController = bindSettingsPanel(spSettings, {
  onSettingsChange(next) {
    settings = next;
    pdfLayout = settings.pdfLayout;
    longFormat = settings.longImageFormat;
    populateDestinations(destSelect, destIcon, destinations, settings.destination);
    switchFormat(activeFormat);
  },
  onHostChecked(reply) {
    if (reply?.destinations?.length) {
      destinations = reply.destinations;
      populateDestinations(destSelect, destIcon, destinations, settings.destination);
      settingsController.refreshControls(destinations);
    }
  },
});

document.querySelectorAll(".sp-tab").forEach((b) => b.addEventListener("click", () => switchTab(b.dataset.tab)));
document.querySelectorAll("[data-fmt]").forEach((b) => b.addEventListener("click", () => switchFormat(b.dataset.fmt)));

document.querySelectorAll("#sp-pdf-seg button").forEach((b) => {
  b.addEventListener("click", () => {
    pdfLayout = b.dataset.val;
    document.querySelectorAll("#sp-pdf-seg button").forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
    switchFormat("pdf");
  });
});

document.querySelectorAll("#sp-long-seg button").forEach((b) => {
  b.addEventListener("click", () => {
    longFormat = b.dataset.val;
    document.querySelectorAll("#sp-long-seg button").forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
    switchFormat("longshot");
  });
});

destSelect.addEventListener("change", () => {
  setIcon(destIcon, destIconId(destSelect.value));
  updateSaveButton("idle");
});

document.querySelector("#sp-refresh").addEventListener("click", loadPage);

document.querySelector("#sp-open-settings").addEventListener("click", () => {
  spMain.hidden = true;
  spSettings.hidden = false;
  settingsController.refreshControls(destinations);
  settingsController.probeHost();
});

document.querySelector("#sp-settings-back").addEventListener("click", () => {
  spSettings.hidden = true;
  spMain.hidden = false;
});

openSavedBtn.addEventListener("click", async () => {
  if (!lastSaved) return;
  await runtimeSend({ type: "clip:open", filename: lastSaved.filename, destination: lastSaved.destination }).catch(() => {});
});

saveBtn.addEventListener("click", async () => {
  if (saving || !page) return;
  // Snapshot page, selection, and choices before any async work so tab switches or panel refreshes cannot mutate the batch.
  const snapshotPage = { ...page };
  const snapshotPageKey = `${snapshotPage.tabId}:${snapshotPage.url}`;
  const snapshotMarkdown = (cachedMarkdown && cachedMarkdownPageKey === snapshotPageKey) ? cachedMarkdown : "";
  const snapshotTab = activeTab;
  const snapshotFormat = activeFormat;
  const snapshotPdfLayout = pdfLayout;
  const snapshotLongFormat = longFormat;
  const snapshotOfflineAssets = settings.offlineAssets;
  const snapshotMediaItems = [...selectedMedia]
    .map((idx) => allMedia[idx])
    .filter(Boolean)
    .map((item) => ({ ...item }));

  if (snapshotTab === "media" && !snapshotMediaItems.length) return;

  saving = true;
  updateSaveButton("saving");
  const destId = destSelect.value;
  const destLabel = destSelect.selectedOptions[0]?.textContent || "Inbox";
  const name = titleInput.value.trim() || new URL(snapshotPage.url).hostname;

  try {
    if (snapshotTab === "media") {
      let savedCount = 0;
      let lastFile = null;
      for (const item of snapshotMediaItems) {
        const mTitle = mediaTitle(item.url, item.label || name);
        const reply = await runtimeSend({
          type: "clip:run",
          job: {
            tabId: snapshotPage.tabId,
            windowId: snapshotPage.windowId,
            kind: item.kind,
            title: mTitle,
            destination: destId,
            destLabel,
            payload: mediaClip(item.kind, item.url, mTitle, snapshotPage.url, destId),
          },
        });
        if (!reply?.ok) throw new Error(reply?.error || "Could not save media.");
        savedCount++;
        lastFile = { filename: reply.filename, destination: destId };
      }
      setStatus("ok", `Saved ${savedCount} media file${savedCount > 1 ? "s" : ""}`, lastFile);
    } else if (snapshotFormat === "longshot") {
      const reply = await runtimeSend({
        type: "clip:run",
        job: {
          tabId: snapshotPage.tabId,
          windowId: snapshotPage.windowId,
          kind: "longshot",
          title: name,
          format: snapshotLongFormat,
          destination: destId,
          destLabel,
        },
      });
      if (!reply?.ok) throw new Error(reply?.error || "Could not capture long screenshot.");
      setStatus("ok", "Saved " + reply.filename, { filename: reply.filename, destination: destId });
    } else if (snapshotFormat === "pdf") {
      const html = await extractPrintableHtml(snapshotPage);
      const reply = await runtimeSend({
        type: "clip:run",
        job: {
          tabId: snapshotPage.tabId,
          windowId: snapshotPage.windowId,
          kind: "pdf",
          title: name,
          html,
          layout: snapshotPdfLayout,
          source: snapshotPage.url,
          destination: destId,
          destLabel,
        },
      });
      if (!reply?.ok) throw new Error(reply?.error || "Could not save PDF.");
      setStatus("ok", "Saved " + reply.filename, { filename: reply.filename, destination: destId });
    } else {
      const body = snapshotMarkdown || (await extractArticleMarkdown(snapshotPage));
      const markdown = "# " + name.replace(/[\\`*_[<>\]]/g, "\\$&") + "\n\n" + body + "\n";
      const payload = { title: name, markdown, source: snapshotPage.url };
      if (snapshotOfflineAssets === false) payload.offlineAssets = false;
      if (destId !== "local") payload.destination = destId;
      const reply = await runtimeSend({
        type: "clip:run",
        job: {
          tabId: snapshotPage.tabId,
          windowId: snapshotPage.windowId,
          kind: "article",
          title: name,
          destination: destId,
          destLabel,
          payload,
        },
      });
      if (!reply?.ok) throw new Error(reply?.error || "Could not save article.");
      setStatus("ok", "Saved " + reply.filename, { filename: reply.filename, destination: destId });
    }
    updateSaveButton("saved");
    await refreshClips();
  } catch (error) {
    setStatus("err", error.message);
    updateSaveButton("idle");
  } finally {
    saving = false;
  }
});

async function init() {
  settings = await loadSettings();
  pdfLayout = settings.pdfLayout;
  longFormat = settings.longImageFormat;
  applyTheme(settings.theme);

  const ping = await runtimeSend({ type: "clip:ping" }).catch(() => null);
  if (ping?.ok && ping.destinations?.length) {
    destinations = ping.destinations;
  }
  populateDestinations(destSelect, destIcon, destinations, settings.destination);
  switchFormat("article");
  await Promise.all([loadPage(), refreshClips()]);
}

chrome.tabs?.onActivated?.addListener(() => {
  loadPage();
});

init();
