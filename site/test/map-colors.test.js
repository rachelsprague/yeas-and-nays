// Tests for the Yea mark and vote map colors in assets/css/tokens.css: run
// with `make jstest`. Yea is ink in light mode and a dimmed ink in dark mode
// that still stands out, and the selected-seat outline must stand out
// against the halo it's drawn on, in both themes.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const CSS = fs.readFileSync(path.join(__dirname, "..", "assets", "css", "tokens.css"), "utf8");
const PARTS = CSS.split("@media (prefers-color-scheme: dark)");
// One dark block: a second one would be silently left out of these checks.
assert.equal(PARTS.length, 2);
const [LIGHT, DARK] = PARTS;

function token(block, name) {
  const m = block.match(new RegExp(`${name}:\\s*([^;]+);`));
  return m && m[1].trim();
}

function luminance(hex) {
  const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((x) => (x <= 0.03928 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4));
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

function contrast(a, b) {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

const THEMES = [["light", LIGHT], ["dark", DARK]];

test("light mode marks Yea with the ink color", () => {
  assert.equal(token(LIGHT, "--yea"), "var(--ink)");
});

test("dark mode dims Yea below the ink color", () => {
  const yea = token(DARK, "--yea");
  assert.match(yea, /^#[0-9A-Fa-f]{6}$/);
  assert.ok(luminance(yea) < luminance(token(DARK, "--ink")));
});

// Dimmed, it must still stand out from the page and from a seat with no
// senator recorded.
test("dark Yea stands out (3:1 or more) against the page and the no-record fill", () => {
  const yea = token(DARK, "--yea");
  assert.ok(contrast(yea, token(DARK, "--surface")) >= 3);
  assert.ok(contrast(yea, token(DARK, "--no-record")) >= 3);
});

// The outline is drawn over a halo in the page color (site.css .vmap .sel),
// so it only has to stand out against the page.
test("the selection outline stands out against the page in both themes", () => {
  const select = token(LIGHT, "--map-select");
  for (const [name, block] of THEMES) {
    assert.ok(contrast(select, token(block, "--surface")) >= 3, name);
  }
});
