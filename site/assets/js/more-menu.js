// More menu in the top nav: a <details> dropdown, so it opens and closes with
// no JavaScript. This only adds what a menu is expected to do beyond that:
// Escape closes it (and returns focus to "More"), and a click or focus
// anywhere outside it closes it. It also starts closed when Back restores the
// page from the browser's cache, where it would otherwise still be open from
// the click that left.
(function () {
  "use strict";

  var menu = document.querySelector("[data-moremenu]");
  if (!menu) return;
  var summary = menu.querySelector("summary");

  function close() { menu.open = false; }

  document.addEventListener("keydown", function (e) {
    if (e.key === "Escape" && menu.open) {
      close();
      summary.focus();
    }
  });
  document.addEventListener("click", function (e) {
    if (menu.open && !menu.contains(e.target)) close();
  });
  document.addEventListener("focusin", function (e) {
    if (menu.open && !menu.contains(e.target)) close();
  });
  window.addEventListener("pageshow", function (e) {
    if (e.persisted) close();
  });
})();
