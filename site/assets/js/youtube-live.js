// "Live on YouTube": each [data-youtube-live] element shows while the
// channel is streaming. Its value is the live-status Worker's address
// (workers/youtube-live, site.youtube_live_status), which answers
// {"live": true, "url": ...} or {"live": false}. While live, each element
// gets is-live (the floor band's .live-line shows only with it) and loses
// hidden, and each [data-youtube-live-link] inside it points to the stream.
// Checked on load and each minute, only while the tab is visible; a failed
// check counts as not live. Without JS, nothing shows.
(function () {
  "use strict";

  var MINUTE = 60 * 1000;

  function apply(els, status) {
    var live = !!(status && status.live && /^https:\/\/www\.youtube\.com\/watch\?v=[\w-]+$/.test(status.url));
    els.forEach(function (el) {
      el.classList.toggle("is-live", live);
      el.hidden = !live;
      if (live) {
        el.querySelectorAll("[data-youtube-live-link]").forEach(function (a) { a.href = status.url; });
      }
    });
  }

  function start() {
    var els = Array.prototype.slice.call(document.querySelectorAll("[data-youtube-live]"));
    var endpoint = els.length && els[0].dataset.youtubeLive;
    if (!endpoint) return;
    var last = 0;
    var seq = 0;

    function check() {
      if (document.visibilityState === "hidden") return;
      last = Date.now();
      // Only the newest check's answer applies, if a slow one arrives late.
      var mine = ++seq;
      var done = function (s) { if (mine === seq) apply(els, s); };
      fetch(endpoint, { credentials: "omit" })
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(done, function () { done(null); });
    }

    check();
    setInterval(check, MINUTE);
    // Coming back to a tab after a while checks at once rather than waiting.
    document.addEventListener("visibilitychange", function () {
      if (document.visibilityState === "visible" && Date.now() - last >= MINUTE) check();
    });
  }

  document.addEventListener("DOMContentLoaded", start);
})();
