// Tests for assets/js/vote-map.js with its zoom (assets/js/map-zoom.js):
// run with `make jstest` (node --test). jsdom has no layout or fetch, so the
// svg is stubbed as 1000 x 500 screen pixels at the page's corner and fetch
// returns a two-district House map of the same size.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const JS = path.join(__dirname, "..", "assets", "js");
// map-zoom.js first, as on the page.
const SCRIPT = ["map-zoom.js", "vote-map.js"].map((f) => fs.readFileSync(path.join(JS, f), "utf8")).join("\n");

const SHAPES = {
  width: 1000, height: 500,
  districts: { "KY-1": "M0 0l10 0 0 10z", "KY-2": "M10 0l10 0 0 10z" },
  states: { KY: "M0 0l20 0 0 10z" },
};
const SEATS = { "KY-1": { title: "Kentucky, 1st District: Rep One (R), Yea", marks: ["yea"] } };

const PAGE = `
  <div class="vmap js-only" data-vmap data-src="/assets/maps/119.json" data-chamber="house">
    <svg focusable="false" aria-hidden="true">
      <defs><pattern id="vmap-nay"></pattern><pattern id="vmap-present"></pattern></defs>
    </svg>
    <div class="vmap-zoom">
      <button data-zoom="in">+</button><button data-zoom="out">-</button><button data-zoom="reset">Whole map</button>
    </div>
    <p data-caption>&nbsp;</p>
    <script type="application/json" data-seats>${JSON.stringify(SEATS)}</script>
  </div>`;

async function load({ ok = true } = {}) {
  const dom = new JSDOM(`<!doctype html><body>${PAGE}</body>`, {
    url: "https://example.test/votes/119/house/1/1/",
    runScripts: "outside-only",
    pretendToBeVisual: true,
  });
  const { window } = dom;
  const proto = window.SVGElement.prototype;
  proto.getBoundingClientRect = () => ({ left: 0, top: 0, width: 1000, height: 500, right: 1000, bottom: 500 });
  proto.setPointerCapture = () => {};
  proto.hasPointerCapture = () => false;
  let loaded;
  const done = new Promise((resolve) => { loaded = resolve; });
  window.fetch = () => {
    const res = { ok, status: ok ? 200 : 404, json: async () => SHAPES };
    // Settles after the script's own then-handlers have run.
    setTimeout(loaded, 0);
    return Promise.resolve(res);
  };
  window.eval(SCRIPT);
  await done;

  const doc = window.document;
  const svg = doc.querySelector("svg");
  return {
    window, svg,
    root: doc.querySelector("[data-vmap]"),
    view: () => svg.getAttribute("viewBox").split(" ").map(Number),
    button: (which) => doc.querySelector(`[data-zoom=${which}]`).click(),
    caption: () => doc.querySelector("[data-caption]").textContent,
    shape: (i) => svg.querySelectorAll(".seat path")[i],
    pattern: (id) => doc.getElementById(id).getAttribute("patternTransform"),
    pointer(type, init, target = svg) {
      target.dispatchEvent(new window.PointerEvent(type, { bubbles: true, cancelable: true, pointerType: "touch", ...init }));
    },
    click(target) {
      target.dispatchEvent(new window.MouseEvent("click", { bubbles: true, cancelable: true }));
    },
  };
}

test("once the shapes load, the zoom buttons zoom the map around its center", async () => {
  const m = await load();
  assert.ok(m.root.classList.contains("ready"));
  assert.deepEqual(m.view(), [0, 0, 1000, 500]);
  m.button("in");
  assert.deepEqual(m.view(), [250, 125, 500, 250]);
  m.button("out");
  assert.deepEqual(m.view(), [0, 0, 1000, 500]);
  m.button("in");
  m.button("in");
  m.button("reset");
  assert.deepEqual(m.view(), [0, 0, 1000, 500]);
});

test("zooming in stops at 8 times: the shapes have no finer detail", async () => {
  const m = await load();
  for (let i = 0; i < 6; i++) m.button("in");
  assert.deepEqual(m.view(), [437.5, 218.75, 125, 62.5]);
});

test("the svg is marked zoomed only while the view is smaller than the whole map", async () => {
  const m = await load();
  assert.equal(m.svg.classList.contains("zoomed"), false);
  m.button("in");
  assert.equal(m.svg.classList.contains("zoomed"), true);
  m.button("reset");
  assert.equal(m.svg.classList.contains("zoomed"), false);
});

test("the Nay and Present patterns shrink with the view, keeping one size on screen", async () => {
  const m = await load();
  assert.equal(m.pattern("vmap-nay"), "rotate(45) scale(1)");
  assert.equal(m.pattern("vmap-present"), "scale(1)");
  m.button("in");
  m.button("in");
  assert.equal(m.pattern("vmap-nay"), "rotate(45) scale(0.25)");
  assert.equal(m.pattern("vmap-present"), "scale(0.25)");
});

test("a tap names the seat; the end of a drag doesn't", async () => {
  const m = await load();
  m.button("in");
  const yea = m.shape(0);
  m.pointer("pointerdown", { pointerId: 1, clientX: 500, clientY: 250 }, yea);
  m.pointer("pointermove", { pointerId: 1, clientX: 400, clientY: 200 });
  m.pointer("pointerup", { pointerId: 1 });
  assert.deepEqual(m.view(), [300, 150, 500, 250]);
  m.click(yea);
  assert.equal(m.caption().trim(), "");

  m.pointer("pointerdown", { pointerId: 2, clientX: 5, clientY: 5 }, yea);
  m.pointer("pointerup", { pointerId: 2 });
  m.click(yea);
  assert.equal(m.caption(), "Kentucky, 1st District: Rep One (R), Yea");
  m.click(m.shape(1));
  assert.equal(m.caption(), "No member recorded");
});

test("when the shapes don't load, the map is hidden and the buttons do nothing", async () => {
  const m = await load({ ok: false });
  assert.equal(m.root.hidden, true);
  assert.equal(m.svg.getAttribute("viewBox"), null);
  m.button("in");
  assert.equal(m.svg.getAttribute("viewBox"), null);
});
