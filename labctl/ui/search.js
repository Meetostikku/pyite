// Full-text search (Gitea #1486): every workbook Part, the glossary and the labs' summaries, offline.
// MiniSearch runs in search-worker.js, which loads the index (labctl/pyite/search.py) on the first search
// and is ended after SEARCH_IDLE of no searching, so the page doesn't keep its ~100 MB of term maps.
// Hits open the lab at their Part; the words found there are marked for a few seconds.
const SEARCH_IDLE = 3 * 60_000;
const SEARCH = {worker: null, seq: 0, wait: new Map(), idle: 0, snips: new Map(), jump: null};

function searchWorker() {
  clearTimeout(SEARCH.idle);
  SEARCH.idle = setTimeout(searchStop, SEARCH_IDLE);
  if (SEARCH.worker) return SEARCH.worker;
  const w = SEARCH.worker = new Worker("search-worker.js");
  w.onmessage = ({data}) => { const done = SEARCH.wait.get(data.seq); SEARCH.wait.delete(data.seq); if (done) done(data); };
  w.onerror = e => { e.preventDefault(); for (const done of SEARCH.wait.values()) done({error: "search stopped: " + (e.message || "worker error")}); SEARCH.wait.clear(); searchStop(); };
  return w;
}
function searchStop() {
  clearTimeout(SEARCH.idle);
  if (SEARCH.worker) SEARCH.worker.terminate();
  SEARCH.worker = null; SEARCH.snips.clear();
}
// start loading the index before the first word is typed (the search box got focus)
const searchWarm = () => searchWorker().postMessage({warm: true});

// {hits: [{id, k, l, h, n, x, terms}], total, any, words} for a query; hits of labs this install or the
// Lab versions setting hides are left out (glossary entries always show).
async function searchQuery(q, limit = 200) {
  const seq = ++SEARCH.seq, w = searchWorker();
  const res = await new Promise(done => { SEARCH.wait.set(seq, done); w.postMessage({seq, q, limit: limit * 2}); });
  if (res.error) return res;
  const shown = new Set((LABS || []).map(l => l.id));
  res.hits = res.hits.filter(h => h.k === "gloss" || shown.has(h.l)).slice(0, limit);
  res.stale = seq !== SEARCH.seq;   // a newer query was sent meanwhile: the caller drops this one
  return res;
}
// a line of text around the match for each hit, from the server (the index keeps no text)
async function searchSnippets(q, hits) {
  const want = hits.filter(h => !SEARCH.snips.has(q + "\n" + h.id)).map(h => h.id);
  if (want.length) {
    const got = await api(`/search/snippets?q=${encodeURIComponent(q)}&ids=${encodeURIComponent(want.join(","))}`).catch(() => ({}));
    want.forEach(id => SEARCH.snips.set(q + "\n" + id, got[id] || ""));
  }
  return new Map(hits.map(h => [h.id, SEARCH.snips.get(q + "\n" + h.id) || ""]));
}
// text, HTML-escaped, with the found words (and words they start) in <b>
function searchMark(text, words) {
  const ws = [...new Set(words)].filter(Boolean).sort((a, b) => b.length - a.length).map(w => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  if (!ws.length) return esc(text);
  const re = new RegExp(`(?<![\\p{L}\\p{N}])(${ws.join("|")})[\\p{L}\\p{N}]*`, "giu");
  let out = "", at = 0;
  for (const m of text.matchAll(re)) { out += esc(text.slice(at, m.index)) + `<b>${esc(m[0])}</b>`; at = m.index + m[0].length; }
  return out + esc(text.slice(at));
}

// Open a hit: a Part or a lab opens its lab (at the Part); a glossary entry opens the lab that teaches it.
function searchOpen(hit, words) {
  const id = hit.l;
  if (!id) return false;
  SEARCH.jump = hit.k === "part" ? {lab: id, h: hit.h, n: hit.n, words} : null;
  if (location.hash.slice(1) === id && lab && lab.id === id) {
    const wb = $("#dv .panel.md");   // this lab's workbook is already drawn
    if (wb) searchJump(wb);
  } else location.hash = id;
  return true;
}
// Called by the workbook panel once it has drawn (app.js): scroll to the Part a search hit named.
function searchJump(el) {
  const j = SEARCH.jump;
  if (!j || !lab || j.lab !== lab.id) return;
  SEARCH.jump = null;
  const norm = s => (s || "").replace(/\s+/g, " ").trim().toLowerCase();
  const hs = $$("h2", el).filter(h => !h.closest(".show, .quiz, .figure, .codeblock"));
  // by heading text first (the index splits like marked, but a setext heading or an HTML block could
  // shift the count), then by position; Part 0 is the top of the workbook
  const head = j.n ? hs.find(h => norm(h.textContent) === norm(j.h)) || hs[j.n - 1] : null;
  const target = head || el.firstElementChild || el;
  if (head && typeof wbReveal === "function") wbReveal(head);   // wbfold.js: a folded Part opens first
  target.scrollIntoView({block: "start"});
  searchHighlight(el, head, j.words);
  searchSettle(target);
}
// Diagrams, figures and cards above the Part draw after the workbook does and push it down: keep the
// heading at the top while they settle (about 3 s), unless the learner scrolls or clicks first.
function searchSettle(target) {
  const box = target.closest(".panel.md")?.parentElement, until = Date.now() + 3000;
  if (!box) return;
  let top = target.getBoundingClientRect().top, quit = false;
  const stop = () => { quit = true; };
  const evs = ["wheel", "pointerdown", "keydown", "touchstart"];
  evs.forEach(e => addEventListener(e, stop, {once: true, capture: true, passive: true}));
  const tick = () => {
    if (quit || !target.isConnected || Date.now() > until) { evs.forEach(e => removeEventListener(e, stop, {capture: true})); return; }
    const now = target.getBoundingClientRect().top;
    if (Math.abs(now - top) > 2) target.scrollIntoView({block: "start"});
    top = target.getBoundingClientRect().top;
    requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
}
// <mark class="shl"> on the found words in the Part's own text (to the next h2), faded out by CSS, then removed
function searchHighlight(el, head, words) {
  if (!words || !words.length) return;
  const stop = n => n.nodeName === "H2" && n !== head;
  const roots = [];
  const body = head && typeof wbBodyOf === "function" && wbBodyOf(head);   // wbfold.js: the Part's own section
  if (body) roots.push(head, ...body.children);
  else for (let n = head || el.firstElementChild; n && !(n !== head && stop(n)); n = n.nextElementSibling) roots.push(n);
  const re = new RegExp(`(?<![\\p{L}\\p{N}])(${[...new Set(words)].sort((a, b) => b.length - a.length).map(w => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|")})[\\p{L}\\p{N}]*`, "giu");
  const marks = [];
  for (const r of roots) {
    const tw = document.createTreeWalker(r, NodeFilter.SHOW_TEXT, {acceptNode: t =>
      t.parentElement.closest("pre, code, svg, .show, .quiz, .figure, .engcard, mark, button, select, textarea") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT});
    const texts = []; for (let t; (t = tw.nextNode());) texts.push(t);
    for (const t of texts) {
      const s = t.nodeValue; let at = 0, frag = null;
      for (const m of s.matchAll(re)) {
        frag = frag || document.createDocumentFragment();
        frag.append(s.slice(at, m.index));
        const mk = document.createElement("mark"); mk.className = "shl"; mk.textContent = m[0]; frag.append(mk); marks.push(mk);
        at = m.index + m[0].length;
      }
      if (frag) { frag.append(s.slice(at)); t.replaceWith(frag); }
    }
  }
  setTimeout(() => marks.forEach(m => m.isConnected && m.replaceWith(m.textContent)), 6000);
}

// ---- the search window (user's pick, Dec 23: option C): the 🔍 button, Ctrl+K (⌘K), or the line under the
// Labs drawer's filter, which opens it with the filter's words. Arrow keys move, Enter opens, Esc closes.
const SEARCH_SHOW = {gloss: 3, part: 30, lab: 5};   // rows per group; their snippets come in one request
const SEARCH_GROUPS = {gloss: "Glossary", part: "Workbooks", lab: "Labs"};
function searchDialog(initial = "") {
  const old = $(".qover.srch");
  if (old) { const i = $("input", old); i.value = initial || i.value; i.dispatchEvent(new Event("input")); i.focus(); return; }
  const ov = document.createElement("div"); ov.className = "qover srch";
  ov.innerHTML = `<div class="sbox" role="dialog" aria-modal="true" aria-label="Search PYITE">
    <div class="shead"><span aria-hidden="true">🔍</span><input type="search" placeholder="Search every workbook, the glossary and the labs…" autocomplete="off" spellcheck="false" aria-label="Search words" aria-controls="sres"></div>
    <div class="sres" id="sres" role="listbox" aria-label="Search results"></div>
    <div class="sfoot muted"><span class="sstat" aria-live="polite"></span><span class="spacer"></span><span>↑↓ move · ⏎ open · esc close</span></div></div>`;
  document.body.append(ov);
  const inp = $("input", ov), list = $(".sres", ov), stat = $(".sstat", ov);
  let rows = [], sel = -1, timer = 0, words = [];
  const close = () => { ov.remove(); document.removeEventListener("keydown", key, true); };
  const pick = i => { sel = i; rows.forEach((r, k) => { r.el.classList.toggle("sel", k === i); r.el.setAttribute("aria-selected", k === i); });
    if (rows[i]) { rows[i].el.scrollIntoView({block: "nearest"}); inp.setAttribute("aria-activedescendant", rows[i].el.id); } };
  const open = i => { const r = rows[i]; if (r && searchOpen(r.hit, words)) close(); };
  const run = async () => {
    const q = inp.value.trim();
    if (!q) { list.innerHTML = ""; rows = []; stat.textContent = ""; return; }
    if (!SEARCH.loaded) stat.textContent = "Loading the search index…";
    const res = await searchQuery(q, 400);
    if (res.stale || q !== inp.value.trim() || !ov.isConnected) return;
    SEARCH.loaded = !res.error;
    if (res.error) { stat.textContent = res.error; list.innerHTML = ""; rows = []; return; }
    words = res.words;
    // the groups in the order of their best hit: a Part that matches better than any term comes first
    const by = {gloss: [], part: [], lab: []};
    res.hits.forEach(h => by[h.k] && by[h.k].push(h));
    const order = [...new Set(res.hits.map(h => h.k))].filter(k => k in SEARCH_GROUPS);
    const shown = order.flatMap(k => by[k].slice(0, SEARCH_SHOW[k]));
    const snip = await searchSnippets(q, shown);
    if (q !== inp.value.trim() || !ov.isConnected) return;
    let html = "", n = 0;
    for (const k of order) {
      const title = SEARCH_GROUPS[k], hs = by[k].slice(0, SEARCH_SHOW[k]);
      html += `<div class="sgrp">${title}${by[k].length > hs.length ? ` <span class="muted">· top ${hs.length} of ${by[k].length}</span>` : ""}</div>`;
      for (const h of hs) {
        const labName = h.l ? KNOWN_LABS.get(h.l) || h.l : "";
        const head = k === "gloss" ? `<b>${esc(h.h)}</b> ${esc(h.x || "")}` : k === "part" ? `${kindIcon((LABS || []).find(l => l.id === h.l))}<span class="slab">${esc(labName)}</span> › ${searchMark(h.h, words)}` : `${kindIcon((LABS || []).find(l => l.id === h.l))}${searchMark(h.h, words)}`;
        const where = k === "gloss" ? (h.l ? `taught in ${esc(labName)}` : "") : esc(h.l);
        html += `<div class="shit${k === "gloss" && !h.l ? " nolink" : ""}" id="shit${n}" role="option" data-i="${n++}"><div class="sh">${head}</div>${snip.get(h.id) ? `<div class="ss">${searchMark(snip.get(h.id), words)}</div>` : ""}${where ? `<div class="swhere muted">${where}</div>` : ""}</div>`;
      }
    }
    list.innerHTML = html || `<p class="muted snone">Nothing found for “${esc(q)}”.</p>`;
    rows = shown.map((hit, i) => ({hit, el: $(`#shit${i}`, list)}));
    stat.textContent = !res.total ? "" : `${res.total} ${res.total === 1 ? "hit" : "hits"}${res.any ? " (no hit has every word: these have some of them)" : ""}`;
    pick(rows.length ? 0 : -1);
  };
  inp.oninput = () => { clearTimeout(timer); timer = setTimeout(run, 120); };
  list.onclick = e => { const r = e.target.closest(".shit"); if (r) open(+r.dataset.i); };
  list.onmousemove = e => { const r = e.target.closest(".shit"); if (r && +r.dataset.i !== sel) pick(+r.dataset.i); };
  ov.onclick = e => { if (e.target === ov) close(); };
  const key = e => {
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(); }
    else if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); if (rows.length) pick((sel + (e.key === "ArrowDown" ? 1 : rows.length - 1)) % rows.length); }
    else if (e.key === "Enter" && e.target === inp) { e.preventDefault(); clearTimeout(timer); if (sel >= 0) open(sel); else run(); }
  };
  document.addEventListener("keydown", key, true);
  inp.value = initial; inp.focus();
  searchWarm();
  if (initial) run();
}
// Ctrl+K or ⌘K anywhere but a terminal (where Ctrl+K deletes to the end of the line)
addEventListener("keydown", e => {
  if (e.key.toLowerCase() !== "k" || !(e.ctrlKey || e.metaKey) || e.altKey || e.shiftKey) return;
  if (e.target.closest && e.target.closest(".xterm")) return;
  e.preventDefault(); searchDialog();
});

// The line under the Labs drawer's filter: how many workbook Parts also have the words, and the way in.
// Enter in the filter opens the window too.
let drawerSeq = 0;
async function searchDrawerLine(q) {
  const line = $("#navsearch");
  if (!line) return;
  line.hidden = !q;
  if (!q) return;
  line.dataset.q = q; $(".q", line).textContent = q;
  $(".n", line).textContent = "Search the workbooks for";
  const seq = ++drawerSeq, res = await searchQuery(q, 2000);
  if (seq !== drawerSeq || res.error || line.dataset.q !== q) return;
  const parts = res.hits.filter(h => h.k === "part").length;
  $(".n", line).textContent = parts ? `${parts >= 2000 ? "2000+" : parts} more in workbooks:` : "Search the workbooks for";
}
