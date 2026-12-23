// Show/hide rows that are already in the page. Without JS every row stays
// visible; this only narrows them.
//
// Inside a [data-filter-scope]:
//   [data-filter=key]          <input> (substring of data-key, case-insensitive)
//                              or <select> (exact match; "" means all)
//   button[data-tab=key][data-value=v]   tab group; "all" matches every row.
//                              A row matches if any of its space-separated
//                              data-{key} values equals v.
//   span[data-button]          becomes a button (not pressed) with the same
//                              attributes and content, so a tab that only
//                              works with JS is plain text without it.
//   [data-row]                 a filterable row, carrying data-{key} attributes.
//                              Without a tab's data-{key}, a row ignores that
//                              tab; without a select's or search box's, it
//                              counts as "" and hides once that one is set.
//   [data-limit=n]             on a list: show at most n matching rows
//   button[data-more=id]       "Show n more" for the list with that id: each
//                              click shows another n rows; a filter change
//                              starts over; hidden when none are left. Needs
//                              JS to appear (markup carries it hidden). Focus
//                              moves to the first row a click reveals.
//                              With data-more-all, one click shows every
//                              matching row; it reads "Show all n {data-noun}".
//   [data-skip-when=key:v ...] on a row: hide while that tab is selected
//   [data-show-when=key:v]     shown only while that tab is selected
//   [data-count]               "Showing x of n {noun}" (data-noun); with
//                              data-count-of=key, n counts only rows whose
//                              data-{key} matches that select (current or
//                              former members), so it's not "x of all".
//                              With data-count-matching, n is the rows
//                              matching the filters, before any data-limit.
//   [data-empty]               shown when nothing matches
//   details[data-open-on-filter]  opened when a tab other than "all" is
//                              selected, so matching rows inside it show
(function () {
  "use strict";

  function upgrade(span) {
    var b = document.createElement("button");
    b.type = "button";
    Array.prototype.forEach.call(span.attributes, function (a) {
      if (a.name !== "data-button") b.setAttribute(a.name, a.value);
    });
    b.setAttribute("aria-pressed", "false");
    while (span.firstChild) b.appendChild(span.firstChild);
    span.replaceWith(b);
  }

  function setUp(scope) {
    scope.querySelectorAll("span[data-button]").forEach(upgrade);
    var controls = scope.querySelectorAll("[data-filter]");
    var tabs = scope.querySelectorAll("button[data-tab]");
    var rows = scope.querySelectorAll("[data-row]");
    var count = scope.querySelector("[data-count]");
    var empty = scope.querySelector("[data-empty]");
    var noun = count ? count.getAttribute("data-noun") || "" : "";
    var countOf = count && scope.querySelector('[data-filter="' + count.getAttribute("data-count-of") + '"]');
    var tabState = {};

    tabs.forEach(function (b) {
      if (b.getAttribute("aria-pressed") === "true") tabState[b.dataset.tab] = b.dataset.value;
    });

    function matches(row) {
      for (var i = 0; i < controls.length; i++) {
        var c = controls[i];
        var key = c.dataset.filter;
        var want = c.value.trim().toLowerCase();
        if (!want) continue;
        var have = (row.getAttribute("data-" + key) || "").toLowerCase();
        // Search boxes match a substring; selects match the whole value
        // ("Not Voting", "Johnson (LA)" contain spaces).
        if (c.tagName === "INPUT" ? have.indexOf(want) === -1 : have !== want) return false;
      }
      for (var tab in tabState) {
        var value = tabState[tab];
        if (value === "all") continue;
        var attr = row.getAttribute("data-" + tab);
        if (attr !== null && attr.split(" ").indexOf(value) === -1) return false;
      }
      var skip = row.getAttribute("data-skip-when");
      if (skip) {
        var pairs = skip.split(" ");
        for (var j = 0; j < pairs.length; j++) {
          var kv = pairs[j].split(":");
          if (tabState[kv[0]] === kv[1]) return false;
        }
      }
      return true;
    }

    // Rows a list has been asked to show beyond its data-limit (button[data-more]).
    var extra = new Map();
    var moreButtons = scope.querySelectorAll("button[data-more]");

    function limitOf(list) {
      return Number(list.dataset.limit) + (extra.get(list) || 0);
    }

    function apply() {
      var shown = 0;
      var matched = 0;
      var perList = new Map();
      rows.forEach(function (row) {
        var ok = matches(row);
        if (ok) matched++;
        var list = row.closest("[data-limit]");
        if (ok && list) {
          var n = (perList.get(list) || 0) + 1;
          perList.set(list, n);
          if (n > limitOf(list)) ok = false;
        }
        row.hidden = !ok;
        if (ok) shown++;
      });
      moreButtons.forEach(function (b) {
        var list = document.getElementById(b.dataset.more);
        var left = list ? (perList.get(list) || 0) - limitOf(list) : 0;
        b.hidden = left <= 0;
        if (left > 0 && b.hasAttribute("data-more-all")) {
          var noun = b.getAttribute("data-noun");
          b.textContent = "Show all " + (perList.get(list) || 0) + (noun ? " " + noun : "");
        } else if (left > 0) {
          b.textContent = "Show " + Math.min(left, Number(list.dataset.limit)) + " more";
        }
      });
      scope.querySelectorAll("[data-show-when]").forEach(function (el) {
        var kv = el.dataset.showWhen.split(":");
        el.hidden = tabState[kv[0]] !== kv[1];
      });
      if (count) {
        var total = rows.length;
        if (countOf) {
          total = 0;
          rows.forEach(function (row) {
            if (row.getAttribute("data-" + countOf.dataset.filter) === countOf.value) total++;
          });
        } else if (count.hasAttribute("data-count-matching")) {
          total = matched;
        }
        count.textContent = shown === total
          ? total + " " + noun
          : "Showing " + shown + " of " + total + " " + noun;
      }
      if (empty) empty.hidden = shown !== 0;
    }

    // A new filter starts the lists over at their first page of rows.
    controls.forEach(function (c) {
      c.addEventListener(c.tagName === "INPUT" ? "input" : "change", function () {
        extra.clear();
        apply();
      });
    });
    moreButtons.forEach(function (b) {
      b.addEventListener("click", function () {
        var list = document.getElementById(b.dataset.more);
        var before = list ? list.querySelectorAll("[data-row]:not([hidden])").length : 0;
        if (list) extra.set(list, b.hasAttribute("data-more-all") ? Infinity : (extra.get(list) || 0) + Number(list.dataset.limit));
        apply();
        // Focus the first row this click revealed, so a keyboard reader carries on
        // from there even when the button hides itself (nothing left to show).
        var added = list && list.querySelectorAll("[data-row]:not([hidden])")[before];
        var target = added && (added.querySelector("a") || added);
        if (target) target.focus();
      });
    });
    tabs.forEach(function (b) {
      b.addEventListener("click", function () {
        extra.clear();
        tabs.forEach(function (o) {
          if (o.dataset.tab === b.dataset.tab) o.setAttribute("aria-pressed", String(o === b));
        });
        tabState[b.dataset.tab] = b.dataset.value;
        if (b.dataset.value !== "all") {
          scope.querySelectorAll("details[data-open-on-filter]").forEach(function (d) { d.open = true; });
        }
        apply();
      });
    });

    // Prefill from the query string, e.g. /members/?q=kentucky from the home page search.
    var params = new URLSearchParams(location.search);
    controls.forEach(function (c) {
      if (c.name && params.get(c.name)) c.value = params.get(c.name);
    });
    apply();
  }

  document.addEventListener("DOMContentLoaded", function () {
    document.querySelectorAll("[data-filter-scope]").forEach(setUp);
  });
})();
