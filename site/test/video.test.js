// Tests for assets/js/video.js: run with `make jstest` (node --test).
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "video.js"), "utf8");

const card = (id, title = "What is cloture?") =>
  `<figure class="video"><a class="video-card" href="https://youtu.be/${id}" data-video="${id}" data-video-title="${title}">` +
  `<span class="video-title">${title}</span><span class="video-label">Play video</span></a></figure>`;

// times: how many times the script runs, as on a page with several videos
// (the include adds one script tag per video).
function load(body, times = 1) {
  const dom = new JSDOM(`<!doctype html><body>${body}</body>`, {
    url: "https://example.test/how/dictionary/cloture/",
    runScripts: "outside-only",
  });
  for (let i = 0; i < times; i++) dom.window.eval(SCRIPT);
  return dom.window;
}

function click(window, el, init = {}) {
  const event = new window.MouseEvent("click", { bubbles: true, cancelable: true, button: 0, ...init });
  el.dispatchEvent(event);
  return event;
}

test("before a click, the page has no player", () => {
  const window = load(card("I8rdIg9KsDU"));
  assert.equal(window.document.querySelector("iframe"), null);
  assert.ok(window.document.querySelector("a[data-video]"));
});

test("a click puts a youtube-nocookie player in the card's place", () => {
  const window = load(card("I8rdIg9KsDU"));
  const event = click(window, window.document.querySelector("a[data-video]"));
  assert.equal(event.defaultPrevented, true);
  assert.equal(window.document.querySelector("a[data-video]"), null);
  const frame = window.document.querySelector("figure.video > iframe.video-frame");
  assert.ok(frame);
  assert.equal(frame.src, "https://www.youtube-nocookie.com/embed/I8rdIg9KsDU?autoplay=1&rel=0");
  assert.equal(frame.title, "What is cloture?");
  assert.equal(frame.referrerPolicy, "strict-origin-when-cross-origin");
  assert.equal(window.document.activeElement, frame);
});

test("a click on the title inside the card plays it too", () => {
  const window = load(card("I8rdIg9KsDU"));
  click(window, window.document.querySelector(".video-title"));
  assert.ok(window.document.querySelector("iframe"));
});

test("a modified click opens YouTube instead", () => {
  for (const init of [{ metaKey: true }, { ctrlKey: true }, { shiftKey: true }, { button: 1 }]) {
    const window = load(card("I8rdIg9KsDU"));
    const event = click(window, window.document.querySelector("a[data-video]"), init);
    assert.equal(event.defaultPrevented, false, JSON.stringify(init));
    assert.equal(window.document.querySelector("iframe"), null, JSON.stringify(init));
  }
});

test("a malformed id stays a plain link", () => {
  const window = load(card("bad id"));
  const event = click(window, window.document.querySelector("a[data-video]"));
  assert.equal(event.defaultPrevented, false);
  assert.equal(window.document.querySelector("iframe"), null);
});

test("with two videos and the script loaded twice, each click makes one player", () => {
  const window = load(card("I8rdIg9KsDU") + card("LyRZMPMS-vU", "What is a motion to table?"), 2);
  const [first, second] = window.document.querySelectorAll("a[data-video]");
  click(window, first);
  click(window, second);
  const frames = [...window.document.querySelectorAll("iframe")];
  assert.deepEqual(frames.map((f) => f.title), ["What is cloture?", "What is a motion to table?"]);
});
