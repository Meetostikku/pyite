// =====================================================================================
// Step animations (WORKBOOK_ICD §6.1, "Steps"): a `show` card whose `simulate:` entries carry a
// `caption` plays one step at a time. Each step can send frames along the lab's links (a frame can be
// dropped, with a reason), set port chips at link ends, mark links down or blocked, and change the
// card's tables. Nothing here knows a protocol: RSTP, DHCP snooping and ARP inspection are all data.
//
// The first half is pure (no DOM, no cytoscape) so it runs under node for the unit tests; the second
// half draws on the topology and the card, and shares app.js's globals (cy, css, esc, show, …).
// =====================================================================================
const SIMSTEPS = (() => {
  const TONES = ["ok", "info", "warn", "bad", "muted"];
  const LINK_STATES = ["up", "down", "blocked"];
  const isSteps = spec => Array.isArray(spec && spec.simulate) && spec.simulate.some(s => s && s.caption != null);
  const chip = v => v == null ? null : typeof v === "string" ? {text: v, tone: "info"} : {text: String(v.text ?? ""), tone: TONES.includes(v.tone) ? v.tone : "info"};
  const key = row => String(row[0]);

  // The state before step 1: the start ports and links, and each table's first rows.
  function initial(spec) {
    const st = {ports: {}, links: {}, tables: {}};
    for (const [end, v] of Object.entries((spec.start || {}).ports || {})) if (chip(v)) st.ports[end] = chip(v);
    for (const [end, v] of Object.entries((spec.start || {}).links || {})) if (v !== "up") st.links[end] = v;
    for (const [name, t] of Object.entries(spec.tables || {})) st.tables[name] = {columns: [...(t.columns || [])], rows: (t.rows || []).map(r => [...r])};
    return st;
  }
  // Apply one step's changes. Returns the new state and what changed, so the UI can mark it.
  function apply(prev, step) {
    const st = {ports: {...prev.ports}, links: {...prev.links}, tables: {}};
    const changed = {ports: [], links: [], rows: {}, gone: {}};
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
    let st = initial(spec), changed = {ports: [], links: [], rows: {}, gone: {}};
    const steps = spec.simulate || [];
    for (let i = 0; i < Math.min(k, steps.length); i++) ({state: st, changed} = apply(st, steps[i] || {}));
    return {state: st, changed};
  }
  // A step's frames, normalised: path, label, colour, start (s), speed (ms per hop), drop reason.
  const frames = step => (step.send || []).map(f => ({path: f.path || [f.from, f.to], label: f.label || "", color: f.color,
    at: +f.at || 0, speed: +f.speed || 700, drop: f.drop || null}));
  // How long a step's frames take, in ms: the last one's start plus its hops.
  const duration = step => frames(step).reduce((m, f) => Math.max(m, f.at * 1000 + (f.path.length - 1) * f.speed), 0);
  return {TONES, LINK_STATES, isSteps, initial, apply, stateAt, frames, duration};
})();
if (typeof module !== "undefined") module.exports = SIMSTEPS;

// ---------------------------------------------------------------- drawing (browser only)
if (typeof window !== "undefined") {
  var simGraphStyle = s => [   // eslint-disable-line no-var -- app.js's graphStyle() reads it
    {selector: "edge.link.simdown", style: {"line-color": css("--bad"), "line-style": "dashed", "line-dash-pattern": [6, 5]}},
    {selector: "edge.link.simblock", style: {"line-color": css("--warn"), "line-style": "dotted", "width": 3 * s}},
    {selector: "node.simchip", style: {"shape": "round-rectangle", "width": "label", "height": "label", "padding": 3 * s,
      "label": "data(label)", "font-size": 8.5 * s, "font-weight": 700, "color": "#fff", "text-valign": "center", "text-halign": "center",
      "background-color": css("--accent"), "border-width": 0, "events": "no", "z-index": 70}},
    {selector: "node.simchip.ok", style: {"background-color": css("--ok")}},
    {selector: "node.simchip.warn", style: {"background-color": css("--warn")}},
    {selector: "node.simchip.bad", style: {"background-color": css("--bad")}},
    {selector: "node.simchip.muted", style: {"background-color": css("--muted")}},
    {selector: "node.simchip.flash", style: {"border-width": 3 * s, "border-color": css("--ink"), "underlay-color": css("--warn"), "underlay-opacity": 0.35, "underlay-padding": 6 * s}},
    {selector: "node.simdrop", style: {"shape": "ellipse", "width": 16 * s, "height": 16 * s, "background-color": css("--bad"),
      "label": "data(label)", "font-size": 10 * s, "font-weight": 700, "color": css("--bad"), "text-valign": "top", "text-margin-y": -3 * s,
      "text-background-color": css("--graph-bg"), "text-background-opacity": 0.9, "text-background-padding": 1, "events": "no", "z-index": 99}},
  ];
}

// The link a "<node>:<interface>" end belongs to, and which side of it.
function simLinkOf(end) {
  const [node, ifname] = String(end).split(":");
  const l = lab.links.find(x => (x.a === node && x.a_if === ifname) || (x.b === node && x.b_if === ifname));
  return l ? {l, node} : null;
}
function simPlaceChips() {
  if (!cy) return;
  cy.nodes(".simchip").forEach(n => {
    const me = cy.getElementById(n.data("end")), other = cy.getElementById(n.data("other"));
    if (!me.length || !other.length) return;
    const p = me.position(), q = other.position(), d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
    const t = Math.min(0.42, 62 * S() / d);
    n.position({x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t});
  });
}
// Draw a state on the topology: port chips and link styles. `changed` ports flash.
function simDrawState(st, changed) {
  if (!cy) return;
  if (cy.scratch("_simHooked") !== true) {
    cy.scratch("_simHooked", true);
    cy.on("position", "node", e => { if (!e.target.is(".simchip, .simdrop, .pkt, .peerchip")) simPlaceChips(); });
  }
  cy.remove(".simchip");
  cy.edges(".link").removeClass("simdown simblock");
  for (const [end, c] of Object.entries(st.ports)) {
    const m = simLinkOf(end); if (!m) continue;
    const other = m.l.a === m.node ? m.l.b : m.l.a;
    const n = cy.add({group: "nodes", data: {id: "simchip:" + end, label: c.text, end: m.node, other}, classes: `simchip ${c.tone}`});
    if (changed && changed.ports.includes(end)) { n.addClass("flash"); simTimer(() => n.removed() || n.removeClass("flash"), 1500); }
  }
  for (const [end, v] of Object.entries(st.links)) {
    const m = simLinkOf(end); if (m) cy.getElementById(m.l.id).addClass(v === "down" ? "simdown" : "simblock");
  }
  simPlaceChips();
}
function simTimer(fn, ms) { if (show && show.sim) show.sim.timers.push(setTimeout(fn, ms)); }
// One frame along a path. A dropped frame stops just short of its last node and leaves a red ✕
// with the reason, which stays until the step changes.
function simFrame(f) {
  if (!cy || f.path.length < 2 || f.path.some(n => cy.getElementById(n).empty())) return;
  const id = "pkt" + (pktSeq++), pos = n => ({...cy.getElementById(n).position()});
  cy.add({group: "nodes", classes: "pkt", data: {id, label: f.label, color: f.color || css("--flow")}, position: pos(f.path[0])});
  const dot = cy.getElementById(id), edges = [];
  for (let i = 1; i < f.path.length; i++) {
    const e = cy.edges(".link").filter(x => [x.source().id(), x.target().id()].sort().join() === [f.path[i - 1], f.path[i]].sort().join())[0];
    if (e) { e.addClass("path"); edges.push(e); }
  }
  let hop = 1;
  const step = () => {
    if (!cy || dot.removed()) return;
    if (hop >= f.path.length) { simTimer(() => { cy.remove(dot); edges.forEach(e => e.removeClass("path")); }, 250); return; }
    const last = hop === f.path.length - 1;
    let to = pos(f.path[hop]);
    if (last && f.drop) {   // stop just outside the port chip at the receiving end, so both stay readable
      const a = pos(f.path[hop - 1]), d = Math.hypot(a.x - to.x, a.y - to.y) || 1;
      const t = Math.min(0.65, Math.min(0.42, 62 * S() / d) + 34 * S() / d);
      to = {x: to.x + (a.x - to.x) * t, y: to.y + (a.y - to.y) * t};
    }
    dot.animate({position: to}, {duration: f.speed, easing: "ease-in-out-sine", complete: () => {
      if (last && f.drop) {
        cy.remove(dot); edges.forEach(e => e.removeClass("path"));
        cy.add({group: "nodes", classes: "simdrop", data: {id: "simdrop" + (pktSeq++), label: `✕ ${f.drop}`}, position: to});
        return;
      }
      hop++; step();
    }});
  };
  step();
}

// The card's step area: controls, "step k of n", the caption and the tables.
function simCardHtml(sim) {
  const n = sim.spec.simulate.length, k = sim.k, st = sim.shown;
  const tables = Object.entries(st.state.tables).map(([name, t]) => {
    const marks = st.changed.rows[name] || [], gone = st.changed.gone[name] || [];
    const row = (r, cls) => `<tr class="${cls}">${t.columns.map((_, i) => `<td>${esc(r[i] ?? "")}</td>`).join("")}</tr>`;
    const body = t.rows.map(r => row(r, marks.includes(String(r[0])) ? "chg" : "")).join("") + gone.map(r => row(r, "gone")).join("");
    return `<div class="simtab"><div class="muted">${esc(name)}</div><table class="hops"><tr>${t.columns.map(c => `<th>${esc(c)}</th>`).join("")}</tr>
      ${body || `<tr><td colspan="${t.columns.length}" class="muted">(empty)</td></tr>`}</table></div>`;
  }).join("");
  return `<div class="simbar">
      <button data-sim="first" title="Back to step 1" ${k <= 1 ? "disabled" : ""}>|◀</button>
      <button data-sim="prev" title="Previous step" ${k <= 1 ? "disabled" : ""}>◀</button>
      <button data-sim="play" title="${sim.playing ? "Pause" : "Play the rest"}">${sim.playing ? "⏸ Pause" : k >= n ? "↻ Replay" : "▶ Play"}</button>
      <button data-sim="next" title="Next step" ${k >= n ? "disabled" : ""}>▶|</button>
      <span class="simpos">step ${k} of ${n}</span></div>
    <div class="simcap">${esc(sim.spec.simulate[k - 1].caption)}</div>${tables}`;
}
function simRender(sim) {
  const box = sim.card.querySelector(".simsteps"); if (!box) return;
  box.hidden = false;
  box.innerHTML = simCardHtml(sim);
  box.querySelectorAll("[data-sim]").forEach(b => b.onclick = () => {
    const n = sim.spec.simulate.length, a = b.dataset.sim;
    if (a === "first") simGo(sim, 1, false);
    else if (a === "prev") simGo(sim, sim.k - 1, false);
    else if (a === "next") simGo(sim, sim.k + 1, false);
    else if (sim.playing) { sim.playing = false; simRender(sim); }
    else simGo(sim, sim.k >= n ? 1 : sim.k + (sim.settled ? 1 : 0), true);
  });
}
function simClear(sim) {
  sim.timers.forEach(clearTimeout); sim.timers.length = 0;
  if (cy) { cy.remove(".pkt, .simdrop"); cy.edges(".link").removeClass("path"); }
}
// Go to step k: show the state before it, play its frames, then apply its changes (marked). When
// playing, move on after the learner has had time to read the caption.
function simGo(sim, k, playing) {
  const steps = sim.spec.simulate, n = steps.length;
  k = Math.max(1, Math.min(n, k));
  simClear(sim);
  sim.k = k; sim.playing = playing; sim.settled = false;
  const before = SIMSTEPS.stateAt(sim.spec, k - 1), after = SIMSTEPS.stateAt(sim.spec, k);
  sim.shown = {state: before.state, changed: {ports: [], links: [], rows: {}, gone: {}}};
  simDrawState(before.state, null);
  simRender(sim);
  SIMSTEPS.frames(steps[k - 1]).forEach(f => simTimer(() => simFrame(f), f.at * 1000));
  const settle = () => {
    sim.shown = after; sim.settled = true;
    simDrawState(after.state, after.changed);
    if (k >= n) { sim.playing = false; sim.resolve(); }
    simRender(sim);
    if (sim.playing) simTimer(() => sim.playing && simGo(sim, k + 1, true), Math.max(2500, 45 * steps[k - 1].caption.length));
  };
  const d = SIMSTEPS.duration(steps[k - 1]);
  if (d) simTimer(settle, d + 350); else settle();
}
// Start a step card (from ▶ Simulate, or from Play lab with auto: true). Returns a promise that
// resolves when the last step has played, so Play lab can wait for it.
function simStart(card, spec, opts = {}) {
  beginShow(card, "simulated — not real packets");
  const sim = show.sim = {card, spec, k: 0, timers: [], playing: false};
  const done = new Promise(r => sim.resolve = r);
  simGo(sim, 1, !!opts.auto);
  return done;
}
// Called by stopShow(): take everything the card drew off the topology and fold the card up.
function simStop(sim) {
  simClear(sim);
  if (cy) { cy.remove(".simchip"); cy.edges(".link").removeClass("simdown simblock"); }
  const box = sim.card.querySelector(".simsteps"); if (box) { box.hidden = true; box.innerHTML = ""; }
  if (sim.resolve) sim.resolve();
}
