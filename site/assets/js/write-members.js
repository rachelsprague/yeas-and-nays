// "Write to your members about this vote" on vote pages (_includes/write_members.html).
// A ZIP code finds the reader's members in office now (the ZIP code lookup /find/
// uses, and /assets/data/contacts.json); each gets a letter holding only facts from
// the record, with the reader's own message left to write, a Copy button, and the
// member's official contact page and phone. Everything runs here: nothing typed is
// sent or stored. Text is set with text nodes only; names never become markup.
(function () {
  "use strict";

  var root = document.querySelector("[data-write]");
  if (!root) return;
  var form = root.querySelector("[data-write-form]");
  var input = form.querySelector("input");
  var note = root.querySelector("[data-write-note]");
  var letters = root.querySelector("[data-write-letters]");
  var facts = JSON.parse(root.querySelector("[data-letter]").textContent);
  var senate = facts.chamber === "senate";

  // Each member's recorded position on this vote, from the roll call table's rows.
  var positions = {};
  document.querySelectorAll("tr[data-id]").forEach(function (tr) {
    positions[tr.dataset.id] = tr.dataset.position;
  });

  var data = null;
  form.addEventListener("submit", function (e) {
    e.preventDefault();
    var zip = input.value.trim();
    letters.textContent = "";
    if (!/^\d{5}$/.test(zip)) { say(["Enter a five-digit ZIP code."]); return; }
    if (!data) {
      data = Promise.all([getJSON(root.dataset.zip), getJSON(root.dataset.contacts)]).then(function (docs) {
        return { zips: zipIndex(docs[0]), contacts: docs[1] };
      });
      // A failed load can be tried again.
      data.catch(function () { data = null; });
    }
    var failed = function () { say(["The ZIP code lookup didn't load. Try again."]); };
    data.then(function (d) {
      // A file not in the shape expected (an old cached copy) counts as not loaded, and is fetched again next time.
      try { found(zip, d); } catch (err) { data = null; letters.textContent = ""; failed(); }
    }, failed);
  });

  function getJSON(url) {
    return fetch(url).then(function (r) {
      if (!r.ok) throw new Error(r.status);
      return r.json();
    });
  }

  // {zip: [seat, ...]} from the lookup's {seat: "zip zip ..."}; [] where no member votes.
  function zipIndex(doc) {
    var zips = {};
    Object.keys(doc.districts).forEach(function (seat) {
      doc.districts[seat].split(" ").forEach(function (z) { (zips[z] = zips[z] || []).push(seat); });
    });
    doc.no_voting_member.split(" ").forEach(function (z) { if (z && !zips[z]) zips[z] = []; });
    return zips;
  }

  function found(zip, d) {
    var seats = d.zips[zip];
    if (!seats) {
      say(["No ZIP Code Tabulation Area matches " + zip + ". Some ZIP codes, such as those for PO boxes, have none."]);
      return;
    }
    if (!seats.length) {
      say(["ZIP code " + zip + " is in the District of Columbia or a U.S. territory, which " +
        (senate ? "has no senators." : "elects a member of the House who can't vote on the floor.")]);
      return;
    }
    // The Senate needs only the state: a ZIP code split between districts of one state has one pair of senators.
    var choices = [];
    seats.forEach(function (seat) {
      var key = senate ? seat.split("-")[0] : seat;
      if (choices.indexOf(key) < 0) choices.push(key);
    });
    if (choices.length === 1) {
      say(["ZIP code " + zip + " is in " + placeName(d, choices[0]) + "."]);
      show(d, choices[0]);
      return;
    }
    say(["ZIP code " + zip + " is split between " + choices.length + (senate ? " states" : " districts") + ". Choose yours."]);
    var row = el("div", "zipseats");
    choices.forEach(function (key) {
      var b = el("button", "button", placeName(d, key));
      b.type = "button";
      b.addEventListener("click", function () {
        row.querySelectorAll("button").forEach(function (x) { x.setAttribute("aria-pressed", x === b ? "true" : "false"); });
        show(d, key);
      });
      row.appendChild(b);
    });
    note.appendChild(row);
  }

  function placeName(d, key) {
    return (d.contacts.places[facts.chamber] || {})[key] || key;
  }

  function show(d, key) {
    letters.textContent = "";
    var people = senate ? (d.contacts.senate[key] || []) : [d.contacts.house[key]].filter(Boolean);
    if (!people.length) {
      letters.appendChild(el("p", "small soft", senate ? "No senators from " + placeName(d, key) + " are in office now." :
        "The seat for " + placeName(d, key) + " is vacant now."));
      return;
    }
    letters.appendChild(el("p", "small soft",
      "This site filled in only facts from the public record. Replace the bracketed lines with your own words."));
    people.forEach(function (m) { letters.appendChild(letter(m)); });
  }

  function letter(m) {
    var position = positions[m.id];
    var box = el("div", "letter");
    var head = el("h3", "letter-h");
    var link = el("a", "link", m.name);
    link.href = m.url;
    head.appendChild(link);
    head.appendChild(document.createTextNode(" (" + m.code + ")"));
    box.appendChild(head);
    box.appendChild(el("p", "small soft", position ? "Recorded vote: " + position :
      "Not a member of the " + facts.chamber_word + " at the time of this vote."));

    var lines = ["Dear " + m.salutation + ",", "",
      "I am a constituent in " + m.constituent + ". I am writing about " + sentence(facts.about), ""];
    var record = [];
    if (position) record.push("Your recorded vote: " + recorded(position));
    if (facts.result) record.push("Result: " + sentence(facts.result));
    if (facts.source) record.push("Official record: " + facts.source);
    if (record.length) lines.push(record.join(" "), "");
    lines.push("[Write your message here, in your own words.]", "", "Sincerely,", "[Your name]",
      "[Your street address, city, ZIP]");

    var text = el("textarea", "field letter-text");
    text.value = lines.join("\n");
    text.rows = 14;
    text.setAttribute("aria-label", "Letter to " + m.name);
    box.appendChild(text);

    var actions = el("div", "letter-actions");
    var copy = el("button", "button", "Copy message");
    copy.type = "button";
    var status = el("span", "visually-hidden");
    status.setAttribute("role", "status");
    copy.addEventListener("click", function () { copyText(text, copy, status); });
    actions.appendChild(copy);
    actions.appendChild(status);
    if (m.contact_url) {
      var open = el("a", "button", "Open " + m.name + "'s official " + (m.contact_kind === "form" ? "contact page" : "website"));
      open.href = m.contact_url;
      open.target = "_blank";
      open.rel = "noopener";
      actions.appendChild(open);
    }
    box.appendChild(actions);
    if (m.phone) {
      var call = el("p", "small soft", "Or call the office: ");
      var tel = m.phone_tel ? el("a", "link nums", m.phone) : el("span", "nums", m.phone);
      if (m.phone_tel) tel.href = "tel:" + m.phone_tel;
      call.appendChild(tel);
      box.appendChild(call);
    }
    return box;
  }

  // The clipboard where there is one; otherwise the text is selected, for the
  // reader to copy themselves.
  function copyText(text, button, status) {
    var done = function (msg) {
      button.textContent = msg;
      status.textContent = msg;
      setTimeout(function () { button.textContent = "Copy message"; status.textContent = ""; }, 2000);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text.value).then(function () { done("Copied"); }, function () {
        text.select();
        done("Selected: copy it now");
      });
    } else {
      text.select();
      done("Selected: copy it now");
    }
  }

  // The chamber's own words for a position as recorded; anything else is a
  // candidate's name (a Speaker election): "for Johnson."
  var POSITIONS = ["Yea", "Nay", "Aye", "No", "Present", "Not Voting", "Guilty", "Not Guilty"];
  function recorded(position) {
    return sentence(POSITIONS.indexOf(position) >= 0 ? position : "for " + position);
  }

  // A period at the end, unless the official text already ends a sentence ("…, and for other purposes.").
  function sentence(s) {
    return /[.?!]$/.test(s) ? s : s + ".";
  }

  function say(parts) {
    note.textContent = "";
    parts.forEach(function (p) { note.appendChild(document.createTextNode(p)); });
    note.hidden = false;
  }

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }
})();
