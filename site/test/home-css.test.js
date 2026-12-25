// Tests for the home page's CSS in assets/css/site.css: run with `make jstest`.
// jsdom resolves selectors (:has, :not) but not media queries, so these cover
// the rules that apply at every width: the floor band and the module rows.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const CSS = fs.readFileSync(path.join(__dirname, "..", "assets", "css", "site.css"), "utf8");
const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "filters.js"), "utf8");

// jsdom 30 ignores @media blocks in computed styles; 31 applies them as if the
// window were 1024px wide. Tests of the base (narrow) rules drop the blocks so
// both versions give the same answer.
function withoutMedia(css) {
  let out = "";
  for (let i = 0; i < css.length; ) {
    if (css.startsWith("@media", i)) {
      let depth = 0;
      i = css.indexOf("{", i);
      do {
        if (css[i] === "{") depth++;
        else if (css[i] === "}") depth--;
        i++;
      } while (depth > 0);
    } else {
      out += css[i++];
    }
  }
  return out;
}

function page(body, { media = true } = {}) {
  const css = media ? CSS : withoutMedia(CSS);
  const { window } = new JSDOM(`<!doctype html><style>${css}</style><body>${body}</body>`, { runScripts: "outside-only" });
  return {
    window,
    show: (selector) => window.getComputedStyle(window.document.querySelector(selector)).display,
  };
}

const live = (id, attrs = "") => `<p class="live-line is-live" id="${id}" ${attrs}>In session</p>`;
const idle = (id, attrs = "") => `<p class="live-line" id="${id}" ${attrs}>Scheduled</p>`;

test("a live line shows, and so does the band holding it", () => {
  const { show } = page(`<div class="live-band" id="band">${live("line")}</div>`);
  assert.equal(show("#line"), "flex");
  assert.equal(show("#band"), "flex");
});

test("a line that isn't live stays hidden, and the band with it", () => {
  const { show } = page(`<div class="live-band" id="band">${idle("line")}</div>`);
  assert.equal(show("#line"), "none");
  assert.equal(show("#band"), "none");
});

test("a live line a chamber tab hides leaves the band hidden", () => {
  const { show } = page(`<div class="live-band" id="band">${live("line", "hidden")}</div>`);
  assert.equal(show("#line"), "none");
  assert.equal(show("#band"), "none");
});

test("the band shows while any one of its lines is live and not hidden", () => {
  const { show } = page(`<div class="live-band" id="band">${live("senate", "hidden")}${live("house")}</div>`);
  assert.equal(show("#senate"), "none");
  assert.equal(show("#house"), "flex");
  assert.equal(show("#band"), "flex");
});

const row = (inner) => `<div class="modules three" id="row">${inner}</div>`;
const mod = (id, attrs = "") => `<section id="${id}" ${attrs}>${id}</section>`;

test("a row whose modules are all hidden is hidden, rule and all", () => {
  const { show } = page(row(mod("a", "hidden") + mod("b", "hidden")));
  assert.equal(show("#row"), "none");
  assert.equal(show("#a"), "none");
});

test("a row with a module shown stays in the page", () => {
  const { show } = page(row(mod("a", "hidden") + mod("b")));
  assert.equal(show("#row"), "grid");
  assert.equal(show("#b"), "flex");
});

test("the gap above a module (under its rule) appears only once a module is shown before it", () => {
  const { window } = page(row(mod("a", "hidden") + mod("b") + mod("c")), { media: false });
  const top = (id) => window.getComputedStyle(window.document.getElementById(id)).paddingTop;
  assert.equal(parseFloat(top("b")), 0); // jsdom 30 returns "0", 31 returns "0px"
  assert.equal(top("c"), "12px");
});

test("each chamber tab hides the modules with no rows for it, and the row follows", async () => {
  const body = `
    <div data-filter-scope>
      <button type="button" data-tab="chamber" data-value="all" aria-pressed="true">All</button>
      <button type="button" data-tab="chamber" data-value="house" aria-pressed="false">House</button>
      <button type="button" data-tab="chamber" data-value="senate" aria-pressed="false">Senate</button>
      ${row(
        mod("both", `data-row data-chamber="senate house"`) +
          mod("senate-only", `data-row data-chamber="senate"`) +
          mod("house-only", `data-row data-chamber="house"`)
      )}
      <div class="modules two" id="solo">${mod("solo-senate", `data-row data-chamber="senate"`)}</div>
    </div>`;
  const { window, show } = page(body);
  const ready = new Promise((resolve) => window.document.addEventListener("DOMContentLoaded", resolve));
  window.eval(SCRIPT);
  await ready;
  const click = (value) => window.document.querySelector(`[data-value="${value}"]`).click();
  const shown = () => ["both", "senate-only", "house-only"].filter((id) => show("#" + id) !== "none");

  assert.deepEqual(shown(), ["both", "senate-only", "house-only"]);
  click("house");
  assert.deepEqual(shown(), ["both", "house-only"]);
  assert.equal(show("#solo"), "none");
  click("senate");
  assert.deepEqual(shown(), ["both", "senate-only"]);
  assert.equal(show("#solo"), "grid");
  click("all");
  assert.deepEqual(shown(), ["both", "senate-only", "house-only"]);
});

// Home groups (.group): a frame around modules, named in its top rule.
const group = (inner, cls = "group only-modules") =>
  `<section class="${cls}" id="grp"><h2 class="group-h">A closer look</h2>${inner}</section>`;

test("a group of filtered modules is hidden, frame and all, when every module is", () => {
  const { show } = page(group(row(mod("a", "hidden") + mod("b", "hidden"))));
  assert.equal(show("#grp"), "none");
});

test("a group of filtered modules stays while any module shows", () => {
  assert.equal(page(group(row(mod("a", "hidden") + mod("b")))).show("#grp"), "flex");
  // With no modules at all (no data for any), the group goes too.
  assert.equal(page(group(row(""))).show("#grp"), "none");
});

test("a group that isn't only modules always shows", () => {
  const { show } = page(group(row(mod("a", "hidden")), "group"));
  assert.equal(show("#grp"), "flex");
});

test("the first block under a group's name has no rule of its own; a later one keeps its rule", () => {
  // The rules' colors come from tokens.css; jsdom drops a border whose var() is undefined.
  const tokens = "<style>:root { --ink: #1c1c1c; --line: #cfcabd; }</style>";
  const body = tokens + group(row(mod("a")) + `<div class="modules two" id="second">${mod("c")}</div>`);
  const { window } = page(body, { media: false });
  const style = (id) => window.getComputedStyle(window.document.getElementById(id));
  assert.equal(style("row").borderTopStyle, "none");
  assert.equal(parseFloat(style("row").paddingTop), 0);
  assert.equal(style("second").borderTopStyle, "solid");
});

test("in a stacked group, sections after the first get a thin rule; without JS a hidden first one doesn't count", () => {
  const tokens = "<style>:root { --ink: #1c1c1c; --line: #cfcabd; }</style>";
  const body = tokens + group(`<section class="section js-only" id="w">w</section><section class="section" id="s">s</section>`, "group stack");
  const { window } = page(body, { media: false });
  const style = (id) => window.getComputedStyle(window.document.getElementById(id));
  // Without JS (no has-js on the root), the JS-only section is hidden and the next one starts the group.
  assert.equal(style("w").display, "none");
  assert.equal(style("s").borderTopStyle, "none");
  assert.equal(parseFloat(style("s").paddingTop), 0);
  // With JS, both show, and the second gets the thin line.
  window.document.documentElement.classList.add("has-js");
  assert.equal(style("w").display, "flex");
  assert.equal(style("s").borderTopStyle, "solid");
  assert.equal(style("s").borderTopColor, "rgb(207, 202, 189)");
});

test("inside a group, the rule between stacked modules is the thin line color, not ink", () => {
  const tokens = "<style>:root { --ink: #1c1c1c; --line: #cfcabd; }</style>";
  const { window } = page(tokens + group(row(mod("a") + mod("b"))), { media: false });
  const color = (id) => window.getComputedStyle(window.document.getElementById(id)).borderTopColor;
  assert.equal(color("b"), "rgb(207, 202, 189)");
  // Outside a group, the same rule stays ink.
  const { window: plain } = page(tokens + row(mod("x") + mod("y")), { media: false });
  assert.equal(plain.getComputedStyle(plain.document.getElementById("y")).borderTopColor, "rgb(28, 28, 28)");
});
