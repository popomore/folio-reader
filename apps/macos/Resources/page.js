// Let the table distribute spare space among its columns. Only the wrapper scrolls.
for (const table of document.querySelectorAll("article > table")) {
  const scroller = document.createElement("div");
  scroller.className = "prose-table";
  table.replaceWith(scroller);
  scroller.append(table);
}

window.folioAppearance = (scheme, size, width, font, colors, fonts) => {
  const root = document.documentElement;
  const schemeChanged = root.dataset.colorScheme !== scheme;
  const fontStyle = typeof font === "string" ? font : (font ? "editorial" : "system");
  const widthEm = width / 16;
  const proseScale = fontStyle === "editorial" ? 1.06 : 1;
  root.dataset.colorScheme = scheme;
  root.dataset.font = fontStyle;
  root.dataset.serif = String(fontStyle === "editorial");
  root.style.setProperty("--text-size", `${size}px`);
  root.style.setProperty("--reading-width", `${widthEm * size * proseScale}px`);
  for (const [name, value] of Object.entries(colors)) root.style.setProperty(name, value);
  if (fonts?.prose) root.style.setProperty("--custom-prose-font", fonts.prose);
  else root.style.removeProperty("--custom-prose-font");
  if (fonts?.code) root.style.setProperty("--custom-code-font", fonts.code);
  else root.style.removeProperty("--custom-code-font");
  let styleEl = document.getElementById("folio-user-fonts");
  if (fonts?.css) {
    if (!styleEl) {
      styleEl = document.createElement("style");
      styleEl.id = "folio-user-fonts";
      document.head.appendChild(styleEl);
    }
    if (styleEl.textContent !== fonts.css) styleEl.textContent = fonts.css;
  } else if (styleEl) {
    styleEl.textContent = "";
  }
  if (schemeChanged) window.dispatchEvent(new Event("folio-color-scheme"));
};

window.folioHeading = (id) => document.getElementById(id)?.scrollIntoView({ block: "start" });

document.addEventListener("click", (event) => {
  const anchor = event.target.closest("a[href]");
  if (anchor?.getAttribute("href").startsWith("#")) {
    event.preventDefault();
    try {
      window.folioHeading(decodeURIComponent(anchor.getAttribute("href").slice(1)));
    } catch { /* Ignore malformed fragments. */ }
  }
});

let scrollFrame;
window.addEventListener("scroll", () => {
  if (scrollFrame !== undefined) return;
  scrollFrame = requestAnimationFrame(() => {
    scrollFrame = undefined;
    window.webkit?.messageHandlers.folioScroll.postMessage(window.scrollY);
  });
}, { passive: true });
