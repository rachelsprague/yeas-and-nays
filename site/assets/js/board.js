// The status board (/board/): shows one [data-screen] at a time, the next
// every CYCLE_MS, with a cross-fade in CSS. ?screen=<name> pins one screen.
// The site is rebuilt hourly, so every REFRESH_MS the page re-reads itself
// and, if the screens' markup changed, swaps the new screens in place,
// staying on the screen it was on. Every SHIFT_MS the board's contents move a
// pixel or two (a few positions in turn) so nothing sits still on a wall display, and
// it asks to keep the screen awake where the browser allows.
(function () {
  "use strict";

  var CYCLE_MS = 25 * 1000;
  var REFRESH_MS = 5 * 60 * 1000;
  var SHIFT_MS = 3 * 60 * 1000;
  var SHIFTS = [[0, 0], [2, 1], [1, 2], [-1, 1], [-2, -1], [1, -2]];

  function init() {
    var board = document.querySelector("[data-board]");
    var holder = board && board.querySelector("[data-board-screens]");
    if (!holder) return;

    var pinned = new URLSearchParams(location.search).get("screen");
    var current = null;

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
    var built = markup(holder);

    function screens() {
      return Array.prototype.slice.call(holder.querySelectorAll("[data-screen]"));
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

    function refresh() {
      return fetch(location.pathname, { cache: "no-store" })
        .then(function (r) { if (!r.ok) throw new Error(r.status); return r.text(); })
        .then(function (html) {
          var doc = new DOMParser().parseFromString(html, "text/html");
          var fresh = doc.querySelector("[data-board-screens]");
          if (!fresh || fresh.innerHTML === built) return;
          built = fresh.innerHTML;
          keepLive(fresh);
          holder.innerHTML = fresh.innerHTML;
          show(current);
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

    board.classList.add("is-cycling");
    var pin = pinned && screens().some(function (s) { return s.dataset.screen === pinned; });
    show(pin ? pinned : null);
    if (!pin && screens().length > 1) setInterval(next, CYCLE_MS);
    setInterval(refresh, REFRESH_MS);
    setInterval(move, SHIFT_MS);
    awake();
    document.addEventListener("visibilitychange", awake);
  }

  document.addEventListener("DOMContentLoaded", init);
})();
