// =====================================================================================
// Step animations (WORKBOOK_ICD §6.1, "Steps"): a `show` card whose `simulate:` entries carry a
// `caption` plays one step at a time. Each step can send frames along the lab's links (a frame can be
// dropped, with a reason), set port chips at link ends, mark links down or blocked, and change the
// card's tables. Nothing here knows a protocol: RSTP, DHCP snooping and ARP inspection are all data.
//
// The first half is pure (no DOM, no cytoscape) so it runs under node for the unit tests; the second
// half draws on the topology and the card, and shares app.js's globals (cy, css, esc, show, …). A card
// with a `stage:` draws on its own small SVG topology instead (stage.js, through simSurface).
// =====================================================================================
const SIMSTEPS = (() => {
  // pdu.js reads a frame's protocol fields (`pdu:`); in the browser it's a global, under node a module
  const PDUN = typeof PDU !== "undefined" ? PDU : typeof require !== "undefined" ? require("./pdu.js") : null;
  const TONES = ["ok", "info", "warn", "bad", "muted"];
  const LINK_STATES = ["up", "down", "blocked", "none"];   // none: not drawn yet (an adjacency that has not formed)
  const isSteps = spec => Array.isArray(spec && spec.simulate) && spec.simulate.some(s => s && s.caption != null);
  const chip = v => v == null ? null : typeof v === "string" ? {text: v, tone: "info"} : {text: String(v.text ?? ""), tone: TONES.includes(v.tone) ? v.tone : "info"};
  const key = row => String(row[0]);
  const empty = () => ({ports: [], links: [], rows: {}, gone: {}, mark: [], pins: [], add: [], sent: [], runs: []});

  // The state before step 1: the start ports and links, and each table's first rows.
  // Scene cards (ICD §6.1 "Scenes", scene.js) add to the state: marks on items, named pins, hidden items,
  // the messages sent so far (a ladder keeps its history) and the terminal's commands so far.
  // A mark is a chip ("text", {text, tone}) or a bare tone ("ok"); in a table scene it is
  // {<table>: {<row key>: tone | {<column>: tone} | null}}, kept under "<table>\u0000<row key>".
  const markChip = v => v == null ? null : typeof v === "string" && TONES.includes(v) ? {text: "", tone: v} : chip(v);
  const nested = v => v && typeof v === "object" && !Array.isArray(v) && !("text" in v) && !("tone" in v);
  function marks(into, d, changed) {
    for (const [id, v] of Object.entries(d || {})) {
      if (nested(v)) for (const [row, t] of Object.entries(v)) {
        const key = `${id}\u0000${row}`;
        if (t == null) delete into[key]; else into[key] = t;
        if (changed) changed.push(key);
      } else {
        if (v == null) delete into[id]; else into[id] = markChip(v);
        if (changed) changed.push(id);
      }
    }
  }
  // every item a scene declares with hidden: true (lanes items, tree nodes), in one scene or a pair
  const hiddenOf = spec => [].concat(spec.scene || []).flatMap(sc => [...(sc && sc.items || []), ...(sc && sc.nodes || [])])
    .filter(it => it && it.hidden && it.id != null).map(it => String(it.id));
  function initial(spec) {
    const st = {ports: {}, links: {}, tables: {}, mark: {}, pins: {}, hidden: hiddenOf(spec), sent: [], runs: []};
    marks(st.mark, (spec.start || {}).mark);
    for (const [p, v] of Object.entries((spec.start || {}).pins || {})) if (v != null) st.pins[p] = String(v);
    for (const [end, v] of Object.entries((spec.start || {}).ports || {})) if (chip(v)) st.ports[end] = chip(v);
    for (const [end, v] of Object.entries((spec.start || {}).links || {})) if (v !== "up") st.links[end] = v;
    for (const [name, t] of Object.entries(spec.tables || {})) st.tables[name] = {columns: [...(t.columns || [])], rows: (t.rows || []).map(r => [...r])};
    return st;
  }
  // A terminal run: printed below the earlier ones, except a run with only hl: (no cmd, no out), which moves
  // the highlight on the last output shown and prints nothing (#1363). Two terminals: step.run is
  // {<id>: run}, each id handled on its own; changed.runs gets "<index>:<id>" for a re-highlighted one.
  const hlOnly = r => r && typeof r === "object" && r.hl != null && r.cmd == null && r.out == null;
  function applyRun(st, run, changed) {
    if (hlOnly(run)) {
      const i = st.runs.length - 1;
      if (i >= 0) { st.runs[i] = {...st.runs[i], hl: run.hl}; changed.runs.push(i); }
      return;
    }
    const pair = run && typeof run === "object" && run.cmd == null && run.out == null && run.hl == null;
    if (!pair) { changed.runs.push(st.runs.length); st.runs.push(run); return; }
    const fresh = {};
    for (const [id, r] of Object.entries(run)) {
      if (!hlOnly(r)) { fresh[id] = r; continue; }
      const i = st.runs.map(x => !!(x && x[id])).lastIndexOf(true);
      if (i >= 0) { st.runs[i] = {...st.runs[i], [id]: {...st.runs[i][id], hl: r.hl}}; changed.runs.push(`${i}:${id}`); }
    }
    if (Object.keys(fresh).length) { changed.runs.push(st.runs.length); st.runs.push(fresh); }
  }
  // Apply one step's changes. Returns the new state and what changed, so the UI can mark it.
  // `scene`: a scene card (scene.js) also keeps the messages sent so far (a ladder draws its history)
  function apply(prev, step, scene = false) {
    const st = {ports: {...prev.ports}, links: {...prev.links}, tables: {}, mark: {...prev.mark}, pins: {...prev.pins},
      hidden: [...prev.hidden], sent: [...prev.sent], runs: [...prev.runs]};
    const changed = empty();
    marks(st.mark, step.mark, changed.mark);
    for (const [p, v] of Object.entries(step.pins || {})) { if (v == null) delete st.pins[p]; else st.pins[p] = String(v); changed.pins.push(p); }
    for (const id of (step.add || []).map(String)) { st.hidden = st.hidden.filter(x => x !== id); changed.add.push(id); }
    for (const id of (step.del || []).map(String)) if (!st.hidden.includes(id)) st.hidden.push(id);
    if (scene) (step.send || []).forEach(f => { changed.sent.push(st.sent.length); st.sent.push(f); });
    if (step.run) applyRun(st, step.run, changed);
    for (const [n, t] of Object.entries(prev.tables)) st.tables[n] = {columns: t.columns, rows: t.rows.map(r => [...r])};
    for (const [end, v] of Object.entries(step.ports || {})) {
      const c = chip(v);
      if (c) st.ports[end] = c; else delete st.ports[end];
      changed.ports.push(end);
    }
    for (const [end, v] of Object.entries(step.links || {})) {
      if (v === "up") delete st.links[end]; else st.links[end] = v;
      changed.links.push(end);
    }
    for (const [name, ch] of Object.entries(step.tables || {})) {
      const t = st.tables[name]; if (!t) continue;
      const rows = changed.rows[name] = [], gone = changed.gone[name] = [];
      for (const k of (ch.del || []).map(String)) {
        const i = t.rows.findIndex(r => key(r) === k);
        if (i >= 0) gone.push(t.rows.splice(i, 1)[0]);
      }
      for (const r of ch.set || []) {
        const i = t.rows.findIndex(x => key(x) === key(r));
        if (i >= 0) t.rows[i] = [...r]; else t.rows.push([...r]);
        rows.push(key(r));
      }
    }
    return {state: st, changed};
  }
  // State after the first k steps (k = 0: the start), and what step k changed.
  function stateAt(spec, k) {
    let st = initial(spec), changed = empty();
    const steps = spec.simulate || [];
    for (let i = 0; i < Math.min(k, steps.length); i++) ({state: st, changed} = apply(st, steps[i] || {}, !!spec.scene));
    return {state: st, changed};
  }
  // A step's frames, normalised: path, label, colour, start (s), speed (ms per hop), drop reason, and
  // the protocol fields it carries (pdu: null or PDU.norm). `k` stretches the authored timings
  // (ANIM.k: the learner's animation speed).
  const frames = (step, k = 1) => (step.send || []).map(f => ({path: f.path || [f.from, f.to], label: f.label || "", color: f.color,
    at: (+f.at || 0) * k, speed: (+f.speed || 700) * k, drop: f.drop || null, pdu: PDUN ? PDUN.norm(f) : null, bad: Array.isArray(f.bad) ? f.bad.map(String) : []}));
  // The PDUs a step shows on the card: one per frame that carries one, with where it goes.
  // bad: the fields that are wrong (the one a failure lab is about), drawn in red
  const pdus = step => frames(step || {}).filter(f => f.pdu).map(f => ({n: f.pdu, label: f.label, note: `${f.path[0]} → ${f.path[f.path.length - 1]}`, bad: f.bad}));
  // How long a step's frames take, in ms: the last one's start plus its hops.
  const duration = (step, k = 1) => frames(step, k).reduce((m, f) => Math.max(m, f.at * 1000 + (f.path.length - 1) * f.speed), 0);
  return {TONES, LINK_STATES, isSteps, initial, apply, stateAt, frames, pdus, duration, empty, markChip};
})();
if (typeof module !== "undefined") module.exports = SIMSTEPS;

// The learner's animation speed (user, 2026-12-06: "slow down the animations on the topology"): one
// setting, kept in the browser, for every moving packet: show cards, their steps, stages and live
// traffic. 1× is the default and runs the authored timings twice as slow; 2× is the authored speed.
const ANIM = {
  choices: [0.5, 1, 2],
  get speed() { try { const v = +localStorage.getItem("pyite.animSpeed"); return this.choices.includes(v) ? v : 1; } catch { return 1; } },
  set speed(v) { try { localStorage.setItem("pyite.animSpeed", String(v)); } catch { /* private mode: this page only */ } },
  get k() { return 2 / this.speed; },                      // multiplies authored times (ms per hop, start, repeat)
  get read() { return Math.min(2, 0.5 + this.k / 2); },    // caption reading time: 1×, 1.5×, 2× (never 4×)
  menu: () => `<label class="animspeed" title="Animation speed (all cards and the topology)">Speed <select data-animspeed>${
    ANIM.choices.map(v => `<option value="${v}" ${v === ANIM.speed ? "selected" : ""}>${v}×</option>`).join("")}</select></label>`,
};
// Any card's Speed menu sets it for all of them (from the next packet on), and the others follow.
if (typeof document !== "undefined") document.addEventListener("change", e => {
  if (!e.target.matches || !e.target.matches("[data-animspeed]")) return;
  ANIM.speed = +e.target.value;
  document.querySelectorAll("[data-animspeed]").forEach(s => { s.value = String(ANIM.speed); });
});

// ---------------------------------------------------------------- drawing (browser only)
if (typeof window !== "undefined") {
  var simGraphStyle = s => [   // eslint-disable-line no-var -- app.js's graphStyle() reads it
    {selector: "edge.link.simdown", style: {"line-color": css("--bad"), "line-style": "dashed", "line-dash-pattern": [6, 5]}},
    {selector: "edge.link.simnone", style: {"opacity": 0.08}},
    {selector: "edge.link.simblock", style: {"line-color": css("--warn"), "line-style": "dotted", "width": 3 * s}},
    {selector: "node.simchip", style: {"shape": "round-rectangle", "width": "label", "height": "label", "padding": 3 * s,
      "label": "data(label)", "font-size": 8.5 * s, "font-weight": 700, "color": "#fff", "text-valign": "center", "text-halign": "center",
      "text-margin-y": 0, "text-background-opacity": 0, "background-color": css("--accent"), "border-width": 0, "events": "no", "z-index": 70}},
    {selector: "node.simchip.ok", style: {"background-color": css("--ok")}},
    {selector: "node.simchip.warn", style: {"background-color": css("--warn")}},
    {selector: "node.simchip.bad", style: {"background-color": css("--bad")}},
    {selector: "node.simchip.muted", style: {"background-color": css("--muted")}},
    {selector: "node.simchip.flash", style: {"border-width": 3 * s, "border-color": css("--ink"), "underlay-color": css("--warn"), "underlay-opacity": 0.35, "underlay-padding": 6 * s}},
    ...(typeof pduGraphStyle === "function" ? pduGraphStyle(s) : []),   // tags under moving packets (pdu.js)
    {selector: "node.simdrop", style: {"shape": "ellipse", "width": 16 * s, "height": 16 * s, "background-color": css("--bad"),
      "label": "data(label)", "font-size": 10 * s, "font-weight": 700, "color": css("--bad"), "text-valign": "top", "text-margin-y": -3 * s,
      "text-background-color": css("--graph-bg"), "text-background-opacity": 0.9, "text-background-padding": 1, "events": "no", "z-index": 99}},
    {selector: "node.simdrop.below", style: {"text-valign": "bottom", "text-margin-y": 3 * s}},   // placeAll: its reason under the dot
  ];
}

// The link a "<node>:<interface>" end belongs to, and which side of it.
function simLinkOf(end) {
  const [node, ifname] = String(end).split(":");
  const l = lab.links.find(x => (x.a === node && x.a_if === ifname) || (x.b === node && x.b_if === ifname));
  return l ? {l, node} : null;
}
// Draw a state on the topology: port chips and link styles. `changed` ports flash. Where each chip
// goes is app.js's placement pass (placeAll): on its link near its node, clear of the other labels.
function simDrawState(st, changed) {
  if (!cy) return;
  cy.remove(".simchip");
  cy.edges(".link").removeClass("simdown simblock simnone");
  for (const [end, c] of Object.entries(st.ports)) {
    const m = simLinkOf(end); if (!m) continue;
    const other = m.l.a === m.node ? m.l.b : m.l.a;
    const n = cy.add({group: "nodes", data: {id: "simchip:" + end, label: c.text, end: m.node, other, link: m.l.id}, classes: `simchip ${c.tone}`});
    if (changed && changed.ports.includes(end)) { n.addClass("flash"); if (!SIM_FIXED()) simTimer(() => n.removed() || n.removeClass("flash"), 1500); }   // video: lit for the whole step
  }
  for (const [end, v] of Object.entries(st.links)) {
    const m = simLinkOf(end); if (m) cy.getElementById(m.l.id).addClass(v === "down" ? "simdown" : v === "none" ? "simnone" : "simblock");
  }
  if (typeof placeAll === "function") placeAll();
}
function simTimer(fn, ms) { if (show && show.sim) show.sim.timers.push(setTimeout(fn, ms)); }
// One frame along a path. A dropped frame stops just short of its last node and leaves a red ✕
// with the reason, which stays until the step changes.
function simFrame(f) {
  if (!cy || f.path.length < 2 || f.path.some(n => cy.getElementById(n).empty())) return;
  const id = "pkt" + (pktSeq++), pos = n => ({...cy.getElementById(n).position()});
  cy.add({group: "nodes", classes: "pkt", data: {id, label: f.label, color: f.color || css("--flow")}, position: pos(f.path[0])});
  const dot = cy.getElementById(id), edges = [];
  if (f.pdu && typeof pduAttachTag === "function") pduAttachTag(dot, PDU.tagText(f.pdu));
  for (let i = 1; i < f.path.length; i++) {
    const e = cy.edges(".link").filter(x => [x.source().id(), x.target().id()].sort().join() === [f.path[i - 1], f.path[i]].sort().join())[0];
    if (e) { e.addClass("path"); edges.push(e); }
  }
  let hop = 1;
  const step = () => {
    if (!cy || dot.removed()) return;
    if (hop >= f.path.length) { simTimer(() => { cy.remove(dot); edges.forEach(e => e.removeClass("path")); }, 250); return; }
    const last = hop === f.path.length - 1;
    let to = pos(f.path[hop]), t = 0;
    if (last && f.drop) {   // stop just outside the port chip at the receiving end, so both stay readable
      const a = pos(f.path[hop - 1]), d = Math.hypot(a.x - to.x, a.y - to.y) || 1;
      t = Math.min(0.65, Math.min(0.42, 62 * S() / d) + 34 * S() / d);
      to = {x: to.x + (a.x - to.x) * t, y: to.y + (a.y - to.y) * t};
    }
    dot.scratch("_hop", {a: {...dot.position()}, b: {...to}});   // placeMoving (app.js) plans the label for this hop
    dot.animate({position: to}, {duration: f.speed, easing: "ease-in-out-sine", complete: () => {
      if (last && f.drop) {
        cy.remove(dot); edges.forEach(e => e.removeClass("path"));
        // where it stopped (placeAll slides the mark back along the link if it would cover another label);
        // the same frame dropped twice at the same port is one mark with a count, not two marks on each other
        const from = f.path[hop - 1], at = f.path[hop];
        const same = cy.nodes(".simdrop").filter(x => x.data("why") === f.drop && x.data("from") === from && x.data("to") === at);
        if (same.nonempty()) { const n = same[0].data("n") + 1; same[0].data({n, label: `✕ ${f.drop} ×${n}`}); }
        else cy.add({group: "nodes", classes: "simdrop", data: {id: "simdrop" + (pktSeq++), label: `✕ ${f.drop}`, why: f.drop, n: 1, from, to: at, t}, position: to});
        if (typeof placeAll === "function") placeAll();
        return;
      }
      hop++; step();
    }});
  };
  step();
}

// The card's step area: controls, "step k of n", the caption and the tables.
// In Play's video mode a card keeps one size through its steps (user, 2026-12-20): every table holds
// every row it will ever show (rows not there yet are kept invisible, so nothing inserts and pushes),
// and the caption and the packet fields keep the height of their largest step (simReserve).
const SIM_FIXED = () => document.body.classList.contains("video");
function simAllRows(sim, name) {   // every row the table shows at any step, in the order they first appear
  if (!sim.allRows) sim.allRows = {};
  if (!sim.allRows[name]) {
    const seen = new Map();
    for (let k = 0; k <= sim.spec.simulate.length; k++)
      for (const r of (SIMSTEPS.stateAt(sim.spec, k).state.tables[name] || {rows: []}).rows) seen.set(String(r[0]), r);
    sim.allRows[name] = [...seen.values()];
  }
  return sim.allRows[name];
}
function simCardHtml(sim) {
  const n = sim.spec.simulate.length, k = sim.k, st = sim.shown, fixed = SIM_FIXED(), rsv = sim.reserve || {};
  const own = typeof SCENE !== "undefined" ? SCENE.ownTables(sim.spec) : [];   // tables a table scene draws as its picture
  const tables = Object.entries(st.state.tables).filter(([name]) => !own.includes(name)).map(([name, t]) => {
    const marks = st.changed.rows[name] || [], gone = st.changed.gone[name] || [];
    const row = (r, cls) => `<tr class="${cls}">${t.columns.map((_, i) => `<td>${esc(r[i] ?? "")}</td>`).join("")}</tr>`;
    let body = t.rows.map(r => row(r, marks.includes(String(r[0])) ? "chg" : "")).join("") + gone.map(r => row(r, "gone")).join("");
    if (fixed) {   // the rows in their final places; the ones not shown yet (or any more) are invisible
      const now = new Map(t.rows.map(r => [String(r[0]), r])), went = new Map(gone.map(r => [String(r[0]), r]));
      body = simAllRows(sim, name).map(r => { const key = String(r[0]);   // a removed row shows as it was removed, not its key's last value (#1377)
        return now.has(key) ? row(now.get(key), marks.includes(key) ? "chg" : "") : went.has(key) ? row(went.get(key), "gone") : row(r, "rsv"); }).join("");
    }
    return `<div class="simtab"><div class="muted">${esc(name)}</div><table class="hops"><tr>${t.columns.map(c => `<th>${esc(c)}</th>`).join("")}</tr>
      ${body || `<tr><td colspan="${t.columns.length}" class="muted">(empty)</td></tr>`}</table></div>`;
  }).join("");
  return `<div class="simbar">
      <button data-sim="first" aria-label="Back to step 1" data-tip ${k <= 1 ? "disabled" : ""}>|◀</button>
      <button data-sim="prev" aria-label="Previous step" data-tip ${k <= 1 ? "disabled" : ""}>◀</button>
      <button data-sim="play" title="${sim.playing ? "Pause" : "Play the rest"}">${sim.playing ? "⏸ Pause" : k >= n ? "↻ Replay" : "▶ Play"}</button>
      <button data-sim="next" aria-label="Next step" data-tip ${k >= n ? "disabled" : ""}>▶|</button>
      <span class="simpos">step ${k} of ${n}</span>${ANIM.menu()}</div>
    <div class="simcap"${rsv.cap ? ` style="min-height:${rsv.cap}px"` : ""}>${esc(k ? sim.spec.simulate[k - 1].caption : fixed ? "" : sim.spec.text || "")}</div>${simPduHtml(sim, k, fixed, rsv)}${tables}`;
}
function simPduHtml(sim, k, fixed, rsv) {   // the step's packets; in video mode they open once they've arrived
  const items = k && !sim.still && typeof pduStepHtml === "function" ? SIMSTEPS.pdus(sim.spec.simulate[k - 1]) : [];
  const h = rsv.pdu ? ` style="min-height:${rsv.pdu}px"` : "";
  if (!items.length) return fixed && rsv.pdu ? `<div class="pdubox rsv"${h}></div>` : "";
  const html = pduStepHtml(items, sim.pduTab || 0);
  return fixed ? html.replace(/^<div class="pdubox/, `<div${h} class="pdubox${sim.settled ? " open" : " pending"}`) : html;
}
// Video mode: measure every step offstage and keep the largest caption and packet area (no reflow).
function simReserve(sim) {
  const box = sim.card.querySelector(".simsteps"); if (!box || !SIM_FIXED()) return;
  const probe = box.cloneNode(false); probe.hidden = false;
  Object.assign(probe.style, {position: "absolute", visibility: "hidden", left: "0", top: "0", boxSizing: "border-box", width: box.offsetWidth + "px"});   // layout pixels: the video card may be scaled
  box.parentNode.appendChild(probe);
  const rsv = {cap: 0, pdu: 0, all: 0}; sim.reserve = null;
  for (let k = 0; k <= sim.spec.simulate.length; k++) {
    probe.innerHTML = simCardHtml({...sim, k, settled: true, shown: SIMSTEPS.stateAt(sim.spec, k)});
    rsv.cap = Math.max(rsv.cap, probe.querySelector(".simcap")?.offsetHeight || 0);
    rsv.pdu = Math.max(rsv.pdu, probe.querySelector(".pdubox")?.offsetHeight || 0);
  }
  sim.reserve = {cap: Math.ceil(rsv.cap), pdu: Math.ceil(rsv.pdu)};
  for (let k = 0; k <= sim.spec.simulate.length; k++) {   // then the whole box, with those reserves in place
    probe.innerHTML = simCardHtml({...sim, k, settled: true, shown: SIMSTEPS.stateAt(sim.spec, k)});
    rsv.all = Math.max(rsv.all, probe.offsetHeight);
  }
  probe.remove();
  box.style.minHeight = Math.ceil(rsv.all) + "px";
  simRender(sim);
}
function simRender(sim) {
  const box = sim.card.querySelector(".simsteps"); if (!box) return;
  box.hidden = false;
  box.innerHTML = simCardHtml(sim);
  if (typeof playRedrawn === "function") playRedrawn();   // Play's marks light the fresh copy
  box.querySelectorAll("[data-pdutab]").forEach(b => b.onclick = () => { sim.pduTab = +b.dataset.pdutab; simRender(sim); });
  box.querySelectorAll("[data-sim]").forEach(b => b.onclick = () => {
    const n = sim.spec.simulate.length, a = b.dataset.sim;
    if (a === "first") simGo(sim, 1, false);
    else if (a === "prev") simGo(sim, sim.k - 1, false);
    else if (a === "next") simGo(sim, sim.k + 1, false);
    else if (sim.playing) { sim.playing = false; simRender(sim); }
    else simGo(sim, sim.k >= n ? 1 : sim.k + (sim.settled ? 1 : 0), true);
  });
}
// Where a card's steps are drawn: the lab topology (cytoscape), or the card's own stage (stage.js).
const SIM_ON_TOPOLOGY = {
  draw: (sim, st, changed) => simDrawState(st, changed),
  frame: (sim, f) => simFrame(f),
  clear: () => { if (cy) { cy.remove(".pkt, .pkttag, .simdrop"); cy.edges(".link").removeClass("path"); } },
  stop: () => { if (cy) { cy.remove(".simchip"); cy.edges(".link").removeClass("simdown simblock simnone"); if (typeof placeAll === "function") placeAll(); } },
};
const simSurface = sim => sim.surface || SIM_ON_TOPOLOGY;
function simClear(sim) {
  sim.timers.forEach(clearTimeout); sim.timers.length = 0;
  simSurface(sim).clear(sim);
}
// Go to step k: show the state before it, play its frames, then apply its changes (marked). When
// playing, move on after the learner has had time to read the caption.
function simGo(sim, k, playing, still = false) {
  const steps = sim.spec.simulate, n = steps.length;
  k = Math.max(playing ? 1 : 0, Math.min(n, k));   // 0: the start state, before step 1 (Play's card: key)
  simClear(sim);
  sim.k = k; sim.playing = playing; sim.settled = false; sim.pduTab = 0; sim.still = still;
  const before = SIMSTEPS.stateAt(sim.spec, k - 1), after = SIMSTEPS.stateAt(sim.spec, k);
  if (still) {   // Play's card: {still: N}: step N's result at once, nothing lit, no packets
    const none = SIMSTEPS.empty();
    sim.shown = {state: after.state, changed: none}; sim.settled = true;
    simSurface(sim).draw(sim, after.state, none); simRender(sim); return;
  }
  sim.shown = {state: before.state, changed: SIMSTEPS.empty()};
  simSurface(sim).draw(sim, before.state, null);
  simRender(sim);
  if (!k) { sim.shown = {...before, changed: {ports: [], links: [], rows: {}, gone: {}}}; sim.settled = true; simRender(sim); return; }
  SIMSTEPS.frames(steps[k - 1], ANIM.k).forEach(f => sim.timers.push(setTimeout(() => simSurface(sim).frame(sim, f), f.at * 1000)));
  const settle = () => {
    sim.shown = after; sim.settled = true;
    simSurface(sim).draw(sim, after.state, after.changed);
    if (k >= n) { sim.playing = false; sim.resolve(); }
    simRender(sim);
    if (sim.playing) sim.timers.push(setTimeout(() => sim.playing && simGo(sim, k + 1, true), Math.max(2500, 45 * steps[k - 1].caption.length) * ANIM.read));
  };
  const d = SIMSTEPS.duration(steps[k - 1], ANIM.k);
  if (d) sim.timers.push(setTimeout(settle, d + 350)); else settle();
}
// Start a step card (▶ Simulate, Open large, Play lab). It plays straight through: one press, not
// Simulate then Play (user, Dec 6); Pause and the step buttons are there to stop and step. Returns a
// promise that resolves when the last step has played, so Play lab can wait for it.
function simStart(card, spec, opts = {}) {
  beginShow(card, spec.scene ? "simulated" : "simulated — not real packets");
  const sim = show.sim = {card, spec, k: 0, timers: [], playing: false};
  if (spec.stage && typeof STAGEDRAW !== "undefined" && STAGEDRAW) sim.surface = STAGEDRAW.surface(card, spec);   // a stage card draws on itself
  else if (spec.scene && typeof SCENEDRAW !== "undefined" && SCENEDRAW) sim.surface = SCENEDRAW.surface(card, spec);   // so does a scene (scene.js)
  const done = new Promise(r => sim.resolve = r);
  simGo(sim, 1, opts.auto !== false);
  return done;
}
// Called by stopShow(): take everything the card drew off the topology and fold the card up.
function simStop(sim) {
  simClear(sim);
  simSurface(sim).stop(sim);
  const box = sim.card.querySelector(".simsteps"); if (box) { box.hidden = true; box.innerHTML = ""; box.style.minHeight = ""; }
  if (sim.resolve) sim.resolve();
}
