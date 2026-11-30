// Zoom and pan for an SVG map, shared by the /find/ district map
// (district-map.js) and the vote page map (vote-map.js): buttons
// ([data-zoom] in root: in, out, reset), Ctrl/⌘ + wheel or a trackpad
// pinch, two-finger pinch, and drag to pan. The map's full size is the svg's
// viewBox when this is called. Load it before the script that calls it.
//
//   var zoom = YanMapZoom(root, svg, { onApply: function (view, W, H) {}, maxZoom: 40 });
//   zoom.dragged()   true if the last press panned or pinched (so its click isn't a choice)
//   zoom.fit(box)    fits the view to a map box {x0, y0, x1, y1}, with a margin
//
// The svg gets the class "zoomed" whenever the view is smaller than the whole map.
(function () {
  "use strict";

  var DRAG_PX = 5; // movement below this is a click, not a pan

  window.YanMapZoom = function (root, svg, opts) {
    var onApply = (opts && opts.onApply) || function () {};
    var MAX_ZOOM = (opts && opts.maxZoom) || 40;
    var full = svg.viewBox.baseVal;
    var W = full.width, H = full.height;
    var view = { x: 0, y: 0, w: W, h: H };

    function apply() {
      svg.setAttribute("viewBox", [view.x, view.y, view.w, view.h].join(" "));
      svg.classList.toggle("zoomed", view.w < W);
      onApply(view, W, H);
    }
    apply();
    window.addEventListener("resize", apply);

    // Keep the view inside the map and between whole-map and MAX_ZOOM.
    function clamp() {
      view.w = Math.min(W, Math.max(W / MAX_ZOOM, view.w));
      view.h = view.w * H / W;
      view.x = Math.min(W - view.w, Math.max(0, view.x));
      view.y = Math.min(H - view.h, Math.max(0, view.y));
    }

    // Map coordinates under a point on screen.
    function toMap(clientX, clientY) {
      var r = svg.getBoundingClientRect();
      return { x: view.x + (clientX - r.left) / r.width * view.w,
               y: view.y + (clientY - r.top) / r.height * view.h };
    }

    // Zoom by factor (>1 zooms in), keeping the map point at (clientX, clientY) still.
    function zoomAt(factor, clientX, clientY) {
      var p = toMap(clientX, clientY);
      var w = Math.min(W, Math.max(W / MAX_ZOOM, view.w / factor));
      var k = w / view.w;
      view.x = p.x - (p.x - view.x) * k;
      view.y = p.y - (p.y - view.y) * k;
      view.w = w;
      clamp();
      apply();
    }

    function zoomCenter(factor) {
      var r = svg.getBoundingClientRect();
      zoomAt(factor, r.left + r.width / 2, r.top + r.height / 2);
    }

    root.querySelectorAll("[data-zoom]").forEach(function (b) {
      b.addEventListener("click", function () {
        if (b.dataset.zoom === "in") zoomCenter(2);
        else if (b.dataset.zoom === "out") zoomCenter(0.5);
        else { view = { x: 0, y: 0, w: W, h: H }; apply(); }
      });
    });

    // A plain scroll scrolls the page. Trackpad pinches arrive as wheel events
    // with ctrlKey set, so Ctrl/⌘ + scroll and pinching zoom the map.
    svg.addEventListener("wheel", function (e) {
      if (!e.ctrlKey && !e.metaKey) return;
      e.preventDefault();
      zoomAt(Math.pow(2, -e.deltaY / (e.ctrlKey ? 100 : 300)), e.clientX, e.clientY);
    }, { passive: false });

    // Drag to pan with one pointer, pinch to zoom with two.
    var pointers = new Map();
    var dragged = false;
    var start = null;

    svg.addEventListener("pointerdown", function (e) {
      if (e.pointerType === "mouse" && e.button !== 0) return; // right-click, middle button
      pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (pointers.size === 1) {
        dragged = false;
        start = { x: e.clientX, y: e.clientY };
      }
    });

    svg.addEventListener("pointermove", function (e) {
      var prev = pointers.get(e.pointerId);
      if (!prev) return;
      var r = svg.getBoundingClientRect();
      if (pointers.size === 1) {
        if (!dragged && Math.hypot(e.clientX - start.x, e.clientY - start.y) < DRAG_PX) return;
        if (!dragged) svg.setPointerCapture(e.pointerId);
        dragged = true;
        view.x -= (e.clientX - prev.x) / r.width * view.w;
        view.y -= (e.clientY - prev.y) / r.height * view.h;
        clamp();
        apply();
      } else if (pointers.size === 2) {
        dragged = true;
        var other = Array.from(pointers.entries()).find(function (kv) { return kv[0] !== e.pointerId; })[1];
        var before = Math.hypot(prev.x - other.x, prev.y - other.y);
        var after = Math.hypot(e.clientX - other.x, e.clientY - other.y);
        if (before > 0) zoomAt(after / before, (e.clientX + other.x) / 2, (e.clientY + other.y) / 2);
      }
      pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    });

    // A press can end where the svg never hears it (released outside the map,
    // or a context menu opened by Ctrl-click); drop it so it can't act as a
    // second finger on the next drag.
    function release(e) { pointers.delete(e.pointerId); }
    svg.addEventListener("pointerup", release);
    svg.addEventListener("pointercancel", release);
    // Only the svg's own capture: on touch the shape under the finger holds
    // the pointer first, and its loss (when the svg takes over) bubbles up here.
    svg.addEventListener("lostpointercapture", function (e) { if (e.target === svg) release(e); });
    svg.addEventListener("pointerleave", function (e) { if (!svg.hasPointerCapture(e.pointerId)) release(e); });
    svg.addEventListener("contextmenu", function () { pointers.clear(); });

    return {
      dragged: function () { return dragged; },
      fit: function (box) {
        view.w = Math.min(W, Math.max(W / MAX_ZOOM, Math.max(box.x1 - box.x0, (box.y1 - box.y0) * W / H) * 1.5));
        view.h = view.w * H / W;
        view.x = (box.x0 + box.x1 - view.w) / 2;
        view.y = (box.y0 + box.y1 - view.h) / 2;
        clamp();
        apply();
      },
    };
  };
})();
