// Member page map (_layouts/member.html): keeps city labels and dots one
// size on screen as the map resizes. --u is map units per screen pixel (as on
// /find/, site.css); without JS the page's own value assumes the widest size.
(function () {
  var svg = document.querySelector("svg[data-mmap]");
  if (!svg) return;
  var w = svg.viewBox.baseVal.width;
  function fit() {
    var px = svg.getBoundingClientRect().width;
    if (px) svg.style.setProperty("--u", w / px);
  }
  fit();
  window.addEventListener("resize", fit);
})();
