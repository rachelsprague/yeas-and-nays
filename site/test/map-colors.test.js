// Tests for the vote map colors in assets/css/tokens.css: run with `make jstest`.
// The selected-seat outline must stand out (3:1 or more) against the Aye fill
// in both themes, so dimming the dark Aye can't quietly break it.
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

test("light mode fills Aye with the ink color", () => {
  assert.equal(token(LIGHT, "--map-aye"), "var(--ink)");
});

test("dark mode dims Aye below the ink color", () => {
  const aye = token(DARK, "--map-aye");
  assert.match(aye, /^#[0-9A-Fa-f]{6}$/);
  assert.ok(luminance(aye) < luminance(token(DARK, "--ink")));
});

test("the selection outline stands out against Aye in both themes", () => {
  const select = token(LIGHT, "--map-select");
  assert.ok(contrast(select, token(DARK, "--ink")) >= 3);
  assert.ok(contrast(select, token(DARK, "--map-aye")) >= 3);
  assert.ok(contrast(select, token(LIGHT, "--ink")) >= 3);
});
