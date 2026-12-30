// "On this page" row (member and vote pages, [data-jumpnav]): marks the link to the
// group being read with aria-current, and keeps that link in view when the
// row is wider than the screen and scrolls sideways (a phone). The links are
// plain #id anchors that work without this; it only marks them.
//
// The group being read is the last one whose top has come up to just below
// the row, once the row is pinned to the top of the screen. Before that, and
// above the first group, none is marked. At the bottom of the page
// the last group is, since a short last group may never reach the row.
(function () {
  "use strict";

  var nav = document.querySelector("[data-jumpnav]");
  if (!nav) return;
  var list = nav.querySelector("ul");
  var links = Array.prototype.slice.call(nav.querySelectorAll('a[href^="#"]'));
  var targets = links.map(function (a) {
    return document.getElementById(decodeURIComponent(a.getAttribute("href").slice(1)));
  });
  // How far below the row a group's top may be and still count as reached:
  // about where a group jumped to lands (site.css, .jumpnav ~ .group).
  var SLACK = 32;

  var marked = -1;
  var queued = false;

  function current() {
    var row = nav.getBoundingClientRect();
    // Not yet pinned: the row is still in its place under the name, with the
    // first group just below it, and no group is being read yet.
    if (row.top > 1) return -1;
    var line = row.bottom + SLACK;
    var at = -1;
    targets.forEach(function (t, i) {
      if (t && t.getBoundingClientRect().top <= line) at = i;
    });
    var doc = document.documentElement;
    var bottom = window.scrollY > 0 && window.innerHeight + window.scrollY >= doc.scrollHeight - 2;
    if (bottom && at >= 0) at = targets.length - 1;
    return at;
  }

  // Scroll the row, not the page, so the marked link shows in full.
  function reveal(a) {
    if (!list || list.scrollWidth <= list.clientWidth) return;
    var left = a.offsetLeft;
    var right = left + a.offsetWidth;
    if (left < list.scrollLeft) list.scrollLeft = left;
    else if (right > list.scrollLeft + list.clientWidth) list.scrollLeft = right - list.clientWidth;
  }

  function update() {
    queued = false;
    var at = current();
    if (at === marked) return;
    marked = at;
    links.forEach(function (a, i) {
      if (i === at) a.setAttribute("aria-current", "location");
      else a.removeAttribute("aria-current");
    });
    if (at >= 0) reveal(links[at]);
  }
  function queue() {
    if (!queued) { queued = true; window.requestAnimationFrame(update); }
  }

  window.addEventListener("scroll", queue, { passive: true });
  window.addEventListener("resize", queue);
  update();
})();
