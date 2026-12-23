// Click-to-load YouTube videos (_includes/video.html). Each card is a plain
// link to the video on YouTube; a click replaces it with a youtube-nocookie
// player, so nothing loads from YouTube until a reader asks for it. Without
// JavaScript the link opens YouTube. A page with several videos loads this
// once per video: the data-video-ready flag keeps each card to one handler.
(function () {
  "use strict";

  var cards = document.querySelectorAll("a[data-video]:not([data-video-ready])");

  Array.prototype.forEach.call(cards, function (card) {
    card.setAttribute("data-video-ready", "");
    var id = card.getAttribute("data-video");
    // The include escapes it; a bad id would only make a broken player URL,
    // so leave such a card as a plain link.
    if (!/^[\w-]{11}$/.test(id)) return;

    card.addEventListener("click", function (event) {
      // A new tab or window (ctrl/cmd/shift/middle click) opens YouTube.
      if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();

      var frame = document.createElement("iframe");
      frame.className = "video-frame";
      frame.src = "https://www.youtube-nocookie.com/embed/" + id + "?autoplay=1&rel=0";
      frame.title = card.getAttribute("data-video-title") || "YouTube video";
      frame.allow = "autoplay; encrypted-media; picture-in-picture; fullscreen";
      frame.allowFullscreen = true;
      // YouTube's player refuses to play without the embedding page's origin.
      frame.referrerPolicy = "strict-origin-when-cross-origin";
      card.replaceWith(frame);
      frame.focus();
    });
  });
})();
