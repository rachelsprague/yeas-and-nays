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
// from each read. Every SHIFT_MS the board's contents move a
// pixel or two (a few positions in turn) so nothing sits still on a wall display, and
// it asks to keep the screen awake where the browser allows.
(function () {
  "use strict";

  var CYCLE_MS = 25 * 1000;
  var REFRESH_MS = 5 * 60 * 1000;
  var SHIFT_MS = 3 * 60 * 1000;
  var SHIFTS = [[0, 0], [2, 1], [1, 2], [-1, 1], [-2, -1], [1, -2]];
  // Past this many screens (a day with many vote screens), the dots are too
  // many to count from across a room, so only the "6 / 20" count shows.
  var MAX_DOTS = 10;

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
          var stamp = board.querySelector("[data-board-updated]");
          var freshStamp = doc.querySelector("[data-board-updated]");
          if (stamp && freshStamp) stamp.textContent = freshStamp.textContent;
          var fresh = doc.querySelector("[data-board-screens]");
          if (!fresh || fresh.innerHTML === built) return;
          built = fresh.innerHTML;
          keepLive(fresh);
          holder.innerHTML = fresh.innerHTML;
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
    awake();
    document.addEventListener("visibilitychange", awake);
  }

  document.addEventListener("DOMContentLoaded", init);
})();
