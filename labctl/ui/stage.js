// =====================================================================================
// Stages (WORKBOOK_ICD §6.1 "Stages"): a `show` card with a `stage:` draws its own small topology,
// declared in the block, and plays its captioned steps on it (sim.js) instead of on the lab's
// topology. Reading lessons have no lab topology, so this is how they show a process step by step.
//
// STAGE (first half) is pure, no DOM, so it runs under node for the unit tests: it reads the
// `stage:` YAML into nodes, links and link ends, checks it (the same rules as labctl validate), and
// does the geometry (view box, where a port chip sits, where a dropped frame stops).
// The second half draws it as hand-made SVG and plugs into sim.js as a drawing surface. A later
// `engine:` (computed steps) would produce the same step list; nothing here needs to change for it.
// =====================================================================================
const STAGE = (() => {
  const PL = typeof PLACE !== "undefined" ? PLACE : require("./place.js");   // the shared placement pass
  // Icon kinds (user, Dec 10: "custom icons and imagery" for the telephony readings): a rounded tile with a
  // line drawing, the name beside or under it. Paths are on a 24 x 24 grid, stroked in the text colour.
  const ICONS = {
    phone: "M6 3h3l1.5 4-2 1.5a11 11 0 0 0 7 7l1.5-2 4 1.5v3a2 2 0 0 1-2 2A17 17 0 0 1 4 5a2 2 0 0 1 2-2z",
    rotary: "M3 9c0-2.5 4-4 9-4s9 1.5 9 4v1h-4V8H7v2H3zM5 20h14l-2-8H7zM12 16m-2.2 0a2.2 2.2 0 1 0 4.4 0a2.2 2.2 0 1 0-4.4 0",
    operator: "M12 8m-3.5 0a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0M5 21c0-4 3-6.5 7-6.5s7 2.5 7 6.5M7.5 8a4.5 4.5 0 0 1 9 0M7.5 8v2.5l2.5 1.5",
    switchboard: "M3 4h18v11H3zM7 7.5h.01M12 7.5h.01M17 7.5h.01M7 11.5h.01M12 11.5h.01M17 11.5h.01M6 15v5M18 15v5M7 11.5c1 5 9 5 10-4",
    exchange: "M4 21V8l8-5 8 5v13M3 21h18M10 21v-5h4v5M8 10h2M14 10h2M8 13.5h2M14 13.5h2",
    pbx: "M3 7h18v10H3zM6 10.5h.01M9 10.5h.01M12 10.5h.01M15 10.5h.01M6 14h12M18 10.5h.01",
    gateway: "M3 5h18v14H3zM6 10h11l-3-3M18 14H7l3 3",
    server: "M4 4h16v6H4zM4 14h16v6H4zM7.5 7h.01M7.5 17h.01M11 7h5M11 17h5",
    cloud: "M7 19a4.5 4.5 0 0 1-.6-9A6 6 0 0 1 17.6 9 5 5 0 0 1 17 19z",
    mux: "M3 5h5M3 9.5h5M3 14.5h5M3 19h5M8 5l7 7M8 9.5l7 2.5M8 14.5l7-2.5M8 19l7-7M15 12h6",
  };
  const KINDS = ["router", "switch", "host", ...Object.keys(ICONS)];
  const ICON_BOX = 36;
  // Any node can also take its own `icon:` (user, Dec 10: "stage nodes customized, so a reading can model
  // whatever conveys the point"): a built-in icon name, SVG path data on the 24 x 24 grid, or a short glyph
  // (an emoji or symbol). iconOf() says which, or null when the value is none of them.
  const PATH_RE = /^[MmLlHhVvCcSsQqTtAaZz0-9.,\s-]+$/;
  function iconOf(v) {
    if (v == null) return null;
    const t = String(v).trim();
    if (t in ICONS) return {path: ICONS[t]};
    if (/^[Mm]/.test(t) && PATH_RE.test(t) && t.length <= LIMITS.iconPath) return {path: t};
    if ([...t].length >= 1 && [...t].length <= 2 && !/[A-Za-z0-9<>&"']/.test(t)) return {glyph: t};
    return null;
  }
  const isIcon = n => n.kind in ICONS || n.icon != null;
  const iconFor = n => n.icon != null ? iconOf(n.icon) : n.kind in ICONS ? {path: ICONS[n.kind]} : null;
  const LIMITS = {iconPath: 2000, nodes: 16, links: 24, coord: 1000, gap: 36, label: 24, linkLabel: 12};
  const ID_RE = /^[A-Za-z0-9_.]+(?:-[A-Za-z0-9_.]+)*$/;
  const isNum = v => typeof v === "number" && isFinite(v);

  // "r1-r2", {"r1-r2": 10} or {a: r1, b: r2, label: 10, a_if: eth1, b_if: eth2}. A name with a
  // hyphen ("leaf-1") is split at the hyphen whose both sides are nodes.
  function splitPair(s, ids) {
    const parts = String(s).split("-");
    for (let i = 1; i < parts.length; i++) {
      const a = parts.slice(0, i).join("-"), b = parts.slice(i).join("-");
      if (ids.has(a) && ids.has(b)) return [a, b];
    }
    return null;
  }

  // Read a `stage:` mapping. Never throws: {nodes, links, ends, errors}. `ends` maps the name of each
  // link end ("<node>:<peer>", or "<node>:<interface>" when the link names its interfaces) to
  // {link, node, other}. One name per end, so a chip set under one name can't be cleared under another.
  function parse(stage) {
    const errors = [], nodes = [], links = [], ends = {};
    if (!stage || typeof stage !== "object" || Array.isArray(stage)) return {nodes, links, ends, errors: ["stage must be a mapping with nodes and links"]};
    const extra = Object.keys(stage).filter(k => !["nodes", "links"].includes(k));
    if (extra.length) errors.push(`stage: unknown key(s) ${extra.join(", ")}`);
    const rawNodes = stage.nodes;
    if (!rawNodes || typeof rawNodes !== "object" || Array.isArray(rawNodes) || !Object.keys(rawNodes).length)
      return {nodes, links, ends, errors: errors.concat(["stage: nodes must map each node name to [x, y] or {at: [x, y], label, kind}"])};
    for (const [id, v] of Object.entries(rawNodes)) {
      const n = {id, x: 0, y: 0, label: "", kind: "router"};
      const at = Array.isArray(v) ? v : v && typeof v === "object" ? v.at : null;
      if (!ID_RE.test(id)) errors.push(`stage node '${id}': use letters, digits, '_', '.' and single '-'`);
      if (!Array.isArray(at) || at.length !== 2 || !at.every(isNum)) errors.push(`stage node '${id}': needs a position [x, y]`);
      else {
        [n.x, n.y] = at;
        if (at.some(c => c < 0 || c > LIMITS.coord)) errors.push(`stage node '${id}': position ${JSON.stringify(at)} is outside 0-${LIMITS.coord}`);
      }
      if (v && typeof v === "object" && !Array.isArray(v)) {
        const bad = Object.keys(v).filter(k => !["at", "label", "kind", "icon"].includes(k));
        if (bad.length) errors.push(`stage node '${id}': unknown key(s) ${bad.join(", ")}`);
        if (v.label != null) n.label = String(v.label);
        if (v.icon != null) {
          if (iconOf(v.icon)) n.icon = String(v.icon).trim();
          else errors.push(`stage node '${id}': icon must be one of ${Object.keys(ICONS).join(", ")}, SVG path data on a 24 x 24 grid (starting with M, at most ${LIMITS.iconPath} characters), or one or two symbol characters`);
        }
        if (v.kind != null) {
          if (KINDS.includes(v.kind)) n.kind = v.kind;
          else errors.push(`stage node '${id}': kind '${v.kind}' is not one of ${KINDS.join(", ")}`);
        }
      }
      if (n.label.length > LIMITS.label) errors.push(`stage node '${id}': label is over ${LIMITS.label} characters`);
      nodes.push(n);
    }
    if (nodes.length > LIMITS.nodes) errors.push(`stage: ${nodes.length} nodes (at most ${LIMITS.nodes}); split the idea into two cards`);
    for (let i = 0; i < nodes.length; i++) for (let j = i + 1; j < nodes.length; j++) {
      const a = nodes[i], b = nodes[j];
      if (Math.hypot(a.x - b.x, a.y - b.y) < LIMITS.gap) errors.push(`stage: nodes '${a.id}' and '${b.id}' are closer than ${LIMITS.gap}`);
    }
    const ids = new Set(nodes.map(n => n.id)), pairs = new Set();
    const rawLinks = stage.links == null ? [] : stage.links;
    if (!Array.isArray(rawLinks)) errors.push("stage: links must be a list");
    (Array.isArray(rawLinks) ? rawLinks : []).forEach((v, i) => {
      const where = `stage link ${i + 1}`;
      let a, b, label = null, aIf = null, bIf = null;
      if (typeof v === "string") [a, b] = splitPair(v, ids) || [];
      else if (v && typeof v === "object" && !Array.isArray(v) && "a" in v) {
        ({a, b} = v); label = v.label ?? null; aIf = v.a_if ?? null; bIf = v.b_if ?? null;
        const bad = Object.keys(v).filter(k => !["a", "b", "label", "a_if", "b_if"].includes(k));
        if (bad.length) errors.push(`${where}: unknown key(s) ${bad.join(", ")}`);
      } else if (v && typeof v === "object" && !Array.isArray(v) && Object.keys(v).length === 1) {
        const k = Object.keys(v)[0];
        [a, b] = splitPair(k, ids) || []; label = v[k];
      }
      if (!a || !b) { errors.push(`${where}: ${JSON.stringify(v)} is not "a-b" between two stage nodes`); return; }
      if (!ids.has(a) || !ids.has(b)) { errors.push(`${where}: unknown node(s) ${[a, b].filter(x => !ids.has(x)).join(", ")}`); return; }
      if (a === b) { errors.push(`${where}: a link needs two different nodes`); return; }
      const pk = [a, b].sort().join(" ");
      if (pairs.has(pk)) { errors.push(`${where}: ${a} and ${b} are already linked (one link per pair)`); return; }
      pairs.add(pk);
      if (label != null && String(label).length > LIMITS.linkLabel) errors.push(`${where}: label '${label}' is over ${LIMITS.linkLabel} characters`);
      const l = {a, b, label: label == null ? "" : String(label), a_if: aIf == null ? null : String(aIf), b_if: bIf == null ? null : String(bIf)};
      const li = links.push(l) - 1;
      const name = (node, other, ifn) => {
        const e = ifn ? `${node}:${ifn}` : `${node}:${other}`;   // one name per end, so step state keys match
        if (ends[e] && ends[e].link !== li) errors.push(`${where}: end '${e}' already names another link`);
        ends[e] = {link: li, node, other};
      };
      name(a, b, l.a_if); name(b, a, l.b_if);
    });
    if (links.length > LIMITS.links) errors.push(`stage: ${links.length} links (at most ${LIMITS.links})`);
    return {nodes, links, ends, errors};
  }

  // Adjacency for frame checks: node -> set of linked nodes.
  function adjacency(st) {
    const adj = {};
    for (const n of st.nodes) adj[n.id] = new Set();
    for (const l of st.links) { adj[l.a].add(l.b); adj[l.b].add(l.a); }
    return adj;
  }

  // Errors a stage card adds to the usual show checks (labctl validate makes the same ones).
  function cardErrors(spec) {
    const st = parse(spec.stage), errs = [...st.errors];
    if (spec.live) errs.push("a stage card has no live: (there are no real packets to watch on a stage)");
    if (!Array.isArray(spec.simulate) || !spec.simulate.some(s => s && s.caption != null)) errs.push("a stage card plays captioned steps (simulate: entries with caption)");
    if (!spec.simplifies || typeof spec.simplifies !== "string") errs.push("a stage card says what it simplifies (simplifies: one sentence)");
    if (spec.engine != null) errs.push("engine: is not built yet; write the steps (ICD §6.1)");
    if (errs.length) return errs;
    const ids = new Set(st.nodes.map(n => n.id)), adj = adjacency(st);
    const endOk = e => !!st.ends[e];
    const chk = (where, f) => {
      const path = f.path || [f.from, f.to];
      const bad = path.filter(n => !ids.has(n));
      if (bad.length) return errs.push(`${where}: unknown node(s) ${bad.join(", ")}`);
      for (let i = 1; i < path.length; i++) if (!adj[path[i - 1]].has(path[i])) errs.push(`${where}: ${path[i - 1]} and ${path[i]} are not linked`);
    };
    const keys = (where, d) => Object.keys(d || {}).forEach(e => endOk(e) || errs.push(`${where}: '${e}' is not a link end on the stage`));
    keys("start ports", (spec.start || {}).ports); keys("start links", (spec.start || {}).links);
    spec.simulate.forEach((s, j) => {
      (s.send || []).forEach((f, k) => chk(`step ${j + 1} frame ${k + 1}`, f || {}));
      keys(`step ${j + 1} ports`, s.ports); keys(`step ${j + 1} links`, s.links);
    });
    return errs;
  }

  // The drawing's view box: the nodes' extent plus room for labels and chips.
  // Whether a node's name fits inside its shape: a circle holds 4 characters, a box up to 8.
  const idInside = n => !isIcon(n) && n.id.length <= (n.kind === "router" ? 4 : 8);
  function viewBox(st) {
    if (!st.nodes.length) return {x: 0, y: 0, w: 100, h: 60};
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const n of st.nodes) {
      x0 = Math.min(x0, n.x - 48); x1 = Math.max(x1, n.x + 48); y0 = Math.min(y0, n.y - 34); y1 = Math.max(y1, n.y + 44);
      const text = [idInside(n) ? "" : n.id, n.label].filter(Boolean).join(" · ");
      if (!text) continue;
      const w = text.length * 6.6 + 8, side = labelSide(st, n.id);
      if (side === "right") x1 = Math.max(x1, n.x + sideGap(n) + w);
      else if (side === "left") x0 = Math.min(x0, n.x - sideGap(n) - w);
      else { x0 = Math.min(x0, n.x - w / 2); x1 = Math.max(x1, n.x + w / 2); }
    }
    return {x: x0, y: y0, w: x1 - x0, h: y1 - y0};
  }
  const node = (st, id) => st.nodes.find(n => n.id === id);
  const lerp = (p, q, t) => ({x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t});
  // A chip is a w x h box centred on its link, just clear of its node (radius R): how far along the
  // link its centre sits depends on the link's angle.
  const R = 17, CHIP_W = 72, CHIP_H = 17;
  // How far a node's shape reaches along the direction p -> q: a circle's radius, or a box's
  // half-extent (boxes grow to fit their name, as drawn).
  const boxW = n => isIcon(n) ? ICON_BOX : Math.max(n.kind === "switch" ? 34 : 28, idInside(n) ? n.id.length * 7.6 + 10 : 0);
  const boxH = n => isIcon(n) ? ICON_BOX : n.kind === "switch" ? 26 : 22;
  const shapeReach = (n, q) => n.kind === "router" ? R : reach(n, q, boxW(n), boxH(n));
  const reach = (p, q, w, h) => { const d = Math.hypot(q.x - p.x, q.y - p.y) || 1; return Math.abs(q.x - p.x) / d * w / 2 + Math.abs(q.y - p.y) / d * h / 2; };
  // How far a caption beside a node starts from its centre: past the shape's edge by 7 (a box grows
  // with its name, so a fixed 24 put "sales .10" against the sales box, #123).
  const sideGap = n => Math.max(24, (n.kind === "router" ? R : boxW(n) / 2) + 7);
  // Where a node's caption goes, for the side labelSide() picked: [dx, dy, text-anchor].
  const labelAt = (n, side) => side === "right" ? [sideGap(n), 4, "start"] : side === "left" ? [-sideGap(n), 4, "end"]
    : side === "above" ? [0, -24, "middle"] : [0, isIcon(n) ? 33 : 31, "middle"];
  // The size of a node's name inside a circle: 12 px, smaller for a 4-letter name so it keeps clear of
  // the circle's edge ("home" at 12 px touched it, #123).
  const idFont = n => n.kind === "router" && n.id.length > 3 ? 10 : 12;
  // Where a port chip sits: on its link, near its own node (as sim.js does on the lab topology).
  function chipAt(st, end, w = CHIP_W, h = CHIP_H) {
    const e = st.ends[end]; if (!e) return null;
    const p = node(st, e.node), q = node(st, e.other), d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
    return lerp(p, q, Math.min(0.45, (shapeReach(p, q) + 3 + reach(p, q, w, h)) / d));
  }
  // Where a dropped frame stops: on the link just beyond the receiving node's chip (of a typical width).
  function dropAt(st, from, to) {
    const p = node(st, to), q = node(st, from), d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
    return lerp(p, q, Math.min(0.7, (shapeReach(p, q) + 3 + 2 * reach(p, q, CHIP_W, CHIP_H) + 14) / d));
  }
  // Where a drop mark (a dot of radius 7.5, its reason above it) goes: dropAt(), or slid back along the
  // link towards the sender, then a little off it, until it is clear of everything in `taken` (#118, #123).
  const DROP_H = 30, DROP_CY = -7.25;   // the mark's box: from 22 above the dot's centre to 7.5 below
  const dropW = why => Math.max(15, textW(why, 10));
  function dropSpot(st, from, to, why, taken) {
    const p = node(st, to), q = node(st, from), d = Math.hypot(q.x - p.x, q.y - p.y) || 1, a = dropAt(st, from, to);
    const t0 = Math.hypot(a.x - p.x, a.y - p.y) / d;
    const spots = PL.along(p, q, {t0, tMax: Math.max(t0, 0.8), step: 4, out: 10, outs: 2});
    const c = PL.choose(spots, dropW(why), DROP_H, taken.map(toBox), {cy: DROP_CY, pad: -0.5});
    return c ? {x: c.x, y: c.y} : a;
  }
  const dropBox = (c, why) => ({x: c.x - dropW(why) / 2, y: c.y + DROP_CY - DROP_H / 2, w: dropW(why), h: DROP_H});
  // Where a moving frame's label and tag go, around the dot at c: each keeps its usual place (label above,
  // tag below) while that covers nothing in `taken`, else the nearest clear spot around the dot (`last`
  // first, so it doesn't flicker). Returns [{dx, dy, clear}] for the parts given as {w, h, by}.
  function aroundDot(c, parts, taken, last = []) {
    const tk = taken.map(toBox);
    return parts.map((pt, i) => {
      const offs = PL.around({by: pt.by, w: pt.w, h: pt.h, r: 6.5, step: 6, steps: 3});
      if (last[i]) offs.unshift(last[i]);
      const ch = PL.choose(offs.map(o => ({x: c.x + o.dx, y: c.y + o.dy, o})), pt.w, pt.h, tk, {cy: pt.by, pad: -0.5});
      tk.push(ch.box);
      return {dx: ch.o.dx, dy: ch.o.dy, clear: ch.clear};
    });
  }
  // The same, planned once for a whole hop from a to b (#308): each part keeps one spot for the hop (at
  // most one change, where its first spot would cover something for a sustained stretch), so it doesn't
  // jump from side to side as the dot passes a chip or a caption. The tag keeps off the label as well.
  // Returns a PLACE.plan per part; PLACE.planAt says which spot is in use how far along the hop.
  // opts.bounds ({x, y, w, h}, the drawing's view box): a spot that would put a part past its edge counts as
  // covered, so a label near the edge goes to the side that keeps it in the drawing (#1400); opts.also(k, s):
  // more boxes to keep off at sample k (another frame's label and tag where that frame will be then, #1400);
  // opts.prefer: a spot per part to try first (the one in use, when a hop is planned again).
  function hopPlan(a, b, parts, taken, opts = {}) {
    const tk = taken.map(toBox), samples = PL.samplesOf(a, b, 4), plans = [];
    if (opts.bounds) tk.push(...outside(opts.bounds));
    const extra = opts.also ? samples.map((s, k) => opts.also(k, s) || []) : samples.map(() => []);
    parts.forEach(pt => {
      let offs = PL.around({by: pt.by, w: pt.w, h: pt.h, r: 6.5, step: 6, steps: 3});
      const pref = opts.prefer && opts.prefer[plans.length];
      if (pref) offs.unshift(pref);   // a re-plan keeps the spot in use unless another does better
      // each candidate moved, once for the whole hop, just enough to stay in the drawing all along it: a label
      // that sets off at the edge rides a little inward for the hop rather than sliding as the dot moves
      if (opts.bounds) offs = offs.map(o => inside(o, pt, samples, opts.bounds));
      const smp = samples.map((s, k) => ({...s, avoid: extra[k], also: plans.map((pl, j) => {
        const o = pl.spots[k < pl.at ? 0 : 1], q = parts[j];
        return PL.box(s.x + o.dx, s.y + o.dy + q.by, q.w, q.h);
      })}));
      plans.push(PL.plan(smp, offs, pt.w, pt.h, tk, {cy: pt.by, pad: -0.5}));
    });
    return plans;
  }
  // The area around a view box, as four boxes: what a label must not reach into.
  const outside = v => { const F = 1e5; return [{x1: v.x - F, y1: v.y - F, x2: v.x, y2: v.y + v.h + F}, {x1: v.x + v.w, y1: v.y - F, x2: v.x + v.w + F, y2: v.y + v.h + F},
    {x1: v.x - F, y1: v.y - F, x2: v.x + v.w + F, y2: v.y}, {x1: v.x - F, y1: v.y + v.h, x2: v.x + v.w + F, y2: v.y + v.h + F}]; };
  // An offset {dx, dy} for a part, moved the least that keeps its box inside v at every one of `samples`
  // (each axis left as it is where no single move does).
  function inside(o, pt, samples, v) {
    let lx = -Infinity, hx = Infinity, ly = -Infinity, hy = Infinity;
    for (const s of samples) {
      lx = Math.max(lx, v.x + pt.w / 2 - s.x); hx = Math.min(hx, v.x + v.w - pt.w / 2 - s.x);
      ly = Math.max(ly, v.y + pt.h / 2 - s.y - pt.by); hy = Math.min(hy, v.y + v.h - pt.h / 2 - s.y - pt.by);
    }
    const dx = lx <= hx ? Math.max(lx, Math.min(hx, o.dx)) : o.dx, dy = ly <= hy ? Math.max(ly, Math.min(hy, o.dy)) : o.dy;
    return dx === o.dx && dy === o.dy ? o : {dx, dy};
  }
  // A part's offset {dx, dy} from a dot at c, moved the least that keeps its w x h box (centre `by` below the
  // offset) inside the view box v: the last resort when no spot around the dot is inside (#1400).
  function keepIn(c, o, pt, v) {
    const clamp = (x, lo, hi) => lo > hi ? (lo + hi) / 2 : Math.max(lo, Math.min(hi, x));
    return {dx: clamp(o.dx, v.x + pt.w / 2 - c.x, v.x + v.w - pt.w / 2 - c.x),
      dy: clamp(o.dy, v.y + pt.h / 2 - c.y - pt.by, v.y + v.h - pt.h / 2 - c.y - pt.by)};
  }
  // A moving part's offset o, or, where its box would cover one of `others` (PLACE boxes: the labels and tags of
  // the frames in flight before it), the nearest spot around the dot that covers none (else the one that covers
  // least), kept inside v. `mem` keeps that spot ({over}) while it stays clear, so the part doesn't flicker.
  function giveWay(c, o, pt, others, v, mem = {}) {
    const at = q => PL.box(c.x + q.dx, c.y + q.dy + pt.by, pt.w, pt.h), clear = q => !others.some(b => PL.hit(at(q), b, -0.5));
    if (!others.length || clear(o)) { mem.over = null; return o; }
    if (mem.over && clear(mem.over = keepIn(c, mem.over, pt, v))) return mem.over;
    const offs = PL.around({by: pt.by, w: pt.w, h: pt.h, r: 6.5, step: 6, steps: 3}).map(q => keepIn(c, q, pt, v));
    const ch = PL.choose(offs.map(q => ({x: c.x + q.dx, y: c.y + q.dy, q})), pt.w, pt.h, others, {cy: pt.by, pad: -0.5});
    return (mem.over = ch ? ch.q : o);
  }
  const ease = t => -(Math.cos(Math.PI * Math.max(0, Math.min(1, t))) - 1) / 2;
  const easeInv = u => Math.acos(1 - 2 * Math.max(0, Math.min(1, u))) / Math.PI;   // how far in time a frame is `u` of the way along its hop
  // A frame's position `ms` after it set off: {x, y, hop, done}. A dropped frame ends at dropAt().
  function frameAt(st, f, ms) {
    ms = Math.max(0, ms);   // a rAF timestamp can be a little older than the frame's start
    const hops = f.path.length - 1, h = Math.min(hops - 1, Math.floor(ms / f.speed)), t = Math.min(1, ms / f.speed - h);
    const a = node(st, f.path[h]), last = h === hops - 1;
    const b = last && f.drop ? (f.stop || dropAt(st, f.path[h], f.path[h + 1])) : node(st, f.path[h + 1]);
    return {...lerp(a, b, ease(t)), hop: h, done: ms >= hops * f.speed, a: {x: a.x, y: a.y}, b: {x: b.x, y: b.y}};
  }
  // Which side of a node its label goes: below unless a link (and the chip on it) leaves that way;
  // then whichever of above, right and left is furthest from every link. Returns below|above|right|left.
  function labelSide(st, id) {
    const n = node(st, id);
    const angles = st.links.filter(l => l.a === id || l.b === id).map(l => { const o = node(st, l.a === id ? l.b : l.a); return Math.atan2(o.y - n.y, o.x - n.x); });
    const SIDES = [["below", Math.PI / 2], ["above", -Math.PI / 2], ["right", 0], ["left", Math.PI]];
    const clear = a => Math.min(Math.PI, ...angles.map(b => { const d = Math.abs(a - b) % (2 * Math.PI); return Math.min(d, 2 * Math.PI - d); }));
    if (clear(SIDES[0][1]) >= 5 * Math.PI / 12) return "below";
    return SIDES.reduce((best, sd) => clear(sd[1]) > clear(best[1]) + 1e-9 ? sd : best)[0];
  }
  // ---- keeping labels apart (user, Dec 6, #100: cards showed a port chip on a node's caption, a link label
  // on another). Every box is {x, y, w, h} in drawing units, estimated from the text the same way it is drawn.
  const hit = (a, b) => a.x < b.x + b.w - 0.5 && b.x < a.x + a.w - 0.5 && a.y < b.y + b.h - 0.5 && b.y < a.y + a.h - 0.5;
  const textW = (s, px) => String(s).length * px * 0.6 + 10;
  const nodeText = n => [idInside(n) ? "" : n.id, n.label].filter(Boolean).join(" · ");
  // What never moves: node shapes and their captions.
  function nodeBoxes(st) {
    const out = [];
    for (const n of st.nodes) {
      const [w, h] = n.kind === "router" ? [2 * R, 2 * R] : [boxW(n), boxH(n)];
      out.push({x: n.x - w / 2, y: n.y - h / 2, w, h});
      const text = nodeText(n); if (!text) continue;
      const side = labelSide(st, n.id), [dx, dy, anchor] = labelAt(n, side), tw = text.length * 6.6;
      const x = anchor === "middle" ? n.x + dx - tw / 2 : anchor === "start" ? n.x + dx : n.x + dx - tw;
      out.push({x, y: n.y + dy - 10, w: tw, h: 13});
    }
    return out;
  }
  // The first of `spots` (centres) where a w x h box hits nothing in `taken`; if none is clear, the one
  // that covers the least (a crowded short link).
  const toBox = t => ({x1: t.x, y1: t.y, x2: t.x + t.w, y2: t.y + t.h});
  const fromBox = b => ({x: b.x1, y: b.y1, w: b.x2 - b.x1, h: b.y2 - b.y1});
  function firstClear(spots, w, h, taken) {
    const c = PL.choose(spots, w, h, taken.map(toBox), {pad: -0.5});
    return c ? {x: c.x, y: c.y} : spots[0];
  }
  // Where each link label goes: its link's midpoint, or slid along the link (then just off it) until it
  // is clear of the nodes, their captions and the labels already placed. [{x, y}] by link index.
  function linkLabelSpots(st, taken = nodeBoxes(st)) {
    taken = [...taken];
    return st.links.map(l => {
      if (!l.label) return null;
      const p = node(st, l.a), q = node(st, l.b), d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
      const nx = -(q.y - p.y) / d, ny = (q.x - p.x) / d, w = textW(l.label, 10), h = 16, spots = [];
      for (const off of [0, 12, 24, 36]) for (const t of [0.5, 0.42, 0.58, 0.34, 0.66, 0.26, 0.74]) {
        const m = lerp(p, q, t);
        spots.push(off ? [{x: m.x + nx * off, y: m.y + ny * off}, {x: m.x - nx * off, y: m.y - ny * off}] : [m]);
      }
      const c = firstClear(spots.flat(), w, h, taken);
      taken.push({x: c.x - w / 2, y: c.y - h / 2, w, h});
      return c;
    });
  }
  // Where a port chip goes: chipAt(), or further along its link away from its node (never past the
  // link's middle), then just off the link, until it is clear of everything in `taken`.
  function chipSpot(st, end, w, h, taken) {
    const e = st.ends[end]; if (!e) return null;
    const p = node(st, e.node), q = node(st, e.other), d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
    const t0 = Math.min(0.45, (shapeReach(p, q) + 3 + reach(p, q, w, h)) / d), tMax = Math.max(t0, 0.5 - reach(p, q, w, h) / d);
    const nx = -(q.y - p.y) / d, ny = (q.x - p.x) / d, spots = [];
    for (const off of [0, 14, -14, 26, -26, 38, -38]) for (let t = t0; t <= tMax + 1e-9; t += 4 / d) { const m = lerp(p, q, t); spots.push({x: m.x + nx * off, y: m.y + ny * off}); }
    return firstClear(spots.length ? spots : [lerp(p, q, t0)], w, h, taken);
  }
  return {KINDS, ICONS, ICON_BOX, isIcon, iconOf, iconFor, LIMITS, parse, adjacency, cardErrors, idInside, idFont, boxW, labelAt, viewBox, chipAt, dropAt, dropSpot, dropBox,
    aroundDot, hopPlan, keepIn, giveWay, frameAt, ease, easeInv, labelSide, hit, textW, nodeBoxes, linkLabelSpots, chipSpot};
})();
if (typeof module !== "undefined") module.exports = STAGE;

// ---------------------------------------------------------------- drawing (browser only)
const STAGEDRAW = typeof window === "undefined" ? null : (() => {
  const NS = "http://www.w3.org/2000/svg";
  const e = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  const tw = (s, px) => String(s).length * px * 0.6 + 10;
  // A port chip's width from its text as drawn (bold 9.5 px in the drawing's font), measured, plus the
  // same 10 of padding: the estimate above is short for capitals ("LOWERLAYERDOWN" ran past its pill
  // onto ns1, #223). Falls back to the estimate where nothing can be measured.
  const chipWs = new Map();
  let ctx2d;
  function textWm(svgEl, text, px, weight) {
    const font = `${weight} ${px}px ${getComputedStyle(svgEl).fontFamily || "sans-serif"}`, key = font + "|" + text;
    if (!chipWs.has(key)) {
      ctx2d = ctx2d || document.createElement("canvas").getContext("2d");
      let w = 0;
      if (ctx2d) { ctx2d.font = font; w = ctx2d.measureText(String(text)).width; }
      chipWs.set(key, w > 0 ? Math.max(w + 10, tw(text, px)) : tw(text, px));
    }
    return chipWs.get(key);
  }
  const chipW = (svgEl, text) => textWm(svgEl, text, 9.5, 700);
  const NOTE = "Simulated, not real packets.";

  // The card in the workbook: title, the stage, what it simplifies, controls, and the step area
  // sim.js fills. `i` indexes SHOW_SPECS; `k` counts stage cards (for the large window).
  function cardHtml(spec, i, k) {
    const errs = STAGE.cardErrors(spec);
    if (errs.length) return `<div class="show stagecard err"><div class="t">▶ ${e(spec.title || "Show in action")}</div>
      <div class="muted">stage error: ${e(errs[0])}${errs.length > 1 ? ` (and ${errs.length - 1} more)` : ""}</div></div>`;
    return `<div class="show stagecard" data-show="${i}" data-stage="${k}"><div class="t">▶ ${e(spec.title || "Show in action")}</div>
      ${spec.text ? `<div class="muted">${e(typeof VIDEO_MODE !== "undefined" && VIDEO_MODE && spec.video_text || spec.text)}</div>` : ""}
      <div class="stagebox" role="img" aria-label="${e(spec.title || "stage")}"></div>
      <div class="stagenote"><b>${NOTE}</b> ${e(spec.simplifies)}</div>
      <div class="row"><button data-mode="sim">▶ Simulate</button><button data-mode="stop" disabled>■ Stop</button>
        <button class="stagebig" title="Open this card in its own large window">⛶ Open large</button><span class="status"></span></div>
      <div class="simsteps" hidden></div></div>`;
  }

  // A node's label on the side labelSide() picked.
  const label = (n, text, side) => {
    const [dx, dy, anchor] = STAGE.labelAt(n, side);
    return `<text class="st-under" x="${n.x + dx}" y="${n.y + dy}" text-anchor="${anchor}">${e(text)}</text>`;
  };
  // The static drawing: links (with labels), nodes, and empty layers for chips and frames.
  function svg(st) {
    const vb = STAGE.viewBox(st), by = id => st.nodes.find(n => n.id === id), spots = layout(st).labels;
    const links = st.links.map((l, i) => {
      const p = by(l.a), q = by(l.b), m = spots[i] || {x: (p.x + q.x) / 2, y: (p.y + q.y) / 2};
      return `<line class="st-link" data-l="${i}" x1="${p.x}" y1="${p.y}" x2="${q.x}" y2="${q.y}"/>`
        + (l.label ? `<g class="st-llabel"><rect x="${m.x - tw(l.label, 10) / 2}" y="${m.y - 8}" width="${tw(l.label, 10)}" height="16" rx="3"/><text x="${m.x}" y="${m.y + 3.5}">${e(l.label)}</text></g>` : "");
    }).join("");
    const nodes = st.nodes.map(n => {
      // a box grows to fit its name (up to 8 characters); a circle holds 4, longer names go beside it
      const inside = STAGE.idInside(n), bw = w => Math.max(w, inside ? n.id.length * 7.6 + 10 : 0);
      const I = STAGE.ICON_BOX, shape = STAGE.isIcon(n)
        ? `<rect x="${n.x - I / 2}" y="${n.y - I / 2}" width="${I}" height="${I}" rx="8"/>`
          + (ic => ic.glyph ? `<text class="st-glyph" x="${n.x}" y="${n.y + 7}">${e(ic.glyph)}</text>`
            : `<path class="st-icon" d="${e(ic.path)}" transform="translate(${n.x - 12} ${n.y - 12})"/>`)(STAGE.iconFor(n))
        : n.kind === "switch" ? `<rect x="${n.x - bw(34) / 2}" y="${n.y - 13}" width="${bw(34)}" height="26" rx="4"/>`
        : n.kind === "host" ? `<rect x="${n.x - bw(28) / 2}" y="${n.y - 11}" width="${bw(28)}" height="22" rx="2"/>` : `<circle cx="${n.x}" cy="${n.y}" r="17"/>`;
      const under = [inside ? "" : n.id, n.label].filter(Boolean).join(" · ");
      return `<g class="st-node ${n.kind}" data-n="${e(n.id)}"><title>${e(n.id)}${n.label ? " · " + e(n.label) : ""}</title>${shape}`
        + (inside ? `<text class="st-id" x="${n.x}" y="${n.y + 4}"${STAGE.idFont(n) !== 12 ? ` style="font-size:${STAGE.idFont(n)}px"` : ""}>${e(n.id)}</text>` : "")
        + (under ? label(n, under, STAGE.labelSide(st, n.id)) : "") + "</g>";
    }).join("");
    return `<svg class="stage" xmlns="${NS}" viewBox="${vb.x} ${vb.y} ${vb.w} ${vb.h}" style="--stage-w:${vb.w}px">
      <g class="st-links">${links}</g><g class="st-nodes">${nodes}</g><g class="st-chips"></g><g class="st-fx"></g></svg>`;
  }

  // What is fixed in a drawing (nodes, captions, link labels), worked out once per parsed stage.
  function layout(st) {
    if (!st._layout) {
      const fixed = STAGE.nodeBoxes(st), labels = STAGE.linkLabelSpots(st, fixed);
      st.links.forEach((l, i) => { const c = labels[i]; if (c) { const w = STAGE.textW(l.label, 10); fixed.push({x: c.x - w / 2, y: c.y - 8, w, h: 16}); } });
      st._layout = {fixed, labels};
    }
    return st._layout;
  }
  // Port chips and link marks for one state (SIMSTEPS.stateAt). Chips in `changed` flash.
  function drawState(box, st, state, changed) {
    const svgEl = box.querySelector("svg"); if (!svgEl) return;
    svgEl.querySelectorAll(".st-link").forEach(l => l.classList.remove("simdown", "simblock", "simnone"));
    for (const [end, v] of Object.entries(state.links)) {
      const m = st.ends[end]; if (!m) continue;
      const l = svgEl.querySelector(`.st-link[data-l="${m.link}"]`); if (l) l.classList.add(v === "down" ? "simdown" : v === "none" ? "simnone" : "simblock");
    }
    // each chip keeps clear of these and of the chips before it, and of the step's drop marks: a step's
    // chips are drawn again when it settles, after its frames were dropped (#656)
    const taken = [...layout(st).fixed, ...(st._drops || [])];
    st._marks = taken;                      // and the frames and drop marks of this step keep clear of all of them
    const chips = Object.entries(state.ports).map(([end, c]) => {
      const w = chipW(svgEl, c.text), p = STAGE.chipSpot(st, end, w, 17, taken); if (!p) return "";
      taken.push({x: p.x - w / 2, y: p.y - 8.5, w, h: 17});
      const fl = changed && changed.ports.includes(end) ? " flash" : "";
      return `<g class="st-chip ${e(c.tone)}${fl}"><title>${e(end)}: ${e(c.text)}</title><rect x="${p.x - w / 2}" y="${p.y - 8.5}" width="${w}" height="17" rx="4"/><text x="${p.x}" y="${p.y + 3.5}">${e(c.text)}</text></g>`;
    }).join("");
    svgEl.querySelector(".st-chips").innerHTML = chips;
  }
  function clearFx(box, st) {
    const s = box.querySelector("svg"); if (!s) return;
    s.querySelector(".st-fx").innerHTML = "";
    if (st) { st._drops = []; if (st._live) st._live.clear(); }
    s.querySelectorAll(".st-link.path").forEach(l => l.classList.remove("path"));
  }
  // One frame along its path: a dot with its label, eased hop by hop; a dropped frame leaves a ✕.
  function frame(box, st, f, sim) {
    const s = box.querySelector("svg"); if (!s || f.path.length < 2) return;
    const fx = s.querySelector(".st-fx");
    const lines = [];
    for (let i = 1; i < f.path.length; i++) {
      const pk = [f.path[i - 1], f.path[i]].sort().join(" ");
      const li = st.links.findIndex(l => [l.a, l.b].sort().join(" ") === pk);
      const el = li >= 0 && s.querySelector(`.st-link[data-l="${li}"]`); if (el) { el.classList.add("path"); lines.push(el); }
    }
    const g = document.createElementNS(NS, "g");
    g.setAttribute("class", "st-pkt");
    if (f.color) g.style.setProperty("--pkt", f.color);
    const tag = f.pdu && typeof PDU !== "undefined" ? PDU.tagText(f.pdu) : "";   // its key fields, under the dot (pdu.js)
    g.innerHTML = `<circle r="6.5"/>${f.label ? `<text y="-11">${e(f.label)}</text>` : ""}`
      + (tag ? `<g class="st-tag"><rect x="${-tw(tag, 9) / 2}" y="9" width="${tw(tag, 9)}" height="14" rx="3"/><text y="19.5">${e(tag)}</text></g>` : "");
    fx.appendChild(g);
    const t0 = performance.now(), total = (f.path.length - 1) * f.speed;
    const tagEl = g.querySelector(".st-tag"), lblEl = g.querySelector(":scope > text"), vb = STAGE.viewBox(st);
    // a dropped frame stops where its mark will fit (STAGE.dropSpot), clear of the labels, chips and marks
    if (f.drop) {
      const marks = [...(st._marks || []), ...(st._drops || [])];
      f = {...f, stop: STAGE.dropSpot(st, f.path[f.path.length - 2], f.path[f.path.length - 1], f.drop, marks)};
      (st._drops ||= []).push(STAGE.dropBox(f.stop, f.drop));
    }
    // its label (above the dot) and tag (below it) move around the dot to stay off names, chips and marks,
    // inside the drawing, and off the labels and tags of the other frames moving at the same time (#1400)
    const parts = [], els = [];
    if (lblEl) { parts.push({w: textWm(s, f.label, 10, 700), h: 13, by: -14.5}); els.push(lblEl); }
    if (tagEl) { parts.push({w: textWm(s, tag, 9, 500), h: 14, by: 16}); els.push(tagEl); }
    // each hop is planned once, as it starts (STAGE.hopPlan, #308); a part that changes spot (a new hop,
    // or its plan's one change) glides there rather than jumping
    // me.seg: the stretch of the hop the plans cover; me.gen: the frames in flight when it was planned
    // me.boxes: where its label and tag are drawn now, for the frames that set off after it
    const me = {f, t0, total, parts, plans: [], hop: -1, seg: null, gen: -1, boxes: null};
    if (parts.length) { (st._live ||= new Set()).add(me); st._gen = (st._gen || 0) + 1; }
    const done = () => { if (st._live) st._live.delete(me); };
    const cur = parts.map(() => ({at: null, from: null, to: null, t0: 0}));
    const tick = now => {
      if (!g.isConnected) return done();
      const ms = Math.min(total, now - t0), p = STAGE.frameAt(st, f, ms);
      g.setAttribute("transform", `translate(${p.x.toFixed(1)},${p.y.toFixed(1)})`);
      // a new hop is planned as it starts; a frame that sets off while this one is mid-hop has this one plan the
      // rest of its hop again, keeping its spots unless they would cover the newcomer's (#1400)
      if (p.hop !== me.hop || (parts.length && me.gen !== st._gen)) {
        const fresh = p.hop !== me.hop;
        me.hop = p.hop; g.dataset.hop = p.hop; me.gen = st._gen;
        me.seg = {a: fresh ? p.a : {x: p.x, y: p.y}, b: p.b};
        // where the other moving frames' labels and tags will be as this one passes each point of the hop
        const hopT = t0 + p.hop * f.speed;
        const also = (k, sm) => { const at = hopT + STAGE.easeInv(PLACE.progress(p.a, p.b, sm)) * f.speed, out = [];
          for (const o of st._live || []) if (o !== me) out.push(...liveBoxes(st, o, at, vb));
          return out; };
        me.plans = parts.length ? STAGE.hopPlan(me.seg.a, me.seg.b, parts, [...(st._marks || []), ...(st._drops || [])],
          {bounds: vb, also, prefer: fresh ? null : cur.map(c => c.to)}) : [];
      }
      const along = PLACE.progress(me.seg.a, me.seg.b, p), boxes = [];
      // what the frames in flight before this one draw now: the last word on overlaps, where the plans could not
      // foresee them (a frame gliding to a new spot, a plan made before this one set off)
      const older = []; for (const o of st._live || []) { if (o === me) break; if (o.boxes) older.push(...o.boxes); }
      me.plans.forEach((pl, i) => {
        const {o: want, clear} = PLACE.planAt(pl, along), c = cur[i], pt = parts[i];
        if (!c.to || want.dx !== c.to.dx || want.dy !== c.to.dy) { c.from = c.at; c.to = want; c.t0 = now; }
        // kept inside the drawing: near an edge with no spot inside, it slides along instead of being cut
        let o = STAGE.keepIn(p, c.at = PLACE.glide(c.from, c.to, now - c.t0), pt, vb);
        o = STAGE.giveWay(p, o, pt, [...older, ...boxes], vb, c);
        boxes.push(PLACE.box(p.x + o.dx, p.y + o.dy + pt.by, pt.w, pt.h));
        els[i].setAttribute("transform", `translate(${o.dx.toFixed(1)},${o.dy.toFixed(1)})`);
        els[i].style.opacity = clear ? "" : "0.3";   // nowhere clear (a crowded node): fade, so the names show through
      });
      me.boxes = boxes;
      if (!p.done) return requestAnimationFrame(tick);
      if (f.drop) {
        done(); g.remove(); lines.forEach(l => l.classList.remove("path"));
        const x = document.createElementNS(NS, "g");
        x.setAttribute("class", "st-drop"); x.setAttribute("transform", `translate(${p.x.toFixed(1)},${p.y.toFixed(1)})`);
        x.innerHTML = `<circle r="7.5"/><text class="x" y="3.5">✕</text><text class="why" y="-12">${e(f.drop)}</text>`;
        fx.appendChild(x);
        return;
      }
      sim.timers.push(setTimeout(() => { done(); g.remove(); if (!fx.querySelector(".st-pkt")) lines.forEach(l => l.classList.remove("path")); }, 250));
    };
    requestAnimationFrame(tick);
  }

  // A moving frame's label and tag boxes (PLACE boxes) at time `at` (performance.now() ms): where its plan puts
  // them if it is still on the hop it planned, else in their usual places; none once it has left the drawing.
  function liveBoxes(st, o, at, vb) {
    let ms = at - o.t0; if (ms < 0 || ms > o.total + (o.f.drop ? 0 : 250)) return [];   // it stays 250 ms where it arrived
    ms = Math.min(ms, o.total);
    const q = STAGE.frameAt(st, o.f, ms), u = o.seg ? PLACE.progress(o.seg.a, o.seg.b, q) : 0;
    return o.parts.map((pt, i) => {
      const off = STAGE.keepIn(q, q.hop === o.hop && o.plans[i] ? PLACE.planAt(o.plans[i], u).o : {dx: 0, dy: 0}, pt, vb);
      return PLACE.box(q.x + off.dx, q.y + off.dy + pt.by, pt.w, pt.h);
    });
  }

  // The drawing surface sim.js plays a stage card's steps on (in place of the lab topology).
  function surface(card, spec) {
    const box = card.querySelector(".stagebox"), st = STAGE.parse(spec.stage);
    return {
      draw: (sim, state, changed) => drawState(box, st, state, changed),
      frame: (sim, f) => frame(box, st, f, sim),
      clear: () => clearFx(box, st),
      stop: () => { clearFx(box, st); drawState(box, st, SIMSTEPS.stateAt(spec, 0).state, null); },
    };
  }

  // Draw every stage card in `root` at rest (its start state) and wire "Open large".
  function mountAll(root, specs, labId) {
    root.querySelectorAll(".stagecard[data-show]").forEach(card => {
      const spec = specs[+card.dataset.show], box = card.querySelector(".stagebox");
      if (!spec || !box) return;
      const st = STAGE.parse(spec.stage);
      box.innerHTML = svg(st);
      drawState(box, st, SIMSTEPS.stateAt(spec, 0).state, null);
      const big = card.querySelector(".stagebig");
      if (big) {
        if (!labId) big.hidden = true;
        else big.onclick = () => window.open(`/stage.html#${encodeURIComponent(labId)}/${card.dataset.stage}/${encodeURIComponent(spec.title || "")}`,
          `pyite-stage-${labId}-${card.dataset.stage}`);
      }
    });
  }
  return {cardHtml, svg, drawState, surface, mountAll, NOTE};
})();

// A ```show card with a stage, for app.js's Markdown renderer (its own function, so the renderer
// only needs one line). `specs` is SHOW_SPECS after this card was pushed.
function stageCardHtml(spec, i, specs) {
  const k = specs.slice(0, i).filter(s => s && (s.stage || s.scene)).length;   // the Open large window counts both (stage-window.js)
  return STAGEDRAW.cardHtml(spec, i, k);
}
