// =====================================================================================
// BGP best-path waterfall (WORKBOOK_ICD §6.1 "Engine cards", VISUALIZATION_PLAN A3): a `show` card with
// `engine: bestpath` lists a router's paths for one prefix and runs the decision process rule by rule,
// each rule removing the paths it finds worse, until one is left; the learner sees which rule decided
// and can change an attribute ("what if") and see another rule decide (reading lessons only).
//
// BESTPATH (first half) is pure, no DOM, so it runs under node for the unit tests. The rules and their
// order are FRR's (FRR 10.4 docs, bgp.rst "Route Selection"; bgpd/bgp_route.c bgp_path_info_cmp()),
// numbered as the 08-bgp lessons number them (0 Weight ... 9 tie-breakers):
//   0 Weight, higher (32768 on locally originated routes, 0 on received ones: BGP_ATTR_DEFAULT_WEIGHT)
//   1 LOCAL_PREF, higher (default 100)
//   2 locally originated over received
//   3 AS_PATH, shorter (an AS_SET counts as one)
//   4 ORIGIN, IGP < EGP < incomplete
//   5 MED, lower, compared only between paths whose AS_PATH starts with the same AS, or between paths
//     with no AS at all (internal), unless `bgp always-compare-med`; a missing MED is 0
//   6 eBGP over iBGP
//   7 IGP cost to the NEXT_HOP, lower (a card that leaves it out stops here if it's reached)
//   (8 multipath is not a tie-breaker: paths still tied here may also be installed with maximum-paths)
//   9a both eBGP: the path already selected (the oldest) stays, unless `bgp bestpath compare-routerid`
//   9b Router ID, lower (the ORIGINATOR_ID when a reflector set one)
//   9c CLUSTER_LIST, shorter
//   9d peer address, lower: FRR 10.4's code (sockunion_cmp: the higher address loses); its docs say
//      "higher", the code decides
// FRR compares paths two at a time in arrival order; this engine applies each rule to all remaining
// paths at once. The two agree except for MED across different neighbour ASes, where pairwise order
// can change the winner (what `bgp deterministic-med` fixes); the card's simplifies line says so.
// =====================================================================================
const BESTPATH = (() => {
  const ORIGINS = ["igp", "egp", "incomplete"];
  const PEERS = ["ebgp", "ibgp", "local"];
  const PATH_KEYS = ["name", "via", "peer", "weight", "local_pref", "as_path", "origin", "med", "igp_cost",
    "oldest", "router_id", "originator_id", "cluster_list", "peer_address"];
  const OPT_KEYS = ["router", "prefix", "paths", "what_if", "always_compare_med", "compare_routerid"];
  const KEYS = ["title", "text", "engine", "simplifies", "bestpath"];
  const WHAT_IF = ["weight", "local_pref", "as_path", "origin", "med", "igp_cost", "peer"];
  const LABEL = {weight: "Weight", local_pref: "LOCAL_PREF", as_path: "AS_PATH", origin: "ORIGIN", med: "MED",
    igp_cost: "IGP cost", peer: "session type"};
  // FRR's own name for each reason (bgp_path_selection_reason2str, bgp_route.c), as `show bgp` prints it
  const RULES = [
    {key: "weight", n: "0", name: "Weight", how: "higher wins", frr: "Weight"},
    {key: "local_pref", n: "1", name: "LOCAL_PREF", how: "higher wins", frr: "Local Pref"},
    {key: "local", n: "2", name: "Locally originated", how: "a route this router originates wins", frr: "Local Route"},
    {key: "as_path", n: "3", name: "AS_PATH length", how: "shorter wins", frr: "AS Path"},
    {key: "origin", n: "4", name: "ORIGIN", how: "IGP, then EGP, then incomplete", frr: "Origin"},
    {key: "med", n: "5", name: "MED", how: "lower wins, between paths from the same neighbor AS", frr: "MED"},
    {key: "peer", n: "6", name: "eBGP over iBGP", how: "a path learned over eBGP wins", frr: "Peer Type"},
    {key: "igp_cost", n: "7", name: "IGP cost to NEXT_HOP", how: "lower wins", frr: "IGP Metric"},
    {key: "oldest", n: "9a", name: "Oldest eBGP path", how: "when all are eBGP, the one already selected stays", frr: "Older Path"},
    {key: "router_id", n: "9b", name: "Router ID", how: "lower wins (ORIGINATOR_ID if reflected)", frr: "Router ID"},
    {key: "cluster_list", n: "9c", name: "CLUSTER_LIST length", how: "shorter wins", frr: "Cluster length"},
    {key: "peer_address", n: "9d", name: "Peer address", how: "lower wins", frr: "Neighbor IP"},
  ];
  const IPV4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;
  const ip = s => { const m = IPV4.exec(String(s ?? "")); return m && m.slice(1).every(x => +x <= 255) ? m.slice(1).reduce((a, x) => a * 256 + +x, 0) : null; };
  const int = v => typeof v === "number" && Number.isInteger(v) && v >= 0;

  // AS_PATH "65200 65300" or with a set "65200 {65301 65302}": {asns, length, first} (a set counts as 1).
  function asPath(s) {
    const str = String(s ?? "").trim(), out = {asns: [], length: 0, first: null, error: null};
    if (!str) return out;
    const toks = str.match(/\{[^}]*\}|[^\s{}]+/g) || [];
    for (const t of toks) {
      const set = t.startsWith("{"), nums = (set ? t.slice(1, -1).trim().split(/[\s,]+/) : [t]).filter(Boolean);
      if (!nums.length || nums.some(n => !/^\d+$/.test(n) || +n < 1 || +n > 4294967295)) { out.error = `AS_PATH '${str}' has '${t}', not an AS number (1-4294967295) or a {set}`; return out; }
      out.asns.push(set ? `{${nums.join(" ")}}` : nums[0]);
      out.length += 1;
    }
    out.first = toks[0] && !toks[0].startsWith("{") ? toks[0] : null;
    return out;
  }

  // A path with FRR's defaults filled in.
  function norm(p) {
    const peer = p.peer || "ebgp";
    return {name: String(p.name ?? ""), via: p.via == null ? "" : String(p.via), peer,
      weight: p.weight ?? (peer === "local" ? 32768 : 0), local_pref: p.local_pref ?? 100,
      as_path: String(p.as_path ?? ""), origin: p.origin ?? "igp", med: p.med ?? null, igp_cost: p.igp_cost ?? null,
      oldest: p.oldest ?? null, router_id: p.router_id ?? null, originator_id: p.originator_id ?? null,
      cluster_list: p.cluster_list ?? 0, peer_address: p.peer_address ?? null};
  }

  function cardErrors(spec) {
    if (!spec || typeof spec !== "object") return ["show block must be a YAML mapping"];
    const errs = [];
    if (!spec.title) errs.push("show block needs a title");
    const extra = Object.keys(spec).filter(k => !KEYS.includes(k));
    if (extra.length) errs.push(`a bestpath card computes its steps: no ${extra.join(", ")} (keys: ${KEYS.join(", ")})`);
    if (!spec.simplifies || typeof spec.simplifies !== "string") errs.push("an engine card says what it simplifies (simplifies: one sentence)");
    const o = spec.bestpath;
    if (!o || typeof o !== "object" || Array.isArray(o)) return errs.concat(["bestpath: must be a mapping with router, prefix and paths"]);
    const bad = Object.keys(o).filter(k => !OPT_KEYS.includes(k));
    if (bad.length) errs.push(`bestpath: unknown key(s) ${bad.join(", ")}`);
    for (const k of ["router", "prefix"]) if (!o[k] || typeof o[k] !== "string") errs.push(`bestpath: needs ${k}`);
    for (const k of ["always_compare_med", "compare_routerid"]) if (o[k] != null && typeof o[k] !== "boolean") errs.push(`bestpath: ${k} is true or false`);
    if (o.what_if != null && (!Array.isArray(o.what_if) || o.what_if.some(w => !WHAT_IF.includes(w))))
      errs.push(`bestpath: what_if lists attributes from ${WHAT_IF.join(", ")}`);
    const paths = o.paths;
    if (!Array.isArray(paths) || paths.length < 2 || paths.length > 4) return errs.concat(["bestpath: paths is a list of 2-4 paths"]);
    const names = new Set(), addrs = new Set();
    paths.forEach((p, i) => {
      const w = `bestpath path ${i + 1}`;
      if (!p || typeof p !== "object" || Array.isArray(p)) { errs.push(`${w}: must be a mapping`); return; }
      const extraP = Object.keys(p).filter(k => !PATH_KEYS.includes(k));
      if (extraP.length) errs.push(`${w}: unknown key(s) ${extraP.join(", ")}`);
      const name = String(p.name ?? "");
      if (!name || name.length > 12) errs.push(`${w}: needs a name (12 characters at most)`);
      else if (names.has(name)) errs.push(`${w}: name '${name}' is used twice`);
      names.add(name);
      if (p.via != null && String(p.via).length > 16) errs.push(`${w}: via is over 16 characters`);
      const peer = p.peer ?? "ebgp";
      if (!PEERS.includes(peer)) errs.push(`${w}: peer '${peer}' is not one of ${PEERS.join(", ")}`);
      for (const k of ["weight", "local_pref", "med", "igp_cost", "cluster_list"]) if (p[k] != null && !(int(p[k]) && p[k] <= 4294967295)) errs.push(`${w}: ${k} is a whole number 0-4294967295`);
      if (p.weight != null && p.weight > 65535) errs.push(`${w}: weight is 0-65535`);
      if (p.origin != null && !ORIGINS.includes(p.origin)) errs.push(`${w}: origin '${p.origin}' is not one of ${ORIGINS.join(", ")}`);
      if (p.oldest != null && typeof p.oldest !== "boolean") errs.push(`${w}: oldest is true or false`);
      const ap = asPath(p.as_path);
      if (ap.error) errs.push(`${w}: ${ap.error}`);
      if (peer === "ebgp" && !ap.length) errs.push(`${w}: an eBGP path's AS_PATH starts with the neighbor's AS`);
      for (const k of ["router_id", "peer_address"]) if (p[k] != null && ip(p[k]) == null) errs.push(`${w}: ${k} is an IPv4 address`);
      if (p.peer_address != null) { if (addrs.has(String(p.peer_address))) errs.push(`${w}: peer_address ${p.peer_address} is used twice (one path per peer)`); addrs.add(String(p.peer_address)); }
      if (p.originator_id != null && ip(p.originator_id) == null) errs.push(`${w}: originator_id is an IPv4 address`);
    });
    if (paths.filter(p => p && p.peer === "local").length > 1) errs.push("bestpath: at most one locally originated path");
    if (paths.filter(p => p && p.oldest).length > 1) errs.push("bestpath: at most one path is the oldest");
    if (!errs.length) {   // as written, one path must win: give router IDs (and peer addresses) when they decide
      const r = run(paths, {always_compare_med: !!o.always_compare_med, compare_routerid: !!o.compare_routerid});
      const stop = r.rows.find(x => x.note === "not given on this card");
      if (r.winner == null) errs.push(`bestpath: the paths tie down to rule ${stop ? `${stop.n} (${stop.name}); ${stop.key === "oldest" ? "mark the path selected first with oldest: true" : `give every path ${stop.key}`}` : "9d; they need different peer addresses"}`);
    }
    return errs;
  }

  // Each rule's value for one path: what the card shows and what it compares (lower is better).
  const ORIGIN_TXT = {igp: "IGP", egp: "EGP", incomplete: "incomplete"};
  const PEER_TXT = {ebgp: "eBGP", ibgp: "iBGP", local: "local"};
  function value(key, p) {
    switch (key) {
      case "weight": return {show: String(p.weight), cmp: -p.weight};
      case "local_pref": return {show: String(p.local_pref), cmp: -p.local_pref};
      case "local": return {show: p.peer === "local" ? "originated here" : "received", cmp: p.peer === "local" ? 0 : 1};
      case "as_path": { const a = asPath(p.as_path); return {show: a.length ? `${a.asns.join(" ")} (${a.length})` : "empty (0)", cmp: a.length}; }
      case "origin": return {show: ORIGIN_TXT[p.origin], cmp: ORIGINS.indexOf(p.origin)};
      case "med": return {show: p.med == null ? "none (0)" : String(p.med), cmp: p.med ?? 0};
      case "peer": return {show: PEER_TXT[p.peer], cmp: p.peer === "ebgp" ? 0 : 1};
      case "igp_cost": return {show: p.igp_cost == null ? "—" : String(p.igp_cost), cmp: p.igp_cost};
      case "oldest": return {show: p.peer !== "ebgp" || p.oldest == null ? "—" : p.oldest ? "selected first" : "newer", cmp: p.oldest ? 0 : 1};
      case "router_id": { const id = p.originator_id || p.router_id || (p.peer === "local" ? "0.0.0.0" : null); return {show: id == null ? "—" : p.originator_id ? `${id} (ORIGINATOR_ID)` : id, cmp: id == null ? null : ip(id)}; }
      case "cluster_list": return {show: String(p.cluster_list), cmp: p.cluster_list};
      case "peer_address": return {show: p.peer_address || "—", cmp: p.peer_address ? ip(p.peer_address) : p.peer === "local" ? Infinity : null};
    }
    return {show: "", cmp: 0};
  }

  // Run the decision process. Returns {paths (normalised), rows, winner, decidedBy}. A row:
  // {key, n, name, how, values: [show], applied, kept: [i], out: [i], decided, note, groups}.
  // `kept` and `out` are indexes into paths, among the paths still in at that rule.
  function run(input, opts = {}) {
    const paths = input.map(norm);
    let alive = paths.map((_, i) => i), winner = null, decidedBy = null, stopped = false;
    const rows = [];
    for (const r of RULES) {
      const values = paths.map(p => value(r.key, p));
      const row = {key: r.key, n: r.n, name: r.name, how: r.how, frr: r.frr, values: values.map(v => v.show), before: [...alive], applied: true, kept: [...alive], out: [], decided: false, note: ""};
      if (winner != null || stopped) { row.applied = false; row.reached = false; rows.push(row); continue; }
      row.reached = true;
      let keep = alive;
      if (r.key === "med") {
        const firstAs = i => asPath(paths[i].as_path).first || (asPath(paths[i].as_path).length ? "?" : "internal");
        const groups = {};
        for (const i of alive) (groups[opts.always_compare_med ? "all" : firstAs(i)] ||= []).push(i);
        const compared = Object.entries(groups).filter(([, g]) => g.length > 1);
        row.groups = compared.map(([as, g]) => ({as, paths: g}));
        if (!compared.length) { row.applied = false; row.note = opts.always_compare_med ? "" : "no two paths from the same neighbor AS: not compared"; }
        keep = alive.filter(i => { const g = Object.values(groups).find(x => x.includes(i)); const m = Math.min(...g.map(j => values[j].cmp)); return values[i].cmp === m; });
      } else if (r.key === "oldest") {
        const ebgp = alive.every(i => paths[i].peer === "ebgp"), old = alive.filter(i => paths[i].oldest);
        if (opts.compare_routerid) { row.applied = false; row.note = "skipped: bgp bestpath compare-routerid"; }
        // FRR applies it only when one of the paths is already the selected one (bgp_path_info_cmp checks
        // BGP_PATH_SELECTED); paths that arrived together have none, and the router goes on to the router ID
        else if (opts.none_selected && ebgp) { row.applied = false; row.note = "no path was selected before (they arrived together), so the router goes on"; }
        else if (!ebgp) { row.applied = false; row.note = "applies only when every path left is eBGP"; }
        else if (old.length !== 1) { row.applied = false; row.note = "not given on this card"; stopped = true; }
        else keep = old;
      } else if (alive.some(i => values[i].cmp == null)) {
        row.applied = false; row.note = "not given on this card"; stopped = true;
      } else {
        const m = Math.min(...alive.map(i => values[i].cmp));
        keep = alive.filter(i => values[i].cmp === m);
      }
      row.kept = keep; row.out = alive.filter(i => !keep.includes(i));
      alive = keep;
      if (alive.length === 1) { winner = alive[0]; decidedBy = r.key; row.decided = true; }
      rows.push(row);
    }
    return {paths, rows, winner, decidedBy, tied: winner == null ? alive : []};   // tied: the card lacks the IDs to go on
  }

  const list = xs => xs.length <= 1 ? xs.join("") : `${xs.slice(0, -1).join(", ")} and ${xs[xs.length - 1]}`;
  // One rule in plain words: what it compares, what each path has, who is out, whether it decided.
  function caption(res, k) {
    const row = res.rows[k], P = i => res.paths[i].name, s = [`Rule ${row.n}, ${row.name}: ${row.how}.`];
    if (!row.reached) return res.winner == null ? `Rule ${row.n}, ${row.name}: not reached.` : `Rule ${row.n}, ${row.name}: not reached; rule ${res.rows.find(r => r.decided).n} already decided.`;
    if (row.note === "not given on this card") return `Rule ${row.n}, ${row.name}: ${row.how}. This card doesn't give the paths' ${({igp_cost: "IGP costs", oldest: "arrival order (oldest: true on the path selected first)", router_id: "router IDs", peer_address: "peer addresses"})[row.key]}, so it stops here with ${list(row.before.map(P))} still tied.`;
    const shown = row.before.map(i => `${P(i)} has ${row.values[i]}`);
    if (row.key === "med" && row.groups) {
      if (!row.groups.length) s.push(`${list(shown)}, but ${row.note}.`);
      else s.push(`${list(shown)}. ` + row.groups.map(g => g.as === "all" ? "always-compare-med is on, so all are compared." : g.as === "internal" ? `${list(g.paths.map(P))} have no AS in their AS_PATH, so they are compared.` : `${list(g.paths.map(P))} both start with AS ${g.as}, so their MEDs are compared.`).join(" "));
    } else if (row.key === "oldest" && !row.applied) s.push(`${row.note[0].toUpperCase()}${row.note.slice(1)}.`);
    else s.push(`${list(shown)}.`);
    if (row.out.length) s.push(`${list(row.out.map(P))} ${row.out.length > 1 ? "are" : "is"} out.`);
    else if (row.applied) s.push(row.before.length > 2 ? "All tie, so on to the next rule." : "A tie, so on to the next rule.");
    else s.push("On to the next rule.");
    if (row.decided) s.push(`Only ${P(res.winner)} is left: it is the best path, decided by ${row.name} (FRR shows the reason as "${row.frr}").`);
    return s.join(" ");
  }

  return {RULES, WHAT_IF, LABEL, ORIGINS, PEERS, asPath, norm, cardErrors, run, caption, value};
})();
if (typeof module !== "undefined") module.exports = BESTPATH;

// ---------------------------------------------------------------- the card (browser only)
const BPCARD = typeof window === "undefined" ? null : (() => {
  const e = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));

  function html(spec, i) {
    const errs = BESTPATH.cardErrors(spec);
    if (errs.length) return `<div class="engcard err"><div class="t">▶ ${e(spec.title || "Best path")}</div>
      <div class="muted">bestpath card error: ${e(errs[0])}${errs.length > 1 ? ` (and ${errs.length - 1} more)` : ""}</div></div>`;
    const o = spec.bestpath;
    return `<div class="engcard bpcard" data-show="${i}" data-engine="bestpath"><div class="t">▶ ${e(spec.title)}</div>
      ${spec.text ? `<div class="muted">${e(spec.text)}</div>` : ""}
      <div class="muted bphead">Best path for <b>${e(o.prefix)}</b> on <b>${e(o.router)}</b></div>
      <div class="bptable"></div>
      <div class="bpwin"></div>
      <div class="stagenote"><b>Simulated:</b> computed in your browser, in FRR's order. ${e(spec.simplifies)}</div>
      <div class="simbar engbar"></div>
      <div class="simcap"></div>
      <div class="bpwhat"></div></div>`;
  }

  function mount(card, spec) {
    const o = spec.bestpath, opts = {always_compare_med: !!o.always_compare_med, compare_routerid: !!o.compare_routerid};
    const table = card.querySelector(".bptable"), win = card.querySelector(".bpwin"), bar = card.querySelector(".engbar");
    const cap = card.querySelector(".simcap"), what = card.querySelector(".bpwhat");
    const fields = o.what_if || ["local_pref", "as_path", "med", "weight"];
    const s = {paths: o.paths.map(p => ({...p})), changed: new Set(), k: null, last: null};
    const base = BESTPATH.run(o.paths, opts);

    function show() {
      const res = BESTPATH.run(s.paths, opts), n = res.rows.length;
      const stop = res.rows.findIndex(r => r.decided || r.note === "not given on this card"), last = stop < 0 ? n - 1 : stop;
      const k = s.k == null ? last : Math.max(0, Math.min(last, s.k));
      const cell = (row, i) => {
        const p = res.paths[i], wi = s.changed.has(`${i}:${whatKey(row.key)}`) ? " whatif" : "";
        if (!row.reached || !row.before.includes(i)) return `<td class="later${wi}">${row.before.includes(i) || !row.reached ? e(row.values[i]) : "·"}</td>`;
        const cls = row.out.includes(i) ? "lost" : row.decided ? "kept" : "";
        const mark = row.out.includes(i) ? " ✕" : row.decided && i === res.winner ? " ✓" : "";
        return `<td class="${cls}${wi}" title="${e(p.name)}">${e(row.values[i])}${mark}</td>`;
      };
      const verdict = row => !row.reached ? "" : row.decided ? `<td class="verdict decides">decides</td>` : row.out.length ? `<td class="verdict">${e(row.out.map(i => res.paths[i].name).join(", "))} out</td>`
        : `<td class="verdict muted">${row.applied ? "tie" : row.key === "med" ? "not compared" : row.note === "not given on this card" ? "not given" : "not applied"}</td>`;
      table.innerHTML = `<table class="bp"><tr><th>#</th><th>rule</th>${res.paths.map(p => `<th class="path">Path ${e(p.name)}<div class="muted">${e(({ebgp: "eBGP", ibgp: "iBGP", local: "local"})[p.peer])}${p.via ? ` · via ${e(p.via)}` : ""}</div></th>`).join("")}<th></th></tr>
        ${res.rows.map((row, j) => `<tr class="${j === k ? "cur" : ""}${j > k && k < last ? " hidden" : ""}" title="${e(row.how)}"><td class="n">${e(row.n)}</td><td>${e(row.name)}</td>${res.paths.map((_, i) => cell(row, i)).join("")}${verdict(row)}</tr>`).join("")}</table>`;
      const w = res.paths[res.winner], by = res.rows.find(r => r.decided);
      if (!w) win.innerHTML = k >= last ? `Still tied: ${e(res.tied.map(i => res.paths[i].name).join(", "))}. This card doesn't give what the next rule compares.` : "";
      else win.innerHTML = k >= last ? `Best path: <b>${e(w.name)}</b>${w.via ? ` (via ${e(w.via)})` : ""}, decided at rule ${e(by.n)}, ${e(by.name)}.`
        + (s.changed.size && (base.winner !== res.winner || base.decidedBy !== res.decidedBy) ? ` <span class="muted">(As written: ${e(base.paths[base.winner].name)}, at rule ${e(base.rows.find(r => r.decided).n)}.)</span>` : "")
        : `<span class="muted">Step through the rules, or ▶| for the result.</span>`;
      bar.innerHTML = `<button data-eng="first" aria-label="Back to rule 0" data-tip ${k === 0 ? "disabled" : ""}>|◀</button>
        <button data-eng="prev" aria-label="Previous rule" data-tip ${k === 0 ? "disabled" : ""}>◀</button>
        <button data-eng="next" aria-label="Next rule" data-tip ${k >= last ? "disabled" : ""}>▶</button>
        <button data-eng="last" aria-label="Jump to the deciding rule" data-tip ${k >= last ? "disabled" : ""}>▶|</button>
        <span class="simpos">rule ${e(res.rows[k].n)} (${k + 1} of ${last + 1})</span>`;
      bar.querySelectorAll("[data-eng]").forEach(b => b.onclick = () => {
        const a = b.dataset.eng;
        s.k = a === "first" ? 0 : a === "prev" ? k - 1 : a === "next" ? k + 1 : last;
        show();
      });
      cap.textContent = BESTPATH.caption(res, k);
    }
    const whatKey = rule => rule === "local" ? "peer" : rule;

    // "What if Path [B] had [LOCAL_PREF] [100]?": the answer updates as the learner types.
    function whatIf() {
      const pathSel = s.last ? s.last.path : o.paths.length - 1, field = s.last ? s.last.field : fields[0];
      const cur = p => { const v = BESTPATH.norm(s.paths[p])[field]; return v == null ? "" : String(v); };
      what.innerHTML = `<span>What if</span>
        <select data-w="path">${o.paths.map((p, i) => `<option value="${i}" ${i === pathSel ? "selected" : ""}>Path ${e(p.name)}</option>`).join("")}</select>
        <span>had</span>
        <select data-w="field">${fields.map(f => `<option value="${f}" ${f === field ? "selected" : ""}>${e(BESTPATH.LABEL[f])}</option>`).join("")}</select>
        <span class="bpval"></span><span>?</span>
        <span class="bpres"></span><span class="eng-err"></span>
        <button data-w="reset" ${s.changed.size ? "" : "disabled"} title="Put every path back as the lesson wrote it">⟲ Reset</button>
        <span class="muted bpnote">Changes add up until you reset.</span>`;
      const pSel = what.querySelector('[data-w="path"]'), fSel = what.querySelector('[data-w="field"]');
      const valBox = what.querySelector(".bpval"), res = what.querySelector(".bpres"), err = what.querySelector(".eng-err");
      const input = () => {
        const f = fSel.value, v = cur(+pSel.value);
        valBox.innerHTML = f === "origin" ? `<select data-w="v">${BESTPATH.ORIGINS.map(x => `<option ${x === v ? "selected" : ""}>${x}</option>`).join("")}</select>`
          : f === "peer" ? `<select data-w="v">${["ebgp", "ibgp"].map(x => `<option ${x === v ? "selected" : ""}>${x}</option>`).join("")}</select>`
          : `<input data-w="v" value="${e(f === "med" && v === "" ? "" : v)}" placeholder="${f === "med" ? "none" : ""}" ${f === "as_path" ? 'title="AS numbers separated by spaces"' : 'inputmode="numeric"'}>`;
        const v2 = valBox.querySelector("[data-w=v]");
        if (v2.tagName === "SELECT") v2.onchange = apply; else v2.oninput = apply;
      };
      const apply = () => {
        const i = +pSel.value, f = fSel.value, raw = valBox.querySelector("[data-w=v]").value.trim();
        const next = s.paths.map(p => ({...p})), p = next[i];
        if (f === "as_path" || f === "origin" || f === "peer") p[f] = raw;
        else if (f === "med" && raw === "") delete p.med;
        else p[f] = /^\d+$/.test(raw) ? +raw : raw;
        const errs = BESTPATH.cardErrors({...spec, bestpath: {...o, paths: next}});
        if (errs.length) { err.textContent = errs[0].replace(/^bestpath path \d+: /, ""); res.textContent = ""; return; }
        err.textContent = "";
        s.paths = next; s.last = {path: i, field: f}; s.k = null;
        s.changed = new Set();   // every attribute that now differs from the lesson's
        next.forEach((q, j) => fields.forEach(g => { if (String(BESTPATH.norm(q)[g] ?? "") !== String(BESTPATH.norm(o.paths[j])[g] ?? "")) s.changed.add(`${j}:${g}`); }));
        what.querySelector('[data-w="reset"]').disabled = !s.changed.size;
        const r = BESTPATH.run(next, opts), by = r.rows.find(x => x.decided);
        res.textContent = by ? `→ Path ${r.paths[r.winner].name} wins, at rule ${by.n} (${by.name})` : `→ still tied at rule ${r.rows.find(x => x.note === "not given on this card").n}: this card doesn't give what it compares`;
        show();
      };
      pSel.onchange = fSel.onchange = () => { input(); err.textContent = ""; };
      what.querySelector('[data-w="reset"]').onclick = () => { s.paths = o.paths.map(p => ({...p})); s.changed = new Set(); s.last = null; s.k = null; show(); whatIf(); };
      input();
    }
    show(); whatIf();
  }

  return {html, mount};
})();
if (typeof ENGINE_CARDS !== "undefined" && BPCARD) ENGINE_CARDS.bestpath = BPCARD;
