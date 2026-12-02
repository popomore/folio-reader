import { Readability } from "@mozilla/readability";

// Only detached, inert documents are parsed. Page scripts and remote assets are never loaded.
globalThis.FolioWebImport = (html, source, citation = source, allowShortArticle = false) => {
  const doc = new DOMParser().parseFromString(html, "text/html");
  const base = doc.createElement("base");
  base.href = source;
  doc.head.prepend(base);
  doc
    .querySelectorAll("script,style,iframe,object,embed,form,input,button")
    .forEach((node) => node.remove());
  const minimumLength = allowShortArticle === true ? 20 : 80;
  const article = new Readability(doc, {
    maxElemsToParse: 30000,
    charThreshold: minimumLength,
    serializer: (el) => el,
  }).parse();
  if (!article || article.textContent.trim().length < minimumLength)
    throw new Error("No readable article was found. Open the original link instead.");
  const escape = (value) => value.replace(/([\\`*_\[\]<>])/g, "\\$1");
  const codeBlocks = [];
  const render = (node) => {
    if (node.nodeType === 3) return escape(node.textContent.replace(/\s+/g, " "));
    if (node.nodeType !== 1) return "";
    const tag = node.tagName.toLowerCase();
    if (["script", "style", "iframe", "object", "embed", "form"].includes(tag)) return "";
    if (tag === "pre") {
      const code = node.textContent;
      let length = 3;
      for (const match of code.matchAll(/`+/g)) length = Math.max(length, match[0].length + 1);
      const fence = "`".repeat(length);
      const index = codeBlocks.length;
      codeBlocks.push(`${fence}\n${code}${code.endsWith("\n") ? "" : "\n"}${fence}`);
      return `\n\n\u0000FOLIO_PRE_${index}\u0000\n\n`;
    }
    if (tag === "img") {
      const label = node.getAttribute("alt") || "Image";
      try {
        const url = new URL(node.getAttribute("src"), source);
        return ["https:", "http:"].includes(url.protocol)
          ? `[${escape(label)}](<${url.href}>)`
          : "";
      } catch {
        return "";
      }
    }
    const text = [...node.childNodes].map(render).join("");
    if (/^h[1-6]$/.test(tag))
      return "\n\n" + "#".repeat(Math.max(2, Number(tag[1]))) + " " + text.trim() + "\n\n";
    if (tag === "br") return "\n";
    if (tag === "li") return "\n- " + text.trim() + "\n";
    if (tag === "a") {
      try {
        const url = new URL(node.getAttribute("href"), source);
        if (["http:", "https:", "mailto:"].includes(url.protocol))
          return `[${text}](<${url.href}>)`;
      } catch {}
      return text;
    }
    if (["p", "div", "section", "article", "blockquote", "ul", "ol", "table", "tr"].includes(tag))
      return "\n\n" + text.trim() + "\n\n";
    if (["td", "th"].includes(tag)) return text.trim() + " | ";
    return text;
  };
  const title = (article.title || "Saved Article").replace(/[\r\n]+/g, " ").trim();
  // Normalize prose without changing preformatted code.
  const body = render(article.content)
    .replace(/\n[ \t]+/g, "\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim()
    .replace(/\u0000FOLIO_PRE_(\d+)\u0000/g, (_, index) => codeBlocks[Number(index)]);
  return `# ${escape(title)}\n\nSource: <${citation}>\n\n${article.byline ? escape(article.byline) + "\n\n" : ""}${body}\n`;
};
