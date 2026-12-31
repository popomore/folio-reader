import { applyTheme, formatRelativeTime, loadSessionClips, loadSettings, saveSettings } from "./settings.js";

const HTML_LIMIT = 4 * 1024 * 1024;

export function iconSvg(id, cls = "ic") {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("class", cls);
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(ns, "use");
  use.setAttribute("href", "icons.svg#" + id);
  svg.appendChild(use);
  return svg;
}

export function setIcon(svgEl, id) {
  const use = svgEl?.querySelector("use");
  if (use) use.setAttribute("href", "icons.svg#" + id);
}

export function destIconId(destId) {
  return destId === "icloud" ? "i-icloud" : "i-inbox";
}

export function clipKindIconId(kind) {
  if (kind === "pdf") return "i-pdf";
  if (kind === "longshot") return "i-longshot";
  if (kind === "image") return "i-image";
  if (kind === "video") return "i-video";
  if (kind === "selection") return "i-quote";
  if (kind === "link") return "i-link";
  return "i-article";
}

export function runtimeSend(message) {
  return chrome.runtime.sendMessage(message);
}

export async function inspectActiveTab() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab?.url || !/^https?:\/\//i.test(tab.url)) {
    return { restricted: true, tab };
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
        selection: getSelection()?.toString().trim() || "",
        image: media("img"),
        video: media("video"),
      };
    },
  });
  return {
    restricted: false,
    tab,
    page: { ...result, tabId: tab.id, windowId: tab.windowId },
  };
}

export async function extractArticleMarkdown(page) {
  const [{ result }] = await chrome.scripting.executeScript({
    target: { tabId: page.tabId },
    args: [page.url, HTML_LIMIT],
    func: (url, maximum) => {
      if (location.href !== url) return null;
      if (location.hostname === "mp.weixin.qq.com" &&
          document.getElementById("js_verify") && !document.getElementById("js_content")) {
        return { verification: true };
      }
      const copy = document.cloneNode(true);
      copy.querySelectorAll("script,style,link,iframe,object,embed,form,input,button,noscript,template")
        .forEach((node) => node.remove());
      const html = copy.documentElement.outerHTML;
      return { html: html.length > maximum ? "" : html, base: document.baseURI };
    },
  });
  if (result === null) throw new Error("The page changed. Reopen the clipper.");
  if (result.verification) throw new Error("Complete verification on the page before saving.");
  if (!result.html || new TextEncoder().encode(result.html).length > HTML_LIMIT) {
    throw new Error("This page is too large. Try Quote, Link, or Long Image.");
  }
  await import("./web-import.js");
  const base = /^https?:\/\//i.test(result.base) ? result.base : page.url;
  const markdown = await globalThis.FolioWebImport(result.html, base, page.url, true);
  return markdown.slice(markdown.indexOf("\n") + 1).trim();
}

export async function extractPrintableHtml(page) {
  const [{ result }] = await chrome.scripting.executeScript({
    target: { tabId: page.tabId },
    args: [page.url, 3 * 1024 * 1024],
    func: (url, maximum) => {
      if (location.href !== url) return null;
      const copy = document.cloneNode(true);
      copy.querySelectorAll("script,iframe,object,embed,noscript,template").forEach((n) => n.remove());
      const html = "<!doctype html>\n" + copy.documentElement.outerHTML;
      return { html: html.length > maximum ? "" : html };
    },
  });
  if (result === null) throw new Error("The page changed. Reopen the clipper.");
  if (!result.html || new TextEncoder().encode(result.html).length > 3 * 1024 * 1024) {
    throw new Error("This page HTML is too large for direct PDF rendering. Try Long Image or Article.");
  }
  return result.html;
}

export function populateDestinations(selectEl, iconEl, destinations, preferred) {
  const list = Array.isArray(destinations) && destinations.length
    ? destinations
    : [{ id: "local", label: "Inbox · On This Mac", kind: "inbox" }];
  selectEl.replaceChildren(...list.map((d) => new Option(d.label, d.id)));
  const match = list.some((d) => d.id === preferred) ? preferred : list[0].id;
  selectEl.value = match;
  setIcon(iconEl, destIconId(match));
}

export async function renderSessionClips(container, onOpen) {
  const clips = await loadSessionClips();
  container.replaceChildren();
  if (!clips.length) {
    const empty = document.createElement("div");
    empty.className = "restricted-body";
    const p = document.createElement("p");
    p.textContent = "Clips saved during recent sessions appear here for quick access.";
    empty.append(p);
    container.append(empty);
    return 0;
  }

  for (const clip of clips) {
    const row = document.createElement("div");
    row.className = "clip-row";

    const ic = document.createElement("span");
    ic.className = "clip-file-ic";
    ic.append(iconSvg(clipKindIconId(clip.kind), "ic"));

    const info = document.createElement("div");
    info.className = "clip-info";
    const name = document.createElement("div");
    name.className = "clip-row-name";
    name.textContent = clip.filename;
    const dest = document.createElement("div");
    dest.className = "clip-row-dest";
    dest.append(iconSvg(destIconId(clip.destination), "ic ic-sm"));
    const meta = document.createElement("span");
    meta.textContent = `${clip.destLabel || "Inbox"} · ${formatRelativeTime(clip.savedAt)}`;
    dest.append(meta);
    info.append(name, dest);

    const openBtn = document.createElement("button");
    openBtn.type = "button";
    openBtn.className = "icon-btn";
    openBtn.setAttribute("aria-label", "Open in Folio");
    openBtn.dataset.tip = "Open";
    openBtn.dataset.tipPos = "right";
    openBtn.append(iconSvg("i-open", "ic ic-sm"));
    openBtn.addEventListener("click", () => onOpen(clip));

    row.append(ic, info, openBtn);
    container.append(row);
  }
  return clips.length;
}

export function bindSettingsPanel(root, { onSettingsChange, onHostChecked }) {
  const hostIcWrap = root.querySelector("#st-host-ic");
  const hostName = root.querySelector("#st-host-name");
  const hostDesc = root.querySelector("#st-host-desc");
  const recheckBtn = root.querySelector("#st-recheck");
  const destSelect = root.querySelector("#st-dest");
  const destIc = root.querySelector("#st-dest-ic");
  const offlineSwitch = root.querySelector("#st-offline");
  const ctxSwitch = root.querySelector("#st-ctx");
  const shortcutsBtn = root.querySelector("#st-shortcuts");

  async function probeHost() {
    hostIcWrap.className = "st-ic";
    hostName.textContent = "Checking Folio.app…";
    const reply = await runtimeSend({ type: "clip:ping" }).catch(() => ({ ok: false }));
    if (reply?.ok) {
      hostIcWrap.className = "st-ic ok";
      setIcon(hostIcWrap.querySelector("svg"), "i-check");
      hostName.textContent = "Folio.app Connected";
      hostDesc.textContent = `${reply.bundle || "org.popomore.folio"} · Local only`;
      onHostChecked?.(reply);
    } else {
      hostIcWrap.className = "st-ic err";
      setIcon(hostIcWrap.querySelector("svg"), "i-alert");
      hostName.textContent = "Native Host Not Installed";
      hostDesc.textContent = "Run folio install-clipper in Terminal";
      onHostChecked?.(null);
    }
  }

  function syncMiniSeg(segSelector, value) {
    root.querySelectorAll(`${segSelector} button`).forEach((b) => {
      b.setAttribute("aria-pressed", String(b.dataset.val === value));
    });
  }

  async function refreshControls(destinations) {
    const settings = await loadSettings();
    applyTheme(settings.theme);
    populateDestinations(destSelect, destIc, destinations, settings.destination);
    offlineSwitch.setAttribute("aria-checked", String(settings.offlineAssets !== false));
    ctxSwitch.setAttribute("aria-checked", String(settings.contextMenu !== false));
    syncMiniSeg("#st-pdf-layout", settings.pdfLayout);
    syncMiniSeg("#st-long-fmt", settings.longImageFormat);
    syncMiniSeg("#st-after", settings.afterSave);
    syncMiniSeg("#st-click", settings.toolbarClick);
    syncMiniSeg("#st-theme", settings.theme);
  }

  async function update(patch) {
    const next = await saveSettings(patch);
    applyTheme(next.theme);
    await runtimeSend({ type: "settings:updated" }).catch(() => {});
    onSettingsChange?.(next);
  }

  recheckBtn.addEventListener("click", probeHost);
  destSelect.addEventListener("change", () => {
    setIcon(destIc, destIconId(destSelect.value));
    update({ destination: destSelect.value });
  });
  offlineSwitch.addEventListener("click", () => {
    const next = offlineSwitch.getAttribute("aria-checked") !== "true";
    offlineSwitch.setAttribute("aria-checked", String(next));
    update({ offlineAssets: next });
  });
  ctxSwitch.addEventListener("click", () => {
    const next = ctxSwitch.getAttribute("aria-checked") !== "true";
    ctxSwitch.setAttribute("aria-checked", String(next));
    update({ contextMenu: next });
  });

  const segMap = [
    ["#st-pdf-layout", "pdfLayout"],
    ["#st-long-fmt", "longImageFormat"],
    ["#st-after", "afterSave"],
    ["#st-click", "toolbarClick"],
    ["#st-theme", "theme"],
  ];
  for (const [selector, key] of segMap) {
    root.querySelectorAll(`${selector} button`).forEach((btn) => {
      btn.addEventListener("click", () => {
        syncMiniSeg(selector, btn.dataset.val);
        update({ [key]: btn.dataset.val });
      });
    });
  }

  shortcutsBtn?.addEventListener("click", () => {
    chrome.tabs?.create?.({ url: "chrome://extensions/shortcuts" });
  });

  return { probeHost, refreshControls };
}
