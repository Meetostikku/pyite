// viewer-ladder.js: a protocol's exchanges as a ladder, in the Runs tab (Experiments), for labs whose `views:`
// has `timeline: arp` (or another protocol with a ladder, or a list of them). D-ladder, VISUALIZATION_PLAN.md §6b; built
// like the TCP ladder (viewer-timeline.js): every exchange the recorder kept in the last 5 minutes
// (GET /api/labs/<id>/exchanges?proto=…, labctl/pyite/exchanges.py), one picked at a time, drawn as messages
// between the lanes of the nodes taking part, each node's state beside its lane. Click a message to read its
// fields, what it does, the links it was recorded on, and its full decode. A lab's `streams:` (syslog,
// IPFIX) get tabs in the same bar, drawn by viewer-streams.js.
"use strict";
(() => {
const X = {on: false, body: null, proto: null, data: null, sel: null, picked: false, msg: 0, timer: null, dec: null};
const ROW = 34, TOP = 50;
// Each protocol's tab name and hint come from its descriptor (labctl/pyite/decoders/, in the exchanges
// answer's `ladders`); these are the ones known before the first answer arrives.
const NAMES = {arp: "ARP", dhcp: "DHCP", dns: "DNS", icmp: "Ping and traceroute", bgp: "BGP"};
const HOW = {
  arp: "On a host, empty its ARP cache (<code>ip neigh flush dev eth1</code>) and ping a neighbor",
  dhcp: "Have a client ask for a lease again (the workbook shows how)",
  dns: "Look a name up on a client (<code>dig</code> or <code>host</code>)",
  icmp: "Run <code>ping</code> or <code>traceroute</code> on a host",
  bgp: "Reset a session on a router (<code>clear bgp *</code> or <code>clear ip bgp *</code>)",
};
const protos = () => {
  const out = [];
  for (const v of V.lab.views || []) if (v && typeof v === "object" && "timeline" in v)
    for (const p of [].concat(v.timeline)) if (p && p !== "tcp" && !out.includes(p)) out.push(p);   // labctl validate checks the names
  for (const p of STREAMS.protos()) if (!out.includes(p)) out.push(p);
  return out;
};
const isStream = p => STREAMS.protos().includes(p);
const nameOf = p => (isStream(p) ? STREAMS.names[p] : NAMES[p]) || p;
const viewHas = k => (V.lab.views || []).some(v => v === k || (v && typeof v === "object" && k in v));

RUNS.providers.push({id: "ladder", active: () => protos().length > 0 && !viewHas("runs"),
  // a lab with runs as well (#1476): the Runs tab offers this ladder as a second mode (viewer-runs.js)
  usable: () => protos().length > 0, label: () => protos().map(p => NAMES[p]).join(", "),
  start(body) {
    X.on = true; X.body = body; X.proto = X.proto || store.get("pyite-viewer-ladder:" + LAB_ID, "") || protos()[0];
    if (!protos().includes(X.proto)) X.proto = protos()[0];
    clearInterval(X.timer); render(); load(); X.timer = setInterval(() => { if (!document.hidden) load(); }, 2000);
  },
  stop() { X.on = false; clearInterval(X.timer); X.timer = null; },
  load, render: () => render(), runDone() { load(); },
});

async function load() {
  const proto = X.proto;
  if (isStream(proto)) {
    const d = await STREAMS.load(proto);
    if (proto !== X.proto) return;
    const k = STREAMS.key(d);
    if (k === X.key && X.data) { X.data.now = d.now; return; }
    X.key = k; X.data = d; render(); return;
  }
  let d;
  try { d = await api(`/labs/${encodeURIComponent(LAB_ID)}/exchanges?proto=${encodeURIComponent(proto)}`); }
  catch (e) { d = {error: e.message, exchanges: []}; }
  for (const [p, l] of Object.entries(d.ladders || {})) { NAMES[p] = l.name; HOW[p] = l.how; }
  if (proto !== X.proto) return;
  const key = JSON.stringify(d.exchanges || d.error);
  if (key === X.key && X.data) return;    // nothing new: don't redraw (a redraw loses the reader's place, #92)
  X.key = key; X.data = d;
  const list = d.exchanges || [];
  if (!X.picked || !list.some(x => x.id === X.sel)) { X.sel = list.length ? list[list.length - 1].id : null; X.picked = false; }
  render();
}

const ms = v => v == null ? "–" : v >= 1000 ? `${(v / 1000).toFixed(2)} s` : v > 0 && v < 1 ? `${Math.round(v * 1000)} µs` : `${v.toFixed(v < 10 ? 1 : 0)} ms`;
// server words may carry <b>; everything else, packet data included, is escaped
const para = s => esc(s).replace(/&lt;(\/?)b&gt;/g, "<$1b>");

const SCROLLERS = ["#lvLadder", ".cv-detail", ".sv-pane"];
function render() {
  const B = X.body; if (!B || !X.on) return;
  const kept = [[B, B.scrollTop, B.scrollLeft], ...SCROLLERS.map(q => B.querySelector(q)).filter(Boolean).map(e => [e, e.scrollTop, e.scrollLeft])];
  draw();
  for (const q of SCROLLERS) { const k = kept.find(([e]) => e !== B && e.matches(q)), e = B.querySelector(q); if (k && e) { e.scrollTop = k[1]; e.scrollLeft = k[2]; } }
  B.scrollTop = kept[0][1]; B.scrollLeft = kept[0][2];
}

function draw() {
  const B = X.body, d = X.data, ps = protos();
  const tabs = ps.length > 1 ? `<span class="seg lv-proto">${ps.map(p => `<button data-p="${p}" class="${p === X.proto ? "on" : ""}">${esc(nameOf(p))}</button>`).join("")}</span>` : `<b class="lv-one">${esc(nameOf(X.proto))}</b>`;
  const wire = () => $$(".lv-proto button").forEach(b => b.onclick = () => {
    X.proto = b.dataset.p; store.set("pyite-viewer-ladder:" + LAB_ID, X.proto);
    X.data = null; X.key = null; X.picked = false; X.msg = 0; render(); load();
  });
  if (isStream(X.proto)) { STREAMS.draw(B, `<div class="cv-bar">${tabs}</div>`, X.proto, d); wire(); return; }
  if (!d) { B.innerHTML = `<div class="cv-bar">${tabs}</div><div class="cv-empty muted">Reading the recorder…</div>`; wire(); return; }
  if (d.error) { B.innerHTML = `<div class="cv-bar">${tabs}</div><div class="cv-empty muted">Could not read the exchanges: ${esc(d.error)}</div>`; wire(); return; }
  const list = d.exchanges || [];
  const running = V.startup ? V.startup.running : true;
  if (!list.length) {
    B.innerHTML = `<div class="cv-bar">${tabs}</div><div class="cv-empty"><b>No ${esc(NAMES[X.proto] || X.proto)} exchange in the last 5 minutes.</b><br><span class="muted">${running
      ? `${HOW[X.proto] || "Make some of its traffic"}, or run a test in Tests that does: it appears here within a few seconds.`
      : "Start the lab first."}</span></div>`;
    wire(); return;
  }
  const x = list.find(e => e.id === X.sel) || list[list.length - 1];
  if (X.msgOf !== x.id || X.msg >= x.messages.length) { X.msg = 0; X.msgOf = x.id; X.dec = null; }
  const opt = e => `<option value="${esc(e.id)}" ${e.id === x.id ? "selected" : ""}>${esc(`${e.title} · ${(e.pills[0] || {}).text || ""} · ${Math.max(0, Math.round(d.now - e.start))} s ago`)}</option>`;
  const pill = p => `<span class="pill ${p.tone ? "cv-" + (p.tone === "ok" ? "closed" : p.tone) : ""}" ${p.tip ? `title="${esc(p.tip)}"` : ""}>${esc(p.text)}</span>`;
  const more = x.total - x.messages.length;
  B.innerHTML = `<div class="cv-bar">${tabs}
      <select id="lvPick" title="Exchanges from the last 5 minutes, newest last">${list.map(opt).join("")}</select></div>
    <div class="cv-pills">${x.pills.map(pill).join("")}<span class="pill">${esc(ms(x.duration_ms))}</span></div>
    <div class="cv-body"><div class="cv-ladder" id="lvLadder">${ladder(x)}${more > 0 ? `<div class="muted cv-more">and ${more} more messages, not drawn</div>` : ""}</div>
    <div class="cv-detail" id="lvDetail">${detail(x, X.msg)}</div></div>`;
  wire();
  $("#lvPick").onchange = e => { X.sel = e.target.value; X.picked = true; X.msg = 0; render(); };
  $$("#lvLadder [data-m]").forEach(g => g.onclick = () => { X.msg = +g.dataset.m; X.dec = null; render(); });
  const dx = $("#lvDecode"); if (dx) dx.onclick = () => decode(x.messages[X.msg]);
  const L = $("#lvLadder"), sv = L && L.querySelector("svg.cv-svg");
  if (sv && !X.refit && Math.abs(+sv.getAttribute("width") - Math.max(480, L.clientWidth - 8)) > 4) { X.refit = true; render(); X.refit = false; }
}

function ladder(x) {
  return svg(x, {width: Math.max(480, ($("#lvLadder") || X.body).clientWidth - 8 || 640), sel: X.msg,
    label: `${NAMES[x.proto] || x.proto} ladder`});
}

// The ladder's drawing, shared with the provider tabs' `ladder` renderer (viewer-tab-api.js) as LADDER.svg:
// x {lanes: [{id, sub}], messages: [{src, dst, label, kind, t, states}]}, opts {width, sel, label, idp (marker ids)}.
// A message whose source and destination are the same lane (a node's own step) is drawn as a loop beside it.
function svg(x, opts) {
  const W = opts.width, idp = opts.idp || "lvHead";
  const n = x.lanes.length, left = 92, right = 80;
  const lx = i => n === 1 ? (left + W - right) / 2 : left + i * (W - left - right) / (n - 1);
  const pos = Object.fromEntries(x.lanes.map((l, i) => [l.id, lx(i)]));
  const gap = n > 1 ? (W - left - right) / (n - 1) : W;
  const H = TOP + x.messages.length * ROW + 16;
  let svg = `<svg class="cv-svg lv-svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(opts.label || "ladder")}">`;
  x.lanes.forEach((l, i) => {
    svg += `<text class="cv-lane" x="${lx(i)}" y="16" text-anchor="middle">${esc(l.id)}</text>
      ${l.sub && l.sub !== l.id ? `<text class="cv-sub" x="${lx(i)}" y="30" text-anchor="middle">${esc(l.sub)}</text>` : ""}
      <line class="cv-life" x1="${lx(i)}" y1="${TOP - 10}" x2="${lx(i)}" y2="${H - 6}"/>`;
  });
  x.messages.forEach((m, i) => {
    const y = TOP + i * ROW, x1 = pos[m.src], lost = m.dst == null, self = m.dst === m.src;
    const x2 = lost ? x1 + Math.min(gap, 160) * 0.6 : pos[m.dst];
    const dir = x2 >= x1 ? 1 : -1, span = Math.max(Math.abs(x2 - x1), 60);
    const mid = (x1 + x2) / 2, room = Math.max(10, Math.floor(Math.max(self ? Math.min(gap, 220) : span, 150) / 6.2));
    const lbl = m.label.length > room ? m.label.slice(0, room - 1) + "…" : m.label;
    const flip = self && x1 + 160 > W;   // a loop on the last lane goes on its left
    const s = flip ? -1 : 1;
    svg += `<g class="cv-row lv-${m.kind} ${lost ? "lv-lost" : ""} ${i === opts.sel ? "sel" : ""}" data-m="${i}"><title>${esc(m.label)}</title>
      <rect class="cv-hit" x="0" y="${y - 4}" width="${W}" height="${ROW}"/>
      <text class="cv-t" x="4" y="${y + 14}">${esc(ms(m.t))}</text>
      ${self ? `<path class="cv-arrow" fill="none" d="M${x1} ${y + 6} h${s * 26} v14 h${-s * 20}" marker-end="url(#${idp}-${m.kind})"/>
      <text class="cv-lbl" x="${x1 + s * 32}" y="${y + 16}" text-anchor="${flip ? "end" : "start"}">${esc(lbl)}</text>`
      : `<line class="cv-arrow" x1="${x1}" y1="${y + 8}" x2="${x2 - dir * (lost ? 0 : 6)}" y2="${y + 18}" ${lost ? "" : `marker-end="url(#${idp}-${m.kind})"`}/>
      ${lost ? `<text class="lv-x" x="${x2 + 2}" y="${y + 22}">✕</text>` : ""}
      <text class="cv-lbl" x="${mid}" y="${y + 6}" text-anchor="middle">${esc(lbl)}</text>`}`;
    // one label per lane: two states on one message (OpenConfirm, then Established) show the last; the detail lists both
    const last = {};
    for (const s of m.states || []) last[s.lane] = s.state;
    for (const [lane, state] of Object.entries(last)) {
      const sx = pos[lane]; if (sx == null) continue;
      const atLeft = sx <= (left + 4);
      svg += `<text class="cv-state" x="${atLeft ? sx - 6 : sx + 6}" y="${y + 30}" text-anchor="${atLeft ? "end" : "start"}">${esc(state)}</text>`;
    }
    svg += `</g>`;
  });
  const heads = ["req", "rep", "ctl", "ack", "err"].map(k => `<marker id="${idp}-${k}" class="cv-head lv-${k}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z"/></marker>`).join("");
  return svg.replace(/(<svg[^>]*>)/, `$1<defs>${heads}</defs>`) + `</svg>`;
}

function detail(x, i) {
  return detailHtml(x, i, {decode: true, dec: X.dec});
}

// One message's detail pane, shared as LADDER.detail (opts {decode: offer the Full decode button, dec: its text});
// a message may carry `code`: commands, shown as they are.
function detailHtml(x, i, opts) {
  const m = x.messages[i]; if (!m) return "";
  const lane = id => x.lanes.find(l => l.id === id);
  const end = id => { const l = lane(id); return l ? `${esc(l.id)}${l.sub && l.sub !== l.id ? ` <span class="muted">${esc(l.sub)}</span>` : ""}` : "–"; };
  const row = (k, v) => `<tr><td>${esc(k)}</td><td>${v}</td></tr>`;
  const states = (m.states || []).map(s => `${esc(s.lane)} moves to <b>${esc(s.state)}</b>`);
  const dec = opts.dec && opts.dec.pk === m.pk ? opts.dec : null;
  return `<div class="hh">${esc(m.label)} <span class="muted">· ${esc(ms(m.t))} after the first message</span></div>
    <table class="cv-fields">
      ${row("Source", end(m.src))}
      ${m.dst === m.src ? "" : row("Destination", m.dst == null ? "<span class='muted'>no answer recorded</span>"
        : m.bcast ? `every host on the LAN (broadcast)${lane(m.dst) && !m.dst.startsWith("(") ? `; drawn to ${end(m.dst)}, ${m.kind === "req" ? "which answered" : "which it is for"}` : ""}` : end(m.dst))}
      ${(m.fields || []).map(([k, v]) => row(k, esc(v))).join("")}
    </table>
    <div class="hh">What this message does</div>
    ${(m.what || []).map(p => `<p>${para(p)}</p>`).join("")}
    ${states.length ? `<p>With it, ${states.join(", and ")}.</p>` : ""}
    ${(m.code || []).length ? `<pre class="lv-decode">${esc(m.code.join("\n"))}</pre>` : ""}
    ${opts.decode ? `<p><button id="lvDecode" ${m.pk ? "" : "disabled"} title="Every field, as Wireshark decodes it">Full decode</button></p>` : ""}
    ${dec ? `<pre class="lv-decode">${esc(dec.text || dec.err)}</pre>` : ""}`;
}

async function decode(m) {
  if (!m || !m.pk) return;
  X.dec = {pk: m.pk, text: "Decoding…"}; render();
  try { const r = await api(`/labs/${encodeURIComponent(LAB_ID)}/decode?pk=${encodeURIComponent(m.pk)}&t=${m.at}`); X.dec = {pk: m.pk, text: r.text}; }
  catch (e) { X.dec = {pk: m.pk, err: e.message}; }
  render();
}

addEventListener("resize", () => { if (X.on) render(); });
window.LADDER = {svg, detail: detailHtml, ms};
})();
