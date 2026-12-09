// =====================================================================================
// SPF sandbox (WORKBOOK_ICD §6.1 "Engine cards", VISUALIZATION_PLAN A2): a `show` card with
// `engine: spf` computes Dijkstra's shortest-path tree on its own stage, one vertex at a time, and
// lets the learner change a link's cost or fail it and run it again (reading lessons only).
//
// SPF (first half) is pure, no DOM, so it runs under node for the unit tests. It follows RFC 2328
// §16.1 (OSPF) and ISO/IEC 10589 Annex C.2 (IS-IS, the TENT/PATHS form), which agree on everything
// the card shows:
//   - the root is in the tree at cost 0; each vertex added to the tree offers its neighbours to the
//     candidate list at (its cost + the cost of its link out to them);
//   - a cheaper offer replaces the candidate's entry; an equal one adds its next hops (ECMP);
//     a dearer one changes nothing (RFC 2328 §16.1 step 2d; ISO 10589 C.2.4 step 1d);
//   - the cheapest candidate moves into the tree; at equal cost a network (pseudonode) goes before a
//     router "in order to necessarily find all equal-cost paths" (RFC 2328 §16.1 step 3; ISO 10589
//     C.2.4 step 2a prefers pseudonodes the same way); done when the candidate list is empty;
//   - next hops (RFC 2328 §16.1.1): a vertex whose parent is the root, or a network the root is on,
//     gets itself as next hop (a directly attached network gets none: "direct"); anything further
//     inherits its parent's next hops;
//   - a network's links to its routers cost 0 (RFC 2328 A.4.3; a pseudonode's, ISO 10589 / the
//     07-isis lessons); a router's output cost is at least 1 (RFC 2328 Appendix C.3).
// What it leaves out (the card says so in its `simplifies:`): stub networks and prefixes (Phase 2),
// the two-way check (a failed link is down in both directions), areas, the Overload bit.
// =====================================================================================
const SPF = (() => {
  const ST = typeof STAGE !== "undefined" ? STAGE : typeof require !== "undefined" ? require("./stage.js") : null;
  // Highest cost a learner (or an author) may give a link: OSPF's metric is 16 bits (RFC 2328 A.4.2);
  // IS-IS wide metrics are 24 bits, the top value reserved (RFC 5305 §3).
  const MAX = {ospf: 65535, isis: 16777214};
  const WORDS = {
    ospf: {tree: "the SPF tree", cand: "the Candidate List", candShort: "Candidate List", candThe: "The Candidate List", treeShort: "SPF tree", net: "transit network"},
    isis: {tree: "PATHS", cand: "TENT", candShort: "TENT", candThe: "TENT", treeShort: "PATHS", net: "pseudonode"},
  };
  const KEYS = ["title", "text", "engine", "simplifies", "stage", "spf"];
  const SPF_KEYS = ["root", "protocol"];
  const isNet = n => n && n.kind === "switch";
  const byId = (xs, id) => xs.find(x => x.id === id);
  const order = (a, b) => a.localeCompare(b, "en", {numeric: true});

  // A link's costs from its stage label: "10" (both ways), or "10/40" (out of a / out of b). A link to
  // a network takes one number: the router's cost into the network (out of the network is 0).
  function costs(label, aNet, bNet, max) {
    const s = String(label ?? "").trim(), m = /^(\d+)(?:\s*\/\s*(\d+))?$/.exec(s);
    if (!s) return {err: "needs a cost: its label (\"10\", or \"10/40\" for out of a / out of b)"};
    if (!m) return {err: `cost '${s}' is not a number or "a/b"`};
    const x = +m[1], y = m[2] == null ? x : +m[2];
    if (aNet && bNet) return {err: "two networks can't be linked directly (a network's links go to routers)"};
    if ((aNet || bNet) && m[2] != null) return {err: "a link to a network takes one cost (the router's, into the network)"};
    for (const c of aNet || bNet ? [x] : [x, y]) if (c < 1 || c > max) return {err: `cost ${c} is outside 1-${max}`};
    return {ab: aNet ? 0 : x, ba: bNet ? 0 : y, asym: !aNet && !bNet && x !== y};
  }

  // The graph from a card: {nodes: [{id, kind}], links: [{a, b, ab, ba, up}], root, protocol, errors}.
  function fromSpec(spec) {
    const errors = [], o = spec && typeof spec.spf === "object" && spec.spf ? spec.spf : {};
    const protocol = o.protocol == null ? "ospf" : o.protocol;
    if (!MAX[protocol]) errors.push(`spf: protocol '${protocol}' is not one of ${Object.keys(MAX).join(", ")}`);
    const max = MAX[protocol] || MAX.ospf;
    const st = ST.parse(spec && spec.stage);
    errors.push(...st.errors);
    const nodes = st.nodes.map(n => ({id: n.id, kind: n.kind === "switch" ? "switch" : n.kind}));
    for (const n of nodes) if (n.kind === "host") errors.push(`stage node '${n.id}': an SPF stage has routers and networks (kind switch) only`);
    const links = st.links.map((l, i) => {
      const c = costs(l.label, isNet(byId(nodes, l.a)), isNet(byId(nodes, l.b)), max);
      if (c.err) errors.push(`stage link ${i + 1} (${l.a}-${l.b}): ${c.err}`);
      return {a: l.a, b: l.b, ab: c.ab || 0, ba: c.ba || 0, asym: !!c.asym, up: true};
    });
    const root = o.root;
    if (root == null) errors.push("spf: needs root: the router that runs SPF");
    else if (!byId(nodes, String(root))) errors.push(`spf: root '${root}' is not a stage node`);
    else if (isNet(byId(nodes, String(root)))) errors.push(`spf: root '${root}' is a network; SPF runs on a router`);
    return {nodes, links, root: root == null ? null : String(root), protocol: MAX[protocol] ? protocol : "ospf", max, errors};
  }

  // Errors in a card (labctl validate makes the same ones, labctl/pyite/engines.py).
  function cardErrors(spec) {
    if (!spec || typeof spec !== "object") return ["show block must be a YAML mapping"];
    const errs = [];
    if (!spec.title) errs.push("show block needs a title");
    const extra = Object.keys(spec).filter(k => !KEYS.includes(k));
    if (extra.length) errs.push(`an spf card computes its steps: no ${extra.join(", ")} (keys: ${KEYS.join(", ")})`);
    if (!spec.simplifies || typeof spec.simplifies !== "string") errs.push("an engine card says what it simplifies (simplifies: one sentence)");
    if (!spec.spf || typeof spec.spf !== "object" || Array.isArray(spec.spf)) errs.push("spf: must be a mapping with root (and protocol: ospf or isis)");
    else {
      const bad = Object.keys(spec.spf).filter(k => !SPF_KEYS.includes(k));
      if (bad.length) errs.push(`spf: unknown key(s) ${bad.join(", ")}`);
    }
    return errs.concat(fromSpec(spec).errors);
  }

  // Run SPF. Returns {steps, result, unreached}. Each step is one vertex moving into the tree:
  // {add, cost, nh, parents, ties, relax: [{v, via, cost, change, old, nh}], tree: [ids in order],
  //  cands: [{v, cost, nh, parents}] (cheapest first), next} and `result` maps each reached vertex to
  // {cost, nh, parents}. nh [] on a vertex next to the root means "direct" (the root's own network).
  function run(g) {
    const kind = id => (byId(g.nodes, id) || {}).kind, net = id => kind(id) === "switch";
    const tree = new Map(), cand = new Map(), steps = [], root = g.root;
    const out = v => g.links.filter(l => l.up && (l.a === v || l.b === v))
      .map(l => ({w: l.a === v ? l.b : l.a, cost: net(v) ? 0 : l.a === v ? l.ab : l.ba}));
    // RFC 2328 §16.1.1: parent is the root, or a network the root sits on: the vertex itself (a network
    // next to the root: none, it is direct); otherwise the parent's next hops.
    const nexthops = (v, w) => {
      if (v === root) return net(w) ? [] : [w];
      if (net(v) && tree.get(v).parents.includes(root)) return net(w) ? [] : [w];
      return [...tree.get(v).nh];
    };
    const uniq = xs => [...new Set(xs)].sort(order);
    const cheapest = () => [...cand.entries()].map(([v, c]) => ({v, ...c}))
      .sort((x, y) => x.cost - y.cost || (net(y.v) - net(x.v)) || order(x.v, y.v));
    let add = {v: root, cost: 0, nh: [], parents: []}, ties = [];
    while (add) {
      tree.set(add.v, {cost: add.cost, nh: add.nh, parents: add.parents});
      cand.delete(add.v);
      const relax = [];
      for (const {w, cost} of out(add.v)) {
        if (tree.has(w)) continue;
        const d = add.cost + cost, nh = nexthops(add.v, w), c = cand.get(w);
        if (!c) { cand.set(w, {cost: d, nh: uniq(nh), parents: [add.v]}); relax.push({v: w, via: add.v, cost: d, change: "new", nh: uniq(nh)}); }
        else if (d < c.cost) { relax.push({v: w, via: add.v, cost: d, change: "cheaper", old: c.cost, oldNh: c.nh, nh: uniq(nh)}); cand.set(w, {cost: d, nh: uniq(nh), parents: [add.v]}); }
        else if (d === c.cost) {
          const merged = uniq([...c.nh, ...nh]);
          relax.push({v: w, via: add.v, cost: d, change: "tie", oldNh: c.nh, oldParents: c.parents, nh: merged, added: merged.filter(x => !c.nh.includes(x))});
          cand.set(w, {cost: d, nh: merged, parents: [...c.parents, add.v]});
        } else relax.push({v: w, via: add.v, cost: d, change: "worse", old: c.cost});
      }
      const list = cheapest(), next = list[0] || null;
      steps.push({add: add.v, cost: add.cost, nh: add.nh, parents: add.parents, ties, net: net(add.v), relax,
        tree: [...tree.keys()], cands: list, next: next ? next.v : null});
      if (!next) break;
      ties = list.filter(c => c.v !== next.v && c.cost === next.cost).map(c => c.v);
      add = next;
    }
    const result = {};
    for (const [v, t] of tree) result[v] = {cost: t.cost, nh: t.nh, parents: t.parents};
    const unreached = g.nodes.map(n => n.id).filter(id => !tree.has(id)).sort(order);
    return {steps, result, unreached};
  }

  // Next hops as the card writes them.
  const nhText = (nh, v, root) => v === root ? "—" : nh.length ? nh.join(", ") : "direct";
  const list = xs => xs.length <= 1 ? xs.join("") : `${xs.slice(0, -1).join(", ")} and ${xs[xs.length - 1]}`;

  // One step in plain words. `words` is WORDS[protocol].
  function caption(step, g, words, isLast, unreached) {
    const W = words || WORDS.ospf, root = g.root, net = id => (byId(g.nodes, id) || {}).kind === "switch";
    const name = v => net(v) ? `${v} (a ${W.net})` : v;
    const s = [];
    if (step.add === root) s.push(`${root} puts itself in ${W.tree} at cost 0.`);
    else {
      let t = `${name(step.add)} is the cheapest candidate, so it moves into ${W.tree} at cost ${step.cost}`;
      t += step.nh.length ? `, next hop${step.nh.length > 1 ? "s" : ""} ${list(step.nh)}` : ", directly attached";
      if (step.nh.length > 1) t += ` (${step.nh.length === 2 ? "two" : step.nh.length} equal-cost paths: ECMP)`;
      s.push(t + ".");
      if (step.ties.length) {
        const why = net(step.add) && step.ties.some(v => !net(v)) ? `a ${W.net} goes before a router at the same cost, so no equal-cost path is missed`
          : "either can go first; the result is the same";
        s.push(`${list(step.ties)} ${step.ties.length > 1 ? "also cost" : "also costs"} ${step.cost}: ${why}.`);
      }
    }
    const fresh = step.relax.filter(r => r.change === "new");
    if (step.net && step.relax.length) s.push(`A ${W.net}'s links out to its routers cost 0.`);
    if (fresh.length) s.push(`Its links add ${list(fresh.map(r => r.via === root ? `${r.v} (cost ${r.cost})` : `${r.v} (${r.cost} through ${r.via})`))} to ${W.cand}.`);
    for (const r of step.relax) {
      if (r.change === "cheaper") s.push(`${r.v} gets cheaper: ${r.cost} through ${r.via}, down from ${r.old}.`);
      if (r.change === "tie") s.push(r.added.length
        ? `${r.v} is also ${r.cost} through ${r.via}, the same as through ${list(r.oldParents)}, so it keeps ${r.nh.length === 2 ? "both" : "all"} next hops (${list(r.nh)}): Equal-Cost Multi-Path (ECMP).`
        : `${r.v} is also ${r.cost} through ${r.via}; that path uses the same next hop (${list(r.nh)}), so nothing new.`);
      if (r.change === "worse") s.push(`Through ${r.via}, ${r.v} would cost ${r.cost}, more than its ${r.old}: no change.`);
    }
    if (!step.relax.length && step.add !== root) s.push("Its links lead only to vertices already in the tree.");
    if (isLast) {
      s.push(`${W.candThe} is empty: SPF is done.`);
      if (unreached && unreached.length) s.push(`${list(unreached)} ${unreached.length > 1 ? "were" : "was"} never reached.`);
    }
    return s.join(" ");
  }

  // What changed between two results (the learner's edit against the card as written):
  // [{v, before: {cost, nh} | null, after: {cost, nh} | null}] for vertices whose cost or next hops differ.
  function diff(a, b) {
    const ids = [...new Set([...Object.keys(a), ...Object.keys(b)])].sort(order), out = [];
    for (const v of ids) {
      const x = a[v] || null, y = b[v] || null;
      if (x && y && x.cost === y.cost && x.nh.join() === y.nh.join()) continue;
      out.push({v, before: x && {cost: x.cost, nh: x.nh}, after: y && {cost: y.cost, nh: y.nh}});
    }
    return out;
  }

  // The stage the card draws: symmetric costs as link labels; asymmetric links lose their label and
  // get a chip at each end with that end's outbound cost (start ports, drawn by stage.js).
  function drawStage(spec, g) {
    const nodes = spec.stage.nodes, ports = {}, links = g.links.map(l => {
      const lab = l.asym ? null : String(byId(g.nodes, l.a).kind === "switch" ? l.ba : l.ab);
      if (l.asym) { ports[`${l.a}:${l.b}`] = {text: `out ${l.ab}`, tone: "muted"}; ports[`${l.b}:${l.a}`] = {text: `out ${l.ba}`, tone: "muted"}; }
      return lab == null ? {a: l.a, b: l.b} : {a: l.a, b: l.b, label: lab};
    });
    return {stage: {nodes, links}, ports};
  }

  return {MAX, WORDS, KEYS, costs, fromSpec, cardErrors, run, caption, diff, nhText, drawStage};
})();
if (typeof module !== "undefined") module.exports = SPF;

// ---------------------------------------------------------------- the card (browser only)
const SPFCARD = typeof window === "undefined" ? null : (() => {
  const e = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  const NS = "http://www.w3.org/2000/svg";

  function html(spec, i, k) {
    const errs = SPF.cardErrors(spec);
    if (errs.length) return `<div class="engcard err"><div class="t">▶ ${e(spec.title || "SPF")}</div>
      <div class="muted">spf card error: ${e(errs[0])}${errs.length > 1 ? ` (and ${errs.length - 1} more)` : ""}</div></div>`;
    return `<div class="engcard spfcard" data-show="${i}" data-stage="${k}" data-engine="spf"><div class="t">▶ ${e(spec.title)}</div>
      ${spec.text ? `<div class="muted">${e(spec.text)}</div>` : ""}
      <div class="enggrid"><div class="stagebox" role="img" aria-label="${e(spec.title)}"></div><div class="engside"></div></div>
      <div class="stagenote"><b>Simulated, not real packets:</b> computed in your browser. ${e(spec.simplifies)}</div>
      <div class="simbar engbar"></div>
      <div class="simcap"></div>
      <div class="engedit" hidden></div>
      <div class="engdiff" hidden></div></div>`;
  }

  // One card's state: the graph as written (g0), the learner's copy (g), the run and the step shown.
  function mount(card, spec, labId) {
    const box = card.querySelector(".stagebox"), side = card.querySelector(".engside"), bar = card.querySelector(".engbar");
    const cap = card.querySelector(".simcap"), edit = card.querySelector(".engedit"), dif = card.querySelector(".engdiff");
    const g0 = SPF.fromSpec(spec), words = SPF.WORDS[g0.protocol];
    const clone = g => ({...g, links: g.links.map(l => ({...l}))});
    const s = {g: clone(g0), k: 0, base: SPF.run(g0)};
    s.run = s.base;
    let st = null;   // the parsed stage being drawn

    function draw() {
      const d = SPF.drawStage(spec, s.g);
      st = STAGE.parse(d.stage);
      box.innerHTML = STAGEDRAW.svg(st);
      busy = null;
      const down = {};
      s.g.links.forEach(l => { if (!l.up) down[`${l.a}:${l.b}`] = "down"; });
      STAGEDRAW.drawState(box, st, {ports: d.ports, links: down}, null);
      const svg = box.querySelector("svg");
      // wide, invisible lines over each link: click one to change its cost or fail it
      const hit = document.createElementNS(NS, "g");
      hit.setAttribute("class", "eng-hit");
      hit.innerHTML = st.links.map((l, i) => {
        const p = st.nodes.find(n => n.id === l.a), q = st.nodes.find(n => n.id === l.b);
        return `<line data-l="${i}" x1="${p.x}" y1="${p.y}" x2="${q.x}" y2="${q.y}"><title>${e(l.a)}–${e(l.b)}: click to change its cost or fail it</title></line>`;
      }).join("");
      svg.querySelector(".st-nodes").before(hit);
      hit.querySelectorAll("line").forEach(x => x.onclick = () => openEdit(+x.dataset.l));
      // link labels sit in the links layer, in link order (only links with a label have one)
      let j = 0;
      st.links.forEach((l, i) => { if (!l.label) return; const lb = svg.querySelectorAll(".st-llabel")[j++]; if (lb) lb.onclick = () => openEdit(i); });
      s.g.links.forEach((l, i) => {
        const o = g0.links[i], el = svg.querySelector(`.st-link[data-l="${i}"]`);
        if (el && (o.ab !== l.ab || o.ba !== l.ba || o.up !== l.up)) el.classList.add("edited");
      });
    }

    // Where a node's cost badge goes: the first corner (upper right first) clear of the drawn chips, link
    // labels, node captions and links. Boxes are read from the drawing itself, once per draw().
    let busy = null;
    function badgeAt(nd, w) {
      const svg = box.querySelector("svg");
      if (!busy) {
        busy = [...svg.querySelectorAll(".st-chip rect, .st-llabel rect, .st-under")].map(el => { const b = el.getBBox(); return {x: b.x, y: b.y, w: b.width, h: b.height}; });
        busy.segs = st.links.map(l => [st.nodes.find(n => n.id === l.a), st.nodes.find(n => n.id === l.b)]);
      }
      const near = (b, [p, q]) => {   // does a link pass through the box (sampled along it)?
        for (let t = 0; t <= 1; t += 0.02) { const x = p.x + (q.x - p.x) * t, y = p.y + (q.y - p.y) * t; if (x > b.x - 1 && x < b.x + b.w + 1 && y > b.y - 1 && y < b.y + b.h + 1) return true; }
        return false;
      };
      const spots = [[13, -26], [-13 - w, -26], [13, 11], [-13 - w, 11], [20, -7.5], [-20 - w, -7.5], [-w / 2, -40], [-w / 2, 24]];
      let best = null, least = Infinity;
      for (const [dx, dy] of spots) {
        const b = {x: nd.x + dx, y: nd.y + dy, w, h: 15};
        const cost = busy.filter(o => STAGE.hit(b, o)).length * 10 + busy.segs.filter(sg => near(b, sg)).length;
        if (cost === 0) return b;
        if (cost < least) { least = cost; best = b; }
      }
      return best;
    }

    // Tree and candidate marks, cost badges, the tables and the caption for step k.
    function show() {
      const steps = s.run.steps, n = steps.length, k = Math.max(0, Math.min(n - 1, s.k)), step = steps[k];
      s.k = k;
      const svg = box.querySelector("svg"); if (!svg) return;
      const linkOf = (a, b) => s.g.links.findIndex(l => (l.a === a && l.b === b) || (l.a === b && l.b === a));
      svg.querySelectorAll(".st-link").forEach(l => l.classList.remove("tree", "cand", "next"));
      svg.querySelectorAll(".st-node").forEach(nd => nd.classList.remove("in-tree", "cand", "just", "next"));
      const inTree = new Set(step.tree), parentsOf = {};
      for (const st2 of steps.slice(0, k + 1)) parentsOf[st2.add] = st2.parents;
      for (const v of step.tree) for (const p of parentsOf[v] || []) { const el = svg.querySelector(`.st-link[data-l="${linkOf(p, v)}"]`); if (el) el.classList.add("tree"); }
      for (const c of step.cands) for (const p of c.parents) {
        const el = svg.querySelector(`.st-link[data-l="${linkOf(p, c.v)}"]`); if (el) el.classList.add(c.v === step.next ? "next" : "cand");
      }
      svg.querySelectorAll(".st-node").forEach(nd => {
        const id = nd.dataset.n;
        if (inTree.has(id)) nd.classList.add("in-tree");
        else if (step.cands.some(c => c.v === id)) nd.classList.add(id === step.next ? "next" : "cand");
        if (id === step.add) nd.classList.add("just");
      });
      // cost badges beside each node: in the tree (final) or candidate (tentative)
      const fx = svg.querySelector(".st-fx");
      fx.innerHTML = st.nodes.map(nd => {
        const t = inTree.has(nd.id) ? steps.find(x => x.add === nd.id) : null;
        const c = step.cands.find(x => x.v === nd.id);
        const cost = t ? t.cost : c ? c.cost : null; if (cost == null) return "";
        const txt = String(cost), w = txt.length * 6.6 + 10, {x, y} = badgeAt(nd, w);
        return `<g class="eng-badge ${t ? "tree" : "cand"}"><rect x="${x}" y="${y}" width="${w}" height="15" rx="7.5"/><text x="${x + w / 2}" y="${y + 11}">${e(txt)}</text></g>`;
      }).join("");
      const root = s.g.root, nh = (x, v) => SPF.nhText(x, v, root);
      const treeRows = step.tree.map(v => { const t = steps.find(x => x.add === v); return `<tr class="${v === step.add ? "chg" : ""}"><td>${e(v)}</td><td>${t.cost}</td><td>${e(nh(t.nh, v))}</td></tr>`; }).join("");
      const candRows = step.cands.map(c => `<tr class="${step.relax.some(r => r.v === c.v && r.change !== "worse") ? "chg" : ""}"><td>${e(c.v)}</td><td>${c.cost}</td><td>${e(nh(c.nh, c.v))}</td><td class="eng-mark">${c.v === step.next ? "← cheapest" : ""}</td></tr>`).join("");
      const seen = new Set([...step.tree, ...step.cands.map(c => c.v)]), unseen = s.g.nodes.map(x => x.id).filter(id => !seen.has(id));
      side.innerHTML = `<div class="simtab"><div class="muted">In ${e(words.treeShort)}</div><table class="hops"><tr><th>vertex</th><th>cost</th><th>next hop</th></tr>${treeRows}</table></div>
        <div class="simtab"><div class="muted">${e(words.candShort)}</div><table class="hops"><tr><th>vertex</th><th>cost</th><th>next hop</th><th></th></tr>${candRows || `<tr><td colspan="4" class="muted">(empty)</td></tr>`}</table></div>
        ${unseen.length ? `<div class="muted eng-unseen">${k === n - 1 ? "Never reached" : "Not seen yet"}: ${e(unseen.join(", "))}</div>` : ""}
        <div class="eng-key"><span class="k tree"></span>in ${e(words.treeShort)} <span class="k cand"></span>candidate <span class="k next"></span>cheapest next</div>`;
      bar.innerHTML = `<button data-eng="first" aria-label="Back to the start" data-tip ${k === 0 ? "disabled" : ""}>|◀</button>
        <button data-eng="prev" aria-label="Previous step" data-tip ${k === 0 ? "disabled" : ""}>◀</button>
        <button data-eng="next" aria-label="Next step" data-tip ${k >= n - 1 ? "disabled" : ""}>▶</button>
        <button data-eng="last" aria-label="Jump to the finished tree" data-tip ${k >= n - 1 ? "disabled" : ""}>▶|</button>
        <span class="simpos">step ${k + 1} of ${n}</span>
        <button data-eng="reset" title="Put every link back as the lesson wrote it" ${edited() ? "" : "disabled"}>⟲ Reset</button>
        ${labId ? `<button class="stagebig" title="Open this card in its own large window">⛶ Open large</button>` : ""}
        <span class="muted eng-hint">Click a link to change its cost or fail it.</span>`;
      bar.querySelectorAll("[data-eng]").forEach(b => b.onclick = () => {
        const a = b.dataset.eng;
        if (a === "reset") { s.g = clone(g0); rerun(); return; }
        s.k = a === "first" ? 0 : a === "prev" ? k - 1 : a === "next" ? k + 1 : n - 1;
        show();
      });
      const big = bar.querySelector(".stagebig");
      if (big) big.onclick = () => window.open(`/stage.html#${encodeURIComponent(labId)}/${card.dataset.stage}/${encodeURIComponent(spec.title || "")}`, `pyite-stage-${labId}-${card.dataset.stage}`);
      cap.textContent = SPF.caption(step, s.g, words, k === n - 1, s.run.unreached);
    }

    const edited = () => s.g.links.some((l, i) => l.ab !== g0.links[i].ab || l.ba !== g0.links[i].ba || l.up !== g0.links[i].up);
    function rerun() {
      s.run = SPF.run(s.g); s.k = 0; edit.hidden = true;
      draw(); show();
      if (!edited()) { dif.hidden = true; dif.innerHTML = ""; return; }
      const ch = SPF.diff(s.base.result, s.run.result), root = s.g.root;
      const fmt = x => x ? `${x.cost} via ${SPF.nhText(x.nh, "", root)}` : "not reached";
      const what = s.g.links.map((l, i) => {
        const o = g0.links[i], ab = `${l.a}–${l.b}`;
        if (o.up && !l.up) return `${ab} failed`;
        const parts = [];
        if (!o.up && l.up) parts.push(`${ab} back up`);
        if (o.ab !== l.ab || o.ba !== l.ba) parts.push(l.asym || o.asym ? `${ab} cost out of ${l.a} ${l.ab}, out of ${l.b} ${l.ba}` : `${ab} cost ${o.ab} → ${l.ab}`);
        return parts.join(", ");
      }).filter(Boolean);
      dif.hidden = false;
      dif.innerHTML = `<div><b>Your change:</b> ${e(what.join("; "))}. <b>What changed in ${e(root)}'s results</b> (against the lesson's costs):</div>`
        + (ch.length ? `<table class="hops"><tr><th>vertex</th><th>before</th><th>now</th></tr>${ch.map(c => `<tr><td>${e(c.v)}</td><td>${e(fmt(c.before))}</td><td>${e(fmt(c.after))}</td></tr>`).join("")}</table>`
          : `<div class="muted">Nothing: every vertex keeps its cost and next hops.</div>`);
    }

    // The edit panel for link i: its cost (or one per direction) and up/failed.
    function openEdit(i) {
      const l = s.g.links[i], net = id => (s.g.nodes.find(n => n.id === id) || {}).kind === "switch";
      const aNet = net(l.a), bNet = net(l.b), max = s.g.max;
      const field = (who, v) => `<label>cost out of <b>${e(who)}</b> <input type="number" min="1" max="${max}" step="1" value="${v}" data-c="${who === l.a ? "ab" : "ba"}"></label>`;
      const fields = aNet ? field(l.b, l.ba) : bNet ? field(l.a, l.ab) : field(l.a, l.ab) + field(l.b, l.ba);
      edit.hidden = false;
      edit.innerHTML = `<b>Link ${e(l.a)}–${e(l.b)}</b> ${fields}
        <label><input type="checkbox" data-c="down" ${l.up ? "" : "checked"}> failed</label>
        <button data-c="apply" class="primary">Run SPF again</button><button data-c="cancel">Cancel</button><span class="eng-err"></span>`;
      if (!aNet && !bNet) edit.insertAdjacentHTML("beforeend", `<div class="muted">${s.g.protocol === "isis" ? "Each end advertises its own outbound metric (TLV 22)" : "Each end advertises its own output cost in its Router-LSA"}: set both to change the link both ways.</div>`);
      const inp = edit.querySelector("input[type=number]"); if (inp) inp.focus();
      edit.querySelector('[data-c="cancel"]').onclick = () => { edit.hidden = true; };
      edit.querySelector('[data-c="apply"]').onclick = () => {
        const vals = {};
        for (const x of edit.querySelectorAll("input[type=number]")) {
          const v = Number(x.value);
          if (!Number.isInteger(v) || v < 1 || v > max) { edit.querySelector(".eng-err").textContent = `A cost is a whole number from 1 to ${max}.`; return; }
          vals[x.dataset.c] = v;
        }
        if ("ab" in vals) l.ab = vals.ab;
        if ("ba" in vals) l.ba = vals.ba;
        if (aNet) l.ab = 0; if (bNet) l.ba = 0;
        l.asym = !aNet && !bNet && l.ab !== l.ba;
        l.up = !edit.querySelector('[data-c="down"]').checked;
        rerun();
      };
    }

    draw(); show();
  }

  return {html, mount};
})();
if (typeof ENGINE_CARDS !== "undefined" && SPFCARD) ENGINE_CARDS.spf = SPFCARD;
