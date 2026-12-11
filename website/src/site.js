// Theme switch and the annunciator's lamp test. The page works without this file.
(function () {
  var root = document.documentElement;
  var light = window.matchMedia("(prefers-color-scheme: light)");
  function current() { return root.getAttribute("data-theme") || (light.matches ? "light" : "dark"); }
  var toggle = document.querySelector("[data-theme-toggle]");
  function label() {
    if (toggle) toggle.setAttribute("aria-label", current() === "dark" ? "Switch to the light theme" : "Switch to the dark theme");
  }
  if (toggle) {
    label();
    toggle.addEventListener("click", function () {
      var next = current() === "dark" ? "light" : "dark";
      root.setAttribute("data-theme", next);
      try { localStorage.setItem("aerodeck-theme", next); } catch (e) {}
      label();
    });
  }

  // Lamp test: as in a cockpit, every lamp lights for a moment, then each shows its real state again.
  var panel = document.querySelector("[data-lamps]");
  var button = document.querySelector("[data-lamp-test]");
  function lampTest() {
    if (!panel) return;
    panel.classList.add("testing");
    window.setTimeout(function () { panel.classList.remove("testing"); }, 900);
  }
  if (button) button.addEventListener("click", lampTest);
  if (panel && !window.matchMedia("(prefers-reduced-motion: reduce)").matches) window.setTimeout(lampTest, 300);
})();
