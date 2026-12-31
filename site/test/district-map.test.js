// Tests for assets/js/district-map.js's ZIP code search: run with `make jstest`
// (node --test). jsdom has no SVG geometry, so each district's path gets a
// stub getBBox and the map has no city labels (they read a transform).
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const JS = path.join(__dirname, "..", "assets", "js");
// map-zoom.js first, as on the page.
const SCRIPT = ["map-zoom.js", "district-map.js"].map((f) => fs.readFileSync(path.join(JS, f), "utf8")).join("\n");

const PEOPLE = {
  "KY-1": { where: "Kentucky, 1st District", places: [], more_places: 0, rep: { name: "Rep One", id: "A000001", party: "R", initials: "RO" }, senators: [] },
  "KY-2": { where: "Kentucky, 2nd District", places: [], more_places: 0, rep: { name: "Rep Two", id: "A000002", party: "D" }, senators: [] },
  "WY": { where: "Wyoming, At Large", places: [], more_places: 0, rep: null, senators: [] },
};

const LOOKUP = { congress: 120, districts: { "KY-1": "01001 40001 40002", "KY-2": "40002 40003", "WY": "82001" }, no_voting_member: "20001 00601" };

// As /find/districts.svg serves it: its own <style>, for viewing it alone.
const MAP = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 500">
  <style>.districts path { fill: #E6E3DC; }</style>
  <g class="districts">
    <a href="/m/1/" target="_top" data-seat="KY-1"><path d="M0 0l10 0 0 10z"/></a>
    <a href="/m/2/" target="_top" data-seat="KY-2"><path d="M10 0l10 0 0 10z"/></a>
    <a href="/m/3/" target="_top" data-seat="WY"><path d="M30 0l10 0 0 10z"/></a>
  </g>
</svg>`;

const PAGE = `
  <div class="zipfind">
    <form data-zip="/assets/maps/zip-120.json"><input id="f-zip"><button type="submit">Find</button></form>
    <div data-zip-note hidden></div>
  </div>
  <section data-dmap>
    <div class="dmap-frame" data-map="/find/districts.svg" data-people="/find/districts.json">
      <noscript><object data="/find/districts.svg"></object></noscript>
    </div>
    <div data-card><p class="soft">Choose a district on the map.</p></div>
  </section>`;

const ok = (body) => ({ ok: true, text: async () => body, json: async () => body });
const FILES = { "/find/districts.svg": () => ok(MAP), "/find/districts.json": () => ok(PEOPLE) };
const tick = () => new Promise((resolve) => setTimeout(resolve, 0));
const seat = (window, s) => window.document.querySelector(`a[data-seat="${s}"]`);

// respond answers the ZIP lookup; files answers the map's own two files.
// hold: false waits for the map to load before returning.
async function load(respond = () => ok(LOOKUP), { files = FILES, hold = false } = {}) {
  const dom = new JSDOM(`<!doctype html><body>${PAGE}</body>`, {
    url: "https://example.test/find/",
    runScripts: "outside-only",
    pretendToBeVisual: true,
  });
  const { window } = dom;
  window.fetched = [];
  window.mapFetched = [];
  window.fetch = async (url) => {
    if (files[url]) { window.mapFetched.push(url); return files[url](); }
    window.fetched.push(url);
    return respond();
  };
  window.SVGElement.prototype.getBBox = function () { return { x: 0, y: 0, width: 10, height: 10 }; };
  window.Element.prototype.scrollIntoView = () => {};
  const ready = new Promise((resolve) => window.document.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  if (!hold) await tick();
  return window;
}

async function search(window, zip) {
  const doc = window.document;
  doc.querySelector("#f-zip").value = zip;
  doc.querySelector("form[data-zip]").dispatchEvent(new window.Event("submit", { cancelable: true }));
  await tick();
  return doc.querySelector("[data-zip-note]");
}

test("fetches the map and card facts, and puts the map in its frame without its own styles", async () => {
  const window = await load();
  const doc = window.document;
  assert.deepEqual(window.mapFetched.sort(), ["/find/districts.json", "/find/districts.svg"]);
  const frame = doc.querySelector(".dmap-frame");
  assert.ok(frame.classList.contains("loaded"));
  assert.equal(frame.querySelector("noscript"), null);
  const svg = frame.querySelector("svg");
  assert.equal(svg.namespaceURI, "http://www.w3.org/2000/svg");
  assert.equal(svg.querySelector("style"), null);
  assert.equal(svg.querySelectorAll("a[data-seat]").length, 3);
  // A click chooses the district, from the fetched card facts.
  seat(window, "KY-2").querySelector("path").dispatchEvent(new window.MouseEvent("click", { bubbles: true, cancelable: true }));
  assert.ok(seat(window, "KY-2").classList.contains("on"));
  assert.match(doc.querySelector("[data-card]").textContent, /Rep Two/);
});

test("a ZIP code searched before the map arrives is answered once it does", async () => {
  let arrive;
  const late = new Promise((resolve) => { arrive = resolve; });
  const files = { ...FILES, "/find/districts.svg": async () => { await late; return ok(MAP); } };
  const window = await load(undefined, { files, hold: true });
  // Not every browser in use has requestSubmit (Safari before 16).
  window.HTMLFormElement.prototype.requestSubmit = undefined;
  const note = await search(window, "40001");
  assert.equal(note.hidden, true);
  assert.deepEqual(window.fetched, []);
  arrive();
  await tick();
  await tick();
  assert.equal(note.textContent, "ZIP code 40001 is in Kentucky, 1st District.");
});

test("a ZIP code searched before the map fails to arrive says the search didn't load", async () => {
  let fail;
  const late = new Promise((resolve) => { fail = resolve; });
  const files = { ...FILES, "/find/districts.svg": async () => { await late; return { ok: false, status: 503 }; } };
  const window = await load(undefined, { files, hold: true });
  const note = await search(window, "40001");
  assert.equal(note.hidden, true);
  fail();
  await tick();
  await tick();
  assert.match(note.textContent, /^The ZIP code search didn't load\./);
  assert.match(window.document.querySelector(".dmap-frame").textContent, /^The map didn't load\./);
});

test("an error setting the map up leaves the map in place, not reported as a failed load", async () => {
  const window = await load(undefined, { hold: true });
  window.YanMapZoom = () => { throw new Error("broken"); };
  const thrown = [];
  window.addEventListener("error", (e) => { thrown.push(e.error && e.error.message); e.preventDefault(); });
  await tick();
  await tick();
  assert.deepEqual(thrown, ["broken"]);
  const frame = window.document.querySelector(".dmap-frame");
  assert.ok(frame.querySelector("svg"));
  assert.doesNotMatch(frame.textContent, /didn't load/);
});

test("a district missing from the card facts (files from different builds) can't be chosen", async () => {
  const { WY, ...older } = PEOPLE;
  const files = { ...FILES, "/find/districts.json": () => ok(older) };
  const window = await load(undefined, { files });
  seat(window, "WY").querySelector("path").dispatchEvent(new window.MouseEvent("click", { bubbles: true, cancelable: true }));
  assert.equal(seat(window, "WY").classList.contains("on"), false);
  assert.equal(window.document.querySelector("[data-card]").textContent, "Choose a district on the map.");
  assert.match((await search(window, "82001")).textContent, /^No ZIP Code Tabulation Area matches 82001\./);
});

for (const [file, kind] of [["/find/districts.svg", "map"], ["/find/districts.json", "card facts"]]) {
  test(`if the ${kind} fail to load, the frame and the ZIP code search say so`, async () => {
    const files = { ...FILES, [file]: () => ({ ok: false, status: 503 }) };
    const window = await load(undefined, { files });
    const frame = window.document.querySelector(".dmap-frame");
    assert.equal(frame.querySelector("svg"), null);
    assert.match(frame.textContent, /^The map didn't load\./);
    assert.match((await search(window, "40001")).textContent, /^The ZIP code search didn't load\./);
    assert.deepEqual(window.fetched, []);
  });
}

test("a file that isn't an svg counts as not loaded", async () => {
  const files = { ...FILES, "/find/districts.svg": () => ok("<html><body>Not found</body></html>") };
  const window = await load(undefined, { files });
  assert.match(window.document.querySelector(".dmap-frame").textContent, /^The map didn't load\./);
});

test("a ZIP code in one district chooses it and shows its card", async () => {
  const window = await load();
  const note = await search(window, "40001");
  assert.equal(note.hidden, false);
  assert.equal(note.textContent, "ZIP code 40001 is in Kentucky, 1st District.");
  assert.ok(seat(window, "KY-1").classList.contains("on"));
  assert.match(window.document.querySelector("[data-card]").textContent, /Rep One/);
});

test("the card shows each member's portrait over their initials, and the initials alone when it fails", async () => {
  const window = await load();
  await search(window, "40001");
  const link = window.document.querySelector("[data-card] a.dmap-member");
  assert.equal(link.getAttribute("href"), "/members/A000001/");
  const box = link.querySelector(".portrait.xs");
  assert.equal(box.querySelector(".initials").textContent, "RO");
  assert.equal(box.querySelector(".initials").getAttribute("aria-hidden"), "true");
  const img = box.querySelector("img");
  assert.equal(img.getAttribute("src"), "https://unitedstates.github.io/images/congress/225x275/A000001.jpg");
  assert.equal(img.getAttribute("alt"), "");
  img.dispatchEvent(new window.Event("error"));
  assert.equal(box.querySelector("img"), null);
  assert.equal(box.textContent, "RO");
});

test("an at-large ZIP code names the state", async () => {
  const window = await load();
  assert.equal((await search(window, "82001")).textContent, "ZIP code 82001 is in Wyoming, At Large.");
});

test("a split ZIP code highlights every district and chooses none", async () => {
  const window = await load();
  const note = await search(window, "40002");
  assert.match(note.textContent, /^ZIP code 40002 is split between 2 districts\./);
  assert.ok(seat(window, "KY-1").classList.contains("zip"));
  assert.ok(seat(window, "KY-2").classList.contains("zip"));
  assert.equal(window.document.querySelectorAll("a.on").length, 0);
  assert.equal(window.document.querySelector("[data-card]").textContent, "Choose a district on the map.");
  const buttons = [...note.querySelectorAll(".zipseats button")].map((b) => b.textContent);
  assert.deepEqual(buttons, ["Kentucky, 1st District", "Kentucky, 2nd District"]);
  assert.equal(note.querySelector("a").href, "https://www.house.gov/representatives/find-your-representative");
});

test("a split ZIP code's buttons choose that district", async () => {
  const window = await load();
  const note = await search(window, "40002");
  note.querySelectorAll(".zipseats button")[1].click();
  assert.ok(seat(window, "KY-2").classList.contains("on"));
  assert.match(window.document.querySelector("[data-card]").textContent, /Rep Two/);
});

test("a split ZIP code clears an earlier choice, and a new search clears the highlight", async () => {
  const window = await load();
  await search(window, "40001");
  await search(window, "40002");
  assert.equal(seat(window, "KY-1").classList.contains("on"), false);
  await search(window, "40003");
  assert.equal(window.document.querySelectorAll("a.zip").length, 0);
  assert.ok(seat(window, "KY-2").classList.contains("on"));
});

test("a ZIP code with no tabulation area points to house.gov", async () => {
  const window = await load();
  const note = await search(window, "99999");
  assert.match(note.textContent, /^No ZIP Code Tabulation Area matches 99999\./);
  assert.equal(note.querySelector("a").href, "https://www.house.gov/representatives/find-your-representative");
  assert.equal(window.document.querySelectorAll("a.on, a.zip").length, 0);
});

test("ZIP codes keep their leading zeros", async () => {
  const window = await load();
  assert.equal((await search(window, "01001")).textContent, "ZIP code 01001 is in Kentucky, 1st District.");
  assert.match((await search(window, "00601")).textContent, /District of Columbia or a U\.S\. territory/);
  assert.match((await search(window, "1001")).textContent, /^Enter a five-digit ZIP code\./);
});

for (const [zip, kind] of [["99999", "no match"], ["00601", "no voting member"]]) {
  test(`a ${kind} search clears an earlier district's card`, async () => {
    const window = await load();
    await search(window, "40001");
    await search(window, zip);
    assert.equal(window.document.querySelectorAll("a.on").length, 0);
    assert.equal(window.document.querySelector("[data-card]").textContent, "Choose a district on the map.");
  });
}

test("a ZIP code where no member votes says so", async () => {
  const window = await load();
  assert.match((await search(window, "20001")).textContent, /District of Columbia or a U\.S\. territory/);
});

test("anything but five digits asks for a ZIP code without fetching", async () => {
  const window = await load();
  for (const zip of ["", "4000", "400011", "4000a"]) {
    assert.equal((await search(window, zip)).textContent, "Enter a five-digit ZIP code.");
  }
  assert.deepEqual(window.fetched, []);
});

test("the lookup is fetched once, then reused", async () => {
  const window = await load();
  await search(window, "40001");
  await search(window, " 40003 ");
  assert.deepEqual(window.fetched, ["/assets/maps/zip-120.json"]);
});

test("a failed lookup says so and is tried again on the next search", async () => {
  let ok = false;
  const window = await load(() => (ok ? { ok: true, json: async () => LOOKUP } : { ok: false, status: 503 }));
  assert.match((await search(window, "40001")).textContent, /^The ZIP code lookup didn't load\./);
  ok = true;
  assert.equal((await search(window, "40001")).textContent, "ZIP code 40001 is in Kentucky, 1st District.");
  assert.equal(window.fetched.length, 2);
});

test("zooms the map to the ZIP code's districts", async () => {
  const window = await load();
  await search(window, "40001");
  const box = window.document.querySelector("svg").getAttribute("viewBox").split(" ").map(Number);
  // The 10 x 10 district, as wide as the 2:1 map needs to show its height, with a margin.
  assert.deepEqual(box, [0, 0, 30, 15]);
});
