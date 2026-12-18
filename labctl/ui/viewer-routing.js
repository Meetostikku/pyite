// viewer-routing.js: the viewer's Routing tab (docs/VISUALIZATION_PLAN.md C1 and C2; layout decided by the
// user, 2026-12-13: a viewer tab with the drawing on the map, a step-through as well as the final tree,
// one router's waterfall plus "everyone's choice", off in troubleshooting labs).
//
//   SPF tree: one router's real link-state database (GET /api/labs/<id>/spf, labctl/pyite/routing.py) run
//   through the same SPF engine as the reading lessons' sandbox (spf.js), drawn on the map, stepped
//   vertex by vertex, and checked against the router's own routes to each router's loopback.
//   BGP best path: one router's paths for one prefix (GET /api/labs/<id>/bgp) as the best-path engine's
//   waterfall (bestpath.js), with FRR's own winner and reason; on the map an arrow to each path's
//   neighbor, and with "Everyone's choice" each BGP router's best path as an arrow to the neighbor it
//   came from.
//
// ROUTING (first half) is pure, no DOM, so it runs under node for the unit tests (labctl/tests/test_routing.py).
"use strict";
const ROUTING = (() => {
  const SP = typeof SPF !== "undefined" ? SPF : require("./spf.js");
  const BP = typeof BESTPATH !== "undefined" ? BESTPATH : require("./bestpath.js");
  const order = (a, b) => String(a).localeCompare(String(b), "en", {numeric: true});

  // The engine's graph from the server's: networks (OSPF transit networks, IS-IS pseudonodes) are its
  // "switch" vertices, whose links out cost 0.
  function graph(d) {
    const net = id => (d.nodes.find(n => n.id === id) || {}).kind === "switch";
    return {nodes: d.nodes.map(n => ({id: n.id, kind: n.kind === "switch" ? "switch" : "router"})),
      links: d.links.map(l => ({a: l.a, b: l.b, ab: l.ab, ba: l.ba, asym: !net(l.a) && !net(l.b) && l.ab !== l.ba, up: true, lab: l.lab || []})),
      root: d.root, protocol: d.proto, max: SP.MAX[d.proto] || SP.MAX.ospf};
  }
  function tree(d) { const g = graph(d); return {g, run: SP.run(g)}; }

  // One row per vertex SPF reached, in the order it reached them, with the router's own route beside it:
  // check.state is match, differs, missing (no route of this protocol) or none (nothing to compare).
  function rows(d, t) {
    const res = t.run.result, P = d.proto === "isis" ? "IS-IS" : "OSPF";
    return t.run.steps.map(s => s.add).map(v => {
      const r = res[v], kind = (d.nodes.find(n => n.id === v) || {}).kind;
      const c = (d.checks || {})[v];
      let check = {state: "none", text: ""};
      if (c && c.missing) check = {state: "missing", text: `no ${P} route for ${c.prefix} (another source may win, e.g. connected or static)`};
      else if (c) {
        const want = r.cost + (c.stub || 0), wantNh = (r.nh.length ? r.nh : ["direct"]).slice().sort(order), got = (c.nh || []).slice().sort(order);
        const same = c.metric === want && wantNh.join() === got.join();
        check = {state: same ? "match" : "differs", prefix: c.prefix, want, wantNh, metric: c.metric, nh: got,
          text: same ? `${c.prefix}: ${c.metric} via ${got.join(", ")}` : `routing table: ${c.prefix} ${c.metric} via ${got.join(", ") || "—"}; SPF gives ${want} via ${wantNh.join(", ")}`};
      }
      return {v, kind, cost: r.cost, nh: r.nh, parents: r.parents, check};
    });
  }

  // A signature of the graph: when it changes the tree is redrawn and the learner told.
  const sig = d => JSON.stringify([d.root, d.sel, d.links.map(l => [l.a, l.b, l.ab, l.ba]).sort()]);

  // The waterfall on live paths: valid ones only (FRR doesn't consider the rest), FRR's options.
  function waterfall(d) {
    const o = d.options || {}, none = d.reason !== "Older Path";
    const valid = d.paths.filter(p => p.valid).map(p => none ? {...p, oldest: null} : p);
    // rule 9a: the path the router had already selected stays; FRR's reason says whether it did ("Older Path")
    const res = BP.run(valid, {compare_routerid: !!o.compare_routerid, always_compare_med: !!o.always_compare_med,
      none_selected: none});
    const w = res.winner == null ? null : valid[res.winner];
    return {res, valid, invalid: d.paths.filter(p => !p.valid), agree: !!w && w.name === d.best};
  }

  return {graph, tree, rows, sig, waterfall};
})();
if (typeof module !== "undefined") module.exports = ROUTING;

// ---------------------------------------------------------------- the tab (browser only)
if (typeof window !== "undefined" && typeof EXT !== "undefined") (() => {
  const RT = {protos: null, mode: "spf", proto: null, root: null, sel: null, data: null, err: "", t: null, k: null,
    sig: null, changed: false, poll: null, busy: false,
    bgp: {node: null, prefix: "", prefixes: [], data: null, err: "", all: false, every: null, busy: false}};
  const LID = () => encodeURIComponent(LAB_ID);
  const running = () => !!((V.startup && V.startup.running) || (V.lab && V.lab.running));
  const P = p => p === "isis" ? "IS-IS" : p === "ospf" ? "OSPF" : "BGP";
  const key = k => "pyite-viewer-routing:" + LAB_ID + ":" + k;
  const on = () => V.tab === "routing";

  EXT.boot.push(async () => {
    if (V.lab.troubleshooting) return;   // decided (user, 2026-12-13): off in troubleshooting labs
    const f = V.lab.features || {};
    if (!(f.ospf || f.isis || f.bgp)) return;
    try { RT.protos = (await api(`/labs/${LID()}/routing`)).protocols || {}; } catch { return; }
    const igp = ["ospf", "isis"].filter(p => (RT.protos[p] || []).length);
    if (!igp.length && !(RT.protos.bgp || []).length) return;
    RT.proto = store.get(key("proto"), igp[0]) ; if (!igp.includes(RT.proto)) RT.proto = igp[0] || null;
    RT.mode = store.get(key("mode"), igp.length ? "spf" : "bgp"); if (RT.mode === "spf" && !igp.length) RT.mode = "bgp"; if (RT.mode === "bgp" && !(RT.protos.bgp || []).length) RT.mode = "spf";
    RT.root = store.get(key("root"), "");
    RT.bgp.node = store.get(key("bgpnode"), ""); RT.bgp.prefix = store.get(key("prefix"), "");
    EXT.side.routing = {title: "Routing", locked: () => !running(), html, wire};
    renderTabs();
    document.addEventListener("visibilitychange", () => { if (!document.hidden && on()) refresh(); });
  });

  // ---------------------------------------------------------------- data
  const roots = () => RT.protos[RT.proto] || [];
  async function loadSpf(quiet) {
    if (!RT.proto || RT.busy) return;
    if (!roots().includes(RT.root)) RT.root = roots()[0];
    RT.busy = true;
    let same = false;
    try {
      const d = await api(`/labs/${LID()}/spf?proto=${RT.proto}&node=${encodeURIComponent(RT.root)}${RT.sel ? `&sel=${encodeURIComponent(RT.sel)}` : ""}`);
      const s = ROUTING.sig(d);
      if (RT.sig != null && s !== RT.sig && RT.data && RT.data.root === d.root && RT.data.sel === d.sel) RT.changed = true;   // stays until the learner steps
      if (s !== RT.sig) RT.k = null;   // a new graph: back to the finished tree
      same = quiet && RT.data && s === RT.sig && JSON.stringify(d.checks) === JSON.stringify(RT.data.checks) && !RT.err;
      RT.sig = s; RT.data = d; RT.sel = d.sel; RT.err = ""; RT.t = ROUTING.tree(d);
    } catch (e) { RT.err = e.message; if (!quiet) RT.data = null; }
    finally { RT.busy = false; }
    if (on() && RT.mode === "spf" && !same) { body(quiet); drawLayer(); }   // redraw only what changed
  }
  async function loadBgp(quiet) {
    const B = RT.bgp, nodes = RT.protos.bgp || [];
    if (!nodes.includes(B.node)) B.node = nodes[0];
    if (!B.node) return;
    B.busy = true;
    const before = JSON.stringify([B.data && {...B.data, t: 0}, B.every && {...B.every, t: 0}, B.err, B.prefixes.length]);
    try {
      if (!B.prefixes.length || B.prefixesOf !== B.node) { B.prefixes = (await api(`/labs/${LID()}/bgp?node=${encodeURIComponent(B.node)}`)).prefixes || []; B.prefixesOf = B.node; }
      if (!B.prefix && B.prefixes.length) B.prefix = B.prefixes[0];
      if (B.prefix) {
        B.data = await api(`/labs/${LID()}/bgp?node=${encodeURIComponent(B.node)}&prefix=${encodeURIComponent(B.prefix)}`);
        B.every = B.all ? await api(`/labs/${LID()}/bgp?all=1&prefix=${encodeURIComponent(B.prefix)}`) : null;
      }
      B.err = "";
    } catch (e) { B.err = e.message; B.data = null; }
    finally { B.busy = false; }
    const after = JSON.stringify([B.data && {...B.data, t: 0}, B.every && {...B.every, t: 0}, B.err, B.prefixes.length]);
    if (on() && RT.mode === "bgp" && (after !== before || !quiet)) { body(quiet); drawLayer(); }
  }
  function refresh() { if (!running()) return; if (RT.mode === "spf") loadSpf(true); else loadBgp(true); }
  function startPoll() {
    clearInterval(RT.poll);
    RT.poll = setInterval(() => { if (!on()) { clearInterval(RT.poll); RT.poll = null; drawLayer(); return; } if (!document.hidden) refresh(); }, 4000);
  }

  // ---------------------------------------------------------------- the sidebar
  function html() {
    const igp = ["ospf", "isis"].filter(p => (RT.protos[p] || []).length), bgp = (RT.protos.bgp || []).length;
    const modes = [igp.length && `<button data-rm="spf" class="${RT.mode === "spf" ? "on" : ""}">SPF tree</button>`,
      bgp && `<button data-rm="bgp" class="${RT.mode === "bgp" ? "on" : ""}">BGP best path</button>`].filter(Boolean).join("");
    return `<div class="rtab"><div class="rt-modes">${modes}</div><div id="rtBody"></div></div>`;
  }
  function wire(B) {
    B.querySelectorAll("[data-rm]").forEach(b => b.onclick = () => { RT.mode = b.dataset.rm; store.set(key("mode"), RT.mode); renderSide(); });
    body();
    if (RT.mode === "spf") { if (!RT.data) loadSpf(); } else if (!RT.bgp.data) loadBgp();
    startPoll();
    drawLayer();
    requestAnimationFrame(() => fit());   // the sidebar is wider on this tab
  }
  function body(auto) {
    const el = $("#rtBody"); if (!el) return;
    // never redraw under the learner's hands: an automatic refresh waits while a picker or the prefix field has focus
    const f = document.activeElement;
    if (auto && el.contains(f) && (f.tagName === "SELECT" || (f.tagName === "INPUT" && f.type !== "checkbox"))) return;
    if (!running()) { el.innerHTML = `<div class="muted">Start the lab: this tab reads the routers' own state.</div>`; return; }
    if (RT.mode === "spf") spfBody(el); else bgpBody(el);
  }

  const sel = (id, opts, cur, label) => `<label class="rt-f">${label} <select id="${id}">${opts.map(o => { const [v, t] = Array.isArray(o) ? o : [o, o];
    return `<option value="${esc(v)}" ${v === cur ? "selected" : ""}>${esc(t)}</option>`; }).join("")}</select></label>`;

  function spfBody(el) {
    const d = RT.data, igp = ["ospf", "isis"].filter(p => (RT.protos[p] || []).length);
    const words = SPF.WORDS[RT.proto] || SPF.WORDS.ospf;
    let h = `<div class="rt-pick">${igp.length > 1 ? sel("rtProto", igp.map(p => [p, P(p)]), RT.proto, "") : ""}
      ${sel("rtRoot", roots(), RT.root || roots()[0], "Rooted at")}
      ${d && d.choices && d.choices.length > 1 ? sel("rtSel", d.choices.map(c => [c.key, c.label]), d.sel, "") : d && d.choices && d.choices[0] ? `<span class="muted">${esc(d.choices[0].label)}</span>` : ""}</div>`;
    if (RT.err && !d) { el.innerHTML = h + `<div class="rt-err">${esc(RT.err)}</div>`; wirePick(el); return; }
    if (!d) { el.innerHTML = h + `<div class="muted">Reading ${esc(RT.root || "")}'s database…</div>`; wirePick(el); return; }
    const t = RT.t, steps = t.run.steps, n = steps.length, last = n - 1, k = RT.k == null ? last : Math.max(0, Math.min(last, RT.k)), step = steps[k];
    const rows = ROUTING.rows(d, t), rowOf = Object.fromEntries(rows.map(r => [r.v, r]));
    const nh = (x, v) => SPF.nhText(x, v, d.root);
    const mark = r => r.check.state === "match" ? `<span class="rt-ok" title="${esc(r.check.text)}">✓ ${esc(r.check.prefix)}</span>`
      : r.check.state === "differs" ? `<span class="rt-diff">${esc(r.check.text)}</span>`
      : r.check.state === "missing" ? `<span class="muted">${esc(r.check.text)}</span>` : "";
    const name = v => (d.nodes.find(x => x.id === v) || {}).kind === "switch" ? `<span title="a ${esc(words.net)}">◇ ${esc(v)}</span>` : esc(v);
    const inTree = step.tree.map(v => `<tr class="${v === step.add && k < last ? "chg" : ""}"><td>${name(v)}</td><td>${rowOf[v].cost}</td><td>${esc(nh(rowOf[v].nh, v))}</td>${k === last ? `<td>${mark(rowOf[v])}</td>` : ""}</tr>`).join("");
    const cands = k < last ? `<div class="muted">${esc(words.candShort)}</div><table class="hops"><tr><th>vertex</th><th>cost</th><th>next hop</th><th></th></tr>
      ${step.cands.map(c => `<tr><td>${name(c.v)}</td><td>${c.cost}</td><td>${esc(nh(c.nh, c.v))}</td><td class="eng-mark">${c.v === step.next ? "← cheapest" : ""}</td></tr>`).join("") || `<tr><td colspan="4" class="muted">(empty)</td></tr>`}</table>` : "";
    const diffs = rows.filter(r => r.check.state === "differs").length, matched = rows.filter(r => r.check.state === "match").length;
    const summary = k === last ? `<div class="rt-sum">${matched ? `<span class="rt-ok">✓</span> ${matched} route${matched === 1 ? "" : "s"} in ${esc(d.root)}'s routing table match${matched === 1 ? "es" : ""} this tree${diffs ? `; ${diffs} differ${diffs === 1 ? "s" : ""}` : ""}.` : diffs ? `${diffs} route${diffs === 1 ? "" : "s"} differ.` : ""}</div>` : "";
    h += `${RT.changed ? `<div class="rt-changed">The database changed: the tree was computed again.</div>` : ""}
      <div class="simbar engbar rt-bar"><button data-rk="first" aria-label="Back to the start" data-tip ${k === 0 ? "disabled" : ""}>|◀</button>
        <button data-rk="prev" aria-label="Previous step" data-tip ${k === 0 ? "disabled" : ""}>◀</button>
        <button data-rk="next" aria-label="Next step" data-tip ${k >= last ? "disabled" : ""}>▶</button>
        <button data-rk="last" aria-label="The finished tree" data-tip ${k >= last ? "disabled" : ""}>▶|</button>
        <span class="simpos">${k === last ? `finished tree · ${n} steps` : `step ${k + 1} of ${n}`}</span></div>
      <div class="simcap">${esc(SPF.caption(step, t.g, words, k === last, t.run.unreached))}</div>
      ${summary}
      <div class="muted">In ${esc(words.treeShort)}</div>
      <table class="hops"><tr><th>vertex</th><th>cost</th><th>next hop</th>${k === last ? `<th>${esc(d.root)}'s route for its loopback</th>` : ""}</tr>${inTree}</table>
      ${cands}
      ${t.run.unreached.length && k === last ? `<div class="muted">Never reached: ${esc(t.run.unreached.join(", "))}</div>` : ""}
      ${(d.notes || []).map(x => `<div class="rt-note">${esc(x)}</div>`).join("")}
      <div class="eng-key"><span class="k tree"></span>in ${esc(words.treeShort)} <span class="k cand"></span>candidate <span class="k next"></span>cheapest next</div>
      <div class="stagenote rt-about"><b>Live, from ${esc(d.root)}'s own database</b> (${d.src.map(c => `<code>${esc(c)}</code>`).join(", ")}), run through the same SPF engine as the lessons' sandbox, in your browser.
        It leaves out inter-area and external routes, and compares only each router's loopback. Pull a cable (click a link on the map) and the tree is computed again.</div>`;
    el.innerHTML = h;
    wirePick(el);
    el.querySelectorAll("[data-rk]").forEach(b => b.onclick = () => {
      const a = b.dataset.rk; RT.k = a === "first" ? 0 : a === "prev" ? k - 1 : a === "next" ? k + 1 : null;
      RT.changed = false; body(); drawLayer();
    });
  }
  function wirePick(el) {
    const p = el.querySelector("#rtProto"), r = el.querySelector("#rtRoot"), s = el.querySelector("#rtSel");
    const again = () => { RT.data = null; RT.sig = null; RT.k = null; RT.changed = false; body(); drawLayer(); loadSpf(); };
    if (p) p.onchange = () => { RT.proto = p.value; RT.sel = null; store.set(key("proto"), RT.proto); again(); };
    if (r) r.onchange = () => { RT.root = r.value; store.set(key("root"), RT.root); again(); };
    if (s) s.onchange = () => { RT.sel = s.value; again(); };
  }

  function bgpBody(el) {
    const B = RT.bgp, nodes = RT.protos.bgp || [];
    let h = `<div class="rt-pick">${sel("rtBgpNode", nodes, B.node || nodes[0], "Router")}
      <label class="rt-f">Prefix <input id="rtPfx" list="rtPfxList" value="${esc(B.prefix)}" placeholder="198.51.100.0/24" size="18"></label>
      <datalist id="rtPfxList">${B.prefixes.map(p => `<option value="${esc(p)}">`).join("")}</datalist></div>
      <label class="rt-f rt-all"><input type="checkbox" id="rtAll" ${B.all ? "checked" : ""}> Everyone's choice <span class="muted">(each BGP router's best path on the map)</span></label>`;
    if (B.err) h += `<div class="rt-err">${esc(B.err)}</div>`;
    const d = B.data;
    if (!d && !B.err) h += `<div class="muted">${B.busy ? "Reading…" : B.prefixes.length ? "" : `${esc(B.node || "")} holds no BGP prefixes yet.`}</div>`;
    if (d) {
      if (!d.paths.length) h += `<div class="muted">${esc(d.node)} has no path for ${esc(d.prefix)}.</div>`;
      else {
        const w = ROUTING.waterfall(d), res = w.res, last = res.rows.findIndex(r => r.decided || r.note === "not given on this card");
        const L = w.valid.length === 1 ? res.rows.length - 1 : last < 0 ? res.rows.length - 1 : last;
        const cell = (row, i) => {
          if (!row.reached || !row.before.includes(i)) return `<td class="later">${row.before.includes(i) || !row.reached ? esc(row.values[i]) : "·"}</td>`;
          if (one) return `<td>${esc(row.values[i])}</td>`;
          const cls = row.out.includes(i) ? "lost" : row.decided ? "kept" : "";
          return `<td class="${cls}">${esc(row.values[i])}${row.out.includes(i) ? " ✕" : row.decided && i === res.winner ? " ✓" : ""}</td>`;
        };
        const one = w.valid.length === 1;
        const verdict = row => one || !row.reached ? "<td></td>" : row.decided ? `<td class="verdict decides">decides</td>` : row.out.length ? `<td class="verdict">${esc(row.out.map(i => res.paths[i].name).join(", "))} out</td>` : `<td class="verdict muted">${row.applied ? "tie" : "—"}</td>`;
        const winner = res.winner == null ? null : w.valid[res.winner], by = res.rows.find(r => r.decided);
        const frr = d.paths.find(p => p.best);
        h += `<div class="bpcard rt-bp"><div class="muted bphead">${d.paths.length} path${d.paths.length === 1 ? "" : "s"} for <b>${esc(d.prefix)}</b> on <b>${esc(d.node)}</b></div>
          <table class="bp"><tr><th>#</th><th>rule</th>${w.valid.map(p => `<th class="path">${esc(p.name)}<div class="muted">${esc(({ebgp: "eBGP", ibgp: "iBGP", local: "local"})[p.peer])}${p.nexthop && p.peer !== "local" ? ` · next hop ${esc(p.nexthop)}` : ""}</div></th>`).join("")}<th></th></tr>
          ${res.rows.slice(0, L + 1).map(row => `<tr title="${esc(row.how)}"><td class="n">${esc(row.n)}</td><td>${esc(row.name)}</td>${w.valid.map((_, i) => cell(row, i)).join("")}${verdict(row)}</tr>`).join("")}</table>
          <div class="bpwin">${w.valid.length === 1 ? `Only one valid path: ${esc(w.valid[0].name)} is best.` : winner ? `Best: <b>${esc(winner.name)}</b>, decided at rule ${esc(by.n)}, ${esc(by.name)}.` : `The waterfall stops at rule ${esc(res.rows[L].n)}: it can't compare what's next.`}</div>
          <div class="rt-frr">${frr ? `Router's own answer: best <b>${esc(frr.name)}</b>, reason “${esc(frr.reason || "")}”${frr.multipath || d.paths.some(p => p.multipath) ? `; also installed (multipath): ${esc(d.paths.filter(p => p.multipath && !p.best).map(p => p.name).join(", "))}` : ""}.` : "The router has no best path."}
            ${frr && winner && !w.agree ? ` <span class="rt-diff">PYITE's waterfall picked ${esc(winner.name)}; the router's answer is what forwards. See what the waterfall leaves out below.</span>` : ""}</div>
          ${w.invalid.length ? `<div class="muted">Not considered (not valid, or its next hop is unreachable): ${esc(w.invalid.map(p => p.name).join(", "))}</div>` : ""}
          ${(d.options.unsupported || []).length ? `<div class="rt-note">${esc(d.node)} has ${esc(d.options.unsupported.join(", "))}, which this waterfall doesn't model.</div>` : ""}
          ${d.options.compare_routerid && (res.rows.find(r => r.key === "oldest") || {}).reached ? `<div class="muted">${esc(d.node)} has <code>bgp bestpath compare-routerid</code>: rule 9a (oldest eBGP path) is skipped.</div>` : ""}
          <div class="stagenote"><b>Live, from ${esc(d.node)}'s own table</b> (<code>${esc(d.src)}</code>), laid out in FRR's order by the same engine as the lessons' waterfall. It applies each rule to all paths at once (FRR compares two at a time) and takes rule 9a's "oldest" from the router's own reason (FRR keeps the path it had already selected, if it had one).</div></div>`;
      }
    }
    if (B.all && B.every) {
      const rs = Object.entries(B.every.routers);
      h += `<div class="muted">Everyone's choice for ${esc(B.every.prefix)}</div><table class="hops"><tr><th>router</th><th>best path's neighbor</th><th>reason</th></tr>
        ${rs.map(([n, r]) => `<tr><td>${esc(n)}</td><td>${r.none ? `<span class="muted">no path</span>` : r.peer === "local" ? "originates it" : `${esc(r.from_node || r.via)} (${r.peer === "ibgp" ? "iBGP" : "eBGP"})`}${r.multipath && r.multipath.length ? ` + ${esc(r.multipath.join(", "))}` : ""}</td><td>${esc(r.reason || "")}</td></tr>`).join("")}</table>`;
    }
    el.innerHTML = h;
    const n = el.querySelector("#rtBgpNode"), p = el.querySelector("#rtPfx"), a = el.querySelector("#rtAll");
    n.onchange = () => { B.node = n.value; B.data = null; B.prefixes = []; store.set(key("bgpnode"), B.node); body(); loadBgp(); };
    p.onchange = () => { B.prefix = p.value.trim(); store.set(key("prefix"), B.prefix); B.data = null; body(); loadBgp(); };
    a.onchange = () => { B.all = a.checked; B.every = null; loadBgp(); };
  }

  // ---------------------------------------------------------------- the map
  const linkEnds = id => { const l = V.links.find(x => x.id === id); return l ? [anchorOf(l.a).pt, anchorOf(l.b).pt] : null; };
  function pointOf(d, v) {
    const n = d.nodes.find(x => x.id === v); if (!n) return null;
    if (n.kind !== "switch") return n.node && V.nodes[n.node] ? anchorOf(n.node).pt : V.nodes[v] ? anchorOf(v).pt : null;
    if (n.at && V.nodes[n.at]) return anchorOf(n.at).pt;
    if (n.on_link) {   // on its link: the midpoint, slid along the link when another router sits there
      const e = linkEnds(n.on_link);
      if (e) {
        const at = t => [e[0][0] + (e[1][0] - e[0][0]) * t, e[0][1] + (e[1][1] - e[0][1]) * t];
        const clear = p => Object.values(V.nodes).every(x => !x.pos || Math.hypot(x.pos[0] - p[0], x.pos[1] - p[1]) > 40);
        return [0.5, 0.35, 0.65, 0.25, 0.75].map(at).find(clear) || at(0.5);
      }
    }
    const pts = (n.members || []).map(m => V.nodes[m] && anchorOf(m).pt).filter(Boolean);
    return pts.length ? [pts.reduce((s, p) => s + p[0], 0) / pts.length, pts.reduce((s, p) => s + p[1], 0) / pts.length] : null;
  }
  function layer(W) {
    let g = $("#vRoutingG", W);
    if (!g) {   // under the routers, over the links
      g = el("g", {id: "vRoutingG"});
      const nodesG = [...W.children].find(c => c.querySelector(":scope > .nd"));
      W.insertBefore(g, nodesG || null);
    }
    g.innerHTML = "";
    document.body.classList.toggle("vrouting", on() && running());
    if (!on()) return;
    if (RT.mode === "spf" && RT.data && RT.t) drawSpf(g);
    if (RT.mode === "bgp") drawBgp(g);
  }
  EXT.map.push(layer);
  function drawLayer() { const W = $("#vWorld"); if (W) layer(W); }

  function drawSpf(g) {
    const d = RT.data, steps = RT.t.run.steps, last = steps.length - 1, k = RT.k == null ? last : Math.max(0, Math.min(last, RT.k)), step = steps[k];
    const parents = {};
    for (const s of steps.slice(0, k + 1)) parents[s.add] = s.parents;
    const inTree = new Set(step.tree), cand = new Map(step.cands.map(c => [c.v, c]));
    const cls = (a, b) => (inTree.has(b) && (parents[b] || []).includes(a)) || (inTree.has(a) && (parents[a] || []).includes(b)) ? "tree"
      : (cand.has(b) && cand.get(b).parents.includes(a)) ? (b === step.next ? "next" : "cand")
      : (cand.has(a) && cand.get(a).parents.includes(b)) ? (a === step.next ? "next" : "cand") : "unused";
    for (const l of d.links) {
      const p = pointOf(d, l.a), q = pointOf(d, l.b); if (!p || !q) continue;
      const c = cls(l.a, l.b);
      el("line", {class: `rt-lk ${c}`, x1: p[0], y1: p[1], x2: q[0], y2: q[1]}, g);
      // the cost out of each end, a third of the way along (a network's side costs 0 and isn't shown)
      const lab = (pt, other, cost) => { const x = pt[0] + (other[0] - pt[0]) * 0.28, y = pt[1] + (other[1] - pt[1]) * 0.28;
        const t = el("text", {class: `rt-cost ${c}`, x, y: y + 4, "text-anchor": "middle"}, g); t.textContent = cost; };
      const net = id => (d.nodes.find(x => x.id === id) || {}).kind === "switch";
      if (!net(l.a)) lab(p, q, l.ab);
      if (!net(l.b)) lab(q, p, l.ba);
    }
    for (const n of d.nodes) {
      let p = pointOf(d, n.id); if (!p) continue;
      if (n.kind === "switch") {
        const G = el("g", {class: `rt-net ${inTree.has(n.id) ? "tree" : cand.has(n.id) ? "cand" : ""}`}, g);
        if (n.at && V.nodes[n.at]) {   // at a switch: beside its icon (the layer is under the nodes), tied to it
          const q = p; p = [q[0] - 24, q[1] + 24];
          el("line", {class: "rt-tie", x1: q[0], y1: q[1], x2: p[0], y2: p[1]}, G);
        }
        el("rect", {x: p[0] - 7, y: p[1] - 7, width: 14, height: 14, transform: `rotate(45 ${p[0]} ${p[1]})`}, G);
        el("title", {}, G).textContent = `${n.id}: a ${(SPF.WORDS[d.proto] || SPF.WORDS.ospf).net}${n.members ? ` of ${n.members.join(", ")}` : ""}`;
      }
      const tr = steps.find(s => s.add === n.id && inTree.has(n.id)), c = cand.get(n.id);
      const cost = tr ? tr.cost : c ? c.cost : null;
      if (cost == null) continue;
      const txt = String(cost), w = txt.length * 7 + 12, x = p[0] + 12, y = p[1] - 28;
      const G = el("g", {class: `rt-badge ${tr ? "tree" : c && n.id === step.next ? "next" : "cand"} ${n.id === d.root ? "root" : ""}`}, g);
      el("rect", {x, y, width: w, height: 16, rx: 8}, G);
      const t = el("text", {x: x + w / 2, y: y + 12, "text-anchor": "middle"}, G); t.textContent = txt;
    }
    const rp = pointOf(d, d.root);
    if (rp) { const G = el("g", {class: "rt-root"}, g); el("circle", {cx: rp[0], cy: rp[1], r: 17}, G); }
  }

  // an arrow from a router toward a neighbor: solid for the best path, dashed for the others
  function arrow(g, a, b, cls, label) {
    if (!V.nodes[a] || !V.nodes[b]) return;
    const p = anchorOf(a).pt, q = anchorOf(b).pt, dx = q[0] - p[0], dy = q[1] - p[1], L = Math.hypot(dx, dy); if (L < 30) return;
    const ux = dx / L, uy = dy / L, s = [p[0] + ux * 16, p[1] + uy * 16], e = [q[0] - ux * 18, q[1] - uy * 18];
    // bend a little, so a dashed iBGP arrow doesn't hide the link under it
    const m = [(s[0] + e[0]) / 2 - uy * 14, (s[1] + e[1]) / 2 + ux * 14];
    el("path", {class: `rt-arrow ${cls}`, d: `M${s[0]},${s[1]} Q${m[0]},${m[1]} ${e[0]},${e[1]}`, "marker-end": `url(#rtHead-${cls.split(" ")[0]})`}, g);
    if (label) { const t = el("text", {class: `rt-alabel ${cls}`, x: m[0], y: m[1] - 4, "text-anchor": "middle"}, g); t.textContent = label; }
  }
  function drawBgp(g) {
    const defs = el("defs", {}, g);
    for (const c of ["best", "other", "every"]) {
      const mk = el("marker", {id: `rtHead-${c}`, viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 7, markerHeight: 7, orient: "auto-start-reverse"}, defs);
      el("path", {d: "M0,0 L10,5 L0,10 z", class: `rt-head ${c}`}, mk);
    }
    const B = RT.bgp;
    if (B.all && B.every) {
      for (const [n, r] of Object.entries(B.every.routers)) {
        if (r.none) continue;
        if (r.peer === "local") { if (V.nodes[n]) { const p = anchorOf(n).pt; el("circle", {class: "rt-origin", cx: p[0], cy: p[1], r: 18}, g); } continue; }
        if (r.from_node) arrow(g, n, r.from_node, "every", "");
      }
      return;
    }
    const d = B.data; if (!d) return;
    for (const p of d.paths) {
      if (p.peer === "local") { if (V.nodes[d.node]) { const q = anchorOf(d.node).pt; el("circle", {class: "rt-origin", cx: q[0], cy: q[1], r: 18}, g); } continue; }
      if (p.from_node) arrow(g, d.node, p.from_node, p.best ? "best" : "other", p.best ? "best" : p.valid ? "" : "not valid");
    }
  }
})();
