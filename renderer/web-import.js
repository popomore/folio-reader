import { Readability } from "@mozilla/readability";

// Only detached, inert documents are parsed. Page scripts and remote assets are never loaded.
globalThis.FolioWebImport = (html, source, citation = source) => {
  const doc = new DOMParser().parseFromString(html, "text/html");
  const base = doc.createElement("base");
  base.href = source;
  doc.head.prepend(base);
  doc.querySelectorAll("script,style,iframe,object,embed,form,input,button").forEach(node => node.remove());
  const article = new Readability(doc, { maxElemsToParse: 30000, charThreshold: 80, serializer: el => el }).parse();
  if (!article || article.textContent.trim().length < 80) throw new Error("No readable article was found. Open the original link instead.");
  const escape = value => value.replace(/([\\`*_\[\]<>])/g, "\\$1");
  const render = node => {
    if (node.nodeType === 3) return escape(node.textContent.replace(/\s+/g, " "));
    if (node.nodeType !== 1) return "";
    const tag = node.tagName.toLowerCase();
    if (["script", "style", "iframe", "object", "embed", "form"].includes(tag)) return "";
    if (tag === "pre") return "\n\n" + "`".repeat(Math.max(3, ...(node.textContent.match(/`+/g) || []).map(x => x.length + 1))) + "\n" + node.textContent + "\n" + "`".repeat(Math.max(3, ...(node.textContent.match(/`+/g) || []).map(x => x.length + 1))) + "\n\n";
    if (tag === "img") {
      const label = node.getAttribute("alt") || "Image";
      try {
        const url = new URL(node.getAttribute("src"), source);
        return ["https:", "http:"].includes(url.protocol) ? `[${escape(label)}](<${url.href}>)` : "";
      } catch { return ""; }
    }
    const text = [...node.childNodes].map(render).join("");
    if (/^h[1-6]$/.test(tag)) return "\n\n" + "#".repeat(Math.max(2, Number(tag[1]))) + " " + text.trim() + "\n\n";
    if (tag === "br") return "\n";
    if (tag === "li") return "\n- " + text.trim() + "\n";
    if (tag === "a") {
      try {
        const url = new URL(node.getAttribute("href"), source);
        if (["http:", "https:", "mailto:"].includes(url.protocol)) return `[${text}](<${url.href}>)`;
      } catch { }
      return text;
    }
    if (["p", "div", "section", "article", "blockquote", "ul", "ol", "table", "tr"].includes(tag)) return "\n\n" + text.trim() + "\n\n";
    if (["td", "th"].includes(tag)) return text.trim() + " | ";
    return text;
  };
  const title = (article.title || "Saved Article").replace(/[\r\n]+/g, " ").trim();
  const body = render(article.content).replace(/\n[ \t]+/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
  return `# ${escape(title)}\n\nSource: <${citation}>\n\n${article.byline ? escape(article.byline) + "\n\n" : ""}${body}\n`;
};
