// Tests for assets/js/member-activity.js: run with `make jstest` (node --test).
// Each test loads the real script into a jsdom page shaped like
// _includes/member_activity.html, then waits for DOMContentLoaded.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "member-activity.js"), "utf8");

async function load(body) {
  const dom = new JSDOM(`<!doctype html><body>${body}</body>`, {
    url: "https://example.test/members/Z000001/",
    runScripts: "outside-only",
  });
  const { window } = dom;
  const ready = new Promise((resolve) => window.document.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  return window;
}

function week(id, recent, kinds) {
  const rows = kinds.map((k, i) => `<li data-act id="${id}-${i}" data-kind="${k}"><a href="#">row</a></li>`).join("");
  return `<div data-week id="${id}" data-recent="${recent}"><h3><span>${id}</span> <span data-week-counts>x</span></h3><ul>${rows}</ul></div>`;
}

// Six recent weeks and one older week with a vote against majority; two shown at first.
const FEED = `
<section data-activity data-shown="2">
  <button type="button" data-kind="all" aria-pressed="true">All</button>
  <button type="button" data-kind="vote" aria-pressed="false">Votes</button>
  <button type="button" data-kind="introduced" aria-pressed="false">Introduced</button>
  <button type="button" data-kind="against" aria-pressed="false">Against majority</button>
  ${week("w1", true, ["vote", "vote against", "introduced", "cosponsored"])}
  ${week("w2", true, ["vote"])}
  ${week("w3", true, ["introduced"])}
  ${week("w4", true, ["vote"])}
  ${week("w5", true, ["vote against"])}
  ${week("old", false, ["vote against"])}
  <p data-empty data-against-text="No votes against the party majority." hidden>None in the latest weeks with activity.</p>
  <button type="button" data-more-weeks hidden>Show more</button>
</section>`;

const shownWeeks = (d) => [...d.querySelectorAll("[data-week]")].filter((w) => !w.hidden).map((w) => w.id);
const counts = (d, id) => d.getElementById(id).querySelector("[data-week-counts]").textContent;
const click = (d, kind) => d.querySelector(`button[data-kind="${kind}"]`).click();
const more = (d) => d.querySelector("[data-more-weeks]");

test("first weeks show, then Show more adds the next ones", async () => {
  const { document } = await load(FEED);
  assert.deepEqual(shownWeeks(document), ["w1", "w2"]);
  assert.equal(counts(document, "w1"), "2 votes · 1 introduced · 1 cosponsored");
  assert.equal(more(document).hidden, false);
  more(document).click();
  assert.deepEqual(shownWeeks(document), ["w1", "w2", "w3", "w4"]);
  assert.equal(document.activeElement, document.querySelector("#w3 a"));
  more(document).click();
  // The older week is for Against majority only.
  assert.deepEqual(shownWeeks(document), ["w1", "w2", "w3", "w4", "w5"]);
  assert.equal(more(document).hidden, true);
});

test("a filter hides other rows, weeks with none, and starts over", async () => {
  const { document } = await load(FEED);
  more(document).click();
  click(document, "introduced");
  assert.deepEqual(shownWeeks(document), ["w1", "w3"]);
  assert.equal(document.getElementById("w1-0").hidden, true);
  assert.equal(document.getElementById("w1-2").hidden, false);
  assert.equal(counts(document, "w1"), "1 introduced");
  assert.equal(more(document).hidden, true);
  click(document, "vote");
  assert.deepEqual(shownWeeks(document), ["w1", "w2"]);
  assert.equal(counts(document, "w1"), "2 votes");
});

test("Against majority reaches the older weeks", async () => {
  const { document } = await load(FEED);
  click(document, "against");
  assert.deepEqual(shownWeeks(document), ["w1", "w5"]);
  assert.equal(counts(document, "w1"), "1 vote against majority");
  more(document).click();
  assert.deepEqual(shownWeeks(document), ["w1", "w5", "old"]);
});

test("the empty line names the filter", async () => {
  const body = FEED.replace(/vote against/g, "vote");
  const { document } = await load(body);
  const empty = document.querySelector("[data-empty]");
  assert.equal(empty.hidden, true);
  click(document, "against");
  assert.equal(empty.hidden, false);
  assert.equal(empty.textContent, "No votes against the party majority.");
  click(document, "all");
  assert.equal(empty.hidden, true);
});
