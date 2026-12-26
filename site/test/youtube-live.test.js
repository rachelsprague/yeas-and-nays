// Tests for assets/js/youtube-live.js: run with `make jstest` (node --test).
// Each test answers the page's fetch itself and runs the minute check by hand.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "youtube-live.js"), "utf8");

const ENDPOINT = "https://yan-youtube-live.example.workers.dev/";
const CHANNEL = "https://www.youtube.com/@yeasandnaysdata";
const STREAM = "https://www.youtube.com/watch?v=dQw4w9WgXcQ";

const LINE = `<p class="live-line" id="band" data-youtube-live="${ENDPOINT}" hidden>
  Live on YouTube <a id="band-link" href="${CHANNEL}" data-youtube-live-link>Watch</a></p>`;
const KEEP_UP = `<p id="keep" data-youtube-live="${ENDPOINT}" hidden>
  Live now <a id="keep-link" href="${CHANNEL}" data-youtube-live-link>Watch</a></p>`;

// answer: what each fetch resolves to: an object (JSON), a status number, or an Error.
async function load(answer, body = LINE + KEEP_UP) {
  const dom = new JSDOM(`<!doctype html><body>${body}</body>`, { runScripts: "outside-only" });
  const { window } = dom;
  const page = { window, document: window.document, answer, calls: [], timers: [], now: 0, visibility: "visible" };
  window.Date.now = () => page.now;
  window.setInterval = (fn, ms) => page.timers.push({ fn, ms });
  Object.defineProperty(window.document, "visibilityState", { get: () => page.visibility });
  window.fetch = (url, opts) => {
    page.calls.push({ url, opts });
    const a = page.answer;
    if (a instanceof Error) return Promise.reject(a);
    if (typeof a === "number") return Promise.resolve({ ok: false, status: a, json: () => Promise.reject(new Error("no body")) });
    return Promise.resolve({ ok: true, status: 200, json: () => Promise.resolve(a) });
  };
  const ready = new Promise((resolve) => window.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  await settle();
  page.el = (id) => page.document.getElementById(id);
  page.tick = async () => { page.now += 60 * 1000; page.timers.forEach((t) => t.fn()); await settle(); };
  page.show = async (state) => {
    page.visibility = state;
    page.window.document.dispatchEvent(new page.window.Event("visibilitychange"));
    await settle();
  };
  return page;
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

test("while live, every line shows and links to the stream", async () => {
  const page = await load({ live: true, url: STREAM });
  for (const id of ["band", "keep"]) {
    assert.equal(page.el(id).hidden, false);
    assert.ok(page.el(id).classList.contains("is-live"));
    assert.equal(page.el(`${id}-link`).href, STREAM);
  }
  assert.equal(page.calls.length, 1, "one check for every line on the page");
  assert.equal(page.calls[0].url, ENDPOINT);
  assert.equal(page.calls[0].opts.credentials, "omit");
});

test("not live: the lines stay hidden and keep the channel link", async () => {
  const page = await load({ live: false });
  assert.equal(page.el("band").hidden, true);
  assert.ok(!page.el("band").classList.contains("is-live"));
  assert.equal(page.el("band-link").href, CHANNEL);
});

test("a failed check counts as not live", async () => {
  for (const answer of [503, new Error("network"), null, { live: true }]) {
    const page = await load(answer);
    assert.equal(page.el("band").hidden, true, String(answer));
    assert.ok(!page.el("band").classList.contains("is-live"));
  }
});

test("a stream address that isn't a YouTube watch link is ignored", async () => {
  const page = await load({ live: true, url: "javascript:alert(1)" });
  assert.equal(page.el("band").hidden, true);
  assert.equal(page.el("band-link").href, CHANNEL);
});

test("the minute check hides the line when the stream ends", async () => {
  const page = await load({ live: true, url: STREAM });
  assert.equal(page.timers.length, 1);
  assert.equal(page.timers[0].ms, 60 * 1000);
  page.answer = { live: false };
  await page.tick();
  assert.equal(page.el("band").hidden, true);
  assert.equal(page.calls.length, 2);
});

test("a hidden tab doesn't check; coming back after a minute checks at once", async () => {
  const page = await load({ live: false });
  await page.show("hidden");
  await page.tick();
  assert.equal(page.calls.length, 1, "no check while hidden");
  page.answer = { live: true, url: STREAM };
  await page.show("visible");
  assert.equal(page.calls.length, 2);
  assert.equal(page.el("band").hidden, false);
});

test("coming back within the minute waits for the next check", async () => {
  const page = await load({ live: false });
  await page.show("hidden");
  await page.show("visible");
  assert.equal(page.calls.length, 1);
});

test("a slow earlier answer doesn't overwrite a newer one", async () => {
  const page = await load({ live: false });
  // Hold the next answer, start a newer check that answers live, then release the old one.
  let release;
  page.window.fetch = (url, opts) => {
    page.calls.push({ url, opts });
    if (!release) {
      return new Promise((resolve) => {
        release = () => resolve({ ok: true, status: 200, json: () => Promise.resolve({ live: false }) });
      });
    }
    return Promise.resolve({ ok: true, status: 200, json: () => Promise.resolve({ live: true, url: STREAM }) });
  };
  await page.tick();
  await page.tick();
  assert.equal(page.el("band").hidden, false);
  release();
  await settle();
  assert.equal(page.el("band").hidden, false, "the late 'not live' is ignored");
});

test("a page without a live line never calls the Worker", async () => {
  const page = await load({ live: true, url: STREAM }, "<p>Nothing here</p>");
  assert.equal(page.calls.length, 0);
  assert.equal(page.timers.length, 0);
});
