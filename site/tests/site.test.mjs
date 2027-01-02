import assert from "node:assert/strict";
import { readFile, stat } from "node:fs/promises";
import { resolve } from "node:path";
import test from "node:test";
import { pathToFileURL } from "node:url";

const { product } = await import(pathToFileURL(resolve("src/product.ts")).href);
const origin = `https://${product.id}.chuo.me`;
const read = (path) => readFile(resolve("dist", path), "utf8");
const decode = (text) =>
  text.replaceAll("&amp;", "&").replaceAll("&quot;", '"').replaceAll("&#39;", "'");
const attributes = (text) =>
  Object.fromEntries(
    [...text.matchAll(/([\w:-]+)="([^"]*)"/g)].map(([, name, value]) => [name, decode(value)]),
  );
const tags = (html, name) =>
  [...html.matchAll(new RegExp(`<${name}\\b([^>]*)>`, "g"))].map(([, text]) => attributes(text));

const pages = [
  ["en", "index.html", "/", "en"],
  ["zh", "zh/index.html", "/zh", "zh-CN"],
];
const formatPages = [
  ["en", "markdown", "markdown/index.html", "/markdown", "/zh/markdown", "en"],
  ["en", "pdf", "pdf/index.html", "/pdf", "/zh/pdf", "en"],
  ["en", "csv", "csv/index.html", "/csv", "/zh/csv", "en"],
  ["zh", "markdown", "zh/markdown/index.html", "/zh/markdown", "/markdown", "zh-CN"],
  ["zh", "pdf", "zh/pdf/index.html", "/zh/pdf", "/pdf", "zh-CN"],
  ["zh", "csv", "zh/csv/index.html", "/zh/csv", "/csv", "zh-CN"],
];
const staticResource = (reference) => {
  const homePage = pages.find((item) => item[2] === reference);
  if (homePage) return homePage[1];
  const formatPage = formatPages.find((item) => item[3] === reference);
  return formatPage?.[2] ?? reference.slice(1);
};

for (const [locale, file, path, language] of pages) {
  const html = await read(file);
  const links = tags(html, "link");
  const meta = (name) =>
    tags(html, "meta").find((item) => item.name === name || item.property === name)?.content;

  test(`${locale}: independent identity, search, social, and language metadata agree`, () => {
    assert.ok(html.includes(`<html lang="${language}">`));
    assert.equal(links.find((item) => item.rel === "canonical")?.href, origin + path);
    assert.equal(meta("og:url"), origin + path);
    assert.equal(meta("og:title"), product.copy[locale].title);
    assert.equal(meta("twitter:title"), product.copy[locale].title);
    assert.equal(meta("description"), product.copy[locale].description);
    assert.equal(meta("og:description"), product.copy[locale].description);
    assert.equal(meta("twitter:description"), product.copy[locale].description);
    assert.equal(meta("og:image"), origin + product.hero.src);
    const alternatives = links.filter((item) => item.rel === "alternate");
    assert.deepEqual(
      alternatives.map(({ hreflang, href }) => [hreflang, href]),
      [
        ["en", origin + "/"],
        ["zh-CN", origin + "/zh"],
        ["x-default", origin + "/"],
      ],
    );
    assert.ok(!meta("robots")?.includes("noindex"));
  });

  test(`${locale}: download and source actions are available in static HTML`, () => {
    const anchors = tags(html, "a");
    assert.equal(
      anchors.filter((item) => item.href === (product.release?.download ?? product.repository))
        .length,
      2,
    );
    assert.ok(anchors.some((item) => item.href === product.repository));
    assert.ok(anchors.some((item) => item.href === product.repository + "/releases"));
    assert.ok(anchors.some((item) => item.href === (locale === "en" ? "/zh" : "/")));
    if (product.release) {
      assert.ok(anchors.some((item) => item.href === product.release.url));
      assert.match(
        product.release.download,
        new RegExp(`^${product.repository}/releases/download/`),
      );
      assert.ok(product.release.download.includes(product.release.tag));
      assert.ok(product.release.download.endsWith("arm64.dmg"));
      assert.ok(html.includes(locale === "en" ? "preview release" : "当前提供预览版"));
    } else {
      assert.ok(!anchors.some((item) => item.href.includes("/releases/download/")));
      assert.ok(
        html.includes(
          locale === "en" ? "A public download is not available yet" : "尚无公开安装包",
        ),
      );
    }
    assert.ok(html.includes("Apple Silicon"));
    assert.ok(html.includes("macOS 14"));
    assert.equal(
      tags(html, "script").filter((item) => item.type !== "application/ld+json").length,
      0,
    );
    assert.equal(
      tags(html, "style").length,
      0,
      "Styles must stay external to work with the shipped self-only CSP",
    );
    assert.equal(
      tags(html, "button").length,
      0,
      "Static screenshot controls must not become fake website buttons",
    );
  });

  test(`${locale}: linked assets, language pages, and section anchors exist`, async () => {
    const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map(([, id]) => id);
    assert.equal(ids.length, new Set(ids).size, "Page IDs must be unique");
    assert.equal(tags(html, "h1").length, 1);
    assert.equal(tags(html, "main").length, 1);
    const references = [
      ...tags(html, "a").map((tag) => tag.href),
      ...tags(html, "img").map((tag) => tag.src),
      ...links.map((tag) => tag.href),
    ];
    for (const reference of references) {
      if (reference.startsWith("#"))
        assert.ok(ids.includes(reference.slice(1)), `Missing anchor: ${reference}`);
      if (!reference.startsWith("/")) continue;
      const [page, anchor] = reference.split("#");
      const resource = staticResource(page);
      assert.ok((await stat(resolve("dist", resource))).isFile(), `Missing resource: ${reference}`);
      if (anchor) {
        assert.ok(
          (await read(resource)).includes(`id="${anchor}"`),
          `Missing anchor: ${reference}`,
        );
      }
    }
    for (const image of tags(html, "img")) {
      assert.ok("alt" in image);
      assert.ok(
        Number(image.width) > 0 && Number(image.height) > 0,
        "Images must reserve layout space",
      );
    }
    assert.equal(tags(html, "details").length, product.copy[locale].faq.length);
  });

  test(`${locale}: workspace views and quick preview have matching native captures`, () => {
    const copy = product.copy[locale];
    const controls = tags(html, "input").filter(
      (input) => input.type === "radio" && input.name === "workspace",
    );
    assert.deepEqual(
      controls.map(({ value }) => value),
      ["split", "reading"],
    );
    const selected = html.match(/<input\b[^>]*\bchecked\b[^>]*>/g) ?? [];
    assert.equal(selected.length, 1);
    assert.equal(attributes(selected[0]).value, "split");

    const anchors = tags(html, "a");
    const images = tags(html, "img");
    for (const [capture, alt] of [
      [product.hero, copy.imageAlt],
      [product.reading, copy.readingAlt],
      [product.preview, copy.previewAlt],
    ]) {
      assert.ok(alt.length > 0);
      assert.equal(images.find((image) => image.src === capture.src)?.alt, alt);
      assert.ok(anchors.some((link) => link.href === capture.src));
    }
    assert.equal(meta("og:image:alt"), copy.imageAlt);
    assert.match(html, /<code>folio preview Result\.md<\/code>/);
    for (const section of ["command-line", "agent-skill", "build-ios-from-source"]) {
      assert.ok(anchors.some((link) => link.href === product.repository + "#" + section));
    }
  });

  test(`${locale}: structured app data describes the visible product and its release`, () => {
    const raw = html.match(/<script\b[^>]*type="application\/ld\+json"[^>]*>(.*?)<\/script>/s)?.[1];
    const graph = JSON.parse(raw)["@graph"];
    const website = graph.find((node) => node["@type"] === "WebSite");
    const data = graph.find((node) => node["@type"] === "SoftwareApplication");
    assert.equal(website.url, origin + "/");
    assert.equal(website.name, product.name);
    assert.deepEqual(website.inLanguage, ["en", "zh-CN"]);
    assert.equal(website.about["@id"], data["@id"]);
    assert.equal(data["@id"], origin + "/#app");
    assert.deepEqual(
      [data.screenshot].flat(),
      [product.hero, product.reading, product.preview].map(({ src }) => origin + src),
    );
    assert.equal(meta("robots"), "max-image-preview:large");
    assert.equal(data.description, meta("description"));
    assert.ok(html.includes(`<title>${product.copy[locale].title}</title>`));
    assert.ok(tags(html, "a").some((link) => link.href === "https://chuo.me" + path));
    assert.equal(data["@type"], "SoftwareApplication");
    assert.equal(data.name, product.name);
    assert.equal(data.url, origin + path);
    assert.equal(data.inLanguage, language);
    assert.equal(data.downloadUrl, product.release?.download);
    assert.equal(data.softwareVersion, product.release?.tag);
    assert.equal(data.sameAs, product.repository);
    assert.ok(!("aggregateRating" in data));
    assert.ok(!("offers" in data));
  });
}

for (const [locale, format, file, path, alternatePath, language] of formatPages) {
  const html = await read(file);
  const links = tags(html, "link");
  const anchors = tags(html, "a");
  const meta = (name) =>
    tags(html, "meta").find((item) => item.name === name || item.property === name)?.content;
  const copy = (await import(`../src/locales/${locale === "en" ? "en" : "zh-CN"}.ts`)).messages
    .formatGuides[format];

  test(`${locale} ${format}: format guide has unique metadata and localized alternatives`, () => {
    assert.ok(html.includes(`<html lang="${language}">`));
    assert.ok(html.includes(`<title>${copy.title}</title>`));
    assert.equal(meta("description"), copy.description);
    assert.equal(meta("og:url"), origin + path);
    assert.equal(links.find((item) => item.rel === "canonical")?.href, origin + path);
    assert.deepEqual(
      links
        .filter((item) => item.rel === "alternate")
        .map(({ hreflang, href }) => [hreflang, href]),
      [
        ["en", origin + (locale === "en" ? path : alternatePath)],
        ["zh-CN", origin + (locale === "zh" ? path : alternatePath)],
        ["x-default", origin + (locale === "en" ? path : alternatePath)],
      ],
    );
    assert.ok(!links.some((item) => item.href?.endsWith("/")));
  });

  test(`${locale} ${format}: guide is crawlable, linked and describes verified behavior`, async () => {
    assert.equal(tags(html, "h1").length, 1);
    assert.equal(tags(html, "main").length, 1);
    assert.equal(tags(html, "details").length, copy.faq.length);
    const primary = anchors.find((item) => item.class?.split(/\s+/).includes("button"));
    assert.equal(primary?.href, product.release?.download ?? product.repository);
    assert.ok(anchors.some((item) => item.href === alternatePath));
    const home = await read(locale === "en" ? "index.html" : "zh/index.html");
    assert.ok(tags(home, "a").some((link) => link.href === path));
    const shareGuide = "https://canvasmesh.app/docs/guides/sharing";
    assert.equal(
      anchors.filter((link) => link.href === shareGuide).length,
      format === "pdf" ? 1 : 0,
    );
    if (format === "pdf") {
      const entry = html
        .match(/<details\b[^>]*>[\s\S]*?<\/details>/g)
        ?.find((s) => s.includes(shareGuide));
      assert.ok(entry);
      assert.match(entry, locale === "en" ? /unprotected public link/ : /未设密码的公开链接/);
    }
    if (format === "markdown") {
      assert.ok(home.includes(`href="${path}#workflow-title"`));
      assert.ok(html.includes("folio preview reports/Result.md"));
      assert.ok(html.includes("](chart.png)"));
      assert.ok(html.includes("Open in Folio"));
      assert.match(
        html,
        locale === "en" ? /folder containing the Markdown file/ : /Markdown 文件所在的文件夹/,
      );
    }
    for (const [otherLocale, , , otherPath] of formatPages) {
      if (otherLocale === locale && otherPath !== path) {
        assert.ok(
          anchors.some((link) => link.href === otherPath),
          `Missing link to ${otherPath}`,
        );
      }
    }
    if (format === "csv") {
      assert.match(html, /<td>0042<\/td>\s*<td>Portland, OR<\/td>\s*<td>18<\/td>/);
      assert.equal(tags(html, "th").filter((cell) => cell.scope === "col").length, 3);
      assert.match(html, /8 MiB/);
      assert.match(html, /500.*80/s);
      assert.match(html, locale === "en" ? /read-only/ : /只读/);
    }
    for (const reference of anchors
      .map((item) => item.href)
      .filter((href) => href?.startsWith("/"))) {
      assert.ok(
        (await stat(resolve("dist", staticResource(reference)))).isFile(),
        `Missing resource: ${reference}`,
      );
    }
    const raw = html.match(/<script\b[^>]*type="application\/ld\+json"[^>]*>(.*?)<\/script>/s)?.[1];
    const graph = JSON.parse(raw)["@graph"];
    const webPage = graph.find((node) => node["@type"] === "WebPage");
    assert.equal(webPage.url, origin + path);
    assert.equal(webPage.name, copy.title);
    assert.equal(webPage.description, copy.description);
  });
}

test("crawl resources include all localized production pages without trailing slashes", async () => {
  const sitemap = await read("sitemap.xml");
  const redirects = (await read("_redirects")).trim().split(/\r?\n/).sort();
  const locations = [...sitemap.matchAll(/<loc>([^<]+)<\/loc>/g)].map(([, url]) => url);
  assert.deepEqual(locations, [
    origin + "/",
    origin + "/zh",
    origin + "/markdown",
    origin + "/zh/markdown",
    origin + "/pdf",
    origin + "/zh/pdf",
    origin + "/csv",
    origin + "/zh/csv",
  ]);
  assert.deepEqual(
    redirects,
    locations
      .slice(1)
      .map((url) => {
        const { pathname } = new URL(url);
        return `${pathname}/ ${pathname} 301`;
      })
      .sort(),
    "every non-root sitemap page needs a permanent redirect that removes the trailing slash",
  );
  assert.ok(locations.every((url) => url === origin + "/" || !url.endsWith("/")));
  assert.equal((sitemap.match(/hreflang="zh-CN"/g) ?? []).length, locations.length);
  assert.match(await read("robots.txt"), /User-agent: \*\s+Allow: \//);
  assert.ok((await read("robots.txt")).includes(`Sitemap: ${origin}/sitemap.xml`));
  const missing = await read("404.html");
  assert.equal(
    tags(missing, "style").length,
    0,
    "The 404 page must also respect the self-only style policy",
  );
  assert.ok(
    tags(missing, "meta").some((tag) => tag.name === "robots" && tag.content === "noindex"),
  );
  assert.ok(tags(missing, "a").some((tag) => tag.href === "/zh"));
});

test("production owns only its intended domain and test keeps a separate Worker", async () => {
  const config = JSON.parse(await readFile("wrangler.jsonc", "utf8"));
  assert.deepEqual(config.env.production.routes, [
    { pattern: `${product.id}.chuo.me`, custom_domain: true },
  ]);
  assert.notEqual(config.env.test.name, config.env.production.name);
  assert.equal(config.env.test.routes, undefined);
  assert.equal(config.env.production.assets.not_found_handling, "404-page");
  for (const env of [config, config.env.test, config.env.production]) {
    assert.equal(env.assets.html_handling, "drop-trailing-slash");
  }
  assert.equal(config.env.production.workers_dev, false);
});
