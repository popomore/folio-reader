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
  const tokens = link.getAttribute("rel")?.toLowerCase().split(/\s+/);
  const href = link.getAttribute("href");
  const url = href && URL.canParse(href, location.href) ? new URL(href, location.href) : null;
  if (tokens?.includes("stylesheet") && url?.protocol === "folio:" && url.host === "files") {
    link.rel = tokens.includes("alternate") ? "alternate stylesheet" : "stylesheet";
  } else {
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

// Full-height layouts often scroll the main column inside a stationary shell.
window.folioReadingRoot = () => {
  let node = document.querySelector("main, [role=main]") ?? document.body;
  while (node && node !== document.scrollingElement) {
    if (
      node.scrollHeight > node.clientHeight &&
      ["auto", "scroll", "overlay"].includes(getComputedStyle(node).overflowY)
    ) {
      return node;
    }
    node = node.parentElement;
  }
  return document.scrollingElement;
};
