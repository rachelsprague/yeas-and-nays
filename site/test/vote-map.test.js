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

const PAGE = (chamber, seats) => `
  <div class="vmap js-only" data-vmap data-src="/assets/maps/119.json" data-chamber="${chamber}">
    <svg focusable="false" aria-hidden="true">
      <defs><pattern id="vmap-nay"></pattern><pattern id="vmap-present"></pattern></defs>
    </svg>
    <div class="vmap-zoom">
      <button data-zoom="in">+</button><button data-zoom="out">-</button><button data-zoom="reset">Whole map</button>
    </div>
    <p data-caption>&nbsp;</p>
    <script type="application/json" data-seats>${JSON.stringify(seats)}</script>
  </div>`;

async function load({ ok = true, chamber = "house", seats = SEATS } = {}) {
  const dom = new JSDOM(`<!doctype html><body>${PAGE(chamber, seats)}</body>`, {
    url: "https://example.test/votes/119/house/1/1/",
    runScripts: "outside-only",
    pretendToBeVisual: true,
  });
  const { window } = dom;
  const proto = window.SVGElement.prototype;
  proto.getBoundingClientRect = () => ({ left: 0, top: 0, width: 1000, height: 500, right: 1000, bottom: 500 });
  proto.setPointerCapture = () => {};
  proto.hasPointerCapture = () => false;
  // A Senate state is measured to split it in two.
  proto.getBBox = () => ({ x: 0, y: 0, width: 20, height: 10 });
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

test("the named seat is outlined on top, halo under line, and only one at a time", async () => {
  const m = await load();
  const outlines = () => m.svg.querySelectorAll(".sel");
  m.click(m.shape(0));
  assert.equal(outlines().length, 1);
  const sel = outlines()[0];
  assert.equal(sel, m.svg.lastElementChild, "drawn above the shapes and state lines");
  assert.deepEqual([...sel.children].map((p) => p.getAttribute("class")), ["halo", "line"]);
  assert.ok([...sel.children].every((p) => p.getAttribute("d") === m.shape(0).getAttribute("d")));
  m.click(m.shape(1));
  assert.equal(outlines().length, 1);
  assert.equal(outlines()[0].firstElementChild.getAttribute("d"), m.shape(1).getAttribute("d"));
  m.svg.dispatchEvent(new m.window.MouseEvent("mouseleave"));
  assert.equal(outlines().length, 0);
});

test("a Senate state's outline keeps each half's clip, both halos under both lines", async () => {
  const m = await load({ chamber: "senate", seats: { KY: { title: "Sen One; Sen Two", marks: ["yea", "nay"] } } });
  const halves = [...m.svg.querySelectorAll(".seat path")];
  assert.equal(halves.length, 2);
  m.click(halves[1]);
  assert.equal(m.caption(), "Sen One; Sen Two");
  const drawn = [...m.svg.querySelector(".sel").children];
  assert.deepEqual(drawn.map((p) => p.getAttribute("class")), ["halo", "halo", "line", "line"]);
  const clips = halves.map((p) => p.getAttribute("clip-path"));
  assert.deepEqual(drawn.map((p) => p.getAttribute("clip-path")), [...clips, ...clips]);
  assert.ok(clips.every((c) => /^url\(#vmap-KY-\d\)$/.test(c)));
});

// The status board's maps: static, each with its own pattern ids.
const STATIC = (id, chamber, seats) => `
  <div class="vmap js-only" data-vmap data-src="/assets/maps/119.json" data-chamber="${chamber}" data-static>
    <svg focusable="false" aria-hidden="true">
      <defs><pattern id="${id}-nay"></pattern><pattern id="${id}-present"></pattern></defs>
    </svg>
    <script type="application/json" data-seats>${JSON.stringify(seats)}</script>
  </div>`;

async function loadStatic() {
  const house = { "KY-1": { title: "Rep One", marks: ["nay"] }, "KY-2": { title: "Rep Two", marks: ["present"] } };
  const senate = { KY: { title: "Sen One; Sen Two", marks: ["nay", "yea"] } };
  const dom = new JSDOM(`<!doctype html><body>${STATIC("vmap-house", "house", house)}${STATIC("vmap-senate", "senate", senate)}</body>`, {
    url: "https://example.test/board/", runScripts: "outside-only", pretendToBeVisual: true,
  });
  const { window } = dom;
  window.SVGElement.prototype.getBBox = () => ({ x: 0, y: 0, width: 20, height: 10 });
  let fetches = 0;
  window.fetch = () => {
    fetches++;
    return Promise.resolve({ ok: true, status: 200, json: async () => SHAPES });
  };
  // vote-map.js alone: the board loads no zoom script.
  window.eval(fs.readFileSync(path.join(JS, "vote-map.js"), "utf8"));
  await new Promise((resolve) => setTimeout(resolve, 0));
  const [h, s] = window.document.querySelectorAll("[data-vmap]");
  return { window, h, s, fetches: () => fetches };
}

test("a static map is drawn without zoom, filled with its own patterns", async () => {
  const { h, s } = await loadStatic();
  assert.ok(h.classList.contains("ready"));
  assert.ok(s.classList.contains("ready"));
  assert.equal(h.querySelector("svg").getAttribute("viewBox"), "0 0 1000 500");
  const fills = (root) => [...root.querySelectorAll(".seat path")].map((p) => `${p.getAttribute("class")} ${p.getAttribute("style") || ""}`.trim());
  assert.deepEqual(fills(h), ["nay fill: url(#vmap-house-nay)", "present fill: url(#vmap-house-present)"]);
  assert.deepEqual(fills(s), ["nay fill: url(#vmap-senate-nay)", "yea"]);
  // Senate halves are clipped by ids under the map's own prefix.
  assert.deepEqual([...s.querySelectorAll("clipPath")].map((c) => c.id), ["vmap-senate-KY-0", "vmap-senate-KY-1"]);
});

test("a static map names no seat on hover or tap", async () => {
  const { window, h } = await loadStatic();
  const seat = h.querySelector(".seat path");
  seat.dispatchEvent(new window.MouseEvent("mouseover", { bubbles: true }));
  seat.dispatchEvent(new window.MouseEvent("click", { bubbles: true }));
  assert.equal(h.querySelector(".seat.on"), null);
});

test("YanVoteMap draws a map added later, and leaves one already set up alone", async () => {
  const { window, h, fetches } = await loadStatic();
  assert.equal(fetches(), 2);
  window.YanVoteMap(h);
  assert.equal(fetches(), 2);
  window.document.body.insertAdjacentHTML("beforeend", STATIC("vmap-later", "house", {}));
  window.YanVoteMap(window.document.querySelectorAll("[data-vmap]")[2]);
  assert.equal(fetches(), 3);
  // A map with no patterns is skipped without an error, and not marked set up.
  window.document.body.insertAdjacentHTML("beforeend", `<div data-vmap><svg></svg></div>`);
  const bare = window.document.querySelectorAll("[data-vmap]")[3];
  window.YanVoteMap(bare);
  assert.equal(fetches(), 3);
  assert.equal(bare.hasAttribute("data-vmap-on"), false);
});

test("when the shapes don't load, the map is hidden and the buttons do nothing", async () => {
  const m = await load({ ok: false });
  assert.equal(m.root.hidden, true);
  assert.equal(m.svg.getAttribute("viewBox"), null);
  m.button("in");
  assert.equal(m.svg.getAttribute("viewBox"), null);
});
