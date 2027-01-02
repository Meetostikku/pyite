// =====================================================================================
// Play lab (ICD §6.5): walk the workbook aloud with captions, highlight the
// paragraph and the nodes in play, and drive the real lab: apply each task's solution, run the
// checks, fire the show cards. Ends with "Reset and try it yourself".
//
// Steps come from ```play blocks when a lab has them; otherwise they're built from the workbook:
// one step per section, and a "**Task N.**" paragraph starts a step that applies solution task N
// and runs the checks. Shares app.js's globals (lab, $, post, openPanel, …).
// =====================================================================================
const PLAY_SKIP = /^(Reference|Verify|Before you start)\b/i;
// A Part, for one-video-per-Part (video mode's &part=N): the N-th ## section that teaches something (rollout plan §5.2)
// Introduction (user, Jan 1: every lab and reading opens with one): read aloud in a play walk, but never a Part, so
// adding it shifts no recorded Part number (videos.yaml)
const PART_SKIP = /^(Reference|Before you start|Check your understanding|Where you'll see this|Introduction)\b/i;
const PART = new URLSearchParams(location.search).get("part");
const PLAY_READ = "p, li, blockquote, h2, h3, h4, summary";
const PLAY_ZOOM = ".figure, .diagram, table, .codeblock";   // what `zoom: next` can enlarge

let player = null;

function playSteps(md) {
  const ids = lab.nodes.map(n => n.id);
  const nodeRe = new RegExp(`\\b(${ids.map(x => x.replace(/[-.]/g, "\\$&")).join("|")})\\b`, "g");
  const focusOf = text => [...new Set(text.match(nodeRe) || [])];
  const spoken = els => els.flatMap(el => el.matches(PLAY_READ) ? [el] : [...el.querySelectorAll(PLAY_READ)])
    .filter(e => !e.closest("pre, .diagram, .show, .vwrap, .vendors, details:not([open]) > :not(summary), table"))
    .map(e => { const t = e.textContent.replace(/\s+/g, " ").trim(); return /^H\d$/.test(e.tagName) && t && !/[.!?:]$/.test(t) ? t + "." : t; })
    .filter(Boolean).join(" ")
    .replace(/[`*_]/g, "").replace(/→/g, " to ").replace(/–/g, " to ");
  const kids = (typeof wbFlat === "function" ? wbFlat(md) : [...md.children]).filter(e => !e.classList.contains("wbnext"));   // wbfold.js sections, read through

  // Hand-written ```play blocks: each one closes the stretch of workbook before it.
  if (kids.some(e => e.classList.contains("playstep"))) {
    const steps = []; let seg = [], part = 0, partTitle = "";
    for (const el of kids) {
      if (el.tagName === "H2" && !PART_SKIP.test(el.textContent.trim())) { part++; partTitle = el.textContent.trim(); }
      if (!el.classList.contains("playstep")) { seg.push(el); continue; }
      let spec = {}; try { spec = jsyaml.load(el.dataset.src) || {}; } catch {}
      const after = el => { for (let n = el.nextElementSibling; n && !n.classList.contains("playstep"); n = n.nextElementSibling) {
        if (spec.show === "next" && n.classList.contains("show")) return n;
        const cb = n.classList.contains("codeblock") ? n : n.querySelector?.(".codeblock");
        if (spec.run === "next" && cb) return cb; } return null; };
      const text = spoken(seg);
      const zoomable = n => n.matches(PLAY_ZOOM) ? n : n.querySelector?.(PLAY_ZOOM);
      const zoomed = spec.zoom === "next" ? (() => { for (let n = el.nextElementSibling; n && !n.classList.contains("playstep"); n = n.nextElementSibling) {
        const z = zoomable(n); if (z) return z; } return null; })()
        : spec.zoom === "prev" ? [...seg].reverse().map(zoomable).find(Boolean) || null   // prev: in this step's own stretch
        : spec.zoom === "same" ? (steps[steps.length - 1] || {}).zoom || null : null;   // same: the step before's visual
      const list = v => v == null ? [] : Array.isArray(v) ? v.map(String) : [String(v)];
      // A stretch that crosses a ## heading belongs to that newest section: its title is that section's (#1255).
      const h2 = seg.map(e => e.tagName).lastIndexOf("H2");
      steps.push({els: seg, title: headingOf(h2 > 0 ? seg.slice(h2) : seg), say: spec.say || text, focus: spec.focus || focusOf(text),
        show: spec.show === "next" ? after(el) : spec.show ? showByTitle(spec.show) : null, run: spec.run === "next" ? after(el) : null, test: spec.test,
        solve: spec.solve, link: spec.link, check: !!spec.check, wait: spec.wait,
        zoom: zoomed, capture: spec.capture, highlight: list(spec.highlight), until: spec.until,
        view: spec.view, mark: spec.mark == null ? null : Array.isArray(spec.mark) ? spec.mark : [spec.mark],
        typeAt: Array.isArray(spec.type_at) ? spec.type_at : null, label: spec.label, think: spec.think,
        card: spec.card == null ? null : Array.isArray(spec.card) ? spec.card : [spec.card], part, partTitle});
      seg = [];
    }
    return steps.filter(s => s.say || s.solve || s.show || s.run).map((s, i) => ({...s, idx: i}));
  }

  // Auto steps: split at h2/h3 headings and at "**Task N.**" paragraphs.
  const steps = []; let cur = null, skipping = false;
  const open = (el, task) => { cur = {els: [el], task}; steps.push(cur); };
  for (const el of kids) {
    if (el.tagName === "H1") continue;
    if (/^H[23]$/.test(el.tagName)) {
      skipping = el.tagName === "H2" && PLAY_SKIP.test(el.textContent.trim());
      if (!skipping) open(el, null);
      continue;
    }
    if (skipping) continue;
    const t = el.tagName === "P" && el.firstElementChild?.tagName === "STRONG" && el.firstElementChild.textContent.match(/^Task (\d+)\./);
    if (t) { open(el, +t[1]); continue; }
    if (!cur) open(el, null); else cur.els.push(el);
  }
  return steps.map(s => {
    const say = spoken(s.els);
    const show = s.els.flatMap(e => e.classList.contains("show") ? [e] : [...e.querySelectorAll(".show")])[0] || null;
    return {els: s.els, title: headingOf(s.els), say, focus: focusOf(say), show, solve: s.task, check: !!s.task};
  }).filter(s => s.say || s.solve);
}
function headingOf(els) {
  const h = els.find(e => /^H[1-4]$/.test(e.tagName));
  if (h) return h.textContent.trim();
  const t = els[0] && els[0].textContent.match(/^Task \d+/);
  return t ? t[0] : "";
}

// ---------------------------------------------------------------- speech
// A sentence ends at . ! or ? (and any closing quote or bracket) followed by a space or the end, so an
// address (10.0.10.0/24) or a section number (§10.5) stays inside its sentence (Gitea #1055).
const SENT_PAUSE = 12;   // the pause after a sentence, counted in letters, for matching captions to a clip
const sentences = text => text.split(/(?<=[.!?]["')\]]*)\s+/).map(s => s.trim()).filter(Boolean);
// A sentence with no recorded clip shows as a caption for about the time it takes to read it. (The browser's
// built-in voice was removed on Dec 22: the lessons have recorded narration and videos now.)
function speak(text, p) {
  return new Promise(done => {
    const ms = Math.max(1400, text.split(/\s+/).length * 60000 / (190 * p.speed));
    p.timer = setTimeout(done, ms);
  });
}
function hush(p) { clearTimeout(p.timer); if (p.audio) { p.audio.pause(); p.audio = null; } }

// Pre-rendered narration (scripts/dev/narrate.py): GET /api/labs/<id>/narration maps a step's `say:` text
// to one clip for the whole step, in one voice. A step with a clip plays it, its captions following the clip
// sentence by sentence; a step with none (or a muted player) shows timed captions.
async function narration() {
  try { return (await api(`/labs/${lab.id}/narration`)).clips || {}; } catch { return {}; }
}
function clipOf(s, p) {
  if (!p.voice || !s.say) return null;
  const c = p.clips[s.say.trim()];
  return c && c.file ? c : null;
}
function playClip(c, parts, from, p, live) {
  // Resolves when the clip ends (or fails: then the remaining sentences are spoken as usual).
  return new Promise(done => {
    const a = p.audio = new Audio(`/api/labs/${lab.id}/narration/${c.file}`);
    a.playbackRate = p.speed;
    // Each sentence's share of the clip: its letters plus the pause the voice makes after it, so a one-word
    // sentence ("Paris.") still gets its own caption (#1258).
    const weight = t => t.length + SENT_PAUSE, total = parts.reduce((n, t) => n + weight(t), 0) || 1;
    const starts = []; parts.reduce((n, t) => (starts.push(n / total), n + weight(t)), 0);
    let shown = -1;
    const at = () => { if (!live() || !a.duration) return; const f = a.currentTime / a.duration;
      let k = 0; while (k + 1 < parts.length && starts[k + 1] <= f) k++;
      if (k !== shown) { shown = k; p.sent = k; p.caption(parts[k]); sentenceAt(p, k); } };
    a.ontimeupdate = at;
    const tick = setInterval(at, 50);   // timeupdate fires only about every 250 ms: too slow for a short sentence
    a.onended = () => { clearInterval(tick); p.audio = null; done(true); };
    a.onerror = () => { clearInterval(tick); p.audio = null; done(false); };
    a.onplay = () => { playEvent("clip", {file: c.file, step: p.i, rate: p.speed}); at(); };
    if (from) a.addEventListener("loadedmetadata", () => { a.currentTime = a.duration * starts[from]; }, {once: true});
    a.play().catch(() => { p.audio = null; done(false); });
  });
}
// The recorder (scripts/dev/record-lab.mjs) listens for these to place the audio and write the captions.
function playEvent(kind, detail = {}) { window.dispatchEvent(new CustomEvent("pyite-play", {detail: {kind, t: performance.now(), ...detail}})); }

// ---------------------------------------------------------------- the bar
async function playLab() {
  if (player) return;
  if (!panel("workbook")) openPanel("workbook", "workbook", "Workbook", {});
  if (lab.type !== "reading" && !panel("topology")) openPanel("topology", "topology", "Topology", {}, "workbook");
  await new Promise(r => setTimeout(r, 300));
  const md = $(".panel.md");
  if (!md) return alert("Open the Workbook first.");
  if (WBFOLD.cur) WBFOLD.cur.expandAll(false);   // wbfold.js: the whole workbook open while it plays (not kept)
  let steps = playSteps(md);
  if (VIDEO && PART) steps = steps.filter(s => s.part === +PART);   // one video per Part
  if (!steps.length) { playEvent("error", {text: `nothing to play${PART ? ` in Part ${PART}` : ""}`}); return alert("This lab has nothing to play."); }
  if (lab.troubleshooting) return alert("Troubleshooting labs aren't played: playing the fixes would give the tickets away.");
  const bar = document.createElement("div"); bar.id = "player";
  bar.innerHTML = `<div class="pcap" aria-live="polite"></div>
    <div class="pctl"><button class="icon pprev" aria-label="Previous step" data-tip>◀◀</button><button class="icon ptog primary" aria-label="Pause" data-tip>❚❚</button>
    <button class="icon pnext" aria-label="Next step" data-tip>▶▶</button><span class="pstep muted"></span>
    <input class="pscrub" type="range" min="1" max="${steps.length}" value="1" title="Jump to a step">
    <select class="pspeed" title="Speed"><option value="0.85">0.85×</option><option value="1" selected>1×</option><option value="1.25">1.25×</option><option value="1.5">1.5×</option></select>
    <button class="icon pvoice" aria-label="Mute (captions stay)" data-tip>🔊</button><button class="icon pcc on" aria-label="Captions on or off" aria-pressed="true" data-tip>CC</button>
    <button class="icon pclose" aria-label="Stop playing" data-tip>✕</button></div>`;
  $(".app").appendChild(bar);
  if (VIDEO) videoStage(bar);
  const p = player = {steps, i: 0, playing: true, voice: true, speed: 1, cc: true, bar, gen: 0, timer: 0, done: new Set(),
    clips: {}};
  const cap = $(".pcap", bar);
  const caption = t => { t = String(t ?? "").replace(/`/g, ""); if (t !== cap.textContent) playEvent("caption", {text: t}); cap.textContent = t; cap.hidden = !p.cc || !t; };
  p.caption = caption;
  $(".ptog", bar).onclick = () => p.playing ? pause() : resume();
  $(".pprev", bar).onclick = () => go(Math.max(0, p.i - 1));
  $(".pnext", bar).onclick = () => go(Math.min(steps.length - 1, p.i + 1));
  $(".pscrub", bar).oninput = e => go(+e.target.value - 1);
  $(".pspeed", bar).onchange = e => { p.speed = +e.target.value; restart(); };
  $(".pvoice", bar).onclick = e => { p.voice = !p.voice; e.target.textContent = p.voice ? "🔊" : "🔇"; e.target.setAttribute("aria-label", p.voice ? "Mute (captions stay)" : "Unmute"); restart(); };
  $(".pcc", bar).onclick = e => { p.cc = !p.cc; e.target.classList.toggle("on", p.cc); e.target.setAttribute("aria-pressed", String(p.cc)); caption(cap.textContent); };
  $(".pclose", bar).onclick = stopPlay;
  p.key = e => { if (e.key === "Escape" && !document.querySelector(".qover")) stopPlay(); };
  document.addEventListener("keydown", p.key);

  // Play drives the real lab: start it unsolved if it isn't running (not in replay: no lab there).
  if (REPLAY) {
    const missing = replayMissing(steps);
    if (missing.length) { playEvent("error", {text: `replay: no saved run for ${missing.join(", ")}`}); caption(`Replay has no saved run for ${missing.join(", ")}.`); return; }
  } else if (!lab.running) {
    const others = await othersChoice(lab); if (!others) return stopPlay();
    caption("Starting the lab… this takes a minute or two.");
    try { await post(`/labs/${lab.id}/start`, withProfile({others})); } catch (e) { alert(e.message); return stopPlay(); }
    for (let k = 0; k < 200 && player === p; k++) { await updateState(); if (lab.running) break; await new Promise(r => setTimeout(r, 3000)); }
    if (player !== p) return;
    if (!lab.running) { caption("The lab didn't start. Check the status at the top."); return; }
  }
  p.clips = await narration();
  p.ready = true;
  playEvent("start", {steps: steps.length});
  run(p.gen);

  function pause() { p.playing = false; p.gen++; hush(p); $(".ptog", bar).textContent = "▶"; $(".ptog", bar).setAttribute("aria-label", "Play"); }
  function resume() { p.playing = true; $(".ptog", bar).textContent = "❚❚"; $(".ptog", bar).setAttribute("aria-label", "Pause"); run(++p.gen); }
  function restart() { if (p.playing) { p.gen++; hush(p); run(p.gen); } }
  function go(i) { p.gen++; hush(p); p.i = i; p.sent = 0; mark(); if (p.playing) run(p.gen); else caption(steps[i].title || ""); }
  function mark() { mark2(p); }
}

async function run(gen) {
  const p = player; if (!p || !p.ready || p.loop === gen) return;   // one loop per generation, once the lab is up
  p.loop = gen;
  const live = () => player === p && p.gen === gen;
  while (live() && p.i < p.steps.length) {
    const s = p.steps[p.i];
    if (!p.sent) mark2(p);
    const parts = sentences(s.say);
    const acting = p.done.has(p.i) ? Promise.resolve() : (p.done.add(p.i), playAct(s, p));
    const clip = clipOf(s, p);
    let k = p.sent || 0;
    if (clip && await playClip(clip, parts, k, p, live)) k = parts.length;
    for (; k < parts.length && live(); k++) {
      p.sent = k; p.caption(parts[k]); sentenceAt(p, k);
      await speak(parts[k], p);
    }
    if (!live()) return;
    if (s.solve && VIDEO) { p.caption(""); vchip("Applying the solution…"); }   // shown, not a subtitle line
    else if (!(s.think && VIDEO)) p.caption(s.solve ? `Applying task ${s.solve}'s solution and running the checks…` : "");
    await acting;
    if (!live()) return;
    if (s.think && VIDEO) {   // think: a question to answer before the video goes on, held with a countdown (its line stays up)
      const c = vchip(`Pause and decide · ${s.think}`, "vthink");
      for (let n = s.think; n > 0 && live(); n--) { c.textContent = `Pause and decide · ${n}`; await new Promise(r => p.timer = setTimeout(r, 1000 / p.speed)); }
      c.remove(); p.caption(""); if (!live()) return;
    }
    const pause = s.wait ?? (s.show ? 4 : 0.8);   // replay: nothing to wait for, so no dead air
    await new Promise(r => p.timer = setTimeout(r, (REPLAY ? Math.min(pause, 1.2) : pause) * 1000 / p.speed));
    if (!live()) return;
    p.sent = 0;
    if (p.i === p.steps.length - 1) return finish(p);
    playEvent("step", {step: p.i + 1});
    p.i++;
  }
}
function mark2(p) {   // show step p.i: bar, highlighted paragraphs, scroll, topology focus
  const bar = p.bar, steps = p.steps;
  if (!VIDEO) unzoom();
  clearMarks(p);
  if (VIDEO) $("#vtitle").innerHTML = `<b>${esc(lab.title)}</b><span>${esc(steps[p.i].title && steps[p.i].title !== lab.title ? steps[p.i].title : "")}</span><span class="muted">${p.i + 1} / ${steps.length}</span>`;
  $(".pstep", bar).textContent = `step ${p.i + 1} / ${steps.length}${steps[p.i].title ? " · " + steps[p.i].title : ""}`;
  $(".pscrub", bar).value = p.i + 1;
  document.querySelectorAll(".playing-now").forEach(e => e.classList.remove("playing-now"));
  steps[p.i].els.forEach(e => e.classList.add("playing-now"));
  if (typeof wbReveal === "function" && steps[p.i].els[0]) wbReveal(steps[p.i].els[0]);   // a folded section opens for its step
  const first = steps[p.i].els.find(e => e.offsetParent); if (first) first.scrollIntoView({block: "start", behavior: "smooth"});
  focusNodes(steps[p.i].focus);
}

// A step's actions, in ICD §6.5 order, started as the narration begins.
async function playAct(s, p) {  // not "act": scripts share one global scope, and app.js owns act()
  try {
    if (VIDEO) await videoView(s, p, "before");
    else if (s.zoom) zoomIn(s.zoom, p);
    if (VIDEO && s.label) vchip(s.label, "vlabel");   // label: what the zoomed block is, and where it came from
    if (s.capture) {
      const [node, ifc] = String(s.capture.link || "").split(":");
      const l = lab.links.find(l => (l.a === node && l.a_if === ifc) || (l.b === node && l.b_if === ifc));
      if (l) openCapture(l.id, node, {filter: s.capture.filter || "", go: true});
    }
    if (s.show) {
      const spec = SHOW_SPECS[+s.show.dataset.show] || {};
      if (s.card) { showSim(s.show, spec, {auto: false}); if (VIDEO) simReserve(show.sim); cardAt(p, s, p.sent || 0); }   // card: its steps follow the words
      else if (spec.live && lab.running) showLive(s.show, spec);
      else await showSim(s.show, spec, {auto: true});   // a step card plays through and is waited for
    }
    if (REPLAY) return await replayAct(s, p);
    if (s.run) {
      const node = s.run.dataset.pin || s.run.dataset.node;
      const kind = (lab.nodes.find(n => n.id === node) || {}).kind;
      const mode = ["bash", "sh"].includes(s.run.dataset.lang) && kind !== "host" ? "shell" : "cli";
      openTerm(node, mode);
      const key = `${node}:${mode}`;
      for (let i = 0; i < 60 && !terms[key]; i++) await new Promise(r => setTimeout(r, 50));
      if (terms[key]) {
        if (VIDEO) await videoView(s, p, "terminal", key);
        await terms[key].paste($("code", s.run).textContent.replace(/\n$/, "")); terms[key].term.input("\r");
        if (s.highlight.length) await highlightTerm(terms[key].term, s.highlight, p);
      }
    }
    if (s.test) {
      openPanel("tests", "tests", "Tests", {}, ...WORK);
      await new Promise(r => setTimeout(r, 300));
      const t = [...document.querySelectorAll(".tests .test")].find(d => $("b", d)?.textContent.trim() === s.test);
      if (t) $("button", t).click();
    }
    if (s.solve) await post(`/labs/${lab.id}/solve`, withProfile({task: s.solve}));
    if (s.link) await post(`/labs/${lab.id}/link`, {link: s.link.link, up: !!s.link.up});
    if (s.until) await waitUntil(s.until, p);
    if (s.check) {
      openPanel("checks", "checks", "Checks", {}, ...WORK);
      await new Promise(r => setTimeout(r, 300));
      const go = [...document.querySelectorAll("button.go")].find(b => /^Run (checks|again)$/.test(b.textContent.trim()));
      if (go) go.click();
      if (VIDEO && (s.view === "checks" || !(s.run || s.show || s.zoom || s.view))) await videoView(s, p, "checks");
      await new Promise(r => setTimeout(r, 2500));
    }
  } catch (e) { p.caption(`That step failed: ${e.message}`); await new Promise(r => setTimeout(r, 3000)); }
}

// zoom: next: the figure, diagram, table or code block below the step, enlarged over the page for the step
// A copy of a drawn diagram gets its own ids: url(#arrowhead) would otherwise point at the original's marker,
// which sits in the hidden workbook panel and draws nothing (the ladder lost its arrowheads, 2026-12-20).
let zoomCopies = 0;
function uniqueIds(root) {
  const tag = `z${++zoomCopies}-`, ids = new Map();
  root.querySelectorAll("[id]").forEach(e => { ids.set(e.id, tag + e.id); e.id = tag + e.id; });
  if (!ids.size) return root;
  const fix = v => v.replace(/url\(#([^)]+)\)/g, (m, id) => ids.has(id) ? `url(#${ids.get(id)})` : m)
    .replace(/#(?=[\w-])([\w-]+)/g, (m, id) => ids.has(id) ? `#${ids.get(id)}` : m);
  root.querySelectorAll("*").forEach(e => { for (const a of [...e.attributes]) if (/url\(#|^#/.test(a.value) && (a.name !== "id")) e.setAttribute(a.name, fix(a.value)); });
  root.querySelectorAll("style").forEach(st => { st.textContent = fix(st.textContent); });
  return root;
}
function zoomIn(el, p) {
  unzoom();
  const box = document.createElement("div"); box.id = "playzoom";
  const card = document.createElement("div"); card.className = "pzcard md"; card.appendChild(uniqueIds(el.cloneNode(true)));
  box.appendChild(card); box.onclick = unzoom; document.body.appendChild(box);
  const r = card.getBoundingClientRect();
  const k = Math.min(innerWidth * 0.86 / r.width, (innerHeight - 140) * 0.86 / r.height, 2.4);
  if (k > 1) card.style.transform = `scale(${k})`;
}
function unzoom() { document.getElementById("playzoom")?.remove(); }

// highlight: mark the text the narration points at in the terminal output `run` just produced
async function highlightTerm(term, texts, p) {
  for (let tries = 0; tries < 16; tries++) {   // the output arrives over the next few seconds
    await new Promise(r => setTimeout(r, 500));
    const b = term.buffer.active, found = [];
    for (let y = Math.max(0, b.length - term.rows * 3); y < b.length; y++) {
      const line = b.getLine(y)?.translateToString(true) || "";
      for (const t of texts) for (let x = line.indexOf(t); x >= 0; x = line.indexOf(t, x + t.length)) found.push({y, x, w: t.length});
    }
    if (found.length < texts.length && tries < 15) continue;
    clearMarks(p);
    const cursor = b.baseY + b.cursorY;
    for (const f of found) {
      const marker = term.registerMarker(f.y - cursor);
      const d = marker && term.registerDecoration({marker, x: f.x, width: f.w, backgroundColor: "#f59f00", layer: "bottom"});
      if (d) { d.onRender(e => { e.style.opacity = "0.55"; e.style.borderRadius = "3px"; }); p.marks.push(d, marker); }
    }
    return;
  }
}
function clearMarks(p) { (p.marks || []).forEach(m => { try { m.dispose(); } catch {} }); p.marks = []; }

// until: hold the step until a node's command output matches (after a fix: until the routers converge)
async function waitUntil(u, p) {
  const re = new RegExp(u.match), end = Date.now() + (u.timeout || 60) * 1000;
  while (Date.now() < end && player === p) {
    try { const r = await post(`/labs/${lab.id}/exec`, {node: u.node, cmd: u.cmd}); if (re.test(r.out || "")) return; } catch {}
    await new Promise(r => setTimeout(r, 2000));
  }
}

// ---------------------------------------------------------------- video mode (?video=1)
// The narrated videos (scripts/dev/record-lab.mjs): one visual at a time fills a 1920x1080 frame, the
// caption under it and a title line over it; no workbook, header or other panels. A step shows the figure
// or diagram it zooms (zoom: next / prev, fitted whole), the terminal its run: typed into, the topology
// with the card for show:, or what view: names (topology, terminal, checks, capture); a step with none of
// them keeps the visual before it. mark: outlines a named state, field or cell of the visual, one entry
// per spoken sentence. The real panels are borrowed into the stage and put back when Play stops.
const VIDEO = new URLSearchParams(location.search).has("video");
// Replay (video mode only, &replay): no lab. The recorder (scripts/dev/record-lab.mjs --replay) passes the
// outputs one quick real run saved (record-lab.mjs --capture) as window.PYITE_REPLAY = {steps: {<i>: …}};
// run: steps show the saved output in a terminal, solve/check/test their saved result. A step that needs
// the lab and has no saved run stops the recording before it starts (the real-runs rule).
const REPLAY = VIDEO && new URLSearchParams(location.search).has("replay");
// What a step needs from a running lab, in the form record-lab.mjs saves it (index = Play's step index).
function playNeed(s) {
  const n = {};
  if (s.run) n.run = {node: s.run.dataset.pin || s.run.dataset.node, cmd: $("code", s.run).textContent.replace(/\n$/, ""),
    shell: ["bash", "sh"].includes(s.run.dataset.lang)};
  if (s.solve) n.solve = s.solve;
  if (s.check) n.check = true;
  if (s.test) n.test = s.test;
  if (s.link) n.link = s.link;
  if (s.until) n.until = s.until;
  if (s.capture) n.capture = s.capture;
  return Object.keys(n).length ? n : null;
}
if (VIDEO) window.pyitePlayNeeds = () => {   // the recorder's list: [{i, wait, say, run?, solve?, check?, test?, …}]
  const md = $(".panel.md"); if (!md) return null;
  return playSteps(md).map((s, i) => ({i, say: s.say || "", wait: s.wait ?? (s.show ? 4 : 0.8), ...(playNeed(s) || {})}));
};
function replayMissing(steps) {
  const saved = (window.PYITE_REPLAY || {}).steps || {};
  return steps.flatMap((s, i) => {
    const n = playNeed(s); if (!n) return [];
    if (n.link || n.until || n.capture) return [`step ${i + 1} (link/until/capture can't be replayed)`];
    const r = saved[s.idx ?? i] || {};
    const ok = (!n.run || (r.run && r.run.node === n.run.node && r.run.cmd === n.run.cmd && Array.isArray(r.run.out)))
      && (!n.solve || (r.solve && r.solve.task === n.solve && Array.isArray(r.solve.result)))
      && (!n.check || Array.isArray(r.check)) && (!n.test || (r.test && r.test.name === n.test && typeof r.test.out === "string"));
    return ok ? [] : [`step ${i + 1}`];
  });
}
async function replayAct(s, p) {   // a step's lab actions, from the saved run (REPLAY): typed into a CLI, then the output
  const r = window.PYITE_REPLAY.steps[s.idx ?? p.i] || {}, gen = p.gen, live = () => player === p && p.gen === gen;
  const block = s.zoom && (s.zoom.matches(".codeblock") ? s.zoom : s.zoom.querySelector?.(".codeblock"));
  const lines = b => $("code", b).textContent.replace(/\n$/, "").split("\n");
  const cps = ls => ls.length > 6 ? 90 : 38;   // a long block types faster, so nothing drags
  p.typed = p.typed || {};
  if (!s.solve && !r.run && !r.test && block && block.dataset.pin && /^on:/.test(block.dataset.lang || "")) {
    // a router's configuration explained before the task's solution: typed into its CLI now, committed at the solve
    // its commit waits for the solution's step, so both routers commit when the narration says so
    const node = block.dataset.pin, t = cliFrame(p, node), cfg = lines(block).filter(c => !isCommit(c));
    for (const c of cfg) { if (!live()) return; await t.type(c, cps(cfg)); }
    p.typed[node] = cfg;
    return;
  }
  if (r.solve && block) {   // each router the solution configures, in its own pane, typed side by side, then its own output
    const nodes = (r.solve.result || []).map(x => ({node: (String(x.node).match(/([\w-]+)\.\w+$/) || [])[1], out: x.out}));
    const zoomNode = block.dataset.pin || block.dataset.node;
    const panes = cliPanes(p, nodes.map(x => x.node));
    const commitAt = s.typeAt && s.typeAt[0] != null ? s.typeAt[0] : 0;   // type_at: [k]: the commits wait for sentence k
    await Promise.all(nodes.map(async (x, j) => {
      const t = panes[j], b = x.node === zoomNode ? block : blockBefore(block, x.node), all = b ? lines(b) : [];
      const commits = all.filter(isCommit);
      if (p.typed[x.node]) t.typedNow(p.typed[x.node]);   // typed in the step before: shown as it was left
      else { const cfg = all.filter(c => !isCommit(c)); for (const c of cfg) { if (!live()) return; await t.type(c, commitAt ? 320 : cps(cfg)); } }   // fast, so it's ready to commit on its sentence
      while (live() && (p.sent || 0) < commitAt) await new Promise(r => setTimeout(r, 100));
      for (const c of commits) { if (!live()) return; await t.type(c); }
      if (live() && String(x.out || "").trim()) await t.print(x.out);
    }));
    return;
  }
  if (r.run || r.test) {
    const t = cliFrame(p, r.run ? r.run.node : r.test.node);
    if (r.run) {
      if (r.run.since_solve != null && r.run.since_solve >= 5) t.later(`${Math.round(r.run.since_solve)} s after the fix`);
      const cmds = r.run.cmd.split("\n").filter(c => c.trim());
      for (const [k, c] of cmds.entries()) {
        // type_at: command k waits for the sentence that talks about it
        while (live() && s.typeAt && s.typeAt[k] != null && (p.sent || 0) < s.typeAt[k]) await new Promise(r => setTimeout(r, 100));
        if (!live()) return;
        await t.type(c); await t.print(String(r.run.out[k] ?? ""));
      }
    }
    if (r.test) { await t.type(r.test.cmd.length > 60 ? `# Tests: ${r.test.name}` : r.test.cmd); await t.print(r.test.out); }
    if (live() && !s.mark) replayHighlight(t.pre, s.highlight || []);   // with mark:, the sentences light them one by one
  }
  if (r.check && VIDEO && (s.view === "checks" || !(s.run || s.show || s.zoom || s.view))) {
    vclear(); p.vshown = "checks"; $("#vstage").className = "v-checks";
    const box = document.createElement("div"); box.className = "vreplay checks";
    box.innerHTML = `<h3>Checks</h3>` + r.check.map(c => `<div class="check"><b class="${c.ok ? "ok" : "bad"}">${c.ok ? "PASS" : "FAIL"}</b> [${esc(c.node)}] ${esc(c.name)}</div>`).join("");
    $("#vmain").appendChild(box); p.vroot = box;
  }
}
// A CLI frame for replay: the router's own prompt (SR Linux A:r1#, FRR r2# with its config modes), each line
// typed at a reading pace (~38 characters a second, a short pause at each line end), the output scrolling in.
function cliFrame(p, node) {
  vclear(); p.vshown = "terminal"; $("#vstage").className = "v-terminal";
  const t = cliPane(p, node, $("#vmain")); p.vroot = t.box; return t;
}
function cliPanes(p, nodes) {   // one pane per router, side by side
  vclear(); p.vshown = "terminal"; $("#vstage").className = "v-terminal";
  const row = document.createElement("div"); row.className = "vpanes"; $("#vmain").appendChild(row); p.vroot = row;
  return nodes.map(n => cliPane(p, n, row, true));
}
const isCommit = c => /^\s*commit\b/.test(c);
function blockBefore(el, node) {   // the nearest code block pinned to node above el, in the same part of the workbook
  for (let n = el.previousElementSibling; n && !/^H[12]$/.test(n.tagName); n = n.previousElementSibling) {
    const b = n.matches(".codeblock") ? n : n.querySelector?.(".codeblock");
    if (b && b.dataset.pin === node) return b;
  }
  return null;
}
function cliPane(p, node, parent, titled) {
  const box = document.createElement("div"); box.className = "vreplay";
  if (titled) { const h = document.createElement("div"); h.className = "vpane-h"; h.textContent = node; box.appendChild(h); }
  const pre = document.createElement("pre"); box.appendChild(pre); parent.appendChild(box);
  const kind = (lab.nodes.find(n => n.id === node) || {}).kind;
  let mode = [];   // FRR's vtysh modes: (config), (config-if), (config-router)
  const prompt = () => kind === "srl" ? `A:${node}# ` : `${node}${mode.length ? `(${mode.at(-1)})` : ""}# `;
  const step = c => { if (kind === "srl") return; const w = c.trim().split(/\s+/)[0];
    if (/^conf/.test(w)) mode = ["config"]; else if (w === "interface" && mode.length) mode.push("config-if");
    else if (w === "router" && mode.length) mode.push("config-router"); else if (w === "exit" && mode.length) mode.pop(); else if (w === "end") mode = []; };
  const scroll = () => { box.scrollTop = box.scrollHeight; };
  const wait = ms => new Promise(r => setTimeout(r, ms));
  return {pre, box,
    typedNow(lines) {
      for (const c of lines) { const b = document.createElement("b"); b.textContent = prompt(); const e = document.createElement("b");
        e.className = "typed"; e.textContent = c; b.append(e, "\n"); pre.appendChild(b); step(c); }
      scroll();
    },
    async type(cmd, cps = 38) {
      const b = document.createElement("b"); b.textContent = prompt(); pre.appendChild(b);
      const e = document.createElement("b"); e.className = "typed"; b.appendChild(e);
      for (let i = 0; i < cmd.length; i += 2) { e.textContent = cmd.slice(0, i + 2); scroll(); await wait(2000 / cps); }
      b.appendChild(document.createTextNode("\n")); step(cmd); await wait(260);
    },
    async print(out) {
      for (const l of String(out).replace(/\s+$/, "").split("\n")) { pre.appendChild(document.createTextNode(l + "\n")); scroll(); await wait(18); }
      if (player === p) applyMarks(p, p.steps[p.i], p.sent || 0);   // a sentence's marks light output that arrives after it starts
    },
    later(text) { const c = document.createElement("div"); c.className = "vlater"; c.textContent = text; $("#vstage").appendChild(c); },
  };
}
function replayHighlight(pre, texts) {   // highlight: the saved output's matching text, as highlightTerm marks the live one
  for (const t of texts) {
    const walk = document.createTreeWalker(pre, NodeFilter.SHOW_TEXT); const hits = [];
    for (let n; (n = walk.nextNode());) for (let x = n.data.indexOf(t); x >= 0; x = n.data.indexOf(t, x + t.length)) hits.push([n, x]);
    for (const [n, x] of hits.reverse()) {
      const r = document.createRange(); r.setStart(n, x); r.setEnd(n, x + t.length);
      const m = document.createElement("mark"); m.className = "rhl"; r.surroundContents(m);
    }
  }
}
let vborrowed = [];
function videoStage(bar) {
  document.body.classList.add("video");
  const st = document.createElement("div"); st.id = "vstage";
  st.innerHTML = `<div id="vtitle"></div><div id="vmain"></div><div id="vside" hidden></div>`;
  document.body.appendChild(st);
  document.body.appendChild(bar);
}
function vreturn() {   // put the borrowed panels back where they were
  for (const [el, mark] of vborrowed.reverse()) { el.classList.remove("vlent"); el.style.zoom = ""; mark.replaceWith(el); }
  vborrowed = [];
  if (TOPO) TOPO.resize();
}
function vborrow(el, into) {
  const mark = document.createComment("video");
  el.replaceWith(mark); vborrowed.push([el, mark]); el.classList.add("vlent"); into.appendChild(el);
}
function vclear() { vreturn(); $("#vmain").innerHTML = ""; document.querySelectorAll("#vstage > .vlater, #vstage > .vchip").forEach(e => e.remove()); const side = $("#vside"); side.innerHTML = ""; side.hidden = true; $("#vstage").className = ""; }
// One view change at a time per player (Gitea #1645): each clears the stage, gives the borrowed card back and borrows
// again after a frame, so two at once (a step's own, and a jump or a second Play meanwhile) could leave its card
// half moved, back in the workbook while it plays, then jumping across the frame.
function videoView(s, p, phase, key) {
  const mine = (p.vq || Promise.resolve()).then(() => videoViewNow(s, p, phase, key));
  p.vq = mine.catch(() => null);
  return mine;
}
async function videoViewNow(s, p, phase, key) {
  const main = $("#vmain");
  if (phase === "before") {
    const kind = s.view || (s.zoom ? "zoom" : s.show ? (s.show.matches(".stagecard, .scenecard") ? "card" : "topology") : s.capture ? "capture" : null);
    if (!kind && p.vshown) return;          // keep what is on screen (the first step shows the topology)
    if (!kind && lab.type === "reading") {   // a reading has no topology: its first step shows the Part's title
      vclear(); p.vshown = "title"; $("#vstage").className = "v-title";
      const t = document.createElement("div"); t.className = "vparttitle";
      t.innerHTML = `${s.part ? `<div class="muted">Part ${s.part}</div>` : ""}<h1>${esc(s.partTitle || s.title || lab.title)}</h1>`;
      main.appendChild(t); p.vroot = t; sentenceAt(p, p.sent || 0); return;
    }
    if (kind === "terminal" || kind === "checks") return;   // shown once the command or checks run
    vclear(); p.vshown = kind || "topology"; $("#vstage").className = "v-" + p.vshown;
    if (typeof show !== "undefined" && show && show.card !== s.show) stopShow();   // the last card's chips leave with it
    if (p.vshown === "card" && s.show) {   // a stage or table card fills the frame by itself
      if (s.show.matches(".scenecard")) {   // a tall scene (ladder, tree) goes beside its text, a wide one above it (#1335)
        const svgs = [...s.show.querySelectorAll("svg.scene")], ar = v => { const b = v.viewBox && v.viewBox.baseVal; return b && b.height ? b.width / b.height : 9; };
        s.show.classList.toggle("vtall", svgs.length > 0 && !s.show.querySelector(".sc-term") && svgs.every(v => ar(v) < 1.6));
      }
      if (s.show.matches(".stagecard")) {   // a wide, short stage goes above its text, full width (#1263)
        const v = s.show.querySelector("svg.stage"), b = v && v.viewBox && v.viewBox.baseVal;
        s.show.classList.toggle("vwide", !!(b && b.height && b.width / b.height >= 1.8));
      }
      vborrow(s.show, main); p.vroot = main;
      await new Promise(r => requestAnimationFrame(r)); vgrowCard(); vfitCard();
    } else if (p.vshown === "zoom") {
      const c = uniqueIds(s.zoom.cloneNode(true)); c.classList.add("vfig"); main.appendChild(c);
      const svg = c.querySelector("svg");
      if (svg && svg.getAttribute("viewBox")) { svg.removeAttribute("width"); svg.removeAttribute("height"); svg.style.maxWidth = "none"; svg.classList.add("vfit"); }
      else { await new Promise(r => requestAnimationFrame(r)); const r = c.getBoundingClientRect(), m = main.getBoundingClientRect();
        c.style.transform = `scale(${Math.min(m.width * 0.94 / r.width, m.height * 0.92 / r.height, 3)})`; }
      p.vroot = c;
    } else if (p.vshown === "topology") {   // always beside a card column (empty or not): one size, one fit, no jumps
      vborrow(topoEl.firstElementChild, main);
      const side = $("#vside"); side.hidden = false; $("#vstage").classList.add("vwithside");
      if (s.show) vborrow(s.show, side);
      await new Promise(r => requestAnimationFrame(r));
      if (TOPO) { TOPO.resize(); TOPO.fit({padding: 40}); focusNodes(s.focus); }
      p.vroot = main;
    } else if (p.vshown === "capture") {
      for (let i = 0; i < 40 && !document.querySelector(".dv-content-container .pkts"); i++) await new Promise(r => setTimeout(r, 100));
      const box = [...document.querySelectorAll(".pkts")].pop(); if (box) vborrow(box.closest(".panel"), main);
      p.vroot = main;
    }
    sentenceAt(p, p.sent || 0);
    return;
  }
  if (phase === "terminal") {
    vclear(); p.vshown = "terminal"; $("#vstage").className = "v-terminal";
    const t = terms[key]; if (!t) return;
    await t.ready; t.term.options.fontSize = 21; t.term.clear();   // the command's output alone, big; ~145 columns
    vborrow(t.term.element.closest(".term"), main);
    p.vroot = main;
    await new Promise(r => setTimeout(r, 300));
    return;
  }
  if (phase === "checks") {
    for (let i = 0; i < 20 && !document.querySelector(".checks"); i++) await new Promise(r => setTimeout(r, 100));
    const c = document.querySelector(".checks"); if (!c) return;
    vclear(); p.vshown = "checks"; $("#vstage").className = "v-checks";
    vborrow(c.closest(".panel") || c, main); p.vroot = main;
  }
}
function videoEnd() { vreturn(); $("#vstage")?.remove(); document.body.classList.remove("video"); }

// mark: the k-th spoken sentence outlines mark[k] (a state, a field, a table cell; ~ keeps the last one)
function sentenceAt(p, k) {
  const s = p.steps[p.i]; if (!s) return;
  if (s.card) cardAt(p, s, k);
  applyMarks(p, s, k);
}
// A mark is the smallest labelled thing with that text (markOne) or, in terminal output and code blocks, the text
// itself (markText). Called again when output arrives, so a sentence can name a line not printed yet.
// A scene card taller than the frame (a terminal over a table, a long caption) shrinks as a whole to fit (#1335);
// it only ever shrinks during a step, so the card doesn't jump as captions change.
// A stacked card (a wide scene, or a wide stage above its text) lets its drawing take the height the text leaves
// free (#1263, #1341), set once when the card appears; vfitCard then shrinks anything that still doesn't fit.
function vgrowCard() {
  const main = document.querySelector("body.video #vstage.v-card #vmain");
  const card = main && main.querySelector(":scope > .scenecard:not(.vtall), :scope > .stagecard.vwide");
  if (!card) return;
  const svgs = [...card.querySelectorAll(":scope > .scenebox svg.scene, :scope > .stagebox svg.stage")];
  if (!svgs.length) return;
  if (card.dataset.vgrow) { svgs.forEach(v => { v.style.maxHeight = card.dataset.vgrow; }); return; }   // one size for all its steps
  svgs.forEach(v => { v.style.maxHeight = "0px"; });   // measure the card without its drawings
  const rows = card.querySelector(":scope > .scenebox.pair") ? 1 : svgs.length;
  const other = card.scrollHeight, room = main.clientHeight - 16;
  const each = Math.max(160, Math.floor((room - other) / rows));
  svgs.forEach(v => { v.style.maxHeight = each + "px"; }); card.dataset.vgrow = each + "px";
}
// A stacked card whose steps and tables outgrow the height vgrowCard left them gives up drawing height first, so its
// text and tables keep their size; only then does the whole card shrink (#1404). The drawing keeps at least VSHRINK
// of the frame, and the height at which its smallest text still reads VMIN_PX on screen.
const VSHRINK = 0.4, VMIN_PX = 18;
// (a stage's port chips, 9.5 units, come and go with its steps, so they count though none is drawn yet)
const vtextFloor = v => {   // the height at which svg v draws its smallest text at VMIN_PX
  const vb = v.viewBox && v.viewBox.baseVal; if (!vb || !vb.height) return 0;
  const sizes = [...v.querySelectorAll("text")].map(t => parseFloat(getComputedStyle(t).fontSize)).filter(x => x > 0);
  if (v.matches("svg.stage")) sizes.push(9.5);
  return Math.ceil(vb.height * VMIN_PX / (sizes.length ? Math.min(...sizes) : 10));
};
function vfitCard() {
  const main = document.querySelector("body.video #vstage.v-card #vmain"), card = main && main.querySelector(":scope > .scenecard, :scope > .stagecard");
  if (!card) return;
  const room = main.clientHeight - 8;
  if (card.dataset.vgrow && !card.style.zoom && card.scrollHeight > room) {
    const svgs = [...card.querySelectorAll(":scope > .scenebox svg.scene, :scope > .stagebox svg.stage")];
    const rows = card.querySelector(":scope > .scenebox.pair") ? 1 : svgs.length || 1;
    const each = Math.min(parseFloat(card.dataset.vgrow), ...svgs.map(v => Math.ceil(v.getBoundingClientRect().height)));   // as drawn: a drawing may not fill its cap
    const other = card.scrollHeight - rows * each, least = Math.max(160, Math.floor(room * VSHRINK / rows)), text = Math.max(0, ...svgs.map(vtextFloor));
    let fit = Math.max(least, Math.floor((room - other) / rows));   // the height that fits the frame unshrunk
    if (fit < text) {   // more than the drawing can give and keep its text readable: share it, the card shrinking by z
      const z = (room - rows * text) / other;   // and the drawing kept at text / z, so its text ends at VMIN_PX, the tables at z
      fit = Math.max(least, z >= 0.75 && z < 1 ? Math.floor(text / z) : text);
    }
    if (fit < each) { svgs.forEach(v => { v.style.maxHeight = fit + "px"; }); card.dataset.vgrow = fit + "px"; }
  }
  const z = parseFloat(card.style.zoom) || 1, need = card.scrollHeight * z;
  if (need > room) card.style.zoom = (z * room / need).toFixed(3);
}
function playRedrawn() {   // a show card redrew its caption, packets or tables: light the sentence's marks again
  vfitCard();
  const p = player; if (p && p.steps && p.steps[p.i]) applyMarks(p, p.steps[p.i], p.sent || 0);
}
function applyMarks(p, s, k) {
  if (!s || !s.mark) return;
  let m = null; for (let j = Math.min(k, s.mark.length - 1); j >= 0 && m == null; j--) m = s.mark[j];
  const root = VIDEO ? $("#vstage") : s.zoom && document.querySelector("#playzoom");
  if (!root) return;
  root.querySelectorAll(".pmark").forEach(e => { if (e.matches("mark.ptext")) return; e.classList.remove("pmark"); });
  root.querySelectorAll("mark.ptext").forEach(e => { const pa = e.parentNode; e.replaceWith(...e.childNodes); pa.normalize(); });
  if (m == null) return;
  for (const one of Array.isArray(m) ? m : [m]) if (!markOne(root, one)) markText(root, String(one));
}
function markText(root, t) {
  for (const pre of root.querySelectorAll("pre")) {
    const walk = document.createTreeWalker(pre, NodeFilter.SHOW_TEXT); const hits = [];
    for (let n; (n = walk.nextNode());) for (let x = n.data.indexOf(t); x >= 0; x = n.data.indexOf(t, x + t.length)) hits.push([n, x]);
    for (const [n, x] of hits.reverse()) {
      const r = document.createRange(); r.setStart(n, x); r.setEnd(n, x + t.length);
      const m = document.createElement("mark"); m.className = "rhl pmark ptext"; r.surroundContents(m);
    }
  }
}
function vchip(text, cls = "") {   // a badge over the video frame (vclear takes it away)
  const c = document.createElement("div"); c.className = `vchip ${cls}`; c.textContent = text;
  // the think countdown goes in the title line, at its right end: over the frame it covered a card's last row (#1340)
  const title = cls === "vthink" && $("#vtitle");
  (title || $("#vstage")).appendChild(c); return c;
}
// show: "<title>": a show card elsewhere in the workbook, by its title (one card can serve several steps)
function showByTitle(t) {
  return [...document.querySelectorAll(".show[data-show]")].find(e => (SHOW_SPECS[+e.dataset.show] || {}).title === t) || null;
}
// card: the k-th spoken sentence moves the step's show card to card[k] (0: its start state; ~ keeps the last one)
function cardAt(p, s, k) {
  const sim = typeof show !== "undefined" && show && show.sim;
  if (!sim || sim.card !== s.show) return;
  let want = null; for (let j = Math.min(k, s.card.length - 1); j >= 0 && want == null; j--) want = s.card[j];
  if (want == null) want = 0;
  const still = typeof want === "object", n = still ? +want.still : want;   // {still: N}: step N's result, no packets replayed
  if (n !== sim.k || still !== !!sim.still) simGo(sim, n, false, still);
}
function markOne(root, m) {   // the smallest labelled thing whose text is m: a diagram node, a figure field, a table cell
  const want = String(m).trim().toLowerCase();
  const same = e => { const t = e.textContent.trim().toLowerCase();
    return t === want || t.includes(" · ") && t.split(" · ").includes(want); };   // a stage node's "id · label" (#1257)
  let hits = [...root.querySelectorAll("text, tspan, span, p, div, td, th, b, strong, small, code")]
    .filter(e => !e.children.length || e.matches("foreignObject *")).filter(same);
  if (!hits.length) hits = [...root.querySelectorAll("td, th")].filter(same);   // a cell with markup inside (code, an abbreviation)
  for (const e of hits) {
    const t = e.closest("text");
    if (t && t.matches(".messageText")) {   // a ladder message: its text and the arrow under it
      t.classList.add("pmark");
      for (let n = t.nextElementSibling; n; n = n.nextElementSibling) if (n.matches("line, path")) { n.classList.add("pmark"); break; }
      continue;
    }
    if (t && t.matches(".noteText")) {      // a ladder note: its box
      t.classList.add("pmark");
      for (let n = t.previousElementSibling; n; n = n.previousElementSibling) if (n.matches("rect")) { n.classList.add("pmark"); break; }
      continue;
    }
    const cell = e.closest("td, th");   // a table cell lights its whole row
    (e.closest("g.node") || e.closest("g.edgeLabel") || (e.closest("g.cluster-label") && e.closest("g.cluster")) || (cell && cell.closest("tr.rsv") ? null : cell && cell.closest(".simtab") ? cell.parentElement : cell) || e.closest("g") || e).classList?.add("pmark");
  }
  return hits.length;
}

function focusNodes(ids) {
  if (!TOPO) return;
  const ns = TOPO.nodes().filter(n => (ids || []).includes(n));
  TOPO.focus(ns);
  if (VIDEO) return;   // the video's topology never zooms: the nodes stay put
  if (!ns.length) { TOPO.fit({padding: 30, animate: 500, withMarks: true}); return; }
  TOPO.fit({ids: ns, padding: 50, animate: 500});
}

function finish(p) {
  p.caption("");
  playEvent("end");
  const bar = p.bar;
  $(".pstep", bar).textContent = "Played to the end";
  $(".ptog", bar).replaceWith(Object.assign(document.createElement("button"), {className: "primary preset", textContent: "↺ Reset and try it yourself",
    title: "Redeploy this lab unsolved and do it hands-on", onclick: async () => {
      stopPlay();
      try { await post(`/labs/${lab.id}/reset`, withProfile()); } catch (e) { return alert(e.message); }
      updateState();
    }}));
}

function stopPlay() {
  const p = player; if (!p) return;
  player = null; p.gen++; hush(p);
  document.removeEventListener("keydown", p.key);
  p.bar.remove();
  unzoom(); clearMarks(p);
  if (VIDEO) videoEnd();
  document.querySelectorAll(".playing-now").forEach(e => e.classList.remove("playing-now"));
  if (TOPO) { TOPO.focus([]); TOPO.fit({padding: 30, animate: 400, withMarks: true}); }
  stopShow();
}

$("#btnPlay").onclick = playLab;
