// Tests for assets/js/board.js: run with `make jstest` (node --test).
// Each test runs the page's timers and fetch itself.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "board.js"), "utf8");

const screen = (name, body = name) => `<section data-screen="${name}">${body}</section>`;
const board = (inner) => `<main data-board><div data-board-screens>${inner}</div></main>`;
const THREE = screen("votes") + screen("floor") + screen("recent");

// Resolves once DOMContentLoaded has run the script. `served` is what the
// page's own address returns to fetch (an HTML string, or an Error).
async function load(inner = THREE, { search = "", served } = {}) {
  const dom = new JSDOM(`<!doctype html><body>${board(inner)}</body>`, {
    url: `https://example.test/board/${search}`,
    runScripts: "outside-only",
  });
  const { window } = dom;
  const page = { window, document: window.document, timers: [], fetches: [], served };
  window.setInterval = (fn, ms) => page.timers.push({ fn, ms });
  window.fetch = (url, opts) => {
    page.fetches.push({ url, opts });
    if (page.served instanceof Error) return Promise.reject(page.served);
    return Promise.resolve({ ok: true, text: () => Promise.resolve(page.served) });
  };
  const ready = new Promise((resolve) => window.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  page.current = () => [...page.document.querySelectorAll("[data-screen].is-current")].map((s) => s.dataset.screen);
  page.tick = (ms) => Promise.all(page.timers.filter((t) => t.ms === ms).map((t) => t.fn()));
  return page;
}

const CYCLE = 25 * 1000;
const REFRESH = 5 * 60 * 1000;
const SHIFT = 3 * 60 * 1000;

test("shows the first screen, others hidden from screen readers and focus", async () => {
  const page = await load();
  assert.deepEqual(page.current(), ["votes"]);
  const [votes, floor] = page.document.querySelectorAll("[data-screen]");
  assert.equal(votes.hasAttribute("aria-hidden"), false);
  assert.equal(votes.hasAttribute("inert"), false);
  assert.equal(floor.getAttribute("aria-hidden"), "true");
  assert.equal(floor.hasAttribute("inert"), true);
  assert.ok(page.document.querySelector("[data-board]").classList.contains("is-cycling"));
});

test("moves to the next screen each cycle and wraps around", async () => {
  const page = await load();
  const seen = [];
  for (let i = 0; i < 4; i++) {
    await page.tick(CYCLE);
    seen.push(page.current()[0]);
  }
  assert.deepEqual(seen, ["floor", "recent", "votes", "floor"]);
});

test("?screen= pins that screen and doesn't cycle", async () => {
  const page = await load(THREE, { search: "?screen=recent" });
  assert.deepEqual(page.current(), ["recent"]);
  assert.equal(page.timers.filter((t) => t.ms === CYCLE).length, 0);
});

test("an unknown ?screen= cycles from the first screen", async () => {
  const page = await load(THREE, { search: "?screen=nope" });
  assert.deepEqual(page.current(), ["votes"]);
  await page.tick(CYCLE);
  assert.deepEqual(page.current(), ["floor"]);
});

test("a single screen doesn't cycle", async () => {
  const page = await load(screen("votes"));
  assert.deepEqual(page.current(), ["votes"]);
  assert.equal(page.timers.filter((t) => t.ms === CYCLE).length, 0);
});

test("refresh re-reads its own page, uncached", async () => {
  const page = await load(THREE, { served: board(THREE) });
  await page.tick(REFRESH);
  assert.equal(page.fetches.length, 1);
  assert.equal(page.fetches[0].url, "/board/");
  assert.equal(page.fetches[0].opts.cache, "no-store");
});

test("refresh swaps in changed screens and stays on the current one", async () => {
  const page = await load(THREE, { served: board(screen("votes", "new votes") + screen("floor", "new floor") + screen("recent")) });
  await page.tick(CYCLE);
  await page.tick(REFRESH);
  const floor = page.document.querySelector('[data-screen="floor"]');
  assert.equal(floor.textContent, "new floor");
  assert.deepEqual(page.current(), ["floor"]);
  assert.equal(page.document.querySelector('[data-screen="votes"]').getAttribute("aria-hidden"), "true");
});

test("refresh leaves the screens alone when the markup is unchanged", async () => {
  const page = await load(THREE, { served: board(THREE) });
  const before = page.document.querySelector('[data-screen="votes"]');
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector('[data-screen="votes"]'), before);
});

test("a failed refresh keeps the screens as they are", async () => {
  const page = await load(THREE, { served: new Error("offline") });
  const before = page.document.querySelector('[data-screen="votes"]');
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector('[data-screen="votes"]'), before);
  assert.deepEqual(page.current(), ["votes"]);
});

test("a screen dropped by a refresh falls back to the first screen", async () => {
  const page = await load(THREE, { served: board(screen("votes") + screen("recent")) });
  await page.tick(CYCLE);
  await page.tick(REFRESH);
  assert.deepEqual(page.current(), ["votes"]);
  await page.tick(CYCLE);
  assert.deepEqual(page.current(), ["recent"]);
});

test("a live floor line stays live across a refresh", async () => {
  const line = (text) => `<p data-live-from="2026-11-16T15:00:00-05:00">${text}</p>`;
  const page = await load(screen("floor", line("old")), { served: board(screen("floor", line("new"))) });
  page.document.querySelector("[data-live-from]").classList.add("is-live");
  await page.tick(REFRESH);
  const fresh = page.document.querySelector("[data-live-from]");
  assert.equal(fresh.textContent, "new");
  assert.ok(fresh.classList.contains("is-live"));
});

test("the board shifts a pixel or two at a time against burn-in", async () => {
  const page = await load();
  const el = page.document.querySelector("[data-board]");
  const seen = [];
  for (let i = 0; i < 6; i++) {
    await page.tick(SHIFT);
    seen.push(el.style.transform);
  }
  assert.equal(new Set(seen).size, 6);
  for (const t of seen) {
    const [x, y] = t.match(/-?\d+/g).map(Number);
    assert.ok(Math.abs(x) <= 2 && Math.abs(y) <= 2, t);
  }
});

test("without a board on the page, it does nothing", async () => {
  const dom = new JSDOM(`<!doctype html><body><p>Other page</p></body>`, { runScripts: "outside-only" });
  const timers = [];
  dom.window.setInterval = (fn, ms) => timers.push(ms);
  const ready = new Promise((resolve) => dom.window.addEventListener("DOMContentLoaded", resolve));
  dom.window.eval(SCRIPT);
  await ready;
  assert.deepEqual(timers, []);
});
