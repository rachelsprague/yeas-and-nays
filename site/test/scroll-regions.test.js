// Tests for assets/js/scroll-regions.js: run with `make jstest` (node --test).
// jsdom does no layout, so each test sets scrollWidth and clientWidth itself.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "scroll-regions.js"), "utf8");

const BODY = `
  <h2>Votes by area</h2>
  <div class="scroll" id="wide"><table><tr><td>a</td></tr></table></div>
  <h2>Counts</h2>
  <div class="scroll" id="narrow"><table><caption>Report card</caption><tr><td>b</td></tr></table></div>
  <div class="scroll" id="bare"><table><tr><td>c</td></tr></table></div>`;

function load(widths) {
  const dom = new JSDOM(`<!doctype html><body>${BODY}</body>`, {
    url: "https://example.test/",
    runScripts: "outside-only",
    pretendToBeVisual: true,
  });
  const { window } = dom;
  for (const [id, [scroll, client]] of Object.entries(widths)) {
    const el = window.document.getElementById(id);
    Object.defineProperty(el, "scrollWidth", { value: scroll, configurable: true });
    Object.defineProperty(el, "clientWidth", { value: client, configurable: true });
  }
  window.eval(SCRIPT);
  return window;
}

test("an overflowing region becomes a focusable, labeled region", () => {
  const { document } = load({ wide: [500, 300], narrow: [200, 300], bare: [200, 300] });
  const el = document.getElementById("wide");
  assert.equal(el.getAttribute("tabindex"), "0");
  assert.equal(el.getAttribute("role"), "region");
  assert.equal(el.getAttribute("aria-label"), "Votes by area, table");
});

test("a region that fits is left alone", () => {
  const { document } = load({ wide: [500, 300], narrow: [200, 300], bare: [200, 300] });
  const el = document.getElementById("narrow");
  assert.equal(el.hasAttribute("tabindex"), false);
  assert.equal(el.hasAttribute("role"), false);
  assert.equal(el.hasAttribute("aria-label"), false);
});

test("a caption names the region before any heading does", () => {
  const { document } = load({ wide: [200, 300], narrow: [500, 300], bare: [200, 300] });
  assert.equal(document.getElementById("narrow").getAttribute("aria-label"), "Report card");
});

test("the nearest heading above names a region without a caption", () => {
  const { document } = load({ wide: [200, 300], narrow: [200, 300], bare: [500, 300] });
  assert.equal(document.getElementById("bare").getAttribute("aria-label"), "Counts, table");
});

test("a region that stops overflowing on resize loses its attributes", async () => {
  const window = load({ wide: [500, 300], narrow: [200, 300], bare: [200, 300] });
  const el = window.document.getElementById("wide");
  Object.defineProperty(el, "scrollWidth", { value: 200, configurable: true });
  window.dispatchEvent(new window.Event("resize"));
  await new Promise((resolve) => window.requestAnimationFrame(() => resolve()));
  assert.equal(el.hasAttribute("tabindex"), false);
  assert.equal(el.hasAttribute("aria-label"), false);
});
