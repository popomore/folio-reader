import { mediaClip, mediaTitle, saveClip } from "./clip.js";

const BADGE_COLORS = {
  saving: "#a3482e",
  ok: "#3a6b48",
  error: "#b23a2c",
};

async function setBadge(tabId, text, color, title) {
  await chrome.action.setBadgeBackgroundColor({ tabId, color });
  await chrome.action.setBadgeTextColor?.({ tabId, color: "#fcfbf8" });
  await chrome.action.setBadgeText({ tabId, text });
  if (title !== undefined) {
    await chrome.action.setTitle({ tabId, title });
  }
}

chrome.runtime.onInstalled.addListener(() => {
  for (const kind of ["image", "video"]) {
    chrome.contextMenus.create({
      id: kind,
      title: "Save " + kind + " to Folio",
      contexts: [kind],
      documentUrlPatterns: ["http://*/*", "https://*/*"],
    });
  }
});

chrome.contextMenus.onClicked.addListener(async ({ menuItemId, srcUrl, pageUrl }, tab) => {
  const tabId = tab.id;
  await setBadge(tabId, "…", BADGE_COLORS.saving, "Saving to Folio Inbox…");
  let result;
  try {
    const title = mediaTitle(srcUrl, tab.title || menuItemId);
    const filename = await saveClip(mediaClip(menuItemId, srcUrl, title, pageUrl));
    result = { text: "✓", color: BADGE_COLORS.ok, message: "Saved " + filename };
  } catch (error) {
    result = { text: "!", color: BADGE_COLORS.error, message: error.message };
  }
  await setBadge(tabId, result.text, result.color, result.message);
});
