// Tests for assets/js/more-menu.js: run with `make jstest` (node --test).
// The <details> element opens and closes itself; the script only closes it on
// Escape, on a click or focus outside it, and when Back restores the page.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "more-menu.js"), "utf8");

const NAV = `<nav class="mainnav">
  <a href="/votes/">Votes</a>
  <details class="moremenu" data-moremenu>
    <summary>More</summary>
    <ul><li><a href="/about/">About</a></li></ul>
  </details>
</nav>
<input id="q" type="search">`;

function load(body = NAV) {
  const dom = new JSDOM(`<!doctype html><body>${body}</body>`, {
    url: "https://example.test/",
    runScripts: "outside-only",
  });
  dom.window.eval(SCRIPT);
  return dom.window;
}

function opened(window) {
  const menu = window.document.querySelector("[data-moremenu]");
  menu.open = true;
  return menu;
}

test("Escape closes the menu and returns focus to More", () => {
  const window = load();
  const menu = opened(window);
  menu.querySelector("a").focus();
  window.document.dispatchEvent(new window.KeyboardEvent("keydown", { key: "Escape" }));
  assert.equal(menu.open, false);
  assert.equal(window.document.activeElement, menu.querySelector("summary"));
});

test("Escape with the menu closed leaves focus where it is", () => {
  const window = load();
  const input = window.document.getElementById("q");
  input.focus();
  window.document.dispatchEvent(new window.KeyboardEvent("keydown", { key: "Escape" }));
  assert.equal(window.document.activeElement, input);
});

test("a click outside the menu closes it", () => {
  const window = load();
  const menu = opened(window);
  window.document.querySelector('a[href="/votes/"]').dispatchEvent(new window.MouseEvent("click", { bubbles: true }));
  assert.equal(menu.open, false);
});

test("a click inside the menu leaves it open", () => {
  const window = load();
  const menu = opened(window);
  menu.querySelector("ul").dispatchEvent(new window.MouseEvent("click", { bubbles: true }));
  assert.equal(menu.open, true);
});

test("focus moving outside the menu closes it", () => {
  const window = load();
  const menu = opened(window);
  menu.querySelector("a").focus();
  assert.equal(menu.open, true);
  window.document.getElementById("q").focus();
  assert.equal(menu.open, false);
});

test("a page restored from the back-forward cache starts with the menu closed", () => {
  const window = load();
  const menu = opened(window);
  window.dispatchEvent(new window.PageTransitionEvent("pageshow", { persisted: false }));
  assert.equal(menu.open, true);
  window.dispatchEvent(new window.PageTransitionEvent("pageshow", { persisted: true }));
  assert.equal(menu.open, false);
});

test("does nothing on a page without the menu", () => {
  assert.doesNotThrow(() => load(`<p>No nav here.</p>`));
});
