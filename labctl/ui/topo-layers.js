// topo-layers.js: the topology's "Layers ▾" overlays, the parts that don't depend on how a page draws its
// map. The workspace (app.js, topo-svg.js) and the viewer (viewer-layers.js, its own SVG map) both load it
// and draw with their own code. Shared: the remembered layer choices (localStorage "pyite.layers"), the
// menu, the colors, the legend, the VLAN and peering-chip helpers, and the polling of the lab's live state.
// Everything is under window.PyiteTopo.layers; nothing else is global, so the pages' own names stay theirs.
"use strict";

(() => {
  const KEY = "pyite.layers";
  const LEVEL_ORDER = ["down", "progress", "steady", "up"];
  const KIND_KEY = {srl: ["SR Linux", "--srl", ""], frr: ["FRR", "--frr", ""], host: ["Host", "--host", "round"]};
  const FLOW_COLORS = ["#e8590c", "#1c7ed6", "#2b8a3e", "#c2255c", "#7048e8", "#0c8599", "#e67700", "#5c940d"];
  const VLAN_PALETTE = ["#1c7ed6", "#e8590c", "#2b8a3e", "#c2255c", "#7048e8", "#0c8599", "#e67700", "#5c940d"];
  const css = name => getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  const STP_COLORS = () => ({forwarding: css("--ok"), blocking: css("--warn"), listening: css("--accent"), learning: css("--accent"), disabled: css("--muted")});

  // ---------------------------------------------------------------- the remembered choices
  // One object per browser, the same for every page: {links, cp, ifnames, legend?, peer: {proto: bool}}.
  // A page passes its own defaults; what was stored wins, and peer is merged key by key.
  const merge = (defaults, v) => ({...defaults, ...v, peer: {...defaults.peer, ...(v.peer || {})}});
  function load(defaults) {
    try { return merge(defaults, JSON.parse(localStorage.getItem(KEY) || "{}")); } catch { return structuredClone(defaults); }
  }
  const save = state => { try { localStorage.setItem(KEY, JSON.stringify(state)); } catch {} };

  // Per lab (Gitea roadmap "per-lab default layers"): a lab's lab.yaml `layers:` says what it opens with, and
  // the choices made in a lab are kept for that lab ("pyite.layers.<lab id>") as well as for the browser.
  // labLayers {links?, peering?: [proto], cp?, ifnames?, ips?, areas?}: peering lists the protocols left on.
  function labDefaults(defaults, labLayers) {
    const d = structuredClone(defaults), ly = labLayers || {};
    for (const k of ["links", "cp", "ifnames", "ips", "areas"]) if (ly[k] !== undefined) d[k] = ly[k];
    if (Array.isArray(ly.peering)) for (const p of Object.keys(d.peer)) d.peer[p] = ly.peering.includes(p);
    return d;
  }
  // what a lab opens with: what was chosen in it before, else its own layers:, else what was chosen last anywhere
  function loadFor(defaults, labId, labLayers) {
    try {
      const v = localStorage.getItem(`${KEY}.${labId}`);
      if (v) return merge(defaults, JSON.parse(v));
    } catch { /* fall through */ }
    return labLayers ? labDefaults(defaults, labLayers) : load(defaults);
  }
  const saveFor = (state, labId) => { save(state); if (labId) try { localStorage.setItem(`${KEY}.${labId}`, JSON.stringify(state)); } catch {} };

  // ---------------------------------------------------------------- the menu
  const LINK_ITEMS = [
    ["flows", "Traffic flows", "Animated lanes for the traffic crossing each link"],
    ["load", "Link load", "Link width and dash speed follow the packet rate"],
    ["vlans", "VLANs", "Color switch ports and links by VLAN"],
    ["off", "Nothing", "Plain links"],
  ];
  const PEER_ITEMS = {
    ospf: ["OSPF", "Each router's OSPF neighbor states and its own DR/BDR role on the link"],
    ospf6: ["OSPFv3", "Each router's OSPFv3 (IPv6) neighbor states, with the neighbor's DR/BDR role"],
    bgp: ["BGP", "BGP session state on each router"],
    isis: ["IS-IS", "Each router's IS-IS adjacencies, with their level (L1 or L2)"],
    ldp: ["LDP", "LDP sessions: on the link to a directly connected router, or a line of their own (targeted LDP)"],
    msdp: ["MSDP", "MSDP sessions between rendezvous points"],
    pim: ["PIM", "PIM neighbors on each router interface"],
    bfd: ["BFD", "BFD sessions: the fast failure detector under OSPF, IS-IS or BGP"],
    lacp: ["LACP", "LACP on each member port of a link aggregation (bond or LAG)"],
    igmp: ["IGMP", "IGMP on each router's LAN side: whether it is the querier, and how many groups hosts joined there"],
    mld: ["MLD", "MLD (IGMP for IPv6) on each router's LAN side: querier or not, and the groups wider than link-local"],
    lldp: ["LLDP", "LLDP at each end: the name and port of the device on the other end of the cable"],
    rpki: ["RPKI-RTR", "The router's session to its RPKI validator cache, with how many validated prefixes (VRPs) it holds"],
    bmp: ["BMP", "The router's BMP session to its monitoring station, with the messages sent so far"],
    stp: ["STP", "Spanning tree on each switch port: a dot colored by its state (forwarding, blocking, ...), a crown on the root bridge"],
    vrrp: ["VRRP", "Each router's VRRP role (Master or Backup) on the LAN, with the VRID"],
    ptp: ["PTP", "Each PTP port's state, and a follower's offset from its master"],
    ntp: ["NTP", "A line from each NTP client to its server, with each end's stratum"],
  };
  // peering: the rows of peering protocols this page offers (arrays of PEER_ITEMS keys); tips: a page's own
  // wording for an item (by its value or protocol key)
  // overlays: {nodes: [node ids]}: the lab page's Paths and overlays rows (route path from/to, VXLAN tunnels)
  function menuHtml(state, {peering, timing = ["vrrp", "ptp", "ntp"], tips = {}, labReset = false, portInfo = false, overlays = null}) {
    const tip = (k, t) => tips[k] ?? t;
    const radio = (v, t, tp) => `<label class="item" title="${tp}"><input type="radio" name="links" value="${v}"${state.links === v ? " checked" : ""}> ${t}</label>`;
    const box = (attr, on, t, tp) => `<label class="item" title="${tp}"><input type="checkbox" ${attr}${on ? " checked" : ""}> ${t}</label>`;
    const peer = k => box(`data-peer="${k}"`, state.peer[k], PEER_ITEMS[k][0], tip(k, PEER_ITEMS[k][1]));
    const seg = keys => `<div class="seg">${keys.map(peer).join("\n    ")}</div>`;
    return [
      `<div class="hdr">Links show</div>`,
      ...LINK_ITEMS.map(([v, t, tp]) => radio(v, t, tip(v, tp))),
      box('data-k="cp"', state.cp, "Control-plane flows too", "Include routing-protocol, LLDP and ARP/ND flows"),
      `<div class="sep"></div><div class="hdr">Peering (live)</div>`,
      ...peering.map(seg),
      `<div class="sep"></div><div class="hdr">Redundancy and timing (live)</div>`,
      seg(timing),
      ...(overlays ? overlayRows(state, overlays.nodes) : []),
      `<div class="sep"></div><div class="hdr">Labels</div>`,
      box('data-k="ifnames"', state.ifnames, "Interface names", "Port names at each end of a link"),
      ...(portInfo ? [box('data-k="ips"', state.ips === true, "IP addresses", "Each port's addresses, with their prefix length (from the running lab)"),
        box('data-k="areas"', state.areas === true, "OSPF areas / IS-IS levels", "The OSPF area and IS-IS level each port is in: two ends that differ will not form a neighbor")] : []),
      box('data-k="legend"', state.legend === true, "Legend", "A key to every color, dot and line this lab's diagram can show"),
      ...(labReset ? [`<div class="sep"></div><button class="item reset" data-reset="lab" aria-label="Lab defaults" title="Put back the layers this lab opens with">↺ Lab defaults</button>`] : []),
    ].join("\n    ");
  }

  // Layers ▸ Paths and overlays (live): the route path between two chosen nodes, and VXLAN tunnels
  function overlayRows(state, nodes) {
    const r = state.route || {};
    const pick = (k, t) => `<select data-route="${k}" aria-label="Route path ${k}" title="${t}"><option value="">${k}…</option>${
      nodes.map(n => `<option value="${esc(n)}"${r[k] === n ? " selected" : ""}>${esc(n)}</option>`).join("")}</select>`;
    return [`<div class="sep"></div><div class="hdr">Paths and overlays (live)</div>`,
      `<label class="item" title="The path one packet takes from one node to another, as each router's own route and label tables decide it, with the MPLS / SR labels on each hop"><input type="checkbox" data-route="on"${r.on ? " checked" : ""}> Route path</label>`,
      `<div class="item routeEnds">${pick("from", "Where the packet starts")} → ${pick("to", "Where it goes: the node's loopback, else its first address")}</div>`,
      `<div class="item routeEnds probeRow" title="Send ONE packet along the path and show the nftables rule each node on its way matched (a trace for a moment, nothing left in the ruleset)"><select data-route="proto" aria-label="Probe protocol">${
        ["icmp", "tcp", "udp"].map(p => `<option value="${p}"${(r.proto || "icmp") === p ? " selected" : ""}>${p === "icmp" ? "ping" : p.toUpperCase()}</option>`).join("")}</select><input data-route="port" aria-label="Probe port" inputmode="numeric" size="5" placeholder="port" value="${esc(r.port || "")}"${(r.proto || "icmp") === "icmp" ? " hidden" : ""}><button type="button" data-probe="send">Probe ACLs</button></div>`,
      `<div class="item routeMsg" aria-live="polite"></div>`,
      `<label class="item" title="How often each rule of a BGP neighbor's route-map matched (FRR's own counts), at the router's end of the link to that neighbor"><input type="checkbox" data-k="rmap"${state.rmap !== false ? " checked" : ""}> Route-map hits</label>`,
      `<label class="item" title="A dashed line between two VTEPs, with the VNIs they carry to each other (grey, "no tunnel back": only one end sends to the other)"><input type="checkbox" data-k="vxlan"${state.vxlan !== false ? " checked" : ""}> VXLAN tunnels</label>`];
  }
  // the label on one hop of a route path: "2 · swap 16005", "3 · pop", "1 · ospf"
  function hopText(h, i) {
    const lbl = (h.stack || []).join("/");
    const what = h.op === "push" ? `push ${lbl}` : h.op === "swap" ? `swap ${lbl}` : h.op === "pop" ? (lbl ? `pop → ${lbl}` : "pop") : (h.proto || "IP");
    return `${i + 1} · ${what}`;
  }
  // a route path response as TOPO.path wants it: every path's nodes and links (equal-cost paths together), the
  // first path's hops labelled on their first link; a switch crossed between two routers is lit, unlabelled
  // (probe: an ACL probe's answer: past a node that dropped the request, the hops are drawn as not taken, unnumbered,
  // the first one "not reached", and the nodes after it are left out: the path ends at the drop)
  function routeMarks(rp, probe) {
    const nodes = new Set(), links = new Map(), stop = requestDrops(probe), gone = new Map();
    (rp?.paths || []).forEach((p, pi) => {
      let cut = false;
      p.forEach((h, i) => {
        if (!cut) nodes.add(h.node);
        if (stop.has(h.node)) cut = true;
        if (cut) { (h.links || []).forEach((id, j) => { if (!links.has(id)) gone.set(id, gone.get(id) || (pi === 0 && i === p.findIndex(x => stop.has(x.node)) && j === 0)); }); return; }
        if (h.next) nodes.add(h.next);
        (h.links || []).forEach((id, j) => { const t = pi === 0 && j === 0 ? hopText(h, i) : ""; if (t || !links.has(id)) links.set(id, t || links.get(id) || ""); gone.delete(id); });
      });
    });
    return {nodes: [...nodes], links: [...[...links].map(([id, hop]) => hop ? {id, hop} : {id}),
      ...[...gone].map(([id, first]) => first ? {id, untaken: true, hop: "not reached"} : {id, untaken: true})]};
  }
  // the nodes where an ACL probe's request (not its reply) was dropped or rejected
  function requestDrops(probe) {
    return new Set(Object.entries(probe?.nodes || {}).filter(([, v]) => (v.hits || []).some(h => h.dir === "request" && /^(drop|reject)$/.test(h.verdict))).map(([n]) => n));
  }
  // one line for the menu: where the path got to
  function routeSummary(rp) {
    if (!rp) return "";
    if (rp.error) return rp.error;
    const paths = rp.paths || [], n = paths[0]?.length || 0, end = (rp.end || [])[0] || "";
    return end === "reached" ? `${rp.from} → ${rp.dst}: ${n} hop${n === 1 ? "" : "s"}${paths.length > 1 ? `, ${paths.length} equal-cost paths` : ""}` : end;
  }
  // ACL probe results as chips: at each traced node, on the end of the link the probe arrived on (the source:
  // the link it left on), the rule that decided the request (→) and the reply (←)
  function aclLine(h) { return `${h.dir === "reply" ? "←" : "→"} nft ${h.verdict}: ${h.comment || (h.rule === "policy" ? `${h.chain} policy` : h.rule).slice(0, 44)}`; }
  function aclChips(res, rp, links) {
    const at = {};
    (rp?.paths || []).forEach(p => p.forEach((h, i) => {
      const ids = h.links || [];
      if (i === 0 && ids[0]) at[h.node] ||= ids[0];
      if (h.next && ids.length) at[h.next] ||= ids[ids.length - 1];
    }));
    const out = [];
    for (const [node, v] of Object.entries(res?.nodes || {})) {
      const l = links.find(x => x.id === at[node]);
      if (!l || !v.hits.length) continue;
      const last = d => v.hits.filter(h => h.dir === d).at(-1);
      const shown = [last("request"), last("reply")].filter(Boolean);
      out.push({node, link: l.id, end: l.a === node ? "a" : "b", text: shown.map(aclLine).join("\n"), level: v.dropped ? "bad" : "up",
        tip: v.hits.map(h => `${h.dir}: ${h.table} ${h.chain}: ${h.rule}${h.comment ? ` "${h.comment}"` : ""} → ${h.verdict}`).join("\n")});
    }
    return out;
  }
  // route-map hits as chips: "RM in import-isp1: 10 ✓1 · 100 ✓14", "· no match ✗25" for the implicit deny
  function rmapLine(h) {
    const rules = h.rules.map(r => `${r.seq} ${r.type === "deny" ? "✗" : "✓"}${r.invoked}`);
    if (h.nomatch) rules.push(`no match ✗${h.nomatch}`);
    return `RM ${h.dir} ${h.map}: ${rules.join(" · ")}`;
  }
  function rmapChips(data, links) {
    const by = new Map();
    for (const h of data?.hits || []) {
      const far = portLink(links, h.peer_node, h.peer_if);
      if (!far) continue;
      const end = far.a === h.node ? "a" : far.b === h.node ? "b" : null;
      if (!end) continue;
      const k = `${far.id}|${end}`, c = by.get(k) || {node: h.node, link: far.id, end, lines: [], tips: [], level: "steady"};
      c.lines.push(rmapLine(h));
      c.tips.push(`${h.node} → ${h.peer} (${h.afi}) route-map ${h.map} ${h.dir}: applied ${h.invoked}× (counts shared by every neighbor using it)\n` +
        h.rules.map(r => `  ${r.seq} ${r.type}${r.match.length ? " match " + r.match.join(", ") : " (matches all)"}${r.set.length ? "; set " + r.set.join(", ") : ""}: ${r.invoked}`).join("\n") +
        (h.nomatch ? `\n  no rule matched (implicit deny): ${h.nomatch}` : ""));
      by.set(k, c);
    }
    return [...by.values()].map(c => ({node: c.node, link: c.link, end: c.end, text: c.lines.join("\n"), level: c.level, tip: c.tips.join("\n")}));
  }
  function probeSummary(res) {
    if (!res) return "";
    if (res.error) return res.error;
    const drop = Object.entries(res.nodes || {}).filter(([, v]) => v.dropped).map(([n]) => n);
    const what = res.proto === "icmp" ? "ping" : `${res.proto.toUpperCase()} ${res.port}`;
    return `${what}: ${res.sent?.words || ""}${drop.length ? ` · dropped at ${drop.join(", ")}` : ""}${Object.keys(res.nodes || {}).length ? "" : " · no node on the path has nftables rules"}`;
  }
  // VXLAN tunnels as session lines (the BGP session style): each end's VNIs; red when only one end sends
  function vxlanSessions(vx, pairN = {}) {
    return (vx?.tunnels || []).map(t => {
      const txt = `VNI ${t.vnis.join(", ")}${t.flood ? " · " + t.flood : ""}`, both = t.from.length === 2;
      const n = (pairN[`${t.a}:${t.b}`] = (pairN[`${t.a}:${t.b}`] ?? -1) + 1);
      return {a: t.a, b: t.b, proto: "vxlan", n, level: both ? "up" : "down",
        aText: t.from.includes(t.a) ? txt : "no tunnel back", bText: t.from.includes(t.b) ? txt : "no tunnel back"};
    });
  }

  // ---------------------------------------------------------------- small helpers
  const worst = lvls => lvls.reduce((a, b) => LEVEL_ORDER.indexOf(b) < LEVEL_ORDER.indexOf(a) ? b : a, "up");
  // a chip's line for one protocol: "OSPF DR · Full ×2, 2-Way"; name turns the protocol key into its name
  function chipText(proto, list, name = p => p.toUpperCase()) {
    const me = list.find(e => e.self_role)?.self_role;
    const by = {}; list.forEach(e => by[e.state] = (by[e.state] || 0) + 1);
    return `${name(proto)} ${me ? me + " · " : ""}` + Object.entries(by).map(([st, n]) => n > 1 ? `${st} ×${n}` : st).join(", ");
  }
  // Peering v2 (peerlog.py): the states each router logged since the last poll, as frames to play before the
  // poll's own: one frame per logged state, each a copy of the poll with that neighbor's state swapped in, so
  // a link coming back steps its chip through Init, ExStart, Exchange, Loading in the order they happened. A
  // neighbor the poll no longer lists (gone Down) is shown for its frames. `since` null: the first poll, nothing
  // is played. MAX_FRAMES keeps a flapping link from playing for long.
  const PEER_UP = new Set(["full", "established", "up", "operational"]), PEER_DOWN = new Set(["down", "idle", "attempt", "deleted", ""]);
  const peerLevel = st => { const s = String(st || "").toLowerCase().replace(/^l\d /, ""); return PEER_UP.has(s) ? "up" : s === "2-way" ? "steady" : PEER_DOWN.has(s) ? "down" : "progress"; };
  const MAX_FRAMES = 8;
  function peerFrames(pd, since) {
    if (since == null || !pd) return [];
    const groups = new Map();
    // a BGP change names no interface: it is drawn where the poll draws that session (its link end, if any)
    const at = t => t.if || ((pd.ends || []).find(e => e.node === t.node && e.proto === t.proto && e.peer === t.peer) || {}).if;
    for (const t0 of pd.trans || []) if (t0.t > since && at(t0)) {
      const t = {...t0, if: at(t0)};
      const k = [t.node, t.if, t.proto, t.peer].join("|");
      if (!groups.has(k)) groups.set(k, []);
      groups.get(k).push(t);
    }
    if (!groups.size) return [];
    const n = Math.min(MAX_FRAMES, Math.max(...[...groups.values()].map(g => g.length)));
    const frames = [];
    for (let i = 0; i < n; i++) {
      const ends = (pd.ends || []).map(e => ({...e}));
      for (const g of groups.values()) {
        const t = g[Math.max(0, g.length - n) + i];   // a long run of changes: its last MAX_FRAMES
        if (!t) continue;
        const e = ends.find(x => x.node === t.node && x.if === t.if && x.proto === t.proto && x.peer === t.peer);
        const st = {state: t.to, level: peerLevel(t.to), self_role: ""};
        if (e) Object.assign(e, st); else ends.push({node: t.node, if: t.if, proto: t.proto, peer: t.peer, addr: t.addr || "", role: "", ...st});
      }
      frames.push({...pd, ends, frame: i + 1});
    }
    return frames;
  }
  // the time the next poll's frames start after: the newest logged change seen, or the poll's own time
  const peerSeen = (pd, since) => Math.max(since ?? -Infinity, pd && pd.t || -Infinity, ...((pd && pd.trans) || []).map(t => t.t));
  const PEER_STEP_MS = 600;

  // A node's label without its own name: most labels start with it ("pc3 · Sales"), and the name is already
  // shown next to them, so "pc3 / pc3 · Sales" read twice (#342). "pc3" alone adds nothing.
  const labelRest = (id, label) => { const s = String(label ?? ""); return s === id ? "" : s.startsWith(id + " · ") ? s.slice(id.length + 3) : s; };
  const visibleFlows = (flows, cp) => flows.filter(f => cp || !f.control);
  const flowColor = (f, vis) => { const i = vis.findIndex(x => x.id === f.id); return FLOW_COLORS[(i < 0 ? 0 : i) % FLOW_COLORS.length]; };
  // the link one switch port is on
  const portLink = (links, node, ifname) => links.find(x => (x.a === node && x.a_if === ifname) || (x.b === node && x.b_if === ifname));

  // ---------------------------------------------------------------- VLANs
  // An access link takes its VLAN's colour, a trunk is striped with the VLANs it carries and labelled with
  // them and its native VLAN. Colours follow VLAN order, so a lab keeps the same ones. A VLAN that isn't in
  // the list is grey, or the first colour with unknownFirst.
  function vlanAssign(switches, links, {unknownFirst = false} = {}) {
    const ports = [];
    for (const [node, s] of Object.entries(switches)) for (const b of s.bridges || []) if (b.vlan_filtering) for (const p of b.ports || []) ports.push({node, ...p});
    const vids = [...new Set(ports.flatMap(p => (p.vlans || []).map(v => v.vid)))].sort((a, b) => a - b);
    const used = vids.filter(v => ports.some(p => p.vlans.length === 1 && p.vlans[0].vid === v) || v !== 1);
    const color = unknownFirst ? v => VLAN_PALETTE[Math.max(0, used.indexOf(v)) % VLAN_PALETTE.length] || "#888"
      : v => VLAN_PALETTE[used.indexOf(v) % VLAN_PALETTE.length] || "#888";
    const byLink = new Map();   // the first port of a link that has VLANs decides it
    for (const p of ports) {
      const l = portLink(links, p.node, p.ifname);
      if (!l || byLink.has(l.id) || !p.vlans || !p.vlans.length) continue;
      const tagged = p.vlans.filter(v => !v.untagged).map(v => v.vid), native = (p.vlans.find(v => v.pvid) || {}).vid;
      byLink.set(l.id, !tagged.length ? {kind: "access", color: color(p.vlans[0].vid), vid: p.vlans[0].vid}
        : {kind: "trunk", tagged, native, colors: tagged.map(color), label: `${tagged.join(",")}${native ? ` · native ${native}` : ""}`});
    }
    return {ports, used, color, byLink};
  }

  // ---------------------------------------------------------------- legend
  // Everything this lab's diagram can show while it runs, whether or not it is drawn right now, so the key
  // doesn't change under the learner. Sections a lab can never show are left out. The page gives its own
  // Links row, Peering row (for features f; only when the lab has routers) and any rows of its own at the end.
  const sw = (color, cls = "") => `<i class="${cls}" style="background:${color}"></i>`;
  const ln = (cls, color) => `<i class="ln ${cls}" style="border-color:${color}"></i>`;
  const vlanLegend = (used, color) => used.length ? `${used.map(v => `<span>${sw(color(v))}${v}</span>`).join("")}<span class="muted">one color = access link; striped = trunk</span>` : "";
  function legendHtml({nodes, features, switches, vlanLegend: vl, linksRow, peeringRow, extraRows = []}) {
    const rows = [], kinds = [...new Set(nodes.map(n => n.kind))];
    const f = features || {switches: [], vlans: false};
    const hasSwitches = (f.switches && f.switches.length > 0) || Object.keys(switches).length > 0;
    const hasRouters = nodes.some(n => n.kind !== "host");
    rows.push(["Nodes", kinds.map(k => KIND_KEY[k] ? `<span>${sw(`var(${KIND_KEY[k][1]})`, KIND_KEY[k][2])}${KIND_KEY[k][0]}</span>` : `<span>${sw("var(--frr)")}${esc(k)}</span>`).join("")
      + (nodes.some(n => n.role === "tester") ? `<span>${sw("var(--defense)", "diamond")}Test node</span>` : "")
      + (hasSwitches ? `<span>👑 STP root bridge</span>` : "")]);
    rows.push(["Links", linksRow]);
    if (hasSwitches) {
      const c = STP_COLORS();
      rows.push(["STP ports", `<span class="muted">dot at the switch's end:</span><span>${sw(c.forwarding, "round")}forwarding</span><span>${sw(c.blocking, "round")}blocking</span>`
        + `<span>${sw(c.learning, "round")}listening / learning</span><span>${sw(c.disabled, "round")}disabled</span>`
        + `<span>${ln("dotted", "var(--warn)")}blocked link</span>`]);
    }
    if (vl) rows.push(["VLANs", vl]);
    else if (f.vlans) rows.push(["VLANs", `<span class="muted">Layers ▸ VLANs: one color per VLAN on an access link; striped = trunk</span>`]);
    if (hasRouters) rows.push(["Peering", peeringRow(f)]);
    if (f.vrrp) rows.push(["Redundancy", `<span class="muted">VRRP chip on the LAN end, with the VRID:</span><span>${sw("var(--ok)")}Master (owns the virtual IP)</span>`
      + `<span>${sw("var(--accent)")}Backup</span><span>${sw("var(--muted)")}Initialize</span>`]);
    if (f.ptp || f.ntp) rows.push(["Timing", (f.ptp ? `<span class="muted">PTP chip per port:</span><span>${sw("var(--ok)")}MASTER / SLAVE (with offset)</span>`
      + `<span>${sw("var(--accent)")}PASSIVE</span><span>${sw("var(--warn)")}LISTENING / UNCALIBRATED</span><span>${sw("var(--muted)")}FAULTY / DISABLED</span>` : "")
      + (f.ntp ? `<span>${ln("dashed", "var(--ok)")}NTP client → server (green = synced), sN = stratum at each end</span>` : "")]);
    rows.push(...extraRows);
    return rows.map(([h, body]) => `<div class="lrow"><b>${h}</b><div>${body}</div></div>`).join("");
  }

  // ---------------------------------------------------------------- floods
  // the newest few floods, one per switch, source and destination
  function recentFloods(list) {
    const seen = new Set(), out = [];
    for (const f of list.slice(-6)) { const key = `${f.node}|${f.src}|${f.dst}`; if (seen.has(key)) continue; seen.add(key); out.push(f); }
    return out;
  }
  const floodStyle = (f, vlanColor) => ({color: f.vlan ? vlanColor(+f.vlan) : f.kind === "broadcast" ? css("--warn") : css("--flow"),
    label: f.kind === "unknown unicast" ? "flood" : f.kind});

  // ---------------------------------------------------------------- polling the lab's live state
  // api is the page's own fetch (the viewer's can replay a recording); base is "/labs/<id>" as the page
  // writes it. A failed request gives fallback (null unless given).
  const get = (api, base, what, fallback = null) => api(`${base}/${what}`).catch(() => fallback);
  // [links, peers, flows] in parallel, each only when asked for (null otherwise)
  const poll = (api, base, want) => Promise.all(["links", "peers", "flows"].map(k => want[k] ? get(api, base, k) : null));
  const fetchSwitches = (api, base) => get(api, base, "switches");
  const fetchFloods = (api, base, since) => api(`${base}/floods?since=${since || 0}`);   // rejects on failure

  window.PyiteTopo = window.PyiteTopo || {};
  window.PyiteTopo.layers = {
    KEY, LEVEL_ORDER, KIND_KEY, FLOW_COLORS, VLAN_PALETTE, STP_COLORS, PEER_ITEMS,
    merge, load, save, labDefaults, loadFor, saveFor, menuHtml,
    worst, chipText, labelRest, visibleFlows, flowColor, portLink, peerFrames, peerSeen, peerLevel, PEER_STEP_MS,
    hopText, routeMarks, routeSummary, vxlanSessions, aclChips, probeSummary, rmapChips,
    vlanAssign, vlanLegend, legendHtml, sw, ln,
    recentFloods, floodStyle,
    get, poll, fetchSwitches, fetchFloods,
  };
})();
