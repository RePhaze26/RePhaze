// RePhaze website: mobile menu, screenshot carousel, screenshot loading, email link.
(function () {
  "use strict";

  // Mobile menu
  var toggle = document.querySelector(".menu-toggle");
  var sidebar = document.getElementById("sidebar");
  if (toggle && sidebar) {
    toggle.addEventListener("click", function () {
      var open = sidebar.classList.toggle("open");
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
  }

  // Screenshots: show the real image once it loads; keep the placeholder until then.
  // Drop PNGs into assets/screens/ with the names used in data-shot.
  document.querySelectorAll("[data-shot]").forEach(function (box) {
    var src = box.getAttribute("data-shot");
    var alt = box.getAttribute("data-alt") || "";
    var img = new Image();
    img.onload = function () {
      img.className = "shot";
      img.alt = alt;
      box.replaceWith(img);
    };
    img.src = src;
  });

  // Carousel: static, moves only when a button or tab is used.
  document.querySelectorAll("[data-carousel]").forEach(function (root) {
    var slides = Array.prototype.slice.call(root.querySelectorAll(".slide"));
    var tabs = Array.prototype.slice.call(root.querySelectorAll(".tab"));
    var current = 0;

    function show(i) {
      current = (i + slides.length) % slides.length;
      slides.forEach(function (s, k) { s.hidden = k !== current; });
      tabs.forEach(function (t, k) {
        t.setAttribute("aria-selected", k === current ? "true" : "false");
        t.tabIndex = k === current ? 0 : -1;
      });
    }

    tabs.forEach(function (t, k) {
      t.addEventListener("click", function () { show(k); });
      t.addEventListener("keydown", function (e) {
        if (e.key === "ArrowRight") { show(current + 1); tabs[current].focus(); e.preventDefault(); }
        if (e.key === "ArrowLeft") { show(current - 1); tabs[current].focus(); e.preventDefault(); }
      });
    });
    var prev = root.querySelector("[data-prev]");
    var next = root.querySelector("[data-next]");
    if (prev) prev.addEventListener("click", function () { show(current - 1); });
    if (next) next.addEventListener("click", function () { show(current + 1); });
    show(0);
  });

  // Email: assembled here so the address isn't plain text in the page.
  document.querySelectorAll(".js-email").forEach(function (el) {
    var addr = el.getAttribute("data-u") + "@" + el.getAttribute("data-d");
    var a = document.createElement("a");
    a.href = "mailto:" + addr;
    a.textContent = addr;
    el.replaceWith(a);
  });
})();
