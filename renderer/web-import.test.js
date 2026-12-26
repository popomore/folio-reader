import test from "node:test";
import assert from "node:assert/strict";
import { importWebArticle, sanitizeMarkdown } from "./web-import-core.js";

test("extracts article metadata, rich Markdown, and safe offline links", async () => {
  const html = `<!doctype html>
    <html>
      <head>
        <title>Batched Writes | Example</title>
        <meta name="author" content="Jane Doe">
        <meta property="article:published_time" content="2026-05-04T12:00:00Z">
        <script>document.title = "ATTACK";</script>
      </head>
      <body>
        <nav><a href="/home">Home</a><a href="/pricing">Pricing</a></nav>
        <article>
          <h1>Batched Writes</h1>
          <p>First paragraph explaining how batching improves throughput across local storage and offline readers.</p>
          <h2>Details</h2>
          <p>Read the <a href="/related">next post</a> or <a href="javascript:alert(1)">unsafe action</a> and see <img src="/diagram.png" alt="Architecture">.</p>
          <p><a href="https://example.org/full"><img src="/thumb.png" alt="Full view"></a></p>
          <table>
            <thead><tr><th>Metric</th><th>Value</th></tr></thead>
            <tbody><tr><td>Latency</td><td>4.7 ms</td></tr></tbody>
          </table>
        </article>
      </body>
    </html>`;

  const markdown = await importWebArticle(
    html,
    "https://example.org/blog/batched-writes",
    "https://example.org/share/batched-writes",
  );

  assert.ok(
    markdown.startsWith(
      "# Batched Writes\n\nSource: <https://example.org/share/batched-writes>\n\n",
    ),
  );
  assert.ok(markdown.includes("Author: Jane Doe · 2026-05-04\n\n"), markdown);
  assert.ok(markdown.includes("## Details"), markdown);
  assert.ok(markdown.includes("[next post](<https://example.org/related>)"), markdown);
  assert.ok(markdown.includes("![Architecture](<https://example.org/diagram.png>)"), markdown);
  assert.ok(
    markdown.includes(
      "[![Full view](<https://example.org/thumb.png>)](<https://example.org/full>)",
    ),
    markdown,
  );
  assert.ok(!markdown.includes("javascript:"), markdown);
  assert.ok(!markdown.includes("ATTACK"), markdown);
  assert.ok(markdown.includes("| Metric | Value |"), markdown);
});

test("preserves indentation, blank lines, and backticks inside fenced code blocks", async () => {
  const code = 'if ready:\n    run()\n\n\n    finish()\n\tprint("```")\n';
  const prose =
    "This article explains how to read and preserve code examples in an offline project document. ".repeat(
      4,
    );
  const html = `<title>Code Article</title><article><h1>Code Article</h1><p>${prose}</p><pre><code>${code}</code></pre><p>End of the example with inline <code>![literal](https://example.invalid/code.png)</code> text.</p></article>`;

  const markdown = await importWebArticle(html, "https://example.invalid/code");

  assert.ok(markdown.includes(code), markdown);
  assert.ok(markdown.includes("````\n"), markdown);
  assert.ok(markdown.includes("`![literal](https://example.invalid/code.png)`"), markdown);
});

test("enforces minimum length guards and allows short user-opened articles", async () => {
  await assert.rejects(
    importWebArticle("<title>Sign In</title><form>Log in</form>", "https://example.invalid/login"),
    /No readable article/,
  );
  await assert.rejects(
    importWebArticle(
      "<title>Sign In</title><article><p>Sign in to read this page.</p></article>",
      "https://example.invalid/article",
    ),
    /No readable article/,
  );

  const shortChinese =
    "今日，日韩股市开盘涨跌不一。韩国KOSPI指数开盘上涨1.04%；日经225指数开盘低开0.04%。";
  const html = `<title>韩国股市，高开</title><div class="rich_media"><h1 id="activity-name">韩国股市，高开</h1><div id="js_content" class="rich_media_content"><p>${shortChinese}</p></div></div>`;
  const markdown = await importWebArticle(
    html,
    "https://mp.weixin.qq.com/s/short-fixture",
    "https://mp.weixin.qq.com/s/short-fixture",
    true,
  );

  assert.ok(
    markdown.startsWith(
      "# 韩国股市，高开\n\nSource: <https://mp.weixin.qq.com/s/short-fixture>\n\n",
    ),
  );
  assert.ok(markdown.includes(shortChinese), markdown);
});

test("preserves literal markdown inside blockquoted fenced code blocks and labels author-only metadata", async () => {
  const prose =
    "This article quotes a code snippet that contains literal Markdown image and link examples. ".repeat(
      3,
    );
  const html = `<html><head><title>Quoted Code</title><meta name="author" content="Jane Doe"></head><body><article><h1>Quoted Code</h1><p>${prose}</p><blockquote><pre><code>![literal](https://example.org/image.png)\n[unsafe](javascript:alert(1))\n</code></pre></blockquote><p>Outside <img src="https://example.org/outside.png" alt="Real"></p></article></body></html>`;

  const markdown = await importWebArticle(html, "https://example.org/quoted");

  assert.ok(markdown.includes("\n\nAuthor: Jane Doe\n\n"), markdown);
  assert.ok(markdown.includes("> ![literal](https://example.org/image.png)"), markdown);
  assert.ok(markdown.includes("> [unsafe](javascript:alert(1))"), markdown);
  assert.ok(markdown.includes("![Real](<https://example.org/outside.png>)"), markdown);
});

test("escapes markdown syntax in article titles and drops unsafe image protocols", async () => {
  const prose =
    "This paragraph provides enough article prose so extraction succeeds cleanly and reliably. ".repeat(
      3,
    );
  const html = `<article><h1>Hello &lt;script&gt; *World*</h1><p>${prose}<img src="data:image/png;base64,AAAA" alt="Inline"><img src="https://example.invalid/photo.jpg"></p></article>`;

  const markdown = await importWebArticle(html, "https://example.invalid/post");

  assert.ok(markdown.startsWith("# Hello \\<script\\> \\*World\\*\n\n"), markdown);
  assert.ok(!markdown.includes("data:image/png"), markdown);
  assert.ok(markdown.includes("![Image](<https://example.invalid/photo.jpg>)"), markdown);
});

test("preserves lazy-loaded WeChat data-src images in extracted markdown", async () => {
  const html = `<article><h1>WeChat Visual Guide</h1><div id="js_content"><p>First paragraph introducing the architecture and offline image handling clearly for readers.</p><p><img data-src="https://mmbiz.qpic.cn/mmbiz_jpg/abc123/640?wx_fmt=jpeg" alt="Chart" /></p><p>Second paragraph explaining the chart above in detail for offline reference.</p></div></article>`;

  const markdown = await importWebArticle(html, "https://mp.weixin.qq.com/s/visual-guide");

  assert.ok(
    markdown.includes("![Chart](<https://mmbiz.qpic.cn/mmbiz_jpg/abc123/640?wx_fmt=jpeg>)"),
    markdown,
  );
});

test("preserves safe images inside mixed prose-and-image links while falling back on unsafe URLs", () => {
  const input =
    "[Read ![Badge](/badge.png) guide](https://example.org/docs) and [See ![Unsafe](javascript:alert(1)) note](https://example.org/safe).";

  const markdown = sanitizeMarkdown(input, "https://example.org/post");

  assert.equal(
    markdown,
    "[Read ![Badge](<https://example.org/badge.png>) guide](<https://example.org/docs>) and [See Unsafe note](<https://example.org/safe>).",
  );
});
