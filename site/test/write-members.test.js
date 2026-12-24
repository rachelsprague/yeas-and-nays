// Tests for assets/js/write-members.js: run with `make jstest` (node --test).
// fetch is stubbed with the ZIP code lookup and contacts files.
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const SCRIPT = fs.readFileSync(path.join(__dirname, "..", "assets", "js", "write-members.js"), "utf8");

const ZIPS = { congress: 119, districts: { "KY-4": "40601 41001", "KY-6": "40601", WY: "82001" }, no_voting_member: "20001" };
const CONTACTS = {
  places: {
    house: { "KY-4": "Kentucky's 4th District", "KY-6": "Kentucky's 6th District", WY: "Wyoming's at-large district" },
    senate: { KY: "Kentucky", WY: "Wyoming" },
  },
  house: {
    "KY-4": { id: "H1", name: "Ann <b>One</b>", code: "R-KY-4", salutation: "Representative One",
      constituent: "Kentucky's 4th District", url: "/members/H1/", contact_url: "https://one.house.gov",
      contact_kind: "website", phone: "202-225-0001", phone_tel: "+12022250001" },
    "KY-6": { id: "H6", name: "Bo Six", code: "D-KY-6", salutation: "Representative Six",
      constituent: "Kentucky's 6th District", url: "/members/H6/" },
  },
  senate: {
    KY: [{ id: "S1", name: "Sen One", code: "R-KY", salutation: "Senator One", constituent: "Kentucky",
      url: "/members/S1/", contact_url: "https://one.senate.gov/contact", contact_kind: "form", phone: "202-224-0001" },
    { id: "S2", name: "Sen Two", code: "R-KY", salutation: "Senator Two", constituent: "Kentucky", url: "/members/S2/" }],
  },
};

function load(chamber, rows, { clipboard, fail, about, contacts = CONTACTS } = {}) {
  const facts = { chamber, chamber_word: chamber === "senate" ? "Senate" : "House",
    about: about || "House roll call 1 (119th Congress, session 1), held Jan. 3, 2025: On Passage", result: "Passed",
    source: "https://clerk.house.gov/Votes/20251" };
  const trs = rows.map(([id, pos]) => `<tr data-row data-id="${id}" data-position="${pos}"></tr>`).join("");
  const dom = new JSDOM(`<!doctype html><body><table><tbody>${trs}</tbody></table>
    <section data-write data-zip="/zip.json" data-contacts="/contacts.json">
      <form data-write-form><input><button type="submit">Fill in</button></form>
      <div data-write-note hidden></div><div data-write-letters></div>
      <script type="application/json" data-letter>${JSON.stringify(facts)}</script>
    </section></body>`, { url: "https://example.test/votes/119/house/1/1/", runScripts: "outside-only" });
  const { window } = dom;
  const fetched = [];
  window.fetch = (url) => {
    fetched.push(url);
    if (fail) return Promise.reject(new Error("offline"));
    const body = url === "/zip.json" ? ZIPS : contacts;
    return Promise.resolve({ ok: true, json: () => Promise.resolve(body) });
  };
  if (clipboard) Object.defineProperty(window.navigator, "clipboard", { value: clipboard, configurable: true });
  window.eval(SCRIPT);
  return { window, fetched };
}

const tick = () => new Promise((resolve) => setImmediate(resolve));

async function search(window, zip) {
  const doc = window.document;
  doc.querySelector("[data-write-form] input").value = zip;
  doc.querySelector("[data-write-form]").dispatchEvent(new window.Event("submit", { cancelable: true }));
  await tick();
  await tick();
}

const note = (window) => window.document.querySelector("[data-write-note]").textContent;
const letters = (window) => [...window.document.querySelectorAll(".letter-text")].map((t) => t.value);

test("fills a letter to the district's representative with only the record's facts", async () => {
  const { window } = load("house", [["H1", "Nay"]]);
  await search(window, "41001");
  assert.equal(note(window), "ZIP code 41001 is in Kentucky's 4th District.");
  assert.deepEqual(letters(window), [[
    "Dear Representative One,", "",
    "I am a constituent in Kentucky's 4th District. I am writing about House roll call 1 (119th Congress, session 1), held Jan. 3, 2025: On Passage.",
    "",
    "Your recorded vote: Nay. Result: Passed. Official record: https://clerk.house.gov/Votes/20251", "",
    "[Write your message here, in your own words.]", "", "Sincerely,", "[Your name]", "[Your street address, city, ZIP]",
  ].join("\n")]);
  const doc = window.document;
  // Names are text, never markup.
  assert.equal(doc.querySelector(".letter-h a").textContent, "Ann <b>One</b>");
  assert.equal(doc.querySelector(".letter-h b"), null);
  const open = doc.querySelector(".letter-actions a");
  assert.equal(open.textContent, "Open Ann <b>One</b>'s official website");
  assert.equal(open.href, "https://one.house.gov/");
  assert.equal(doc.querySelector(".letter a[href^='tel:']").getAttribute("href"), "tel:+12022250001");
});

test("a ZIP code split between districts lets the reader choose", async () => {
  const { window } = load("house", [["H1", "Yea"], ["H6", "Nay"]]);
  await search(window, "40601");
  assert.match(note(window), /split between 2 districts/);
  assert.deepEqual(letters(window), []);
  const buttons = [...window.document.querySelectorAll(".zipseats button")];
  assert.deepEqual(buttons.map((b) => b.textContent), ["Kentucky's 4th District", "Kentucky's 6th District"]);
  buttons[1].click();
  assert.equal(letters(window).length, 1);
  assert.match(letters(window)[0], /^Dear Representative Six,/);
  assert.match(letters(window)[0], /Your recorded vote: Nay\./);
  assert.equal(buttons[1].getAttribute("aria-pressed"), "true");
});

test("a Senate vote writes to both of the state's senators, once for a split ZIP code", async () => {
  const { window } = load("senate", [["S1", "Yea"], ["S2", "Not Voting"]]);
  await search(window, "40601");
  assert.equal(note(window), "ZIP code 40601 is in Kentucky.");
  const ls = letters(window);
  assert.equal(ls.length, 2);
  assert.match(ls[0], /^Dear Senator One,/);
  assert.match(ls[1], /Your recorded vote: Not Voting\./);
  assert.equal(window.document.querySelector(".letter-actions a").textContent, "Open Sen One's official contact page");
});

test("a member who wasn't serving at the time gets a letter without a recorded vote", async () => {
  const { window } = load("house", [["H9", "Yea"]]);
  await search(window, "41001");
  assert.doesNotMatch(letters(window)[0], /Your recorded vote/);
  assert.match(letters(window)[0], /Result: Passed\./);
  assert.equal(window.document.querySelector(".letter .small").textContent, "Not a member of the House at the time of this vote.");
});

test("a title that ends a sentence gets no second period", async () => {
  const { window } = load("house", [["H1", "Yea"]], { about: "House roll call 1: On Passage: A bill, and for other purposes." });
  await search(window, "41001");
  assert.match(letters(window)[0], /for other purposes\.\n/);
  assert.doesNotMatch(letters(window)[0], /\.\./);
});

test("a senator absent from the Senate vote's roll call gets a letter without a recorded vote", async () => {
  const { window } = load("senate", [["S1", "Nay"]]);
  await search(window, "41001");
  const ls = letters(window);
  assert.match(ls[0], /Your recorded vote: Nay\./);
  assert.doesNotMatch(ls[1], /Your recorded vote/);
  assert.equal(window.document.querySelectorAll(".letter")[1].querySelector(".small").textContent,
    "Not a member of the Senate at the time of this vote.");
});

test("a Speaker election's recorded vote names the candidate voted for", async () => {
  const { window } = load("house", [["H1", "Jeffries"]]);
  await search(window, "41001");
  assert.match(letters(window)[0], /Your recorded vote: for Jeffries\. Result:/);
  const other = load("house", [["H1", "Not Voting"]]).window;
  await search(other, "41001");
  assert.match(letters(other)[0], /Your recorded vote: Not Voting\. Result:/);
});

test("a contacts file not in the expected shape reads as not loaded, and is fetched again", async () => {
  const { window, fetched } = load("house", [["H1", "Yea"]], { contacts: { house: {} } });
  await search(window, "41001");
  assert.match(note(window), /didn't load/);
  assert.deepEqual(letters(window), []);
  await search(window, "41001");
  assert.equal(fetched.length, 4);
});

test("a vacant seat says so, by its name", async () => {
  const { window } = load("house", []);
  await search(window, "82001");
  assert.equal(note(window), "ZIP code 82001 is in Wyoming's at-large district.");
  assert.match(window.document.querySelector("[data-write-letters]").textContent,
    /The seat for Wyoming's at-large district is vacant now\./);
  assert.deepEqual(letters(window), []);
});

test("ZIP codes with no member, no match or a typo say so", async () => {
  const { window } = load("senate", []);
  await search(window, "20001");
  assert.match(note(window), /District of Columbia or a U\.S\. territory, which has no senators/);
  await search(window, "99999");
  assert.match(note(window), /No ZIP Code Tabulation Area matches 99999/);
  await search(window, "123");
  assert.equal(note(window), "Enter a five-digit ZIP code.");
});

test("loads the files once, and again after a failure", async () => {
  const ok = load("house", [["H1", "Yea"]]);
  await search(ok.window, "41001");
  await search(ok.window, "40601");
  assert.deepEqual(ok.fetched, ["/zip.json", "/contacts.json"]);
  const bad = load("house", [], { fail: true });
  await search(bad.window, "41001");
  assert.match(note(bad.window), /didn't load/);
  await search(bad.window, "41001");
  assert.equal(bad.fetched.length, 4);
});

test("Copy message copies the letter as edited", async () => {
  const copied = [];
  const { window } = load("house", [["H1", "Yea"]], {
    clipboard: { writeText: (t) => { copied.push(t); return Promise.resolve(); } },
  });
  await search(window, "41001");
  const text = window.document.querySelector(".letter-text");
  text.value = text.value.replace("[Write your message here, in your own words.]", "My words.");
  const button = window.document.querySelector(".letter-actions button");
  button.click();
  await tick();
  assert.equal(copied.length, 1);
  assert.match(copied[0], /My words\./);
  assert.equal(button.textContent, "Copied");
});
