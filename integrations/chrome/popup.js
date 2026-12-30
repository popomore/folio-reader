import { mediaClip, mediaTitle, saveClip } from "./clip.js";

const title = document.querySelector("#title");
const modes = document.querySelector("fieldset");
const files = document.querySelector("select");
const save = document.querySelector("button");
const status = document.querySelector("p");
const limit = 4 * 1024 * 1024;
let page;
let pageTitle;

function enable(enabled) {
  title.disabled = modes.disabled = files.disabled = save.disabled = !enabled;
}

function showMode() {
  const kind = modes.querySelector(":checked").value;
  const media = kind === "image" || kind === "video" ? page[kind] : [];
  files.replaceChildren(...media.map(({ url, label }, index) =>
    new Option(label || mediaTitle(url, kind + " " + (index + 1)), url)));
  files.hidden = media.length < 2;
  title.value = media.length ? mediaTitle(files.value, page.title) : pageTitle;
}

modes.addEventListener("change", showMode);
files.addEventListener("change", () => { title.value = mediaTitle(files.value, page.title); });

async function capture() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab?.url || !/^https?:\/\//i.test(tab.url)) {
    status.textContent = "Open a web page to clip it.";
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
  for (const kind of ["selection", "image", "video"]) {
    const option = modes.querySelector('[value="' + kind + '"]');
    option.parentElement.hidden = !page[kind]?.length;
    if (kind === "selection" && page.selection) option.checked = true;
  }
  showMode();
  const badge = await chrome.action.getBadgeText({ tabId: tab.id });
  status.textContent = badge ? await chrome.action.getTitle({ tabId: tab.id }) : "";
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
  const name = title.value.trim();
  if (!name) {
    status.textContent = "Enter a title.";
    title.focus();
    return;
  }
  enable(false);
  status.textContent = "Saving…";
  try {
    const mode = modes.querySelector(":checked").value;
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
    status.textContent = "Saved " + await saveClip(message);
    save.textContent = "Saved";
  } catch (error) {
    status.textContent = error.message;
    enable(true);
  }
});

capture().catch(() => {
  status.textContent = "Chrome couldn’t read this page. Try another web page.";
});
