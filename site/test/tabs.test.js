// Tests for assets/js/tabs.js: run with `make jstest` (node --test).
// jsdom has no layout, so scrollIntoView is a counter.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "tabs.js"), "utf8");

const PAGE = `
<a href="#main">Skip</a>
<main id="main">
  <div class="tabs js-only" role="group">
    <button type="button" data-panel-tab="overview" aria-pressed="false">Overview</button>
    <button type="button" data-panel-tab="votes" aria-pressed="false">Votes</button>
    <button type="button" data-panel-tab="committees" aria-pressed="false">Committees</button>
  </div>
  <div id="overview" data-panel><h2 id="totals-h">Totals</h2></div>
  <div id="votes" data-panel><h2 id="area-h">Areas</h2><section id="senate-no-roll-call"></section></div>
  <div id="committees" data-panel><section id="hearings"></section><section id="closed"></section></div>
</main>`;

function load(hash = "", page = PAGE) {
  const dom = new JSDOM(`<!doctype html><body>${page}</body>`, {
    url: "https://example.test/activity/" + hash,
    runScripts: "outside-only",
  });
  const { window } = dom;
  window.scrolled = [];
  window.HTMLElement.prototype.scrollIntoView = function () { window.scrolled.push(this.id); };
  window.eval(SCRIPT);
  return window;
}

function shown(window) {
  return [...window.document.querySelectorAll("[data-panel]")].filter((p) => !p.hidden).map((p) => p.id);
}

function pressed(window) {
  return [...window.document.querySelectorAll("[data-panel-tab]")]
    .filter((b) => b.getAttribute("aria-pressed") === "true").map((b) => b.dataset.panelTab);
}

test("opens on the first panel with no hash", () => {
  const window = load();
  assert.deepEqual(shown(window), ["overview"]);
  assert.deepEqual(pressed(window), ["overview"]);
});

test("a panel's hash opens that panel", () => {
  const window = load("#committees");
  assert.deepEqual(shown(window), ["committees"]);
  assert.deepEqual(pressed(window), ["committees"]);
  assert.deepEqual(window.scrolled, []);
});

test("an older section link opens its panel and scrolls to the section", () => {
  for (const [hash, panel] of [["#hearings", "committees"], ["#closed", "committees"],
                               ["#senate-no-roll-call", "votes"], ["#area-h", "votes"]]) {
    const window = load(hash);
    assert.deepEqual(shown(window), [panel], hash);
    assert.deepEqual(window.scrolled, [hash.slice(1)], hash);
  }
});

test("a hash outside every panel leaves the first panel open", () => {
  const window = load("#main");
  assert.deepEqual(shown(window), ["overview"]);
  assert.deepEqual(window.scrolled, []);
});

test("clicking a tab shows its panel and records it in the address", () => {
  const window = load();
  window.document.querySelector('[data-panel-tab="votes"]').click();
  assert.deepEqual(shown(window), ["votes"]);
  assert.deepEqual(pressed(window), ["votes"]);
  assert.equal(window.location.hash, "#votes");
  assert.deepEqual(window.scrolled, []);
});

test("Back returns to the earlier tab, and to the first panel with no hash", () => {
  const window = load();
  window.document.querySelector('[data-panel-tab="votes"]').click();
  window.document.querySelector('[data-panel-tab="committees"]').click();
  window.history.replaceState(null, "", "#votes");
  window.dispatchEvent(new window.PopStateEvent("popstate"));
  assert.deepEqual(shown(window), ["votes"]);
  window.history.replaceState(null, "", "/activity/");
  window.dispatchEvent(new window.PopStateEvent("popstate"));
  assert.deepEqual(shown(window), ["overview"]);
});

test("a same-page link to a section opens its panel", () => {
  const window = load();
  window.history.replaceState(null, "", "#hearings");
  window.dispatchEvent(new window.HashChangeEvent("hashchange"));
  assert.deepEqual(shown(window), ["committees"]);
  assert.deepEqual(window.scrolled, ["hearings"]);
});

test("a malformed hash leaves the first panel open, without an error", () => {
  const window = load("#%E0%A4%A");
  assert.deepEqual(shown(window), ["overview"]);
  window.history.replaceState(null, "", "#%E0");
  window.dispatchEvent(new window.HashChangeEvent("hashchange"));
  assert.deepEqual(shown(window), ["overview"]);
});

test("clicking the open tab again adds no history entry", () => {
  const window = load();
  const before = window.history.length;
  window.document.querySelector('[data-panel-tab="overview"]').click();
  assert.equal(window.history.length, before);
  assert.equal(window.location.hash, "");
  window.document.querySelector('[data-panel-tab="votes"]').click();
  window.document.querySelector('[data-panel-tab="votes"]').click();
  assert.equal(window.history.length, before + 1);
});

test("with no Overview panel (no vote volume yet), Votes opens first", () => {
  const page = PAGE.replace(/<button[^>]*"overview"[^>]*>Overview<\/button>/, "")
                   .replace(/<div id="overview".*?<\/div>/, "");
  const window = load("", page);
  assert.deepEqual(shown(window), ["votes"]);
  assert.deepEqual(pressed(window), ["votes"]);
});
