// Split a long page into panels shown one at a time. Without JS every panel
// shows, one after another, and the tab row (.js-only) stays hidden.
//
//   [data-panel] with an id         a panel; the first one shows by default
//   button[data-panel-tab=id]       shows the panel with that id and puts
//                                   #id in the address, so a link or Back
//                                   comes back to the same tab
//
// The address picks the panel: #id of a panel shows it, and #id of anything
// inside one (a section link such as /schedule/#hearings) shows the panel that
// holds it and scrolls to it. Other hashes (#main from the skip link) are left
// alone.
(function () {
  "use strict";

  var panels = Array.prototype.slice.call(document.querySelectorAll("[data-panel][id]"));
  if (!panels.length) return;
  var tabs = document.querySelectorAll("button[data-panel-tab]");

  function show(panel) {
    panels.forEach(function (p) { p.hidden = p !== panel; });
    tabs.forEach(function (b) {
      b.setAttribute("aria-pressed", String(b.dataset.panelTab === panel.id));
    });
  }

  // The element the hash names, and the panel that holds it, or null.
  function fromHash() {
    var id = location.hash.slice(1);
    // A malformed escape (#%E0) would throw; look it up as written instead.
    try { id = decodeURIComponent(id); } catch (e) { /* keep id as is */ }
    var target = id && document.getElementById(id);
    var panel = target && target.closest("[data-panel][id]");
    return panel ? { target: target, panel: panel } : null;
  }

  // A section inside a hidden panel couldn't be scrolled to before it showed.
  function follow() {
    var hit = fromHash();
    if (!hit) return;
    show(hit.panel);
    if (hit.target !== hit.panel) hit.target.scrollIntoView();
  }

  tabs.forEach(function (b) {
    b.addEventListener("click", function () {
      var panel = document.getElementById(b.dataset.panelTab);
      if (!panel) return;
      // The open tab again: no new history entry, or Back would seem stuck.
      if (b.getAttribute("aria-pressed") === "true") return;
      show(panel);
      // pushState, not location.hash, so the page doesn't jump to the panel.
      history.pushState(null, "", "#" + panel.id);
    });
  });

  // Back and Forward between tabs, and links to a section on the same page.
  window.addEventListener("popstate", function () {
    var hit = fromHash();
    if (hit) show(hit.panel);
    else if (!location.hash) show(panels[0]);
  });
  window.addEventListener("hashchange", follow);

  show(panels[0]);
  follow();
})();
