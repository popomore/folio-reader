import { mediaClip, mediaTitle } from "./clip.js";
import { applyTheme, loadSettings } from "./settings.js";
import {
  bindSettingsPanel,
  destIconId,
  extractArticleMarkdown,
  extractPrintableHtml,
  inspectActiveTab,
  populateDestinations,
  runtimeSend,
  setIcon,
} from "./ui-shared.js";

const viewMain = document.querySelector("#view-main");
const viewSettings = document.querySelector("#view-settings");
const clipBody = document.querySelector("#clip-body");
const restrictedBody = document.querySelector("#restricted-body");
const restrictedMessage = document.querySelector("#restricted-message");
const modes = document.querySelector("#modes");
const title = document.querySelector("#title");
const sourceHost = document.querySelector("#source-host");
const modeMetaIc = document.querySelector("#mode-meta-ic");
const modeMetaText = document.querySelector("#mode-meta-text");
const contextBox = document.querySelector("#context-box");
const previewSelection = document.querySelector("#preview-selection");
const previewLink = document.querySelector("#preview-link");
const mediaBlock = document.querySelector("#media-block");
const mediaThumbImg = document.querySelector("#media-thumb-img");
const mediaThumbIc = document.querySelector("#media-thumb-ic");
const mediaName = document.querySelector("#media-name");
const mediaSub = document.querySelector("#media-sub");
const files = document.querySelector("#media-files");
const destination = document.querySelector("#destination");
const destIcon = document.querySelector("#dest-icon");
const save = document.querySelector("#save");
const saveSpinner = document.querySelector("#save-spinner");
const saveIcon = document.querySelector("#save-icon");
const saveLabel = document.querySelector("#save-label");
const statusBanner = document.querySelector("#status-banner");
const statusText = document.querySelector("#status");
const btnOpenSaved = document.querySelector("#btn-open-saved");
const installChip = document.querySelector("#install-chip");
const copyCmd = document.querySelector("#copy-cmd");
const copyCmdIc = document.querySelector("#copy-cmd-ic");

let page;
let pageTitle = "";
let pageMedia = [];
let settings;
let destinations = [{ id: "local", label: "Inbox · On This Mac", kind: "inbox" }];
let saving = false;
let thumbToken = 0;
let lastSaved = null;

function enable(enabled, saveEnabled = enabled) {
  title.disabled = modes.disabled = files.disabled = destination.disabled = !enabled;
  save.disabled = !saveEnabled;
}

function setStatus(kind, message, savedFile = null) {
  statusText.textContent = message || "";
  statusBanner.hidden = !message;
  statusBanner.className = "status-banner " + kind;
  installChip.hidden = !(kind === "err" && message && message.includes("folio install-clipper"));
  lastSaved = savedFile;
  btnOpenSaved.hidden = !savedFile;
}

function currentMode() {
  return modes.querySelector(":checked")?.value || "article";
}

function setSaveButton(state) {
  const mode = currentMode();
  save.classList.toggle("is-saved", state === "saved");
  saveSpinner.hidden = state !== "saving";
  saveIcon.hidden = state === "saving";
  if (state === "saving") {
    saveLabel.textContent =
      mode === "pdf" ? "Rendering PDF…" :
      mode === "longshot" ? "Capturing…" : "Saving…";
    return;
  }
  if (state === "saved") {
    setIcon(saveIcon, "i-check");
    saveLabel.textContent = "Saved";
    return;
  }
  if (state === "retry") {
    setIcon(saveIcon, "i-retry");
    saveLabel.textContent = "Retry Save";
    return;
  }
  const destShort = destination.value === "icloud" ? "iCloud Inbox" : "Inbox";
  if (mode === "pdf") {
    setIcon(saveIcon, "i-pdf");
    saveLabel.textContent = "Save PDF to " + destShort;
  } else if (mode === "longshot") {
    setIcon(saveIcon, "i-longshot");
    saveLabel.textContent = "Save Long Image";
  } else {
    setIcon(saveIcon, destIconId(destination.value));
    saveLabel.textContent = "Save to " + destShort;
  }
}

function updateMediaPreview() {
  const selected = pageMedia[files.selectedIndex] || pageMedia[0];
  if (!selected) return;
  const fallback = mediaTitle(selected.url, selected.kind + " " + (files.selectedIndex + 1));
  mediaName.textContent = selected.label || fallback;
  mediaSub.textContent = selected.url.replace(/^https?:\/\//i, "");
  title.value = mediaTitle(selected.url, page.title);

  mediaThumbImg.hidden = true;
  mediaThumbIc.hidden = false;
  setIcon(mediaThumbIc, selected.kind === "video" ? "i-video" : "i-image");

  const token = ++thumbToken;
  if (selected.kind === "image" && /^https?:\/\//i.test(selected.url)) {
    mediaThumbImg.onload = () => {
      if (token !== thumbToken) return;
      mediaThumbIc.hidden = true;
      mediaThumbImg.hidden = false;
    };
    mediaThumbImg.onerror = () => {
      if (token !== thumbToken) return;
      mediaThumbImg.hidden = true;
      mediaThumbIc.hidden = false;
    };
    mediaThumbImg.src = selected.url;
  } else {
    mediaThumbImg.removeAttribute("src");
  }
}

function showMode() {
  if (!page) return;
  const kind = currentMode();
  const isMedia = kind === "media";
  files.replaceChildren(...(isMedia ? pageMedia : []).map(({ url, label, kind: mKind }, index) =>
    new Option(`${index + 1}. [${mKind === "video" ? "Video" : "Image"}] ${label || mediaTitle(url, mKind + " " + (index + 1))}`, url)));
  files.hidden = !isMedia || pageMedia.length < 2;

  const hasContext = kind === "selection" || kind === "link" || isMedia;
  contextBox.hidden = !hasContext;
  previewSelection.hidden = kind !== "selection";
  previewLink.hidden = kind !== "link";
  mediaBlock.hidden = !isMedia;

  if (kind === "article") {
    title.value = pageTitle;
    setIcon(modeMetaIc, "i-assets");
    modeMetaText.textContent = settings.offlineAssets !== false ? "Offline .assets" : "Markdown only";
  } else if (kind === "pdf") {
    title.value = pageTitle;
    setIcon(modeMetaIc, "i-pdf");
    modeMetaText.textContent = settings.pdfLayout === "single" ? "Vector PDF · Single" : "Vector PDF · A4";
  } else if (kind === "longshot") {
    title.value = pageTitle;
    setIcon(modeMetaIc, "i-longshot");
    modeMetaText.textContent = settings.longImageFormat === "webp" ? "Full-page WebP" : "Full-page PNG";
  } else if (kind === "selection") {
    title.value = pageTitle;
    setIcon(modeMetaIc, "i-quote");
    modeMetaText.textContent = "Selection";
    previewSelection.textContent = page.selection;
  } else if (kind === "link") {
    title.value = pageTitle;
    setIcon(modeMetaIc, "i-link");
    modeMetaText.textContent = "Bookmark .md";
    previewLink.textContent = "Source: <" + page.url + ">";
  } else {
    setIcon(modeMetaIc, "i-image");
    modeMetaText.textContent = `${pageMedia.length} item${pageMedia.length > 1 ? "s" : ""}`;
    updateMediaPreview();
  }
  setSaveButton("idle");
}

function showRestricted(message) {
  clipBody.hidden = true;
  restrictedBody.hidden = false;
  if (message) restrictedMessage.textContent = message;
}

const settingsController = bindSettingsPanel(viewSettings, {
  onSettingsChange(next) {
    settings = next;
    populateDestinations(destination, destIcon, destinations, settings.destination);
    showMode();
  },
  onHostChecked(reply) {
    if (reply?.destinations?.length) {
      destinations = reply.destinations;
      populateDestinations(destination, destIcon, destinations, settings.destination);
      settingsController.refreshControls(destinations);
    }
  },
});

document.querySelector("#btn-open-settings").addEventListener("click", () => {
  viewMain.hidden = true;
  viewSettings.hidden = false;
  settingsController.refreshControls(destinations);
  settingsController.probeHost();
});

document.querySelector("#btn-settings-back").addEventListener("click", () => {
  viewSettings.hidden = true;
  viewMain.hidden = false;
});

document.querySelector("#btn-open-sidepanel").addEventListener("click", async () => {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab?.windowId && chrome.sidePanel?.open) {
    await chrome.sidePanel.open({ windowId: tab.windowId }).catch(() => {});
    window.close();
  }
});

modes.addEventListener("change", () => {
  save.disabled = false;
  setStatus("info", "");
  showMode();
});

files.addEventListener("change", () => {
  save.disabled = false;
  setSaveButton("idle");
  updateMediaPreview();
});

destination.addEventListener("change", () => {
  setIcon(destIcon, destIconId(destination.value));
  save.disabled = false;
  setSaveButton("idle");
});

title.addEventListener("input", () => {
  if (save.classList.contains("is-saved")) {
    save.disabled = false;
    setSaveButton("idle");
  }
});

title.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.isComposing && !saving && !save.disabled) {
    event.preventDefault();
    save.click();
  }
});

copyCmd.addEventListener("click", () => {
  navigator.clipboard?.writeText("folio install-clipper").catch(() => {});
  setIcon(copyCmdIc, "i-check");
  setTimeout(() => setIcon(copyCmdIc, "i-copy"), 1400);
});

btnOpenSaved.addEventListener("click", async () => {
  if (!lastSaved) return;
  await runtimeSend({ type: "clip:open", filename: lastSaved.filename, destination: lastSaved.destination }).catch(() => {});
});

save.addEventListener("click", async () => {
  if (saving) return;
  const name = title.value.trim();
  if (!name) {
    setStatus("err", "Enter a title before saving.");
    title.focus();
    return;
  }
  saving = true;
  enable(false);
  setSaveButton("saving");
  const mode = currentMode();
  const destId = destination.value;
  const destLabel = destination.selectedOptions[0]?.textContent || "Inbox";
  setStatus("info",
    mode === "pdf" ? "Rendering webpage to vector PDF…" :
    mode === "longshot" ? "Scrolling & stitching full-page screenshot…" :
    mode === "article" ? "Extracting article and offline images…" :
    "Writing clip to Folio…");

  try {
    let job;
    if (mode === "longshot") {
      job = {
        tabId: page.tabId,
        windowId: page.windowId,
        kind: "longshot",
        title: name,
        format: settings.longImageFormat,
        destination: destId,
        destLabel,
      };
    } else if (mode === "pdf") {
      const html = await extractPrintableHtml(page);
      job = {
        tabId: page.tabId,
        windowId: page.windowId,
        kind: "pdf",
        title: name,
        html,
        layout: settings.pdfLayout,
        source: page.url,
        destination: destId,
        destLabel,
      };
    } else if (mode === "media") {
      const selected = pageMedia[files.selectedIndex] || pageMedia[0];
      if (!selected) throw new Error("No media selected.");
      job = {
        tabId: page.tabId,
        windowId: page.windowId,
        kind: selected.kind,
        title: name,
        destination: destId,
        destLabel,
        payload: mediaClip(selected.kind, selected.url, name, page.url, destId),
      };
    } else {
      const source = "Source: <" + page.url + ">";
      const body = mode === "article"
        ? await extractArticleMarkdown(page)
        : mode === "selection"
          ? source + "\n\n" + page.selection.replace(/[\\`*_[<>\]#|~]/g, "\\$&")
          : source;
      const markdown = "# " + name.replace(/[\\`*_[<>\]]/g, "\\$&") + "\n\n" + body + "\n";
      const payload = { title: name, markdown };
      if (mode === "article") {
        payload.source = page.url;
        if (settings.offlineAssets === false) payload.offlineAssets = false;
      }
      if (destId !== "local") payload.destination = destId;
      job = {
        tabId: page.tabId,
        windowId: page.windowId,
        kind: mode,
        title: name,
        destination: destId,
        destLabel,
        payload,
      };
    }

    const reply = await runtimeSend({ type: "clip:run", job });
    if (!reply?.ok) throw new Error(reply?.error || "Folio could not save this clip.");
    setStatus("ok", "Saved " + reply.filename, { filename: reply.filename, destination: destId });
    setSaveButton("saved");
    enable(true, false);
  } catch (error) {
    setStatus("err", error.message);
    setSaveButton("retry");
    enable(true);
  } finally {
    saving = false;
  }
});

async function init() {
  settings = await loadSettings();
  applyTheme(settings.theme);

  const pingPromise = runtimeSend({ type: "clip:ping" }).catch(() => null);
  const inspected = await inspectActiveTab();
  if (inspected.restricted) {
    showRestricted();
    return;
  }

  page = inspected.page;
  pageTitle = page.title.trim() || new URL(page.url).hostname;
  sourceHost.textContent = new URL(page.url).hostname;
  pageMedia = [
    ...(page.image || []).map((m) => ({ ...m, kind: "image" })),
    ...(page.video || []).map((m) => ({ ...m, kind: "video" })),
  ];

  const optSel = document.querySelector("#opt-selection");
  optSel.hidden = !page.selection;
  if (page.selection) optSel.querySelector("input").checked = true;
  document.querySelector("#opt-media").hidden = !pageMedia.length;

  const ping = await pingPromise;
  if (ping?.ok && ping.destinations?.length) {
    destinations = ping.destinations;
  }
  populateDestinations(destination, destIcon, destinations, settings.destination);
  showMode();

  const badge = await chrome.action.getBadgeText({ tabId: page.tabId }).catch(() => "");
  const badgeTitle = badge ? await chrome.action.getTitle({ tabId: page.tabId }).catch(() => "") : "";
  setStatus(badge === "!" ? "err" : badge === "✓" ? "ok" : "info", badgeTitle);
  if (badge) {
    await chrome.action.setBadgeText({ tabId: page.tabId, text: "" }).catch(() => {});
    await chrome.action.setTitle({ tabId: page.tabId, title: "Clip to Folio" }).catch(() => {});
  }
  enable(true);
}

init().catch(() => {
  showRestricted("Chrome couldn’t read this page. Try another web page.");
});
