// The status board (/board/): shows one [data-screen] at a time, the next
// every CYCLE_MS, with a cross-fade in CSS. ?screen=<name> pins one screen,
// until a refresh no longer has it.
// The header marks the screen showing with a count ([data-board-count],
// "3 / 8") and a row of dots ([data-board-dots], one per screen, up to
// MAX_DOTS screens); a pinned board has neither.
// The site is rebuilt hourly, so every REFRESH_MS the page re-reads itself
// and, if the screens' markup changed, swaps the new screens in place,
// staying on the screen it was on, and draws any vote maps in them
// (vote-map.js). The header's "Updated" time ([data-board-updated]) is taken
// from each read. A vote ([data-board-vote], its page's address) that a swap
// brings in, not on the board before it, is labeled New wherever it shows,
// until a later swap brings in another vote; a board just opened labels none,
// having seen no vote arrive. Every SHIFT_MS the board's contents move a
// pixel or two (a few positions in turn) so nothing sits still on a wall display, and
// it asks to keep the screen awake where the browser allows.
// From 900px wide (FIT_MEDIA, where the board turns two-column for a wall
// display), a screen taller than the room under the header (a busy day's
// lists on a 1280x720 screen) is fit by height: its --fit drops below 1, and
// board.css scales its type, party grid and map by it, down to MIN_FIT at
// most. If it still runs over, items are dropped from the bottom of its
// [data-trim] groups (the Today screen's lists, the hearings screen's
// columns), each group's "And N more." line recounted. It's fit each time
// it's shown, and the screen showing again on a resize, once the fonts load,
// and once a vote map in it is drawn. Narrower, the page scrolls instead.
(function () {
  "use strict";

  var CYCLE_MS = 25 * 1000;
  var REFRESH_MS = 5 * 60 * 1000;
  var SHIFT_MS = 3 * 60 * 1000;
  var SHIFTS = [[0, 0], [2, 1], [1, 2], [-1, 1], [-2, -1], [1, -2]];
  // Past this many screens (a day with many vote screens), the dots are too
  // many to count from across a room, so only the "6 / 20" count shows.
  var MAX_DOTS = 10;
  // Type smaller than this is hard to read from across a room: past it, a
  // screen drops list items instead, or with none to drop is cut off.
  var MIN_FIT = 0.7;
  // Room kept below a fit screen for the burn-in shift (up to 2px).
  var FIT_SLACK = 4;
  // Text rewraps and fixed gaps don't scale, so height isn't proportional to
  // the scale: it's found by halving the range this many times (within 0.3%).
  var FIT_TRIES = 7;
  // Matches board.css: narrower, the columns stack and the page scrolls.
  var FIT_MEDIA = "(min-width: 900px)";

  // The screens' markup as built: live-floor.js may already have marked a
  // line live, and a served page never has that mark.
  function markup(el) {
    var copy = el.cloneNode(true);
    copy.querySelectorAll(".is-live").forEach(function (x) {
      x.classList.remove("is-live");
      if (!x.classList.length) x.removeAttribute("class");
    });
    return copy.innerHTML;
  }

  // Read now, before vote-map.js (loaded after this script) draws into the
  // maps, so the markup matches what the server sends.
  var first = document.querySelector("[data-board] [data-board-screens]");
  var built = first ? markup(first) : "";

  function init() {
    var board = document.querySelector("[data-board]");
    var holder = board && board.querySelector("[data-board-screens]");
    if (!holder) return;

    var pinned = new URLSearchParams(location.search).get("screen");
    var pin = false;
    var current = null;
    var dots = board.querySelector("[data-board-dots]");
    var count = board.querySelector("[data-board-count]");

    function screens() {
      return Array.prototype.slice.call(holder.querySelectorAll("[data-screen]"));
    }

    function mark(list, target) {
      var cycling = !pin && list.length > 1;
      if (count) count.textContent = cycling ? (list.indexOf(target) + 1) + " / " + list.length : "";
      if (!dots) return;
      dots.textContent = "";
      if (!cycling || list.length > MAX_DOTS) return;
      list.forEach(function (s) {
        var dot = document.createElement("span");
        if (s === target) dot.className = "on";
        dots.appendChild(dot);
      });
    }

    // The height a screen can take: from the top of the screens to the
    // viewport's bottom, less the board's bottom padding.
    function room() {
      var pad = parseFloat(getComputedStyle(board).paddingBottom) || 0;
      return window.innerHeight - holder.getBoundingClientRect().top - pad - FIT_SLACK;
    }

    // A trimmable group ([data-trim], its full count): a list, or a column of
    // lists under day headings ([data-trim-day]), with an "And N more." line
    // ([data-trim-more], its value any words after "more") right after it or
    // inside it, recounted for the items still showing. A list with none
    // showing is hidden, and its day heading with it.
    function visible(group) {
      return group.querySelectorAll("li:not([hidden])");
    }
    function recount(group) {
      group.querySelectorAll("ul").forEach(function (ul) {
        var empty = !ul.querySelector("li:not([hidden])");
        ul.hidden = empty;
        var head = ul.previousElementSibling;
        if (head && head.hasAttribute("data-trim-day")) head.hidden = empty;
      });
      var more = group.nextElementSibling;
      if (!more || !more.hasAttribute("data-trim-more")) more = group.querySelector("[data-trim-more]");
      if (!more) return;
      var left = (parseInt(group.dataset.trim, 10) || 0) - visible(group).length;
      var words = more.getAttribute("data-trim-more");
      more.textContent = "And " + left + " more" + (words ? " " + words : "") + ".";
      more.hidden = left <= 0;
    }

    // Drops the last item of the group showing the most (the later one on a
    // tie), keeping one in each. False when there's none to drop.
    function trimOne(s) {
      var pick = null;
      s.querySelectorAll("[data-trim]").forEach(function (group) {
        var n = visible(group).length;
        if (n > 1 && (!pick || n >= visible(pick).length)) pick = group;
      });
      if (!pick) return false;
      var items = visible(pick);
      var last = items[items.length - 1];
      last.hidden = true;
      last.setAttribute("data-trimmed", "");
      recount(pick);
      return true;
    }

    // Brings back only the items trimOne dropped.
    function untrim(s) {
      s.querySelectorAll("[data-trim]").forEach(function (group) {
        var dropped = group.querySelectorAll("li[data-trimmed]");
        if (!dropped.length) return;
        dropped.forEach(function (li) { li.hidden = false; li.removeAttribute("data-trimmed"); });
        recount(group);
      });
    }

    // Fits a screen by height: the largest scale, down to MIN_FIT, at which
    // it fits; if none, items dropped from its trimmable lists until it fits
    // at MIN_FIT, then the largest scale again. All in one task, so the
    // tries are never painted.
    function fit(s) {
      if (!s) return;
      untrim(s);
      s.style.removeProperty("--fit");
      if (window.matchMedia && !window.matchMedia(FIT_MEDIA).matches) return;
      var space = room();
      if (s.offsetHeight <= space) return;
      function fits(scale) {
        s.style.setProperty("--fit", String(scale));
        return s.offsetHeight <= space;
      }
      while (!fits(MIN_FIT) && trimOne(s)) { /* drop until it fits */ }
      var lo = MIN_FIT;
      var hi = 1;
      if (fits(lo)) {
        for (var i = 0; i < FIT_TRIES; i++) {
          var mid = Math.round((lo + hi) / 2 * 1000) / 1000;
          if (fits(mid)) lo = mid;
          else hi = mid;
        }
      }
      s.style.setProperty("--fit", String(lo));
    }

    function fitCurrent() {
      fit(screens().filter(function (s) { return s.dataset.screen === current; })[0]);
    }

    function show(name) {
      var list = screens();
      if (!list.length) return;
      var target = list.filter(function (s) { return s.dataset.screen === name; })[0] || list[0];
      list.forEach(function (s) {
        var on = s === target;
        s.classList.toggle("is-current", on);
        s.toggleAttribute("inert", !on);
        if (on) s.removeAttribute("aria-hidden");
        else s.setAttribute("aria-hidden", "true");
      });
      current = target.dataset.screen;
      mark(list, target);
      fit(target);
    }

    function next() {
      var list = screens();
      var i = list.map(function (s) { return s.dataset.screen; }).indexOf(current);
      show(list[(i + 1) % list.length].dataset.screen);
    }

    // Copies live-floor.js's is-live class onto the same line in new markup,
    // so a live line doesn't drop out until that script's next minute check.
    function keepLive(fresh) {
      var live = {};
      holder.querySelectorAll("[data-live-from].is-live").forEach(function (el) { live[el.dataset.liveFrom] = true; });
      fresh.querySelectorAll("[data-live-from]").forEach(function (el) {
        if (live[el.dataset.liveFrom]) el.classList.add("is-live");
      });
    }

    // The votes a swap brought in, by address: labeled New until a later
    // swap brings in others.
    var arrived = {};

    function votes() {
      var seen = {};
      holder.querySelectorAll("[data-board-vote]").forEach(function (el) { seen[el.dataset.boardVote] = true; });
      return seen;
    }

    // Labels each arrived vote New, before its first kicker (its policy
    // area or its chamber and roll call line).
    function labelNew() {
      holder.querySelectorAll("[data-board-vote]").forEach(function (el) {
        if (!arrived[el.dataset.boardVote]) return;
        var first = el.querySelector(".kicker");
        var label = document.createElement("span");
        label.className = "kicker board-new";
        label.textContent = "New";
        (first ? first.parentNode : el).insertBefore(label, first);
      });
    }

    function refresh() {
      return fetch(location.pathname, { cache: "no-store" })
        .then(function (r) { if (!r.ok) throw new Error(r.status); return r.text(); })
        .then(function (html) {
          var doc = new DOMParser().parseFromString(html, "text/html");
          var stamp = board.querySelector("[data-board-updated]");
          var freshStamp = doc.querySelector("[data-board-updated]");
          if (stamp && freshStamp) stamp.textContent = freshStamp.textContent;
          var fresh = doc.querySelector("[data-board-screens]");
          if (!fresh || fresh.innerHTML === built) return;
          built = fresh.innerHTML;
          keepLive(fresh);
          var before = votes();
          holder.innerHTML = fresh.innerHTML;
          var added = Object.keys(votes()).filter(function (v) { return !before[v]; });
          if (added.length) {
            arrived = {};
            added.forEach(function (v) { arrived[v] = true; });
          }
          labelNew();
          // A pinned screen that's gone (an earlier vote's screen, the next
          // day) unpins the board, so it cycles instead of sitting on the first.
          if (pin && !has(pinned)) pin = false;
          show(current);
          cycle();
          if (window.YanVoteMap) holder.querySelectorAll("[data-vmap]").forEach(window.YanVoteMap);
        })
        .catch(function () {}); // keep showing what's there; try again next time
    }

    var shift = 0;
    function move() {
      shift = (shift + 1) % SHIFTS.length;
      // board.css moves the board's contents by these, inside the board.
      board.style.setProperty("--board-x", SHIFTS[shift][0] + "px");
      board.style.setProperty("--board-y", SHIFTS[shift][1] + "px");
    }

    function awake() {
      if (document.visibilityState !== "visible" || !navigator.wakeLock) return;
      navigator.wakeLock.request("screen").catch(function () {});
    }

    function has(name) {
      return screens().some(function (s) { return s.dataset.screen === name; });
    }

    // Starts the cycle once there's more than one screen and no pin.
    var cycling = false;
    function cycle() {
      if (cycling || pin || screens().length < 2) return;
      cycling = true;
      setInterval(next, CYCLE_MS);
    }

    board.classList.add("is-cycling");
    pin = !!pinned && has(pinned);
    show(pin ? pinned : null);
    cycle();
    setInterval(refresh, REFRESH_MS);
    setInterval(move, SHIFT_MS);
    window.addEventListener("resize", fitCurrent);
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(fitCurrent);
    // vote-map.js marks a map .ready once drawn, which can change its height.
    if (window.MutationObserver) {
      new MutationObserver(function (changes) {
        if (changes.some(function (c) { return c.target.hasAttribute("data-vmap") && c.target.classList.contains("ready"); })) fitCurrent();
      }).observe(holder, { subtree: true, attributes: true, attributeFilter: ["class"] });
    }
    awake();
    document.addEventListener("visibilitychange", awake);
  }

  document.addEventListener("DOMContentLoaded", init);
})();
