// Tests for assets/js/jumpnav.js: run with `make jstest` (node --test).
// jsdom has no layout, so each test says where the row's bottom and each
// group's top are on screen, then scrolls so the script rechecks.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const JUMPNAV = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "jumpnav.js"), "utf8");

// A member page's row and groups, as _layouts/member.html writes them.
const PAGE = `
<main>
  <nav class="jumpnav" data-jumpnav><ul>
    <li><a href="#contact">Contact and state</a></li>
    <li><a href="#voting-record">Voting record</a></li>
    <li><a href="#campaign-finance">Campaign finance</a></li>
  </ul></nav>
  <div id="contact" class="group"></div>
  <div id="voting-record" class="group"></div>
  <section id="campaign-finance" class="group"></section>
</main>`;

const ROW_BOTTOM = 45;

function load() {
  const dom = new JSDOM(`<!doctype html><body>${PAGE}</body>`, {
    url: "https://example.test/members/X000001/",
    runScripts: "outside-only",
    pretendToBeVisual: true,
  });
  return dom.window;
}

// Puts each group's top at these screen offsets (in page order), the row's
// top at rowTop (0 when pinned), sets the scroll position and page height,
// and lets the script recheck.
function place(window, tops, { scrollY = 500, height = 5000, rowTop = 0 } = {}) {
  const { document } = window;
  document.querySelector("[data-jumpnav]").getBoundingClientRect = () => ({ top: rowTop, bottom: rowTop + ROW_BOTTOM });
  ["contact", "voting-record", "campaign-finance"].forEach((id, i) => {
    document.getElementById(id).getBoundingClientRect = () => ({ top: tops[i] });
  });
  Object.defineProperty(window, "scrollY", { value: scrollY, configurable: true });
  Object.defineProperty(document.documentElement, "scrollHeight", { value: height, configurable: true });
  window.dispatchEvent(new window.Event("scroll"));
  return new Promise((resolve) => window.requestAnimationFrame(() => resolve()));
}

function marked(document) {
  return [...document.querySelectorAll('[data-jumpnav] a[aria-current="location"]')].map((a) => a.getAttribute("href"));
}

test("no link is marked above the first group", async () => {
  const window = load();
  window.eval(JUMPNAV);
  await place(window, [300, 1200, 2400], { scrollY: 0 });
  assert.deepEqual(marked(window.document), []);
});

test("no link is marked before the row is pinned, though the first group is just below it", async () => {
  const window = load();
  window.eval(JUMPNAV);
  await place(window, [700, 1600, 2800], { scrollY: 0, rowTop: 650 });
  assert.deepEqual(marked(window.document), []);
  await place(window, [40, 940, 2140], { scrollY: 660 });
  assert.deepEqual(marked(window.document), ["#contact"]);
});

test("marks the last group whose top has reached the row, and only that one", async () => {
  const window = load();
  window.eval(JUMPNAV);
  await place(window, [-800, 60, 1400]);
  assert.deepEqual(marked(window.document), ["#voting-record"]);
  await place(window, [-2000, -900, 20]);
  assert.deepEqual(marked(window.document), ["#campaign-finance"]);
  await place(window, [-100, 900, 2000]);
  assert.deepEqual(marked(window.document), ["#contact"]);
});

test("a group just below the row, where a jump lands it, counts as reached", async () => {
  const window = load();
  window.eval(JUMPNAV);
  // A jump leaves a group's top 72px from the top of the screen (site.css), 27px below the row.
  await place(window, [-800, 72, 1400]);
  assert.deepEqual(marked(window.document), ["#voting-record"]);
});

test("at the bottom of the page the last group is marked, even if short", async () => {
  const window = load();
  window.eval(JUMPNAV);
  // jsdom's window is 768px tall: scrolled to 4232 of 5000 is the bottom.
  await place(window, [-3000, -1500, 400], { scrollY: 5000 - window.innerHeight, height: 5000 });
  assert.deepEqual(marked(window.document), ["#campaign-finance"]);
});

test("keeps the marked link in view when the row scrolls sideways", async () => {
  const window = load();
  const { document } = window;
  const list = document.querySelector("[data-jumpnav] ul");
  Object.defineProperty(list, "scrollWidth", { value: 600, configurable: true });
  Object.defineProperty(list, "clientWidth", { value: 300, configurable: true });
  const last = document.querySelector('a[href="#campaign-finance"]');
  Object.defineProperty(last, "offsetLeft", { value: 420, configurable: true });
  Object.defineProperty(last, "offsetWidth", { value: 130, configurable: true });
  const first = document.querySelector('a[href="#contact"]');
  Object.defineProperty(first, "offsetLeft", { value: 0, configurable: true });
  Object.defineProperty(first, "offsetWidth", { value: 140, configurable: true });
  window.eval(JUMPNAV);
  await place(window, [-2000, -900, 20]);
  assert.equal(list.scrollLeft, 250);
  await place(window, [-100, 900, 2000]);
  assert.equal(list.scrollLeft, 0);
});

test("does nothing on a page without the row", () => {
  const dom = new JSDOM("<!doctype html><body><main></main></body>", { runScripts: "outside-only" });
  assert.doesNotThrow(() => dom.window.eval(JUMPNAV));
});
