// Applies the reader's saved theme before the page paints (no flash). Without a choice the system setting is used.
(function () {
  try {
    var t = localStorage.getItem("aerodeck-theme");
    if (t === "light" || t === "dark") document.documentElement.setAttribute("data-theme", t);
  } catch (e) { /* storage blocked: follow the system */ }
})();
