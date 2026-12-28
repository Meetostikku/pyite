// The "Open large" window for a stage card (stage.html#<lab id>/<k>/<title>): the same card, drawn
// big, with the steps beside it. It reads the lesson itself, so it survives a reload and doesn't
// depend on the page that opened it. sim.js and stage.js do the work; this file gives them the few
// globals they share with app.js in the main page (show, beginShow, stopShow, esc, css).
"use strict";
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
const css = v => getComputedStyle(document.documentElement).getPropertyValue(v).trim();
const S = () => (window.NF_PREFS && NF_PREFS.scale) || 1;
let show = null, cy = null;   // eslint-disable-line prefer-const -- sim.js reads cy (no topology here)
function stopShow() {
  if (!show) return;
  show.timers.forEach(t => { clearTimeout(t); clearInterval(t); });
  if (show.sim) simStop(show.sim);
  show.card.classList.remove("active");
  show.card.querySelector('[data-mode="stop"]').disabled = true;
  show.card.querySelector('[data-mode="sim"]').disabled = false;
  show.card.querySelector(".status").textContent = "";
  show = null;
}
function beginShow(card, status) {
  stopShow();
  show = {card, timers: [], ctl: null};
  card.classList.add("active");
  card.querySelector('[data-mode="stop"]').disabled = false;
  card.querySelector('[data-mode="sim"]').disabled = true;
  card.querySelector(".status").textContent = status;
}
// The ```show blocks of a README with a stage or a scene (scene.js), in document order.
function stageSpecs(readme) {
  const out = [];
  for (const m of String(readme).matchAll(/^```show[^\n]*\n([\s\S]*?)^```\s*$/gm)) {
    try { const s = jsyaml.load(m[1]) || {}; if (s.stage || s.scene) out.push(s); } catch (e) { /* the lesson shows the error */ }
  }
  return out;
}
async function stageWindowBoot() {
  const main = document.getElementById("swMain");
  const [id, k, title] = location.hash.slice(1).split("/").map(decodeURIComponent);
  document.getElementById("swBack").href = "/#" + encodeURIComponent(id || "");
  try {
    const r = await fetch("/api/labs/" + encodeURIComponent(id));
    if (!r.ok) throw new Error(`no lesson '${id}'`);
    const lab = await r.json();
    document.getElementById("swLesson").textContent = lab.title;
    const specs = stageSpecs(lab.readme);
    const spec = specs.find(s => s.title === title) || specs[+k];
    if (!spec) throw new Error("this card is no longer in the lesson");
    document.title = `${spec.title} · PYITE`;
    if (spec.engine) {   // an engine card (engine-card.js): it draws and steps itself, nothing plays through
      main.innerHTML = engineCardHtml(spec, 0, [spec]);
      main.firstElementChild.classList.add("big");
      engineCardsMount(main, [spec], null);
      return;
    }
    const D = spec.scene ? SCENEDRAW : STAGEDRAW;   // a scene card (scene.js) or a stage card (stage.js)
    main.innerHTML = D.cardHtml(spec, 0, 0);
    D.mountAll(main, [spec], null);
    const card = main.querySelector(".stagecard, .scenecard");
    card.querySelectorAll("button[data-mode]").forEach(b => b.onclick = () => b.dataset.mode === "stop" ? stopShow() : simStart(card, spec));
    simStart(card, spec);   // plays straight through, like ▶ Simulate
  } catch (e) {
    main.innerHTML = `<p class="muted">Could not open this card: ${esc(e.message)}</p>`;
  }
}
