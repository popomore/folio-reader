import DOMPurify from "dompurify";

// The host supplies only escaped text. Sanitize the whole document offscreen so
// that selectors on html, body and their direct children still match.
const source = document.querySelector("template").content.textContent;
const root = DOMPurify.sanitize(source, {
  WHOLE_DOCUMENT: true,
  RETURN_DOM: true,
  ADD_TAGS: ["link"],
  FORBID_TAGS: ["base", "meta", "iframe", "object", "embed", "script"],
  FORBID_ATTR: ["action", "formaction", "autofocus", "contenteditable", "ping"],
});

// A link can also be a preconnect, preload or DNS hint. Only attach local CSS.
for (const link of root.querySelectorAll("link")) {
  const href = link.getAttribute("href");
  const url = href && URL.canParse(href, location.href) ? new URL(href, location.href) : null;
  if (
    link.getAttribute("rel")?.trim().toLowerCase() !== "stylesheet" ||
    url?.protocol !== "folio:" ||
    url.host !== "files"
  ) {
    link.remove();
  }
}
for (const control of root.querySelectorAll("input, button, select, textarea")) {
  control.disabled = true;
}

// Keep the host's CSP and viewport. Adopt sanitized nodes without reparsing HTML.
for (const attr of root.attributes) document.documentElement.setAttribute(attr.name, attr.value);
const head = root.querySelector("head");
while (head?.firstChild) document.head.append(head.firstChild);
document.body.replaceWith(root.querySelector("body") ?? document.createElement("body"));

window.folioHeading = (id) => document.getElementById(id)?.scrollIntoView({ block: "start" });
window.addEventListener(
  "scroll",
  () => window.webkit?.messageHandlers.folioScroll.postMessage(window.scrollY),
  { passive: true },
);
