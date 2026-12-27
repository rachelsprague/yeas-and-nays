// Tests for the Yea mark and vote map colors in assets/css/tokens.css: run
// with `make jstest`. Yea must stand out against the page and weigh about
// the same as the Nay stripes, and the selected-seat outline must stand out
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

test("the Yea mark stands out (3:1 or more) against the page in both themes", () => {
  for (const [name, block] of THEMES) {
    assert.ok(contrast(token(block, "--yea"), token(block, "--surface")) >= 3, name);
  }
});

// Perceived lightness, CIE L* (0 black, 100 white).
function lightness(hex) {
  const y = luminance(hex);
  return y > 216 / 24389 ? 116 * Math.cbrt(y) - 16 : (24389 / 27) * y;
}

// The Nay stripes are half ink and half page, and stay visible as stripes,
// so they read about halfway between the two in perceived lightness. Yea
// should land near that, so neither position looks heavier: within 10.
test("the Yea mark is about as dark as the Nay stripes in both themes", () => {
  for (const [name, block] of THEMES) {
    const stripes = (lightness(token(block, "--ink")) + lightness(token(block, "--surface"))) / 2;
    assert.ok(Math.abs(lightness(token(block, "--yea")) - stripes) <= 10, name);
  }
});

// The outline is drawn over a halo in the page color (site.css .vmap .sel),
// so it only has to stand out against the page.
test("the selection outline stands out against the page in both themes", () => {
  const select = token(LIGHT, "--map-select");
  for (const [name, block] of THEMES) {
    assert.ok(contrast(select, token(block, "--surface")) >= 3, name);
  }
});
