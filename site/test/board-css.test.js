// Tests for the status board's CSS in assets/css/board.css: run with `make jstest`.
// jsdom resolves selectors but not media queries, so the cross-fade is
// checked through computed styles and the reduced-motion rule by reading the
// stylesheet's @media block.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const CSS = fs.readFileSync(path.join(__dirname, "..", "assets", "css", "board.css"), "utf8");

function page(cycling) {
  const { window } = new JSDOM(`<!doctype html><style>${CSS}</style><body>
    <main class="board${cycling ? " is-cycling" : ""}"><div class="board-screens">
      <section class="board-screen is-current" id="a">A</section>
      <section class="board-screen" id="b">B</section>
    </div></main></body>`);
  const style = (id) => window.getComputedStyle(window.document.getElementById(id));
  return { window, style };
}

test("while cycling, only the current screen is visible", () => {
  const { style } = page(true);
  assert.equal(style("a").opacity, "1");
  assert.equal(style("a").visibility, "visible");
  assert.equal(style("b").opacity, "0");
  assert.equal(style("b").visibility, "hidden");
});

test("the screens cross-fade: the current one fades in after the old one starts fading out", () => {
  const { style } = page(true);
  // jsdom 31 drops the default `ease` keyword from the computed value; 30 keeps it.
  assert.match(style("b").transition, /opacity 1\.2s( ease)?(,|$)/);
  assert.match(style("a").transition, /opacity 1\.2s( ease)? 0\.6s/);
});

test("without board.js (no .is-cycling) every screen shows", () => {
  const { style } = page(false);
  for (const id of ["a", "b"]) {
    assert.notEqual(style(id).opacity, "0", id);
    assert.equal(style(id).visibility, "visible", id);
  }
});

test("while cycling, each screen is only as tall as its contents, so board.js can fit it by height", () => {
  const { style } = page(true);
  for (const id of ["a", "b"]) assert.equal(style(id).alignSelf, "start", id);
});

test("a screen's type, and its map's height caps, scale by its --fit", () => {
  const rules = Array.from(page(true).window.document.styleSheets[0].cssRules).filter((r) => r.style);
  const rule = (selector) => rules.find((r) => r.selectorText === selector);
  assert.match(rule(".board-screen").style.fontSize, /var\(--fit, 1\)/);
  assert.match(rule(".board-h").style.fontSize, /var\(--fit, 1\)/);
  assert.match(rule(".board-map .vmap svg").style.maxHeight, /var\(--fit, 1\)/);
  assert.match(rule(".board-side:has(.board-path) .vmap svg").style.maxHeight, /var\(--fit, 1\)/);
});

test("a row board.js hides stays hidden, though site.css gives rows their own display", () => {
  const { window } = new JSDOM(`<!doctype html><style>
    .hearing-item { display: flex; }
    ${CSS}</style><body><main class="board"><ul><li class="hearing-item" id="h" hidden>x</li></ul></main></body>`);
  assert.equal(window.getComputedStyle(window.document.getElementById("h")).display, "none");
});

test("reduced motion turns off the cross-fade and the shift", () => {
  const { window } = page(true);
  const sheet = window.document.styleSheets[0];
  const reduced = Array.from(sheet.cssRules).filter(
    (r) => r.media && r.media.mediaText.includes("prefers-reduced-motion: reduce"));
  assert.ok(reduced.length > 0, "no prefers-reduced-motion block");
  const off = reduced.flatMap((m) => Array.from(m.cssRules))
    .filter((r) => r.style.transition === "none")
    .flatMap((r) => r.selectorText.split(",").map((s) => s.trim()));
  for (const selector of [".board > *", ".board.is-cycling .board-screen", ".board.is-cycling .board-screen.is-current"]) {
    assert.ok(off.includes(selector), selector);
  }
});
