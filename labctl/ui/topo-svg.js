// topo-svg.js: the topology drawn as SVG, into any container: the workspace's map and the lab builder's canvas
// (it replaced cytoscape in cleanup step 6, Dec 2026). app.js keeps the lab's state (link states, switches,
// peers, flows) and tells the renderer what to show; the renderer only draws, places labels and reports clicks.
// It draws nodes by kind with their captions on the side their links don't use, links with port names, link
// state, load, VLANs and STP dots, the highlighted path, flow lanes, peering chips, sessions between routers
// that aren't linked, moving frames with their labels and tags, a step card's port chips and drop marks. Every
// label that can move goes through the one placement pass (place.js). Pan with the mouse, zoom with the wheel,
// drag a node to move it. Everything a test needs is on the elements: data-node, data-link, data-chip,
// data-packet, data-drop; window.pyite.topo (app.js) answers the rest.
//
// The interface (PyiteTopo.svg.create), as app.js uses it:
//   create(container, {nodes, links, scale, css})  nodes/links as in GET /labs/<id>; scale() the UI size
//   kind                       "svg"
//   ready()                    a Promise, resolved once the topology is drawn
//   container(), resize(), restyle(), destroy()
//   fit({ids, padding, animate, withMarks})  fit the view to these nodes and their neighbors (all of the lab's
//                              nodes by default; withMarks: a step card's chips and drop marks too)
//   focus(ids)                 mark these nodes as Play's focus
//   view(), click(id)          the zoom and pan {k, x, y}; what a click on a node or link does (tests)
//   pos(id)                    a node's position in the map's own coordinates
//   clientPos(id)              a node's centre, or a link's midpoint, in the page's coordinates
//   nodes(), links(), label(id)  what is drawn: the lab's node and link ids, a node's caption
//   link(id).style({state, load, vlan, stp, blocked, pulse, sim})  merged into what the link shows; null clears
//   link(id).get()             what was set
//   node(id).style({root, flooding}), node(id).get()
//   path({nodes, links: [{id, hop, untaken}]}) / path(null)   the highlighted path (untaken: grey dashed, past a drop)
//   ifnames(on)                port names at the links' ends
//   portInfo({"node|if": [lines]})  more lines under a port's name (its addresses, its OSPF area): Layers ▸ Labels
//   chips(list) / chips(nodeId, list)  peering chips: [{node, link, end: "a"|"b", text, level, tip, flash}] (level up,
//                              steady, progress, down; bad: red, an ACL probe's drop)
//   sessions(list) / session(a, b, proto, st)  lines between routers that aren't linked: st {aText, bText, level, n}
//   lanes(list) / lanes(linkId, flows)  flow lanes: [{id, link, src, dst, color, off, w, dim}]
//   packet(path, {label, color, duration, tag, id, drop, own, later})  a frame along a path of node ids; returns
//                              its id. drop: it stops short and leaves a drop mark; own: it lights only its own links
//   packets.clear(), packets.has(id), packets.list(), unlight()
//   simChips(list, {flashMs})  a step card's port chips: [{end, node, link, other, text, tone, flash}]
//   drops.clear(), drops.list()  a step card's drop marks
//   place()                    the label placement pass (after anything moved or changed size)
//   boxes()                    the drawn things' boxes, relative to the container (for floating boxes)
//   tip(el, target, pointer, floats)  put a hover note beside target ({kind, id}), clear of the rest
//   on(event, fn)              nodeClick(id), linkClick(id), nodeMenu(id, x, y, doc), linkMenu(id, x, y, doc),
//                              hover(target, pointer) / hoverOut(), viewport()
//
// For an editor (the lab builder, builder.js) it also has, beyond that interface: create(..., {fit: false})
// (no fit on the first draw; portOffset: port names this far from the node, 36; select: false, a click doesn't
// select by itself, the page does with select()), data({nodes, links}) (draw another topology, keeping the view), select(id) /
// selected(), worldPos(clientX, clientY), arrange() (lay the nodes out again), fit({max}), a node's style
// {outline: {color, width, dash}} and a link's {color}, and the events dragEnd(id, pos), canvasClick(pos) and
// canvasDblClick(pos) (pos in the map's own coordinates).
//
// The viewer (viewer.js) draws its own big-lab map (boxes that open and close, bundled links) with the
// helpers here: el(), bounds(), viewTransform() and fitView().
"use strict";

(() => {
  const NS = "http://www.w3.org/2000/svg";
  const LEVELS = ["down", "progress", "steady", "up"];
  // an SVG element with these attributes, appended to parent
  const el = (tag, attrs = {}, parent) => {
    const e = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(attrs)) if (v !== undefined && v !== null) e.setAttribute(k, v);
    if (parent) parent.appendChild(e);
    return e;
  };
  // the box around [x, y, w = 0, h = 0] items: [x, y, w, h]
  function bounds(items) {
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const [x, y, w = 0, h = 0] of items) { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x + w); y1 = Math.max(y1, y + h); }
    return [x0, y0, x1 - x0, y1 - y0];
  }
  const viewTransform = v => `translate(${v.x}px, ${v.y}px) scale(${v.k})`;
  // the view {k, x, y} that shows box b ([x, y, w, h]) in a W x H area with this padding, the zoom capped at max
  function fitView(b, W, H, {pad = 30, max = 1.6, min = 0, extraH = 0, dy = 0} = {}) {
    const k = Math.max(min, Math.min((W - 2 * pad) / (b[2] || 1), (H - 2 * pad - extraH) / (b[3] || 1), max));
    return {k, x: (W - b[2] * k) / 2 - b[0] * k, y: (H - b[3] * k) / 2 - b[1] * k + dy};
  }
  const ease = t => (1 - Math.cos(Math.PI * t)) / 2;   // ease-in-out-sine
  // the labels' typeface: the one the map has always drawn them in, narrower than the page's own
  const FONT = "Helvetica Neue, Helvetica, sans-serif";
  const LABEL_MARGIN = {x: 2, y: 2};   // around a label's text, in the map's own units (textBlock)

  // A layout for labs whose nodes have no positions (cytoscape used its "cose" layout): a few hundred rounds of
  // springs on the links and repulsion between every pair, from a circle, so the same lab always lays out the same.
  function springLayout(nodes, links) {
    const n = nodes.length, P = {}, R = 60 + n * 18;
    nodes.forEach((v, i) => { P[v.id] = {x: R * Math.cos(2 * Math.PI * i / n), y: R * Math.sin(2 * Math.PI * i / n)}; });
    for (let it = 0; it < 300; it++) {
      const F = {}; nodes.forEach(v => { F[v.id] = {x: 0, y: 0}; });
      for (let i = 0; i < n; i++) for (let j = i + 1; j < n; j++) {
        const a = P[nodes[i].id], b = P[nodes[j].id], dx = a.x - b.x, dy = a.y - b.y, d2 = Math.max(100, dx * dx + dy * dy), f = 9000 / d2, d = Math.sqrt(d2);
        F[nodes[i].id].x += f * dx / d; F[nodes[i].id].y += f * dy / d; F[nodes[j].id].x -= f * dx / d; F[nodes[j].id].y -= f * dy / d;
      }
      for (const l of links) {
        const a = P[l.a], b = P[l.b]; if (!a || !b || a === b) continue;
        const dx = b.x - a.x, dy = b.y - a.y, d = Math.hypot(dx, dy) || 1, f = (d - 150) * 0.05;
        F[l.a].x += f * dx / d; F[l.a].y += f * dy / d; F[l.b].x -= f * dx / d; F[l.b].y -= f * dy / d;
      }
      const cool = 1 - it / 300;
      nodes.forEach(v => { const f = F[v.id], m = Math.hypot(f.x, f.y) || 1, s = Math.min(m, 30 * cool); P[v.id].x += f.x / m * s; P[v.id].y += f.y / m * s; });
    }
    return P;
  }

  function create(container, {nodes, links, scale: S, css, fit: fitFirst = true, portOffset = 36, select: clickSelects = true}) {
    const labelRest = PyiteTopo.layers.labelRest;
    const ev = {}, emit = (name, ...a) => (ev[name] || []).forEach(fn => fn(...a));
    const linkSt = {}, nodeSt = {};
    let byNode = Object.fromEntries(nodes.map(n => [n.id, n]));
    const P = {};   // node id -> {x, y}
    const auto = nodes.some(n => !n.pos) ? springLayout(nodes, links) : null;
    nodes.forEach(n => { P[n.id] = n.pos ? {x: n.pos[0], y: n.pos[1]} : auto[n.id]; });
    const M = {   // what is shown, besides the links' and nodes' own state
      path: {nodes: new Set(), links: new Set(), untaken: new Set()}, hop: {}, sel: null, ifnames: true, portInfo: {}, focus: new Set(),
      chips: new Map(), sessions: new Map(), lanes: [], simChips: [], drops: [],
      chipAt: {}, portAt: {}, sessAt: {},   // where the placement pass put each chip, port name and session label
    };
    let view = {k: 1, x: 0, y: 0}, dead = false, dashOffset = 0, queued = false, readyFn = null;
    const readyP = new Promise(r => { readyFn = r; });

    const svg = el("svg", {class: "topo-svg", xmlns: NS, "data-renderer": "svg"});
    Object.assign(svg.style, {position: "absolute", inset: "0", width: "100%", height: "100%", display: "block", userSelect: "none", overflow: "hidden"});
    const world = el("g", {class: "ts-world"}, svg);
    world.style.transformOrigin = "0 0";
    const layer = name => el("g", {class: "ts-" + name}, world);
    const gLanes = layer("lanes"), gLinks = layer("links"), gSess = layer("sessions"), gLinkLbl = layer("linklabels"),
      gNodes = layer("nodes"), gPkts = layer("packets"), gChips = layer("chips"), gSim = layer("simchips"), gTags = layer("tags"), gDrops = layer("drops");
    container.appendChild(svg);

    // ------------------------------------------------------------ geometry
    const shapeOf = n => n.role === "tester" ? "diamond" : n.kind === "host" ? "ellipse" : "rect";
    const sizeOf = n => { const s = S(); return n.role === "tester" ? [26 * s, 26 * s] : n.kind === "host" ? [20 * s, 20 * s] : [34 * s, 22 * s]; };
    // where a line from the node's centre towards (tx, ty) leaves its shape
    function border(id, tx, ty) {
      const n = byNode[id], p = P[id], [w, h] = sizeOf(n), dx = tx - p.x, dy = ty - p.y, d = Math.hypot(dx, dy) || 1;
      const ux = dx / d, uy = dy / d, sh = shapeOf(n);
      let t;
      if (sh === "ellipse") t = 1 / Math.sqrt((ux * ux) / (w * w / 4) + (uy * uy) / (h * h / 4));
      else if (sh === "diamond") t = 1 / (Math.abs(ux) / (w / 2) + Math.abs(uy) / (h / 2));
      else t = Math.min(Math.abs(ux) > 1e-9 ? (w / 2) / Math.abs(ux) : Infinity, Math.abs(uy) > 1e-9 ? (h / 2) / Math.abs(uy) : Infinity);
      return {x: p.x + ux * t, y: p.y + uy * t};
    }
    // cytoscape's arrow size for an edge this wide (its getArrowWidth)
    const arrowW = (w, sc = 1) => Math.max(Math.pow(w * 13.37, 0.9), 29) * sc;
    // a quadratic curve from a to b bowed `off` to the side (cytoscape's unbundled-bezier with one control point)
    function bow(a, b, off) {
      const pa = P[a], pb = P[b], dx = pb.x - pa.x, dy = pb.y - pa.y, d = Math.hypot(dx, dy) || 1;
      const c = {x: (pa.x + pb.x) / 2 + (-dy / d) * off * 2, y: (pa.y + pb.y) / 2 + (dx / d) * off * 2};   // the curve's middle is `off` away
      const s = border(a, c.x, c.y), t = border(b, c.x, c.y);
      return {s, c, t, at: u => ({x: (1 - u) * (1 - u) * s.x + 2 * u * (1 - u) * c.x + u * u * t.x, y: (1 - u) * (1 - u) * s.y + 2 * u * (1 - u) * c.y + u * u * t.y}),
        len: Math.hypot(c.x - s.x, c.y - s.y) + Math.hypot(t.x - c.x, t.y - c.y)};
    }
    // the point `dist` along a curve from its start (u from 0) or its end
    function along(curve, dist, fromEnd) {
      const N = 40; let acc = 0, prev = curve.at(fromEnd ? 1 : 0);
      for (let i = 1; i <= N; i++) { const u = fromEnd ? 1 - i / N : i / N, q = curve.at(u); acc += Math.hypot(q.x - prev.x, q.y - prev.y); if (acc >= dist) return q; prev = q; }
      return prev;
    }
    const triangle = (tip, ux, uy, len, half) => `${tip.x},${tip.y} ${tip.x - ux * len - uy * half},${tip.y - uy * len + ux * half} ${tip.x - ux * len + uy * half},${tip.y - uy * len - ux * half}`;

    // A text block: lines centred on (x, y) by anchor ("middle", "start", "end") and valign ("top": the block starts at
    // y, "bottom": ends at y, "middle"), with a background box. Returns {g, box} (box in the map's coordinates).
    function textBlock(parent, x, y, lines, {size, weight = 600, color, anchor = "middle", valign = "top", bg = null, bgOpacity = 1, pad = 1,
      lh = 1.15, border: bd = null, rx = 0, attrs = {}} = {}) {
      const g = el("g", attrs, parent);
      const rect = bg ? el("rect", {fill: bg, "fill-opacity": bgOpacity, rx, ...(bd ? {stroke: bd.color, "stroke-width": bd.width, "stroke-opacity": bd.opacity} : {})}, g) : null;
      const step = size * lh, H = lines.length * step, top = valign === "top" ? y : valign === "bottom" ? y - H : y - H / 2;
      const t = el("text", {"font-size": size, "font-weight": weight, fill: color, "text-anchor": anchor, "font-family": FONT}, g);
      lines.forEach((s, i) => { const sp = el("tspan", {x, y: top + step * (i + 0.5), "dominant-baseline": "central"}, t); sp.textContent = s; });
      let box = {x1: x, y1: top, x2: x, y2: top + H};
      try { const b = t.getBBox(); if (b.width || b.height) box = {x1: b.x, y1: Math.min(b.y, top), x2: b.x + b.width, y2: Math.max(b.y + b.height, top + H)}; } catch { /* not drawn yet */ }
      if (rect) { rect.setAttribute("x", box.x1 - pad); rect.setAttribute("y", box.y1 - pad); rect.setAttribute("width", box.x2 - box.x1 + 2 * pad); rect.setAttribute("height", box.y2 - box.y1 + 2 * pad); }
      // the room it takes when labels are placed and the view is fitted: a little wider than what is drawn, as the
      // map's labels have always kept that margin (LABEL_MARGIN); a chip then keeps the side of its link it had
      const p = rect ? pad : 0;
      return {g, box: {x1: box.x1 - p - LABEL_MARGIN.x, y1: box.y1 - p - LABEL_MARGIN.y, x2: box.x2 + p + LABEL_MARGIN.x, y2: box.y2 + p + LABEL_MARGIN.y}, text: t};
    }
    const midOf = b => ({x: (b.x1 + b.x2) / 2, y: (b.y1 + b.y2) / 2});

    // ------------------------------------------------------------ node captions: the side their links don't use
    const LABEL_SIDES = [["bottom", Math.PI / 2], ["right", 0], ["left", Math.PI], ["top", -Math.PI / 2]];
    function labelSide(id) {
      const p = P[id];
      const angles = links.filter(l => (l.a === id || l.b === id) && P[l.a] && P[l.b]).map(l => { const o = P[l.a === id ? l.b : l.a]; return Math.atan2(o.y - p.y, o.x - p.x); });
      const gap = a => angles.length ? Math.min(...angles.map(b => { const d = Math.abs(a - b) % (2 * Math.PI); return Math.min(d, 2 * Math.PI - d); })) : Math.PI;
      let best = LABEL_SIDES[0], bestGap = gap(best[1]) + 0.35;   // a head start for below
      for (const side of LABEL_SIDES.slice(1)) { const g = gap(side[1]); if (g > bestGap) { best = side; bestGap = g; } }
      return best[0];
    }
    const caption = id => {
      const n = byNode[id], st = nodeSt[id] || {};
      const base = labelRest(n.id, n.label) ? `${n.id}\n${labelRest(n.id, n.label)}` : n.id;
      return (st.root ? `👑 ${base}` : base) + (st.flooding ? "\n⇶ flooding" : "");
    };

    // ------------------------------------------------------------ how a link looks: cytoscape's selectors, in their order
    function linkLook(l) {
      const s = S(), st = linkSt[l.id] || {};
      const o = {color: css("--edge"), width: 2.5 * s, dash: null, opacity: 1, stripes: null, label: null, labelDy: 0, labelColor: css("--ink"), labelSize: 10 * s, labelWeight: 600,
        arrowA: null, arrowB: null};
      if (st.state === "up") o.color = css("--ok");
      if (st.stp && st.stp.a) o.arrowA = {shape: "circle", color: st.stp.a.color, scale: 1.1};
      if (st.stp && st.stp.b) o.arrowB = {shape: "circle", color: st.stp.b.color, scale: 1.1};
      if (st.blocked) { o.dash = "dotted"; o.color = css("--warn"); }
      if (st.pulse) { o.width = 7 * s; o.color = css("--accent"); }
      if (st.vlan && st.vlan.kind === "access") { o.color = st.vlan.color; o.width = 4 * s; }
      else if (st.vlan) { o.stripes = st.vlan.colors; o.width = 6 * s; o.label = st.vlan.label; o.labelDy = -10 * s; }
      if (st.state === "down") { o.color = css("--bad"); o.dash = "dashed"; }
      if (st.load) {
        o.color = css("--flow"); o.dash = [8, 6]; o.label = st.load.rate; o.width = st.load.w;
        if (st.load.fwd) o.arrowB = {shape: "triangle", color: css("--flow"), scale: 1};
        if (st.load.rev) o.arrowA = {shape: "triangle", color: css("--flow"), scale: 1};
      }
      if (st.hist) { o.color = st.hist; o.width = 5 * s; o.dash = null; o.stripes = null; }   // the History strip's moment
      if (st.histDim) o.opacity = 0.3;                                                          // ... and the links it didn't use
      if (M.path.links.has(l.id)) {
        o.color = css("--accent"); o.width = 5 * s;
        if (M.hop[l.id]) { o.label = M.hop[l.id]; o.labelSize = 10.5 * s; o.labelColor = css("--accent"); o.labelDy = -10 * s; }
      } else if (M.path.untaken.has(l.id)) {   // past where the packet was dropped: the path it would have taken
        o.color = css("--muted"); o.width = 3 * s; o.dash = [6, 5];
        if (M.hop[l.id]) { o.label = M.hop[l.id]; o.labelSize = 10 * s; o.labelColor = css("--muted"); o.labelDy = -10 * s; }
      }
      if (M.sel === "l:" + l.id) { o.width = 5 * s; o.color = css("--accent"); }
      if (st.color) o.color = st.color;   // a page's own mark (the builder's highlight)
      if (st.sim === "down") { o.color = css("--bad"); o.dash = [6, 5]; }
      if (st.sim === "none") o.opacity = 0.08;
      if (st.sim === "block") { o.color = css("--warn"); o.dash = "dotted"; o.width = 3 * s; }
      if (o.stripes && st.state !== "down") o.color = null;
      return o;
    }
    const dashArray = (d, w) => !d ? null : d === "dotted" ? `${w} ${w * 1.5}` : d === "dashed" ? `${w * 2.4} ${w * 1.2}` : d.join(" ");
    function drawArrow(g, end, from, a) {
      const w = a.w, aw = arrowW(w, a.scale);
      const dx = end.x - from.x, dy = end.y - from.y, d = Math.hypot(dx, dy) || 1, ux = dx / d, uy = dy / d;
      if (a.shape === "circle") { const r = 0.15 * aw; el("circle", {cx: end.x - ux * r, cy: end.y - uy * r, r, fill: a.color}, g); return 2 * r; }
      el("polygon", {points: triangle(end, ux, uy, 0.3 * aw, 0.15 * aw), fill: a.color}, g);
      return 0.3 * aw;
    }

    // ------------------------------------------------------------ drawing
    const PORT_OFF = () => portOffset * S();
    function draw() {
      if (dead) return;
      const s = S(), fixed = [], items = [], drops = [];
      [gLanes, gLinks, gSess, gLinkLbl, gNodes, gChips, gSim, gDrops].forEach(g => g.replaceChildren());
      const portGroups = [], linkLabels = [];   // placed after the port names
      // links
      for (const l of links) {
        if (!P[l.a] || !P[l.b]) continue;
        const o = linkLook(l), g = el("g", {class: "ts-link", "data-link": l.id, opacity: o.opacity}, gLinks);
        const A = border(l.a, P[l.b].x, P[l.b].y), B = border(l.b, P[l.a].x, P[l.a].y);
        let a = A, b = B;
        const cut = (from, to, len) => { const d = Math.hypot(to.x - from.x, to.y - from.y) || 1; return {x: from.x + (to.x - from.x) * len / d, y: from.y + (to.y - from.y) * len / d}; };
        if (o.arrowA) a = cut(A, B, drawArrow(g, A, B, {...o.arrowA, w: o.width}) * 0.9);
        if (o.arrowB) b = cut(B, A, drawArrow(g, B, A, {...o.arrowB, w: o.width}) * 0.9);
        if (o.stripes) {
          const k = o.stripes.length, n = Math.max(2, k) * 3, seg = Math.hypot(B.x - A.x, B.y - A.y) / n;
          o.stripes.forEach((c, j) => el("line", {x1: a.x, y1: a.y, x2: b.x, y2: b.y, stroke: c, "stroke-width": o.width,
            "stroke-dasharray": k > 1 ? `${seg} ${(k - 1) * seg}` : null, "stroke-dashoffset": -j * seg}, g));
          if (o.color) el("line", {x1: a.x, y1: a.y, x2: b.x, y2: b.y, stroke: o.color, "stroke-width": o.width, "stroke-dasharray": dashArray(o.dash, o.width)}, g);
        } else {
          const line = el("line", {class: (linkSt[l.id] || {}).load ? "ts-load" : null, x1: a.x, y1: a.y, x2: b.x, y2: b.y, stroke: o.color, "stroke-width": o.width,
            "stroke-dasharray": dashArray(o.dash, o.width)}, g);
          if ((linkSt[l.id] || {}).load) line.dataset.dir = (linkSt[l.id].load.dir || -1);
        }
        el("line", {class: "ts-hit", x1: A.x, y1: A.y, x2: B.x, y2: B.y, stroke: "transparent", "stroke-width": Math.max(12, o.width + 8)}, g).style.cursor = "pointer";
        // the link's own label (a trunk's VLANs, the load, a hop number): along the link, at its middle
        if (o.label) {
          const ang = Math.atan2(B.y - A.y, B.x - A.x), rot = (ang > Math.PI / 2 || ang < -Math.PI / 2) ? ang + Math.PI : ang, deg = rot * 180 / Math.PI;
          const m = {x: (A.x + B.x) / 2, y: (A.y + B.y) / 2}, nx = -Math.sin(rot), ny = Math.cos(rot);
          const c = {x: m.x + nx * o.labelDy, y: m.y + ny * o.labelDy};
          const t = textBlock(gLinkLbl, c.x, c.y, [String(o.label)], {size: o.labelSize, weight: o.labelWeight, color: o.labelColor, valign: "middle", bg: css("--graph-bg"), bgOpacity: 0.9, pad: 1,
            attrs: {"data-linklabel": l.id}});
          t.g.setAttribute("transform", `rotate(${deg} ${c.x} ${c.y})`);
          // rotated: its box in the map is the rotated rectangle's bounds. It goes through the placement pass after
          // the port names (a hop label on a short diagonal link sat under a port name): along the link from its
          // middle, on either side of it, kept clear of the link's ends
          const hw = (t.box.x2 - t.box.x1) / 2, hh = (t.box.y2 - t.box.y1) / 2, ca = Math.abs(Math.cos(rot)), sa = Math.abs(Math.sin(rot));
          const bw = 2 * (hw * ca + hh * sa), bh = 2 * (hw * sa + hh * ca), len = Math.hypot(B.x - A.x, B.y - A.y) || 1;
          const ux = Math.cos(rot), uy = Math.sin(rot), room = Math.max(0, len / 2 - hw - 14 * s), spots = [];
          for (let dd = 0; dd <= room + 1e-9; dd += 4 * s)
            for (const sg of dd ? [1, -1] : [1])
              for (const far of [1, 1.8, 2.6])   // further off the link, past the port names that sit on it
                for (const side of [1, -1])
                  spots.push({x: m.x + ux * dd * sg + nx * o.labelDy * side * far, y: m.y + uy * dd * sg + ny * o.labelDy * side * far,
                    cost: dd + (side < 0 ? 6 * s : 0) + (far - 1) * 12 * s});
          spots.sort((p, q) => p.cost - q.cost);
          linkLabels.push({w: bw, h: bh, cx: 0, cy: 0, spots, set: sp => t.g.setAttribute("transform", `translate(${sp.x - c.x} ${sp.y - c.y}) rotate(${deg} ${c.x} ${c.y})`)});
        }
        // port names: 36 px along the link from each end, slid along it by the placement pass; the lines
        // portInfo gives (addresses, OSPF area) go under the name, or stand alone when names are off
        for (const [end, name, from, to, node] of [["a", l.a_if, A, B, l.a], ["b", l.b_if, B, A, l.b]]) {
          const lines = [...(M.ifnames && name ? [name] : []), ...(M.portInfo[`${node}|${name}`] || [])];
          if (!lines.length) continue;
          const d = Math.hypot(to.x - from.x, to.y - from.y) || 1, ux = (to.x - from.x) / d, uy = (to.y - from.y) / d, d0 = PORT_OFF();
          const c0 = {x: from.x + ux * d0, y: from.y + uy * d0};
          const t = textBlock(gLinkLbl, c0.x, c0.y, lines, {size: 9 * s, weight: 400, color: css("--muted"), valign: "middle", bg: css("--graph-bg"), bgOpacity: 1, pad: 1,
            attrs: {"data-port": `${l.id}|${end}`}});
          const w = t.box.x2 - t.box.x1, h = t.box.y2 - t.box.y1, half = d / 2;
          const room = Math.max(d0, half - Math.abs(ux) * w / 2 - Math.abs(uy) * h / 2 - 2), step = 4 * s, spots = [];
          for (let dd = d0; dd <= room + 1e-9; dd += step)
            for (const dy of [0, 5, -5, 10, -10].map(v => v * s))
              spots.push({x: c0.x + ux * (dd - d0), y: c0.y + uy * (dd - d0) + dy, cost: dd - d0 + 1.5 * Math.abs(dy)});
          // a block of several lines (addresses, area) on a short link: beside the link too, so the two ends'
          // blocks can sit on opposite sides instead of on top of each other
          if (lines.length > 1) {
            const side = (Math.abs(ux) * h + Math.abs(uy) * w) / 2 + 3 * s;
            for (let dd = d0; dd <= room + 1e-9; dd += step)
              for (const sg of [1, -1])
                spots.push({x: c0.x + ux * (dd - d0) - uy * side * sg, y: c0.y + uy * (dd - d0) + ux * side * sg, cost: dd - d0 + 1.5 * side});
          }
          spots.sort((p, q) => p.cost - q.cost);
          const cc = midOf(t.box);
          portGroups.push({w, h, cx: cc.x - c0.x, cy: cc.y - c0.y, spots, soft: true, set: sp => t.g.setAttribute("transform", `translate(${sp.x - c0.x} ${sp.y - c0.y})`)});
        }
      }
      items.push(...portGroups, ...linkLabels);
      // lanes: one per flow and hop, bowed to its own side, under everything else
      for (const ln of M.lanes) {
        if (!P[ln.src] || !P[ln.dst]) continue;
        const cv = bow(ln.src, ln.dst, ln.off / 2), aw = arrowW(ln.w, 0.8), q = cv.at(0.96), dx = cv.t.x - q.x, dy = cv.t.y - q.y, d = Math.hypot(dx, dy) || 1;
        const end = {x: cv.t.x - dx / d * 0.3 * aw * 0.9, y: cv.t.y - dy / d * 0.3 * aw * 0.9};
        const g = el("g", {opacity: ln.dim ? 0.12 : 0.95, "data-lane": ln.id}, gLanes);
        el("path", {class: "ts-lane", d: `M ${cv.s.x},${cv.s.y} Q ${cv.c.x},${cv.c.y} ${end.x},${end.y}`, fill: "none", stroke: ln.color, "stroke-width": ln.w, "stroke-dasharray": "6 4"}, g);
        el("polygon", {points: triangle(cv.t, dx / d, dy / d, 0.3 * aw, 0.15 * aw), fill: ln.color}, g);
      }
      // sessions between routers that aren't linked
      for (const v of M.sessions.values()) {
        if (!P[v.a] || !P[v.b]) continue;
        const cv = bow(v.a, v.b, v.bow / 2), col = v.level === "up" ? css("--ok") : v.level === "progress" ? css("--warn") : css("--muted");
        el("path", {"data-session": `${v.proto}:${v.a}:${v.b}`, d: `M ${cv.s.x},${cv.s.y} Q ${cv.c.x},${cv.c.y} ${cv.t.x},${cv.t.y}`, fill: "none", stroke: col, "stroke-width": 2 * s, "stroke-dasharray": `${3 * 2 * s} ${4 * 2 * s}`}, gSess);
        for (const [txt, fromEnd] of [[v.aText, false], [v.bText, true]]) {
          if (!txt) continue;
          const c0 = along(cv, 30 * s, fromEnd), c1 = along(cv, cv.len / 2, fromEnd);
          const t = textBlock(gLinkLbl, c0.x, c0.y, [txt], {size: 8.5 * s, weight: 700, color: css("--ink"), valign: "middle", bg: css("--graph-bg"), bgOpacity: 0.9, pad: 1});
          const w = t.box.x2 - t.box.x1, h = t.box.y2 - t.box.y1, cc = midOf(t.box), spots = [];
          const d = Math.hypot(c1.x - c0.x, c1.y - c0.y) || 1, ux = (c1.x - c0.x) / d, uy = (c1.y - c0.y) / d;
          for (let dd = 0; dd <= Math.max(0, d - Math.abs(ux) * w / 2 - Math.abs(uy) * h / 2 - 2) + 1e-9; dd += 4 * s)
            for (const dy of [0, 5, -5, 10, -10].map(q => q * s)) spots.push({x: c0.x + ux * dd, y: c0.y + uy * dd + dy, cost: dd + 1.5 * Math.abs(dy)});
          spots.sort((p, q) => p.cost - q.cost);
          items.push({w, h, cx: cc.x - c0.x, cy: cc.y - c0.y, spots, soft: true, set: sp => t.g.setAttribute("transform", `translate(${sp.x - c0.x} ${sp.y - c0.y})`)});
        }
      }
      // nodes and their captions
      for (const n of nodes) {
        const p = P[n.id], [w, h] = sizeOf(n), st = nodeSt[n.id] || {}, sh = shapeOf(n);
        const g = el("g", {class: "ts-node", "data-node": n.id, "data-kind": n.kind}, gNodes);
        g.style.cursor = "pointer";
        const fill = n.role === "tester" ? css("--defense") : n.kind === "srl" ? css("--srl") : n.kind === "host" ? css("--host") : css("--frr");
        let stroke = null, sw = 0, dash = null;
        if (M.sel === "n:" + n.id) { stroke = css("--accent"); sw = 3; }
        if (st.root) { stroke = "#f2b705"; sw = 3; }
        if (st.flooding) { stroke = css("--warn"); sw = 4; dash = "6 3"; }
        if (M.path.nodes.has(n.id)) { stroke = css("--accent"); sw = 3; }
        if (st.outline) { stroke = st.outline.color; sw = st.outline.width || 3; dash = st.outline.dash || null; }   // a page's own mark
        if (M.focus.has(n.id)) {
          stroke = css("--accent"); sw = 4;
          el("rect", {x: p.x - w / 2 - 8, y: p.y - h / 2 - 8, width: w + 16, height: h + 16, rx: 8, fill: css("--accent"), "fill-opacity": 0.18}, g);
        }
        const body = {fill, stroke, "stroke-width": sw || null, "stroke-dasharray": dash};
        if (sh === "ellipse") el("ellipse", {cx: p.x, cy: p.y, rx: w / 2, ry: h / 2, ...body}, g);
        else if (sh === "diamond") el("polygon", {points: `${p.x},${p.y - h / 2} ${p.x + w / 2},${p.y} ${p.x},${p.y + h / 2} ${p.x - w / 2},${p.y}`, ...body}, g);
        else el("rect", {x: p.x - w / 2, y: p.y - h / 2, width: w, height: h, rx: Math.min(w, h) / 4, ...body}, g);
        fixed.push({x1: p.x - w / 2 - sw / 2, y1: p.y - h / 2 - sw / 2, x2: p.x + w / 2 + sw / 2, y2: p.y + h / 2 + sw / 2});
        const side = labelSide(n.id); g.dataset.side = side;
        const lines = caption(n.id).split("\n"), color = n.role === "tester" ? css("--defense") : css("--ink");
        const at = side === "bottom" ? [p.x, p.y + h / 2 + 4 * s, "middle", "top"] : side === "top" ? [p.x, p.y - h / 2 - 4 * s, "middle", "bottom"]
          : side === "right" ? [p.x + w / 2 + 6 * s, p.y, "start", "middle"] : [p.x - w / 2 - 6 * s, p.y, "end", "middle"];
        const t = textBlock(g, at[0], at[1], lines, {size: 10 * s, weight: 600, color, anchor: at[2], valign: at[3], bg: css("--graph-bg"), bgOpacity: 0.85, pad: 1,
          attrs: {class: "ts-caption"}});
        fixed.push(t.box);
      }
      // a step card's port chips (sim.js), then the live peering chips, on their links near their routers
      const chipBox = (parent, c, lines, fill, flash, attrs) => {
        const g = el("g", attrs, parent), pad = 3 * s, size = 8.5 * s, step = size * 1.2;
        if (flash) el("rect", {class: "ts-under", fill: css("--warn"), "fill-opacity": 0.35, rx: 4 * s}, g);
        const r = el("rect", {fill, rx: 3 * s, stroke: flash ? css("--ink") : null, "stroke-width": flash ? 3 * s : null}, g);
        const t = el("text", {"font-size": size, "font-weight": 700, fill: "#fff", "text-anchor": "middle", "font-family": FONT}, g);
        lines.forEach((ln, i) => { const sp = el("tspan", {x: 0, y: (i - (lines.length - 1) / 2) * step, "dominant-baseline": "central"}, t); sp.textContent = ln; });
        let bw = 20, bh = lines.length * step;
        try { const b = t.getBBox(); bw = b.width; bh = Math.max(bh, b.height); } catch { /* not drawn yet */ }
        const W = bw + 2 * pad + 3 * s, H = bh + 2 * pad;   // + 3 * s: as wide as the map's chips have always been
        r.setAttribute("x", -W / 2); r.setAttribute("y", -H / 2); r.setAttribute("width", W); r.setAttribute("height", H);
        if (flash) { const u = g.querySelector(".ts-under"), o = 6 * s; u.setAttribute("x", -W / 2 - o); u.setAttribute("y", -H / 2 - o); u.setAttribute("width", W + 2 * o); u.setAttribute("height", H + 2 * o); }
        g.setAttribute("transform", `translate(${c.x} ${c.y})`);
        return {g, w: W + (flash ? 3 * s : 0), h: H + (flash ? 3 * s : 0)};
      };
      const chipSpots = (me, other, w, h, {off0 = 0, normal = null, flip = true, out = null} = {}) => {
        const p = P[me], q = P[other], d = Math.hypot(q.x - p.x, q.y - p.y) || 1, t0 = Math.min(0.42, 62 * s / d);
        const nn = normal || {x: -(q.y - p.y) / d, y: (q.x - p.x) / d}, across = Math.abs(nn.x) * w + Math.abs(nn.y) * h;
        const o = out ?? (h / 2 + 3 * s), outs = Math.max(2, Math.ceil((Math.max(2 * h, across) + 8 * s) / o));
        return {spots: PLACE.along(p, q, {t0, tMax: 0.5, step: 4 * s, off0, n: normal, out: o, outs, flip}), start: {x: p.x + (q.x - p.x) * t0, y: p.y + (q.y - p.y) * t0}};
      };
      const stepEnds = new Set();
      for (const c of M.simChips) {
        const l = links.find(x => x.id === c.link); if (!l || !P[c.node]) continue;
        const other = c.other || (l.a === c.node ? l.b : l.a);
        stepEnds.add(c.link + "|" + c.node);
        const fill = {ok: css("--ok"), warn: css("--warn"), bad: css("--bad"), muted: css("--muted")}[c.tone] || css("--accent");
        const ch = chipBox(gSim, {x: 0, y: 0}, [c.text], fill, c.flash && (c.flashUntil == null || c.flashUntil > Date.now()), {"data-simchip": c.end || c.node});
        const {spots, start} = chipSpots(c.node, other, ch.w, ch.h);
        ch.g.setAttribute("transform", `translate(${start.x} ${start.y})`);
        items.push({w: ch.w, h: ch.h, spots, set: sp => ch.g.setAttribute("transform", `translate(${sp.x} ${sp.y})`)});
      }
      for (const [id, c] of M.chips) {
        if (stepEnds.has(c.link + "|" + c.node)) continue;   // a step card's chip is on this port (#119)
        const l = links.find(x => x.id === c.link); if (!l || !P[l.a] || !P[l.b]) continue;
        const A = P[l.a], B = P[l.b];
        let nx = -(B.y - A.y), ny = B.x - A.x; const nl = Math.hypot(nx, ny) || 1; nx /= nl; ny /= nl;
        if (ny > 0 || (ny === 0 && nx > 0)) { nx = -nx; ny = -ny; }
        const fill = {up: css("--ok"), steady: css("--accent"), progress: css("--warn"), bad: css("--bad")}[c.level] || css("--muted");   // bad: an ACL probe's drop
        const ch = chipBox(gChips, {x: 0, y: 0}, String(c.text).split("\n"), fill, c.flashUntil > Date.now(), {"data-chip": id});
        el("title", {}, ch.g).textContent = c.tip || "";
        const side = l.a === c.node ? 1 : -1, off0 = (ch.h / 2 + 3 * s) * side;
        const {spots, start} = chipSpots(c.node, l.a === c.node ? l.b : l.a, ch.w, ch.h, {off0, normal: {x: nx, y: ny}, out: 4 * s});
        ch.g.setAttribute("transform", `translate(${start.x} ${start.y})`);
        items.push({w: ch.w, h: ch.h, spots, set: sp => { ch.g.setAttribute("transform", `translate(${sp.x} ${sp.y})`); M.chipAt[id] = sp; }});
      }
      // drop marks: the red dot where a frame stopped, its reason above it (or below), slid back towards the sender
      for (const dr of M.drops) {
        if (!P[dr.to] || !P[dr.from]) continue;
        const p = P[dr.to], q = P[dr.from], R = 8 * s;
        const g = el("g", {"data-drop": dr.id}, gDrops);
        el("circle", {cx: 0, cy: 0, r: R, fill: css("--bad")}, g);
        const label = `✕ ${dr.why}${dr.n > 1 ? ` ×${dr.n}` : ""}`;
        const up = textBlock(g, 0, -R - 3 * s, [label], {size: 10 * s, weight: 700, color: css("--bad"), valign: "bottom", bg: css("--graph-bg"), bgOpacity: 0.9, pad: 1});
        const lb = up.box, lw = lb.x2 - lb.x1, lh = lb.y2 - lb.y1, lx = midOf(lb).x, ly = midOf(lb).y;
        const dotPart = {cx: 0, cy: 0, w: 2 * R, h: 2 * R}, spots = [];
        const add = (sp, extra) => { for (const below of [false, true]) spots.push({...sp, below, cost: sp.cost + extra + (below ? 2 : 0) + (sp.off ? 60 : 0),
          parts: [dotPart, {cx: lx, cy: below ? -ly : ly, w: lw, h: lh}]}); };
        for (const sp of PLACE.along(p, q, {t0: dr.t, tMax: Math.max(dr.t, 0.65), step: 4 * s, out: 8 * s, outs: 8})) add(sp, Math.abs(sp.off) > 24.5 * s ? 2e4 : 0);
        for (const sp of PLACE.along(p, q, {t0: dr.t, tMax: Math.min(dr.t, 0.1), step: 4 * s, out: 8 * s, outs: 3})) if (sp.t < dr.t) add(sp, 1e4);
        spots.sort((u, v) => u.cost - v.cost);
        el("title", {}, g).textContent = label;
        drops.push({w: 2 * R, h: 2 * R, spots, set: sp => {
          g.setAttribute("transform", `translate(${sp.x} ${sp.y})`);
          up.g.setAttribute("transform", sp.below ? `translate(0 ${-2 * ly})` : "");
        }});
      }
      M.taken = PLACE.settle([...items, ...drops], fixed, 1);
      M.fixed = fixed;
    }
    function schedule() {
      if (queued || dead) return;
      queued = true;
      requestAnimationFrame(() => { queued = false; draw(); });
    }

    // ------------------------------------------------------------ moving frames
    // Each frame: a dot, its label above, its tag (the packet's key fields, pdu.js) below. Its label and tag keep
    // their usual places while that covers nothing, else move around the dot, planned once per hop (PLACE.plan,
    // #308) against the labels that stay put; where nothing is clear they hide (#135, #548).
    const PK = new Map();
    let pktSeq = 0, raf = null;
    function outside() {
      const r = svg.getBoundingClientRect(), F = 1e6;
      if (!r.width) return [];
      const x1 = -view.x / view.k, y1 = -view.y / view.k, x2 = (r.width - view.x) / view.k, y2 = (r.height - view.y) / view.k;
      return [{x1: -F, y1: -F, x2: x1, y2: F}, {x1: x2, y1: -F, x2: F, y2: F}, {x1: -F, y1: -F, x2: F, y2: y1}, {x1: -F, y1: y2, x2: F, y2: F}];
    }
    function planHop(k, a, b) {
      const taken = M.taken || {hard: [], soft: []}, hard = [...taken.hard, ...taken.soft, ...outside()];
      const samples = PLACE.samplesOf(a, b, 4 * S());
      k.plans = [];
      k.parts.forEach(pt => {
        const prev = k.plans.map((pl, j) => [pl, k.parts[j]]);
        const smp = !prev.length ? samples : samples.map((sm, i) => ({...sm, also: prev.map(([pl, q]) => { const o = pl.spots[i < pl.at ? 0 : 1]; return PLACE.box(sm.x + o.dx + q.cx, sm.y + o.dy + q.cy, q.w, q.h); })}));
        k.plans.push(PLACE.plan(smp, pt.offs, pt.w, pt.h, hard, {cx: pt.cx, cy: pt.cy, pad: 1}));
      });
    }
    function frame(now) {
      raf = null;
      if (dead) return;
      for (const [id, k] of PK) {
        const h = k.hop; if (!h) continue;
        const u = Math.min(1, (now - h.t0) / h.ms), e = ease(u), pos = {x: h.a.x + (h.b.x - h.a.x) * e, y: h.a.y + (h.b.y - h.a.y) * e};
        k.pos = pos;
        k.g.setAttribute("transform", `translate(${pos.x} ${pos.y})`);
        if (k.tagG) k.tagG.setAttribute("transform", `translate(${pos.x} ${pos.y})`);
        const taken = M.taken || {soft: []}, r = 5.5 * S();
        const under = taken.soft.some(t => PLACE.hit({x1: pos.x - r, y1: pos.y - r, x2: pos.x + r, y2: pos.y + r}, t));
        k.dot.setAttribute("opacity", under ? 0.15 : 1);
        k.parts.forEach((pt, i) => {
          if (!k.plans[i]) return;
          const {o: want, clear} = PLACE.planAt(k.plans[i], u);
          if (want !== pt.to) { pt.from = pt.at; pt.to = want; pt.t0 = now; }
          const o = PLACE.glide(pt.from, pt.to, now - pt.t0);
          pt.g.setAttribute("transform", `translate(${o.dx} ${o.dy})`); pt.at = o;
          pt.g.setAttribute("opacity", clear ? 1 : 0);
        });
        if (u >= 1) { k.hop = null; k.done(); }
      }
      if (!raf && [...PK.values()].some(k => k.hop)) raf = requestAnimationFrame(frame);
    }
    function goHop(k, to, ms, done) {
      const a = {...k.pos}, b = {...to};
      k.hop = {a, b, t0: performance.now(), ms: Math.max(1, ms)}; k.done = done;
      k.g.dataset.hop = `${b.x},${b.y}`;   // where this hop goes (the moving-labels spec tells hops apart by it)
      planHop(k, a, b);
      if (!raf) raf = requestAnimationFrame(frame);
    }
    function linkBetween(a, b) { return links.find(l => [l.a, l.b].sort().join() === [a, b].sort().join()); }
    // a frame along a path of nodes; with drop, it stops just short of the last node and leaves a drop mark.
    // Its links light up while frames cross them: all go dark when the last frame has gone, or, with own, each
    // frame's own when it has gone. later(fn, ms) schedules its removal (a step card's timers).
    function packet(path, {label = "", color, duration = 700, tag = "", drop = null, onDone = null, id: given = null, own = false, later = setTimeout} = {}) {
      if (dead || path.length < 2 || path.some(n => !P[n])) return;
      const id = given || "pkt:r" + (pktSeq++), s = S(), col = color || css("--flow");
      const g = el("g", {"data-packet": id}, gPkts);
      const dot = el("circle", {cx: 0, cy: 0, r: 5.5 * s, fill: col, stroke: css("--graph-bg"), "stroke-width": 2}, g);
      const k = {id, g, dot, parts: [], pos: {...P[path[0]]}, label, tag, path, plans: []};
      const part = (parent, block, by) => {
        const w = block.box.x2 - block.box.x1, h = block.box.y2 - block.box.y1, c = midOf(block.box);
        k.parts.push({g: block.g, w, h, cx: c.x, cy: c.y, at: null, from: null, to: null, t0: 0, offs: PLACE.around({by, w, h, r: 5.5 * s + 2 * s, step: 6 * s, steps: 3})});
      };
      if (label) { const b = textBlock(g, 0, -5.5 * s - 3 * s, [label], {size: 10 * s, weight: 700, color: col, valign: "bottom", bg: css("--graph-bg"), bgOpacity: 0.9, pad: 1}); part(g, b, midOf(b.box).y); }
      if (tag) {
        k.tagG = el("g", {"data-tag": id}, gTags);
        const b = textBlock(k.tagG, 0, 5.5 * s + 6 * s, String(tag).split("\n"), {size: 9 * s, weight: 500, color: css("--ink"), valign: "top", bg: css("--bg"), bgOpacity: 0.92, pad: 2 * s,
          border: {color: css("--line"), width: 1, opacity: 0.9}, rx: 3 * s});
        part(k.tagG, b, midOf(b.box).y);
      }
      g.setAttribute("transform", `translate(${k.pos.x} ${k.pos.y})`);
      if (k.tagG) k.tagG.setAttribute("transform", `translate(${k.pos.x} ${k.pos.y})`);
      PK.set(id, k);
      const lit = [];
      for (let i = 1; i < path.length; i++) { const l = linkBetween(path[i - 1], path[i]); if (l) { M.path.links.add(l.id); lit.push(l.id); } }
      schedule();
      let hop = 1;
      const remove = () => { g.remove(); if (k.tagG) k.tagG.remove(); PK.delete(id); };
      const step = () => {
        if (dead || !PK.has(id)) return;
        if (hop >= path.length) {
          later(() => { if (dead) return; remove();
            if (own) lit.forEach(x => M.path.links.delete(x)); else if (!PK.size) M.path.links.clear();
            schedule(); if (onDone) onDone(); }, 250);
          return;
        }
        const last = hop === path.length - 1;
        let to = {...P[path[hop]]}, t = 0;
        if (last && drop) {   // stop just outside the port chip at the receiving end, so both stay readable
          const a = P[path[hop - 1]], d = Math.hypot(a.x - to.x, a.y - to.y) || 1;
          t = Math.min(0.65, Math.min(0.42, 62 * S() / d) + 34 * S() / d);
          to = {x: to.x + (a.x - to.x) * t, y: to.y + (a.y - to.y) * t};
        }
        goHop(k, to, duration, () => {
          if (last && drop) {
            remove(); lit.forEach(x => M.path.links.delete(x));
            const from = path[hop - 1], at = path[hop], same = M.drops.find(x => x.why === drop && x.from === from && x.to === at);
            if (same) same.n++; else M.drops.push({id: "simdrop" + (pktSeq++), why: drop, n: 1, from, to: at, t});
            schedule();
            if (onDone) onDone();
            return;
          }
          hop++; step();
        });
      };
      step();
      return id;
    }

    // ------------------------------------------------------------ view: fit, pan, zoom, drag a node
    const applyView = () => { world.style.transform = viewTransform(view); };
    function contentBox(ids) {
      const s = S(), items = [];
      for (const n of nodes) {
        if (ids && !ids.includes(n.id)) continue;
        const [w, h] = sizeOf(n), p = P[n.id];
        items.push([p.x - w / 2, p.y - h / 2, w, h]);
        const g = gNodes.querySelector(`[data-node="${CSS.escape(n.id)}"] .ts-caption`);
        if (g) { try { const b = g.getBBox(), M2 = LABEL_MARGIN; if (b.width) items.push([b.x - M2.x, b.y - M2.y, b.width + 2 * M2.x, b.height + 2 * M2.y]); } catch { /* not drawn */ } }
        else items.push([p.x - 30 * s, p.y, 60 * s, h / 2 + 18 * s]);
      }
      return items.length ? bounds(items) : [0, 0, 1, 1];
    }
    let anim = null;
    // withMarks: a step card's chips and drop marks count too
    function fit({ids = null, padding = 50, animate = 0, withMarks = false, max = 3} = {}) {
      const r = svg.getBoundingClientRect(); if (!r.width || !r.height || !nodes.length) return;
      let want = ids && ids.length ? ids : null;
      if (want) { const near = new Set(want); links.forEach(l => { if (want.includes(l.a)) near.add(l.b); if (want.includes(l.b)) near.add(l.a); }); want = [...near]; }
      let box = contentBox(want);
      if (withMarks && !want) {
        const extra = [...gSim.children, ...gDrops.children].map(g => { try { const b = g.getBBox(), m = g.transform.baseVal.consolidate(); const t = m ? m.matrix : {e: 0, f: 0}; return [b.x + t.e, b.y + t.f, b.width, b.height]; } catch { return null; } }).filter(Boolean);
        if (extra.length) box = bounds([box, ...extra]);
      }
      const to = fitView(box, r.width, r.height, {pad: padding, max, min: 0.3});
      if (!animate) { view = to; applyView(); emit("viewport"); return; }
      const from = {...view}, t0 = performance.now();
      cancelAnimationFrame(anim);
      const go = now => { const u = Math.min(1, (now - t0) / animate), e = ease(u);
        view = {k: from.k + (to.k - from.k) * e, x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e}; applyView();
        if (u < 1) anim = requestAnimationFrame(go); else emit("viewport"); };
      anim = requestAnimationFrame(go);
    }
    const toWorld = (cx, cy) => { const r = svg.getBoundingClientRect(); return {x: (cx - r.left - view.x) / view.k, y: (cy - r.top - view.y) / view.k}; };
    const toClient = p => { const r = svg.getBoundingClientRect(); return {x: r.left + view.x + p.x * view.k, y: r.top + view.y + p.y * view.k}; };
    const hitOf = t => {
      const n = t.closest && t.closest("[data-node]"); if (n && n.closest(".ts-nodes")) return {kind: "node", id: n.dataset.node};
      const l = t.closest && t.closest("[data-link]"); if (l) return {kind: "link", id: l.dataset.link};
      const d = t.closest && t.closest("[data-drop]"); if (d) { const dr = M.drops.find(x => x.id === d.dataset.drop); return {kind: "drop", id: d.dataset.drop, label: dr ? `✕ ${dr.why}` : ""}; }
      return null;
    };
    svg.addEventListener("wheel", e => {
      e.preventDefault();
      const r = svg.getBoundingClientRect(), mx = e.clientX - r.left, my = e.clientY - r.top;
      const k2 = Math.max(0.3, Math.min(3, view.k * Math.pow(10, -e.deltaY / 250 * 0.3 * (e.deltaMode === 1 ? 33 : 1))));
      view = {k: k2, x: mx - (mx - view.x) * k2 / view.k, y: my - (my - view.y) * k2 / view.k};
      applyView(); emit("hoverOut"); emit("viewport");
    }, {passive: false});
    let drag = null, hovering = null;
    svg.addEventListener("mousedown", e => {
      if (e.button !== 0) return;
      emit("hoverOut");
      const h = hitOf(e.target);
      drag = {x: e.clientX, y: e.clientY, view: {...view}, hit: h, moved: false, node: h && h.kind === "node" ? h.id : null, p0: h && h.kind === "node" ? {...P[h.id]} : null};
    });
    const W = () => container.ownerDocument.defaultView || window;
    const onMove = e => {
      if (drag) {
        const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
        if (!drag.moved && Math.abs(dx) + Math.abs(dy) > 3) drag.moved = true;
        if (!drag.moved) return;
        if (drag.node) { P[drag.node] = {x: drag.p0.x + dx / view.k, y: drag.p0.y + dy / view.k}; schedule(); }
        else { view = {...view, x: drag.view.x + dx, y: drag.view.y + dy}; applyView(); emit("viewport"); }
        return;
      }
      if (e.target.closest && !svg.contains(e.target)) return;
      const h = hitOf(e.target), key = h ? h.kind + ":" + h.id : null;
      if (key !== hovering) {
        hovering = key;
        if (h) { const r = svg.getBoundingClientRect(); emit("hover", h, {x: e.clientX - r.left, y: e.clientY - r.top}); } else emit("hoverOut");
      }
    };
    const onUp = e => {
      if (!drag) return;
      const d = drag; drag = null;
      if (d.moved) { if (d.node && P[d.node]) emit("dragEnd", d.node, {...P[d.node]}); return; }
      if (d.hit && d.hit.kind === "node") { if (clickSelects) { M.sel = "n:" + d.hit.id; schedule(); } emit("nodeClick", d.hit.id); }
      else if (d.hit && d.hit.kind === "link") { if (clickSelects) { M.sel = "l:" + d.hit.id; schedule(); } emit("linkClick", d.hit.id); }
      else if (!d.hit) { if (M.sel && clickSelects) { M.sel = null; schedule(); } emit("canvasClick", toWorld(e.clientX, e.clientY)); }
    };
    let win = null;
    const bindWin = () => { const w = W(); if (w === win) return; if (win) { win.removeEventListener("mousemove", onMove); win.removeEventListener("mouseup", onUp); } win = w; win.addEventListener("mousemove", onMove); win.addEventListener("mouseup", onUp); };
    bindWin();
    svg.addEventListener("dblclick", e => { if (!hitOf(e.target)) emit("canvasDblClick", toWorld(e.clientX, e.clientY)); });
    svg.addEventListener("mouseleave", () => { if (!drag && hovering) { hovering = null; emit("hoverOut"); } });
    svg.addEventListener("contextmenu", e => {
      const h = hitOf(e.target); e.preventDefault();
      if (!h || h.kind === "drop") return;
      emit(h.kind === "node" ? "nodeMenu" : "linkMenu", h.id, e.clientX, e.clientY, container.ownerDocument);
    });
    const dash = setInterval(() => {
      dashOffset = (dashOffset + 1.5) % 1000;
      gLinks.querySelectorAll("line.ts-load").forEach(l => l.setAttribute("stroke-dashoffset", dashOffset * (+l.dataset.dir || -1)));
      gLanes.querySelectorAll("path.ts-lane").forEach(l => l.setAttribute("stroke-dashoffset", -dashOffset));
    }, 50);

    // ------------------------------------------------------------ hover notes, floating boxes
    function boxes() {
      const c = svg.getBoundingClientRect(), out = [];
      svg.querySelectorAll(".ts-node, [data-chip], [data-simchip], [data-drop]").forEach(e => {
        const r = e.getBoundingClientRect(); if (r.width) out.push({x1: r.left - c.left, y1: r.top - c.top, x2: r.right - c.left, y2: r.bottom - c.top});
      });
      return out;
    }
    function tip(elTip, t, pointer, floats = []) {
      const c = svg.getBoundingClientRect(), Wd = c.width, H = c.height, w = elTip.offsetWidth, h = elTip.offsetHeight, gap = 12;
      const node = t.kind === "node" ? gNodes.querySelector(`[data-node="${CSS.escape(t.id)}"]`) : null;
      const rr = node && node.getBoundingClientRect();
      const bb = rr ? {x1: rr.left - c.left, y1: rr.top - c.top, x2: rr.right - c.left, y2: rr.bottom - c.top} : {x1: pointer.x - 6, x2: pointer.x + 6, y1: pointer.y - 6, y2: pointer.y + 6};
      const cx = (bb.x1 + bb.x2) / 2, cyy = (bb.y1 + bb.y2) / 2;
      const spots = [[bb.x2 + gap, cyy - h / 2], [bb.x1 - gap - w, cyy - h / 2], [cx - w / 2, bb.y2 + gap], [cx - w / 2, bb.y1 - gap - h]];
      const obstacles = [...svg.querySelectorAll(".ts-node, .ts-link, [data-chip], [data-simchip], [data-drop]")].filter(e => e !== node).map(e => {
        const r = e.getBoundingClientRect(); return {x1: r.left - c.left, x2: r.right - c.left, y1: r.top - c.top, y2: r.bottom - c.top}; })
        .concat(floats.filter(f => f !== elTip && f.offsetParent).map(f => { const r = f.getBoundingClientRect(); return {x1: r.left - c.left, x2: r.right - c.left, y1: r.top - c.top, y2: r.bottom - c.top}; }));
      const overlap = (x, y) => obstacles.reduce((a, o) => a + Math.max(0, Math.min(x + w, o.x2) - Math.max(x, o.x1)) * Math.max(0, Math.min(y + h, o.y2) - Math.max(y, o.y1)), 0);
      let best = null;
      spots.forEach(([x, y], i) => {
        const fx = Math.max(4, Math.min(x, Wd - w - 4)), fy = Math.max(4, Math.min(y, H - h - 4));
        const onTarget = Math.max(0, Math.min(fx + w, bb.x2) - Math.max(fx, bb.x1)) * Math.max(0, Math.min(fy + h, bb.y2) - Math.max(fy, bb.y1));
        const score = overlap(fx, fy) + onTarget * 50 + i;
        if (!best || score < best.score) best = {x: fx, y: fy, score};
      });
      elTip.style.left = `${best.x}px`; elTip.style.top = `${best.y}px`;
    }

    // ------------------------------------------------------------ the interface
    const sessKey = (a, b, proto) => `sess:${proto}:${a}:${b}`;
    const setChip = c => {
      const id = "chip:" + c.link + "|" + c.end, was = M.chips.get(id);
      M.chips.set(id, {...c, flashUntil: c.flash ? Date.now() + 1500 : (was && was.flashUntil) || 0});
      if (c.flash) setTimeout(schedule, 1520);
      return id;
    };
    const R = {
      kind: "svg", svg,
      ready: () => readyP,
      container: () => container,
      resize() { bindWin(); schedule(); },
      restyle() { draw(); },
      destroy() { dead = true; clearInterval(dash); cancelAnimationFrame(raf); cancelAnimationFrame(anim); if (win) { win.removeEventListener("mousemove", onMove); win.removeEventListener("mouseup", onUp); } svg.remove(); },
      fit,
      focus(ids) { M.focus = new Set(ids || []); schedule(); },
      pos: id => P[id] ? {...P[id]} : null,
      clientPos(id) {
        if (P[id]) return toClient(P[id]);
        const l = links.find(x => x.id === id); if (!l) return null;
        return toClient({x: (P[l.a].x + P[l.b].x) / 2, y: (P[l.a].y + P[l.b].y) / 2});
      },
      nodes: () => nodes.map(n => n.id),
      links: () => links.map(l => l.id),
      label: id => byNode[id] ? caption(id).replace(/\n⇶ flooding$/, "") : null,
      labelSide: id => byNode[id] ? labelSide(id) : null,
      link: id => ({style: p => { Object.assign(linkSt[id] ||= {}, p); schedule(); }, get: () => ({...(linkSt[id] || {})})}),
      node: id => ({style: p => { Object.assign(nodeSt[id] ||= {}, p); schedule(); }, get: () => ({...(nodeSt[id] || {})})}),
      path(p) {
        const ls = p ? p.links || [] : [];
        M.path = {nodes: new Set(p ? p.nodes || [] : []), links: new Set(ls.filter(l => !l.untaken).map(l => l.id)), untaken: new Set(ls.filter(l => l.untaken).map(l => l.id))};
        M.hop = {}; if (p) (p.links || []).forEach(l => { if (l.hop) M.hop[l.id] = l.hop; });
        schedule();
      },
      ifnames(on) { if (M.ifnames !== on) { M.ifnames = on; schedule(); } },
      portInfo(map) { const v = map || {}; if (JSON.stringify(v) !== JSON.stringify(M.portInfo)) { M.portInfo = v; schedule(); } },
      chips(node, list) {
        if (node === undefined) { M.chips.clear(); schedule(); return; }
        if (Array.isArray(node)) { const keep = new Set(node.map(setChip)); for (const id of [...M.chips.keys()]) if (!keep.has(id)) M.chips.delete(id); schedule(); return; }
        const keep = new Set(list.map(c => setChip({...c, node})));
        for (const [id, c] of [...M.chips]) if (c.node === node && !keep.has(id)) M.chips.delete(id);
        schedule();
      },
      chipsShown: () => [...M.chips].map(([id, c]) => ({id, node: c.node, link: c.link, text: c.text})),
      session(a, b, proto, st) { const k = sessKey(a, b, proto); if (st) M.sessions.set(k, {...st, a, b, proto, bow: (st.n % 2 ? -1 : 1) * 40 * (1 + Math.floor(st.n / 2)) * S()}); else M.sessions.delete(k); schedule(); },
      sessions(list) {
        M.sessions.clear();
        for (const v of list || []) M.sessions.set(sessKey(v.a, v.b, v.proto), {...v, bow: (v.n % 2 ? -1 : 1) * 40 * (1 + Math.floor(v.n / 2)) * S()});
        schedule();
      },
      lanes(link, flows) {
        if (link === undefined) M.lanes = [];
        else if (Array.isArray(link)) M.lanes = link.slice();
        else M.lanes = M.lanes.filter(l => l.link !== link).concat(flows.map(f => ({...f, link})));
        schedule();
      },
      packet,
      packets: {
        clear() { for (const k of PK.values()) { k.g.remove(); if (k.tagG) k.tagG.remove(); } PK.clear(); },
        has: id => !!id && PK.has(id),
        list: () => [...PK.values()].map(k => ({id: k.id, x: k.pos.x, y: k.pos.y, label: k.label, tag: k.tag, tagAt: k.tag ? {...k.pos} : null})),
      },
      unlight() { M.path.links.clear(); M.path.untaken.clear(); schedule(); },
      // a step card's port chips: [{end: "node:if", node, link, other, text, tone, flash}] (sim.js); a flashing
      // chip stays lit for flashMs (null: for good, as in Play's video)
      simChips(list, {flashMs = 1500} = {}) {
        const until = flashMs ? Date.now() + flashMs : null;
        M.simChips = (list || []).map(c => ({...c, flashUntil: c.flash ? until : null}));
        if (flashMs && M.simChips.some(c => c.flash)) setTimeout(schedule, flashMs + 20);
        schedule();
      },
      drops: {clear() { M.drops = []; schedule(); }, list: () => M.drops.map(d => ({...d}))},
      place: () => draw(),
      schedulePlace: schedule,
      boxes,
      tip,
      view: () => ({...view}),
      // what a click on this node or link does (a test's click, where the pointer could land on a label)
      click(id) {
        if (P[id]) { if (clickSelects) { M.sel = "n:" + id; schedule(); } emit("nodeClick", id); }
        else if (links.some(l => l.id === id)) { if (clickSelects) { M.sel = "l:" + id; schedule(); } emit("linkClick", id); }
      },
      on(name, fn) { (ev[name] ||= []).push(fn); return R; },
      // ---- for an editor (builder.js)
      // draw another topology in place of this one, keeping the view: a node keeps its place unless it brings a
      // pos; a new node without one goes to the middle of the view. What was set on ids that are gone is dropped.
      data({nodes: ns, links: ls}) {
        const r = svg.getBoundingClientRect(), mid = toWorld(r.left + r.width / 2, r.top + r.height / 2);
        nodes = ns; links = ls; byNode = Object.fromEntries(nodes.map(n => [n.id, n]));
        for (const id of Object.keys(P)) if (!byNode[id]) delete P[id];
        nodes.forEach(n => { P[n.id] = n.pos ? {x: n.pos[0], y: n.pos[1]} : P[n.id] || {...mid}; });
        const lids = new Set(links.map(l => l.id));
        for (const id of Object.keys(nodeSt)) if (!byNode[id]) delete nodeSt[id];
        for (const id of Object.keys(linkSt)) if (!lids.has(id)) delete linkSt[id];
        if (M.sel && !(M.sel.startsWith("n:") ? byNode[M.sel.slice(2)] : lids.has(M.sel.slice(2)))) M.sel = null;
        draw();
      },
      // the selected node or link (its id), as a click selects it; null: nothing
      select(id) { M.sel = id == null ? null : P[id] ? "n:" + id : links.some(l => l.id === id) ? "l:" + id : null; schedule(); },
      selected: () => M.sel ? M.sel.slice(2) : null,
      worldPos: (cx, cy) => toWorld(cx, cy),   // a point on the page, in the map's own coordinates
      // lay every node out again (the springs of a lab without positions); returns {id: {x, y}}
      arrange() {
        const L = springLayout(nodes, links);
        nodes.forEach(n => { P[n.id] = {...L[n.id]}; });
        draw();
        return Object.fromEntries(nodes.map(n => [n.id, {...P[n.id]}]));
      },
    };
    draw();
    requestAnimationFrame(() => { if (!dead) { draw(); if (fitFirst) fit(); readyFn(); } });   // ready once drawn (and fitted)
    return R;
  }

  window.PyiteTopo = window.PyiteTopo || {};
  window.PyiteTopo.svg = {create, el, bounds, viewTransform, fitView, NS};
})();
