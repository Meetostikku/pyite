// viewer-timeline.js: TCP in the Runs tab (viewer-runs.js) for labs whose `views:` has `timeline: tcp`
// (user, 2026-12-06; folded into Runs the same day: Connections' ladder is the Ladder mode, Performance is
// Results, Conditions are the levers on the strip above). Every TCP connection the recorder kept in the
// last 5 minutes (GET /api/labs/<id>/connections, labctl/pyite/conversations.py), one picked at a time,
// drawn as a ladder of segments between the client's and the server's lanes, with each end's TCP state.
// Sequence numbers are relative (raw on request). Click a segment to read it field by field.
"use strict";
(() => {
const T = {on: false, body: null, data: null, sel: null, picked: false, seg: null, raw: false, timer: null,
  mode: "ladder", pinned: null};   // mode: ladder | perf (Results); pinned: another connection's perf, to compare with
const ROW = 30, TOP = 46;
// the TCP ladder: `timeline: tcp` (or a bare timeline); other protocols' ladders are viewer-ladder.js
const has = () => (V.lab.views || []).some(v => v === "timeline" || (v && typeof v === "object" && "timeline" in v && [].concat(v.timeline ?? "tcp").includes("tcp")));

RUNS.providers.push({id: "tcp", active: has,
  start(body) { T.on = true; T.body = body; clearInterval(T.timer); render(); load(); T.timer = setInterval(() => { if (!document.hidden) load(); }, 2000); },
  stop() { T.on = false; clearInterval(T.timer); T.timer = null; },
  load, render: () => render(),
  runDone() { T.picked = false; T.mode = "perf"; load(); },   // follow the newest connection: the run just made
});

async function load() {
  let d;
  try { d = await api(`/labs/${encodeURIComponent(LAB_ID)}/connections`); }
  catch (e) { d = {error: e.message, connections: []}; }
  const key = JSON.stringify(d);
  if (key === T.key && T.data) return;   // nothing new: don't redraw (a redraw loses the reader's place, #92)
  T.key = key; T.data = d;
  const list = T.data.connections || [];
  if (!T.picked || !list.some(c => c.id === T.sel)) { T.sel = list.length ? list[list.length - 1].id : null; T.picked = false; }
  render();
}

// ---------------------------------------------------------------- words
const who = (c, side) => { const e = c[side]; return e.node || e.addr; };
// "client", or "client · pc1" when the node has a name of its own
const role = (c, side) => who(c, side) === side ? side : `${side} · ${who(c, side)}`;
const ep = (c, side) => `${who(c, side)} ${c[side].addr} port ${c[side].port}`;
const sideOf = (s, c) => s.dir === "c2s" ? ["client", "server"] : ["server", "client"];
const kb = n => n >= 10240 ? `${(n / 1024).toFixed(0)} KB` : n >= 1024 ? `${(n / 1024).toFixed(1)} KB` : `${n} B`;
const ms = v => v == null ? "–" : v >= 1000 ? `${(v / 1000).toFixed(2)} s` : `${v.toFixed(v < 10 ? 1 : 0)} ms`;
// SYN-ACK, FIN-ACK and RST-ACK by their usual names; PSH left out unless it is alone
function flagName(s) {
  const f = s.flags.filter(x => x !== "PSH" || s.flags.length === 1);
  const main = ["SYN", "FIN", "RST"].find(x => f.includes(x));
  if (main && f.includes("ACK")) return [`${main}-ACK`, ...f.filter(x => x !== main && x !== "ACK")].join(" ");
  return f.join(" ") || "(no flags)";
}
const num = (s, k) => T.raw ? s["raw_" + k] : s[k];
function label(s) {
  const p = [flagName(s), `seq ${num(s, "seq")}`];
  if (s.len) p.push(`len ${s.len}`);
  if (s.ack != null) p.push(`ack ${num(s, "ack")}`);
  if (s.flags.includes("SYN")) {
    const o = s.opts || {};
    if (o.mss) p.push(`MSS ${o.mss}`);
    if (o.wscale != null) p.push(`wscale ${o.wscale}`);
    if (o.sack_ok) p.push("SACK");
  } else p.push(`win ${s.win}`);
  return p.join(" · ");
}
const kind = s => s.flags.includes("RST") ? "rst" : s.notes.includes("retransmission") ? "re"
  : s.notes.some(n => n.startsWith("duplicate ACK") || n === "zero window") ? "dup"
  : s.flags.includes("SYN") || s.flags.includes("FIN") ? "ctl" : s.len ? "data" : "ack";

function explain(c, s, i) {
  const [me, peer] = sideOf(s, c), f = s.flags, o = s.opts || {}, out = [];
  const opts = [o.mss && `MSS ${o.mss} (the largest segment it will take)`, o.wscale != null && `window scale ${o.wscale} (windows are multiplied by ${2 ** o.wscale})`,
    o.sack_ok && "SACK permitted (it can say exactly which blocks arrived)", o.ts && "timestamps (to measure the round trip on every segment)"].filter(Boolean);
  if (f.includes("RST")) out.push(`A reset: the ${me} aborts the connection at once, with no closing handshake. Both ends go to CLOSED.`);
  else if (f.includes("SYN") && !f.includes("ACK")) out.push(`Opens the connection. The ${me} picks its initial sequence number (ISN): raw ${s.raw_seq}, shown as 0. The SYN itself uses one sequence number.`,
    opts.length ? `It offers: ${opts.join("; ")}.` : "It offers no options.");
  else if (f.includes("SYN")) out.push(`The ${me} accepts. Its own ISN is raw ${s.raw_seq}, shown as 0. Acknowledgment ${num(s, "ack")} is the ${peer}'s ISN + 1: the SYN used one sequence number.`,
    opts.length ? `It answers with: ${opts.join("; ")}. An option works only if both SYNs carry it.` : "It answers with no options.");
  else if (f.includes("FIN")) out.push(`The ${me} has no more data to send: this FIN closes its half of the connection. The ${peer} can still send. The FIN uses one sequence number.`);
  else if (s.len) out.push(`Carries ${s.len} bytes of the ${me}'s data: sequence numbers ${num(s, "seq")} to ${T.raw ? (s.raw_seq + s.len - 1) % 2 ** 32 : s.seq + s.len - 1}.`);
  else {
    const prev = c.segments.slice(0, i).reverse().find(x => x.dir !== s.dir);
    if (prev && prev.flags.includes("SYN") && prev.flags.includes("ACK") && s.ack === 1) out.push(`Completes the three-way handshake: acknowledgment 1 confirms the ${peer}'s SYN. Both ends are now ESTABLISHED.`);
    else out.push(`Carries no data. Acknowledgment ${num(s, "ack")}: the ${me} has received every byte of the ${peer}'s data before it.`);
  }
  if (s.ack != null && s.ack > 1 && (s.len || f.includes("FIN")) && !f.includes("SYN")) out.push(`It also acknowledges the ${peer}'s data before ${num(s, "ack")}.`);
  if (!f.includes("SYN")) out.push(`Window ${s.win} bytes: how much more data the ${me} can take before its buffer is full${c.wscale ? ` (the header carries ${s.win >> c.wscale[s.dir === "c2s" ? 0 : 1]}, scaled by the window scale both SYNs agreed)` : ""}.`);
  for (const n of s.notes) {
    if (n === "retransmission") {
      // which mechanism: three or more duplicate ACKs for these bytes just before it (fast retransmit), or the timer
      const dups = c.segments.slice(Math.max(0, i - 40), i).filter(x => x.dir !== s.dir && x.ack === s.seq && x.notes.some(m => m.startsWith("duplicate ACK"))).length;
      out.push(dups >= 3
        ? `<b>Fast retransmit:</b> these sequence numbers were sent before and lost. The ${peer} sent ${dups} duplicate ACKs asking for byte ${num(s, "seq")}; after three, the ${me} resends at once instead of waiting for its timer.`
        : `<b>Retransmission after a timeout:</b> these sequence numbers were sent before and not acknowledged in time. The ${me}'s retransmission timer (RTO) ran out, so it sent them again${dups ? ` (only ${dups} duplicate ACK${dups > 1 ? "s" : ""} came back: not enough for a fast retransmit)` : ""}.`);
    }
    else if (n.startsWith("duplicate ACK")) out.push(`<b>${esc(n[0].toUpperCase() + n.slice(1))}:</b> the same acknowledgment again. Data arrived out of order, so the ${me} is still missing the byte at ${num(s, "ack")}. Three duplicates make the ${peer} resend it at once (fast retransmit).`);
    else if (n === "zero window") out.push(`<b>Zero window:</b> the ${me}'s buffer is full. The ${peer} must stop sending until a window update.`);
    else out.push(`<b>${esc(n)}.</b>`);
  }
  return out;
}

// ---------------------------------------------------------------- drawing
// Redraw, keeping where the reader had scrolled the ladder, the segment detail and Results (#92).
const SCROLLERS = ["#cvLadder", ".cv-detail", "#cvPerf"];
function render() {
  const B = T.body; if (!B || !T.on) return;
  const kept = [[B, B.scrollTop, B.scrollLeft], ...SCROLLERS.map(q => B.querySelector(q)).filter(Boolean).map(e => [e, e.scrollTop, e.scrollLeft])];
  const sel = q => kept.find(([e]) => e !== B && e.matches(q));
  draw();
  for (const q of SCROLLERS) { const k = sel(q), e = B.querySelector(q); if (k && e) { e.scrollTop = k[1]; e.scrollLeft = k[2]; } }
  B.scrollTop = kept[0][1]; B.scrollLeft = kept[0][2];
}
function draw() {
  const B = T.body; if (!B || !T.on) return;
  const d = T.data, list = (d && d.connections) || [];
  const running = V.startup ? V.startup.running : true;
  if (!d) { B.innerHTML = `<div class="cv-empty muted">Loading connections…</div>`; return; }
  if (d.error) { B.innerHTML = `<div class="cv-empty muted">Could not read the connections: ${esc(d.error)}</div>`; return; }
  if (!list.length) {
    B.innerHTML = `<div class="cv-empty"><b>No TCP connection in the last 5 minutes.</b><br><span class="muted">${running
      ? `${RUNS.levers ? "Press ▶ Run above, or run" : "Run"} a test in Tests that opens one, or any command that does: it appears here within two seconds.`
      : "Start the lab, then run a test that opens a connection."}</span></div>`;
    return;
  }
  const c = list.find(x => x.id === T.sel) || list[list.length - 1];
  const now = d.now;
  const opt = x => `<option value="${esc(x.id)}" ${x.id === c.id ? "selected" : ""}>${esc(`${who(x, "client")}:${x.client.port} → ${who(x, "server")}:${x.server.port} · ${x.state} · ${Math.max(0, Math.round(now - x.start))} s ago`)}</option>`;
  const pills = [
    `<span class="pill cv-${c.state}">${c.state === "closed" ? `closed by the ${c.closed_by}` : c.state === "reset" ? `reset by the ${c.reset_by}` : c.state}</span>`,
    c.rtt_ms != null ? `<span class="pill" title="SYN to SYN-ACK, on the client's link">round trip ${ms(c.rtt_ms)}</span>` : "",
    `<span class="pill" title="Data bytes each side sent">client ${kb(c.bytes.client)} · server ${kb(c.bytes.server)}</span>`,
    c.retransmissions ? `<span class="pill cv-bad">${c.retransmissions} retransmission${c.retransmissions > 1 ? "s" : ""}</span>` : "",
    c.duplicate_acks ? `<span class="pill cv-warn">${c.duplicate_acks} duplicate ACK${c.duplicate_acks > 1 ? "s" : ""}</span>` : "",
    `<span class="pill">${ms(c.duration_ms)}</span>`,
  ].join("");
  const segs = c.segments, more = c.segments_total - segs.length;
  if (T.seg == null || T.seg >= segs.length || T.segConn !== c.id) { T.seg = 0; T.segConn = c.id; }
  const perfOk = c.perf && c.perf.stats && c.perf.stats.bytes_acked > 0;
  const mode = perfOk ? T.mode : "ladder";
  B.innerHTML = `<div class="cv-bar">
      <select id="cvPick" title="Connections from the last 5 minutes, newest last">${list.map(opt).join("")}</select>
      <span class="seg cv-mode"><button data-m="ladder" class="${mode === "ladder" ? "on" : ""}">Ladder</button><button data-m="perf" class="${mode === "perf" ? "on" : ""}" ${perfOk ? "" : "disabled title='No data was acknowledged in this connection'"}>Results</button></span>
      ${mode === "ladder" ? `<label class="cv-raw" title="Relative numbers count from each side's ISN, as Wireshark shows them; raw numbers are what the header carries"><input type="checkbox" id="cvRaw" ${T.raw ? "checked" : ""}> Raw sequence numbers</label>` : ""}
    </div>
    <div class="cv-pills" ${mode === "perf" ? "hidden" : ""}>${pills}${c.handshake_seen ? "" : `<span class="pill cv-warn" title="The recorder joined after the SYN: numbers count from the first segment it saw">handshake not recorded</span>`}</div>
    ${mode === "perf" ? `<div class="cv-perf" id="cvPerf">${perfHtml(c)}</div>` : `<div class="cv-body"><div class="cv-ladder" id="cvLadder">${ladder(c)}${more > 0 ? `<div class="muted cv-more">and ${more} more segments, not drawn (the counts above include them)</div>` : ""}</div>
    <div class="cv-detail" id="cvDetail">${detail(c, T.seg)}</div></div>`}`;
  $("#cvPick").onchange = e => { T.sel = e.target.value; T.picked = true; T.seg = null; render(); };
  const raw = $("#cvRaw"); if (raw) raw.onchange = e => { T.raw = e.target.checked; render(); };
  $$(".cv-mode button").forEach(b => b.onclick = () => { T.mode = b.dataset.m; render(); });
  $$("#cvLadder [data-seg]").forEach(g => g.onclick = () => { T.seg = +g.dataset.seg; render(); });
  wirePerf(c);
  // the ladder is sized from its column, which exists only once drawn: draw again if the first guess was off
  const L = $("#cvLadder"), sv = L && L.querySelector("svg.cv-svg");
  if (sv && !T.refit && Math.abs(+sv.getAttribute("width") - Math.max(420, L.clientWidth - 8)) > 4) { T.refit = true; render(); T.refit = false; }
}

// ---------------------------------------------------------------- performance (user, 2026-12-06: teach windowing,
// latency, jitter and loss by what they do to one connection, and compare a run against a pinned one)
const KB = n => n == null ? "–" : n >= 1048576 ? `${(n / 1048576).toFixed(1)} MB` : `${(n / 1024).toFixed(n < 10240 ? 1 : 0)} KB`;
// Plain words first (user, 2026-12-06: "what the heck is goodput"): the term is kept in the hover note
function verdict(p) {
  const s = p.stats, why = [];
  let head;
  const lossy = p.retransmissions_ms.length > 0, queued = s.rtt_min_ms != null && s.rtt_max_ms - s.rtt_min_ms > Math.max(5, s.rtt_min_ms * 0.5);
  // A full window out (Linux's tcpi_rwnd_limited; RFC 9293 §3.8.6: never more than the offered window
  // unacknowledged) is not the same as the window setting the rate (#551). In flight = rate × round trip
  // (Little's law), so when the window was more than 1.5× what the path holds at the rate achieved
  // (pipe_bytes: rate × lowest round trip, the bandwidth-delay product of RFC 7323 §1.1), the rest sat in
  // the bottleneck's queue and a bigger window would only lengthen it: the link sets the pace. 1.5 is the
  // same line as `queued` (round trip grown by half the lowest); a truly window-bound flow sits near 1
  // (headers, which goodput leaves out, and delayed ACKs add a few percent). The queue must show, too: a
  // receiver that reads slowly leaves the rate low with no queue, and there the window does set the pace.
  const full = s.window_limited != null && s.window_limited >= 0.5;
  const overPipe = full && queued && s.pipe_bytes && s.rwnd_limited_avg != null && s.rwnd_limited_avg > 1.5 * s.pipe_bytes;
  if (full && !overPipe) {
    head = "The receiver's window holds this connection back.";
    why.push(`For ${Math.round(s.window_limited * 100)}% of the time the ${p.side} had a full window of data out and had to wait for acknowledgments before sending more. The window (up to ${KB(s.rwnd_max)}) is ${s.bdp_bytes && s.rwnd_max < s.bdp_bytes ? `smaller than the window this path needs (${KB(s.bdp_bytes)}, its speed × its round trip): a bigger window, or window scaling, would carry more` : "what sets the pace"}.`);
  } else if (lossy) {
    head = queued ? "Loss and queueing hold this connection back." : "Loss holds this connection back.";
    why.push(`${p.retransmissions_ms.length} segment${p.retransmissions_ms.length > 1 ? "s were" : " was"} lost and sent again. After each loss the ${p.side}'s congestion control cuts how much data it keeps out at once, so the "sent, not yet acknowledged" line drops and climbs again: TCP's sawtooth.`);
  } else if (overPipe) {
    head = "The path's speed and its queue set the pace.";
    why.push(`For ${Math.round(s.window_limited * 100)}% of the time the ${p.side} had the receiver's whole window out (Linux counts this as rwnd_limited), but that window (about ${KB(s.rwnd_limited_avg)}) is more than the path holds at this speed (${KB(s.pipe_bytes)}: the data rate × the lowest round trip). The other ${KB(s.rwnd_limited_avg - s.pipe_bytes)} waited in a router's queue, so a bigger window would only make the queue longer: the narrowest link sets the pace, and nothing was lost.`);
  } else {
    head = queued ? "The path's speed and its queue set the pace." : "The path's speed sets the pace.";
    why.push(`The ${p.side} never filled the receiver's window and nothing was lost: it sent as fast as the narrowest link allowed.`);
  }
  if (queued) why.push(`The round trip grew from ${ms(s.rtt_min_ms)} to as much as ${ms(s.rtt_max_ms)}. The extra is mostly waiting in a router's queue in front of the slow link (bufferbloat), plus any jitter on the link. TCP's retransmission timer must allow for the worst of it.`);
  if (s.jitter_ms != null && s.jitter_ms >= 2) why.push(`Jitter, how much one round trip differs from the next, averages ${ms(s.jitter_ms)}. When jitter reorders segments the receiver sends duplicate acknowledgments, and the sender may resend data that was never lost.`);
  return {head, why};
}
const chart = (title, unit, w, h, series, opts = {}) => RUNS.chart(title, unit, w, h, series, {xfmt: ms, ...opts});
// the levers a run of the Runs tab set, for the connection it opened (matched by time)
function runOf(c) {
  return RUNS.results.slice().reverse().find(r => r.kind === "command" && c.start >= r.started - 1 && c.start <= (r.ended || r.started + 60) + 1) || null;
}
function perfSeries(p) {
  const at = k => k * p.bin_ms;
  return {
    good: p.goodput_mbit.map((v, k) => [at(k), v]),
    rtt: p.rtt_ms.map((v, k) => v && [at(k), v[1]]).filter(Boolean),
    band: p.rtt_ms.map((v, k) => v && [at(k), v[0], v[2]]).filter(Boolean),
    flight: p.in_flight.map((v, k) => [at(k), v / 1024]),
    rwnd: p.rwnd.map((v, k) => v != null && [at(k), v / 1024]).filter(Boolean),
  };
}
function perfHtml(c) {
  const p = c.perf, s = p.stats, q = T.pinned && T.pinned.id !== c.id ? T.pinned : null;
  const W = Math.max(420, ((T.body || {}).clientWidth || 700) - 24);
  const a = perfSeries(p), b = q && perfSeries(q.perf);
  const xmax = Math.max(p.goodput_mbit.length, q ? q.perf.goodput_mbit.length * q.perf.bin_ms / p.bin_ms : 0) * p.bin_ms;
  const marks = [...p.duplicate_acks_ms.map(t => ({t, cls: "dup", title: `duplicate acknowledgment at ${ms(t)}`})),
    ...p.retransmissions_ms.map(t => ({t, cls: "re", title: `segment sent again at ${ms(t)}: click to see it on the ladder`}))];
  const pin = (k, f) => q && q.perf.stats[k] != null ? `<div class="pin">pinned: ${f(q.perf.stats[k])}</div>` : "";
  const mbit = v => `${v.toFixed(1)} Mbit/s`, pct = v => `${Math.round(v * 100)}%`;
  const tile = (label, v, tip, k, f) => `<div class="cv-tile" title="${esc(tip)}"><div class="l">${label}</div><div class="v">${v}</div>${k ? pin(k, f) : ""}</div>`;
  const rtt = s.rtt_min_ms == null ? "–" : Math.round(s.rtt_max_ms) - Math.round(s.rtt_min_ms) < 2 ? ms(s.rtt_avg_ms) : `${Math.round(s.rtt_min_ms)}–${ms(s.rtt_max_ms)}`;
  const v = verdict(p), other = p.side === "client" ? "server" : "client";
  const row = (k, label, val, f, tip) => `<tr title="${esc(tip)}"><td>${label}</td><td>${val == null ? "–" : f(val)}${q && q.perf.stats[k] != null ? ` <span class="muted">(pinned: ${f(q.perf.stats[k])})</span>` : ""}</td></tr>`;
  const run = runOf(c), qrun = q && q.levers;
  const levs = run ? `<div class="rv-levs">${run.levers.map(l => { const p = qrun && qrun.find(x => x.id === l.id), d = p && p.text !== l.text;
    return `<span class="rv-chip ${d ? "diff" : ""}">${esc(l.label)} <b>${esc(l.text)}</b>${d ? ` <span class="muted">(pinned: ${esc(p.text)})</span>` : ""}</span>`; }).join("")}</div>` : "";
  return `${levs}<div class="cv-tiles">
      ${tile("Data delivered", s.goodput_mbit == null ? "–" : mbit(s.goodput_mbit), "Goodput: new data the receiver acknowledged, per second. Data sent twice counts once, headers not at all.", "goodput_mbit", mbit)}
      ${tile("Round trip", rtt, "From each data segment to the acknowledgment that covers it: lowest to highest", "rtt_avg_ms", x => `avg ${ms(x)}`)}
      ${tile("Jitter", s.jitter_ms == null ? "–" : ms(s.jitter_ms), "How much one round trip differs from the next, on average", "jitter_ms", ms)}
      ${tile("Sent again", String(p.retransmissions_ms.length), "Segments lost on the way and sent a second time (retransmissions)")}
    </div>
    <details class="cv-why" ${T.whyOpen ? "open" : ""}><summary><b>${esc(v.head)}</b> <span class="cv-whyl">Why</span></summary>
      ${v.why.map(x => `<p>${x}</p>`).join("")}
      <table class="cv-fields cv-stats">
        ${row("rtt_min_ms", "Round trip, lowest", s.rtt_min_ms, ms, "The path's delay with empty queues")}
        ${row("rtt_avg_ms", "Round trip, average", s.rtt_avg_ms, ms, "")}
        ${row("rtt_max_ms", "Round trip, highest", s.rtt_max_ms, ms, "Queueing and jitter add to the lowest")}
        ${row("window_limited", "Time waiting on a full window", s.window_limited, pct, "Share of the time a full receive window was out, unacknowledged")}
        ${row("bdp_bytes", "Window this path needs", s.bdp_bytes, KB, "Bandwidth-delay product: the path's speed × its lowest round trip")}
        ${row("rwnd_max", `Largest window the ${other} offered`, s.rwnd_max, KB, "The receive window: how much the receiver can take before its buffer is full")}
      </table>
      <p class="muted">Measured on ${esc(c.perf_link)}, the link nearest the ${esc(p.side)}, which is sending the data.</p>
    </details>
    <div class="cv-charts">
      ${chart("Data delivered per second", "Mbit/s", W, 104, [b && {pts: b.good, cls: "pin"}, {pts: a.good, cls: "good"}].filter(Boolean), {marks, xmax, tip: "Goodput"})}
      ${chart("Round trip (line: average, shading: lowest to highest)", "ms", W, 104, [b && {pts: b.rtt, cls: "pin"}, {band: a.band, cls: "rtt"}, {pts: a.rtt, cls: "rtt"}].filter(Boolean), {marks, xmax})}
      ${chart(`Data sent but not yet acknowledged, and the ${other}'s receive window`, "KB", W, 120, [b && {pts: b.flight, cls: "pin"}, {pts: a.rwnd, cls: "rwnd"}, {pts: a.flight, cls: "flight"}].filter(Boolean), {marks, xmax, tip: "Bytes in flight against the receive window"})}
      <div class="cv-legend"><span><span class="k good"></span>this run</span><span><span class="k rwnd"></span>receive window</span><span><span class="k re"></span>sent again</span><span><span class="k dup"></span>duplicate acknowledgment</span>
        ${q ? `<span><span class="k pin"></span>pinned run</span>` : ""}<span class="cv-pbtns"><button id="cvPin" title="Keep this run's lines to compare the next run with">${T.pinned && T.pinned.id === c.id ? "Pinned" : "Pin this run"}</button>${T.pinned ? `<button id="cvUnpin">Clear pin</button>` : ""}</span></div>
    </div>`;
}
function wirePerf(c) {
  const w = $(".cv-why"); if (w) w.ontoggle = () => { T.whyOpen = w.open; };
  const pin = $("#cvPin"); if (pin) pin.onclick = () => { const r = runOf(c); T.pinned = {id: c.id, client: c.client, server: c.server, perf: c.perf, levers: r ? r.levers : null}; store.set("pyite-viewer-pin:" + LAB_ID, JSON.stringify(T.pinned)); render(); };
  const un = $("#cvUnpin"); if (un) un.onclick = () => { T.pinned = null; store.set("pyite-viewer-pin:" + LAB_ID, ""); render(); };
  $$("#cvPerf .cv-mark").forEach(m => m.onclick = () => {   // a loss mark: that moment on the ladder
    const t = +m.dataset.t, k = c.segments.findIndex(x => x.t >= t - 0.05);
    if (k >= 0) { T.mode = "ladder"; T.seg = k; render(); requestAnimationFrame(() => { const r = $(`#cvLadder [data-seg="${k}"]`); if (r) $("#cvLadder").scrollTop = r.getBBox().y - 120; }); }
  });
}
try { const v = JSON.parse(store.get("pyite-viewer-pin:" + LAB_ID, "") || "null"); if (v && v.perf) T.pinned = v; } catch {}

function ladder(c) {
  const W = Math.max(420, ($("#cvLadder") || T.body).clientWidth - 8 || 600);
  const xc = 120, xs = W - 96, mid = (xc + xs) / 2, segs = c.segments;
  const H = TOP + segs.length * ROW + 16;
  // each state change sits on the row of the segment that caused it
  const at = st => { let k = segs.findIndex(s => s.t >= st.t - 0.0005); return k < 0 ? segs.length - 1 : k; };
  const marks = {};
  for (const st of c.states) (marks[at(st)] ||= []).push(st);
  let svg = `<svg class="cv-svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="TCP ladder">
    <text class="cv-lane" x="${xc}" y="16" text-anchor="middle">${esc(role(c, "client"))}</text>
    <text class="cv-sub" x="${xc}" y="30" text-anchor="middle">${esc(c.client.addr)} port ${c.client.port}</text>
    <text class="cv-lane" x="${xs}" y="16" text-anchor="middle">${esc(role(c, "server"))}</text>
    <text class="cv-sub" x="${xs}" y="30" text-anchor="middle">${esc(c.server.addr)} port ${c.server.port}</text>
    <line class="cv-life" x1="${xc}" y1="${TOP - 8}" x2="${xc}" y2="${H - 6}"/><line class="cv-life" x1="${xs}" y1="${TOP - 8}" x2="${xs}" y2="${H - 6}"/>`;
  segs.forEach((s, i) => {
    const y = TOP + i * ROW, c2s = s.dir === "c2s", x1 = c2s ? xc : xs, x2 = c2s ? xs : xc, k = kind(s);
    svg += `<g class="cv-row ${k} ${i === T.seg ? "sel" : ""}" data-seg="${i}">
      <rect class="cv-hit" x="0" y="${y - 4}" width="${W}" height="${ROW}"/>
      <text class="cv-t" x="4" y="${y + 13}">${esc(ms(s.t))}</text>
      <line class="cv-arrow" x1="${x1}" y1="${y + 6}" x2="${x2 + (c2s ? -6 : 6)}" y2="${y + 18}" marker-end="url(#cvHead-${k})"/>
      <text class="cv-lbl" x="${mid}" y="${y + 8}" text-anchor="middle">${esc(label(s))}${s.notes.length ? ` · ${esc(s.notes[0])}` : ""}</text>`;
    for (const st of marks[i] || []) {
      const left = st.side === "client";
      svg += `<text class="cv-state" x="${left ? xc - 8 : xs + 8}" y="${y + (left === c2s ? 8 : 20)}" text-anchor="${left ? "end" : "start"}">${esc(st.state)}</text>`;
    }
    svg += `</g>`;
  });
  const heads = ["ctl", "data", "ack", "re", "dup", "rst"].map(k => `<marker id="cvHead-${k}" class="cv-head ${k}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z"/></marker>`).join("");
  return svg.replace(/(<svg[^>]*>)/, `$1<defs>${heads}</defs>`) + `</svg>`;
}

function detail(c, i) {
  const s = c.segments[i]; if (!s) return "";
  const [me, peer] = sideOf(s, c), o = s.opts || {};
  const row = (k, v) => v === "" || v == null ? "" : `<tr><td>${k}</td><td>${v}</td></tr>`;
  const states = c.states.filter(st => Math.abs(st.t - s.t) < 0.0005).map(st => `the ${st.side} moves to <b>${esc(st.state)}</b>`);
  return `<div class="hh">${esc(flagName(s))} <span class="muted">· ${esc(ms(s.t))} after the first segment</span></div>
    <table class="cv-fields">
      ${row("Source", esc(ep(c, me)))}
      ${row("Destination", esc(ep(c, peer)))}
      ${row("Flags", esc(s.flags.join(", ")))}
      ${row("Sequence number", `${s.seq} <span class="muted">(raw ${s.raw_seq})</span>`)}
      ${row("Acknowledgment number", s.ack == null ? "" : `${s.ack} <span class="muted">(raw ${s.raw_ack})</span>`)}
      ${row("Data length", `${s.len} bytes`)}
      ${row("Window", s.flags.includes("SYN") ? `${s.win} bytes (not scaled in a SYN)` : `${s.win} bytes`)}
      ${row("Options", [o.mss && `MSS ${o.mss}`, o.wscale != null && `window scale ${o.wscale}`, o.sack_ok && "SACK permitted", o.sack && `SACK ${(T.raw ? o.raw_sack : o.sack).map(b => b.join("–")).join(", ")} (blocks that arrived beyond the gap)`, o.ts && `timestamps ${o.ts.join(" / ")}`].filter(Boolean).map(esc).join(", "))}
    </table>
    <div class="hh">What this segment does</div>
    ${explain(c, s, i).map(p => `<p>${p}</p>`).join("")}
    ${states.length ? `<p>With it, ${states.join(", and ")}.</p>` : ""}
    <p class="muted">Seen on ${esc(c.link)}, the link nearest the client: the ${c.client.node ? esc(c.client.node) : "client"}'s side of the network.</p>`;
}

addEventListener("resize", () => { if (T.on) render(); });
})();
