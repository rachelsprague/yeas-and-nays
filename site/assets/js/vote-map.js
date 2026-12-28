// Vote page map: fetches the US shapes (scripts/build_vote_map.py)
// and fills each House district, or each senator's side of a state, with the
// member's mark. The seats come from the page (Yan.state_map). Hovering or
// tapping a shape names its members in the caption under the map. Zoom and
// pan come from map-zoom.js (loaded first), set up once the shapes are drawn.
// A map marked data-static (the status board) is drawn only: no zoom or names.
// Each map's Nay and Present patterns ("<id>-nay", "<id>-present", from
// vote_map.html) fill its own shapes, so two maps on a page don't share them.
// window.YanVoteMap(root) draws a map added later (board.js, after a refresh);
// a map already set up is left alone.
(function () {
  "use strict";

  var NS = "http://www.w3.org/2000/svg";

  function el(name, attrs, parent) {
    var node = document.createElementNS(NS, name);
    Object.keys(attrs).forEach(function (k) { if (attrs[k] !== "") node.setAttribute(k, attrs[k]); });
    parent.appendChild(node);
    return node;
  }

  // One shape per member: the whole seat in the House; side-by-side vertical
  // slices of the state in the Senate, two per state even if only one voted.
  // A shape with a patterned mark is filled with this map's own pattern.
  function shape(g, d, mark, fills, clip) {
    var attrs = { d: d, "class": mark };
    if (fills[mark]) attrs.style = "fill: url(#" + fills[mark] + ")";
    if (clip) attrs["clip-path"] = "url(#" + clip + ")";
    el("path", attrs, g);
  }

  function drawSeat(svg, layer, key, d, seat, slices, ids) {
    var marks = seat ? seat.marks.slice() : [];
    while (marks.length < slices) marks.push("none");
    var g = el("g", { "class": "seat", "data-title": seat ? seat.title : "" }, layer);
    if (marks.length === 1) {
      shape(g, d, marks[0], ids.fills);
      return;
    }
    // Measure the shape, then clip a copy of it to each slice of its width.
    var probe = el("path", { d: d }, g);
    var box = probe.getBBox();
    g.removeChild(probe);
    var defs = svg.querySelector("defs");
    marks.forEach(function (mark, i) {
      var id = ids.prefix + "-" + key + "-" + i;
      var clip = el("clipPath", { id: id }, defs);
      var w = box.width / marks.length;
      el("rect", { x: box.x + i * w, y: box.y - 1, width: w, height: box.height + 2 }, clip);
      shape(g, d, mark, ids.fills, id);
    });
  }

  function setUp(root) {
    if (root.hasAttribute("data-vmap-on")) return;
    var svg = root.querySelector("svg");
    var nay = svg && svg.querySelector("pattern[id$='-nay']"), present = svg && svg.querySelector("pattern[id$='-present']");
    if (!nay || !present) return; // not a map vote_map.html drew; leave it unmarked
    root.setAttribute("data-vmap-on", "");
    var caption = root.querySelector("[data-caption]");
    var seats = JSON.parse(root.querySelector("[data-seats]").textContent);
    var house = root.getAttribute("data-chamber") === "house";
    var still = root.hasAttribute("data-static");
    var ids = { prefix: nay.id.replace(/-nay$/, ""), fills: { nay: nay.id, present: present.id } };
    var zoom = null;

    fetch(root.getAttribute("data-src"))
      .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then(function (map) {
        svg.setAttribute("viewBox", "0 0 " + map.width + " " + map.height);
        var shapes = el("g", { "class": "shapes" }, svg);
        var source = house ? map.districts : map.states;
        Object.keys(source).forEach(function (key) {
          drawSeat(svg, shapes, key, source[key], seats[key], house ? 1 : 2, ids);
        });
        // State lines on top, so each state reads as one even when split.
        var lines = el("g", { "class": "states" }, svg);
        Object.keys(map.states).forEach(function (s) { el("path", { d: map.states[s] }, lines); });
        if (still) {
          root.classList.add("ready");
          return;
        }
        // The Nay stripes and Present dots shrink with the view, so they keep
        // one size on screen instead of growing into bars when zoomed in.
        zoom = window.YanMapZoom(root, svg, {
          // The shapes are simplified for the whole map; past 8x there's no more detail to see.
          maxZoom: 8,
          onApply: function (view, W) {
            var k = view.w / W;
            nay.setAttribute("patternTransform", "rotate(45) scale(" + k + ")");
            present.setAttribute("patternTransform", "scale(" + k + ")");
          },
        });
        root.classList.add("ready");
      })
      // The by-state table stays either way; the console says why the map didn't.
      .catch(function (err) { console.error("vote map:", err); root.hidden = true; });

    if (still) return;
    var current = null, outline = null;
    // The seat being hovered or tapped is outlined on top of every shape: a
    // wide halo in the page color under a purple line, so the line stands out
    // whatever fills the seat and its neighbors.
    function show(seat) {
      if (current) current.classList.remove("on");
      if (outline) { outline.remove(); outline = null; }
      current = seat;
      if (seat) {
        seat.classList.add("on");
        outline = el("g", { "class": "sel" }, svg);
        // A Senate state's slices share one shape: outline the whole state once,
        // unclipped, so its outer edges get the full stroke.
        var d = seat.querySelector("path").getAttribute("d");
        ["halo", "line"].forEach(function (kind) { el("path", { d: d, "class": kind }, outline); });
      }
      caption.textContent = seat ? seat.getAttribute("data-title") || "No member recorded" : " ";
    }
    function seatAt(target) { return target.closest ? target.closest(".seat") : null; }
    svg.addEventListener("mouseover", function (e) { show(seatAt(e.target)); });
    svg.addEventListener("mouseleave", function () { show(null); });
    // The end of a drag or pinch isn't a tap on the shape under it.
    svg.addEventListener("click", function (e) { if (!(zoom && zoom.dragged())) show(seatAt(e.target)); });
  }

  window.YanVoteMap = setUp;
  document.querySelectorAll("[data-vmap]").forEach(setUp);
})();
