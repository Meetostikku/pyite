// =====================================================================================
// Workbook sections that fold (user, Dec 28: "A plus auto-advance"). Every ## section of a workbook or a
// reading lesson becomes a section with a header button (a chevron, the heading, a short summary on the
// right) and a body that folds. Folded content stays in the page (display: none), so show cards, figures,
// quizzes and live cards are mounted once, as before, and are there when the section opens.
//
//   • Parts (a "## Part N" section, or one with a **Task N.** / **Ticket N** paragraph): "2/3 tasks" from
//     the lab's checks, ✓ when all pass. Which section starts open (user, Jan 1: "all headers collapsed except
//     the introduction"): in a lab the learner hasn't started (no task passed), only `## Introduction` (a lab
//     without one yet: its first section); once a task has passed, only the first unfinished Part (user,
//     Dec 28: "Only the next Part"). Every other section starts folded. Reading lessons start all open.
//   • Reading sections: an estimated read time; the Summary: its key-term count.
//   • `## Reference` is never a step (user, Jan 1: "references can be exempt from progress"): no summary, no ✓,
//     never a Part, never opened by the defaults or by auto-advance. It starts folded; the learner opens it.
//   • When a check run finishes a Part, it folds to its ✓ header and the next unfinished Part opens and
//     scrolls into view, unless the learner opened that Part by hand and is reading inside it: then it
//     is only marked done.
//   • What the learner opens or closes is kept per lab and section in localStorage and wins over the
//     defaults when they come back. Expand all / Collapse all set every section.
//   • Anything that points into a section (search hits, play steps, a #part-N link) opens it first: wbReveal.
//
// The DOM: <section class="wbsec"><div class="wbhead"><h2><button aria-expanded aria-controls>…</button></h2>
// <span class="wbsum"></span></div><div class="wbbody" id role="region">…</div></section>. Code that walks
// the workbook's paragraphs in order (play.js, videos.js) uses wbFlat(md) / wbHeads(md).
// =====================================================================================
const WB_KEY = id => "pyite-wbfold:" + id;
const WB_TASK = /^(?:Task|Ticket)\s+(\d+)\b/i;
const WB_WPM = 200;   // words a minute, for "4 min read"
let wbSeq = 0;

// the workbook's paragraphs in reading order, as if the sections weren't there (h2 first, then its body)
function wbFlat(md) {
  return [...md.children].flatMap(e => e.classList.contains("wbsec")
    ? [e.querySelector(":scope > .wbhead > h2"), ...e.querySelector(":scope > .wbbody").children].filter(Boolean) : [e]);
}
const wbHeads = md => wbFlat(md).filter(e => e.tagName === "H2");
const wbSecOf = n => n && n.closest ? n.closest(".wbsec") : null;
const wbBodyOf = h => { const s = wbSecOf(h); return s ? s.querySelector(":scope > .wbbody") : null; };
// open the section n is in (and every section around it), so it can be shown, scrolled to or played
function wbReveal(n, persist = false) {
  for (let s = wbSecOf(n); s; s = wbSecOf(s.parentElement)) if (WBFOLD.cur) WBFOLD.cur.set(s, true, persist ? "user" : "link");
}

const WBFOLD = {
  cur: null,   // the drawn workbook's controller

  // el: the workbook panel; md: its .panel.md. Wraps the sections and draws the headers.
  mount(el, md, lab) {
    const ctl = wbController(el, md, lab);
    WBFOLD.cur = ctl;
    return ctl;
  },
};

function wbController(el, md, lab) {
  const store = (() => { try { return JSON.parse(localStorage.getItem(WB_KEY(lab.id)) || "{}") || {}; } catch { return {}; } })();
  const save = () => { try { localStorage.setItem(WB_KEY(lab.id), JSON.stringify(store)); } catch {} };
  const reading = lab.type === "reading";
  const secs = [];

  // ---- wrap: each h2 that is a child of the workbook, with what follows it up to the next h2 or the footer
  const kids = [...md.children];
  const used = new Set();
  for (let i = 0; i < kids.length; i++) {
    const h = kids[i];
    if (h.tagName !== "H2") continue;
    const body = [];
    for (let j = i + 1; j < kids.length && kids[j].tagName !== "H2" && !kids[j].classList.contains("wbnext"); j++) body.push(kids[j]);
    const n = ++wbSeq, title = h.textContent.replace(/\s+/g, " ").trim();
    let key = title.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "s";
    while (used.has(key)) key += "~"; used.add(key);
    const sec = document.createElement("section"); sec.className = "wbsec"; sec.dataset.k = key;
    const head = document.createElement("div"); head.className = "wbhead";
    const b = document.createElement("div"); b.className = "wbbody"; b.id = `wbbody-${n}`; b.setAttribute("role", "region");
    if (!h.id) h.id = `wbh-${n}`;
    b.setAttribute("aria-labelledby", h.id);
    h.before(sec);
    const btn = document.createElement("button"); btn.type = "button"; btn.className = "wbtog";
    btn.setAttribute("aria-controls", b.id);
    while (h.firstChild) btn.appendChild(h.firstChild);
    h.appendChild(btn);
    const sum = document.createElement("span"); sum.className = "wbsum"; sum.id = `wbsum-${n}`;
    btn.setAttribute("aria-describedby", sum.id);
    head.append(h, sum);
    b.append(...body);
    sec.append(head, b);
    const pm = title.match(/^Part\s+(\d+)\b/i);
    if (pm) sec.id = `part-${pm[1]}`;
    const tasks = [];
    for (const p of b.querySelectorAll(":scope > p")) {
      const s = p.firstElementChild, m = s && s.tagName === "STRONG" && p.firstChild === s && s.textContent.trim().match(WB_TASK);
      if (m) tasks.push(+m[1]);
    }
    const isRef = /^References?\b/i.test(title);   // never a step: no summary, never opened for the learner
    const isPart = !reading && !isRef && tasks.length > 0;   // a Part with tasks to grade (a "Part N" with none reads like any section)
    secs.push({sec, head, h, btn, sum, body: b, key, title, tasks, isPart, isRef, open: true});
  }
  if (!secs.length) return null;

  // ---- which tasks the checks have passed: this learner's record, and this page's own runs (no learner)
  const session = new Set();
  const checkTasks = () => {   // the lab's task ids, as progress.py's lab_tasks
    const ids = new Set();
    (lab.checks || []).forEach((c, i) => { const nm = String(c.name || ""); if (/^baseline/i.test(nm)) return;
      const m = nm.match(WB_TASK); ids.add(m ? +m[1] : 1000 + i); });
    return [...ids].sort((a, b) => a - b);
  };
  const ids = checkTasks();
  // a README task number → the lab's task id: the same number, or (older labs with unnamed checks) by order
  const labels = secs.flatMap(s => s.tasks);
  const named = ids.every(t => t < 1000);
  const idOf = t => named ? t : ids[labels.indexOf(t)];
  const passed = () => {
    const r = typeof labRec === "function" && typeof PROFILE !== "undefined" && PROFILE ? labRec(lab.id) : {};
    const s = new Set([...(r.tasks || []), ...session]);
    if (r.done === "checks") ids.forEach(t => s.add(t));
    return s;
  };
  const graded = s => s.tasks.filter(t => ids.includes(idOf(t)));
  const doneOf = (s, p = passed()) => { const g = graded(s); return s.isPart && g.length > 0 && g.every(t => p.has(idOf(t))); };

  // ---- summaries
  const words = n => (n.textContent.match(/\S+/g) || []).length;
  const summary = (s, p) => {
    if (s.isRef) return "";
    if (s.isPart && graded(s).length) {
      const g = graded(s), n = g.filter(t => p.has(idOf(t))).length, done = n === g.length;
      s.sec.classList.toggle("done", done);
      return done ? `✓ ${n}/${g.length} task${g.length === 1 ? "" : "s"}` : `${n}/${g.length} task${g.length === 1 ? "" : "s"}`;
    }
    if (/^Summary\b/i.test(s.title)) {
      const kh = [...s.body.querySelectorAll("h3, h4")].find(x => /^Key terms\b/i.test(x.textContent.trim()));
      let t = kh; while (t && t.tagName !== "TABLE") t = t.nextElementSibling;
      const rows = t ? t.querySelectorAll("tbody tr").length : 0;
      if (rows) return `${rows} term${rows === 1 ? "" : "s"}`;
    }
    const w = words(s.body);
    if (!w) return "";
    return `${Math.max(1, Math.round(w / WB_WPM))} min read`;
  };
  const drawSums = () => {
    const p = passed();
    secs.forEach(s => { s.sum.textContent = summary(s, p); s.sec.classList.toggle("ispart", s.isPart); });
  };

  // ---- open and closed
  const apply = s => {
    s.sec.classList.toggle("closed", !s.open);
    s.btn.setAttribute("aria-expanded", String(s.open));
    s.body.hidden = !s.open;
  };
  const byEl = sec => secs.find(s => s.sec === sec);
  const ctl = {
    secs,
    // how: "user" (kept in localStorage), "auto" (the defaults and auto-advance), "link" (opened to show something)
    set(sec, open, how = "user") {
      const s = sec.sec ? sec : byEl(sec); if (!s) return;
      const was = s.open; s.open = open;
      if (how === "user") { store[s.key] = open; save(); s.byHand = open; }
      if (how === "link" && open && !was) s.byHand = true;   // opened to show the learner something: theirs now
      apply(s);
      if (open && !was) s.sec.dispatchEvent(new CustomEvent("wbopen", {bubbles: true}));
    },
    expandAll(persist = true) { secs.forEach(s => ctl.set(s, true, persist ? "user" : "auto")); },
    collapseAll(persist = true) { secs.forEach(s => ctl.set(s, false, persist ? "user" : "auto")); },
    // a check run's results (the Checks panel): mark Parts done, and fold a newly finished one
    snapshot: () => new Set(secs.filter(s => doneOf(s))),   // taken before the run's progress lands
    checksRan(results, before = ctl.snapshot()) {
      const by = {};
      (results || []).forEach((r, i) => { const nm = String(r.name || ""); if (/^baseline/i.test(nm)) return;
        const m = nm.match(WB_TASK), t = m ? +m[1] : 1000 + i; (by[t] = by[t] || []).push(!!r.ok); });
      for (const [t, oks] of Object.entries(by)) if (oks.length && oks.every(Boolean)) session.add(+t);
      drawSums();
      if (WBFOLD.frozen()) return;
      const p = passed(), fresh = secs.filter(s => !before.has(s) && doneOf(s, p));
      if (!fresh.length) return;
      let busy = false;
      for (const s of fresh) {
        if (s.byHand && s.open && readingInside(s)) { busy = true; continue; }   // theirs, and they're reading it: only the ✓
        if (s.open) ctl.set(s, false, "auto");
        delete store[s.key]; save(); s.byHand = false;
      }
      const last = fresh[fresh.length - 1], i = secs.indexOf(last);
      const next = secs.slice(i + 1).find(s => s.isPart && !doneOf(s, p));
      if (!next || busy) return;   // never move the page from under a learner who is reading
      if (!next.open) { ctl.set(next, true, "auto"); delete store[next.key]; save(); }
      next.sec.scrollIntoView({block: "start", behavior: "smooth"});
    },
    refresh: drawSums,
  };
  // is the learner scrolled inside s: its top above the top of the view and its bottom below it
  function readingInside(s) {
    const box = md, r = s.sec.getBoundingClientRect(), b = box.getBoundingClientRect();
    return r.top < b.top + 8 && r.bottom > b.top + 40;
  }

  // ---- first draw: the learner's own choices, else one section open: the Introduction in a lab not started yet,
  // the first unfinished Part once a task has passed (none when every Part is done)
  const p0 = passed();
  const nextPart = secs.find(s => s.isPart && !doneOf(s, p0));
  const started = secs.some(s => s.isPart && graded(s).some(t => p0.has(idOf(t))));
  const intro = secs.find(s => /^Introduction\b/i.test(s.title)) || secs.find(s => !s.isRef);
  const first = started ? nextPart : intro;
  secs.forEach(s => {
    if (WBFOLD.frozen()) s.open = true;
    else if (s.key in store) { s.open = !!store[s.key]; s.byHand = s.open; }
    else s.open = (reading && !s.isRef) || s === first;
    apply(s);
    s.head.addEventListener("click", e => {
      if (e.target.closest("a, .wbsum button")) return;
      e.preventDefault();
      ctl.set(s, !s.open, "user");
    });
  });
  drawSums();

  // ---- Expand all / Collapse all, above the first section
  const bar = document.createElement("div"); bar.className = "wbfoldbar";
  bar.innerHTML = `<button type="button" class="link wbexp">Expand all</button><span class="muted" aria-hidden="true">·</span><button type="button" class="link wbcol">Collapse all</button>`;
  bar.querySelector(".wbexp").onclick = () => ctl.expandAll();
  bar.querySelector(".wbcol").onclick = () => ctl.collapseAll();
  secs[0].sec.before(bar);

  // ---- links into a section: #part-N (and any id in the workbook) open it and scroll to it
  md.addEventListener("click", e => {
    const a = e.target.closest('a[href^="#"]'); if (!a) return;
    const id = decodeURIComponent(a.getAttribute("href").slice(1)); if (!id) return;
    let t = null; try { t = md.querySelector("#" + CSS.escape(id)); } catch {}
    if (!t || !md.contains(t)) return;   // a lab id: the router's
    e.preventDefault();
    wbReveal(t);
    t.scrollIntoView({block: "start"});
  });
  return ctl;
}
// recording a video or playing the lab: everything open, nothing folds under the player
WBFOLD.frozen = () => (typeof VIDEO_MODE !== "undefined" && VIDEO_MODE) || (typeof player !== "undefined" && !!player);
