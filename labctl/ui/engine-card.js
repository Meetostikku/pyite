// =====================================================================================
// Engine cards (WORKBOOK_ICD §6.1 "Engine cards"): a `show` card with `engine:` computes its steps with
// a tested function instead of authored ones, and lets the learner change an input and run it again.
// Each engine file registers its card here (spf.js: ENGINE_CARDS.spf, bestpath.js: ENGINE_CARDS.bestpath);
// app.js and stage-window.js only call engineCardHtml() and engineCardsMount().
// =====================================================================================
const ENGINE_CARDS = {};
const engEsc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));

// The card's HTML for app.js's Markdown renderer. `specs` is SHOW_SPECS after this card was pushed
// (`k` counts the cards with a stage before it, as stage.js numbers them for Open large).
function engineCardHtml(spec, i, specs) {
  const card = ENGINE_CARDS[spec.engine];
  if (!card) return `<div class="engcard err"><div class="t">▶ ${engEsc(spec.title || "Show in action")}</div>
    <div class="muted">engine card error: engine '${engEsc(spec.engine)}' is not one of ${engEsc(Object.keys(ENGINE_CARDS).join(", "))}</div></div>`;
  const k = (specs || []).slice(0, i).filter(s => s && s.stage).length;
  return card.html(spec, i, k);
}

// Draw every engine card in `root` (after the Markdown is in the page).
function engineCardsMount(root, specs, labId) {
  root.querySelectorAll(".engcard[data-engine]").forEach(el => {
    const spec = specs[+el.dataset.show], card = spec && ENGINE_CARDS[spec.engine];
    if (card) card.mount(el, spec, labId);
  });
}
