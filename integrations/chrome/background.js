import { mediaClip, mediaTitle, saveClip } from "./clip.js";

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
  await chrome.action.setBadgeText({ tabId, text: "…" });
  let result;
  try {
    const title = mediaTitle(srcUrl, tab.title || menuItemId);
    const filename = await saveClip(mediaClip(menuItemId, srcUrl, title, pageUrl));
    result = { text: "✓", message: "Saved " + filename };
  } catch (error) {
    result = { text: "!", message: error.message };
  }
  await chrome.action.setBadgeText({ tabId, text: result.text });
  await chrome.action.setTitle({ tabId, title: result.message });
});
