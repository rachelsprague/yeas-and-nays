// Sideways-scrolling tables (.scroll): while one is wider than its box, it
// becomes a focusable, labeled region so keyboard readers can Tab to it and
// scroll it with the arrow keys. A table that fits is left alone, so Tab never
// stops on a region with nothing to scroll. The label is the table's caption,
// else the nearest heading above it, else "Table". A table whose markup already
// has a role or aria-label is left as written. Rechecked on resize, since
// rotating a phone changes which tables overflow, again when a <details>
// opens, since a table inside a closed one has no width to measure, and once
// web fonts have loaded.
(function () {
  "use strict";

  var regions = document.querySelectorAll(".scroll");
  if (!regions.length) return;
  var headings = document.querySelectorAll("h1, h2, h3, h4");

  function labelFor(region) {
    var caption = region.querySelector("caption");
    if (caption && caption.textContent.trim()) return caption.textContent.trim();
    var found = null;
    for (var i = 0; i < headings.length; i++) {
      // Preceding the region in document order, and not inside it.
      if (headings[i].compareDocumentPosition(region) & Node.DOCUMENT_POSITION_FOLLOWING) found = headings[i];
      else break;
    }
    var text = found && found.textContent.trim();
    return text ? text + ", table" : "Table";
  }

  function update() {
    for (var i = 0; i < regions.length; i++) {
      var region = regions[i];
      var overflows = region.scrollWidth > region.clientWidth;
      var marked = region.hasAttribute("data-scroll-region");
      // Markup that names its own role or label is left as written.
      if (!marked && (region.hasAttribute("role") || region.hasAttribute("aria-label"))) continue;
      if (overflows && !marked) {
        region.setAttribute("data-scroll-region", "");
        region.setAttribute("tabindex", "0");
        region.setAttribute("role", "region");
        region.setAttribute("aria-label", labelFor(region));
      } else if (!overflows && marked) {
        region.removeAttribute("data-scroll-region");
        region.removeAttribute("tabindex");
        region.removeAttribute("role");
        region.removeAttribute("aria-label");
      }
    }
  }

  var queued = false;
  function queue() {
    if (!queued) { queued = true; window.requestAnimationFrame(function () { queued = false; update(); }); }
  }
  window.addEventListener("resize", queue);
  // A table in a closed <details> has no width until it opens; "toggle" doesn't
  // bubble, so listen in the capture phase.
  document.addEventListener("toggle", queue, true);
  // Web fonts change a table's width once they load.
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(queue);
  update();
})();
