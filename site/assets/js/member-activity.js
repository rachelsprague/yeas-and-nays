// A member page's Activity feed (_includes/member_activity.html). Without JS
// every week shows. With it:
//   button[data-kind=v]   filter: "all", "vote", "introduced", "cosponsored" or
//                         "against". A row matches if its space-separated
//                         data-kind holds v.
//   [data-week]           a week; data-recent="false" weeks (before the latest
//                         few, holding only votes against majority) show only
//                         under "against". A week with no matching row hides.
//   [data-week-counts]    the week's counts line, rewritten for the rows shown
//                         ("12 votes · 1 introduced", or "2 votes against
//                         majority"), as Yan.activity_counts writes it.
//   data-shown=n          on the section: weeks shown at first; each click of
//   button[data-more-weeks]  shows n more, and a filter change starts over.
//                         Focus moves to the first week a click reveals.
//   [data-empty]          shown when no week matches; data-against-text is its
//                         text under "against".
(function () {
  "use strict";

  function plural(n, one, many) {
    return n + " " + (n === 1 ? one : many);
  }

  function countsLine(rows, kind) {
    var n = { vote: 0, introduced: 0, cosponsored: 0 };
    rows.forEach(function (r) {
      var type = r.dataset.kind.split(" ")[0];
      if (type in n) n[type]++;
    });
    if (kind === "against") return plural(n.vote, "vote", "votes") + " against majority";
    var parts = [];
    if (n.vote) parts.push(plural(n.vote, "vote", "votes"));
    if (n.introduced) parts.push(n.introduced + " introduced");
    if (n.cosponsored) parts.push(n.cosponsored + " cosponsored");
    return parts.join(" · ");
  }

  function setUp(scope) {
    var tabs = scope.querySelectorAll("button[data-kind]");
    var weeks = Array.prototype.slice.call(scope.querySelectorAll("[data-week]"));
    var more = scope.querySelector("button[data-more-weeks]");
    var empty = scope.querySelector("[data-empty]");
    var emptyText = empty ? empty.textContent : "";
    var step = Number(scope.dataset.shown) || 4;
    var kind = "all";
    var limit = step;

    function apply() {
      var shown = 0;
      var matching = 0;
      weeks.forEach(function (w) {
        var rows = Array.prototype.slice.call(w.querySelectorAll("[data-act]"));
        var ok = [];
        rows.forEach(function (r) {
          var match = kind === "all" || r.dataset.kind.split(" ").indexOf(kind) !== -1;
          r.hidden = !match;
          if (match) ok.push(r);
        });
        var eligible = ok.length > 0 && (kind === "against" || w.dataset.recent !== "false");
        if (eligible) matching++;
        var show = eligible && matching <= limit;
        w.hidden = !show;
        if (show) {
          shown++;
          var line = w.querySelector("[data-week-counts]");
          if (line) line.textContent = countsLine(ok, kind);
        }
      });
      if (more) more.hidden = matching <= limit;
      if (empty) {
        empty.hidden = shown !== 0 || weeks.length === 0;
        empty.textContent = kind === "against" && empty.dataset.againstText ? empty.dataset.againstText : emptyText;
      }
    }

    tabs.forEach(function (b) {
      b.addEventListener("click", function () {
        tabs.forEach(function (o) { o.setAttribute("aria-pressed", String(o === b)); });
        kind = b.dataset.kind;
        limit = step;
        apply();
      });
    });
    if (more) {
      more.addEventListener("click", function () {
        var before = weeks.filter(function (w) { return !w.hidden; }).length;
        limit += step;
        apply();
        var added = weeks.filter(function (w) { return !w.hidden; })[before];
        var target = added && (added.querySelector("a") || added);
        if (target) target.focus();
      });
    }
    apply();
  }

  document.addEventListener("DOMContentLoaded", function () {
    document.querySelectorAll("[data-activity]").forEach(setUp);
  });
})();
