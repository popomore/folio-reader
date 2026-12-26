import { extract } from "webxtract";

const NO_ARTICLE_ERROR = "No readable article was found. Open the original link instead.";
const INLINE_MARKDOWN = /([\\`*_[<>\]])/g;

const escapeInline = (value) => value.replace(INLINE_MARKDOWN, "\\$1");

function safeUrl(raw, base, allowedProtocols) {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  try {
    const resolved = new URL(trimmed, base);
    return allowedProtocols.includes(resolved.protocol) ? resolved.href : null;
  } catch {
    return null;
  }
}

function findClosingTicks(text, from, count) {
  for (let i = from; i < text.length; i += 1) {
    if (text[i] !== "`") continue;
    let run = 1;
    while (text[i + run] === "`") run += 1;
    if (run === count) return i;
    i += run - 1;
  }
  return -1;
}

function parseBracketed(text, start) {
  let depth = 0;
  for (let i = start; i < text.length; i += 1) {
    const ch = text[i];
    if (ch === "\\") {
      i += 1;
      continue;
    }
    if (ch === "`") {
      let ticks = 1;
      while (text[i + ticks] === "`") ticks += 1;
      const close = findClosingTicks(text, i + ticks, ticks);
      if (close !== -1) {
        i = close + ticks - 1;
        continue;
      }
      i += ticks - 1;
      continue;
    }
    if (ch === "[") depth += 1;
    else if (ch === "]") {
      depth -= 1;
      if (depth === 0) return { content: text.slice(start + 1, i), end: i + 1 };
    }
  }
  return null;
}

function parseDestination(text, start) {
  if (text[start] !== "(") return null;
  let i = start + 1;
  while (i < text.length && /[ \t]/.test(text[i])) i += 1;
  if (i >= text.length) return null;

  let url = "";
  if (text[i] === "<") {
    i += 1;
    const urlStart = i;
    while (i < text.length && text[i] !== ">") {
      if (text[i] === "\\") i += 1;
      i += 1;
    }
    if (i >= text.length) return null;
    url = text.slice(urlStart, i);
    i += 1;
  } else {
    const urlStart = i;
    let parens = 0;
    while (i < text.length) {
      const ch = text[i];
      if (ch === "\\") {
        i += 2;
        continue;
      }
      if (/[ \t\r\n]/.test(ch)) break;
      if (ch === "(") parens += 1;
      else if (ch === ")") {
        if (parens === 0) break;
        parens -= 1;
      }
      i += 1;
    }
    url = text.slice(urlStart, i);
  }

  while (i < text.length && /[ \t]/.test(text[i])) i += 1;
  if (i < text.length && (text[i] === '"' || text[i] === "'" || text[i] === "(")) {
    const closeChar = text[i] === "(" ? ")" : text[i];
    i += 1;
    while (i < text.length && text[i] !== closeChar) {
      if (text[i] === "\\") i += 1;
      i += 1;
    }
    if (i >= text.length) return null;
    i += 1;
    while (i < text.length && /[ \t]/.test(text[i])) i += 1;
  }
  if (text[i] !== ")") return null;
  return { url, end: i + 1 };
}

function parseStandaloneImage(text) {
  if (!text.startsWith("![")) return null;
  const bracketed = parseBracketed(text, 1);
  if (!bracketed) return null;
  const destination = parseDestination(text, bracketed.end);
  if (!destination || destination.end !== text.length) return null;
  return { alt: bracketed.content, url: destination.url };
}

function rewriteInline(line, base, insideLink = false) {
  let out = "";
  let i = 0;
  while (i < line.length) {
    const ch = line[i];
    if (ch === "\\" && i + 1 < line.length) {
      out += line.slice(i, i + 2);
      i += 2;
      continue;
    }
    if (ch === "`") {
      let ticks = 1;
      while (line[i + ticks] === "`") ticks += 1;
      const close = findClosingTicks(line, i + ticks, ticks);
      if (close !== -1) {
        out += line.slice(i, close + ticks);
        i = close + ticks;
        continue;
      }
      out += line.slice(i, i + ticks);
      i += ticks;
      continue;
    }
    if (ch === "!" && line[i + 1] === "[") {
      const bracketed = parseBracketed(line, i + 1);
      const destination = bracketed && parseDestination(line, bracketed.end);
      if (bracketed && destination) {
        const label = bracketed.content.trim() || "Image";
        if (insideLink) {
          const resolved = safeUrl(destination.url, base, ["http:", "https:"]);
          out += resolved ? `![${label}](<${resolved}>)` : label;
        } else {
          const resolved = safeUrl(destination.url, base, ["http:", "https:"]);
          if (resolved) out += `![${label}](<${resolved}>)`;
        }
        i = destination.end;
        continue;
      }
    }
    if (ch === "[" && !insideLink) {
      const bracketed = parseBracketed(line, i);
      const destination = bracketed && parseDestination(line, bracketed.end);
      if (bracketed && destination) {
        const innerImage = parseStandaloneImage(bracketed.content.trim());
        const rawUrl = destination.url.trim();
        if (innerImage) {
          const label = innerImage.alt.trim() || "Image";
          const linkHref = safeUrl(rawUrl, base, ["http:", "https:", "mailto:"]);
          const imgHref = safeUrl(innerImage.url, base, ["http:", "https:"]);
          if (imgHref && linkHref) out += `[![${label}](<${imgHref}>)](<${linkHref}>)`;
          else if (imgHref) out += `![${label}](<${imgHref}>)`;
          else if (linkHref) out += `[${label}](<${linkHref}>)`;
        } else {
          const label = rewriteInline(bracketed.content, base, true);
          if (rawUrl.startsWith("#")) {
            out += `[${label}](${rawUrl})`;
          } else {
            const resolved = safeUrl(rawUrl, base, ["http:", "https:", "mailto:"]);
            out += resolved ? `[${label}](<${resolved}>)` : label;
          }
        }
        i = destination.end;
        continue;
      }
    }
    out += ch;
    i += 1;
  }
  return out;
}

function quoteDepth(line) {
  let rest = line;
  let depth = 0;
  while (true) {
    const match = rest.match(/^[ ]{0,3}>[ \t]?/);
    if (!match) break;
    depth += 1;
    rest = rest.slice(match[0].length);
  }
  return { depth, text: rest };
}

export function sanitizeMarkdown(markdown, base) {
  const lines = markdown.replace(/\r\n?/g, "\n").split("\n");
  const out = [];
  let fence = null;
  let blankRun = 0;

  for (const line of lines) {
    const quoted = quoteDepth(line);
    if (fence) {
      if (fence.quoteDepth > 0 && quoted.depth < fence.quoteDepth) {
        fence = null;
      } else {
        out.push(line);
        const closeMatch = quoted.text.match(/^[ ]{0,3}(`{3,}|~{3,})[ \t]*$/);
        if (closeMatch && closeMatch[1][0] === fence.char && closeMatch[1].length >= fence.length) {
          fence = null;
          blankRun = 0;
        }
        continue;
      }
    }

    const openMatch = quoted.text.match(/^[ ]{0,3}(`{3,}|~{3,})(.*)$/);
    if (openMatch && !(openMatch[1][0] === "`" && openMatch[2].includes("`"))) {
      fence = { char: openMatch[1][0], length: openMatch[1].length, quoteDepth: quoted.depth };
      blankRun = 0;
      out.push(line);
      continue;
    }

    const rewritten = rewriteInline(line, base);
    if (rewritten.trim().length === 0) {
      if (out.length > 0 && blankRun === 0) {
        out.push("");
        blankRun = 1;
      }
    } else {
      blankRun = 0;
      out.push(rewritten);
    }
  }

  while (out.length > 0 && out[out.length - 1].trim().length === 0 && !fence) {
    out.pop();
  }
  return out.join("\n").trim();
}

// HTML is parsed with webxtract's streaming parser and quantized tree models without executing page scripts or loading remote assets.
export async function importWebArticle(html, source, citation = source, allowShortArticle = false) {
  const minimumLength = allowShortArticle === true ? 20 : 80;
  let article;
  try {
    article = await extract(html, {
      url: source,
      formats: ["text", "markdown"],
    });
  } catch {
    throw new Error(NO_ARTICLE_ERROR);
  }
  const plainLength = (article.bodyText || "").trim().length;
  const body = sanitizeMarkdown(article.markdown || "", source);
  if (!body || plainLength < minimumLength) {
    throw new Error(NO_ARTICLE_ERROR);
  }

  const title =
    (article.title || "Saved Article").replace(/[\r\n]+/g, " ").trim() || "Saved Article";
  const authors = (article.authors || [])
    .map((name) => name.replace(/[\r\n]+/g, " ").trim())
    .filter(Boolean)
    .join(", ");
  const published = (article.publishedAt || "").replace(/[\r\n]+/g, " ").trim();
  const metadata = authors
    ? `Author: ${escapeInline(authors)}${published ? ` · ${escapeInline(published)}` : ""}`
    : published
      ? `Published: ${escapeInline(published)}`
      : "";

  return `# ${escapeInline(title)}\n\nSource: <${citation}>\n\n${metadata ? `${metadata}\n\n` : ""}${body}\n`;
}
