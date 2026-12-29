// The big-lab viewer: one full window per
// big lab. Left, the story sidebar (a flow picker and its numbered steps, or the start-up checklist while
// the lab converges); centre, the map with the lab's `groups:` drawn as boxes you open and close in place;
// under it, "at this hop": the packet inspector (arrived vs left), what chose the path and the next
// interface. Data: the lab's `flows:`, `groups:` and checks' `stage`/`box` (GET /api/labs/<id>),
// /api/labs/<id>/startup for the checklist, /flows for the live overlay, /exec for the `why` commands.
"use strict";
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
const SVGNS = PyiteTopo.svg.NS;   // the map's SVG helpers are the topology renderer's (topo-svg.js)
// a node's label without its own name ("pc3 · Sales" next to "pc3"), as on the lab page (app.js, #342)
const labelRest = PyiteTopo.layers.labelRest;   // topo-layers.js
const store = {
  get: (k, d) => { try { return localStorage.getItem(k) ?? d; } catch { return d; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch {} },
};
// Narrated video (viewer-video.js, scripts/dev/record-lab.mjs --viewer): --capture keeps every answer the lab
// gave (RP.got), and --replay answers from them (window.PYITE_REPLAY.api) with no lab running. In replay, a
// question about the running lab that the capture didn't ask stops the video (the real-runs rule); the lab's
// own description still comes from the server.
// RP.ctx (the flow being walked) keeps answers that change over time apart: each flow's own /flows snapshot.
const RP = {saved: (window.PYITE_REPLAY || {}).api || null, got: window.PYITE_CAPTURE ? {} : null, missed: [], ctx: ""};
const LIVE_API = /^(POST |GET \/labs\/[^/]+\/(startup|flows|packets|exec|bgp|spf|routing|tab))/;
async function api(path, opts = {}) {
  const key = `${opts.method || "GET"} ${path}${opts.body ? " " + opts.body : ""}`;
  const ck = RP.ctx ? `${RP.ctx}|${key}` : key;
  if (RP.saved) {
    const hit = /^GET \/labs\/[^/]+$/.test(key) ? null : ck in RP.saved ? ck : key in RP.saved ? key : null;
    if (hit) return JSON.parse(JSON.stringify(RP.saved[hit]));
    if (LIVE_API.test(key)) { RP.missed.push(key); throw new Error("not in the saved run: " + key); }
  }
  const r = await fetch("/api" + path, {headers: {"Content-Type": "application/json"}, ...opts});
  const j = await r.json();
  if (!r.ok) throw new Error(j.error || r.statusText);
  if (RP.got && !/^GET \/labs\/[^/]+$/.test(key)) { RP.got[key] = j; if (RP.ctx) RP.got[ck] = j; }   // the lab itself: always the server's
  return j;
}
const post = (p, body) => api(p, {method: "POST", body: JSON.stringify(body || {})});

// =====================================================================================
// The packet at each hop (pure: tested on its own). Layers are strings, outer first, "<proto> <fields>".
// The first hop gives the whole packet as it `left`; later hops give operations, applied in this order:
// pop (from the outside, by protocol), rewrite (the outermost layer of that protocol), push (each on top).
// =====================================================================================
const protoOf = s => String(s).trim().replace(/^outer\s+/i, "").split(/\s+/)[0].toLowerCase();
const mkLayer = s => ({proto: protoOf(s), text: String(s).trim(), op: null, note: ""});

function packetsOf(flow) {
  const out = [];
  let cur = null;
  (flow.hops || []).forEach((h, i) => {
    const p = h.packet || {};
    const last = i === flow.hops.length - 1 && !h.out;
    if (i === 0 || p.left && !cur) {
      cur = (p.left || []).map(mkLayer);
      out.push({arrived: null, left: cur.map(l => ({...l})), delivered: false});
      return;
    }
    const arrived = cur.map(l => ({...l, op: null, note: ""}));
    if (last) { out.push({arrived, left: null, delivered: true}); return; }
    let work = arrived.map((l, k) => ({...l, src: k}));
    for (const s of p.pop || []) {
      const k = work.findIndex(l => l.proto === protoOf(s));
      if (k < 0) continue;
      arrived[work[k].src].op = "pop";
      arrived[work[k].src].note = s;
      work.splice(k, 1);
    }
    for (const s of p.rewrite || []) {
      const k = work.findIndex(l => l.proto === protoOf(s));
      if (k < 0) continue;
      const rest = String(s).trim().replace(/^outer\s+/i, "").split(/\s+/).slice(1).join(" ");
      // "eth → leaf1's router MAC" replaces what the layer says; "ipv4 ttl −1" is a change to it
      const replaces = /^[→←]/.test(rest);
      // "ipv4 src 100.64.11.x → 198.18.115.x (CGNAT)": NAT puts the new address in the header itself
      const nat = /^(?:src|dst)\s+(\S+)\s+→\s+(\S+)/.exec(rest);
      const text = replaces ? `${work[k].proto} ${rest}` : nat && work[k].text.includes(nat[1]) ? work[k].text.replace(nat[1], nat[2]) : work[k].text;
      work[k] = {...work[k], op: "rewrite", note: rest, text};
    }
    for (const s of p.push || []) work.unshift({...mkLayer(s), op: "push"});
    if (p.left) work = p.left.map(mkLayer);
    cur = work.map(({src, ...l}) => l);
    out.push({arrived, left: cur.map(l => ({...l})), delivered: false});
  });
  return out;
}

// =====================================================================================
// State
// =====================================================================================
const LAB_ID = decodeURIComponent(location.hash.slice(1));
// pyiteHost (opens the main GUI's terminals and captures) is set by nothing today: the viewer runs in its own
// window (the docked panel was tried Dec 6 and dropped: too small). Without it those menu rows are left out.
const HOST = () => { try { return window.pyiteHost || null; } catch { return null; } };
// Extension points for the viewer's other files (viewer-layers.js, viewer-history.js…), loaded after this
// one: they read V and the helpers here, and register instead of editing this file.
//   EXT.map.push(fn(world))        draws on the map after every drawMap (its own <g>, appended to world)
//   EXT.side[id] = {title, html(), wire(body), locked?()}  a sidebar tab after Start-up and Flows
//   EXT.boot.push(fn())            runs once the lab is loaded (V.lab, V.nodes, V.links set)
const EXT = {map: [], side: {}, boot: []};
const V = {
  lab: null, nodes: {}, links: [], groups: [], gById: {},
  open: {},                 // group id -> true when open
  flow: null, packets: [], hop: 0, t: 0,      // t: 0..1 progress towards hop+1 while playing
  playing: false, raf: null, dwell: null,
  view: {k: 1, x: 0, y: 0},
  startup: null, ready: false, readyAt: null, tab: "startup", userTab: false,
  live: null, liveOn: true, snapAt: null, real: null, animGen: 0, animating: false, pendingRender: false,
  whyCache: {}, layerSel: null, whyBusy: false, dwellGen: 0,
  boxState: {},
  faults: [], probe: null, fx: null, menu: null,   // faults: active ones, the running probe, the last result
};

// =====================================================================================
// Groups and anchors: a node inside a closed box is drawn at that box's centre
// =====================================================================================
function depth(g) { let d = 0; while (g && g.parent) { g = V.gById[g.parent]; d++; } return d; }
function groupsOf(node) { return V.groups.filter(g => g.members.includes(node)).sort((a, b) => depth(a) - depth(b)); }
function closedHolder(node) { return groupsOf(node).find(g => !V.open[g.id]) || null; }
function groupVisible(g) { for (let p = g.parent && V.gById[g.parent]; p; p = p.parent && V.gById[p.parent]) if (!V.open[p.id]) return false; return true; }
const center = b => [b[0] + b[2] / 2, b[1] + b[3] / 2];
function anchorOf(node) {
  const g = closedHolder(node);
  return g ? {key: "g:" + g.id, pt: center(g.box), group: g} : {key: "n:" + node, pt: V.nodes[node].pos || [0, 0]};
}
const worldBounds = PyiteTopo.svg.bounds;

// =====================================================================================
// Map drawing (SVG). Redrawn whole on a box toggle; the packet and the path are redrawn per frame.
// =====================================================================================
const el = PyiteTopo.svg.el;
function hopNodes() { return V.flow ? V.flow.hops.map(h => h.at) : []; }

function drawMap() {
  const W = $("#vWorld");
  W.innerHTML = "";
  const onPath = new Set(hopNodes());
  const onPathGroups = new Set(V.groups.filter(g => g.members.some(m => onPath.has(m))).map(g => g.id));
  const gOpen = el("g", {}, W), gLinks = el("g", {}, W), gClosed = el("g", {}, W);
  el("g", {id: "vGhost"}, W);
  const gLive = el("g", {id: "vLiveG"}, W);
  el("g", {id: "vPath"}, W);
  const gNodes = el("g", {}, W);
  el("g", {id: "vPkt"}, W);
  // boxes: open ones under the links, closed ones over them (so lines end at their edge)
  for (const g of [...V.groups].sort((a, b) => depth(a) - depth(b))) {
    if (!groupVisible(g)) continue;
    const open = !!V.open[g.id];
    const st = V.boxState[g.id] || "off";
    const cls = `gbox ${open ? "open" : "closed"} ${st === "ready" ? "ready" : st === "prog" ? "prog" : ""} ${onPathGroups.has(g.id) ? "onpath" : ""}`;
    const G = el("g", {class: cls, "data-g": g.id}, open ? gOpen : gClosed);
    const [x, y, w, h] = g.box;
    el("rect", {class: "frame", x, y, width: w, height: h, rx: 10}, G);
    el("title", {}, G).textContent = g.title;   // the full name, where the box is too small to read it
    const routers = g.members.filter(m => V.nodes[m] && V.nodes[m].kind !== "host").length, hosts = g.members.length - routers;
    // Labels keep their screen size while zoomed out, but never outgrow their box: --fit caps the
    // zoom factor so the text fits the box's width (about 0.6 em per character) and height.
    const fit = (t, px, width, height) => t.style.setProperty("--fit",
      Math.max(1, Math.min(width / (0.6 * px * t.textContent.length), height / px)).toFixed(3));
    if (open) {
      const t = el("text", {class: "gt", x: x + 10, y: y + 6, dy: "1em"}, G); t.textContent = "▾ " + g.title;
      fit(t, 13, w - 20, h / 6);
    } else {
      const [cx, cy] = center(g.box);
      const t = el("text", {class: "gt", x: cx, y: cy, dy: "-0.2em", "text-anchor": "middle"}, G); t.textContent = "▸ " + g.title;
      fit(t, 15, w * 0.92, h * 0.4);
      const s = el("text", {class: "gs", x: cx, y: cy, dy: "1.2em", "text-anchor": "middle"}, G);
      s.textContent = `${routers} router${routers === 1 ? "" : "s"}${hosts ? ` · ${hosts} host${hosts === 1 ? "" : "s"}` : ""} · click to open`;
      fit(s, 11.5, w * 0.92, h * 0.25);
    }
  }
  // links between anchors, bundled when several end in the same closed boxes
  const seen = new Map();
  for (const l of V.links) {
    const a = anchorOf(l.a), b = anchorOf(l.b);
    if (a.key === b.key) continue;
    const k = [a.key, b.key].sort().join("|");
    if (!seen.has(k)) seen.set(k, {a, b, n: 0, ids: []});
    const s = seen.get(k); s.n++; s.ids.push(l.id);
  }
  V.segs = seen;
  const down = faultLinks();
  for (const [k, s] of seen) {
    const cut = s.ids.filter(id => down.has(id)).length;
    el("line", {class: "lk" + (s.n > 1 ? " bundle" : "") + (cut ? cut === s.n ? " cut" : " partcut" : ""), x1: s.a.pt[0], y1: s.a.pt[1], x2: s.b.pt[0], y2: s.b.pt[1]}, gLinks);
    // a wide invisible line on top: click it to pull one of its cables
    el("line", {class: "lkhit", "data-seg": k, "data-link": s.n === 1 ? s.ids[0] : null, x1: s.a.pt[0], y1: s.a.pt[1], x2: s.b.pt[0], y2: s.b.pt[1]}, gLinks);
    if (cut) {
      const t = el("text", {class: "cutmark", x: (s.a.pt[0] + s.b.pt[0]) / 2, y: (s.a.pt[1] + s.b.pt[1]) / 2 + 5, "text-anchor": "middle"}, gLinks);
      t.textContent = "✂";
    }
  }
  // nodes not hidden in a closed box
  const small = V.view.k < 0.55;
  for (const [id, n] of Object.entries(V.nodes)) {
    if (closedHolder(id) || !n.pos) continue;
    const up = !V.startup || !V.startup.topo_up || V.startup.nodes_up.includes(id);
    const lost = V.faults.find(f => f.kind === "node" && f.target === id);
    const G = el("g", {class: `nd ${n.kind === "host" ? "host" : n.kind === "srl" ? "srl" : "frr"} ${onPath.has(id) ? "onpath" : ""} ${up ? "" : "down"} ${small ? "small" : ""} ${lost ? "lost " + lost.mode : ""}`, "data-n": id, "data-node": id}, gNodes);
    el("circle", {cx: n.pos[0], cy: n.pos[1], r: n.kind === "host" ? 9 : 11}, G);
    const t = el("text", {x: n.pos[0], y: n.pos[1] + 24, "text-anchor": "middle"}, G);
    t.textContent = shortName(id);
  }
  drawLive();
  drawPath();
  drawFx();
  EXT.map.forEach(fn => { try { fn(W); } catch (e) { console.warn("viewer map layer", e); } });
  if (V.lab) mapDrawn();
}
// The map's test surface (scripts/ui-tests), as on the lab page (app.js): ready() resolves once the map is drawn;
// the nodes carry data-node, a link that isn't bundled data-link.
let mapDrawn = () => {};
const MAP_READY = new Promise(ok => { mapDrawn = () => { mapDrawn = () => {}; ok({lab: LAB_ID, renderer: "svg", nodes: Object.keys(V.nodes).length}); }; });
window.pyite = window.pyite || {};
window.pyite.topo = {renderer: "svg", ready: () => MAP_READY, nodes: () => Object.keys(V.nodes), links: () => V.links.map(l => l.id)};
function shortName(id) {
  // inside an open DC box the DC prefix is noise: "dc2-p1-leaf1" reads as "p1-leaf1"
  const g = groupsOf(id).filter(g => V.open[g.id]).pop();
  return g && g.kind !== "provider" && g.kind !== "site" ? id.replace(/^dc\d+-/, "") : id;
}

// path: faint end to end, solid up to the packet
function pathPoints() {
  const pts = [], hopPt = [];
  for (const n of hopNodes()) {
    const a = anchorOf(n);
    if (!pts.length || pts[pts.length - 1].key !== a.key) pts.push(a);
    hopPt.push(pts.length - 1);
  }
  return {pts, hopPt};
}
function drawPath() {
  const G = $("#vPath"), P = $("#vPkt");
  if (!G) return;
  G.innerHTML = ""; P.innerHTML = "";
  $$(".nd.cur").forEach(e => e.classList.remove("cur"));
  if (!V.flow) return;
  const {pts, hopPt} = pathPoints();
  const xy = pts.map(p => p.pt.join(",")).join(" ");
  el("polyline", {class: "pfaint", points: xy}, G);
  const i = hopPt[V.hop], j = hopPt[Math.min(V.hop + 1, hopPt.length - 1)];
  const a = pts[i].pt, b = pts[j].pt, t = V.t;
  const pos = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
  el("polyline", {class: "psolid", points: [...pts.slice(0, i + 1).map(p => p.pt.join(",")), pos.join(",")].join(" ")}, G);
  for (const p of pts) if (p.group) el("circle", {class: "anch", cx: p.pt[0], cy: p.pt[1], r: 7}, G);
  el("circle", {class: "pkt-halo", cx: pos[0], cy: pos[1], r: 20}, P);
  el("circle", {class: "pkt", cx: pos[0], cy: pos[1], r: 9}, P);
  const cur = $(`.nd[data-n="${CSS.escape(V.flow.hops[V.hop].at)}"]`);
  if (cur && V.t === 0) cur.classList.add("cur");
}

// live overlay: links where this flow's real packets are seen right now
// a live flow sent by this flow's source: its address, or, for a host whose address comes from DHCP or
// SLAAC (#68), packets that crossed one of the source node's own links
function fromSource(l, f) {
  if (l.src === f.from.ip) return true;
  return (l.hops || []).some(h => { const k = linkById(h.link); return k && (k.a === f.from.node || k.b === f.from.node); });
}
function liveMatch() {
  if (!V.live || !V.flow || !V.liveOn) return null;
  const f = V.flow, port = f.traffic && f.traffic.port;
  const same = l => l.dst === f.to.ip && (!port || String(l.proto).endsWith("/" + port));
  const want = l => same(l) && l.src === f.from.ip, near = l => same(l) && fromSource(l, f);
  // behind CGNAT the source changes at the BNG (the flow's second hop): its translated packets are the
  // same flow, and the longer stretch of the two is the one worth drawing
  const bng = (f.hops[1] || {}).at;
  const past = l => same(l) && bng && (l.hops || []).some(h => { const k = linkById(h.link); return k && (k.a === bng || k.b === bng); });
  const longest = xs => xs.sort((a, b) => (b.hops || []).length - (a.hops || []).length)[0];
  // a crafted flow (traffic.generator, ADR-0015) is known by the flow id in its packets' marker
  return V.live.find(l => l.tg === f.id) || (f.generated && V.live.find(l => l.id === f.generated.capture))
    || V.live.find(want) || longest(V.live.filter(l => near(l) || past(l))) || null;
}
// crafted flows: what this link saw of the flow's sequence numbers in the last 10 s (flows.seq_stats)
function seqOn(l) {
  const m = liveMatch(); if (!m || !l) return null;
  const h = m.hops.find(x => x.link === l.id);
  return h && h.seq || null;
}
const seqBad = s => s && (s.lost > 0 || s.reordered > 0);
function seqLine(s) {
  return `seq ${s.first}–${s.last}: ${s.seen} of ${s.expected}, ${s.lost} lost, ${s.reordered} reordered`;
}
function drawLive() {
  const G = $("#vLiveG"); if (!G) return;
  G.innerHTML = "";
  $$(".nd.live").forEach(e => e.classList.remove("live"));
  const m = liveMatch(); if (!m) return;
  const byLink = Object.fromEntries(V.links.map(l => [l.id, l]));
  const drawn = new Set();
  for (const h of m.hops) {
    const l = byLink[h.link]; if (!l) continue;
    const a = anchorOf(l.a), b = anchorOf(l.b);
    if (a.key === b.key) continue;
    const k = [a.key, b.key].sort().join("|");
    if (drawn.has(k)) continue;
    drawn.add(k);
    el("line", {class: "lk live", x1: a.pt[0], y1: a.pt[1], x2: b.pt[0], y2: b.pt[1]}, G);
    for (const n of [l.a, l.b]) { const e = $(`.nd[data-n="${CSS.escape(n)}"]`); if (e) e.classList.add("live"); }
    // a crafted flow's link that lost or reordered packets gets a red label (user, 2026-12-01)
    if (seqBad(h.seq)) {
      const s = h.seq, t = el("text", {class: "losslbl", x: (a.pt[0] + b.pt[0]) / 2, y: (a.pt[1] + b.pt[1]) / 2}, G);
      t.textContent = (s.lost ? `−${s.lost} · ${Math.round(100 * s.lost / s.expected)}%` : "") + (s.reordered ? `${s.lost ? " · " : ""}${s.reordered} reordered` : "");
      el("title", {}, t).textContent = `${l.a} ↔ ${l.b}: ${seqLine(s)} (last 10 s)`;
    }
  }
}

// =====================================================================================
// Pan and zoom
// =====================================================================================
function applyView(ease = false) {
  const W = $("#vWorld");
  W.classList.toggle("ease", ease);
  W.style.transform = PyiteTopo.svg.viewTransform(V.view);
  document.documentElement.style.setProperty("--k", (1 / V.view.k).toFixed(4));
  const small = V.view.k < 0.55;
  $$(".nd").forEach(n => n.classList.toggle("small", small));
}
function fitTo(b, ease = true) {
  const r = $("#vSvg").getBoundingClientRect();
  if (!r.width || !r.height) return;
  V.view = PyiteTopo.svg.fitView(b, r.width, r.height, {pad: 30, max: 1.6, extraH: 30, dy: 15});
  applyView(ease);
}
function fit() {
  if (V.flow) {
    // the boxes the path crosses (closed ones whole, open ones by their path nodes) plus a margin
    const items = [];
    for (const n of hopNodes()) { const a = anchorOf(n); items.push(a.group ? a.group.box : [...a.pt, 0, 0]); }
    const b = worldBounds(items);
    fitTo([b[0] - 60, b[1] - 60, b[2] + 120, b[3] + 120]);
  } else fitTo(worldBounds([...V.groups.map(g => g.box), ...Object.values(V.nodes).filter(n => n.pos).map(n => [...n.pos, 0, 0])]));
}
function wirePanZoom() {
  const svg = $("#vSvg");
  svg.addEventListener("wheel", e => {
    e.preventDefault();
    const r = svg.getBoundingClientRect(), mx = e.clientX - r.left, my = e.clientY - r.top;
    const k2 = Math.max(0.08, Math.min(4, V.view.k * Math.exp(-e.deltaY * 0.0015)));
    V.view.x = mx - (mx - V.view.x) * k2 / V.view.k;
    V.view.y = my - (my - V.view.y) * k2 / V.view.k;
    V.view.k = k2;
    applyView();
  }, {passive: false});
  let drag = null;
  svg.addEventListener("mousedown", e => { if (e.button === 0) drag = {x: e.clientX, y: e.clientY, vx: V.view.x, vy: V.view.y, moved: false}; });
  addEventListener("mousemove", e => {
    if (drag) {
      const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      if (Math.abs(dx) + Math.abs(dy) > 3) { drag.moved = true; svg.classList.add("drag"); }
      V.view.x = drag.vx + dx; V.view.y = drag.vy + dy; applyView();
      return;
    }
    tip(e);
  });
  addEventListener("mouseup", e => {
    if (!drag) return;
    const moved = drag.moved; drag = null; svg.classList.remove("drag");
    if (moved) return;
    if (e.target.closest && e.target.closest(".fmenu")) return;
    const hit = e.target.classList && e.target.classList.contains("lkhit") ? e.target : null;
    const nd = !hit && e.target.closest && e.target.closest(".nd");
    if (hit) {   // every cable under the pointer: lines cross on a big map
      const ids = [...new Set(document.elementsFromPoint(e.clientX, e.clientY).filter(x => x.classList && x.classList.contains("lkhit"))
        .flatMap(x => (V.segs.get(x.dataset.seg) || {ids: []}).ids))];
      if (ids.length) { faultMenu({links: ids}, e); return; }
    }
    if (nd) { faultMenu({node: nd.dataset.n}, e); return; }
    closeMenu();
    const g = e.target.closest && e.target.closest(".gbox");
    if (g && (g.classList.contains("closed") || e.target.classList.contains("gt"))) toggleBox(g.dataset.g);
  });
}
function tip(e) {
  const t = $("#vTip");
  const n = e.target.closest && e.target.closest(".nd"), g = !n && e.target.closest && e.target.closest(".gbox");
  if (!n && !g) { t.hidden = true; return; }
  const r = $("#vMap").getBoundingClientRect();
  if (n) {
    const id = n.dataset.n, d = V.nodes[id];
    const sess = V.startup && V.startup.bgp[id];
    t.innerHTML = `<b>${esc(id)}</b>${labelRest(id, d.label) ? ` · ${esc(labelRest(id, d.label))}` : ""}${sess ? `<br><span class="muted">BGP ${sess[0]}/${sess[1]} sessions up</span>` : ""}`;
  } else {
    const G = V.gById[g.dataset.g], st = V.boxState[G.id];
    t.innerHTML = `<b>${esc(G.title)}</b><br><span class="muted">${{ready: "ready: its checks pass", prog: "starting: not every check passes yet", off: "not started"}[st || "off"]} · click the title to ${V.open[G.id] ? "close" : "open"}</span>`;
  }
  t.hidden = false;
  t.style.left = Math.min(e.clientX - r.left + 14, r.width - 330) + "px";
  t.style.top = (e.clientY - r.top + 14) + "px";
}
function toggleBox(id) {
  V.open[id] = !V.open[id];
  saveOpen();
  drawMap();
}
function saveOpen() { store.set("pyite-viewer-open:" + LAB_ID, JSON.stringify(V.open)); }

// =====================================================================================
// Flows: picker, story, playback
// =====================================================================================
function selectFlow(id, {keepBoxes = false} = {}) {
  if (id && id.startsWith("cap:") && !genFlow(id)) return genSelect(id);   // a captured flow: its skeleton first (viewer-gen.js)
  stop();
  if (V.fx && V.fx.flow !== id && ["done", "error", "plain"].includes(V.fx.state)) { V.fx = null; renderFx(); }
  V.flow = (V.lab.flows || []).find(f => f.id === id) || genFlow(id) || null;
  V.packets = V.flow ? packetsOf(V.flow) : [];
  V.whyTab = null;
  V.hop = 0; V.t = 0; V.layerSel = null;
  store.set("pyite-viewer-flow:" + LAB_ID, id || "");
  if (V.flow && !keepBoxes) {
    // open the boxes the flow crosses, close the rest, so the path is readable at once
    const on = new Set(hopNodes());
    V.open = {};
    for (const g of V.groups) if (g.members.some(m => on.has(m))) V.open[g.id] = true;
    saveOpen();
  }
  drawMap(); fit(); renderSide(); renderHop();
  capture(false);   // the real packets once, so the inspector has them; Live takes a fresh look
}
function goHop(i) {
  if (!V.flow) return;
  const was = V.hop;
  V.animGen++; V.animating = false; V.pendingRender = false;   // a new hop cancels the last animation
  V.hop = Math.max(0, Math.min(V.flow.hops.length - 1, i)); V.t = 0; V.layerSel = null;
  drawPath(); drawLive(); renderStoryOn(); renderHop();
  if (V.hop !== was || i === 0) animateHop();
}
// The inspector's push and pop, animated (user, 2026-12-01, option A of the demo): the Left column
// starts as the packet that arrived; what this router pops turns red and slides out, what it pushes
// drops on from above in green, one header at a time, outer last.
const reduced = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
async function animateHop() {
  const pk = V.packets[V.hop], col = $("#vLeftCol");
  const gen = ++V.animGen;
  if (!col || !pk || !pk.arrived || !pk.left || reduced()) return;
  if (!pk.arrived.some(x => x.op === "pop") && !pk.left.some(x => x.op === "push" || x.op === "rewrite")) return;
  const wait = ms => new Promise(r => setTimeout(r, ms * Math.min(speed() / 1.4, 1.4)));
  const alive = () => gen === V.animGen && col.isConnected;
  V.animating = true;
  try {
    const final = [...col.querySelectorAll(".lyr")];
    const head = col.querySelector("h5");
    const before = pk.arrived.map(x => {
      const b = document.createElement("div");
      b.className = "lyr anim" + (x.op === "pop" ? " doomed" : "");
      b.innerHTML = `<span class="txt">${esc(x.text)}</span>`;
      return b;
    });
    col.replaceChildren(head, ...before);
    await wait(350); if (!alive()) return;
    before.forEach((b, k) => { if (pk.arrived[k].op === "pop") b.classList.add("pop"); });
    await wait(450); if (!alive()) return;
    before.forEach((b, k) => { if (pk.arrived[k].op === "pop") b.classList.add("leaving"); });
    await wait(500); if (!alive()) return;
    final.forEach(e => { if (e.classList.contains("push")) e.classList.add("entering"); if (e.classList.contains("rewrite")) e.classList.add("flash"); });
    col.replaceChildren(head, ...final);
    for (let k = final.length - 1; k >= 0; k--) {
      if (!final[k].classList.contains("entering")) continue;
      await wait(280); if (!alive()) return;
      final[k].classList.remove("entering");
    }
    await wait(300);
    final.forEach(e => e.classList.remove("flash"));
  } finally {
    if (gen === V.animGen) { V.animating = false; if (V.pendingRender) { V.pendingRender = false; renderHop(); } }
  }
}
const speed = () => parseFloat($("#vSpeed").value) || 2.4;
// Live (user, 2026-12-01: instead of Play, and nothing refreshes on its own): one click captures this
// flow's real packets on every link and the why commands at every hop, then walks the packet through
// those hops; a click while it walks pauses it.
function play() {
  if (!V.flow) return;
  if (V.hop >= V.flow.hops.length - 1) goHop(0);
  V.playing = true; $("#vPlay").textContent = "⏸ Pause";
  dwellThenMove();
}
function stop() {
  V.playing = false; clearTimeout(V.dwell); cancelAnimationFrame(V.raf);
  if (V.t) { V.t = 0; drawPath(); }
  $("#vPlay").textContent = "● Live";
}
async function live() {
  if (V.playing) { stop(); return; }
  stop();
  const ok = await capture(true);
  if (ok !== false && V.flow) { goHop(0); play(); }
}
// one look at the flow's real packets: /flows says which links carry it, /packets gives its last frame
// on each. The lab's capture thread starts on the first look and stops when nobody asks, so an empty
// first answer is retried a few times.
async function capture(user) {
  const f = V.flow;
  if (!f || !V.startup || !V.startup.running) { renderSnap(); return; }
  const b = $("#vPlay"); b.disabled = true; $("#vSnap").textContent = "capturing…";
  V.whyCache = {};
  for (let i = 0; i < (user ? 4 : 3); i++) {
    try { V.live = await api(`/labs/${LAB_ID}/flows`); } catch { V.live = null; }
    if (liveMatch() || V.flow !== f) break;
    await new Promise(r => setTimeout(r, 1500));
  }
  if (V.flow !== f) { b.disabled = false; return false; }
  await pollReal();
  V.snapAt = new Date();
  b.disabled = false;
  renderSnap(); drawLive(); renderHop();
}
function renderSnap() {
  const e = $("#vSnap"); if (!e) return;
  if (!V.startup || !V.startup.running) { e.textContent = "start the lab to see real packets"; return; }
  if (!V.snapAt) { e.textContent = ""; return; }
  const m = liveMatch();
  // the one packet followed hop by hop (the server finds it on every link it can: flows.same_packet)
  const one = (V.real || []).find(p => p.same && p.packet);
  const t = V.flow && V.flow.traffic, unseen = !t || t.running
    ? " · not seen in the last 10 s: it runs now and then, press Live again"
    : t.cmd ? " · not seen: press Send it on the left, then Live" : " · this flow wasn't seen";
  e.textContent = `captured ${V.snapAt.toLocaleTimeString()}` + (m ? " · seen on the wire" : unseen)
    + (one ? ` · following ${one.packet}` : "") + (one && one.tg ? ` (crafted flow ${one.tg})` : "");
}
// Linger at a hop long enough to read it (user, 2026-12-02: "not enough time to render commands"):
// first wait for the hop's commands to come back (at most 10 s) and its push/pop animation to end,
// then give it a reading time: 2 s, plus 0.3 s a word of the hop's explanation and 0.12 s a line of
// command output (30 lines at most), at normal speed, never under 3 s or over 30 s. slow and fast scale it.
async function dwellThenMove() {
  clearTimeout(V.dwell);
  const hop = V.hop, gen = ++V.dwellGen;
  const still = () => V.playing && V.hop === hop && gen === V.dwellGen;
  const t0 = Date.now();
  while (Date.now() - t0 < 10000 && (V.whyBusy || V.animating)) {
    await new Promise(r => setTimeout(r, 200));
    if (!still()) return;
  }
  const H = $("#vHop"), h = V.flow.hops[V.hop] || {};
  const lines = Math.min(H ? [...H.querySelectorAll("pre")].reduce((n, p) => n + p.textContent.split("\n").length, 0) : 0, 30);
  const story = (V.flow.story || []).find(x => x.hop - 1 === V.hop);
  const words = [h.say, story && story.say].filter(Boolean).join(" ").split(/\s+/).length;
  const steps = H ? H.querySelectorAll("ol.steps li").length : 0;   // and 1.5 s a step of "what happened here"
  const read = 2000 + 300 * words + 1500 * steps + 120 * lines;
  const k = speed() / 2.4;
  V.dwell = setTimeout(() => { if (still()) move(); }, Math.min(Math.max(read, 3000), 30000) * k);
}
function move() {
  if (!V.playing) return;
  if (V.hop >= V.flow.hops.length - 1) { stop(); return; }
  const t0 = performance.now(), dur = speed() * 550;
  const step = now => {
    if (!V.playing) return;
    V.t = Math.min(1, (now - t0) / dur);
    drawPath();
    if (V.t < 1) { V.raf = requestAnimationFrame(step); return; }
    goHop(V.hop + 1);
    if (V.hop >= V.flow.hops.length - 1) stop(); else dwellThenMove();
  };
  V.raf = requestAnimationFrame(step);
}

// =====================================================================================
// Sidebar: start-up checklist, flows
// =====================================================================================
function setTab(t, user = false) {
  if (t === "flows" && !V.ready) t = "startup";
  V.tab = t; if (user) V.userTab = true;
  renderSide();
  if (user && t === "startup" && V.ready) pollStartup();
}
function renderTabs() {
  for (const [id, t] of Object.entries(EXT.side)) if (!$(`#vTabs [data-tab="${id}"]`)) {
    const b = document.createElement("button"); b.dataset.tab = id; b.textContent = t.title;
    b.onclick = () => setTab(id, true); $("#vTabs").appendChild(b);
  }
  $$("#vTabs button").forEach(b => {
    b.classList.toggle("on", b.dataset.tab === V.tab);
    const x = EXT.side[b.dataset.tab];
    const locked = x ? !!(x.locked && x.locked()) : b.dataset.tab !== "startup" && !V.ready;
    b.classList.toggle("locked", locked);
    b.title = locked ? "Unlocks when every box on the map is green" : "";
  });
}
function renderSide() {
  renderTabs();
  const B = $("#vSideBody");
  const x = EXT.side[V.tab];
  if (x) { B.innerHTML = x.html(); x.wire && x.wire(B); return; }
  if (V.tab === "startup") B.innerHTML = checklistHtml();
  else B.innerHTML = flowsHtml();
  wireSide();
}
// a flow's suggested faults (lab.yaml `try:`): one click cuts the cable or powers off the router, and the
// fault card measures the outage and compares the old and new paths (user, 2026-12-02)
function tryHtml(f) {
  if (!(f.try || []).length) return "";
  const running = V.startup && V.startup.running;
  const what = t => t.kind === "link" ? (l => `✂ Cut ${l ? `${l.a} ⇄ ${l.b}` : t.target}`)(linkById(t.target))
    : `${t.mode === "hang" ? "❄ Freeze" : "⏻ Power off"} ${t.target}`;
  return `<div class="vs-h">Try a fault</div>${f.try.map((t, k) => `<div class="vs-sum try"><button data-try="${k}" ${running ? "" : "disabled"}>${esc(what(t))}</button>
    ${esc(t.say || "")}</div>`).join("")}${running ? `<div class="muted">Restore it from the fault card on the map, or click any link or router for more.</div>` : `<div class="muted">Start the lab to try these.</div>`}`;
}
function flowsHtml() {
  const f = V.flow;
  if (!(V.lab.flows || []).length) genLoad();   // a lab without flows of its own: what the capture sees (viewer-gen.js)
  return `${genPicker()}
    ${f ? `<div class="vs-sum">${esc(f.summary || "")}</div>${genBlock(f)}
    ${f.about ? `<div class="about">${[["watching", "What you're watching"], ["why", "Why it's interesting"], ["watch_for", "Watch for"]]
      .filter(([k]) => f.about[k]).map(([k, t]) => `<p><b>${t}.</b> ${esc(f.about[k])}</p>`).join("")}</div>` : ""}
    <div class="vs-meta"><span class="pill">${esc(f.from.node)} → ${esc(f.to.node)}</span>
      ${f.traffic ? `<span class="pill" title="${esc(f.traffic.app || "")}">${esc((f.traffic.proto || "").toUpperCase())} ${esc(f.traffic.port || "")}</span>` : ""}
      ${f.traffic && f.traffic.running ? `<span class="pill run" title="A lab application sends this traffic all the time">always running</span>` : ""}
      ${f.traffic && f.traffic.generator ? `<span class="pill run" title="PYITE's traffic generator sends numbered packets, ${esc(f.traffic.generator.pps || "")} a second, from the moment the lab starts">crafted · ${esc(f.traffic.generator.pps || "?")} pkt/s</span>` : ""}
      ${f.compare ? `<span class="pill" title="Flows with the same tag show the same thing on different networks">compare: ${esc(f.compare)}</span>` : ""}</div>
    ${f.traffic && !f.traffic.running && f.traffic.cmd ? `<div class="vs-sum">Traffic: <code>${esc(f.traffic.cmd)}</code> on ${esc(f.from.node)} <button id="vRunTraffic">Send it</button></div>` : ""}
    ${f.traffic && f.traffic.app ? `<div class="vs-sum">${esc(f.traffic.app)}</div>` : ""}
    ${tryHtml(f)}
    <div class="vs-h">The story</div>${genStory(f)}
    <ol class="story" id="vStory">${(f.story || []).map((s, k) => `<li data-hop="${s.hop - 1}" data-k="${k}">${esc(s.say)}<span class="at">hop ${s.hop}: ${esc((f.hops[s.hop - 1] || {}).at || "?")}</span></li>`).join("")}</ol>
    ${f.ecmp ? `<div class="vs-h">ECMP</div><div class="vs-sum">Pinned by ${esc(f.ecmp.pinned_by)}</div>` : ""}` : ""}`;
}
function renderStoryOn() {
  if (!V.flow) return;
  const st = V.flow.story || [];
  let on = -1;
  st.forEach((s, k) => { if (s.hop - 1 <= V.hop) on = k; });
  $$("#vStory li").forEach(li => {
    const k = +li.dataset.k;
    li.classList.toggle("on", k === on && st[k].hop - 1 === V.hop || (k === on && V.playing));
    li.classList.toggle("done", k < on || (k === on && st[k].hop - 1 !== V.hop && !V.playing));
  });
  const cur = $("#vStory li.on"); if (cur) cur.scrollIntoView({block: "nearest"});
  $("#vHopLabel").textContent = `hop ${V.hop + 1} of ${V.flow.hops.length} · ${V.flow.hops[V.hop].at}`;
}
function wireSide() {
  const sel = $("#vFlow"); if (sel) sel.onchange = () => selectFlow(sel.value);
  genWire();
  $$("#vStory li").forEach(li => li.onclick = () => { stop(); goHop(+li.dataset.hop); });
  renderStoryOn();
  $$("[data-try]").forEach(b => b.onclick = () => {
    const t = V.flow.try[+b.dataset.try];
    runFault("apply", {kind: t.kind, target: t.target, ...(t.mode ? {mode: t.mode} : {})});
  });
  const rt = $("#vRunTraffic");
  if (rt) rt.onclick = async () => {
    rt.disabled = true; rt.textContent = "sending…";
    try { await post(`/labs/${LAB_ID}/exec`, {node: V.flow.from.node, cmd: V.flow.traffic.cmd, shell: true}); rt.textContent = "sent ✓"; }
    catch (e) { rt.textContent = "failed: " + e.message; }
    setTimeout(() => { rt.disabled = false; rt.textContent = "Send it"; }, 3000);
  };
  const sb = $("#vStart"); if (sb) sb.onclick = startLab;
}

// ---- start-up checklist ("the map fills in")
const STAGES = [["routers", "Routers up"], ["igp", "IGP"], ["bgp", "BGP"], ["evpn", "EVPN"], ["services", "Services"]];
const plain = n => String(n || "").replace(/^Baseline:\s*/i, "");
function checklistHtml() {
  const s = V.startup;
  if (!s) return `<div class="empty">Reading the lab…</div>`;
  const job = s.job && s.job.state === "running" ? s.job.action : null;
  const routers = Object.keys(V.nodes).filter(n => V.nodes[n].kind !== "host"), hosts = Object.keys(V.nodes).filter(n => V.nodes[n].kind === "host");
  const up = new Set(s.nodes_up);
  const rUp = routers.filter(n => up.has(n)).length, hUp = hosts.filter(n => up.has(n)).length;
  const sess = Object.values(s.bgp).reduce((a, [u, t]) => [a[0] + u, a[1] + t], [0, 0]);
  const rows = [];
  const state = ok => ok ? "ok" : s.topo_up ? "wait" : "off";
  for (const [st, title] of STAGES) {
    const cks = s.checks.filter(c => c.stage === st);
    if (st === "routers") {
      rows.push(`<li class="${state(rUp === routers.length && hUp === hosts.length)}">${title}<span class="n">${rUp}/${routers.length}</span>
        <ul><li class="${hUp === hosts.length && s.topo_up ? "ok" : "wait"}">hosts ${hUp}/${hosts.length}</li>${cks.map(ckRow).join("")}</ul></li>`);
    } else if (st === "bgp" && (sess[1] > 0 || cks.length)) {
      rows.push(`<li class="${state(sess[1] > 0 && cks.every(c => c.ok))}">${title}<span class="n" title="sessions established, counted at both ends">${sess[0]}/${sess[1]} sessions</span>
        <ul>${cks.map(ckRow).join("")}</ul></li>`);
    } else if (cks.length) {
      rows.push(`<li class="${state(cks.every(c => c.ok))}">${title}<span class="n">${cks.filter(c => c.ok).length}/${cks.length}</span><ul>${cks.map(ckRow).join("")}</ul></li>`);
    }
  }
  const since = s.job && s.job.started ? Math.round(Date.now() / 1000 - s.job.started) : null;
  const head = !s.topo_up && !job ? `<div class="locked-note">The lab is stopped. Start it and watch the map fill in: each box turns green when its own checks pass.
      <div class="row"><button class="primary" id="vStart">Start the lab</button></div></div>`
    : V.ready ? `<div class="vs-sum">✓ ${V.groups.length ? "Every box is green" : "Every node is up"}${V.readyAt ? `: ready ${V.readyAt}` : ""}. The flows are open.</div>`
    : `<div class="vs-sum">${job ? `${job === "start" ? "Deploying" : job}…${since != null ? ` ${since} s` : ""}` : "Converging"}: the flows open when ${V.groups.length ? "every box on the map is green" : "every node is up"}.</div>`;
  return `${head}<div class="vs-h">Start-up</div><ul class="ck">${rows.join("")}</ul>
    <div class="vs-h">On the map</div>
    <div class="legend3"><i></i><span>not started</span><i class="p"></i><span>starting: not every check passes yet</span><i class="g"></i><span>ready: its checks pass</span></div>`;
}
function ckRow(c) {
  const g = c.box && V.gById[c.box];
  return `<li class="${c.ok ? "ok" : "wait"}" title="${esc(c.detail || "")}">${esc(plain(c.name))}${g ? `<span class="box">${esc(g.id.toUpperCase())}</span>` : ""}</li>`;
}
// box states: a box with checks of its own is ready when they pass; one without (a pod, a transit ISP)
// when all its nodes are up and each of its routers has a BGP session up; inside a parent, never ahead of it
function boxStates() {
  const s = V.startup, out = {};
  if (!s || !s.topo_up) { V.groups.forEach(g => out[g.id] = "off"); return out; }
  const up = new Set(s.nodes_up);
  for (const g of [...V.groups].sort((a, b) => depth(a) - depth(b))) {
    const any = g.members.some(m => up.has(m));
    const own = s.checks.filter(c => c.box === g.id);
    let ready;
    if (own.length) ready = own.every(c => c.ok);
    else ready = g.members.every(m => up.has(m)) && g.members.filter(m => V.nodes[m] && V.nodes[m].kind !== "host").every(m => (s.bgp[m] || [0, 0])[0] > 0);
    if (g.parent && out[g.parent] !== "ready") ready = false;
    out[g.id] = ready ? "ready" : any ? "prog" : "off";
  }
  return out;
}
async function pollStartup() {
  clearTimeout(V.suTimer);
  try {
    V.startup = await api(`/labs/${LAB_ID}/startup`);
  } catch (e) { V.suTimer = setTimeout(pollStartup, 5000); return; }
  const prev = V.ready;
  V.boxState = boxStates();
  const busy = V.startup.job && V.startup.job.state === "running";
  // a lab without boxes (a flat map) is ready when every node is up
  V.ready = !busy && V.startup.topo_up && (V.groups.length ? V.groups.every(g => V.boxState[g.id] === "ready")
    : Object.keys(V.nodes).every(n => V.startup.nodes_up.includes(n)));
  if (V.ready && !prev) {
    const st = V.startup.job && V.startup.job.started;
    V.readyAt = st && V.startup.job.action === "start" && Date.now() / 1000 - st < 600 ? `${Math.round(Date.now() / 1000 - st)} s after Start` : "";
    if (!V.userTab || V.tab === "startup") V.tab = "flows";
    if (!V.flow) selectFlow(store.get("pyite-viewer-flow:" + LAB_ID, "") || ((V.lab.flows || [])[0] || {}).id, {keepBoxes: !!store.get("pyite-viewer-open:" + LAB_ID, "")});
  }
  if (!V.ready && prev) V.tab = "startup";
  renderState();
  if (V.tab === "startup" || V.ready !== prev) renderSide(); else renderTabs();
  drawMap();
  // fast while it converges, slow once it's ready (the boxes still turn amber if something breaks)
  // only while it converges: once ready nothing refreshes on its own (the Start-up tab looks again)
  if (!V.ready) V.suTimer = setTimeout(pollStartup, V.startup.topo_up || busy ? 2500 : 8000);
}
function renderState() {
  const s = V.startup, st = $("#vState"), busy = s && s.job && s.job.state === "running";
  st.className = "pill " + (busy ? "busy" : s && s.running ? "run" : "");
  st.textContent = busy ? (s.job.action === "start" ? "deploying…" : s.job.action + "…") : s && s.running ? "running" : "stopped";
  const r = $("#vReady");
  r.hidden = !(s && s.topo_up);
  r.className = "pill " + (V.ready ? "ok" : "busy");
  r.textContent = V.ready ? "✓ network ready" : "◌ converging";
}
async function startLab() {
  const b = $("#vStart"); if (b) { b.disabled = true; b.textContent = "starting…"; }
  try {
    const labs = await api("/labs");
    const others = labs.filter(l => l.running && l.id !== LAB_ID);
    if (others.length) {
      alert(`Other labs are running (${others.map(l => l.title).join(", ")}). Start this one from the lab page: it asks what to do with them.`);
      if (b) { b.disabled = false; b.textContent = "Start the lab"; }
      return;
    }
    await post(`/labs/${LAB_ID}/start`, {profile: store.get("pyite-profile", null), others: "keep"});
  } catch (e) { alert("Could not start: " + e.message); }
  pollStartup();
}

// =====================================================================================
// "At this hop": inspector (arrived vs left), what chose the path, next interface
// =====================================================================================
function linkBetween(a, b, ifA, ifB) {
  const c = V.links.filter(l => (l.a === a && l.b === b) || (l.a === b && l.b === a));
  const pick = c.find(l => (l.a === a ? l.a_if : l.b_if) === ifA && (!ifB || (l.a === b ? l.a_if : l.b_if) === ifB))
    || c.find(l => (l.a === a ? l.a_if : l.b_if) === ifA) || c[0];
  return pick || null;
}
const farEnd = (l, n) => l.a === n ? {node: l.b, iface: l.b_if, mine: l.a_if} : {node: l.a, iface: l.a_if, mine: l.b_if};
function liveLeaving(node) {
  // the live hop where this flow's packets leave `node`. Chosen by the path, not by the hop's `dir`
  // (unreliable on routed and EVPN links, Gitea #46): of the live links at this node, not the one back
  // to where the packet came from; the drawn next hop if it's live, else the other (ECMP) one.
  const m = liveMatch(); if (!m || !V.flow) return null;
  const byLink = Object.fromEntries(V.links.map(l => [l.id, l]));
  const i = V.flow.hops.findIndex(h => h.at === node);
  const before = new Set(V.flow.hops.slice(0, Math.max(0, i)).map(h => h.at));
  const next = (V.flow.hops[i + 1] || {}).at;
  const cand = m.hops.map(h => ({...h, l: byLink[h.link]}))
    .filter(h => h.l && (h.l.a === node || h.l.b === node) && !before.has(farEnd(h.l, node).node));
  return cand.find(h => farEnd(h.l, node).node === next) || cand[0] || null;
}
// the live link this flow's packets arrive at `node` by: one from an earlier hop (the previous one if live)
function arrivedLink(node) {
  const m = liveMatch(); if (!m || !V.flow) return null;
  const byLink = Object.fromEntries(V.links.map(l => [l.id, l]));
  const i = V.flow.hops.findIndex(h => h.at === node);
  if (i <= 0) return null;
  const before = V.flow.hops.slice(0, i).map(h => h.at);
  const cand = m.hops.map(h => byLink[h.link]).filter(l => l && (l.a === node || l.b === node) && before.includes(farEnd(l, node).node));
  return cand.find(l => farEnd(l, node).node === before[i - 1]) || cand[0] || null;
}
const realOn = l => l && V.real && V.real.find(p => p.link === l.id) || null;
// the model's layers (outer first) matched to the captured ones in order, by protocol: the real outer
// Ethernet header the model leaves out (it changes on every link) is skipped
function matchReal(model, real) {
  const out = [];
  let j = 0;
  for (const x of model) {
    const k = real.findIndex((r, n) => n >= j && r.proto === x.proto);
    if (k < 0) { out.push(null); continue; }
    out.push(real[k]); j = k + 1;
  }
  return out;
}
// one line of the values that change hop by hop
function realLine(r) {
  const f = Object.fromEntries(r.fields);
  if (r.proto === "ipv4") return `TTL ${f.TTL} · id ${f.Identification} · ${f["Total length"]} bytes`;
  if (r.proto === "ipv6") return `hop limit ${f["Hop limit"]} · ${f["Payload length"]} bytes`;
  if (r.proto === "mpls") return `label ${f.Label} · TTL ${f.TTL} · S ${f["Bottom of stack"]}`;
  if (r.proto === "eth") return `${f.Source} → ${f.Destination}`;
  if (r.proto === "udp") return `${f["Source port"]} → ${f["Destination port"]}`;
  if (r.proto === "tcp") return `${f["Source port"]} → ${f["Destination port"]} · ${f.Flags} · seq ${f.Sequence}`;
  return r.title;
}
async function pollReal() {
  const m = liveMatch();
  if (!m) { V.real = null; return; }
  try { V.real = await api(`/labs/${LAB_ID}/packets?flow=${encodeURIComponent(m.id)}`); } catch { V.real = null; }
}
// Lookups (user, 2026-12-02): "every hop has a lookup, so the visualizer should too", in tabs by layer.
// The flow's own `why:` commands go into the tab that fits them (or the one named by `layer:`); every
// layer the hop works at and that has no hand-written command gets one made from the hop's packet,
// always narrowed to this packet's route, label, group or VNI rather than a whole table.
const LAYERS = ["L2", "L3", "MPLS", "VXLAN", "SRv6", "Multicast", "NAT", "QoS"];
function layerOf(w) {
  if (w.layer) return w.layer;
  const c = w.cmd.toLowerCase();
  if (/conntrack|\bnft\b|\bnat\b/.test(c)) return "NAT";
  if (/\brpf\b/.test(c)) return "L3";   // the unicast lookup a multicast router checks
  if (/igmp|\bpim\b|mroute|msdp|multicast/.test(c)) return "Multicast";
  if (/mpls|\bldp\b/.test(c)) return "MPLS";
  if (/srv6|seg6/.test(c)) return "SRv6";
  if (/segment-routing/.test(c)) return "MPLS";
  if (/evpn|vxlan|\bvni\b/.test(c)) return /\bmac\b|arp-cache/.test(c) ? "L2" : "VXLAN";
  if (/\btc\b|qdisc|ip -s link|ethtool/.test(c)) return "QoS";   // queues, drops and ECN marks
  if (/\bbgp\b|ospf|isis/.test(c)) return "L3";
  if (/neigh|\barp\b|\bfdb\b|bridge|\bmac\b/.test(c)) return "L2";
  return "L3";
}
const IPRE = /(\d+\.\d+\.\d+\.\d+|[0-9a-f]*:[0-9a-f:]*:[0-9a-f]*)/i;
function ipEnds(layer) {   // "ipv4 198.18.149.x → 203.0.113.20": the literal addresses either side of the arrow
  const [a, b] = String(layer.text || "").replace(/^ipv[46]\s*/, "").split("→");
  const m = x => { const r = x && IPRE.exec(x.trim().split(/\s+/)[0]); return r ? r[1] : null; };
  return {src: m(a), dst: m(b)};
}
function genLookups(h, pk, dev, reals) {
  const nd = V.nodes[h.at] || {}, host = nd.kind === "host";
  if (!host && nd.kind !== "frr") return [];
  const f = V.flow, g = [];
  const isIp = l => l.proto === "ipv4" || l.proto === "ipv6";
  const outer = L => (L || []).find(l => !/^(eth|vlan|802)/.test(l.proto || ""));
  const layers = [...(pk.arrived || []), ...(pk.left || [])];
  // L2: the neighbor on the interface the packet leaves by (or, where it is delivered, came in on)
  if (dev) g.push({cmd: `ip -br link show dev ${dev}; ip neigh show dev ${dev}`, via: "sh", layer: "L2",
    shows: h.out ? `${h.at}'s own MAC on ${dev} (the frame's source), then the neighbors it has learned there by ARP or ND (its destination; none for multicast, whose MAC comes from the group)`
      : `${h.at}'s MAC on ${dev}, where the frame was addressed, then the neighbor that sent it`});
  // L3: the lookup on the address this router reads (the outer one, for VXLAN), unless it switches labels
  const inOuter = outer(pk.arrived), mplsIn = inOuter && inOuter.proto === "mpls";
  const ipl = (pk.arrived || pk.left || []).find(isIp);
  const ends = ipl ? ipEnds(ipl) : {};
  const dst = ends.dst || f.to.ip, src = ends.src || f.from.ip, v6 = String(dst).includes(":");
  const isGroup = x => x && /^2(2[4-9]|3\d)\./.test(x) && !/^224\.0\.0\./.test(x);
  const mcast = !v6 && /^2(2[4-9]|3\d)\./.test(dst);
  // a join (IGMP report, PIM join) travels towards the source: its group and source are in its words
  const ctl = layers.filter(l => l.proto === "igmp" || l.proto === "pim").map(l => l.text).join(" ");
  const pushesMpls = layers.some(l => l.proto === "mpls" && l.op === "push");
  if (ctl) {
    const grp = [dst, ...(ctl.match(/\d+\.\d+\.\d+\.\d+/g) || [])].find(isGroup);
    const srcj = (/\{\s*(\d+\.\d+\.\d+\.\d+)/.exec(ctl) || /\((\d+\.\d+\.\d+\.\d+)\s*,/.exec(ctl) || [])[1];
    if (!host && grp) g.push({cmd: `show ip mroute ${grp}`, layer: "Multicast", shows: `the multicast route for ${grp} as it is being built: the join adds the interface it came in on`});
    if (!host && srcj) g.push({cmd: `show ip rpf ${srcj}`, layer: "L3", shows: `the join goes out of the interface this router uses to reach the source ${srcj}`});
  } else if (mcast) {
    if (!host) {
      g.push({cmd: `show ip mroute ${dst}`, layer: "Multicast", shows: `the multicast route for group ${dst}: where it comes in and every interface it is copied out of`});
      g.push({cmd: `show ip rpf ${src}`, layer: "L3", shows: `the reverse-path check: the packet must arrive on the interface this router would use to reach the source ${src}`});
    }
  } else if (!mplsIn && dst) {
    g.push(host ? {cmd: `ip ${v6 ? "-6 " : ""}route get ${dst}`, via: "sh", layer: "L3", shows: `the route to ${dst}, and the source address the host picks`}
      : {cmd: `show ${v6 ? "ipv6" : "ip"} route vrf all ${dst}`, layer: "L3",
         shows: `the route to ${dst}: the longest match, who taught it, and the next hop${pushesMpls ? " with the label it pushes" : ""}`});
  }
  // MPLS: the label this router swaps or pops (from the flow's words, or the captured packet)
  if (!host && (mplsIn || layers.some(l => l.proto === "mpls" && l.op))) {
    const real = reals && (reals.a || []).find(r => r && r.proto === "mpls");
    const said = (pk.arrived || []).filter(l => l.proto === "mpls").map(l => (/\b(\d{2,7})\b/.exec(l.text) || [])[1]).find(Boolean);
    const label = said || (real && Object.fromEntries(real.fields).Label);
    if (mplsIn) g.push(label ? {cmd: `show mpls table ${label}`, layer: "MPLS", shows: `what this router does with label ${label}: swap it, or pop it (implicit-null) one hop before the end`}
      : {cmd: "show mpls table", layer: "MPLS", shows: "the label table: incoming label, outgoing label and next hop"});
  }
  // VXLAN: at the VTEPs that wrap or unwrap the frame (the spines between only route the outer packet)
  const vni = layers.filter(l => l.proto === "vxlan" && (l.op === "push" || l.op === "pop")).map(l => (/vni\s*(\d+)/.exec(l.text) || [])[1]).find(Boolean);
  if (!host && vni) g.push({cmd: `show evpn vni ${vni}`, layer: "VXLAN", shows: `VNI ${vni}: its VTEPs, the local bridge, and how many MACs EVPN has learned in it`});
  return g;
}
function lookupTabs(h, pk, dev, reals) {
  const tabs = {};
  const add = (w, gen) => (tabs[layerOf(w)] = tabs[layerOf(w)] || []).push({...w, gen});
  (h.why || []).forEach(w => add(w, false));
  genLookups(h, pk, dev, reals).forEach(w => { if (!tabs[w.layer]) add(w, true); });
  for (const k of Object.keys(tabs)) {   // a generated L3 next to a hand-written one of another layer: keep it
    if (tabs[k].some(w => w.gen) && tabs[k].some(w => !w.gen)) tabs[k] = tabs[k].filter(w => !w.gen);
  }
  return LAYERS.filter(k => tabs[k]).map(k => ({name: k, items: tabs[k]}));
}
// the tab the hop opens on: the one its own words are about, else where it does its work
function defaultTab(h, pk, tabs) {
  const has = n => tabs.some(t => t.name === n);
  if ((h.why || []).length) return layerOf(h.why[0]);
  const inOuter = (pk.arrived || []).find(l => !/^(eth|vlan|802)/.test(l.proto || ""));
  if (inOuter && inOuter.proto === "mpls" && has("MPLS")) return "MPLS";
  if ((pk.arrived || []).concat(pk.left || []).some(l => l.proto === "vxlan" && l.op) && has("VXLAN")) return "VXLAN";
  if (has("Multicast")) return "Multicast";
  return has("L3") ? "L3" : tabs[0].name;
}
function renderHop() {
  const H = $("#vHop");
  if (V.animating) { V.pendingRender = true; return; }   // after the push/pop animation
  if (!V.flow) { H.innerHTML = `<div class="empty">${V.ready ? "Pick a flow on the left." : "The flows open once the network is ready (every box green)."}</div>`; H._html = H._at = null; $("#vHopLabel").textContent = ""; return; }
  const h = V.flow.hops[V.hop], pk = V.packets[V.hop], next = V.flow.hops[V.hop + 1];
  const nd = V.nodes[h.at] || {};
  const out = h.out == null ? [] : [].concat(h.out);
  // the link drawn to the next hop: of several outputs (ECMP), the one that leads to it
  let l = null;
  if (next) for (const o of out.length ? out : [null]) {
    l = linkBetween(h.at, next.at, o, next.in);
    if (l && (!o || farEnd(l, h.at).mine === o)) break;
  }
  const liveOut = liveLeaving(h.at);
  // the inspector
  // the real packets: this flow's last frame on the link it arrived by and on the link it left by
  const realIn = realOn(arrivedLink(h.at)), realOut = realOn(liveOut && liveOut.l);
  const reals = {a: realIn && matchReal(pk.arrived || [], realIn.layers), l: realOut && matchReal(pk.left || [], realOut.layers)};
  const lyr = (L, side) => L.map((x, k) => {
    const r = reals[side] && reals[side][k];
    return `<button class="lyr ${x.op || ""} ${V.layerSel && V.layerSel.side === side && V.layerSel.k === k ? "sel" : ""}" data-side="${side}" data-k="${k}">
      ${x.op ? `<span class="op">${{pop: "popped", push: "pushed", rewrite: "rewritten"}[x.op]}</span>` : ""}<span class="txt">${esc(x.text)}</span>
      ${x.op === "rewrite" ? `<span class="note">${esc(x.note)}</span>` : ""}${r ? `<span class="real">${esc(realLine(r))}</span>` : ""}</button>`; }).join("");
  const arrived = pk.arrived ? lyr(pk.arrived, "a") : `<div class="muted">Born here: ${esc(h.at)} sends it.</div>`;
  const left = pk.delivered ? `<div class="muted">Delivered: the host hands it to the application${V.flow.traffic && V.flow.traffic.port ? ` on port ${esc(V.flow.traffic.port)}` : ""}.</div>` : lyr(pk.left || [], "l");
  let fields = "";
  if (V.layerSel) {
    const side = V.layerSel.side, real = side === "a" ? realIn : realOut;
    const L = (side === "a" ? pk.arrived : pk.left) || [];
    const x = L[V.layerSel.k], r = reals[side] && reals[side][V.layerSel.k];
    if (x && r) {
      const lk = V.links.find(l => l.id === real.link), fe = lk && farEnd(lk, h.at);
      fields = `<div class="fields"><h5>${esc(r.title)}</h5>
        <div class="muted">Captured ${side === "a" ? "arriving on" : "leaving by"} ${esc(h.at)} ${esc(fe ? fe.mine : "")}${fe ? ` (${side === "a" ? "from" : "to"} ${esc(fe.node)})` : ""}, ${esc(real.age)} s ago</div>
        ${real.same ? `<div class="muted">The same packet at every hop: ${esc(real.packet)}</div>` : real.same === false ? `<div class="muted warn">The followed packet wasn't kept on this link; this is another packet of the flow (${esc(real.packet)}).</div>` : ""}
        <table>${r.fields.map(([k, v]) => `<tr><td>${esc(k)}</td><td>${esc(v)}</td></tr>`).join("")}</table></div>`;
    } else if (x) {
      fields = `<div class="fields"><h5>${esc(x.text)}</h5><div class="muted">${!(V.startup && V.startup.running) ? "Start the lab to see this packet's real fields."
        : "No packet of this flow seen on that link in the last minute" + (V.flow.traffic && V.flow.traffic.generator ? ": is the generator running? labctl traffic <lab> status" : V.flow.traffic && !V.flow.traffic.running ? ": press Send it on the left." : ".")}</div></div>`;
    }
  }
  // the lookups, by layer: a click on a tab keeps that layer from hop to hop while it exists; play
  // follows each hop's own tab
  const dev = h.out ? (l ? farEnd(l, h.at).mine : out[0]) : h.in;
  const tabs = lookupTabs(h, pk, dev, reals);
  const tab = tabs.length ? (!V.playing && V.whyTab && tabs.find(t => t.name === V.whyTab)) || tabs.find(t => t.name === defaultTab(h, pk, tabs)) || tabs[0] : null;
  V.whyItems = tab ? tab.items : [];
  // what happened here, step by step (viewer-explain.js)
  let steps = [];
  try { steps = explainHop(V.flow, V.hop, pk, {next: next && next.at, dev, reals, tabs: tabs.map(t => t.name)}); } catch (e) { console.warn("explainHop", e); }
  const stepsHtml = steps.length ? `<div class="hh">What happened here</div><ol class="steps">${steps.map(x => `<li>${x}</li>`).join("")}</ol>` : "";
  const why = tab ? `<div class="ltabs">${tabs.map(t => `<button data-ltab="${t.name}" class="${t === tab ? "sel" : ""}">${t.name}</button>`).join("")}</div>`
    + tab.items.map(w => {
    const c = V.whyCache[`${h.at}|${w.cmd}`];
    return `<div class="why"><code>${esc(w.cmd)}</code>${w.via === "sh" ? ` <span class="muted">(shell)</span>` : ""}
      ${w.shows ? `<div class="shows">→ ${esc(w.shows)}</div>` : ""}
      ${c ? `<pre>${esc(c.out)}</pre>` : V.startup && V.startup.running ? `<span class="muted">running on ${esc(h.at)}…</span>` : `<span class="muted">Start the lab to run it live.</span>`}</div>`;
  }).join("") : "";
  // next interface
  let nexti;
  if (!next) nexti = `<div class="muted">${esc(h.at)} is where the packet lands.</div>`;
  else {
    const fe = l ? farEnd(l, h.at) : null;
    nexti = `<div class="big"><span class="lbl">Next: </span>${esc(fe ? fe.mine : out[0] || "?")} → ${esc(next.at)}${fe ? ` ${esc(fe.iface)}` : ""}</div>
      ${out.length > 1 ? `<div class="muted">ECMP: ${out.map(esc).join(" or ")}; the drawn path takes ${esc(fe ? fe.mine : out[0])}.${V.flow.ecmp ? ` The choice is pinned by ${esc(V.flow.ecmp.pinned_by)}.` : ""}</div>` : ""}`;
    if (liveOut) {
      const lf = farEnd(liveOut.l, h.at);
      const same = lf.node === next.at;
      nexti += `<div class="live ${same ? "" : "diff"}"><b>Seen live:</b> the real packets leave by ${esc(lf.mine)} to ${esc(lf.node)}, as <b>${esc(liveOut.encap)}</b>.
        ${same ? "" : `<br>The real packets of this connection take ${esc(lf.node)}, not ${esc(next.at)}: the other ECMP path, chosen by the hash.`}</div>`;
    } else if (V.liveOn && V.startup && V.startup.running && liveMatch()) {
      nexti += `<div class="muted" style="margin-top:8px">Captured: not seen leaving here.</div>`;
    }
  }
  // crafted flows: loss and reordering on the link in and the link out
  const inL = arrivedLink(h.at), sIn = seqOn(inL), sOut = seqOn(liveOut && liveOut.l);
  if (sIn || sOut) {
    const row = (lbl, l, s) => s ? `<div class="${seqBad(s) ? "bad" : ""}">${lbl} ${esc(farEnd(l, h.at).node)}: ${esc(seqLine(s))}</div>` : "";
    nexti += `<div class="seqs"><b>Sequence numbers</b> <span class="muted">(last 10 s)</span>
      ${row("In from", inL, sIn)}${row("Out to", liveOut && liveOut.l, sOut)}</div>`;
  }
  // Two columns (user, 2026-12-02): the hop and its packet, then what chose the path. Where there is a
  // lookup to show, the next hop is one line under the hop's words; where there is none, "it follows the
  // route" says nothing the next hop doesn't, so the second column shows the next hop itself.
  // Three panels under the map (user, 2026-12-02): the packet as it flows, the lookups, and the
  // explanation of what happened here
  const html = `<div><div class="hh">The packet at ${esc(h.at)}</div>
      <div class="insp"><div class="col"><h5>Arrived${h.in ? ` on ${esc(h.in)}` : ""}</h5>${arrived}</div><div class="col" id="vLeftCol"><h5>Left${out.length ? ` by ${esc(out.join(" / "))}` : ""}</h5>${left}</div></div>${fields}</div>
    <div><div class="hh">Lookups on ${esc(h.at)}</div>${why || `<div class="muted">No lookups for this node.</div>`}</div>
    <div><div class="hopname">${esc(h.at)} <span class="muted">${esc(labelRest(h.at, nd.label) || nd.kind || "")} · hop ${V.hop + 1}</span></div>
      ${h.say ? `<div class="hopsay">${esc(h.say)}</div>` : V.flow.generated ? `<div class="hopsay gen">${esc(genSay(V.flow, V.hop))}</div>` : ""}
      <div class="nexti inline">${nexti}</div>
      ${stepsHtml}</div>`;
  // the live poll and the why refresh re-render every few seconds: leave the panel alone when nothing
  // changed, and keep where the learner scrolled to while it stays on the same hop (Gitea #47)
  const at = `${V.flow.id}|${V.hop}`;
  if (H._html === html && H._at === at) { renderStoryOn(); runWhy(); return; }
  const scrolled = H._at === at ? [...H.children, ...$$("pre", H)].map(e => e.scrollTop) : null;
  H.innerHTML = html;
  H._html = html; H._at = at;
  if (scrolled) [...H.children, ...$$("pre", H)].forEach((e, k) => { if (scrolled[k]) e.scrollTop = scrolled[k]; });
  $$("[data-ltab]", H).forEach(b => b.onclick = () => { V.whyTab = b.dataset.ltab; renderHop(); });
  $$("[data-ltabref]", H).forEach(a => a.onclick = e => { e.preventDefault(); V.whyTab = a.dataset.ltabref; renderHop(); });
  $$(".lyr", H).forEach(b => b.onclick = () => {
    const s = {side: b.dataset.side, k: +b.dataset.k};
    V.layerSel = V.layerSel && V.layerSel.side === s.side && V.layerSel.k === s.k ? null : s;
    renderHop();
  });
  renderStoryOn();
  runWhy();
}
let whyTimer = null;
function runWhy() {
  clearTimeout(whyTimer);
  V.whyBusy = false;
  if (!V.flow || !V.startup || !V.startup.running) return;
  const h = V.flow.hops[V.hop];
  const todo = (V.whyItems || []).filter(w => !V.whyCache[`${h.at}|${w.cmd}`]);   // the open tab, once per capture
  if (!todo.length) { V.whyBusy = false; return; }
  V.whyBusy = true;   // play waits for the output before it starts the hop's reading time
  whyTimer = setTimeout(async () => {
    await Promise.all(todo.map(async w => {
      try {
        const r = await post(`/labs/${LAB_ID}/exec`, {node: h.at, cmd: w.cmd, shell: w.via === "sh"});
        V.whyCache[`${h.at}|${w.cmd}`] = {out: (r.out || "").trimEnd() || "(no output)", t: Date.now()};
      } catch (e) { V.whyCache[`${h.at}|${w.cmd}`] = {out: "could not run: " + e.message, t: Date.now()}; }
    }));
    if (V.flow && V.flow.hops[V.hop].at === h.at) { if (V.animating) V.pendingRender = true; else renderHop(); }
    if (V.flow && V.flow.hops[V.hop] === h) V.whyBusy = false;
  }, V.playing ? 150 : 250);
}

// VM utilization (user, 2026-12-01): the lab page's CPU and memory bars, on the same 10 s cadence
const resLevel = pct => pct >= 90 ? "red" : pct >= 75 ? "amber" : "ok";
async function resTick() {
  const b = $("#vRes");
  const bar = (k, pct) => `<span class="rk">${k}</span><span class="rt"><i class="${pct == null ? "" : resLevel(pct)}" style="width:${Math.max(0, Math.min(100, pct || 0))}%"></i></span><span class="rp">${pct == null ? "…" : `${Math.round(pct)}%`}</span>`;
  let d = null;
  try { d = await api("/resources"); } catch {}
  if (!d || d.pending) { b.innerHTML = bar("CPU", null) + bar("MEM", null); b.className = "respill"; }
  else {
    b.className = `respill ${resLevel(Math.max(d.pct.mem, d.pct.cpu, d.pct.disk >= 75 ? d.pct.disk : 0))}`;
    b.innerHTML = bar("CPU", d.pct.cpu) + bar("MEM", d.pct.mem);
    const lab = (d.labs || []).find(l => l.id === LAB_ID);
    b.title = `VM: CPU ${d.pct.cpu}% (30 s, ${d.ncpu} CPUs) · memory ${(d.mem.used_mb / 1024).toFixed(1)} of ${(d.mem.total_mb / 1024).toFixed(1)} GB (${d.pct.mem}%) · disk ${d.pct.disk}%`
      + (lab ? `\nThis lab: ${(lab.mem_mb / 1024).toFixed(1)} GB, CPU ${Math.round(lab.cpu)}%` : "");
  }
  setTimeout(resTick, document.hidden ? 30000 : 10000);
}

// =====================================================================================
// Faults: click a link on the map to pull its cable, a
// node to power it off or hang it. With a flow picked, a probe (ping 100 a second from the flow's
// source, run by the server) times the outage; the map then shows the old path as a ghost and the new
// one live, and the card on the map gives the downtime, the probes lost, the hop that rerouted and the
// routes that changed there. Every fault stays until Restore.
// =====================================================================================
const faultLinks = () => new Set(V.faults.flatMap(f => f.links || []));
const linkById = id => V.links.find(l => l.id === id);
const linkName = l => `${l.a} ${l.a_if} ⇄ ${l.b} ${l.b_if}`;
function faultTitle(f) {
  if (f.kind === "link") { const l = linkById(f.target); return `✂ ${l ? `${l.a} ⇄ ${l.b}` : f.target}`; }
  return `${f.mode === "hang" ? "❄" : "⏻"} ${f.target} ${f.mode === "hang" ? "hung" : "off"}`;
}
const faultId = a => a.kind === "link" ? "link:" + a.target : "node:" + a.target;
function faultLabel(op, args) {
  if (op === "restore_all") return "Restoring every fault";
  if (op === "restore") { const f = V.faults.find(x => x.id === args.id); return `Restored ${f ? faultTitle(f) : args.id}`; }
  if (args.kind === "link") { const l = linkById(args.target); return `✂ Pulled ${l ? linkName(l) : args.target}`; }
  return `${args.mode === "hang" ? "❄ Hung" : "⏻ Powered off"} ${args.target}`;
}
async function loadFaults(scan = false) {
  try {
    const d = await api(`/labs/${LAB_ID}/faults${scan ? "?scan=1" : ""}`);
    V.faults = d.faults || [];
    V.probe = d.probe;
  } catch { V.faults = []; }
  renderFaultBar(); drawMap();
}
function closeMenu() { const m = $("#vFMenu"); if (m) m.remove(); V.menu = null; }
function faultMenu(what, e) {
  closeMenu();
  const running = V.startup && V.startup.running;
  const busy = V.probe && V.probe.state === "running";
  const can = running && !busy ? "" : "disabled";
  const m = document.createElement("div");
  m.id = "vFMenu"; m.className = "fmenu";
  const flowLinks = new Set(((liveMatch() || {}).hops || []).map(h => h.link));
  const note = !running ? `<div class="muted">Start the lab to break things.</div>`
    : busy ? `<div class="muted">Measuring the last fault: wait for it to finish.</div>`
    : V.flow ? `<div class="muted">Measured against the flow: ${esc(V.flow.title)}</div>` : `<div class="muted">Pick a flow first to measure what this does to it.</div>`;
  if (what.links) {
    const ids = [...what.links].sort((a, b) => flowLinks.has(b) - flowLinks.has(a));
    const shown = ids.slice(0, 8);
    m.innerHTML = `<h5>${ids.length === 1 ? "Cable" : `${ids.length} cables here`}</h5>${note}
      ${shown.map(id => {
        const l = linkById(id), f = V.faults.find(x => x.kind === "link" && x.target === id), held = !f && faultLinks().has(id);
        return `<div class="fm-row"><span>${esc(linkName(l))}${flowLinks.has(id) ? ` <span class="tag">carries this flow</span>` : ""}</span>
          ${f ? `<button data-restore="${esc(f.id)}" ${busy ? "disabled" : ""}>Reconnect</button>` : held ? `<span class="muted">dark: a node on it is off</span>`
            : `<button data-cut="${esc(id)}" ${can}>✂ Pull this cable</button>`}${HOST() ? `<button data-cap="${esc(id)}" title="Capture the packets on this cable, in a panel">Capture</button>` : ""}</div>`; }).join("")}
      ${ids.length > shown.length ? `<div class="muted">and ${ids.length - shown.length} more: open the box to pick one of them.</div>` : ""}`;
  } else {
    const n = what.node, d = V.nodes[n] || {}, f = V.faults.find(x => x.kind === "node" && x.target === n);
    m.innerHTML = `<h5>${esc(n)}${labelRest(n, d.label) ? ` <span class="muted">${esc(labelRest(n, d.label))}</span>` : ""}</h5>
      ${HOST() ? `<div class="fm-row"><span><b>Terminal</b><br><span class="muted">Its CLI and shell, in a panel.</span></span><button data-term>Open</button></div>` : ""}${note}
      ${f ? `<div class="fm-row"><span>${f.mode === "hang" ? "❄ Hung (frozen)" : "⏻ Powered off"}</span><button data-restore="${esc(f.id)}" ${busy ? "disabled" : ""}>Restore</button></div>`
        : `<div class="fm-row"><span><b>⏻ Power off</b><br><span class="muted">All its cables go dark: its neighbors notice at once.</span></span><button data-node="off" ${can}>Power off</button></div>
           <div class="fm-row"><span><b>❄ Hang</b><br><span class="muted">Frozen with its cables still up: its neighbors notice only when BGP's hold timer (9 s) runs out.</span></span><button data-node="hang" ${can}>Hang</button></div>`}`;
  }
  const r = $("#vMap").getBoundingClientRect();
  $("#vMap").appendChild(m);
  m.style.left = Math.max(8, Math.min(e.clientX - r.left + 10, r.width - m.offsetWidth - 8)) + "px";
  m.style.top = Math.max(8, Math.min(e.clientY - r.top + 10, r.height - m.offsetHeight - 8)) + "px";
  V.menu = what;
  $$("[data-cut]", m).forEach(b => b.onclick = () => runFault("apply", {kind: "link", target: b.dataset.cut}));
  $$("[data-node]", m).forEach(b => b.onclick = () => runFault("apply", {kind: "node", target: what.node, mode: b.dataset.node}));
  $$("[data-restore]", m).forEach(b => b.onclick = () => runFault("restore", {id: b.dataset.restore}));
  $$("[data-cap]", m).forEach(b => b.onclick = () => { closeMenu(); HOST()?.openCapture(b.dataset.cap); });
  $$("[data-term]", m).forEach(b => b.onclick = () => { closeMenu(); HOST()?.openNode(what.node); });
}
function renderFaultBar() {
  const B = $("#vFaults"); if (!B) return;
  B.hidden = !V.faults.length;
  const busy = V.probe && V.probe.state === "running" ? "disabled" : "";
  B.innerHTML = `<b>Faults</b> ${V.faults.map(f => `<span class="fchip">${esc(faultTitle(f))} <button data-restore="${esc(f.id)}" ${busy} title="Undo this fault">Restore</button></span>`).join("")}
    ${V.faults.length > 1 ? `<button data-all ${busy}>Restore all</button>` : ""}`;
  $$("[data-restore]", B).forEach(b => b.onclick = () => runFault("restore", {id: b.dataset.restore}));
  const all = $("[data-all]", B); if (all) all.onclick = () => runFault("restore_all", {});
}

// --- routing tables before and after, and the paths (pure: tested on their own)
// `show ip route vrf all` -> {"vrf|prefix": the route's lines, without its uptime}
function routeBlocks(text) {
  const out = {};
  let vrf = "default", cur = null;
  for (const raw of String(text || "").split("\n")) {
    const line = raw.replace(/\s+$/, "");
    const v = line.match(/^(?:IPv[46] unicast )?VRF\s+(\S+?):?$/);
    if (v) { vrf = v[1]; cur = null; continue; }
    if (/^Codes:/.test(line) || !line.trim()) { cur = null; continue; }
    const r = line.match(/^[A-Za-z][>*=q~ ]*\s*([\da-fA-F][\d.:a-fA-F]*\/\d+)/);
    if (r) { cur = `${vrf}|${r[1]}`; out[cur] = [line]; continue; }
    if (cur && /^\s/.test(line)) out[cur].push(line);
  }
  const norm = l => l.replace(/\b\d{2}:\d{2}:\d{2}\b|\b\d+d\d+h\d+m\b|\b\d+w\d+d\d+h\b/g, "").replace(/,\s*$/, "").replace(/\s+/g, " ").trim();
  return Object.fromEntries(Object.entries(out).map(([k, ls]) => [k, ls.map(norm)]));
}
const ip4 = a => a.split(".").reduce((n, o) => n * 256 + (+o), 0);
function covers(prefix, ip) {   // does an IPv4 prefix contain this address?
  const [net, len] = String(prefix).split("/");
  if (!ip || !/^\d+\.\d+\.\d+\.\d+$/.test(net) || !/^\d+\.\d+\.\d+\.\d+$/.test(ip)) return false;
  const size = 2 ** (32 - +len);
  return Math.floor(ip4(net) / size) === Math.floor(ip4(ip) / size);
}
function routeDiff(before, after, dst) {
  const a = routeBlocks(before), b = routeBlocks(after), out = [];
  for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
    if ((a[k] || []).join("\n") === (b[k] || []).join("\n")) continue;
    const [vrf, prefix] = k.split("|");
    out.push({key: k, vrf, prefix, before: a[k] || null, after: b[k] || null});
  }
  // learned routes (BGP, OSPF, IS-IS...) first: they are the routing change; the cut interface's own
  // connected and local routes are the noise around it
  // the route this flow's destination uses first, longest match first
  const own = d => /^[CL]/.test((d.before || d.after)[0]);
  const rank = d => covers(d.prefix, dst) ? -(+d.prefix.split("/")[1]) - 100 : own(d) ? 1 : 0;
  return out.sort((x, y) => rank(x) - rank(y));
}
// a flow's links (link ids, in any order) as a path from its source: {nodes, links}
function orderedPath(ids, from) {
  const left = new Set(ids), nodes = [from], links = [];
  for (let n = from; ;) {
    const l = [...left].map(linkById).find(x => x && (x.a === n || x.b === n));
    if (!l) break;
    left.delete(l.id);
    n = l.a === n ? l.b : l.a;
    links.push(l.id); nodes.push(n);
  }
  return {nodes, links};
}
// the node that chose differently: where the old and new paths part. With no new path, the last node
// before the fault on the old one (where the flow now dies).
function divergence(oldP, newP, faulty) {
  if (newP.links.length) {
    for (let i = 0; i < oldP.links.length; i++) if (oldP.links[i] !== newP.links[i]) return oldP.nodes[i];
    return null;
  }
  for (let i = 0; i < oldP.links.length; i++)
    if (faulty.links.has(oldP.links[i]) || faulty.nodes.has(oldP.nodes[i + 1])) return oldP.nodes[i];
  return null;
}
// the flow in a /flows answer: its own packets when seen, else the probe's pings (same source and destination)
function findFlow(list, f) {
  const port = f.traffic && f.traffic.port;
  const mine = l => l.dst === f.to.ip && fromSource(l, f);
  const app = (list || []).find(l => mine(l) && (!port || String(l.proto).endsWith("/" + port)));
  if (app) return {m: app, by: "app"};
  const ping = (list || []).find(l => mine(l) && l.proto === "ICMP");
  return ping ? {m: ping, by: "probe"} : null;
}
const ROUTES = "show ip route vrf all";
async function routesOn(nodes) {
  const out = {};
  await Promise.all([...nodes].filter(n => V.nodes[n] && (V.nodes[n].family || V.nodes[n].kind) === "frr").map(async n => {
    try { out[n] = (await post(`/labs/${LAB_ID}/exec`, {node: n, cmd: ROUTES})).out || ""; } catch { out[n] = null; }
  }));
  return out;
}
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function runFault(op, args) {
  closeMenu();
  if (V.fx && !["done", "error"].includes(V.fx.state)) return;
  const f = V.flow, running = V.startup && V.startup.running;
  const probe = f && running && f.from && f.to ? {node: f.from.node, src: f.from.ip, dst: f.to.ip, flow: f.id} : null;
  const fx = V.fx = {op, args, flow: f && f.id, title: faultLabel(op, args), state: "snapshot", t0: Date.now()};
  renderFx();
  try {
    if (!probe) {
      await post(`/labs/${LAB_ID}/faults`, {op, ...args});
      fx.state = "plain";
      await loadFaults(); renderFx(); return;
    }
    // the routes on every router the flow crosses now, to compare with afterwards
    const m = liveMatch();
    const near = new Set([...hopNodes(), ...((m && m.hops) || []).flatMap(h => { const l = linkById(h.link); return l ? [l.a, l.b] : []; })]);
    fx.routesBefore = await routesOn(near);
    const r = await post(`/labs/${LAB_ID}/faults`, {op, ...args, probe});
    fx.state = "measuring"; fx.probe = r.probe; fx.t0 = Date.now(); renderFx();
    await loadFaults();
    for (let miss = 0; ;) {
      await sleep(1000);
      let d;
      try { d = await api(`/labs/${LAB_ID}/faults`); miss = 0; }
      catch (e) { if (++miss > 15) throw e; continue; }   // the UI server restarting: wait for it
      if (!d.probe) throw new Error("the UI server restarted during the measurement; the fault list above shows what is in place");
      V.faults = d.faults || []; fx.probe = V.probe = d.probe;
      renderFaultBar();
      if (!d.probe || d.probe.state !== "running") break;
    }
    drawMap();
    const p = fx.probe;
    if (!p || p.state === "error") throw new Error((p && p.error) || "the probe failed");
    fx.state = "paths"; renderFx();
    // the path just before the fault, and the one since the flow came back
    const before = await api(`/labs/${LAB_ID}/flows?since=${p.t_fault - 8}&until=${p.t_fault}`);
    let after = [];
    if (p.back) for (let i = 0; i < 4; i++) {   // the lab's own traffic is a packet every 1 to 3 s
      // the path once routing has settled: the last 3 s of the measurement (a reroute can take two steps)
      after = await api(`/labs/${LAB_ID}/flows?since=${Math.max((p.back_at || p.t_fault) + 0.05, p.t_end - 3)}`);
      const hit = findFlow(after, f);
      if (hit && hit.by === "app") break;
      await sleep(1500);
    }
    const o = findFlow(before, f);
    fx.oldLinks = o ? o.m.hops.map(h => h.link) : [];
    // the probe's own path before the fault: under ECMP its pings may hash onto another path than the flow
    const pings = (before || []).find(l => l.dst === f.to.ip && l.proto === "ICMP" && fromSource(l, f));
    fx.probeLinks = pings ? pings.hops.map(h => h.link) : null;
    await comparePaths(fx, f, p.back ? after : []);
  } catch (e) {
    fx.state = "error"; fx.error = e.message;
    await loadFaults();
  }
  renderFx(); drawMap(); renderHop(); renderSnap();
}
// the flow's path now (`after`, a /flows answer) against the one before: where they part, and the
// routes that changed there since just before the fault
async function comparePaths(fx, f, after) {
  const n = findFlow(after, f);
  fx.newLinks = n ? n.m.hops.map(h => h.link) : [];
  fx.newBy = n && n.by;
  V.live = after; V.snapAt = new Date();   // the live overlay, the inspector and "Next" follow the new path
  const faulty = {links: faultLinks(), nodes: new Set(V.faults.filter(x => x.kind === "node").map(x => x.target))};
  if (fx.op === "apply" && fx.args.kind === "link") faulty.links.add(fx.args.target);
  if (fx.op === "apply" && fx.args.kind === "node") faulty.nodes.add(fx.args.target);
  const oP = orderedPath(fx.oldLinks, f.from.node), nP = orderedPath(fx.newLinks, f.from.node);
  fx.at = divergence(oP, nP, faulty);
  const hit = ids => (ids || []).some(id => { const l = linkById(id); return faulty.links.has(id) || (l && (faulty.nodes.has(l.a) || faulty.nodes.has(l.b))); });
  fx.missed = fx.op === "apply" && hit(fx.oldLinks) && fx.probeLinks && fx.probeLinks.length && !hit(fx.probeLinks);
  fx.diff = null;
  if (fx.at) {
    fx.wasNext = oP.nodes[oP.nodes.indexOf(fx.at) + 1] || null;
    fx.nowNext = nP.nodes.includes(fx.at) ? nP.nodes[nP.nodes.indexOf(fx.at) + 1] || null : null;
    const now = await routesOn([fx.at]);
    fx.diff = fx.routesBefore[fx.at] != null && now[fx.at] != null ? routeDiff(fx.routesBefore[fx.at], now[fx.at], f.to.ip) : null;
  }
  fx.state = "done"; fx.lookedAt = new Date();
  await pollReal();
}
// "Look again" (nothing refreshes on its own): a link put back is used again only once its routing
// adjacency or session is up again (IS-IS ~30 s on Lab 3), slower than losing it
async function lookAgain(fx) {
  const f = (V.lab.flows || []).find(x => x.id === fx.flow);
  if (!f) return;
  fx.state = "paths"; renderFx();
  try { await comparePaths(fx, f, await api(`/labs/${LAB_ID}/flows`)); }
  catch (e) { fx.state = "error"; fx.error = e.message; }
  renderFx(); drawMap(); renderHop(); renderSnap();
}
// the ghost: links the flow used before and doesn't now
function drawFx() {
  const G = $("#vGhost"); if (!G) return;
  G.innerHTML = "";
  const fx = V.fx, on = !!(fx && fx.state === "done" && V.flow && fx.flow === V.flow.id);
  const P = $("#vPath"); if (P) P.classList.toggle("fxdim", on);
  if (!on) return;
  const now = new Set(fx.newLinks), drawn = new Set();
  for (const id of fx.oldLinks) {
    if (now.has(id)) continue;
    const l = linkById(id); if (!l) continue;
    const a = anchorOf(l.a), b = anchorOf(l.b);
    if (a.key === b.key) continue;
    const k = [a.key, b.key].sort().join("|"); if (drawn.has(k)) continue; drawn.add(k);
    el("line", {class: "lk ghost", x1: a.pt[0], y1: a.pt[1], x2: b.pt[0], y2: b.pt[1]}, G);
  }
  if (fx.at) { const e = $(`.nd[data-n="${CSS.escape(fx.at)}"]`); if (e) e.classList.add("rerouted"); }
}
const secs = s => s == null ? "?" : s < 1 ? `${Math.round(s * 1000)} ms` : `${s.toFixed(s < 10 ? 2 : 1)} s`;
function renderFx() {
  const C = $("#vFx"); if (!C) return;
  const fx = V.fx;
  C.hidden = !fx;
  if (!fx) { C.innerHTML = ""; return; }
  const flow = (V.lab.flows || []).find(x => x.id === fx.flow);
  const restoring = fx.op !== "apply";
  let body = "";
  if (fx.state === "error") body = `<div class="bad">Could not: ${esc(fx.error)}</div>`;
  else if (fx.state === "plain") body = `<div class="muted">Done. Pick a flow before the next fault to measure what it does to that flow.</div>`;
  else if (fx.state === "snapshot") body = `<div class="muted">Reading the routes on the flow's path first…</div>`;
  else if (fx.state === "measuring") {
    const p = fx.probe || {}, total = (p.pre || 1) + (p.post || 6), gone = Math.min(total, (Date.now() - fx.t0) / 1000);
    body = `<div class="muted">Measuring: ping 100 a second from ${esc(p.node)} to ${esc(p.dst)} for ${Math.round(total)} s${fx.args.mode === "hang" ? ". A hung node is noticed only when BGP's 9 s hold timer runs out." : "."}</div>
      <div class="fxbar"><i style="width:${Math.round(100 * gone / total)}%"></i></div>`;
  } else if (fx.state === "paths") body = `<div class="muted">Measured. Finding the flow's ${restoring ? "path now" : "new path"}…</div>`;
  else {
    const p = fx.probe;
    const outage = !p.back ? `<b class="bad">Still down</b> ${secs(p.down_s)} after the fault: no other path. It stays down until you restore.`
      : p.down_s ? `<b>Down ${secs(p.down_s)}</b>` : `<b class="ok">No outage</b>${p.lost ? ` <span class="muted">(only a probe or two lost at a time)</span>` : ""}`;
    const same = fx.oldLinks.length && fx.newLinks.length && [...fx.oldLinks].sort().join() === [...fx.newLinks].sort().join();
    const moved = !p.back ? (fx.at ? `<div>It dies at <b>${esc(fx.at)}</b>: nothing left there leads on.</div>` : "")
      : !fx.oldLinks.length ? `<div class="muted">The flow wasn't seen before the ${restoring ? "restore" : "fault"}, so there is no old path to compare with.</div>`
      : same ? `<div>${restoring ? `The flow hasn't moved back yet${fx.lookedAt ? ` (looked at ${fx.lookedAt.toLocaleTimeString()})` : ""}: a router uses a link again only once its routing adjacency or BGP session over it is up again, which takes longer than losing it. Look again in a few seconds.`
          : "The flow kept its path: it didn't use what broke."}</div>`
      : fx.at ? `<div>${restoring ? "Moved back" : "Rerouted"} at <b>${esc(fx.at)}</b>: next hop ${esc(fx.wasNext || "?")} → <b>${esc(fx.nowNext || "none")}</b>.</div>` : "";
    const diff = fx.diff == null ? "" : !fx.diff.length ? `<div class="muted">No route changed on ${esc(fx.at)} (<code>${esc(ROUTES)}</code> reads the same as before).</div>`
      : `<div class="hh">Routes that changed on ${esc(fx.at)} <span class="muted">(${esc(ROUTES)})</span></div>
        <div class="rdiff">${fx.diff.slice(0, fx.allRoutes ? 99 : 3).map(d => `<div class="rd"><div class="rk">${esc(d.prefix)}${covers(d.prefix, flow && flow.to.ip) ? ` <span class="tag">← ${esc(flow.to.ip)}</span>` : ""}${d.vrf !== "default" ? ` <span class="muted">vrf ${esc(d.vrf)}</span>` : ""}</div>
          ${d.before ? d.before.map(x => `<div class="was">− ${esc(x)}</div>`).join("") : `<div class="muted">(new)</div>`}
          ${d.after ? d.after.map(x => `<div class="now">+ ${esc(x)}</div>`).join("") : `<div class="was">(gone)</div>`}</div>`).join("")}
          ${fx.diff.length > 3 ? `<button class="linkish" id="vFxAll">${fx.allRoutes ? "fewer" : `all ${fx.diff.length} routes`}</button>` : ""}</div>`;
    const hopI = V.flow && fx.at ? V.flow.hops.findIndex(h => h.at === fx.at) : -1;
    const still = fx.op === "apply" && V.faults.find(x => x.id === faultId(fx.args));
    const c = p.crafted;   // a crafted flow: its own numbered packets, counted exactly (ADR-0015)
    const gapMs = secs(1 / (c && c.pps || 1));
    const own = !c ? "" : !c.lost ? `<div class="fxnum"><b class="ok">None of its ${c.sent} numbered packets lost</b> <span class="muted">(its own, by sequence number; at ${c.pps} pkt/s an outage shorter than ${gapMs} can fall between two of them)</span></div>`
      : `<div class="fxnum">${!c.back ? `<b class="bad">Still down</b>` : `<b>Down about ${secs(c.down_s)}</b>`}
        · <b>${c.lost}</b> of its ${c.sent} numbered packets lost <span class="muted">(its own, by sequence number: ${c.runs.map(([a, b]) => a === b ? `#${a}` : `#${a}–${b}`).slice(0, 4).join(", ")}; ${c.pps} pkt/s, so timed to ${gapMs})</span></div>`;
    body = `${own}<div class="${c ? "muted" : "fxnum"}">${c ? "Probe: " : ""}${outage} · ${p.lost} of ${p.sent} probes lost</div>
      ${fx.missed && !c ? `<div class="warnbox">The probe's pings hashed onto another ECMP path than this flow, one that didn't break, so they don't show the flow's outage. The flow's own packets did use what broke${fx.args.mode === "hang" ? ", and waited for BGP's hold timer (up to 9 s) before moving" : ""}.</div>` : ""}
      ${moved}
      ${fx.oldLinks.length && !same ? `<div class="legendfx"><i class="g"></i><span>${restoring ? "path during the fault" : "old path"}</span>${fx.newLinks.length ? `<i class="n"></i><span>${restoring ? "path now" : "new path"} (${fx.newBy === "app" ? "its own packets" : "the probe's pings"})</span>` : ""}</div>` : ""}
      ${diff}
      <div class="row">${p.back && fx.flow === (V.flow && V.flow.id) ? `<button id="vFxAgain" title="Capture the flow's path now and compare again">Look again</button>` : ""}${hopI >= 0 ? `<button id="vFxHop">Show hop ${hopI + 1}: ${esc(fx.at)}</button>` : ""}
      ${still ? `<button id="vFxRestore" class="primary">Restore ${fx.args.kind === "link" ? "the cable" : esc(fx.args.target)}</button>` : ""}</div>`;
  }
  C.classList.toggle("min", !!fx.min);
  C.innerHTML = `<div class="fxhead"><b>${esc(fx.title)}</b>${flow ? ` <span class="muted">· ${esc(flow.title)}</span>` : ""}
    <button class="x" id="vFxMin" aria-label="${fx.min ? "Show the result" : "Make it small, to see the map"}" data-tip>${fx.min ? "▴" : "▾"}</button><button class="x" id="vFxClose" aria-label="Close (a fault stays until Restore)" data-tip>×</button></div>${body}`;
  $("#vFxMin").onclick = () => { fx.min = !fx.min; renderFx(); };
  $("#vFxClose").onclick = () => { V.fx = null; renderFx(); drawMap(); };
  const h = $("#vFxHop"); if (h) h.onclick = () => { stop(); goHop(hopI0(fx)); };
  const ag = $("#vFxAgain"); if (ag) ag.onclick = () => lookAgain(fx);
  const ar = $("#vFxAll"); if (ar) ar.onclick = () => { fx.allRoutes = !fx.allRoutes; renderFx(); };
  const rb = $("#vFxRestore"); if (rb) rb.onclick = () => runFault("restore", {id: faultId(fx.args)});
  clearTimeout(V.fxTick);
  if (fx.state === "measuring") V.fxTick = setTimeout(() => { if (V.fx === fx && fx.state === "measuring") renderFx(); }, 250);
}
const hopI0 = fx => V.flow.hops.findIndex(h => h.at === fx.at);

// =====================================================================================
// Boot
// =====================================================================================
async function boot() {
  if (!LAB_ID) { $("#vTitle").textContent = "No lab: open the viewer from a lab's page."; return; }
  let d;
  try { d = await api("/labs/" + encodeURIComponent(LAB_ID)); }
  catch (e) { $("#vTitle").textContent = "Lab not found: " + LAB_ID; return; }
  V.lab = d;
  document.title = `${d.title} · viewer · PYITE`;
  $("#vTitle").textContent = d.title;
  $("#vLabPage").href = "/#" + d.id;
  V.nodes = Object.fromEntries(d.nodes.map(n => [n.id, n]));
  V.links = d.links;
  V.groups = (d.groups || []).map(g => ({...g, members: g.members || []}));
  V.gById = Object.fromEntries(V.groups.map(g => [g.id, g]));
  genLayout(V.nodes);   // an imported topology without map positions
  EXT.boot.forEach(fn => { try { fn(); } catch (e) { console.warn("viewer boot hook", e); } });
  $("#vOpenAll").hidden = $("#vCloseAll").hidden = !V.groups.length;   // a flat map: no boxes
  try { V.open = JSON.parse(store.get("pyite-viewer-open:" + LAB_ID, "{}")) || {}; } catch { V.open = {}; }
  $$("#vTabs button").forEach(b => b.onclick = () => setTab(b.dataset.tab, true));
  $("#vReady").onclick = () => setTab(V.tab === "startup" && V.ready ? "flows" : "startup", true);
  $("#vDisplay").onclick = e => { const r = e.target.getBoundingClientRect(); NF_PREFS.menu(r.right - 240, r.bottom + 6); };
  $("#vFit").onclick = fit;
  $("#vOpenAll").onclick = () => { V.groups.forEach(g => V.open[g.id] = true); saveOpen(); drawMap(); };
  $("#vCloseAll").onclick = () => { V.open = {}; saveOpen(); drawMap(); };
  $("#vLive").onclick = () => { V.liveOn = !V.liveOn; $("#vLive").classList.toggle("on", V.liveOn); drawLive(); renderHop(); };
  $("#vPlay").onclick = live;
  $("#vBack").onclick = () => { stop(); goHop(V.hop - 1); };
  $("#vFwd").onclick = () => { stop(); goHop(V.hop + 1); };
  $("#vRestart").onclick = () => { stop(); goHop(0); };
  addEventListener("keydown", e => {
    if (e.target.closest("input, select, textarea") || !V.flow) return;
    if (e.key === " ") { e.preventDefault(); V.playing ? stop() : play(); }
    else if (e.key === "l" || e.key === "L") live();
    else if (e.key === "ArrowRight") { stop(); goHop(V.hop + 1); }
    else if (e.key === "ArrowLeft") { stop(); goHop(V.hop - 1); }
    else if (e.key === "Home") { stop(); goHop(0); }
  });
  addEventListener("resize", () => fit());
  addEventListener("hashchange", () => location.reload());
  NF_PREFS.onChange(() => drawMap());
  wirePanZoom();
  drawMap(); fit(false); renderSide(); renderHop();
  pollStartup(); resTick(); loadFaults(true);
  addEventListener("keydown", e => { if (e.key === "Escape") closeMenu(); });
  // pulled cables and lost nodes stay until Restore: say so before the learner walks away
  addEventListener("beforeunload", e => { if (V.faults.length) { e.preventDefault(); e.returnValue = ""; } });
}
// Active lab time (Gitea #299), as on the lab page (app.js): the viewer is where a big lab is worked, so
// while this window has focus and was used in the last 5 minutes, its time counts for the lab.
(function activeTime() {
  const A = {input: Date.now(), tick: Date.now(), ms: 0};
  ["pointerdown", "pointermove", "keydown", "wheel", "touchstart"].forEach(ev => addEventListener(ev, () => { A.input = Date.now(); }, {passive: true, capture: true}));
  const beat = (keepalive = false) => {
    const pid = store.get("pyite-profile", null), secs = Math.round(A.ms / 1000);
    if (!pid || !secs || !LAB_ID) return;
    A.ms = 0;
    fetch(`/api/profiles/${encodeURIComponent(pid)}/labs/${encodeURIComponent(LAB_ID)}`, {method: "POST", headers: {"Content-Type": "application/json"}, keepalive,
      body: JSON.stringify({action: "beat", secs, tz: -new Date().getTimezoneOffset()})}).catch(() => {});
  };
  setInterval(() => {
    const now = Date.now(), dt = Math.min(now - A.tick, 10000); A.tick = now;
    if (document.hasFocus() && now - A.input < 5 * 60e3) A.ms += dt;
  }, 5000);
  setInterval(beat, 30000);
  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "hidden") beat(true); });
  addEventListener("pagehide", () => beat(true));
})();
window.VIEWER = {V, RP, packetsOf, matchReal, selectFlow, goHop, boxStates, routeBlocks, routeDiff, orderedPath, divergence, runFault};
boot();
