// Display preferences shared by the workspace and the builder: theme (auto/light/dark), UI size, live
// refresh (how often the diagram re-reads link, peering, flow and switch state from the lab), and (in
// the workspace, which sets labModeHook) the lab versions listed: Mixed (SR Linux + FRR) or FRR only.
// Applied before the page renders; pages subscribe with NF_PREFS.onChange(fn) to restyle canvases/terminals.
"use strict";
// Links that leave PYITE (another site, or this server's page on another port) open in a new tab, so a
// workbook reference never takes the learner out of the lab. One rule for every page and every way a
// link is drawn (workbook, glossary tips, show cards, help); runs before the page's own click handlers.
document.addEventListener("click", e => {
  const a = e.target && e.target.closest && e.target.closest("a[href]");
  if (!a || a.target) return;
  let u; try { u = new URL(a.getAttribute("href"), location.href); } catch { return; }
  if (!/^https?:$/.test(u.protocol) || u.origin === location.origin) return;
  a.target = "_blank"; a.rel = "noopener noreferrer";
}, true);
(function () {
  const SIZES = [["S", 0.85], ["M", 1], ["L", 1.15], ["XL", 1.3]];
  const REFRESH = [["1 s", 1], ["2 s", 2], ["5 s", 5], ["10 s", 10]];
  const get = (k, d) => { try { return localStorage.getItem(k) ?? d; } catch { return d; } };
  const set = (k, v) => { try { localStorage.setItem(k, v); } catch {} };
  const esc = s => String(s).replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"})[c]);
  const listeners = [];
  const mq = matchMedia("(prefers-color-scheme: dark)");
  const P = {
    theme: get("nf-theme", "auto"),
    scale: parseFloat(get("nf-scale", "1")) || 1,
    refresh: parseFloat(get("nf-refresh", "1")) || 1,   // seconds between live state reads
    labMode: get("nf-labmode", "mixed"),
    labModeHook: null,     // the workspace: fn(mode) saves it to the profile and relists the labs
    labModeLock: "",       // why the mode can't change (this install has no SR Linux), shown instead of the switch
    labModeCmd: "",        // and the command that puts SR Linux back (rerun the installer, choose Mixed)
    setLabMode(m) { P.labMode = m; set("nf-labmode", m); if (P.labModeHook) P.labModeHook(m); },
    isDark() { return P.theme === "dark" || (P.theme === "auto" && mq.matches); },
    onChange(fn) { listeners.push(fn); },
    apply(fire = true) {
      const root = document.documentElement;
      if (P.theme === "auto") root.removeAttribute("data-theme"); else root.setAttribute("data-theme", P.theme);
      root.style.setProperty("--ui-scale", P.scale);
      if (fire) listeners.forEach(fn => { try { fn(P); } catch (e) { console.warn(e); } });
    },
    setTheme(t) { P.theme = t; set("nf-theme", t); P.apply(); },
    setScale(s) { P.scale = s; set("nf-scale", String(s)); P.apply(); },
    setRefresh(s) { P.refresh = s; set("nf-refresh", String(s)); },
    // menu(x, y) opens the Display menu; it is built here so both pages show the same one
    menu(x, y) {
      document.getElementById("nfprefs")?.remove();
      const m = document.createElement("div");
      m.className = "menu"; m.id = "nfprefs";
      m.style.left = x + "px"; m.style.top = y + "px";
      const seg = (items, cur, attr) => `<div class="seg">${items.map(([label, v]) =>
        `<button data-${attr}="${v}" class="${String(v) === String(cur) ? "on" : ""}">${label}</button>`).join("")}</div>`;
      m.innerHTML = `<div class="hdr">Theme</div>${seg([["Auto", "auto"], ["Light", "light"], ["Dark", "dark"]], P.theme, "theme")}
        <div class="hdr">Size — text, icons, terminals</div>${seg(SIZES, P.scale, "scale")}
        <div class="hdr" style="text-transform:none;letter-spacing:0">Auto follows your system setting</div>
        <div class="hdr">Live refresh</div>${seg(REFRESH, P.refresh, "refresh")}
        <div class="hdr" style="text-transform:none;letter-spacing:0">How often links, peering, flows and switches update. Slower is lighter on the VM</div>${!P.labModeHook ? "" :
        `<div class="hdr">Lab versions</div>${P.labModeLock ? `<div class="hdr" style="text-transform:none;letter-spacing:0;max-width:22em">FRR only 🔒 ${esc(P.labModeLock)}${
          P.labModeCmd ? `<code class="lockcmd" style="display:block;margin-top:3px;user-select:all;white-space:pre-wrap;word-break:break-all">${esc(P.labModeCmd)}</code>` : ""}</div>` :
          seg([["Mixed", "mixed"], ["FRR only", "frr"]], P.labMode, "labmode") +
          `<div class="hdr" style="text-transform:none;letter-spacing:0">Mixed: SR Linux and FRR. FRR only: smaller labs, all open source</div>`}`}`;
      m.onclick = e => {
        const b = e.target.closest("button"); if (!b) return;
        if (b.dataset.theme) P.setTheme(b.dataset.theme);
        else if (b.dataset.labmode) P.setLabMode(b.dataset.labmode);
        else if (b.dataset.refresh) P.setRefresh(parseFloat(b.dataset.refresh));
        else P.setScale(parseFloat(b.dataset.scale));
        P.menu(x, y);
      };
      document.body.appendChild(m);
      const r = m.getBoundingClientRect();
      if (r.right > innerWidth - 8) m.style.left = Math.max(8, innerWidth - r.width - 8) + "px";
      setTimeout(() => addEventListener("mousedown", function close(e) {
        if (!e.target.closest("#nfprefs")) { m.remove(); removeEventListener("mousedown", close); }
      }));
    },
  };
  mq.addEventListener("change", () => P.theme === "auto" && P.apply());
  // other windows (popped-out panels) follow changes made in this one
  addEventListener("storage", e => {
    if (e.key === "nf-theme") P.theme = e.newValue || "auto";
    else if (e.key === "nf-scale") P.scale = parseFloat(e.newValue) || 1;
    else if (e.key === "nf-refresh") { P.refresh = parseFloat(e.newValue) || 1; return; }
    else return;
    P.apply();
  });
  window.NF_PREFS = P;
  P.apply(false);
})();
