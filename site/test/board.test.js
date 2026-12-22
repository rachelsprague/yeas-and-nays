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
// `layout(window)`, if given, runs first, to stand in for the layout jsdom
// doesn't do (the fit-by-height tests).
async function load(inner = THREE, { search = "", served, layout } = {}) {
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
  if (layout) layout(window);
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

test("a line already live at load doesn't make every refresh swap", async () => {
  // live-floor.js runs first and marks the line live before board.js reads
  // the screens; the served page never carries that mark.
  const line = `<p class="live-line" data-live-from="2026-11-16T15:00:00-05:00">Live</p>`;
  const bare = `<p data-live-from="2026-11-16T15:00:00-05:00">Live</p>`;
  const html = screen("votes") + screen("floor", line + bare);
  const dom = new JSDOM(`<!doctype html><body>${board(html)}</body>`, { url: "https://example.test/board/", runScripts: "outside-only" });
  const { window } = dom;
  const timers = [];
  window.setInterval = (fn, ms) => timers.push({ fn, ms });
  window.fetch = () => Promise.resolve({ ok: true, text: () => Promise.resolve(board(html)) });
  window.addEventListener("DOMContentLoaded", () => {
    window.document.querySelectorAll("[data-live-from]").forEach((el) => el.classList.add("is-live"));
  });
  const ready = new Promise((resolve) => window.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  const before = window.document.querySelector('[data-screen="floor"]');
  await Promise.all(timers.filter((t) => t.ms === REFRESH).map((t) => t.fn()));
  assert.equal(window.document.querySelector('[data-screen="floor"]'), before);
});

test("a not-ok response or a page with no screens keeps the screens as they are", async () => {
  for (const served of ["<p>No board here</p>", null]) {
    const page = await load(THREE, { served });
    if (served === null) page.window.fetch = () => Promise.resolve({ ok: false, status: 404, text: () => Promise.resolve(board(screen("new"))) });
    const before = page.document.querySelector('[data-screen="votes"]');
    await page.tick(REFRESH);
    assert.equal(page.document.querySelector('[data-screen="votes"]'), before);
    assert.deepEqual(page.current(), ["votes"]);
  }
});

test("the board's contents shift a pixel or two at a time against burn-in", async () => {
  const page = await load();
  const el = page.document.querySelector("[data-board]");
  const seen = [];
  for (let i = 0; i < 6; i++) {
    await page.tick(SHIFT);
    const x = el.style.getPropertyValue("--board-x");
    const y = el.style.getPropertyValue("--board-y");
    assert.match(x, /^-?\dpx$/);
    assert.match(y, /^-?\dpx$/);
    assert.ok(Math.abs(parseInt(x, 10)) <= 2 && Math.abs(parseInt(y, 10)) <= 2, `${x} ${y}`);
    seen.push(`${x} ${y}`);
  }
  assert.equal(new Set(seen).size, 6);
  assert.equal(el.style.transform, "");
});

// A board with its header: the "Updated" time, the count and the dots.
const withHeader = (inner, updated = "Updated 3 p.m. ET, Nov. 30, 2026") =>
  `<main data-board><header><span data-board-updated>${updated}</span><span data-board-count></span>` +
  `<span data-board-dots></span></header><div data-board-screens>${inner}</div></main>`;

async function loadWithHeader(opts = {}) {
  const dom = new JSDOM(`<!doctype html><body>${withHeader(opts.inner || THREE)}</body>`, {
    url: `https://example.test/board/${opts.search || ""}`,
    runScripts: "outside-only",
  });
  const { window } = dom;
  const p = { window, document: window.document, timers: [], served: opts.served };
  window.setInterval = (fn, ms) => p.timers.push({ fn, ms });
  window.fetch = () => Promise.resolve({ ok: true, text: () => Promise.resolve(p.served) });
  const ready = new Promise((resolve) => window.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  p.tick = (ms) => Promise.all(p.timers.filter((t) => t.ms === ms).map((t) => t.fn()));
  p.dots = () => [...window.document.querySelectorAll("[data-board-dots] span")].map((d) => (d.className === "on" ? "●" : "○")).join("");
  p.count = () => window.document.querySelector("[data-board-count]").textContent;
  return p;
}

test("the dots and count show one per screen, the current one marked, and follow the cycle", async () => {
  const page = await loadWithHeader();
  assert.equal(page.dots(), "●○○");
  assert.equal(page.count(), "1 / 3");
  await page.tick(CYCLE);
  assert.equal(page.dots(), "○●○");
  assert.equal(page.count(), "2 / 3");
  await page.tick(CYCLE);
  await page.tick(CYCLE);
  assert.equal(page.dots(), "●○○");
  assert.equal(page.count(), "1 / 3");
});

test("a pinned board has no dots or count", async () => {
  const page = await loadWithHeader({ search: "?screen=floor" });
  assert.equal(page.dots(), "");
  assert.equal(page.count(), "");
});

test("the dots and count follow a refresh that adds a screen", async () => {
  const page = await loadWithHeader({ served: withHeader(THREE + screen("house")) });
  await page.tick(REFRESH);
  assert.equal(page.dots(), "●○○○");
  assert.equal(page.count(), "1 / 4");
});

test("a refresh that removes the screen showing moves to the first screen, count and dots following", async () => {
  const page = await loadWithHeader({ served: withHeader(screen("votes") + screen("recent")) });
  await page.tick(CYCLE);
  assert.equal(page.count(), "2 / 3"); // floor
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector(".is-current").dataset.screen, "votes");
  assert.equal(page.count(), "1 / 2");
  assert.equal(page.dots(), "●○");
});

test("a pinned screen that a refresh removes unpins the board, which then cycles", async () => {
  const page = await loadWithHeader({ search: "?screen=house-5", inner: THREE + screen("house-5"),
                                      served: withHeader(THREE + screen("house")) });
  assert.equal(page.count(), "");
  assert.equal(page.timers.filter((t) => t.ms === CYCLE).length, 0);
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector(".is-current").dataset.screen, "votes");
  assert.equal(page.count(), "1 / 4");
  assert.equal(page.timers.filter((t) => t.ms === CYCLE).length, 1);
  await page.tick(CYCLE);
  assert.equal(page.count(), "2 / 4");
});

test("past ten screens, only the count shows", async () => {
  const many = (n) => Array.from({ length: n }, (_, i) => screen(`s${i + 1}`)).join("");
  const ten = await loadWithHeader({ inner: many(10) });
  assert.equal(ten.dots().length, 10);
  const page = await loadWithHeader({ inner: many(11) });
  assert.equal(page.dots(), "");
  assert.equal(page.count(), "1 / 11");
  await page.tick(CYCLE);
  assert.equal(page.count(), "2 / 11");
});

test("each refresh takes the Updated time from the page, even with the screens unchanged", async () => {
  const page = await loadWithHeader({ served: withHeader(THREE, "Updated 4:05 p.m. ET, Nov. 30, 2026") });
  const before = page.document.querySelector('[data-screen="votes"]');
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector("[data-board-updated]").textContent, "Updated 4:05 p.m. ET, Nov. 30, 2026");
  assert.equal(page.document.querySelector('[data-screen="votes"]'), before);
});

test("vote maps swapped in by a refresh are drawn; the old page's markup compares as built", async () => {
  const map = (n) => `<div data-vmap data-n="${n}"></div>`;
  const html = screen("votes") + screen("house", map(1));
  const dom = new JSDOM(`<!doctype html><body>${board(html)}</body>`, { url: "https://example.test/board/", runScripts: "outside-only" });
  const { window } = dom;
  const timers = [];
  const drawn = [];
  let served = board(html);
  window.setInterval = (fn, ms) => timers.push({ fn, ms });
  window.fetch = () => Promise.resolve({ ok: true, text: () => Promise.resolve(served) });
  const ready = new Promise((resolve) => window.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  // vote-map.js runs after board.js and draws into the map before DOMContentLoaded.
  window.YanVoteMap = (root) => { drawn.push(root.dataset.n); root.innerHTML = "<svg></svg>"; };
  window.document.querySelectorAll("[data-vmap]").forEach(window.YanVoteMap);
  await ready;
  const refresh = () => Promise.all(timers.filter((t) => t.ms === REFRESH).map((t) => t.fn()));
  await refresh();
  assert.deepEqual(drawn, ["1"], "an unchanged page isn't swapped because its map was drawn");
  served = board(screen("votes") + screen("house", map(2)));
  await refresh();
  assert.deepEqual(drawn, ["1", "2"]);
});

// The New label. A vote as the board shows it: an article (Latest votes, a
// breakdown screen) with a policy area, or a Recent roll calls row.
const voteCard = (url, area = true) =>
  `<article data-board-vote="${url}">${area ? '<span class="kicker board-area">Health</span>' : ""}<div class="kicker">${url}</div><h3>t</h3></article>`;
const voteRow = (url) => `<li data-board-vote="${url}"><a href="${url}"><span class="kicker">${url}</span><span class="t">t</span></a></li>`;
const labeled = (page) => [...page.document.querySelectorAll(".board-new")].map((l) => l.closest("[data-board-vote]").dataset.boardVote);

test("a board just opened labels no vote New", async () => {
  const page = await load(screen("votes", voteCard("/v/1")) + screen("recent", `<ul>${voteRow("/v/1")}</ul>`));
  assert.deepEqual(labeled(page), []);
});

test("a vote a refresh brings in is labeled New wherever it shows, before its first kicker", async () => {
  const page = await load(screen("votes", voteCard("/v/1")) + screen("recent", `<ul>${voteRow("/v/1")}</ul>`), {
    served: board(
      screen("votes", voteCard("/v/2")) + screen("house-2", voteCard("/v/2", false)) + screen("recent", `<ul>${voteRow("/v/2")}${voteRow("/v/1")}</ul>`),
    ),
  });
  await page.tick(REFRESH);
  assert.deepEqual(labeled(page), ["/v/2", "/v/2", "/v/2"]);
  for (const label of page.document.querySelectorAll(".board-new")) {
    assert.equal(label.textContent, "New");
    assert.ok(label.classList.contains("kicker"));
    assert.ok(label.nextElementSibling.classList.contains("kicker"), "sits right before the vote's first kicker");
  }
  const row = page.document.querySelector('li[data-board-vote="/v/2"] .board-new');
  assert.equal(row.parentNode.tagName, "A", "a row's label is inside its link, before its kicker");
});

test("the New label stays through a swap that brings no vote in, and moves to the next vote that arrives", async () => {
  const page = await load(screen("votes", voteCard("/v/1")) + screen("floor"), { served: board(screen("votes", voteCard("/v/2")) + screen("floor")) });
  await page.tick(REFRESH);
  assert.deepEqual(labeled(page), ["/v/2"]);
  page.served = board(screen("votes", voteCard("/v/2")) + screen("floor", "new floor"));
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector('[data-screen="floor"]').textContent, "new floor");
  assert.deepEqual(labeled(page), ["/v/2"]);
  page.served = board(screen("votes", voteCard("/v/3") + voteCard("/v/2")) + screen("floor", "new floor"));
  await page.tick(REFRESH);
  assert.deepEqual(labeled(page), ["/v/3"]);
});

test("a pinned board labels each of several votes a refresh brings in at once", async () => {
  const page = await load(screen("votes", voteCard("/v/1")) + screen("floor"), {
    search: "?screen=votes",
    served: board(screen("votes", voteCard("/v/3") + voteCard("/v/2")) + screen("floor")),
  });
  await page.tick(REFRESH);
  assert.deepEqual(page.current(), ["votes"]);
  assert.deepEqual(labeled(page), ["/v/3", "/v/2"]);
});

test("an unchanged page leaves the New label in place, and a labeled board still compares as built", async () => {
  const served = board(screen("votes", voteCard("/v/2")));
  const page = await load(screen("votes", voteCard("/v/1")), { served });
  await page.tick(REFRESH);
  const before = page.document.querySelector('[data-screen="votes"]');
  await page.tick(REFRESH);
  assert.equal(page.document.querySelector('[data-screen="votes"]'), before);
  assert.deepEqual(labeled(page), ["/v/2"]);
});

// Fit by height. jsdom lays nothing out, so each test gives screens a height:
// `base` px plus `item` px per list item showing, all times the screen's
// --fit. The room is the window's height less the script's 4px slack (the
// screens start at the top, the board has no padding).
function heights({ room = 600, base, item = 0, perScreen = {} }) {
  return (window) => {
    window.innerHeight = room + 4;
    Object.defineProperty(window.HTMLElement.prototype, "offsetHeight", {
      configurable: true,
      get() {
        if (!this.hasAttribute("data-screen")) return 0;
        const fit = parseFloat(this.style.getPropertyValue("--fit")) || 1;
        const b = perScreen[this.dataset.screen] ?? base;
        return fit * (b + item * this.querySelectorAll("li:not([hidden])").length);
      },
    });
  };
}
const fitOf = (page, name) => page.document.querySelector(`[data-screen="${name}"]`).style.getPropertyValue("--fit");
const trimList = (total, shownCount) =>
  `<ul data-trim="${total}">${"<li>x</li>".repeat(shownCount)}</ul>` +
  `<p data-trim-more${total <= shownCount ? " hidden" : ""}>And ${total - shownCount} more.</p>`;

test("a screen that fits is left at full size", async () => {
  const page = await load(THREE, { layout: heights({ base: 500 }) });
  assert.equal(fitOf(page, "votes"), "");
});

test("a screen taller than the room is scaled to the largest size that fits", async () => {
  const page = await load(THREE, { layout: heights({ base: 750 }) });
  const fit = parseFloat(fitOf(page, "votes"));
  assert.ok(fit * 750 <= 600, `${fit} doesn't fit`);
  assert.ok(fit > 0.79, `${fit} is smaller than it needs to be (0.8 fits)`);
});

test("each screen is fit as it's shown, not before", async () => {
  const page = await load(THREE, { layout: heights({ base: 500, perScreen: { floor: 900 } }) });
  assert.equal(fitOf(page, "floor"), "");
  await page.tick(CYCLE);
  assert.ok(parseFloat(fitOf(page, "floor")) < 1);
});

test("a screen is never scaled below 0.7; with no list to trim, it stays cut off", async () => {
  const page = await load(THREE, { layout: heights({ base: 2000 }) });
  assert.equal(fitOf(page, "votes"), "0.7");
});

test("past 0.7, the longest list drops items from the bottom and its 'And N more.' is recounted", async () => {
  // At 0.7 the room is 857px: 300 base + 100 per item fits five of the six items.
  const today = screen("today", trimList(7, 3) + trimList(3, 3));
  const page = await load(today + screen("votes"), { layout: heights({ base: 300, item: 100 }) });
  const [decided, closed] = page.document.querySelectorAll("[data-trim]");
  const more = page.document.querySelectorAll("[data-trim-more]");
  const shownIn = (list) => list.querySelectorAll("li:not([hidden])").length;
  // Ties drop from the later list: closed first, then the two have 3 and 2.
  assert.equal(shownIn(decided), 3);
  assert.equal(shownIn(closed), 2);
  assert.equal(more[0].textContent, "And 4 more.");
  assert.equal(more[1].hidden, false);
  assert.equal(more[1].textContent, "And 1 more.");
  // Then the type grows back as far as five items allow: 800px at 0.75.
  const fit = parseFloat(fitOf(page, "today"));
  assert.ok(fit > 0.74 && fit <= 0.75, String(fit));
});

test("trimming keeps one item in each list, then stops", async () => {
  const today = screen("today", trimList(5, 3) + trimList(2, 2));
  const page = await load(today, { layout: heights({ base: 2000, item: 100 }) });
  const counts = [...page.document.querySelectorAll("[data-trim]")].map((l) => l.querySelectorAll("li:not([hidden])").length);
  assert.deepEqual(counts, [1, 1]);
  assert.deepEqual([...page.document.querySelectorAll("[data-trim-more]")].map((p) => p.textContent), ["And 4 more.", "And 1 more."]);
});

// A hearings column: a day heading and list per day, one hearing each, and
// the week's "And N more this week." line inside the column.
const hearingsColumn = (days, more) =>
  `<div data-trim="${days + more}">` +
  Array.from({ length: days }, (_, i) => `<h4 data-trim-day>Day ${i + 1}</h4><ul><li>Hearing ${i + 1}</li></ul>`).join("") +
  `<p data-trim-more="this week"${more ? `>And ${more} more this week.` : " hidden>"}</p></div>`;

test("a hearings day whose hearings are dropped loses its heading; the week's count is recounted", async () => {
  // At 0.7 the room is 857px: 400 base + 100 per hearing fits four of the six.
  const hearings = screen("hearings", hearingsColumn(3, 1) + hearingsColumn(3, 0));
  const page = await load(hearings, { layout: heights({ base: 400, item: 100 }) });
  const [house, senate] = page.document.querySelectorAll("[data-trim]");
  const days = (col) => [...col.querySelectorAll("[data-trim-day]:not([hidden])")].map((h) => h.textContent);
  assert.deepEqual(days(house), ["Day 1", "Day 2"]);
  assert.deepEqual(days(senate), ["Day 1", "Day 2"]);
  assert.equal(house.querySelectorAll("ul[hidden]").length, 1);
  assert.equal(house.querySelector("[data-trim-more]").textContent, "And 2 more this week.");
  const senateMore = senate.querySelector("[data-trim-more]");
  assert.equal(senateMore.hidden, false);
  assert.equal(senateMore.textContent, "And 1 more this week.");
});

test("a resize with more room restores dropped items and the full size", async () => {
  let room = 400;
  const today = screen("today", trimList(3, 3));
  const page = await load(today, {
    layout: (window) => {
      // 700px at first; at 0.7 it fits in 400 only with one item (350px).
      heights({ room, base: 400, item: 100 })(window);
      Object.defineProperty(window, "innerHeight", { configurable: true, get: () => room + 4 });
    },
  });
  const more = page.document.querySelector("[data-trim-more]");
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 2);
  assert.equal(more.textContent, "And 2 more.");
  room = 800;
  page.window.dispatchEvent(new page.window.Event("resize"));
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 0);
  assert.equal(more.hidden, true);
  assert.equal(fitOf(page, "today"), "");
});

test("below 900px wide the columns stack and the page scrolls: no screen is scaled or trimmed", async () => {
  let wide = false;
  const today = screen("today", trimList(5, 3));
  const page = await load(today, {
    layout: (window) => {
      heights({ base: 2000, item: 100 })(window);
      window.matchMedia = (query) => ({ matches: query === "(min-width: 900px)" && wide });
    },
  });
  assert.equal(fitOf(page, "today"), "");
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 0);
  // Widening past 900px fits it; narrowing again puts it back.
  wide = true;
  page.window.dispatchEvent(new page.window.Event("resize"));
  assert.equal(fitOf(page, "today"), "0.7");
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 2);
  wide = false;
  page.window.dispatchEvent(new page.window.Event("resize"));
  assert.equal(fitOf(page, "today"), "");
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 0);
  assert.equal(page.document.querySelector("[data-trim-more]").textContent, "And 2 more.");
});

test("a pinned screen is fit", async () => {
  const page = await load(THREE, { search: "?screen=floor", layout: heights({ base: 500, perScreen: { floor: 900 } }) });
  assert.deepEqual(page.current(), ["floor"]);
  assert.ok(parseFloat(fitOf(page, "floor")) < 1);
});

test("a refresh while a screen is trimmed swaps in the new items and fits them afresh", async () => {
  const today = (n) => screen("today", trimList(n, Math.min(n, 3))) + screen("votes");
  const page = await load(today(3), { served: board(today(2)), layout: heights({ base: 650, item: 100 }) });
  // 950px at first: at 0.7 only two items fit (595px), so one is dropped.
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 1);
  await page.tick(REFRESH);
  // The new page lists two: none dropped, the line hidden, the screen refit.
  assert.equal(page.document.querySelectorAll("li").length, 2);
  assert.equal(page.document.querySelectorAll("li[hidden]").length, 0);
  assert.equal(page.document.querySelector("[data-trim-more]").hidden, true);
  const fit = parseFloat(fitOf(page, "today"));
  assert.ok(fit * 850 <= 600 && fit > 0.7, String(fit));
});

test("a vote map drawn in the screen showing refits it", async () => {
  let drawn = false;
  const page = await load(screen("house", '<div data-vmap></div>'), {
    layout: (window) => {
      heights({ base: 500 })(window);
      const plain = Object.getOwnPropertyDescriptor(window.HTMLElement.prototype, "offsetHeight").get;
      Object.defineProperty(window.HTMLElement.prototype, "offsetHeight", {
        configurable: true,
        get() { return plain.call(this) + (drawn && this.hasAttribute("data-screen") ? 400 : 0); },
      });
    },
  });
  assert.equal(fitOf(page, "house"), "");
  drawn = true;
  page.document.querySelector("[data-vmap]").classList.add("ready");
  await new Promise((resolve) => setTimeout(resolve, 0)); // the MutationObserver's callback
  assert.ok(parseFloat(fitOf(page, "house")) < 1);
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
