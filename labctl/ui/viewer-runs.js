// viewer-runs.js: the Runs tab (docs/VISUALIZATION_PLAN.md §7 Q7 and §9.1; user, 2026-12-06): one tab for
// every module that has levers or a protocol ladder. On top, always visible, the lever strip: the lab's
// levers in one row (wrapping if needed), then Apply, Reset and ▶ Run. Under it, the results of runs,
// drawn by a provider: TCP's ladder and Results (viewer-timeline.js, which registers itself here), or
// measured runs per traffic class (QoS, below): a verdict line with a Why, a table with one row per class,
// and the queue delay over time, one line per class. Compare by pinning a run: it is drawn grey under the
// next one and every cell says "pinned: …".
// Data: GET/POST /api/labs/<id>/levers (labctl/pyite/levers.py), GET/POST /api/labs/<id>/measure (measure.py).
"use strict";
const RUNS = {providers: [], results: [], chart: null, levers: null};
(() => {
const R = {on: false, side: false, lev: null, want: {}, msg: "", busy: false, cmds: null, job: null,
  sel: null, picked: false, pinned: null, whyOpen: false, poll: null, prov: null};
const LID = () => encodeURIComponent(LAB_ID);
const views = () => V.lab.views || [];
const viewHas = k => views().some(v => v === k || (v && typeof v === "object" && k in v));
const hasLevers = () => viewHas("conditions") || viewHas("runs");
const has = () => hasLevers() || viewHas("timeline");
// what the ladder mode draws: every TCP connection, or a protocol's exchanges (viewer-ladder.js)
const ladderOf = () => { const v = views().find(v => v === "timeline" || (v && typeof v === "object" && "timeline" in v)); if (!v) return "";
  const p = v === "timeline" ? ["tcp"] : [].concat(v.timeline ?? "tcp");
  return p.includes("tcp") ? "every TCP connection" : `every ${p.map(x => x.toUpperCase()).join(", ")} exchange`; };
const trouble = () => !!(V.lab && V.lab.troubleshooting);   // core.is_troubleshooting (#73)

// ---------------------------------------------------------------- the tab
EXT.boot.push(() => {
  if (!has()) return;
  const M = $("#vMain");
  M.classList.add("views");
  M.insertAdjacentHTML("afterbegin", `<nav class="vviews" id="vViews">
    <button data-v="runs" title="${esc(hasLevers() ? `Levers, runs and their results${ladderOf() ? `, and ${ladderOf()} as a ladder` : ""}` : `${ladderOf()[0].toUpperCase()}${ladderOf().slice(1)} as a ladder`)}">Experiments</button>
    <button data-v="path" title="The map, and a flow followed hop by hop">Packet walk</button>
    <span class="spacer"></span><button id="vSideBtn" class="cv-side" title="Start-up, flows and history: the Packet walk tab's sidebar">Sidebar ›</button></nav>`);
  M.insertAdjacentHTML("beforeend", `<div id="vRuns" hidden><div id="rvStrip"></div><div id="rvBody"></div></div>`);
  R.prov = RUNS.providers.find(p => p.active()) || null;
  $$("#vViews [data-v]").forEach(b => b.onclick = () => show(b.dataset.v === "runs"));
  $("#vSideBtn").onclick = () => { R.side = !R.side; show(true); };
  try { const p = JSON.parse(store.get("pyite-viewer-runpin:" + LAB_ID, "") || "null"); if (p && (p.classes || p.events)) R.pinned = p; } catch {}
  const v = store.get("pyite-viewer-view:" + LAB_ID, "runs");
  show(v === "runs" || v === "conn");
  if (hasLevers()) loadLevers();
  loadResults();
  document.addEventListener("visibilitychange", () => { if (!document.hidden && R.on && R.prov) R.prov.load(); });
});

function show(on) {
  R.on = on;
  store.set("pyite-viewer-view:" + LAB_ID, on ? "runs" : "path");
  $("#vMain").classList.toggle("runs", on);
  document.body.classList.toggle("vnoside", on && !R.side);
  const h = $("#vSideBtn"); if (h) { h.hidden = !on; h.textContent = R.side ? "‹ Hide sidebar" : "Sidebar ›"; }
  $("#vRuns").hidden = !on;
  $$("#vViews [data-v]").forEach(b => b.classList.toggle("on", (b.dataset.v === "runs") === on));
  if (R.prov) { if (on) R.prov.start($("#rvBody")); else R.prov.stop(); }
  if (on) { strip(); if (!R.prov) body(); }
  else requestAnimationFrame(() => fit());   // the map was hidden: size it again
}
RUNS.rerender = () => { if (R.on) { if (R.prov) R.prov.render(); else body(); } };

// ---------------------------------------------------------------- the lever strip
async function loadLevers() {
  try { R.lev = await api(`/labs/${LID()}/levers`); RUNS.levers = R.lev; }
  catch (e) { R.lev = {error: e.message, levers: []}; }
  strip();
  // the empty state's words depend on the workload (#221): draw it again once the levers are known
  if (!(RUNS.results || []).length) RUNS.rerender();
}
const levVal = l => R.want[l.id] !== undefined ? R.want[l.id] : l.value;
const fmtNum = v => v == null ? "–" : Math.abs(v) >= 100 ? String(Math.round(v)) : String(+(+v).toFixed(2));
const levText = (l, v) => l.choices ? ((l.choices.find(c => c.value === v) || {}).label || v) : `${fmtNum(v)}${l.unit ? " " + l.unit : ""}`;
function levOn(l) {   // a lever that only matters with another's value (weights only with a weighted scheduler)
  if (!l.when) return true;
  return Object.entries(l.when).every(([k, vals]) => { const o = R.lev.levers.find(x => x.id === k); return !o || vals.includes(levVal(o)); });
}
function leverHtml(l) {
  const v = levVal(l), off = !levOn(l) || R.busy, tip = esc(l.tip || "");
  if (l.choices) return `<label class="rv-lev" title="${tip}"><span class="l">${esc(l.label)}</span><select data-k="${esc(l.id)}" ${off ? "disabled" : ""}>${l.choices.map(c => `<option value="${esc(c.value)}" ${c.value === v ? "selected" : ""}>${esc(c.label)}</option>`).join("")}</select></label>`;
  const [lo, hi] = l.range, st = l.step || (hi - lo) / 100;
  return `<label class="rv-lev ${R.want[l.id] !== undefined && R.want[l.id] !== l.value ? "changed" : ""}" title="${tip}"><span class="l">${esc(l.label)}</span><input type="range" data-k="${esc(l.id)}" min="${lo}" max="${hi}" step="${st}" value="${v}" ${off ? "disabled" : ""}><span class="v" data-v="${esc(l.id)}">${esc(levText(l, v))}</span></label>`;
}
function strip() {
  const S = $("#rvStrip"); if (!S) return;
  if (!hasLevers() || trouble()) { S.innerHTML = ""; S.hidden = true; return; }
  S.hidden = false;
  const L = R.lev;
  if (!L) { S.innerHTML = `<div class="rv-strip"><span class="muted">Reading the levers…</span></div>`; return; }
  if (L.error) { S.innerHTML = `<div class="rv-strip"><span class="muted">Levers: ${esc(L.error)}</span></div>`; return; }
  const run = L.run, running = V.startup ? V.startup.running : !!V.lab.running;
  const j = R.job, settling = j && j.settling != null, prog = j && (j.state === "applying" || j.state === "running")
    ? `<span class="rv-prog${settling ? " wait" : ""}" title="${settling ? "Waiting for the network to settle before the fault (at most " + j.settle_max + " s)" : ""}"><span style="width:${Math.min(100, Math.round(100 * (settling ? j.settling / (j.settle_max || 90) : (j.elapsed || 0) / (j.seconds || 10))))}%"></span></span>` : "";
  S.innerHTML = `<div class="rv-strip">
      ${L.levers.map(leverHtml).join("")}
      <span class="rv-btns">
        <button id="rvApply" ${R.busy || !running ? "disabled" : ""} title="Set these values now, without a run">Apply</button>
        <button id="rvReset" ${R.busy || !running ? "disabled" : ""} title="Back to the lab's own settings">Reset</button>
        <button id="rvRun" class="primary" ${R.busy || !running ? "disabled" : ""} title="${esc(run ? `${run.label || "Run"}: ${run.cmd} on ${run.node}` : "Apply the levers, send the lab's traffic and measure it")}">▶ Run</button>
      </span>
      ${prog}<span class="rv-msg muted">${esc(running ? R.msg : "Start the lab to use the levers.")}</span>
    </div>
    ${L.note || R.cmds ? `<div class="rv-sub">${L.note ? `<span class="muted">${esc(L.note)}</span>` : ""}
      ${R.cmds ? `<details class="rv-cmds" ${R.cmdsOpen ? "open" : ""}><summary>Commands run (${R.cmds.length})</summary><pre>${esc(R.cmds.join("\n"))}</pre></details>` : ""}</div>` : ""}`;
  wireStrip();
}
function wireStrip() {
  $$("#rvStrip input[type=range]").forEach(i => i.oninput = () => {
    const l = R.lev.levers.find(x => x.id === i.dataset.k);
    R.want[l.id] = +i.value;
    $(`#rvStrip [data-v="${l.id}"]`).textContent = levText(l, +i.value);
    i.closest(".rv-lev").classList.toggle("changed", +i.value !== l.value);
  });
  $$("#rvStrip select").forEach(s => s.onchange = () => { R.want[s.dataset.k] = s.value; strip(); });
  const d = $(".rv-cmds"); if (d) d.ontoggle = () => { R.cmdsOpen = d.open; };
  const values = () => Object.fromEntries(R.lev.levers.map(l => [l.id, levVal(l)]));
  const first = () => {   // levers that rebuild the lab's own config: say so once, before the first change
    const k = "pyite-viewer-levers-ok:" + LAB_ID;
    if (!R.lev.note || store.get(k, "")) return true;
    if (!confirm(R.lev.note + "\n\nGo ahead?")) return false;
    store.set(k, "1"); return true;
  };
  const go = async (body, msg) => {
    if (!first()) return;
    R.busy = true; R.msg = msg; strip();
    try { const r = await post(`/labs/${LID()}/levers`, body); R.cmds = r.commands; R.lev = r; RUNS.levers = r; R.want = {}; R.msg = "applied"; }
    catch (e) { R.msg = e.message; }
    R.busy = false; strip();
  };
  $("#rvApply").onclick = () => go({values: values()}, "applying…");
  $("#rvReset").onclick = () => go({op: "reset"}, "restoring the lab's settings…");
  $("#rvRun").onclick = async () => {
    if (!first()) return;
    R.busy = true; R.msg = "applying the levers…"; strip();
    try { R.job = await post(`/labs/${LID()}/measure`, {values: values()}); }
    catch (e) { R.busy = false; R.msg = e.message; strip(); return; }
    clearInterval(R.poll);
    R.poll = setInterval(pollJob, 1000);
  };
}
async function pollJob() {
  // one poll at a time, and none after the run is over: a second poll still in flight when the run ends
  // would clear the levers the learner has just moved for the next run (Gitea #735)
  if (R.polling) return;
  R.polling = true;
  let d;
  try { d = await api(`/labs/${LID()}/measure`); } catch (e) { return; } finally { R.polling = false; }
  if (!R.poll) return;
  R.job = d.job;
  const j = d.job || {};
  if (j.state === "applying" || j.state === "running") {
    R.msg = j.state === "applying" ? "applying the levers…"
      : j.settling != null ? `${j.note} · ${j.settling} s (the run starts when it has, at most ${j.settle_max} s)`   // #274
      : j.note ? `${j.note}${j.t0 ? ` · ${Math.round(j.elapsed || 0)} s` : ""}`
      : `running: ${Math.round(j.elapsed || 0)} s of ${Math.round(j.seconds || 0) || "?"}`;
    if (j.commands && !R.cmds) R.cmds = j.commands;
    strip(); return;
  }
  clearInterval(R.poll); R.poll = null; R.busy = false;
  R.msg = j.state === "failed" ? `the run failed: ${j.error}` : "done";
  RUNS.results = d.results || [];
  const last = RUNS.results[RUNS.results.length - 1];
  if (last && j.state === "done") { R.cmds = last.commands; R.sel = last.id; R.picked = false; }
  R.want = {};
  await loadLevers();
  if (R.prov) R.prov.runDone(last); else body();
}
async function loadResults() {
  try { const d = await api(`/labs/${LID()}/measure`); RUNS.results = d.results || []; R.job = d.job;
    if (d.job && (d.job.state === "applying" || d.job.state === "running")) { R.busy = true; clearInterval(R.poll); R.poll = setInterval(pollJob, 1000); } }
  catch { RUNS.results = []; }
  RUNS.rerender();
}

// ---------------------------------------------------------------- charts (SVG by hand; TCP's Results use it too)
// the width of a tick label in the chart's 11px type (.cv-chart in viewer-timeline.css), measured on a canvas
const tickWidth = (() => {
  let ctx;
  return text => {
    if (!ctx) { ctx = document.createElement("canvas").getContext("2d"); ctx.font = `11px ${getComputedStyle(document.body).fontFamily}`; }
    return ctx.measureText(text).width;
  };
})();
RUNS.chart = function chart(title, unit, w, h, series, opts = {}) {
  // series: [{pts: [[x, y]...], cls, band?: [[x, lo, hi]...]}], x in ms; marks: ticks under the time axis;
  // opts.log: a log scale (queue delays span 1 ms to seconds)
  const all = series.flatMap(s => [...(s.pts || []).map(p => p[1]), ...(s.band || []).map(p => p[2])]).filter(v => v != null);
  const ymax = Math.max(opts.ymin || 0, ...all, 1) * 1.1;
  const xmax = opts.xmax || Math.max(...series.flatMap(s => [...(s.pts || []), ...(s.band || [])].map(p => p[0])), 1);
  const fmt = v => v >= 100 ? Math.round(v) : v >= 10 ? v.toFixed(0) : v.toFixed(1);
  const logTicks = [];
  if (opts.log) for (let t = 1; t <= ymax; t *= 10) logTicks.push([t, t >= 1000 ? `${t / 1000} s` : `${t} ${unit}`]);
  const topLabel = `${fmt(ymax / 1.1)} ${unit}`;
  // the left margin fits the widest y label ("9.8 Mbit/s" did not fit a fixed 46, #70)
  const L = Math.max(46, Math.ceil(Math.max(...(opts.log ? logTicks.map(t => t[1]) : ["0", topLabel]).map(tickWidth))) + 8);
  const R_ = 8, Tp = 22, B = 22, X = x => L + (w - L - R_) * Math.min(x, xmax) / xmax;
  const lg = v => Math.log10(1 + Math.max(0, v)), top = opts.log ? lg(ymax) : ymax;
  const Y = y => Tp + (h - Tp - B) * (1 - (opts.log ? lg(y) : y) / top);
  let g = `<svg class="cv-chart" viewBox="0 0 ${w} ${h}" width="100%" height="${h}" preserveAspectRatio="none" role="img" aria-label="${esc(title)}">
    <text class="cv-ct" x="0" y="11"${opts.tip ? ` ><title>${esc(opts.tip)}</title>${esc(title)}</text>` : `>${esc(title)}</text>`}
    <line class="cv-axis" x1="${L}" y1="${h - B}" x2="${w - R_}" y2="${h - B}"/>
    ${opts.log ? "" : `<text class="cv-tick" x="${L - 4}" y="${h - B}" text-anchor="end">0</text>`}
    <text class="cv-tick" x="${w - R_}" y="${h - 2}" text-anchor="end">${esc(opts.xfmt ? opts.xfmt(xmax) : `${(xmax / 1000).toFixed(xmax < 10000 ? 1 : 0)} s`)}</text>`;
  if (opts.log) {
    for (const [t, lab] of logTicks) g += `<line class="cv-grid" x1="${L}" y1="${Y(t).toFixed(1)}" x2="${w - R_}" y2="${Y(t).toFixed(1)}"/><text class="cv-tick" x="${L - 4}" y="${(Y(t) + 4).toFixed(1)}" text-anchor="end">${esc(lab)}</text>`;
  } else g += `<text class="cv-tick" x="${L - 4}" y="${Tp + 4}" text-anchor="end">${esc(topLabel)}</text>`;
  for (const b of opts.spans || []) g += `<rect class="cv-span" x="${X(b[0]).toFixed(1)}" y="${Tp}" width="${(X(b[1]) - X(b[0])).toFixed(1)}" height="${h - Tp - B}"><title>${esc(b[2] || "")}</title></rect>`;
  for (const s of series) {
    if (s.band) g += `<path class="cv-band ${s.cls}" d="${s.band.map((p, i) => `${i ? "L" : "M"}${X(p[0]).toFixed(1)},${Y(p[2]).toFixed(1)}`).join("")}${s.band.slice().reverse().map(p => `L${X(p[0]).toFixed(1)},${Y(p[1]).toFixed(1)}`).join("")}Z"/>`;
    if (s.pts && s.pts.length) g += `<polyline class="cv-line ${s.cls}" points="${s.pts.map(p => `${X(p[0]).toFixed(1)},${Y(p[1]).toFixed(1)}`).join(" ")}"><title>${esc(s.title || "")}</title></polyline>`;
  }
  for (const m of opts.marks || []) g += `<line class="cv-mark ${m.cls}" x1="${X(m.t)}" y1="${h - B + 2}" x2="${X(m.t)}" y2="${h - B + (m.cls === "re" ? 10 : 6)}" data-t="${m.t}"><title>${esc(m.title)}</title></line>`;
  return g + `</svg>`;
};

// ---------------------------------------------------------------- measured runs per class (QoS)
const mb = v => v == null ? "–" : `${v >= 10 ? v.toFixed(1) : v.toFixed(2)} Mbit/s`;
const msq = v => v == null ? "–" : v >= 1000 ? `${(v / 1000).toFixed(1)} s` : `${v >= 10 ? Math.round(v) : v.toFixed(1)} ms`;
const KBq = n => n == null ? "–" : n >= 1024 ? `${Math.round(n / 1024)} KB` : `${n} B`;
const num = n => n == null ? "–" : Number(n).toLocaleString("en");
const drops = c => c.drops ? c.drops.queue + c.drops.police : null;
const runName = (r, i) => `Run ${i + 1} · ${new Date(r.started * 1000).toLocaleTimeString([], {hour: "2-digit", minute: "2-digit", second: "2-digit"})}`;

// The verdict: small rules, plain words, from the run's numbers (never in a troubleshooting lab)
RUNS.qosVerdict = function qosVerdict(run, pinned) {
  const cs = run.classes || [], why = [];
  let deepSaid = false;
  const loaded = cs.filter(c => c.offered_mbit > 0);
  const got = c => c.delivered_mbit || 0, d = c => c.delay ? c.delay.avg_ms : null;
  const starved = loaded.filter(c => c.error || got(c) < Math.max(0.02, 0.05 * c.offered_mbit));
  const best = loaded.slice().sort((a, b) => got(b) - got(a))[0];
  let head;
  if (starved.length && best && !starved.includes(best)) {
    const s = starved[0];
    head = `${s.label} was starved: ${best.label} was served first and left it almost nothing.`;
    why.push(`${s.label} offered ${mb(s.offered_mbit)} and delivered ${mb(got(s))}${s.error ? ` (the sender gave up: ${s.error})` : ""}${s.probes && s.probes.lost ? `; ${s.probes.lost} of its ${s.probes.sent} probes got no answer` : ""}${d(s) != null ? `, and those that did waited ${msq(d(s))} on average` : ""}.`,
      `A scheduler that always serves another class first (strict priority) gives a class only what is left over. With ${best.label} offering ${mb(best.offered_mbit)}, nothing was left. Weights (ETS, DRR) give every class a share of its own, and a cap on the first class keeps it from taking everything.`);
  }
  const policed = cs.find(c => c.drops && c.drops.police > 0);
  if (!head && policed && policed.contract_mbit) {
    const c = policed, room = Math.min(c.contract_mbit, c.offered_mbit || Infinity);
    if (c.proto === "tcp" && got(c) < 0.85 * room) {
      head = `The policer's drops cut the upload short: ${mb(got(c))} of a ${mb(c.contract_mbit)} contract.`;
      why.push(`The policer dropped ${num(c.drops.police)} packets that arrived over the rate. After each drop TCP halves how much it keeps in flight and climbs back slowly, so its average falls well short of what the policer allows${c.resent ? ` (it sent ${num(c.resent)} segments again)` : ""}.`,
        "A bigger burst lets TCP's bursts through; shaping on the sender's side spaces the packets out so the policer never fires.");
    } else if (c.proto === "tcp") {
      head = `The policer dropped ${num(c.drops.police)} packets, and TCP still got ${mb(got(c))} of its ${mb(c.contract_mbit)} contract.`;
      why.push(`Each drop made TCP slow down and climb back${c.resent ? ` (it sent ${num(c.resent)} segments again)` : ""}. The policer's burst decides how hard that hits: a small bucket drops several packets of one burst in a row and TCP falls well short; a bigger one lets most bursts through. Shaping on the sender's side avoids the drops altogether.`);
    } else if (c.proto === "udp") {
      head = `The policer dropped everything over the contract: ${mb(got(c))} delivered of ${mb(c.offered_mbit)} offered.`;
      why.push(`UDP never slows down, so the policer dropped ${num(c.drops.police)} packets${c.lost_pct != null ? ` (${Math.round(c.lost_pct)}% of what was sent)` : ""}. What arrives is the contract rate, no more.`);
    }
  }
  const contracted = cs.find(c => c.contract_mbit && c.offered_mbit > 0 && !(c.drops && c.drops.police));
  if (!head && contracted && got(contracted) >= 0.8 * Math.min(contracted.contract_mbit, contracted.offered_mbit)) {
    const c = contracted;
    head = `${c.label} used ${mb(got(c))} of its ${mb(c.contract_mbit)} contract, and the policer dropped nothing.`;
    if (d(c) != null && d(c) >= 5) { why.push(`The price is delay: its probes waited ${msq(d(c))} on average (up to ${msq(c.delay.max_ms)}) in the queue in front of the shaper, which held up to ${KBq(c.backlog_max)}. The shaper holds packets back instead of letting the policer drop them${d(c) >= 50 ? "; TCP keeps a deep queue full, so a shaper's queue should be short or managed (RED, fq_codel)" : ""}.`); deepSaid = true; }
    else why.push("The shaper sends just under the contract, so every packet conforms when it reaches the policer.");
  }
  const timed = cs.filter(c => d(c) != null && (c.offered_mbit > 0 || !c.load));
  const lo = timed.slice().sort((a, b) => d(a) - d(b))[0], hi = timed.slice().sort((a, b) => d(b) - d(a))[0];
  if (!head && lo && hi && lo !== hi && d(lo) < 10 && d(hi) >= 4 * d(lo) + 20) {
    head = `${lo.label} kept ${msq(d(lo))} of queue delay while ${hi.label} waited ${msq(d(hi))}.`;
    why.push(`${lo.label} has a queue of its own that is served first, so it never waits behind the others' queues.`);
  } else if (!head && hi && d(hi) >= 50) {
    head = `${hi.label} waits ${msq(d(hi))} in the queue: a deep queue.`;
  }
  if (hi && d(hi) >= 50 && hi.backlog_max && !deepSaid) why.push(`${hi.label}'s queue held up to ${KBq(hi.backlog_max)}. ${hi.proto === "tcp" ? "TCP keeps sending faster until it sees a drop, so a long first-in, first-out queue stays full (bufferbloat). Active queue management (RED, fq_codel) drops or marks a few packets early and keeps it short." : "It sends more than its share of the line, so its queue fills and stays full."}`);
  for (const c of cs) if (c !== starved[0] && c.proto !== "tcp" && c.offered_mbit > 0 && got(c) < 0.9 * c.offered_mbit && c.drops && c.drops.queue > 0)
    why.push(`${c.label} offered ${mb(c.offered_mbit)} and delivered ${mb(got(c))}; ${num(c.drops.queue)} of its packets were dropped in the queue.`);
  for (const c of cs) if (c !== starved[0] && c.proto === "tcp" && !c.contract_mbit && c.drops && c.drops.queue > 0)
    why.push(`${c.label}: ${num(c.drops.queue)} packets were dropped in its queue. TCP slows down after each drop: that is how it finds its share of the line.`);
  for (const c of cs) if (c.marks > 0) why.push(`${c.label}: ${num(c.marks)} packets were marked with ECN instead of dropped; the sender slowed down without losing data.`);
  if (pinned && pinned.classes) {   // what changed against the pinned run, and the biggest difference it made
    const changed = (run.levers || []).filter(l => { const p = (pinned.levers || []).find(x => x.id === l.id); return p && p.text !== l.text; })
      .map(l => `${l.label}: ${(pinned.levers.find(x => x.id === l.id) || {}).text} → ${l.text}`);
    const pairs = cs.map(c => [c, pinned.classes.find(p => p.id === c.id)]).filter(([c, p]) => p && d(c) != null && d(p) != null);
    const big = pairs.sort((a, b) => Math.abs(Math.log((d(b[0]) + 1) / (d(b[1]) + 1))) - Math.abs(Math.log((d(a[0]) + 1) / (d(a[1]) + 1))))[0];
    if (changed.length || big) why.push(`Against the pinned run${changed.length ? ` (${changed.join("; ")})` : " (the same levers)"}${big && Math.abs(d(big[0]) - d(big[1])) >= 2 ? `: ${big[0].label}'s queue delay went from ${msq(d(big[1]))} to ${msq(d(big[0]))}` : ""}.`);
  }
  if (!head) {
    const short = loaded.filter(c => got(c) < 0.9 * c.offered_mbit);
    head = short.length ? `The line is shared: ${short.map(c => `${c.label} got ${mb(got(c))} of ${mb(c.offered_mbit)}`).join(", ")}.`
      : "Every class got what it offered, with little queueing.";
  }
  return {head, why};
};

function body() {
  const B = $("#rvBody"); if (!B || !R.on) return;
  const list = RUNS.results.filter(r => r.kind === "classes" || r.kind === "convergence");
  if (!list.length) {
    const running = V.startup ? V.startup.running : !!V.lab.running;
    const conv = R.lev && R.lev.workload === "convergence";
    B.innerHTML = `<div class="cv-empty"><b>No run yet.</b><br><span class="muted">${!running ? "Start the lab, then press ▶ Run."
      : conv ? "Set the levers above and press ▶ Run: h1 pings at 100 a second, the failure goes in a second later, and the run follows the protocol until traffic is back."
      : "Set the levers above and press ▶ Run: the lab's traffic is sent for a few seconds and its queues are measured."}</span></div>`;
    return;
  }
  if (!R.picked || !list.some(r => r.id === R.sel)) R.sel = list[list.length - 1].id;
  const run = list.find(r => r.id === R.sel), idx = list.indexOf(run);
  const q = R.pinned && R.pinned.id !== run.id && (R.pinned.kind || "classes") === run.kind ? R.pinned : null;
  if (run.kind === "convergence") return convBody(B, run, q, list);
  const W = Math.max(420, (B.clientWidth || 700) - 24);
  const pinOf = id => q && (q.classes || []).find(c => c.id === id);
  const pinTxt = (id, f) => { const p = pinOf(id); return p ? `<div class="pin">pinned: ${f(p)}</div>` : ""; };
  const v = trouble() ? null : RUNS.qosVerdict(run, q);
  const levs = (run.levers || []).map(l => {
    const p = q && (q.levers || []).find(x => x.id === l.id);
    return `<span class="rv-chip ${p && p.text !== l.text ? "diff" : ""}" title="${p && p.text !== l.text ? `pinned: ${esc(p.text)}` : ""}">${esc(l.label)} <b>${esc(l.text)}</b>${p && p.text !== l.text ? ` <span class="muted">(pinned: ${esc(p.text)})</span>` : ""}</span>`;
  }).join("");
  const cols = ["rv-c0", "rv-c1", "rv-c2", "rv-c3", "rv-c4"];
  const delivered = c => c.idle ? `<span class="muted">nothing sent</span>` : `${mb(c.delivered_mbit)}${c.offered_mbit != null ? ` <span class="muted">of ${mb(c.offered_mbit)}</span>` : ""}${c.error ? ` <span class="bad" title="${esc(c.error)}">sender failed</span>` : ""}`;
  const delay = c => c.delay ? `${msq(c.delay.avg_ms)} <span class="muted">avg · max ${msq(c.delay.max_ms)}</span>` : "–";
  const rows = run.classes.map((c, i) => `<tr>
      <td><span class="k ${cols[i % cols.length]}"></span><b>${esc(c.label)}</b><div class="muted small">${esc(c.detail || "")}</div></td>
      <td title="What the receiver got, per second (iperf3), against what the sender offered">${delivered(c)}${pinTxt(c.id, p => p.idle ? "nothing sent" : mb(p.delivered_mbit))}</td>
      <td title="Each probe's round trip minus the idle round trip${run.base_rtt_ms != null ? ` (${msq(run.base_rtt_ms)})` : ""}, while the load ran${c.probes ? `. ${c.probes.lost} of ${c.probes.sent} probes got no answer` : ""}">${delay(c)}${c.probes && c.probes.lost ? ` <span class="muted">· ${c.probes.lost} probes lost</span>` : ""}${pinTxt(c.id, p => p.delay ? msq(p.delay.avg_ms) : "–")}</td>
      <td title="${c.drops ? `Dropped in the queue: ${num(c.drops.queue)} (it was full). Dropped by a policer: ${num(c.drops.police)}.` : ""} Deepest queue: ${KBq(c.backlog_max)}">${num(drops(c))}${c.drops && c.drops.police ? ` <span class="muted">(policer ${num(c.drops.police)})</span>` : ""}${pinTxt(c.id, p => num(drops(p)))}</td>
      <td title="Packets marked Congestion Experienced instead of dropped">${num(c.marks)}${pinTxt(c.id, p => num(p.marks))}</td></tr>`).join("");
  const span = [[(run.lead || 1) * 1000, ((run.lead || 1) + run.seconds) * 1000, "the load runs"]];
  const series = [];
  if (q) (q.classes || []).forEach(c => c.delay && series.push({pts: c.delay.series, cls: "pin", title: `pinned: ${c.label}`}));
  run.classes.forEach((c, i) => c.delay && series.push({pts: c.delay.series, cls: cols[i % cols.length], title: c.label}));
  const xmax = Math.max(...[run, q].filter(Boolean).map(r => ((r.lead || 1) + r.seconds + 1) * 1000));
  B.innerHTML = `<div class="rv-bar">
      <select id="rvPick" title="Runs kept for this lab, newest last">${list.map((r, i) => `<option value="${r.id}" ${r.id === run.id ? "selected" : ""}>${esc(runName(r, i))}${R.pinned && R.pinned.id === r.id ? " · pinned" : ""}</option>`).join("")}</select>
      <span class="spacer"></span>
      <button id="rvPin" title="Keep this run to compare the next ones with">${R.pinned && R.pinned.id === run.id ? "Pinned" : "Pin this run"}</button>${R.pinned ? `<button id="rvUnpin">Clear pin</button>` : ""}
    </div>
    <div class="rv-levs">${levs}</div>
    ${v ? `<details class="cv-why" ${R.whyOpen ? "open" : ""}><summary><b>${esc(v.head)}</b> <span class="cv-whyl">Why</span></summary>${v.why.map(x => `<p>${esc(x)}</p>`).join("")}</details>` : ""}
    <table class="rv-table"><thead><tr><th>Class</th><th>Data delivered</th><th>Queue delay</th><th>Drops</th><th>ECN marks</th></tr></thead><tbody>${rows}</tbody></table>
    <div class="cv-charts">
      ${RUNS.chart("Queue delay per class (log scale): each probe's round trip minus the idle round trip", "ms", W, 170, series, {log: true, xmax, spans: span, tip: "Shaded: while the load runs"})}
      <div class="cv-legend">${run.classes.map((c, i) => `<span><span class="k ${cols[i % cols.length]}"></span>${esc(c.label)}</span>`).join("")}${q ? `<span><span class="k pin"></span>pinned run (${esc(runName(q, list.findIndex(r => r.id === q.id)))})</span>` : ""}<span><span class="k span"></span>load running</span></div>
      <p class="muted small">Measured on ${esc(run.measured_on || "the lab's queues")}: queue counters once a second (tc -s), five ping probes a second per class for the delay, and iperf3's receiver for data delivered.</p>
    </div>`;
  $("#rvPick").onchange = e => { R.sel = +e.target.value; R.picked = true; body(); };
  const w = $("#rvBody .cv-why"); if (w) w.ontoggle = () => { R.whyOpen = w.open; };
  $("#rvPin").onclick = () => { R.pinned = run; store.set("pyite-viewer-runpin:" + LAB_ID, JSON.stringify(run)); body(); };
  const un = $("#rvUnpin"); if (un) un.onclick = () => { R.pinned = null; store.set("pyite-viewer-runpin:" + LAB_ID, ""); body(); };
}
// ---------------------------------------------------------------- convergence runs (OSPF, IS-IS)
// Four tiles (downtime, detected in, flooded to all, probes lost), the verdict with Why, then the event strip
// from the fault to traffic back: one lane for the probe and one per router, on a log time axis, with the
// pinned run drawn grey under each lane. ▶ Replay walks a cursor along it and lights each event in turn.
const tms = v => v == null ? "–" : Math.abs(v) < 1 ? `${v.toFixed(2)} ms` : Math.abs(v) < 10 ? `${v.toFixed(1)} ms`
  : Math.abs(v) < 1000 ? `${Math.round(v)} ms` : Math.abs(v) < 10000 ? `${(v / 1000).toFixed(2)} s` : `${(v / 1000).toFixed(1)} s`;
const HOW = {bfd: "BFD", timer: "dead interval", carrier: "interface down", masterdown: "master down interval", resign: "the master resigned",
  ldpsync: "LDP with LDP–IGP sync"};
const howText = (r, how) => how === "timer" && r.protocol === "isis" ? "hold time" : HOW[how] || how;
const backMs = r => { const e = (r.events || []).find(e => e.kind === "back"); return e ? e.t_ms : null; };
const evOf = (r, k) => (r.events || []).filter(e => e.kind === k);
const roleLev = (r, role) => (r.levers || []).find(l => l.role === role);

RUNS.convVerdict = function convVerdict(run, pinned) {
  const v = run.protocol === "vrrp" ? vrrpVerdict(run, pinned) : igpVerdict(run, pinned);
  return run.restore ? withRestore(run, pinned, v) : v;
};

// after_repair (#275): what the probe saw after the fault was repaired, added to the fault's own verdict
function withRestore(run, pinned, v) {
  const r = run.restore, R0 = run.fault_ms, rel = x => `+${tms(x)}`;
  const lost = r.down_s > 0, why = [];
  const head = lost ? `After the repair, traffic was lost again for ${tms(r.down_s * 1000)}${r.stopped_ms != null ? ` (from ${rel(r.stopped_ms)})` : ""}.`
    : `After the repair, ${r.lost ? `the probe lost ${r.lost === 1 ? "one probe" : `${r.lost} probes`}, no outage` : "nothing was lost"}.`;
  why.push(`The fault was repaired at ${rel(R0)} and the probe kept going for ${tms(r.probed_s * 1000)} (at most ${r.after_s} s): ${num(r.lost)} of ${num(r.sent)} probes sent after the repair got no answer${lost ? `, the longest gap ${tms(r.down_s * 1000)}${r.back_ms != null ? `, traffic back at ${rel(r.back_ms)}` : ", not back when the probe stopped"}` : ""}.`
    + (r.settled_ms != null ? ` Every adjacency, session and route toward the probe's ends${(r.watch || []).length ? ", and every route the run watches," : ""} that the run saw before the fault was back at ${rel(r.settled_ms)}.`
      : r.not_back ? ` When the probe stopped, the network was not back as before the fault: ${r.not_back}.` : ""));
  // watch_routes (#316): each core route the run watches, before the fault, at the repair, and when it was back
  (r.watch || []).forEach(w => {
    const seen = (w.changes || []).map(c => `${rel(c.t_ms)} ${c.text || "no route"}`).join("; then ");
    why.push(`${w.node}'s route toward ${w.dst}: before the fault ${w.before || "none"}`
      + (w.at_repair != null ? `; just before the repair ${w.at_repair || "none"}` : "")
      + (seen ? `; after the repair ${seen}` : "; no change after the repair")
      + (w.back_ms != null ? `. Back as before at ${rel(w.back_ms)} (read about once a second).` : ". Not back as before when the probe stopped."));
  });
  const syncL = roleLev(run, "ldpsync");
  if (syncL) {
    const late = (r.watch || []).filter(w => w.back_ms != null).map(w => w.back_ms).sort((a, b) => b - a)[0];
    why.push(syncL.value === "off"
      ? `${syncL.label}: off. The IGP used the repaired link at its normal metric as soon as its adjacency was up, whether or not LDP had exchanged labels over it yet.`
      : `${syncL.label}: ${syncL.text}. When the repaired link's adjacency came up, the IGP advertised it at its maximum metric until LDP reported label exchange on it complete (RFC 5443), so paths moved back onto it only then${late != null ? `: the watched routes were back as before at ${rel(late)}` : ""}.`);
  }
  const pr = pinned && pinned.restore;
  if (pr) why.push(`Against the pinned run, after the repair: ${num(pr.lost)} probes lost, ${pr.down_s > 0 ? tms(pr.down_s * 1000) : "no outage"} → ${num(r.lost)}, ${lost ? tms(r.down_s * 1000) : "no outage"}.`);
  return {head: `${v.head} ${head}`, why: [...v.why, ...why]};
}

function igpVerdict(run, pinned) {
  const t = run.tiles || {}, det = run.detection, why = [], P = run.protocol === "isis" ? "IS-IS" : "OSPF";
  const back = backMs(run), down = t.downtime_s != null ? t.downtime_s * 1000 : null;
  const fault = (run.fault || {}).label || "the failure";
  const drain = roleLev(run, "drain"), bfdL = roleLev(run, "bfd");
  const timers = run.timers || {}, bfdT = Object.entries(timers).find(([, x]) => x.bfd);
  const deadT = (det && timers[det.node] && timers[det.node].dead_s ? [det.node, timers[det.node]] : null)
    || Object.entries(timers).find(([, x]) => x.dead_s);   // IS-IS: each end waits for the hold time its neighbour advertised (#273)
  const pd = pinned && pinned.detection, pt = pinned && pinned.tiles || {};
  let head;
  if (!t.back) {
    head = drain && drain.value === "on"
      ? `Traffic never came back: ${drain.label} kept it off the only other path.`
      : `Traffic did not come back within ${run.seconds} s of ${fault}.`;
    why.push(drain && drain.value === "on"
      ? `${drain.label} is ${drain.text}: the other routers leave the drained router out of their paths for transit traffic, so with the failed link gone there was no path left for h1's packets. Draining a router is safe only while another path exists.`
      : "The probe got no answer until the fault was repaired: no other path was found in time.");
  } else if (down === 0 || down == null) {
    head = `No traffic was lost: forwarding carried on while ${P} noticed ${fault}.`;
  } else if (det && det.by === "timer") {
    const dead = deadT ? deadT[1].dead_s : null;
    head = `The ${howText(run, "timer")} noticed the failure: ${tms(det.t_ms)} after it began. Traffic was lost for ${tms(down)}.`;
    why.push(`${det.node} heard no ${P === "OSPF" ? "Hello" : "IS-IS Hello"} from its neighbour for ${dead ? (P === "OSPF" ? `its dead interval (${dead} s)` : `the hold time that neighbour advertises (${dead} s)`) : (P === "OSPF" ? "its dead interval" : "its hold time")} and only then declared it down: the interfaces stayed up, so nothing else told it.${bfdL && bfdL.value === "off" ? " BFD was off." : ""}`);
    if (pd && pd.by === "bfd") why.push(`With BFD (the pinned run) the same failure was noticed in ${tms(pd.t_ms)}.`);
  } else if (det && det.by === "ldpsync") {   // #329: LDP lost the link first, and synchronization raised its metric
    const dt = timers[det.node] || {}, dead = dt.dead_s || (deadT ? deadT[1].dead_s : null), lh = dt.ldp_hold_s;
    head = `LDP noticed the failure first: ${tms(det.t_ms)} after it began, ${det.node} advertised the link at its maximum metric, before ${P}'s own ${howText(run, "timer")}${dead ? ` (${dead} s)` : ""} ran out. Traffic was lost for ${tms(down)}.`;
    why.push(`The interfaces stayed up, so only missing packets told. ${det.node}'s LDP Hello adjacency on the link timed out first${lh ? ` (its Hello hold time is ${lh} s)` : ""}, and with LDP–IGP synchronization on (RFC 5443) ${P} then advertised the link at its maximum metric until LDP is back on it: just before the repair, ${det.node} still showed the link as "Sync not achieved". ${P}'s adjacency itself was still up.`);
  } else if (det && det.by === "bfd") {
    head = `BFD noticed the failure in ${tms(det.t_ms)}${pd && pd.by === "timer" ? `; without it the ${howText(run, "timer")} took ${tms(pd.t_ms)}` : `; traffic was back after ${tms(down)}`}.`;
    if (bfdT) { const [n, x] = bfdT; const b = x.bfd;
      why.push(`On ${n}, BFD declares the session down after ${b.remote_mult} missed packets at the slower side's pace (${b.remote_tx_ms} ms): ${tms(b.detect_ms)} at most. It told ${P} at once, without waiting for the ${deadT ? `${deadT[1].dead_s} s ` : ""}${howText(run, "timer")}.`); }
    else why.push(`BFD declared the session down after three missed packets and told ${P} at once.`);
  } else if (det && det.by === "carrier") {
    head = `The routers knew at once: the interface went down ${tms(det.t_ms)} after ${fault}. Traffic was back after ${tms(down)}.`;
    why.push("Pulling a cable takes the carrier away on both ends, so the routers learn of it straight away. BFD and the dead interval matter when a failure is silent: the interfaces stay up and only missing packets tell.");
  } else {
    head = `Traffic was lost for ${tms(down)}.`;
    why.push("No FRR router on the failed link logged its adjacency going down, so the run cannot say how the failure was noticed.");
  }
  if (t.back && det && back != null && down > 0) {   // noticed quickly, traffic back late: say where the time went
    const gap = back - det.t_ms, spf = Object.entries(run.spf || {});
    if (gap > Math.max(1000, 0.5 * back)) {
      const noticed = det.by === "carrier" ? `The interface went down at once (${tms(det.t_ms)})`
        : det.by === "bfd" ? `BFD noticed the failure in ${tms(det.t_ms)}`
        : det.by === "ldpsync" ? `LDP noticed the failure after ${tms(det.t_ms)}` : `The ${howText(run, det.by)} noticed the failure after ${tms(det.t_ms)}`;
      const routes = evOf(run, "route").filter(e => e.t_ms >= det.t_ms && e.t_ms <= back).sort((a, b) => a.t_ms - b.t_ms);
      const last = routes.length ? routes[routes.length - 1].t_ms : null;
      const onAt = routes.map(e => `${e.node} at +${tms(e.t_ms)}`).join(", ");
      const fl = run.flooded ? `the new ${run.protocol === "isis" ? "LSP" : "LSA"} reached every router in ${tms(run.flooded.ms)}` : "";
      const waits = spf.filter(([, x]) => x.delay_ms != null).map(([n, x]) => `${n} waits ${x.delay_ms} ms before an SPF (${x.hold_min_ms}–${x.hold_max_ms} ms when they come quickly) and ${x.lsa_min_ms} ms between two copies of its own LSA`);
      const stages = `Noticing the failure is only the first stage: the routers then originate a new LSA, flood it, run SPF and update their routes. ${waits.length ? waits.join("; ") + "." : ""} Long waits (SR Linux's defaults are 1 s before SPF and 5 s before a new LSA) protect the CPU in a storm, and cost seconds in a single failure.`;
      if (last != null && back - last >= last - det.t_ms) {   // the routes changed early: the rest came after them
        head = `${noticed} and ${routes.length > 1 ? "routes" : "a route"} changed by +${tms(last)} (${onAt}), but traffic only came back at +${tms(back)}: ${tms(back - last)} after that.`;
        why.push(`Most of the outage came after ${routes.length > 1 ? "the route changes, not before them" : "the route change, not before it"}${fl ? ` (${fl})` : ""}. This run's events do not show what held traffic up after +${tms(last)}. The probe is a round trip: its answers need a working path back from the destination as well.`);
      } else if (last != null) {   // the routes changed late: the time went before them
        head = `${noticed}, but the routes changed only at +${tms(last)} (${onAt}) and traffic came back at +${tms(back)}: most of the time went between noticing the failure and the route change.`;
        why.push(stages);
      } else {   // no route change this run can see
        head = `${noticed}, but traffic came back only ${tms(gap)} after that${fl ? `, though ${fl}` : ""}. The run saw no route change on its routers, so it cannot say where the rest of the time went.`;
        why.push(stages);
      }
    }
  }
  const frrL = roleLev(run, "frr");
  if (frrL && t.back && det && back != null) {   // fast reroute: did traffic come back before SPF and the route change?
    const after = back - det.t_ms, firstSpf = evOf(run, "spf").map(e => e.t_ms).sort((a, b) => a - b)[0];
    if (frrL.value !== "off") why.unshift(`${frrL.label}: ${frrL.text}. Traffic was back ${tms(after)} after the failure was noticed${firstSpf != null && back < firstSpf ? `, before any SPF run (the first at +${tms(firstSpf)}): the repair path was already in place` : ""}.`);
    else why.unshift(`${frrL.label}: off. Traffic came back only when the routers had run SPF and installed new routes, ${tms(after)} after the failure was noticed.`);
  }
  const f0 = (run.floods || [])[0];
  if (f0) why.push(`${f0.label} (sequence ${f0.seq}) reached ${f0.receipts.map(x => `${x.node} at +${tms(x.t_ms - f0.t_ms)}`).join(", ")}${f0.missing && f0.missing.length ? `; ${f0.missing.join(", ")} never got it during the run` : ""}. Flooding is fast; the waits before and after it are what cost time.`);
  const spfs = evOf(run, "spf");
  if (spfs.length) why.push(`SPF ran on ${spfs.map(e => e.node).join(" and ")} (${Object.entries(run.spf || {}).filter(([, x]) => x.runs).map(([n, x]) => `${n}: ${x.runs}×`).join(", ")}); routes changed ${evOf(run, "route").map(e => `on ${e.node} at +${tms(e.t_ms)}`).join(", ") || "on the SR Linux routers, which this run cannot see"}.`);
  if (pinned && pinned.tiles) {
    const changed = (run.levers || []).filter(l => { const p = (pinned.levers || []).find(x => x.id === l.id); return p && p.text !== l.text; })
      .map(l => `${l.label}: ${(pinned.levers.find(x => x.id === l.id) || {}).text} → ${l.text}`);
    const d0 = pt.downtime_s != null ? tms(pt.downtime_s * 1000) : "–";
    why.push(`Against the pinned run${changed.length ? ` (${changed.join("; ")})` : " (the same levers)"}: detection ${tms(pd ? pd.t_ms : null)} → ${tms(det ? det.t_ms : null)}, downtime ${pt.back === false ? "not back" : d0} → ${t.back ? tms(down) : "not back"}.`);
  }
  return {head, why};
}

// a gateway's failover (VRRP, RFC 5798): the backup takes over when the master's advertisements stop
function vrrpVerdict(run, pinned) {
  const t = run.tiles || {}, det = run.detection, why = [], fault = (run.fault || {}).label || "the failure", rst = (evOf(run, "restore")[0] || {}).t_ms;
  let back = backMs(run) ?? (t.back ? 0 : null);
  if (back != null && rst != null && back >= rst) back = null;     // back only once the fault was taken away: not a recovery
  const down = t.downtime_s != null ? t.downtime_s * 1000 : null, pd = pinned && pinned.detection, pt = pinned && pinned.tiles || {};
  const tm = Object.entries(run.timers || {}).find(([, x]) => x.vrrp);
  let head;
  const notBack = !t.back || back == null;
  const lostTxt = down ? `Traffic was lost for ${tms(down)}.` : "No traffic was lost: the old master kept forwarding what reached it.";
  if (notBack && det) {
    head = `${det.node} took over as master ${tms(det.t_ms)} after ${fault}, but traffic did not come back within ${run.seconds} s.`;
    why.push("VRRP moves only the first hop: the packets from the LAN now reach the new master. Traffic coming back to the LAN follows routing, and routing still points at the old master while its LAN interface stays up (a silent port or a hung router). Look up the LAN's prefix on the routers upstream.");
  } else if (notBack) { head = `Traffic did not come back within ${run.seconds} s of ${fault}.`; why.push("No new master's advertisement was recorded: no other router took over the virtual router's address in time."); }
  else if (!det) { head = `Traffic was lost for ${tms(down)}.`; why.push("No new master's advertisement was recorded, so the run cannot say how the failover went."); }
  else if (back != null && back < det.t_ms) {
    head = `${down ? `Traffic was lost for ${tms(down)}, and was back` : "Traffic kept flowing"} before ${det.node} took over as master (${tms(det.t_ms)} after ${fault}).`;
    why.push(`The probe did not wait for VRRP: its packets for the virtual MAC still reached a router that forwarded them, and the way back moved when the routers saw the link go down${evOf(run, "route").length ? ` (the first route change at +${tms(evOf(run, "route").map(e => e.t_ms).sort((a, b) => a - b)[0])})` : ""}. The backup still took over only when its master down interval ran out: three advertisement intervals plus its skew time (RFC 5798 §6.1).`);
  }
  else if (det.by === "resign") {
    head = `${det.node} took over ${tms(det.t_ms)} after ${fault}: the old master resigned. ${lostTxt}`;
    why.push("A master that is shut down sends one last advertisement with priority 0. A backup that hears it waits only its skew time, not the whole master down interval, before it takes over (RFC 5798 §6.4.2).");
  } else {
    head = `${det.node} took over as master ${tms(det.t_ms)} after ${fault}: it waited for its master down interval. ${lostTxt}`;
    why.push("A backup takes over only when it has heard no advertisement for its master down interval: three advertisement intervals, plus a skew time that is shorter the higher its priority (RFC 5798 §6.1). Nothing else tells it: the hosts, the switch and its own interface all stay up.");
  }
  if (tm) { const [n, x] = tm, v = x.vrrp;
    if (v.adver_ms) why.push(`On ${n}, before the run: advertisements every ${tms(v.adver_ms)}${v.master_down_ms ? `, master down interval ${tms(v.master_down_ms)}` : ""}${v.skew_ms != null ? ` (skew ${tms(v.skew_ms)})` : ""}${v.priority != null ? `, priority ${v.priority}` : ""}.`); }
  if (t.back && det && down != null && down - det.t_ms > 50) why.push(`Traffic came back ${tms(down - det.t_ms)} after the new master's first advertisement: its gratuitous ARP moves the virtual MAC to its port on the switch, and the probe's next packets follow it.`);
  if (pinned && pinned.tiles) {
    const changed = (run.levers || []).filter(l => { const p = (pinned.levers || []).find(x => x.id === l.id); return p && p.text !== l.text; })
      .map(l => `${l.label}: ${(pinned.levers.find(x => x.id === l.id) || {}).text} → ${l.text}`);
    why.push(`Against the pinned run${changed.length ? ` (${changed.join("; ")})` : " (the same levers)"}: takeover ${tms(pd ? pd.t_ms : null)} → ${tms(det ? det.t_ms : null)}, downtime ${pt.back === false ? "not back" : pt.downtime_s != null ? tms(pt.downtime_s * 1000) : "–"} → ${t.back ? tms(down) : "not back"}.`);
  }
  return {head, why};
}

const LANE_H = 30, STRIP_L = 92;
function stripSvg(run, q, W) {
  const routers = [...new Set([...(run.events || []), ...(q ? q.events || [] : [])].filter(e => e.node).map(e => e.node))].sort();
  const lanes = ["probe", ...routers];
  const last = r => r ? Math.max(...(r.events || []).filter(e => e.kind !== "restore").map(e => e.t_ms), backMs(r) || 0, 1) : 1;
  const xmax = Math.max(last(run), last(q)) * 1.25;
  const pos = [run, q].filter(Boolean).flatMap(r => (r.events || []).map(e => e.t_ms)).filter(t => t > 0);
  const xmin = Math.max(0.1, Math.pow(10, Math.floor(Math.log10(Math.min(...pos, xmax / 10)))));   // a decade under the first event
  const GAP = 22, span = W - STRIP_L - GAP - 14, L0 = Math.log10(xmin), L1 = Math.log10(xmax);
  const X = v => v <= xmin ? STRIP_L + GAP * Math.max(0, v) / xmin : STRIP_L + GAP + span * (Math.log10(v) - L0) / (L1 - L0);
  const H = lanes.length * LANE_H + 34, Y = i => 14 + i * LANE_H;
  let g = `<svg class="rv-strip-svg" viewBox="0 0 ${W} ${H}" width="100%" height="${H}" role="img" aria-label="Event strip: from the fault to traffic back">`;
  for (let t = xmin; t <= xmax; t *= 10) g += `<line class="cv-grid" x1="${X(t).toFixed(1)}" y1="8" x2="${X(t).toFixed(1)}" y2="${H - 22}"/><text class="cv-tick" x="${X(t).toFixed(1)}" y="${H - 8}" text-anchor="${t === xmin ? "start" : "middle"}">${tms(t)}</text>`;
  g += `<text class="cv-tick" x="${STRIP_L + 3}" y="${H - 8}" text-anchor="end">0</text><text class="cv-tick" x="4" y="${H - 8}">after the fault ›</text>`;
  lanes.forEach((n, i) => g += `<text class="rv-lane" x="4" y="${Y(i) + 13}">${n === "probe" ? esc(`probe ${run.probe ? run.probe.node : ""}`) : esc(n)}</text><line class="rv-lane-l" x1="${STRIP_L}" y1="${Y(i) + 9}" x2="${W - 14}" y2="${Y(i) + 9}"/>`);
  const draw = (r, pin) => {
    if (!r) return "";
    let s = "";
    const off = pin ? 10 : 0, cls = pin ? "pin" : "";
    const b = backMs(r), stop = r.tiles && r.tiles.back === false ? (r.fault_ms || xmax) : b;
    const rs = r.restore;
    if (rs) s += `<line class="rv-rst ${cls}" x1="${X(r.fault_ms).toFixed(1)}" y1="8" x2="${X(r.fault_ms).toFixed(1)}" y2="${H - 22}"><title>${pin ? "pinned: " : ""}+${tms(r.fault_ms)} fault repaired</title></line>`;
    if (rs && rs.down_s > 0 && rs.stopped_ms != null) { const e = Math.min(rs.back_ms != null ? rs.back_ms : xmax, xmax);
      s += `<rect class="rv-out ${cls}" x="${X(rs.stopped_ms).toFixed(1)}" y="${Y(0) + 3 + off}" width="${Math.max(2, X(e) - X(rs.stopped_ms)).toFixed(1)}" height="7"><title>${pin ? "pinned: " : ""}after the repair: no answers for ${tms(rs.down_s * 1000)} (${rs.lost} probes lost)</title></rect>`; }
    if (stop) s += `<rect class="rv-out ${cls}" x="${X(0)}" y="${Y(0) + 3 + off}" width="${Math.max(2, X(Math.min(stop, xmax)) - X(0)).toFixed(1)}" height="7"><title>${pin ? "pinned: " : ""}no answers to the probe for ${tms(r.tiles.downtime_s * 1000)} (${r.tiles.lost} probes lost)</title></rect>`;
    s += `<line class="rv-fault ${cls}" x1="${X(0)}" y1="8" x2="${X(0)}" y2="${H - 22}"/>`;
    (r.events || []).forEach((e, k) => {
      if (e.kind === "fault" || e.kind === "restore") return;
      const i = ["back", "rlost", "rback", "settled"].includes(e.kind) ? 0 : lanes.indexOf(e.node);
      if (i < 0) return;
      const x = X(e.t_ms).toFixed(1), y = Y(i) + 9 + off;
      const sym = {bfd: "◆", adj: "■", flood: "▲", receipt: "●", spf: "Σ", route: "➜", back: "✔", vrrp: "★",
        radj: "□", rroute: "➜", wroute: "◇", rlost: "✖", rback: "✔", settled: "≡"}[e.kind] || "•";
      s += `<text class="rv-ev k-${e.kind} ${cls}" data-k="${pin ? "" : k}" x="${x}" y="${y + 4}" text-anchor="middle"><title>${pin ? "pinned: " : ""}+${tms(e.t_ms)} ${esc(e.text)} (${esc(e.src)})</title>${sym}</text>`;
    });
    return s;
  };
  g += draw(q, true) + draw(run, false);
  g += `<line class="rv-cursor" id="rvCursor" x1="${STRIP_L}" y1="8" x2="${STRIP_L}" y2="${H - 22}" visibility="hidden"/>`;
  return {svg: g + "</svg>", X, xmin, xmax};
}

function eventRows(run) {
  const out = [];
  for (const [k, e] of (run.events || []).entries()) {
    if (e.kind === "receipt") continue;
    let txt = esc(e.text);
    if (e.kind === "flood") {
      const f = (run.floods || []).find(f => f.origin === e.node && Math.abs(f.t_ms - e.t_ms) < 0.05);
      if (f) txt += ` ${f.receipts.map(x => `<span class="muted">▸</span> ${esc(x.node)} <span class="muted">+${tms(x.t_ms - f.t_ms)}</span>`).join(" ")}${f.missing.length ? ` <span class="bad">· not ${esc(f.missing.join(", "))}</span>` : ""}`;
    }
    out.push(`<tr data-k="${k}" class="k-${e.kind}"><td class="t">${e.kind === "fault" ? "0" : "+" + tms(e.t_ms)}</td><td>${txt}<div class="muted small">${esc(e.src)}</div></td></tr>`);
  }
  return out.join("");
}

function convBody(B, run, q, list) {
  const W = Math.max(460, (B.clientWidth || 760) - 24);
  const t = run.tiles || {}, pt = q && q.tiles;
  const v = trouble() ? null : RUNS.convVerdict(run, q);
  const levs = (run.levers || []).map(l => {
    const p = q && (q.levers || []).find(x => x.id === l.id);
    return `<span class="rv-chip ${p && p.text !== l.text ? "diff" : ""}">${l.id === "fault" ? "✂ " : ""}${esc(l.label)} <b>${esc(l.text)}</b>${p && p.text !== l.text ? ` <span class="muted">(pinned: ${esc(p.text)})</span>` : ""}</span>`;
  }).join("");
  const down = r => !r.tiles.back ? `not back in ${r.seconds} s` : tms(r.tiles.downtime_s * 1000);
  const detTxt = r => r.detection ? tms(r.detection.t_ms) : "–";
  const flTxt = r => r.flooded ? tms(r.flooded.ms) + (r.flooded.all ? "" : " (not all)") : "–";
  const tile = (label, val, sub, tip, pin) => `<div class="cv-tile" title="${esc(tip)}"><div class="l">${label}</div><div class="v">${val}</div>${sub ? `<div class="muted small">${sub}</div>` : ""}${q ? `<div class="pin">pinned: ${pin}</div>` : ""}</div>`;
  const det = run.detection, vrrp = run.protocol === "vrrp";
  const strip = stripSvg(run, q, W);
  B.innerHTML = `<div class="rv-bar">
      <select id="rvPick" title="Runs kept for this lab, newest last">${list.map((r, i) => `<option value="${r.id}" ${r.id === run.id ? "selected" : ""}>${esc(runName(r, i))}${r.fault ? " · " + esc(r.fault.label) : ""}${R.pinned && R.pinned.id === r.id ? " · pinned" : ""}</option>`).join("")}</select>
      <span class="spacer"></span>
      <button id="rvReplay" title="Walk through the events in order">▶ Replay</button>
      <button id="rvPin" title="Keep this run to compare the next ones with">${R.pinned && R.pinned.id === run.id ? "Pinned" : "Pin this run"}</button>${R.pinned ? `<button id="rvUnpin">Clear pin</button>` : ""}
    </div>
    <div class="rv-levs">${levs}</div>
    <div class="cv-tiles">
      ${tile("Downtime", down(run), run.probe ? `source ${esc(run.probe.node)}, destination ${esc(run.probe.dst)}` : "", `The longest stretch with no answers to the probe (100 pings a second${run.probe ? `, source ${run.probe.node}` : ""}): how long traffic was lost`, q ? down(q) : "")}
      ${tile(vrrp ? "Taken over in" : "Detected in", detTxt(run), det ? `${esc(howText(run, det.by))} on ${esc(det.node)}${det.seen === "lsa" ? ` (its new ${run.protocol === "isis" ? "LSP" : "LSA"} shows it)` : ""}` : "not measured", "From the fault to the first router declaring its neighbour down: its FRR log line, its first BFD packet saying Down, or (SR Linux, which keeps no log the run can read) the first new LSA it sent, which it can only send once it has noticed", q ? detTxt(q) + (q.detection ? ` (${howText(q, q.detection.by)})` : "") : "")}
      ${vrrp ? tile("New master", det ? esc(det.node) : "–", det ? `at +${tms(det.t_ms)}` : "no takeover seen", "The router whose first advertisement after the fault the recorder kept: it now owns the gateway's address and virtual MAC", q ? (q.detection ? esc(q.detection.node) : "–") : "")
        : tile("Flooded to all", flTxt(run), run.flooded ? esc(run.flooded.of) : "no new LSA seen", "From the first copy of the new LSA (or LSP) on any link to the last router receiving it, matched by its sequence number in the recorder's captures", q ? flTxt(q) : "")}
      ${tile("Probes lost", num(t.lost), t.sent ? `of ${num(t.sent)} sent` : "", "Pings that got no answer. The probe sends about 100 a second, so each one is about 10 ms of lost traffic", q ? num(pt.lost) : "")}
    </div>
    ${v ? `<details class="cv-why" ${R.whyOpen ? "open" : ""}><summary><b>${esc(v.head)}</b> <span class="cv-whyl">Why</span></summary>${v.why.map(x => `<p>${esc(x)}</p>`).join("")}</details>` : ""}
    <div class="rv-strip-wrap">${strip.svg}
      <div class="cv-legend small">${vrrp ? `<span>★ new master's first advertisement</span>` : `<span>◆ BFD down</span><span>■ adjacency down</span><span>▲ new LSA${run.protocol === "isis" ? "/LSP" : ""} sent</span><span>● a router has it</span><span>Σ SPF</span><span>➜ route changed</span>`}<span>✔ traffic back</span><span><span class="k rv-outk"></span>no answers</span>${run.restore ? `<span>┆ fault repaired</span><span>□ adjacency change after it</span><span>✖ lost again</span>${(run.restore.watch || []).length ? `<span>◇ a watched route changed</span>` : ""}<span>≡ back as before the fault</span>` : ""}${q ? `<span><span class="k pin"></span>pinned run (grey, under each lane)</span>` : ""}</div>
    </div>
    <table class="rv-events">${eventRows(run)}</table>
    <p class="muted small">Measured on ${esc(run.measured_on || "the lab")}. Each event says where it comes from.${vrrp ? " The new master is the first router whose advertisement for the virtual router the recorder kept after the fault; its sender is found by its source address, since every advertisement carries the virtual MAC." : ` Flood times are the first ${run.protocol === "isis" ? "LSP" : "LS Update"} per router carrying the new instance, matched by its sequence number. SR Linux routers show their flood receipts only: their logs, SPF runs and routes are out of the run's reach, so they are left out rather than guessed. A silent failure drops every packet on the link, the BFD packets saying Down too, so detection there comes from FRR's log.`}</p>`;
  $("#rvPick").onchange = e => { R.sel = +e.target.value; R.picked = true; body(); };
  const w = $("#rvBody .cv-why"); if (w) w.ontoggle = () => { R.whyOpen = w.open; };
  $("#rvPin").onclick = () => { R.pinned = run; store.set("pyite-viewer-runpin:" + LAB_ID, JSON.stringify(run)); body(); };
  const un = $("#rvUnpin"); if (un) un.onclick = () => { R.pinned = null; store.set("pyite-viewer-runpin:" + LAB_ID, ""); body(); };
  const hi = k => { $$("#rvBody [data-k]").forEach(n => n.classList.toggle("hot", n.dataset.k === String(k))); };
  $$("#rvBody .rv-events tr").forEach(tr => { tr.onmouseenter = () => hi(tr.dataset.k); tr.onmouseleave = () => hi(-1); });
  $("#rvReplay").onclick = () => replay(run, strip);
}

function replay(run, strip) {   // a cursor along the strip (log time, about 6 s), lighting each event as it passes
  const cur = $("#rvCursor"); if (!cur) return;
  cancelAnimationFrame(R.anim);
  const evs = (run.events || []).map((e, k) => [e, k]).filter(([e]) => e.kind !== "restore");
  const L0 = Math.log10(strip.xmin), L1 = Math.log10(strip.xmax), T = 6000, t0 = performance.now();
  $$("#rvBody [data-k]").forEach(n => n.classList.add("dim"));
  cur.setAttribute("visibility", "visible");
  const step = now => {
    const f = Math.min(1, (now - t0) / T), tm = f < 0.05 ? strip.xmin * f / 0.05 : Math.pow(10, L0 + (f - 0.05) / 0.95 * (L1 - L0)), x = strip.X(tm).toFixed(1);
    cur.setAttribute("x1", x); cur.setAttribute("x2", x);
    for (const [e, k] of evs) if (e.t_ms <= tm) $$(`#rvBody [data-k="${k}"]`).forEach(n => { if (n.classList.contains("dim")) { n.classList.remove("dim"); n.classList.add("hot"); setTimeout(() => n.classList.remove("hot"), 900); } });
    if (f < 1) R.anim = requestAnimationFrame(step);
    else { cur.setAttribute("visibility", "hidden"); $$("#rvBody [data-k]").forEach(n => n.classList.remove("dim")); }
  };
  R.anim = requestAnimationFrame(step);
}

RUNS.providers.push({id: "classes", active: () => !!viewHas("runs") && !viewHas("timeline"),
  start() { body(); }, stop() {}, load() { loadResults(); }, render() { body(); }, runDone() { body(); }});

addEventListener("resize", () => { if (R.on && R.prov && R.prov.id === "classes") body(); });
})();
