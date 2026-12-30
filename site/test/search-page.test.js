// Tests for site/search/index.html's inline script: run with `make jstest`
// (node --test). PagefindUI is a stand-in that keeps the options it was given,
// so the result images rule can be checked without a built index.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const PAGE = fs.readFileSync(path.join(__dirname, "..", "search", "index.html"), "utf8");
// The page's own script: the last <script> with no src, found by parsing the
// page (its Liquid front matter and comments are inert text to the parser).
const SCRIPT = [...new JSDOM(PAGE).window.document.querySelectorAll("script:not([src])")].pop().textContent;

function load() {
  const dom = new JSDOM(
    `<!doctype html><body><div id="search"><p data-search-fallback>Search isn't available.</p></div></body>`,
    { url: "https://example.test/search/?q=Massie", runScripts: "outside-only" }
  );
  const { window } = dom;
  window.eval(`
    window.PagefindUI = function (options) { window.pagefindOptions = options; };
    window.PagefindUI.prototype.triggerSearch = function (q) { window.searched = q; };
  `);
  window.eval(SCRIPT);
  return window;
}

const result = (url) => ({ url, meta: { title: "T", image: "https://unitedstates.github.io/images/congress/225x275/X000001.jpg" } });

test("shows result images and removes the fallback once the UI is built", () => {
  const window = load();
  assert.equal(window.pagefindOptions.showImages, true);
  assert.equal(window.document.querySelector("[data-search-fallback]"), null);
  assert.equal(window.searched, "Massie");
});

test("only a member page's result keeps its image", () => {
  const { pagefindOptions } = load();
  const keep = (url) => "image" in pagefindOptions.processResult(result(url)).meta;
  assert.equal(keep("/members/M001184/"), true);
  assert.equal(keep("https://example.test/members/M001184/"), true);
  for (const url of ["/votes/119/house/1/139/", "/bills/119/hres-1655/", "/members/", "/how/vetoes/", "/members/M001184/extra/"]) {
    assert.equal(keep(url), false, url);
  }
});

test("a result with no meta passes through", () => {
  const { pagefindOptions } = load();
  assert.deepEqual(pagefindOptions.processResult({ url: "/votes/1/" }), { url: "/votes/1/" });
});

test("a portrait that fails to load is removed", () => {
  const window = load();
  const doc = window.document;
  const thumb = doc.createElement("div");
  const img = doc.createElement("img");
  thumb.appendChild(img);
  doc.querySelector("#search").appendChild(thumb);
  img.dispatchEvent(new window.Event("error"));
  assert.equal(thumb.querySelector("img"), null);
});
