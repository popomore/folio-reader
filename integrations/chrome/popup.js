import { mediaClip, mediaTitle, saveClip } from "./clip.js";

const clipBody = document.querySelector("#clip-body");
const restrictedBody = document.querySelector("#restricted-body");
const restrictedMessage = document.querySelector("#restricted-message");
const sourceRow = document.querySelector("#source-row");
const sourceUrl = document.querySelector("#source-url");
const title = document.querySelector("#title");
const titleCounter = document.querySelector("#title-counter");
const modes = document.querySelector("fieldset");
const modeBar = document.querySelector(".mode-bar");
const modeCount = document.querySelector("#mode-count");
const files = document.querySelector("#media-files");
const contextBox = document.querySelector("#context-box");
const noteArticle = document.querySelector("#note-article");
const previewSelection = document.querySelector("#preview-selection");
const previewLink = document.querySelector("#preview-link");
const mediaBlock = document.querySelector("#media-block");
const mediaThumbImg = document.querySelector("#media-thumb-img");
const mediaThumbImageIcon = document.querySelector("#media-thumb-image-icon");
const mediaThumbVideoIcon = document.querySelector("#media-thumb-video-icon");
const mediaName = document.querySelector("#media-name");
const mediaSub = document.querySelector("#media-sub");
const save = document.querySelector("#save");
const saveSpinner = document.querySelector("#save-spinner");
const saveCheck = document.querySelector("#save-check");
const saveLabel = document.querySelector("#save-label");
const statusBanner = document.querySelector("#status-banner");
const status = document.querySelector("#status");
const installChip = document.querySelector("#install-chip");
const copyCmd = document.querySelector("#copy-cmd");

const limit = 4 * 1024 * 1024;
let page;
let pageTitle;
let saving = false;
let thumbToken = 0;

function enable(enabled, saveEnabled = enabled) {
  title.disabled = modes.disabled = files.disabled = !enabled;
  save.disabled = !saveEnabled;
}

function updateCounter() {
  const length = title.value.length;
  titleCounter.textContent = length > 180 ? `${length}/240` : "";
}

function setStatus(kind, message) {
  status.textContent = message || "";
  statusBanner.hidden = !message;
  statusBanner.className = "status-banner " + kind;
  installChip.hidden = !(kind === "err" && message && message.includes("folio install-clipper"));
}

function setSaveState(state) {
  save.classList.toggle("is-saved", state === "saved");
  saveSpinner.hidden = state !== "saving";
  saveCheck.hidden = state !== "saved";
  saveLabel.textContent =
    state === "saving" ? "Saving…" :
    state === "saved" ? "Saved to Inbox" :
    state === "retry" ? "Retry Save" :
    "Save to Inbox";
}

function showRestricted(message) {
  clipBody.hidden = true;
  restrictedBody.hidden = false;
  if (message) restrictedMessage.textContent = message;
}

function updateMediaPreview(kind, media) {
  const selected = media[files.selectedIndex] || media[0];
  if (!selected) return;
  const fallback = mediaTitle(selected.url, kind + " " + (files.selectedIndex + 1));
  mediaName.textContent = selected.label || fallback;
  mediaSub.textContent = selected.url.replace(/^https?:\/\//i, "");
  title.value = mediaTitle(selected.url, page.title);
  updateCounter();

  mediaThumbImg.hidden = true;
  mediaThumbImageIcon.hidden = kind !== "image";
  mediaThumbVideoIcon.hidden = kind !== "video";

  const token = ++thumbToken;
  if (kind === "image" && /^https?:\/\//i.test(selected.url)) {
    mediaThumbImg.onload = () => {
      if (token !== thumbToken) return;
      mediaThumbImageIcon.hidden = true;
      mediaThumbImg.hidden = false;
    };
    mediaThumbImg.onerror = () => {
      if (token !== thumbToken) return;
      mediaThumbImg.hidden = true;
      mediaThumbImageIcon.hidden = false;
    };
    mediaThumbImg.src = selected.url;
  } else {
    mediaThumbImg.removeAttribute("src");
  }
}

function showMode() {
  const kind = modes.querySelector(":checked").value;
  const media = kind === "image" || kind === "video" ? page[kind] : [];
  files.replaceChildren(...media.map(({ url, label }, index) =>
    new Option(`${index + 1}. ${label || mediaTitle(url, kind + " " + (index + 1))}`, url)));
  files.hidden = media.length < 2;

  contextBox.hidden = false;
  noteArticle.hidden = kind !== "article";
  previewSelection.hidden = kind !== "selection";
  previewLink.hidden = kind !== "link";
  mediaBlock.hidden = !(kind === "image" || kind === "video");
  modeCount.textContent = media.length ? `${media.length} ${kind}${media.length > 1 ? "s" : ""} found` : "";

  if (kind === "image" || kind === "video") {
    updateMediaPreview(kind, media);
  } else {
    title.value = pageTitle;
    updateCounter();
    if (kind === "selection") {
      previewSelection.textContent = page.selection;
    } else if (kind === "link") {
      previewLink.textContent = "Source: <" + page.url + ">";
    }
  }
}

modes.addEventListener("change", () => {
  setSaveState("idle");
  save.disabled = false;
  setStatus("info", "");
  showMode();
});

files.addEventListener("change", () => {
  const kind = modes.querySelector(":checked").value;
  setSaveState("idle");
  save.disabled = false;
  updateMediaPreview(kind, page[kind] || []);
});

title.addEventListener("input", () => {
  updateCounter();
  if (save.classList.contains("is-saved")) {
    setSaveState("idle");
    save.disabled = false;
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
  copyCmd.textContent = "Copied";
  setTimeout(() => { copyCmd.textContent = "Copy"; }, 1400);
});

async function capture() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab?.url || !/^https?:\/\//i.test(tab.url)) {
    showRestricted("Open an HTTP or HTTPS web page to clip articles, selections, links, images, or videos to Folio Inbox.");
    return;
  }
  const [{ result }] = await chrome.scripting.executeScript({
    target: { tabId: tab.id },
    func: () => {
      function media(selector) {
        const items = new Map();
        for (const node of document.querySelectorAll(selector)) {
          const url = node.currentSrc || node.src || node.querySelector("source")?.src;
          if (!url || items.has(url)) continue;
          items.set(url, { url, label: node.alt || node.title || "" });
          if (items.size === 100) break;
        }
        return [...items.values()];
      }
      return {
        url: location.href,
        title: document.title,
        selection: getSelection()?.toString().trim(),
        image: media("img"),
        video: media("video"),
      };
    },
  });
  page = { ...result, tabId: tab.id };
  pageTitle = page.title.trim() || new URL(page.url).hostname;
  sourceUrl.textContent = page.url.replace(/^https?:\/\//i, "");
  sourceRow.title = page.url;
  sourceRow.hidden = false;

  for (const kind of ["selection", "image", "video"]) {
    const option = modes.querySelector('[value="' + kind + '"]');
    option.parentElement.hidden = !page[kind]?.length;
    if (kind === "selection" && page.selection) option.checked = true;
  }
  const visibleModes = modeBar.querySelectorAll(".mode-option:not([hidden])").length;
  modeBar.classList.toggle("compact", visibleModes >= 5);
  showMode();

  const badge = await chrome.action.getBadgeText({ tabId: tab.id });
  const badgeTitle = badge ? await chrome.action.getTitle({ tabId: tab.id }) : "";
  setStatus(badge === "!" ? "err" : badge === "✓" ? "ok" : "info", badgeTitle);
  if (badge) {
    await chrome.action.setBadgeText({ tabId: tab.id, text: "" });
    await chrome.action.setTitle({ tabId: tab.id, title: "Clip to Folio" });
  }
  enable(true);
}

async function article() {
  const [{ result }] = await chrome.scripting.executeScript({
    target: { tabId: page.tabId },
    args: [page.url, limit],
    func: (url, maximum) => {
      if (location.href !== url) return null;
      if (location.hostname === "mp.weixin.qq.com" &&
          document.getElementById("js_verify") && !document.getElementById("js_content")) {
        return { verification: true };
      }
      const copy = document.cloneNode(true);
      copy.querySelectorAll("script,style,link,iframe,object,embed,form,input,button,noscript,template")
        .forEach(node => node.remove());
      const html = copy.documentElement.outerHTML;
      return { html: html.length > maximum ? "" : html, base: document.baseURI };
    },
  });
  if (result === null) throw new Error("The page changed. Reopen the clipper.");
  if (result.verification) throw new Error("Complete verification on the page before saving.");
  if (!result.html || new TextEncoder().encode(result.html).length > limit) {
    throw new Error("This page is too large. Try Selection or Link.");
  }
  await import("./web-import.js");
  const base = /^https?:\/\//i.test(result.base) ? result.base : page.url;
  const markdown = await globalThis.FolioWebImport(result.html, base, page.url, true);
  return markdown.slice(markdown.indexOf("\n") + 1).trim();
}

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
  setSaveState("saving");
  const mode = modes.querySelector(":checked").value;
  setStatus("info", mode === "article"
    ? "Extracting article and downloading offline images…"
    : "Writing clip to local Folio Inbox…");
  try {
    let message;
    if (mode === "image" || mode === "video") {
      message = mediaClip(mode, files.value, name, page.url);
    } else {
      const source = "Source: <" + page.url + ">";
      const body = mode === "article" ? await article() :
        mode === "selection" ? source + "\n\n" + page.selection.replace(/[\\`*_[<>\]#|~]/g, "\\$&") : source;
      const markdown = "# " + name.replace(/[\\`*_[<>\]]/g, "\\$&") + "\n\n" + body + "\n";
      message = { title: name, markdown };
      if (mode === "article") message.source = page.url;
    }
    const savedName = await saveClip(message);
    setStatus("ok", "Saved " + savedName);
    setSaveState("saved");
    enable(true, false);
  } catch (error) {
    setStatus("err", error.message);
    setSaveState("retry");
    enable(true);
  } finally {
    saving = false;
  }
});

capture().catch(() => {
  showRestricted("Chrome couldn’t read this page. Try another web page.");
});
