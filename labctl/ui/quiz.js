// ```quiz blocks (ICD §6.7): one "Check your understanding" question on what the Part just taught.
// Not a test: no score, no records, no timer. Clicking a choice marks it right or wrong at once and shows
// why; the learner may try the others freely, and once the right one is found every choice explains itself.
// QUIZ.html(src) returns the card (or an error box) for app.js's fenced-block hook; clicks are handled by
// one listener on the document, so cards need no wiring after they're drawn (Workbook, Play lab alike).
// Works in the browser (window.QUIZ) and in Node (module.exports) for tests.
(function (root) {
  "use strict";
  const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  // inline Markdown after escaping: `code`, **bold**, *italic*
  const inline = s => esc(s).split(/(`[^`]+`)/).map((p, i) => i % 2 ? `<code>${p.slice(1, -1)}</code>`
    : p.replace(/\*\*(?!\s)(.+?)\*\*/g, "<b>$1</b>").replace(/(^|[^\w*])\*(?![\s*])(.+?)\*(?!\w)/g, "$1<em>$2</em>")).join("");
  const LETTERS = "ABCDE";
  let seq = 0;

  // the same rules as labctl validate (core.quiz_errors); throws an Error naming the first problem
  function check(spec) {
    const str = v => (typeof v === "string" || typeof v === "number") && String(v).trim() !== "";
    if (!spec || typeof spec !== "object" || Array.isArray(spec)) throw new Error("a quiz is a YAML mapping with question: and choices:");
    if (spec.multi) throw new Error("multi: true is reserved for later");
    if (!str(spec.question)) throw new Error("needs a question:");
    const cs = spec.choices;
    if (!Array.isArray(cs) || cs.length < 2 || cs.length > 5) throw new Error("needs 2 to 5 choices:");
    cs.forEach((c, i) => {
      if (!c || typeof c !== "object" || !str(c.text) || !str(c.why)) throw new Error(`choice ${i + 1}: needs text: and why:`);
    });
    const right = cs.filter(c => c.correct === true).length;
    if (right !== 1) throw new Error(`${right} choices are marked correct: true; exactly one must be`);
  }

  // The order choices are shown in (Gitea #93: authors tend to write the right answer first). A shuffle
  // seeded by the question, so a quiz looks the same on every visit; a choice that points at the others
  // ("all of the above", "none of these") keeps its place at the end.
  const AT_END = /\b(all|none|both|neither) of (the )?(above|these|them|those)\b/i;
  function order(spec) {
    let h = 2166136261;   // FNV-1a over the question
    for (const ch of String(spec.question)) { h ^= ch.codePointAt(0); h = Math.imul(h, 16777619) >>> 0; }
    const rnd = () => { h ^= h << 13; h >>>= 0; h ^= h >>> 17; h ^= h << 5; h >>>= 0; return h / 4294967296; };
    const cs = spec.choices, free = cs.filter(c => !AT_END.test(String(c.text))), end = cs.filter(c => AT_END.test(String(c.text)));
    for (let i = free.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [free[i], free[j]] = [free[j], free[i]]; }
    return [...free, ...end];
  }

  function card(spec) {
    check(spec);
    const id = `qz${++seq}`;
    const items = order(spec).map((c, i) => `<div class="qz-item">
      <button type="button" class="qz-c" data-ok="${c.correct === true ? 1 : ""}">
        <span class="qz-l" aria-hidden="true">${LETTERS[i]}</span><span class="qz-tx">${inline(c.text)}</span><span class="qz-mk"></span></button>
      <div class="qz-why" hidden>${inline(c.why)}</div></div>`).join("");
    return `<div class="qz" role="group" aria-labelledby="${id}-q">
      <div class="qz-t">Check your understanding</div>
      <div class="qz-q" id="${id}-q">${inline(spec.question)}</div>
      <div class="qz-list">${items}</div>
      <div class="qz-live" aria-live="polite"></div></div>`;
  }

  function html(src, yaml) {
    try {
      const y = yaml || root.jsyaml;
      return card(y.load(src));
    } catch (e) {
      return `<div class="qz err"><div class="muted">quiz error: ${esc(String(e.message || e).split("\n")[0])}</div><pre><code>${esc(src)}</code></pre></div>`;
    }
  }

  // a click on a choice: mark it, show its why, say the verdict; the right one opens every explanation
  function pick(btn) {
    const box = btn.closest(".qz"), item = btn.closest(".qz-item"), ok = !!btn.dataset.ok;
    const why = item.querySelector(".qz-why");
    btn.classList.add(ok ? "right" : "wrong");
    btn.querySelector(".qz-mk").innerHTML = ok ? '✓<span class="qz-sr"> (right)</span>' : '✗<span class="qz-sr"> (not right)</span>';
    why.hidden = false;
    const live = box.querySelector(".qz-live");
    if (ok) {
      box.classList.add("solved");
      box.querySelectorAll(".qz-item").forEach(it => {
        const w = it.querySelector(".qz-why"), b = it.querySelector(".qz-c");
        w.hidden = false;
        if (!b.dataset.ok) b.classList.add("ruled");   // not tried, but now explained as wrong
      });
      live.textContent = `Right. ${why.textContent} Every choice now shows why.`;
    } else {
      live.textContent = `Not this one. ${why.textContent}${box.classList.contains("solved") ? "" : " Try another."}`;
    }
  }

  if (root.document) root.document.addEventListener("click", e => {
    const b = e.target.closest && e.target.closest(".qz .qz-c");
    if (b) pick(b);
  });

  const api = {html, card, check, inline, order};
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.QUIZ = api;
})(typeof window !== "undefined" ? window : globalThis);
