import assert from "node:assert/strict";
import test from "node:test";
import {
  MAX_FIT_SCALE,
  MAX_SCALE,
  MIN_SCALE,
  clampScale,
  fitDiagramScale,
  parseSvgDimensions,
  rewriteSvgIds,
  zoomAroundPoint,
} from "./diagram-fullscreen.js";

test("clampScale bounds scale and handles non-finite inputs", () => {
  assert.equal(clampScale(0.05), MIN_SCALE);
  assert.equal(clampScale(0.08, 0.08), 0.08);
  assert.equal(clampScale(25), MAX_SCALE);
  assert.equal(clampScale(1.5), 1.5);
  assert.equal(clampScale(Number.NaN), 1);
});

test("parseSvgDimensions reads viewBox before attributes or bounding rect", () => {
  const fromViewBox = {
    getAttribute(name) {
      if (name === "viewBox") return "0 0 800 400";
      if (name === "width") return "100%";
      return null;
    },
  };
  assert.deepEqual(parseSvgDimensions(fromViewBox), { width: 800, height: 400 });

  const fromNumericAttrs = {
    getAttribute(name) {
      if (name === "width") return "320px";
      if (name === "height") return "180px";
      return null;
    },
  };
  assert.deepEqual(parseSvgDimensions(fromNumericAttrs), { width: 320, height: 180 });

  const fromRect = {
    getAttribute() {
      return null;
    },
    getBoundingClientRect() {
      return { width: 512, height: 256 };
    },
  };
  assert.deepEqual(parseSvgDimensions(fromRect), { width: 512, height: 256 });
});

test("fitDiagramScale fits very large diagrams below 25% and caps tiny diagrams", () => {
  assert.equal(fitDiagramScale(2000, 1000, 1100, 700, 50), 0.5);
  assert.equal(fitDiagramScale(1000, 6000, 390, 600, 48), 504 / 6000);
  assert.equal(fitDiagramScale(100, 50, 1200, 800, 50), MAX_FIT_SCALE);
});

test("zoomAroundPoint keeps the focal point fixed and respects custom minScale", () => {
  const initial = { scale: 1, tx: 100, ty: 50 };
  const focalX = 300;
  const focalY = 200;
  const zoomed = zoomAroundPoint(initial, 2, focalX, focalY);
  assert.equal(zoomed.scale, 2);
  assert.equal(zoomed.tx + 200 * zoomed.scale, focalX);
  assert.equal(zoomed.ty + 150 * zoomed.scale, focalY);

  const zoomedOut = zoomAroundPoint({ scale: 0.1, tx: 0, ty: 0 }, 0.08, 100, 100, 0.08);
  assert.equal(zoomedOut.scale, 0.08);
});

test("rewriteSvgIds isolates Mermaid identifiers without altering visible text labels", () => {
  const svg =
    '<svg id="diagram-1-0"><style>#diagram-1-0 .node{fill:#fff;}</style>' +
    '<defs><marker id="diagram-1-0_arrow"></marker></defs>' +
    '<g><text>diagram-1-0</text><path marker-end="url(#diagram-1-0_arrow)"/></g></svg>';
  const rewritten = rewriteSvgIds(svg, "diagram-1-0");
  assert.ok(rewritten.includes('id="diagram-1-0-fullscreen"'));
  assert.ok(rewritten.includes("#diagram-1-0-fullscreen .node"));
  assert.ok(rewritten.includes('id="diagram-1-0-fullscreen_arrow"'));
  assert.ok(rewritten.includes("url(#diagram-1-0-fullscreen_arrow)"));
  assert.ok(rewritten.includes("<text>diagram-1-0</text>"));
  assert.ok(!rewritten.includes('id="diagram-1-0"'));
  assert.ok(!rewritten.includes("-fullscreen-fullscreen"));
});
