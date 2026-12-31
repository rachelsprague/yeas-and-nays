// District map on /find/: zoom and pan (map-zoom.js, loaded first), a card
// naming the chosen district's representative and senators, and ZIP code
// search. The map's shapes (data-map) and the card's facts (data-people) are
// files of their own, fetched once the page has loaded, so the page shows
// before their 1 MB arrives. Without JS the page shows the map file in an
// <object>, and each district links to its representative.
(function () {
  "use strict";

  // Fetches the map and card facts into the frame, then sets the map up. A ZIP
  // code search sent before then waits for them.
  function load(root) {
    var frame = root.querySelector("[data-map]");
    var zipForm = document.querySelector("form[data-zip]");
    var ready = false, failed = false, waiting = false;
    if (zipForm) {
      zipForm.addEventListener("submit", function (e) {
        if (ready) return; // setUp's own handler answers
        e.preventDefault();
        if (failed) unavailable(document.querySelector("[data-zip-note]"));
        else waiting = true;
      });
    }
    var get = function (url, as) {
      return fetch(url).then(function (r) { if (!r.ok) throw new Error(r.status); return r[as](); });
    };
    Promise.all([get(frame.dataset.map, "text"), get(frame.dataset.people, "json")]).then(function (got) {
      var doc = new DOMParser().parseFromString(got[0], "image/svg+xml");
      var svg = doc.documentElement;
      if (svg.nodeName !== "svg" || doc.querySelector("parsererror")) throw new Error("not an svg");
      return [svg, got[1]];
    }).then(function (got) {
      var svg = document.importNode(got[0], true);
      // The file's own styles are for viewing it alone; site.css styles it here.
      svg.querySelectorAll("style").forEach(function (s) { s.remove(); });
      frame.textContent = "";
      frame.appendChild(svg);
      frame.classList.add("loaded");
      // Only a failed fetch or parse counts as not loaded (below): an error
      // from here on is the script's own, so it leaves the map in place and is
      // thrown as an ordinary script error, not a rejected promise.
      try {
        setUp(root, svg, got[1]);
        ready = true;
        if (waiting) zipForm.dispatchEvent(new Event("submit", { cancelable: true }));
      } catch (err) {
        setTimeout(function () { throw err; });
      }
    }, function () {
      failed = true;
      frame.textContent = "";
      var p = document.createElement("p");
      p.className = "soft";
      p.textContent = "The map didn't load. Reload the page to try again, or search by name or state below.";
      frame.appendChild(p);
      if (waiting) unavailable(document.querySelector("[data-zip-note]"));
    });
  }

  function unavailable(note) {
    if (!note) return;
    note.textContent = "The ZIP code search didn't load. Reload the page to try again, or search by name or state below.";
    note.hidden = false;
  }

  function setUp(root, svg, people) {
    var card = root.querySelector("[data-card]");
    var selected = null;
    // Each city label with its dot's map point, to find the ones in a chosen
    // district, and its tier (t1-t3), usual side and letter count, to place it
    // (placeLabels). Label sizes are in screen pixels (site.css).
    var LABEL = { charPx: 6.2, heightPx: 11, gapPx: 4, dotPx: 2 };
    var cities = Array.prototype.map.call(svg.querySelectorAll(".city"), function (c) {
      var m = c.transform.baseVal.consolidate().matrix;
      var tier = /\bt(\d)\b/.exec(c.getAttribute("class") || "");
      return {
        el: c, point: { x: m.e, y: m.f }, tier: tier ? +tier[1] : 1,
        side: c.classList.contains("left") ? "left" : "right", chars: (c.textContent || "").trim().length,
      };
    });

    // Map units per screen pixel, so labels and dots keep one size at any zoom
    // (--u in site.css), and the zoom level, which decides which cities show.
    var ZOOM_LEVELS = [["z2", 2.5], ["z3", 6]];
    var placedAt = null;
    var zoom = window.YanMapZoom(root, svg, {
      onApply: function (view, W, H) {
        var px = svg.getBoundingClientRect().width;
        if (px) svg.style.setProperty("--u", view.w / px);
        var level = 1;
        ZOOM_LEVELS.forEach(function (z, i) {
          var on = W / view.w >= z[1];
          svg.classList.toggle(z[0], on);
          if (on) level = i + 2;
        });
        // Labels depend on the scale only, so a pan alone leaves them be.
        var at = px ? (view.w / px).toFixed(3) + " " + level : null;
        if (at && at !== placedAt) {
          placedAt = at;
          placeLabels(view.w / px, level, W, H);
        }
      },
    });

    // City labels keep one screen size at any zoom, so on a narrow screen the
    // whole map has less room for them than the build's sides assume
    // (build_district_map.py). Largest city first, each label shown at this
    // zoom goes on its usual side of its dot, else the other side, if there it
    // stays on the map and clear of the labels and dots already placed;
    // otherwise its city is left out ("crowded") until zoomed in further.
    // Label width is estimated from its letters, in screen pixels.
    function placeLabels(u, level, W, H) {
      var placed = [];
      var clear = function (b) {
        return b.x0 >= 0 && b.x1 <= W && b.y0 >= 0 && b.y1 <= H &&
          !placed.some(function (p) { return b.x0 < p.x1 && p.x0 < b.x1 && b.y0 < p.y1 && p.y0 < b.y1; });
      };
      cities.forEach(function (c) {
        c.el.classList.remove("crowded");
        if (c.tier > level || !c.chars) return;
        var x = c.point.x, y = c.point.y, w = c.chars * LABEL.charPx * u, gap = LABEL.gapPx * u;
        var label = function (side) {
          var x0 = side === "left" ? x - gap - w : x + gap;
          // The text's baseline sits a gap below the dot (site.css).
          return { x0: x0, x1: x0 + w, y0: y + gap - LABEL.heightPx * 0.8 * u, y1: y + gap + LABEL.heightPx * 0.2 * u };
        };
        var sides = c.side === "left" ? ["left", "right"] : ["right", "left"];
        var side = sides.filter(function (s) { return clear(label(s)); })[0];
        if (!side) {
          c.el.classList.add("crowded");
          return;
        }
        c.el.classList.toggle("left", side === "left");
        var d = LABEL.dotPx * u;
        placed.push(label(side), { x0: x - d, x1: x + d, y0: y - d, y1: y + d });
      });
    }

    // A click (not the end of a drag) chooses a district instead of following its link.
    svg.addEventListener("click", function (e) {
      e.preventDefault();
      if (zoom.dragged()) return;
      var link = e.target.closest("a[data-seat]");
      if (link) choose(link);
    });

    // The map and the card facts are cached apart, so just after a deploy one
    // can be a build older than the other: a district with no facts can't be chosen.
    function choose(link) {
      if (!people[link.dataset.seat]) return;
      if (selected) selected.classList.remove("on");
      selected = link;
      link.classList.add("on");
      // Labels on the accent fill switch to its text color, so they stay readable.
      var path = link.querySelector("path");
      cities.forEach(function (c) {
        c.el.classList.toggle("in", !!path.isPointInFill && path.isPointInFill(c.point));
      });
      show(people[link.dataset.seat]);
    }

    // Builds the card with text nodes only; names never become markup.
    function show(p) {
      card.textContent = "";
      card.appendChild(el("h2", "kicker", p.where));
      if (p.places.length) {
        var more = p.more_places ? ", and " + p.more_places + " more" : "";
        var places = el("div", "dmap-row");
        places.appendChild(el("span", "kicker soft", "Cities and towns, all or part"));
        places.appendChild(el("span", "small", p.places.join(", ") + more));
        card.appendChild(places);
      }
      card.appendChild(row("Representative", p.rep ? [p.rep] : [], "Seat vacant"));
      card.appendChild(row("Senators", p.senators, "None listed"));
      // On a phone the card sits below the map; bring it into view.
      var r = card.getBoundingClientRect();
      if (r.top < 0 || r.bottom > window.innerHeight) card.scrollIntoView({ behavior: "smooth", block: "nearest" });
    }

    function row(label, list, none) {
      var div = el("div", "dmap-row");
      div.appendChild(el("span", "kicker soft", label));
      if (!list.length) div.appendChild(el("span", "soft", none));
      list.forEach(function (m) {
        var a = el("a", "dmap-member");
        // Built here from the ID, so the link can only ever be a member page.
        a.href = "/members/" + encodeURIComponent(m.id) + "/";
        a.appendChild(portrait(m));
        var name = el("span", null, m.name);
        name.appendChild(el("span", "soft", " · " + m.party));
        a.appendChild(name);
        div.appendChild(a);
      });
      return div;
    }

    // As _includes/portrait.html (size "xs"): the official portrait over the
    // initials, which show through when there's no portrait yet. The name sits
    // beside it, so the image needs no alt text.
    function portrait(m) {
      var box = el("span", "portrait xs");
      var initials = el("span", "initials", m.initials);
      initials.setAttribute("aria-hidden", "true");
      box.appendChild(initials);
      var img = el("img");
      img.alt = "";
      img.loading = "lazy";
      img.addEventListener("error", function () { img.remove(); });
      img.src = "https://unitedstates.github.io/images/congress/225x275/" + encodeURIComponent(m.id) + ".jpg";
      box.appendChild(img);
      return box;
    }

    function el(tag, cls, text) {
      var n = document.createElement(tag);
      if (cls) n.className = cls;
      if (text) n.textContent = text;
      return n;
    }

    // ZIP code search (form[data-zip] names the lookup, fetched on the first
    // search). A ZIP code split between districts highlights them all and
    // lets the reader choose; it never picks one.
    var zipForm = document.querySelector("form[data-zip]");
    if (zipForm) setUpZip(zipForm, document.querySelector("[data-zip-note]"));

    function setUpZip(form, note) {
      var input = form.querySelector("input");
      var cardStart = card.innerHTML;
      var bySeat = {};
      svg.querySelectorAll("a[data-seat]").forEach(function (a) { bySeat[a.dataset.seat] = a; });
      var lookup = null;

      form.addEventListener("submit", function (e) {
        e.preventDefault();
        var zip = input.value.trim();
        if (!/^\d{5}$/.test(zip)) { say(["Enter a five-digit ZIP code."]); return; }
        if (!lookup) {
          lookup = fetch(form.dataset.zip)
            .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
            .then(index);
        }
        lookup.then(function (zips) { found(zip, zips[zip]); }, function () {
          lookup = null; // try again on the next search
          say(["The ZIP code lookup didn't load. Try again, or search by name or state below."]);
        });
      });

      // {zip: [seat, ...]} from the file's {seat: "zip zip ..."}; [] where no member votes.
      function index(doc) {
        var zips = {};
        Object.keys(doc.districts).forEach(function (seat) {
          doc.districts[seat].split(" ").forEach(function (z) { (zips[z] = zips[z] || []).push(seat); });
        });
        doc.no_voting_member.split(" ").forEach(function (z) { if (z && !zips[z]) zips[z] = []; });
        return zips;
      }

      function found(zip, seats) {
        svg.querySelectorAll("a.zip").forEach(function (a) { a.classList.remove("zip"); });
        var links = (seats || []).map(function (s) { return bySeat[s]; })
          .filter(function (a) { return a && people[a.dataset.seat]; });
        if (links.length === 1) {
          zoomTo(links);
          choose(links[0]);
          say(["ZIP code " + zip + " is in " + people[links[0].dataset.seat].where + "."]);
          return;
        }
        // Anything else leaves no district chosen, so an earlier one's card doesn't linger.
        if (selected) selected.classList.remove("on");
        selected = null;
        cities.forEach(function (c) { c.el.classList.remove("in"); });
        card.innerHTML = cardStart;
        if (seats && !seats.length) {
          say(["ZIP code " + zip + " is in the District of Columbia or a U.S. territory. Its member of the House can't vote on the floor, so it isn't on this map."]);
        } else if (!links.length) {
          say(["No ZIP Code Tabulation Area matches " + zip + ". Some ZIP codes, such as those for PO boxes, have none. ",
               byAddress("Find your representative by address at house.gov"), ", or search by name or state below."]);
        } else {
          links.forEach(function (a) { a.classList.add("zip"); });
          zoomTo(links);
          var choices = el("div", "zipseats");
          links.forEach(function (a) {
            var b = el("button", "button", people[a.dataset.seat].where);
            b.type = "button";
            b.addEventListener("click", function () { choose(a); });
            choices.appendChild(b);
          });
          say(["ZIP code " + zip + " is split between " + links.length + " districts. Choose yours below or on the map. ",
               byAddress("Your address at house.gov"), " shows which one is yours.", choices]);
        }
      }

      // The note under the form, from strings (as text) and nodes.
      function say(parts) {
        note.textContent = "";
        parts.forEach(function (p) { note.appendChild(typeof p === "string" ? document.createTextNode(p) : p); });
        note.hidden = false;
      }
    }

    function byAddress(text) {
      var a = el("a", null, text);
      a.href = "https://www.house.gov/representatives/find-your-representative";
      return a;
    }

    // Fits the view to the districts' outlines, with a margin.
    function zoomTo(links) {
      var boxes = links.map(function (a) { return a.querySelector("path"); })
        .filter(function (p) { return p.getBBox; })
        .map(function (p) { return p.getBBox(); });
      if (!boxes.length) return;
      zoom.fit({
        x0: Math.min.apply(null, boxes.map(function (b) { return b.x; })),
        y0: Math.min.apply(null, boxes.map(function (b) { return b.y; })),
        x1: Math.max.apply(null, boxes.map(function (b) { return b.x + b.width; })),
        y1: Math.max.apply(null, boxes.map(function (b) { return b.y + b.height; })),
      });
    }
  }

  document.addEventListener("DOMContentLoaded", function () {
    document.querySelectorAll("[data-dmap]").forEach(load);
  });
})();
