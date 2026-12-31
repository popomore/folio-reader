import { captureLongImage, mediaClip, mediaTitle, openSavedClip, pingHost, saveBinaryClip, saveClip } from "./clip.js";
import { loadSettings, recordSessionClip } from "./settings.js";

const BADGE_COLORS = {
  saving: "#a3482e",
  ok: "#3a6b48",
  error: "#b23a2c",
};

async function setBadge(tabId, text, color, title) {
  if (!tabId) return;
  await chrome.action.setBadgeBackgroundColor({ tabId, color }).catch(() => {});
  await chrome.action.setBadgeTextColor?.({ tabId, color: "#fcfbf8" }).catch(() => {});
  await chrome.action.setBadgeText({ tabId, text }).catch(() => {});
  if (title !== undefined) {
    await chrome.action.setTitle({ tabId, title }).catch(() => {});
  }
}

async function syncContextMenus(enabled) {
  await chrome.contextMenus.removeAll().catch(() => {});
  if (!enabled) return;
  for (const kind of ["image", "video"]) {
    chrome.contextMenus.create({
      id: kind,
      title: "Save " + kind + " to Folio",
      contexts: [kind],
      documentUrlPatterns: ["http://*/*", "https://*/*"],
    });
  }
}

async function syncBehavior() {
  const settings = await loadSettings();
  await syncContextMenus(settings.contextMenu !== false);
  await chrome.sidePanel?.setPanelBehavior?.({
    openPanelOnActionClick: settings.toolbarClick === "sidepanel",
  }).catch(() => {});
}

async function showPageToast(tabId, filename, destLabel, isError = false) {
  if (!tabId) return;
  await chrome.scripting.executeScript({
    target: { tabId },
    args: [filename, destLabel, isError],
    func: (titleText, subText, failed) => {
      const hostId = "__folio_clipper_toast_host";
      document.getElementById(hostId)?.remove();
      const host = document.createElement("div");
      host.id = hostId;
      host.style.cssText = "position:fixed;right:18px;bottom:18px;z-index:2147483647;pointer-events:auto;";
      const shadow = host.attachShadow({ mode: "closed" });
      const style = document.createElement("style");
      style.textContent = `
        :host { color-scheme: light dark; }
        .t {
          display:flex;align-items:center;gap:10px;max-width:340px;
          padding:10px 12px;border-radius:11px;
          background:light-dark(#f3efe9,#181615);
          color:light-dark(#1f1b18,#ece6df);
          border:1px solid light-dark(rgba(31,27,24,.16),rgba(236,230,223,.18));
          box-shadow:0 12px 30px -8px rgba(0,0,0,.28);
          font:13px/1.35 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;
        }
        .dot {
          width:22px;height:22px;border-radius:50%;display:grid;place-items:center;flex-shrink:0;
          font-weight:700;font-size:12px;
          background:${failed ? "light-dark(rgba(178,58,44,.12),rgba(234,125,112,.16))" : "light-dark(rgba(58,107,72,.12),rgba(121,184,133,.16))"};
          color:${failed ? "light-dark(#b23a2c,#ea7d70)" : "light-dark(#3a6b48,#79b885)"};
        }
        .copy { min-width:0;flex:1; }
        .name { font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap; }
        .sub { font-size:11.5px;color:light-dark(#6c635b,#aca49b);margin-top:1px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap; }
      `;
      const card = document.createElement("div");
      card.className = "t";
      const dot = document.createElement("span");
      dot.className = "dot";
      dot.textContent = failed ? "!" : "✓";
      const copy = document.createElement("div");
      copy.className = "copy";
      const nameEl = document.createElement("div");
      nameEl.className = "name";
      nameEl.textContent = failed ? "Could not save clip" : "Saved " + titleText;
      const subEl = document.createElement("div");
      subEl.className = "sub";
      subEl.textContent = subText;
      copy.append(nameEl, subEl);
      card.append(dot, copy);
      shadow.append(style, card);
      document.documentElement.append(host);
      setTimeout(() => host.remove(), 4200);
    },
  }).catch(() => {});
}

async function runClipJob(job) {
  const { tabId, windowId, kind, title, destination, destLabel } = job;
  await setBadge(tabId, "…", BADGE_COLORS.saving, "Saving to Folio…");
  try {
    let filename;
    if (kind === "longshot") {
      const format = job.format === "webp" ? "webp" : "png";
      const shot = await captureLongImage(tabId, windowId, format);
      filename = await saveBinaryClip({ title, format, bytes: shot.bytes, destination });
    } else if (kind === "pdf") {
      const payload = {
        title,
        pdf: { html: job.html, layout: job.layout || "a4" },
        source: job.source,
      };
      if (destination && destination !== "local") payload.destination = destination;
      filename = await saveClip(payload);
    } else {
      filename = await saveClip(job.payload);
    }

    const label = destLabel || (destination === "icloud" ? "iCloud Inbox" : "Inbox · On This Mac");
    await recordSessionClip({
      filename,
      destination: destination || "local",
      destLabel: label,
      kind: kind || "article",
    });
    await setBadge(tabId, "✓", BADGE_COLORS.ok, "Saved " + filename);

    const settings = await loadSettings();
    if (settings.afterSave === "open") {
      await openSavedClip(filename, destination).catch(() => {});
    } else {
      await showPageToast(tabId, filename, label, false);
    }
    return { ok: true, filename };
  } catch (error) {
    await setBadge(tabId, "!", BADGE_COLORS.error, error.message);
    await showPageToast(tabId, "", error.message, true);
    return { ok: false, error: error.message };
  }
}

chrome.runtime.onInstalled.addListener(() => {
  syncBehavior();
});

chrome.runtime.onStartup?.addListener(() => {
  syncBehavior();
});

chrome.contextMenus.onClicked.addListener(async ({ menuItemId, srcUrl, pageUrl }, tab) => {
  const settings = await loadSettings();
  const title = mediaTitle(srcUrl, tab.title || menuItemId);
  const payload = mediaClip(menuItemId, srcUrl, title, pageUrl, settings.destination);
  await runClipJob({
    tabId: tab.id,
    windowId: tab.windowId,
    kind: menuItemId,
    title,
    destination: settings.destination,
    payload,
  });
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message?.type) return false;

  if (message.type === "clip:run") {
    runClipJob(message.job).then(sendResponse);
    return true;
  }
  if (message.type === "clip:ping") {
    pingHost()
      .then((reply) => sendResponse({ ok: true, ...reply }))
      .catch((error) => sendResponse({ ok: false, error: error.message }));
    return true;
  }
  if (message.type === "clip:open") {
    openSavedClip(message.filename, message.destination)
      .then(() => sendResponse({ ok: true }))
      .catch((error) => sendResponse({ ok: false, error: error.message }));
    return true;
  }
  if (message.type === "settings:updated") {
    syncBehavior().then(() => sendResponse({ ok: true }));
    return true;
  }
  return false;
});
