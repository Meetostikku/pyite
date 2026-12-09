// =====================================================================================
// Play lab (ICD §6.5, ROADMAP "Played lessons"): walk the workbook aloud with captions, highlight the
// paragraph and the nodes in play, and drive the real lab: apply each task's solution, run the
// checks, fire the show cards. Ends with "Reset and try it yourself".
//
// Steps come from ```play blocks when a lab has them; otherwise they're built from the workbook:
// one step per section, and a "**Task N.**" paragraph starts a step that applies solution task N
// and runs the checks. Shares app.js's globals (lab, cy, $, post, openPanel, …).
// =====================================================================================
const PLAY_SKIP = /^(Reference|Verify|Before you start)\b/i;
const PLAY_READ = "p, li, blockquote, h2, h3, h4, summary";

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
  const kids = [...md.children].filter(e => !e.classList.contains("wbnext"));

  // Hand-written ```play blocks: each one closes the stretch of workbook before it.
  if (kids.some(e => e.classList.contains("playstep"))) {
    const steps = []; let seg = [];
    for (const el of kids) {
      if (!el.classList.contains("playstep")) { seg.push(el); continue; }
      let spec = {}; try { spec = jsyaml.load(el.dataset.src) || {}; } catch {}
      const after = el => { for (let n = el.nextElementSibling; n && !n.classList.contains("playstep"); n = n.nextElementSibling) {
        if (spec.show === "next" && n.classList.contains("show")) return n;
        const cb = n.classList.contains("codeblock") ? n : n.querySelector?.(".codeblock");
        if (spec.run === "next" && cb) return cb; } return null; };
      const text = spoken(seg);
      steps.push({els: seg, title: headingOf(seg), say: spec.say || text, focus: spec.focus || focusOf(text),
        show: spec.show === "next" ? after(el) : null, run: spec.run === "next" ? after(el) : null, test: spec.test,
        solve: spec.solve, link: spec.link, check: !!spec.check, wait: spec.wait});
      seg = [];
    }
    return steps.filter(s => s.say || s.solve || s.show || s.run);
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
const sentences = text => (text.match(/[^.!?]+[.!?]+["')\]]*\s*|[^.!?]+$/g) || []).map(s => s.trim()).filter(Boolean);
// What the voice says, where the caption text would be read wrongly: MAC addresses as clock times,
// IP addresses as decimals, interface names as words. Captions keep the original text.
const spell = d => d.split("").join(" ");
function sayable(t) {
  return t
    .replace(/\b(the\s+)?(?:[0-9a-f]{2}:){5}([0-9a-f]{2})\b/gi, (m, the, last) => `${the || "the "}MAC address ending in ${spell(last)}`)
    .replace(/(\bthe\s+)?…:([0-9a-f]{2})\b/gi, (m, the, last) => `${the || ""}address ending in ${spell(last)}`)
    .replace(/\b([0-9a-f]{0,4}(?::[0-9a-f]{0,4}){2,7})(\/\d+)?/gi, (m, a, len) => !a.includes("::") && a.split(":").length < 3 ? m
      : a.replace(/::/g, " double colon ").replace(/:/g, " colon ") + (len ? ` slash ${len.slice(1)}` : ""))   // IPv6
    .replace(/\b(\d{1,3}(?:\.\d{1,3}){3})(\/\d+)?\b/g, (m, ip, len) => ip.split(".").join(" dot ") + (len ? ` slash ${len.slice(1)}` : ""))
    .replace(/(^|\s)\.(\d{1,3})\b/g, "$1dot $2")                             // ".13" shorthand
    .replace(/\b(eth|ge|xe|et)-?(\d+(?:[/-]\d+)*)\b/gi, (m, kind, n) => `${kind} ${n.replace(/[/-]/g, " ")}`)
    .replace(/§\s?/g, "section ")
    .replace(/\b(\d{1,2}):(\d{2})\b/g, "$1 colon $2");                          // anything else with a colon isn't a time
}
function speak(text, p) {
  // Resolves when the sentence has been read (or its caption shown long enough, when muted).
  return new Promise(done => {
    const rate = p.speed;
    if (!p.voice || !window.speechSynthesis) {
      const ms = Math.max(1400, text.split(/\s+/).length * 60000 / (190 * rate));
      p.timer = setTimeout(done, ms); return;
    }
    const u = new SpeechSynthesisUtterance(sayable(text));
    u.rate = rate; u.lang = "en-US";
    const v = speechSynthesis.getVoices().find(v => /^en(-|_)/.test(v.lang) && v.localService) || null;
    if (v) u.voice = v;
    u.onend = u.onerror = () => done();
    speechSynthesis.speak(u);
  });
}
function hush(p) { clearTimeout(p.timer); if (window.speechSynthesis) speechSynthesis.cancel(); }

// ---------------------------------------------------------------- the bar
async function playLab() {
  if (player) return;
  if (!panel("workbook")) openPanel("workbook", "workbook", "Workbook", {});
  if (!panel("topology")) openPanel("topology", "topology", "Topology", {}, "workbook");
  await new Promise(r => setTimeout(r, 300));
  const md = $(".panel.md");
  if (!md) return alert("Open the Workbook first.");
  const steps = playSteps(md);
  if (!steps.length) return alert("This lab has nothing to play.");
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
  const p = player = {steps, i: 0, playing: true, voice: true, speed: 1, cc: true, bar, gen: 0, timer: 0, done: new Set()};
  const cap = $(".pcap", bar);
  const caption = t => { cap.textContent = t; cap.hidden = !p.cc || !t; };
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

  // Play drives the real lab: start it unsolved if it isn't running.
  if (!lab.running) {
    const others = await othersChoice(lab); if (!others) return stopPlay();
    caption("Starting the lab… this takes a minute or two.");
    try { await post(`/labs/${lab.id}/start`, withProfile({others})); } catch (e) { alert(e.message); return stopPlay(); }
    for (let k = 0; k < 200 && player === p; k++) { await updateState(); if (lab.running) break; await new Promise(r => setTimeout(r, 3000)); }
    if (player !== p) return;
    if (!lab.running) { caption("The lab didn't start. Check the status at the top."); return; }
  }
  p.ready = true;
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
    for (let k = p.sent || 0; k < parts.length && live(); k++) {
      p.sent = k; p.caption(parts[k]);
      await speak(parts[k], p);
    }
    if (!live()) return;
    p.caption(s.solve ? `Applying task ${s.solve}'s solution and running the checks…` : "");
    await acting;
    if (!live()) return;
    await new Promise(r => p.timer = setTimeout(r, (s.wait ?? (s.show ? 4 : 0.8)) * 1000 / p.speed));
    if (!live()) return;
    p.sent = 0;
    if (p.i === p.steps.length - 1) return finish(p);
    p.i++;
  }
}
function mark2(p) {   // show step p.i: bar, highlighted paragraphs, scroll, topology focus
  const bar = p.bar, steps = p.steps;
  $(".pstep", bar).textContent = `step ${p.i + 1} / ${steps.length}${steps[p.i].title ? " · " + steps[p.i].title : ""}`;
  $(".pscrub", bar).value = p.i + 1;
  document.querySelectorAll(".playing-now").forEach(e => e.classList.remove("playing-now"));
  steps[p.i].els.forEach(e => e.classList.add("playing-now"));
  const first = steps[p.i].els.find(e => e.offsetParent); if (first) first.scrollIntoView({block: "start", behavior: "smooth"});
  focusNodes(steps[p.i].focus);
}

// A step's actions, in ICD §6.5 order, started as the narration begins.
async function playAct(s, p) {  // not "act": scripts share one global scope, and app.js owns act()
  try {
    if (s.show) {
      const spec = SHOW_SPECS[+s.show.dataset.show] || {};
      if (spec.live && lab.running) showLive(s.show, spec);
      else await showSim(s.show, spec, {auto: true});   // a step card plays through and is waited for
    }
    if (s.run) {
      const node = s.run.dataset.pin || s.run.dataset.node;
      const kind = (lab.nodes.find(n => n.id === node) || {}).kind;
      const mode = ["bash", "sh"].includes(s.run.dataset.lang) && kind !== "host" ? "shell" : "cli";
      openTerm(node, mode);
      const key = `${node}:${mode}`;
      for (let i = 0; i < 60 && !terms[key]; i++) await new Promise(r => setTimeout(r, 50));
      if (terms[key]) { await terms[key].paste($("code", s.run).textContent.replace(/\n$/, "")); terms[key].term.input("\r"); }
    }
    if (s.test) {
      openPanel("tests", "tests", "Tests", {}, ...WORK);
      await new Promise(r => setTimeout(r, 300));
      const t = [...document.querySelectorAll(".tests .test")].find(d => $("b", d)?.textContent.trim() === s.test);
      if (t) $("button", t).click();
    }
    if (s.solve) await post(`/labs/${lab.id}/solve`, withProfile({task: s.solve}));
    if (s.link) await post(`/labs/${lab.id}/link`, {link: s.link.link, up: !!s.link.up});
    if (s.check) {
      openPanel("checks", "checks", "Checks", {}, ...WORK);
      await new Promise(r => setTimeout(r, 300));
      const go = [...document.querySelectorAll("button.go")].find(b => /^Run (checks|again)$/.test(b.textContent.trim()));
      if (go) go.click();
      await new Promise(r => setTimeout(r, 2500));
    }
  } catch (e) { p.caption(`That step failed: ${e.message}`); await new Promise(r => setTimeout(r, 3000)); }
}

function focusNodes(ids) {
  if (!cy) return;
  cy.nodes().removeClass("playfocus");
  const ns = cy.nodes().filter(n => (ids || []).includes(n.id()));
  if (!ns.length) { cy.animate({fit: {eles: cy.nodes().not(".pkt, .peerchip"), padding: 30}}, {duration: 500}); return; }
  ns.addClass("playfocus");
  cy.animate({fit: {eles: ns.closedNeighborhood("node"), padding: 50}}, {duration: 500});
}

function finish(p) {
  p.caption("");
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
  document.querySelectorAll(".playing-now").forEach(e => e.classList.remove("playing-now"));
  if (cy) { cy.nodes().removeClass("playfocus"); cy.animate({fit: {eles: cy.nodes().not(".pkt, .peerchip"), padding: 30}}, {duration: 400}); }
  stopShow();
}

$("#btnPlay").onclick = playLab;
