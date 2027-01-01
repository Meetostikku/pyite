// viewer-layers.js: Ports the main GUI's "Layers ▾" menu and topology overlays (traffic flows, link load,
// VLANs, STP, flooding, OSPF/BGP/PIM peering chips, VRRP, PTP, NTP, interface names, legend) into the
// SVG viewer. Registers through EXT.map in viewer.js. The parts the two share (the stored choices, the menu,
// colors, legend, VLAN and chip helpers, polling) are in topo-layers.js; the SVG drawing is here.
"use strict";

(() => {
  const TL = PyiteTopo.layers;
  // ------------------------------------------------------------------ state & persistence
  const LAYERS_KEY = TL.KEY;
  const LAYERS_DEFAULT = {
    links: "flows",
    cp: false,
    ifnames: true,
    legend: false,
    peer: {ospf: true, bgp: true, pim: true, vrrp: true, ptp: true, ntp: true},
    vxlan: true, rmap: true, route: {on: false, from: "", to: ""},
  };
  // the narrated video (viewer-video.js) draws only the flow: no lanes, flood fans or peering chips, and
  // the learner's own choice stays as it was
  const VIDEO = new URLSearchParams(location.search).get("video") === "1";
  const LAYERS = (() => {
    if (VIDEO) return {...LAYERS_DEFAULT, links: "off", peer: Object.fromEntries(Object.keys(LAYERS_DEFAULT.peer).map(k => [k, false]))};
    return TL.load(LAYERS_DEFAULT);
  })();
  // the route path's ends belong to the lab: kept in its own record ("pyite.layers.<lab id>"), which the workspace's
  // Layers menu and right-click shortcut read and write too
  const LAB_KEY = () => `${LAYERS_KEY}.${LAB_ID}`;
  if (!VIDEO) try { const own = JSON.parse(localStorage.getItem(LAB_KEY()) || "null"); if (own?.route) LAYERS.route = {...LAYERS_DEFAULT.route, ...own.route}; } catch {}
  const saveLayers = () => {
    if (VIDEO) return;
    TL.save(LAYERS);
    try { const own = JSON.parse(localStorage.getItem(LAB_KEY()) || "null"); if (own) localStorage.setItem(LAB_KEY(), JSON.stringify({...own, route: LAYERS.route})); else localStorage.setItem(LAB_KEY(), JSON.stringify(LAYERS)); } catch {}
  };

  const TOP_LANES = 6;
  const css = name => getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  const STP_COLORS = TL.STP_COLORS;

  const ovlMode = () => LAYERS.links;
  const showCp = () => !!LAYERS.cp;
  const showPeers = () => Object.values(LAYERS.peer).some(Boolean);
  const isRunning = () => !!(V.startup && V.startup.running);
  const base = () => `/labs/${encodeURIComponent(LAB_ID)}`;
  const isVisible = () => !document.hidden;
  const refreshMs = () => ((window.NF_PREFS && NF_PREFS.refresh) ? NF_PREFS.refresh : 2) * 1000;
  const worst = TL.worst;
  const nodeRadius = id => (V.nodes[id] && V.nodes[id].kind === "host") ? 9 : 11;

  // Live polled data
  let linkStates = null;          // /links response
  let prevCounters = null;        // {t, data} for link load delta
  let linkLoad = {};              // linkId -> {w, dir, speed, fwd, rev, share}
  let flowData = [];              // /flows response
  let focusFlowId = null;         // optional lane focus when clicking a row in Top flows
  let SWITCHES = {};              // /switches response
  let prevPortStates = {};        // "node:ifname" -> state
  let pulsedLinks = new Set();    // linkIds briefly pulsed on STP state change
  let floodingNodes = new Map();  // node -> expiry timestamp (ms)
  let floodPkts = [];             // active animated flood packets
  let floodSince = 0;
  let floodBusy = false;
  let VLAN_LEGEND = "";
  let vlanColor = () => "#888";
  const PEERS = {last: null, prev: {}, flash: new Map(), seen: null, anim: null, pending: null};

  // Timers
  let overlayTimer = null;
  let switchTimer = null;
  let floodTimer = null;
  let dashOffset = 0;
  let legendLast = null;
  let zoomRaf = 0;

  // ------------------------------------------------------------------ menu and legend (topo-layers.js)
  // the viewer offers fewer peering protocols than the workspace, and words three tips its own way
  const layersMenuHtml = () => TL.menuHtml(LAYERS, {peering: [["ospf", "bgp", "pim"]], overlays: V.lab && !VIDEO ? {nodes: (V.lab.nodes || []).map(n => n.id)} : null, tips: {
    load: "Link width and dash speed follow the traffic load",
    ptp: "Each PTP port's state, and a follower's offset",
    ntp: "A line connecting each NTP client to its server, with each end's stratum",
  }});

  const {sw, ln} = TL;
  function legendHtml() {
    if (!V.lab) return "";
    return TL.legendHtml({nodes: V.lab.nodes || [], features: V.lab.features, switches: SWITCHES, vlanLegend: VLAN_LEGEND,
      linksRow: `<span>${ln("", "var(--ok)")}up</span><span>${ln("dashed", "var(--bad)")}down</span>`
        + `<span>${ln("thick", "var(--flow)")}selected path</span>`
        + `<span>${ln("dashed", "var(--flow)")}▸ traffic flow (one lane each)</span>`
        + `<span>${ln("dashed", "var(--flow)")}▸ link load (wider &amp; faster = busier)</span>`,
      peeringRow: f => `<span class="muted">OSPF, BGP${f.pim ? ", PIM" : ""}: chip at each router's end:</span><span>${sw("var(--ok)")}up (Full, Established)</span>`
        + `<span>${sw("var(--accent)")}steady (e.g. 2-Way)</span><span>${sw("var(--warn)")}coming up</span><span>${sw("var(--muted)")}down</span>`
        + `<span>${ln("dashed", "var(--ok)")}session between non-adjacent routers (iBGP), colored like the chips</span>`});
  }

  function drawLegend() {
    const elBox = $("#vLegend");
    if (!elBox || !V.lab) return;
    const on = LAYERS.legend === true;
    const html = on ? legendHtml() : "";
    const key = on + html;
    if (key === legendLast && elBox.firstChild) return;
    legendLast = key;
    elBox.classList.toggle("folded", !on);
    elBox.innerHTML = on
      ? `<div class="lhead"><b>Legend</b><button class="icon lx" aria-label="Hide the legend (Layers ▸ Legend brings it back)" data-tip>✕</button></div>${html}`
      : `<button class="icon lopen" title="Show what the colors, dots and lines mean">ⓘ Legend</button>`;
    const set = v => {
      LAYERS.legend = v;
      saveLayers();
      legendLast = null;
      drawLegend();
      const box = $('.vlay-wrap .menu.layers input[data-k="legend"]');
      if (box) box.checked = v;
    };
    const x = $(".lx", elBox), o = $(".lopen", elBox);
    if (x) x.onclick = () => set(false);
    if (o) o.onclick = () => set(true);
  }

  // ------------------------------------------------------------------ VLANs calculation (ported from app.js)
  function computeVlans() {
    const vnote = $("#vVlanNote");
    if (ovlMode() !== "vlans") {
      VLAN_LEGEND = "";
      if (vnote) vnote.hidden = true;
      return {byLink: new Map(), used: []};
    }
    // a VLAN outside the list takes the first colour here (the workspace greys it)
    const {ports, used, color, byLink} = TL.vlanAssign(SWITCHES, V.links, {unknownFirst: true});
    vlanColor = color;
    VLAN_LEGEND = TL.vlanLegend(used, vlanColor);
    if (vnote) {
      const faults = $("#vFaults");
      vnote.classList.toggle("has-faults", !!(faults && !faults.hidden));
      if (!used.length && ports.length) {
        vnote.hidden = false;
        vnote.innerHTML = `<span class="muted">No VLANs on these switches yet: every port is in the default VLAN.</span>`;
      } else {
        vnote.hidden = true;
      }
    }
    return {byLink, used};
  }

  // ------------------------------------------------------------------ link load calculation (no pps readouts)
  function applyLinkStates(ls) {
    linkStates = ls;
    const now = performance.now();
    const nextLoad = {};
    if (prevCounters && ovlMode() === "load") {
      const dt = Math.max(0.1, (now - prevCounters.t) / 1000);
      let maxTotal = 0;
      const raw = {};
      for (const l of V.links) {
        const s = ls[l.id], prev = prevCounters.data[l.id];
        if (!s || !prev) continue;
        const ab = Math.max(0, (s.a_tx - prev.a_tx) / dt);
        const ba = Math.max(0, (s.b_tx - prev.b_tx) / dt);
        const total = ab + ba;
        if (total >= 2) {
          raw[l.id] = {ab, ba, total};
          if (total > maxTotal) maxTotal = total;
        }
      }
      for (const [id, r] of Object.entries(raw)) {
        nextLoad[id] = {
          w: 2.5 + Math.min(8, Math.log2(1 + r.total) * 1.3),
          dir: r.ab >= r.ba ? -1 : 1,
          speed: 0.8 + Math.min(2.6, Math.log2(1 + r.total) * 0.35),
          fwd: r.ab >= 1,
          rev: r.ba >= 1,
          share: maxTotal > 0 ? Math.max(5, Math.round(100 * r.total / maxTotal)) : 0,
        };
      }
    }
    linkLoad = nextLoad;
    prevCounters = {t: now, data: ls};
  }

  // ------------------------------------------------------------------ switch / STP state tracking
  function applySwitchStates(swData) {
    SWITCHES = swData || {};
    const changed = [];
    for (const [node, s] of Object.entries(SWITCHES)) {
      for (const b of s.bridges || []) {
        for (const p of b.ports || []) {
          const l = V.links.find(x => (x.a === node && x.a_if === p.ifname) || (x.b === node && x.b_if === p.ifname));
          if (!l) continue;
          const key = `${node}:${p.ifname}`;
          if (prevPortStates[key] && prevPortStates[key] !== p.state) changed.push(l.id);
          prevPortStates[key] = p.state;
        }
      }
    }
    for (const id of changed) {
      pulsedLinks.add(id);
      setTimeout(() => { pulsedLinks.delete(id); renderLayers(); }, 900);
    }
  }

  // ------------------------------------------------------------------ peers state tracking (ported from app.js)
  const chipText = (proto, list) => TL.chipText(proto, list);   // OSPF6, ISIS: the protocol key in capitals

  // Peering v2, as on the lab page (app.js drawPeers): the states the routers logged since the last poll play
  // first, a frame each (TL.peerFrames); a poll that comes in meanwhile waits for them
  function showPeerPoll(pd) {
    if (PEERS.anim) { PEERS.pending = pd; return; }
    const frames = TL.peerFrames(pd, PEERS.seen);
    PEERS.seen = TL.peerSeen(pd, PEERS.seen);
    if (!frames.length) { updatePeersState(pd); return; }
    const lab = V.lab;
    let i = 0;
    const step = () => {
      PEERS.anim = null;
      if (V.lab !== lab || !showPeers()) { PEERS.pending = null; return; }
      const next = i < frames.length ? frames[i++] : null;
      if (next) { updatePeersState(next); renderLayers(); PEERS.anim = setTimeout(step, TL.PEER_STEP_MS); return; }
      const later = PEERS.pending; PEERS.pending = null;
      if (later) showPeerPoll(later); else updatePeersState(pd);
      renderLayers();
    };
    step();
  }

  function updatePeersState(pd) {
    PEERS.last = pd;
    const seenIds = new Set();
    const want = {};
    for (const e of (pd && pd.ends) || []) {
      if (!e.if || !LAYERS.peer[e.proto]) continue;
      const l = V.links.find(x => (x.a === e.node && x.a_if === e.if) || (x.b === e.node && x.b_if === e.if));
      if (!l) continue;
      const key = `${l.id}|${l.a === e.node && l.a_if === e.if ? "a" : "b"}`;
      (want[key] ||= {link: l.id, node: e.node, list: []}).list.push(e);
    }
    const now = Date.now();
    for (const [key, w] of Object.entries(want)) {
      const protos = {};
      w.list.forEach(e => (protos[e.proto] ||= []).push(e));
      const label = Object.entries(protos).map(([p, l]) => chipText(p, l)).join("\n");
      const id = "chip:" + key;
      seenIds.add(id);
      if (PEERS.prev[id] !== undefined && PEERS.prev[id] !== label) {
        PEERS.flash.set(id, now + 1500);
        setTimeout(() => {
          if ((PEERS.flash.get(id) || 0) <= Date.now()) { PEERS.flash.delete(id); renderLayers(); }
        }, 1550);
      }
      PEERS.prev[id] = label;
    }
    for (const id of Object.keys(PEERS.prev)) {
      if (!seenIds.has(id)) delete PEERS.prev[id];
    }
  }

  // ------------------------------------------------------------------ flows helpers
  const visibleFlows = () => TL.visibleFlows(flowData, showCp());
  const flowColor = TL.flowColor;
  function shownLiveId() {
    if (!V.liveOn || typeof liveMatch !== "function") return null;
    const m = liveMatch();
    return m ? m.id : null;
  }

  function renderFlowBox() {
    const box = $("#vFlowBox");
    if (!box) return;
    if (ovlMode() !== "flows" || !isRunning()) {
      box.style.display = "none";
      return;
    }
    const faults = $("#vFaults");
    box.classList.toggle("has-faults", !!(faults && !faults.hidden));
    const vis = visibleFlows();
    const liveId = shownLiveId();
    const top = vis.slice(0, TOP_LANES);
    const maxRate = Math.max(1, ...top.map(f => f.pps || 0));
    box.style.display = "block";
    box.innerHTML = `<h4>Top flows ${vis.length > TOP_LANES ? `(${TOP_LANES} of ${vis.length})` : ""}</h4>`
      + (top.length
        ? top.map(f => {
            const c = flowColor(f, vis);
            const pct = Math.max(8, Math.round(100 * (f.pps || 0) / maxRate));
            const isLive = liveId && f.id === liveId;
            return `<div class="flowrow ${focusFlowId === f.id ? "sel" : ""}" data-id="${esc(f.id)}">
              <span class="sw" style="background:${isLive ? "var(--ok)" : c}"></span>
              <span class="lbl" title="${esc(f.label)}${isLive ? " (Real path)" : ""}">${esc(f.label)}</span>
              <span class="vlay-bar" title="Relative share of link traffic"><i style="width:${pct}%;background:${isLive ? "var(--ok)" : c}"></i></span>
            </div>`;
          }).join("")
        : `<div class="muted">No ${showCp() ? "" : "data-plane "}traffic right now.</div>`);
    $$(".flowrow", box).forEach(r => r.onclick = () => {
      focusFlowId = focusFlowId === r.dataset.id ? null : r.dataset.id;
      renderFlowBox();
      renderLayers();
    });
  }

  // ------------------------------------------------------------------ SVG geometry helpers
  function trimSegment(p1, p2, inset1, inset2) {
    const dx = p2[0] - p1[0], dy = p2[1] - p1[1];
    const d = Math.hypot(dx, dy) || 1;
    const ux = dx / d, uy = dy / d;
    if (d <= inset1 + inset2 + 4) return [p1, p2, ux, uy, d];
    return [
      [p1[0] + ux * inset1, p1[1] + uy * inset1],
      [p2[0] - ux * inset2, p2[1] - uy * inset2],
      ux, uy, d,
    ];
  }

  function quadPoint(p0, pc, p1, t) {
    const mt = 1 - t;
    return [
      mt * mt * p0[0] + 2 * mt * t * pc[0] + t * t * p1[0],
      mt * mt * p0[1] + 2 * mt * t * pc[1] + t * t * p1[1],
    ];
  }

  function drawArrow(parent, x, y, angle, size, color, cls = "") {
    const ca = Math.cos(angle), sa = Math.sin(angle);
    const bx = x - ca * size, by = y - sa * size;
    const px = -sa * (size * 0.55), py = ca * (size * 0.55);
    const pts = `${x.toFixed(1)},${y.toFixed(1)} ${(bx + px).toFixed(1)},${(by + py).toFixed(1)} ${(bx - px).toFixed(1)},${(by - py).toFixed(1)}`;
    return el("polygon", {class: `vl-arr ${cls}`, points: pts, fill: color}, parent);
  }

  function showChipTip(e, text) {
    const tip = $("#vTip");
    if (!tip) return;
    const r = $("#vMap").getBoundingClientRect();
    tip.innerHTML = text.split("\n").map(line => `<div>${esc(line)}</div>`).join("");
    tip.hidden = false;
    tip.style.left = Math.max(8, Math.min(e.clientX - r.left + 14, r.width - 330)) + "px";
    tip.style.top = Math.max(8, Math.min(e.clientY - r.top + 14, r.height - 80)) + "px";
  }

  // ------------------------------------------------------------------ paths and overlays (the workspace's, app.js)
  // Layers ▸ Paths and overlays: the route path between two nodes (GET route-path, fibpath.py), one ACL probe along it
  // (POST acl-probe, acltrace.py), route-map hits (GET route-maps, rmap.py) and VXLAN tunnels (GET vxlan, vxlan.py),
  // read as often as the workspace reads them; the shapes to draw come from topo-layers.js, as there.
  const ROUTE = {data: null, at: 0, key: "", busy: false}, ACL = {res: null, chips: [], busy: false};
  const RM = {chips: [], at: 0, busy: false}, VX = {data: null, at: 0, busy: false};
  const ROUTE_EVERY = 10000, RM_EVERY = 15000, VX_EVERY = 15000;
  const routeOn = () => { const r = LAYERS.route || {}; return !!(r.on && r.from && r.to && isRunning()); };
  async function pollOverlays() {
    if (VIDEO) return;
    const now = Date.now(), r = LAYERS.route || {}, key = `${r.from}|${r.to}`;
    const jobs = [];
    if (!routeOn()) { ROUTE.data = null; ROUTE.key = ""; }
    else if (!ROUTE.busy && (key !== ROUTE.key || now - ROUTE.at > ROUTE_EVERY)) {
      ROUTE.busy = true; ROUTE.at = now;
      jobs.push(api(`${base()}/route-path?from=${encodeURIComponent(r.from)}&dst=${encodeURIComponent(r.to)}`).catch(e => ({error: e.message}))
        .then(d => { ROUTE.busy = false; if (key !== ROUTE.key) { ACL.res = null; ACL.chips = []; } ROUTE.key = key; ROUTE.data = d; }));
    }
    if (LAYERS.rmap !== false && !RM.busy && now - RM.at > RM_EVERY) {
      RM.busy = true; RM.at = now;
      jobs.push(api(`${base()}/route-maps`).catch(() => null).then(d => { RM.busy = false; RM.chips = TL.rmapChips(d, V.links); }));
    }
    if (LAYERS.vxlan !== false && !VX.busy && now - VX.at > VX_EVERY) {
      VX.busy = true; VX.at = now;
      jobs.push(api(`${base()}/vxlan`).catch(() => null).then(d => { VX.busy = false; VX.data = d; }));
    }
    if (jobs.length) { await Promise.all(jobs); renderLayers(); }
  }
  async function sendProbe() {
    if (!routeOn() || ACL.busy) return;
    const r = LAYERS.route;
    ACL.busy = true; routeMsg();
    let d;
    try { d = await post(`${base()}/acl-probe`, {from: r.from, to: r.to, proto: r.proto || "icmp", port: r.port || ""}); }
    catch (e) { d = {error: e.message, nodes: {}}; }
    ACL.busy = false; ACL.res = d; ACL.chips = TL.aclChips(d, ROUTE.data, V.links);
    renderLayers();
  }
  function routeMsg() {   // the status line under the route rows, and the probe button's state
    const m = $(".menu.layers .routeMsg"), r = LAYERS.route || {};
    if (m) m.textContent = !r.on ? "" : !(r.from && r.to) ? "Pick where the packet starts and where it goes" : !isRunning() ? "Start the lab to see its path" :
      [TL.routeSummary(ROUTE.data) || "Reading the routers' tables…", ACL.busy ? "Probing…" : TL.probeSummary(ACL.res)].filter(Boolean).join("\n");
    const b = $(".menu.layers .probeRow button"); if (b) b.disabled = !routeOn() || ACL.busy;
  }

  // ------------------------------------------------------------------ main SVG render (EXT.map)
  function renderLayers(world) {
    const W = world || $("#vWorld");
    if (!W || !V.lab) return;
    let root = $("#vLayers", W);
    if (!root) root = el("g", {id: "vLayers"}, W);
    root.innerHTML = "";

    const k = Math.max(0.08, V.view.k || 1);
    const invK = 1 / k;
    root.classList.toggle("vl-small", k < 0.55);

    const defs = el("defs", {}, root);
    const gLinks = el("g", {class: "vl-links"}, root);
    const gLanes = el("g", {class: "vl-lanes"}, root);
    const gSess = el("g", {class: "vl-sessions"}, root);
    const gStp = el("g", {class: "vl-stp-g"}, root);
    const gIfs = el("g", {class: "vl-ifs"}, root);
    const gChips = el("g", {class: "vl-chips"}, root);
    const gFlood = el("g", {class: "vl-flood-g"}, root);

    const running = isRunning();
    const mode = ovlMode();
    const vlanInfo = running ? computeVlans() : {byLink: new Map(), used: []};
    if (!running) {
      VLAN_LEGEND = "";
      const vnote = $("#vVlanNote");
      if (vnote) vnote.hidden = true;
    }

    // Build STP port lookup: linkId -> {a?: color, b?: color, blocked: bool}
    const stpByLink = new Map();
    const stpColors = STP_COLORS();
    if (running) {
      for (const [node, s] of Object.entries(SWITCHES)) {
        for (const b of s.bridges || []) {
          if (!b.stp) continue;
          for (const p of b.ports || []) {
            const l = V.links.find(x => (x.a === node && x.a_if === p.ifname) || (x.b === node && x.b_if === p.ifname));
            if (!l) continue;
            const entry = stpByLink.get(l.id) || {blocked: false};
            const end = l.a === node ? "a" : "b";
            entry[end] = stpColors[p.state] || stpColors.disabled;
            if (p.state === "blocking") entry.blocked = true;
            stpByLink.set(l.id, entry);
          }
        }
      }
    }

    // 1. Link overlays (up/down, VLANs, link load, STP blocked/pulse) + STP port dots + interface names
    const drawnSegs = new Set();
    for (const l of V.links) {
      const a = anchorOf(l.a), b = anchorOf(l.b);
      if (a.key === b.key) continue;
      const bothOpen = !a.group && !b.group;
      const inA = a.group ? 0 : nodeRadius(l.a) + 2;
      const inB = b.group ? 0 : nodeRadius(l.b) + 2;
      const [p1, p2, ux, uy, d] = trimSegment(a.pt, b.pt, inA, inB);

      if (running && bothOpen) {
        const ls = linkStates && linkStates[l.id];
        const v = vlanInfo.byLink.get(l.id);
        const ld = mode === "load" ? linkLoad[l.id] : null;
        const stp = stpByLink.get(l.id);

        if (pulsedLinks.has(l.id)) {
          el("line", {class: "vl-lk stppulse", x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1]}, gLinks);
        } else if (mode === "vlans" && v) {
          if (v.kind === "access") {
            el("line", {class: "vl-lk vlan", stroke: v.color, x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1]}, gLinks);
          } else {
            const gid = `vgrad-${l.id.replace(/[^a-zA-Z0-9_-]/g, "_")}`;
            const grad = el("linearGradient", {
              id: gid, gradientUnits: "userSpaceOnUse",
              x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1],
            }, defs);
            const n = Math.max(2, v.colors.length) * 3;
            for (let i = 0; i < n; i++) {
              const c = v.colors[i % v.colors.length];
              el("stop", {offset: `${(100 * i / n).toFixed(1)}%`, "stop-color": c}, grad);
              el("stop", {offset: `${(100 * (i + 1) / n).toFixed(1)}%`, "stop-color": c}, grad);
            }
            el("line", {class: "vl-lk vtrunk", stroke: `url(#${gid})`, x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1]}, gLinks);
            // Rotated trunk VLAN label at midpoint
            const mx = (p1[0] + p2[0]) / 2, my = (p1[1] + p2[1]) / 2;
            let deg = Math.atan2(uy, ux) * 180 / Math.PI;
            if (deg > 90 || deg < -90) deg += 180;
            const nx = -uy * 10 * invK, ny = ux * 10 * invK;
            const tl = el("text", {
              class: "vl-vlabel",
              x: (mx + nx).toFixed(1), y: (my + ny).toFixed(1),
              transform: `rotate(${deg.toFixed(1)} ${(mx + nx).toFixed(1)} ${(my + ny).toFixed(1)})`,
            }, gIfs);
            tl.textContent = v.label;
          }
        } else if (ld) {
          const lnEl = el("line", {
            class: "vl-lk load vl-anim",
            x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1],
            "stroke-width": (ld.w * invK).toFixed(2),
            "data-dir": String(ld.dir),
            "data-speed": ld.speed.toFixed(2),
          }, gLinks);
          lnEl.style.strokeDashoffset = (dashOffset * ld.dir * ld.speed * invK).toFixed(1);
          const ang = Math.atan2(uy, ux);
          const arrSize = Math.max(6, ld.w * 1.4) * invK;
          if (ld.fwd) drawArrow(gLinks, p2[0], p2[1], ang, arrSize, css("--flow"));
          if (ld.rev) drawArrow(gLinks, p1[0], p1[1], ang + Math.PI, arrSize, css("--flow"));
        } else if (stp && stp.blocked && mode !== "off") {
          el("line", {class: "vl-lk stpblock", x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1]}, gLinks);
        } else if (ls && mode !== "off") {
          el("line", {class: `vl-lk ${ls.up ? "up" : "down"}`, x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1]}, gLinks);
        }
      }

      // STP dots at open switch ends
      if (running && mode !== "off") {
        const stp = stpByLink.get(l.id);
        if (stp) {
          const dotR = 4.2 * invK;
          if (stp.a && !a.group) el("circle", {class: "vl-stp", cx: p1[0], cy: p1[1], r: dotR.toFixed(2), fill: stp.a}, gStp);
          if (stp.b && !b.group) el("circle", {class: "vl-stp", cx: p2[0], cy: p2[1], r: dotR.toFixed(2), fill: stp.b}, gStp);
        }
      }

      // Interface names at open ends (avoid duplicates on bundled segments)
      if (LAYERS.ifnames) {
        const segK = `${a.key}|${b.key}|${l.id}`;
        if (!drawnSegs.has(segK)) {
          drawnSegs.add(segK);
          const tOff = Math.min(0.28, (24 * invK + nodeRadius(l.a)) / d);
          if (!a.group && l.a_if) {
            const ix = a.pt[0] + (b.pt[0] - a.pt[0]) * tOff;
            const iy = a.pt[1] + (b.pt[1] - a.pt[1]) * tOff;
            const t = el("text", {class: "vl-if", x: ix.toFixed(1), y: iy.toFixed(1)}, gIfs);
            t.textContent = l.a_if;
          }
          const tOffB = Math.min(0.28, (24 * invK + nodeRadius(l.b)) / d);
          if (!b.group && l.b_if) {
            const ix = b.pt[0] + (a.pt[0] - b.pt[0]) * tOffB;
            const iy = b.pt[1] + (a.pt[1] - b.pt[1]) * tOffB;
            const t = el("text", {class: "vl-if", x: ix.toFixed(1), y: iy.toFixed(1)}, gIfs);
            t.textContent = l.b_if;
          }
        }
      }
    }

    // 1b. The route path (Layers ▸ Route path): its links in the accent, each hop's label operation along its first
    // link; past a node that dropped an ACL probe's request, grey and dashed, the first "not reached"
    const gRoute = el("g", {class: "vl-route-g"}, gLinks);
    if (routeOn() && ROUTE.data?.paths?.length) {
      const marks = TL.routeMarks(ROUTE.data, ACL.res);
      for (const m of marks.links) {
        const l = linkById(m.id);
        if (!l) continue;
        const a = anchorOf(l.a), b = anchorOf(l.b);
        if (a.key === b.key) continue;
        const [p1, p2, ux, uy] = trimSegment(a.pt, b.pt, a.group ? 0 : nodeRadius(l.a) + 2, b.group ? 0 : nodeRadius(l.b) + 2);
        el("line", {class: `vl-route${m.untaken ? " untaken" : ""}`, "data-link": l.id, x1: p1[0], y1: p1[1], x2: p2[0], y2: p2[1]}, gRoute);
        if (!m.hop) continue;
        const mx = (p1[0] + p2[0]) / 2, my = (p1[1] + p2[1]) / 2;
        let deg = Math.atan2(uy, ux) * 180 / Math.PI;
        if (deg > 90 || deg < -90) deg += 180;
        const nx = -uy * 11 * invK, ny = ux * 11 * invK, x = (mx + nx).toFixed(1), y = (my + ny).toFixed(1);
        const t = el("text", {class: `vl-hop${m.untaken ? " untaken" : ""}`, "data-linklabel": l.id, x, y, transform: `rotate(${deg.toFixed(1)} ${x} ${y})`}, gIfs);
        t.textContent = m.hop;
      }
      for (const id of marks.nodes) {
        const n = V.nodes[id];
        if (!n?.pos || closedHolder(id)) continue;
        el("circle", {class: "vl-route-node", cx: n.pos[0], cy: n.pos[1], r: nodeRadius(id) + 3}, gRoute);
      }
    }

    // 2. STP root bridge crown & active flooding rings on open switch nodes
    if (running) {
      const now = Date.now();
      for (const [id, n] of Object.entries(V.nodes)) {
        if (!n.pos || closedHolder(id)) continue;
        const swData = SWITCHES[id];
        if (swData && (swData.bridges || []).some(b => b.stp && b.is_root)) {
          const r = nodeRadius(id) + 3;
          el("circle", {class: "vl-root-ring", cx: n.pos[0], cy: n.pos[1], r}, gStp);
          const c = el("text", {class: "vl-root-crown", x: n.pos[0], y: n.pos[1] - r - 4 * invK}, gStp);
          c.textContent = "👑";
        }
        const floodExp = floodingNodes.get(id);
        if (floodExp && floodExp > now) {
          const r = nodeRadius(id) + 5;
          el("circle", {class: "vl-flood-ring", cx: n.pos[0], cy: n.pos[1], r}, gFlood);
          const fl = el("text", {class: "vl-flood-lbl", x: n.pos[0], y: n.pos[1] - r - 5 * invK}, gFlood);
          fl.textContent = "⇶ flooding";
        }
      }
    }

    // 3. Traffic flow lanes (other flows only: skip what drawLive() already shows)
    if (running && mode === "flows") {
      const vis = visibleFlows();
      const liveId = shownLiveId();
      const perLink = {};
      vis.slice(0, TOP_LANES).forEach(f => {
        if (liveId && f.id === liveId) return;   // already drawn by viewer.js drawLive()
        const color = flowColor(f, vis);
        const dim = focusFlowId && focusFlowId !== f.id ? "dim" : "";
        for (const h of f.hops || []) {
          const l = linkById(h.link);
          if (!l) continue;
          const a = anchorOf(l.a), b = anchorOf(l.b);
          if (a.group || b.group || a.key === b.key) continue;   // closed box hides member lanes
          const [src, dst] = h.dir === "ab" ? [l.a, l.b] : [l.b, l.a];
          const sp = V.nodes[src].pos, dp = V.nodes[dst].pos;
          if (!sp || !dp) continue;
          const idx = perLink[h.link] = (perLink[h.link] ?? -1) + 1;
          const [p1, p2, ux, uy] = trimSegment(sp, dp, nodeRadius(src) + 2, nodeRadius(dst) + 2);
          const sign = idx % 2 === 0 ? 1 : -1;
          const mag = (10 + Math.floor(idx / 2) * 8) * invK;
          const mx = (p1[0] + p2[0]) / 2 - uy * mag * sign;
          const my = (p1[1] + p2[1]) / 2 + ux * mag * sign;
          const w = (1.6 + Math.min(3.8, Math.log2(1 + (h.pps || 0)))) * invK;
          const path = el("path", {
            class: `vl-lane vl-anim ${dim}`,
            d: `M ${p1[0].toFixed(1)},${p1[1].toFixed(1)} Q ${mx.toFixed(1)},${my.toFixed(1)} ${p2[0].toFixed(1)},${p2[1].toFixed(1)}`,
            stroke: color,
            "stroke-width": w.toFixed(2),
            "data-dir": "-1",
            "data-speed": "1",
          }, gLanes);
          path.style.strokeDashoffset = (-dashOffset * invK).toFixed(1);
          const tang = Math.atan2(p2[1] - my, p2[0] - mx);
          drawArrow(gLanes, p2[0], p2[1], tang, Math.max(5.5, w * 2.2), color, dim);
        }
      });
    }

    // 4. Peering, VRRP, PTP chips & non-adjacent sessions (iBGP, NTP), with the overlays' chips (route-map hits, the
    // ACL probe: one chip per link end, lines joined) and the VXLAN tunnels as sessions
    const extraChips = running && !VIDEO ? [...(LAYERS.rmap !== false ? RM.chips : []), ...(routeOn() ? ACL.chips : [])] : [];
    const extraSess = running && !VIDEO && LAYERS.vxlan !== false ? TL.vxlanSessions(VX.data) : [];
    const peersOn = running && showPeers() && PEERS.last;
    if (peersOn || extraChips.length || extraSess.length) {
      const pd = peersOn ? PEERS.last : {ends: [], sessions: []};
      const want = {};
      for (const e of pd.ends || []) {
        if (!e.if || !LAYERS.peer[e.proto]) continue;
        const l = V.links.find(x => (x.a === e.node && x.a_if === e.if) || (x.b === e.node && x.b_if === e.if));
        if (!l) continue;
        const key = `${l.id}|${l.a === e.node && l.a_if === e.if ? "a" : "b"}`;
        (want[key] ||= {link: l, node: e.node, list: []}).list.push(e);
      }
      for (const c of extraChips) {
        const l = linkById(c.link);
        if (!l) continue;
        const w = want[`${l.id}|${c.end}`] ||= {link: l, node: c.node, list: []};
        (w.extra ||= []).push(c);
      }

      const now = Date.now();
      for (const [key, w] of Object.entries(want)) {
        const l = w.link;
        const otherId = l.a === w.node ? l.b : l.a;
        const meA = anchorOf(w.node), otA = anchorOf(otherId);
        if (meA.group || meA.key === otA.key) continue;   // closed box hides member chips

        const protos = {};
        w.list.forEach(e => (protos[e.proto] ||= []).push(e));
        const ex = w.extra || [];
        const lines = [...Object.entries(protos).map(([p, list]) => chipText(p, list)), ...ex.flatMap(c => c.text.split("\n"))];
        const lvl = worst([...w.list.map(e => e.level), ...ex.map(c => c.level)]);
        const tip = [...w.list.map(e => `${e.proto.toUpperCase()}${e.peer ? " " + e.peer : ""}${e.addr && e.addr !== e.peer ? " (" + e.addr + ")" : ""}: ${e.state}${e.role ? " " + e.role : ""}`), ...ex.map(c => c.tip).filter(Boolean)].join("\n");
        const id = "chip:" + key;
        const flashing = (PEERS.flash.get(id) || 0) > now;

        const maxChars = Math.max(...lines.map(s => s.length));
        const bw = Math.max(28, maxChars * 5.6 + 10) * invK;
        const lineH = 11.5 * invK;
        const bh = (lines.length * 11.5 + 6) * invK;

        // along the link from the router: 68 px, or far enough that a wide chip (a route-map's rules, an ACL probe's
        // rule) clears the router's own circle, the box's half-extent along the link counted; at most 45 % of the link
        const p = meA.pt, q = otA.pt;
        const d = Math.hypot(q[0] - p[0], q[1] - p[1]) || 1, ux = Math.abs(q[0] - p[0]) / d, uy = Math.abs(q[1] - p[1]) / d;
        const clear = (nodeRadius(w.node) + 6) * invK + ux * bw / 2 + uy * bh / 2;
        const t = Math.min(0.45, Math.max(68 * invK, clear) / d);
        const cx = p[0] + (q[0] - p[0]) * t;
        const cy = p[1] + (q[1] - p[1]) * t;

        const cg = el("g", {class: `vl-chip ${lvl}${flashing ? " flash" : ""}`, "data-chip": key}, gChips);
        el("title", {}, cg).textContent = tip;
        const rect = el("rect", {
          x: (cx - bw / 2).toFixed(1), y: (cy - bh / 2).toFixed(1),
          width: bw.toFixed(1), height: bh.toFixed(1),
          rx: (4 * invK).toFixed(2), ry: (4 * invK).toFixed(2),
        }, cg);
        const txt = el("text", {x: cx.toFixed(1), y: (cy - ((lines.length - 1) * lineH) / 2).toFixed(1)}, cg);
        lines.forEach((line, i) => {
          const sp = el("tspan", {x: cx.toFixed(1), dy: i === 0 ? "0" : lineH.toFixed(2)}, txt);
          sp.textContent = line;
        });
        // Tighten rect to actual rendered text width if measurable
        try {
          const bb = txt.getBBox();
          if (bb.width > 0) {
            const padX = 5 * invK, padY = 3 * invK;
            rect.setAttribute("x", (bb.x - padX).toFixed(1));
            rect.setAttribute("y", (bb.y - padY).toFixed(1));
            rect.setAttribute("width", (bb.width + padX * 2).toFixed(1));
            rect.setAttribute("height", (bb.height + padY * 2).toFixed(1));
          }
        } catch {}
        cg.addEventListener("mouseenter", ev => showChipTip(ev, tip));
        cg.addEventListener("mousemove", ev => showChipTip(ev, tip));
        cg.addEventListener("mouseleave", () => { const tEl = $("#vTip"); if (tEl) tEl.hidden = true; });
      }

      // Non-adjacent sessions (iBGP, NTP client -> server)
      const sess = {};
      for (const s of pd.sessions || []) {
        if (!LAYERS.peer[s.proto]) continue;
        if (!V.nodes[s.a] || !V.nodes[s.b]) continue;
        const [a, b] = [s.a, s.b].sort();
        const sk = `sess:${s.proto}:${a}:${b}`;
        const v = sess[sk] ||= {a, b, proto: s.proto, sl: "", tl: "", lv: [], ntpDir: null};
        const pUp = s.proto.toUpperCase();
        const txt = String(s.state || "").toUpperCase().startsWith(pUp) ? s.state : `${pUp} ${s.state}`;
        if (s.a === a) v.sl = txt; else v.tl = txt;
        if (s.proto === "ntp" && String(s.state || "").startsWith("NTP")) v.ntpDir = [s.a, s.b];
        v.lv.push(s.level);
      }
      for (const s of extraSess) {   // a VXLAN tunnel: each end's VNIs by that end
        if (!V.nodes[s.a] || !V.nodes[s.b]) continue;
        sess[`sess:vxlan:${s.a}:${s.b}:${s.n}`] = {a: s.a, b: s.b, proto: "vxlan", sl: s.aText, tl: s.bText, lv: [s.level], ntpDir: null};
      }
      for (const v of Object.values(sess)) {
        const aA = anchorOf(v.a), bA = anchorOf(v.b);
        if (aA.group || bA.group || aA.key === bA.key) continue;
        const [p1, p2, ux, uy] = trimSegment(aA.pt, bA.pt, nodeRadius(v.a) + 3, nodeRadius(v.b) + 3);
        const off = 38 * invK;
        const mx = (p1[0] + p2[0]) / 2 - uy * off;
        const my = (p1[1] + p2[1]) / 2 + ux * off;
        const lvl = worst(v.lv);
        const cls = lvl === "up" ? "up" : lvl === "progress" ? "progress" : lvl === "steady" ? "steady" : "";
        el("path", {
          class: `vl-sess ${cls}`, "data-sess": `${v.proto}:${v.a}:${v.b}`,
          d: `M ${p1[0].toFixed(1)},${p1[1].toFixed(1)} Q ${mx.toFixed(1)},${my.toFixed(1)} ${p2[0].toFixed(1)},${p2[1].toFixed(1)}`,
        }, gSess);
        // Arrowhead for NTP client -> server
        if (v.ntpDir) {
          const toB = v.ntpDir[1] === v.b;
          const tipPt = toB ? p2 : p1;
          const tang = toB ? Math.atan2(p2[1] - my, p2[0] - mx) : Math.atan2(p1[1] - my, p1[0] - mx);
          const col = lvl === "up" ? css("--ok") : lvl === "progress" ? css("--warn") : lvl === "steady" ? css("--accent") : css("--muted");
          drawArrow(gSess, tipPt[0], tipPt[1], tang, 6.5 * invK, col);
        }
        if (v.sl) {
          const lp = quadPoint(p1, [mx, my], p2, 0.25);
          const t = el("text", {class: "vl-sess-lbl", x: lp[0].toFixed(1), y: lp[1].toFixed(1)}, gSess);
          t.textContent = v.sl;
        }
        if (v.tl) {
          const lp = quadPoint(p1, [mx, my], p2, 0.75);
          const t = el("text", {class: "vl-sess-lbl", x: lp[0].toFixed(1), y: lp[1].toFixed(1)}, gSess);
          t.textContent = v.tl;
        }
      }
    }

    // 5. Active flood packet dots
    renderFloodPkts(gFlood, invK);

    renderFlowBox();
    drawLegend();
    routeMsg();
  }

  // ------------------------------------------------------------------ flood packet animation
  function renderFloodPkts(gFlood, invK) {
    if (!floodPkts.length) return;
    const now = performance.now();
    floodPkts = floodPkts.filter(p => now < p.end);
    for (const p of floodPkts) {
      const a = anchorOf(p.from), b = anchorOf(p.to);
      if (a.group || b.group || a.key === b.key) continue;
      const frac = Math.max(0, Math.min(1, (now - p.start) / (p.end - p.start)));
      const x = a.pt[0] + (b.pt[0] - a.pt[0]) * frac;
      const y = a.pt[1] + (b.pt[1] - a.pt[1]) * frac;
      const g = el("g", {class: "vl-pkt"}, gFlood);
      el("circle", {cx: x.toFixed(1), cy: y.toFixed(1), r: (5.5 * invK).toFixed(2), fill: p.color}, g);
      const t = el("text", {x: x.toFixed(1), y: (y - 9 * invK).toFixed(1), fill: p.color}, g);
      t.textContent = p.label;
    }
  }

  let floodAnimRaf = 0;
  function stepFloodAnim() {
    floodAnimRaf = 0;
    const gFlood = $("#vLayers .vl-flood-g");
    if (!gFlood || !floodPkts.length || !isVisible()) return;
    $$(".vl-pkt", gFlood).forEach(e => e.remove());
    const invK = 1 / Math.max(0.08, V.view.k || 1);
    renderFloodPkts(gFlood, invK);
    if (floodPkts.length) floodAnimRaf = requestAnimationFrame(stepFloodAnim);
  }

  function sendFloodPacket(from, to, label, color, dur = 600) {
    const start = performance.now();
    floodPkts.push({from, to, label, color, start, end: start + dur});
    if (!floodAnimRaf) floodAnimRaf = requestAnimationFrame(stepFloodAnim);
  }

  // ------------------------------------------------------------------ polling loops (only when running & visible & layer on)
  async function overlayTick() {
    clearTimeout(overlayTimer);
    overlayTimer = null;
    if (!V.lab || !isVisible()) return;
    if (!isRunning()) {
      const had = linkStates || flowData.length || PEERS.last;
      linkStates = null; prevCounters = null; linkLoad = {}; flowData = []; PEERS.last = null; PEERS.prev = {}; clearTimeout(PEERS.anim); PEERS.anim = PEERS.pending = PEERS.seen = null;
      if (had) renderLayers();
      overlayTimer = setTimeout(overlayTick, 2000);
      return;
    }

    const mode = ovlMode();
    const needLinks = mode !== "off";
    const needFlows = mode === "flows";
    const needPeers = showPeers();

    if (needLinks || needPeers || needFlows) {
      const [ls, pd, fl] = await TL.poll(api, base(), {links: needLinks, peers: needPeers, flows: needFlows});
      if (ls) applyLinkStates(ls);
      if (pd && showPeers()) showPeerPoll(pd);
      if (fl) flowData = fl;
      renderLayers();
    }
    pollOverlays();

    if (isVisible()) overlayTimer = setTimeout(overlayTick, refreshMs());
  }

  async function switchTick() {
    clearTimeout(switchTimer);
    switchTimer = null;
    if (!V.lab || !isVisible()) return;
    const hasHost = (V.lab.nodes || []).some(n => n.kind === "host");
    if (!hasHost) return;
    if (!isRunning()) {
      if (Object.keys(SWITCHES).length) { SWITCHES = {}; prevPortStates = {}; renderLayers(); }
      switchTimer = setTimeout(switchTick, 3000);
      return;
    }
    if (ovlMode() !== "off") {
      const swData = await TL.fetchSwitches(api, base());
      if (swData) { applySwitchStates(swData); renderLayers(); }
    }
    if (isVisible()) {
      const wait = Math.max(Object.keys(SWITCHES).length ? 2000 : 3000, refreshMs());
      switchTimer = setTimeout(switchTick, wait);
    }
  }

  async function floodTick() {
    clearTimeout(floodTimer);
    floodTimer = null;
    if (!V.lab || !isVisible()) return;
    if (!floodBusy && isRunning() && Object.keys(SWITCHES).length && ovlMode() !== "off") {
      floodBusy = true;
      try {
        const r = await TL.fetchFloods(api, base(), floodSince);
        const fresh = floodSince ? (r.floods || []) : [];
        floodSince = r.now || floodSince;
        for (const f of TL.recentFloods(fresh)) {
          const {color, label} = TL.floodStyle(f, vlanColor);
          if (!closedHolder(f.node)) {
            floodingNodes.set(f.node, Date.now() + 1800);
            renderLayers();
            setTimeout(() => {
              if ((floodingNodes.get(f.node) || 0) <= Date.now()) { floodingNodes.delete(f.node); renderLayers(); }
            }, 1850);
          }
          const fan = () => (f.to || []).forEach(t => sendFloodPacket(f.node, t, label, color, 600));
          if (f.from) { sendFloodPacket(f.from, f.node, f.proto || label, color, 600); setTimeout(fan, 600); }
          else fan();
        }
      } catch {} finally { floodBusy = false; }
    }
    if (isVisible()) floodTimer = setTimeout(floodTick, 1000);
  }

  function startPolling() {
    if (!isVisible()) return;
    if (!overlayTimer) overlayTick();
    if (!switchTimer) switchTick();
    if (!floodTimer) floodTick();
  }

  function stopPolling() {
    clearTimeout(overlayTimer); overlayTimer = null;
    clearTimeout(switchTimer); switchTimer = null;
    clearTimeout(floodTimer); floodTimer = null;
  }

  // Smooth dash animation for active link load & traffic flow lanes
  setInterval(() => {
    if (!isVisible() || !isRunning()) return;
    const anims = $$("#vLayers .vl-anim");
    if (!anims.length) return;
    dashOffset = (dashOffset + 1.5) % 1000;
    const invK = 1 / Math.max(0.08, V.view.k || 1);
    for (const elA of anims) {
      const dir = +(elA.dataset.dir || -1);
      const speed = +(elA.dataset.speed || 1);
      elA.style.strokeDashoffset = (dashOffset * dir * speed * invK).toFixed(1);
    }
  }, 50);

  // ------------------------------------------------------------------ UI wiring
  function mountUI() {
    const tools = $("#vMap .maptools");
    const map = $("#vMap");
    if (!tools || !map) return;

    // Layers ▾ button + menu inside .maptools
    const wrap = document.createElement("div");
    wrap.className = "vlay-wrap";
    wrap.innerHTML = `<button class="layersBtn" title="Choose what the topology shows">Layers ▾</button>
      <div class="menu layers" hidden>${layersMenuHtml()}</div>`;
    tools.appendChild(wrap);

    const btn = $(".layersBtn", wrap);
    const lm = $(".menu.layers", wrap);
    btn.onclick = e => {
      e.stopPropagation(); lm.hidden = !lm.hidden;
      if (!lm.hidden) { lm.innerHTML = layersMenuHtml(); routeMsg(); }   // the lab's nodes for the route pickers
    };
    lm.addEventListener("click", e => { if (e.target.closest("[data-probe]")) sendProbe(); });
    document.addEventListener("click", e => { if (!wrap.contains(e.target)) lm.hidden = true; });
    document.addEventListener("keydown", e => { if (e.key === "Escape") lm.hidden = true; });

    lm.addEventListener("change", e => {
      const i = e.target;
      const before = {...LAYERS, peer: {...LAYERS.peer}};
      if (i.name === "links") LAYERS.links = i.value;
      else if (i.dataset.route) {
        LAYERS.route = {...(LAYERS.route || {}), [i.dataset.route]: i.dataset.route === "on" ? i.checked : i.value};
        if (i.dataset.route !== "proto" && i.dataset.route !== "port") { ROUTE.key = ""; ACL.res = null; ACL.chips = []; }
        const port = $(".probeRow input", lm); if (port) port.hidden = (LAYERS.route.proto || "icmp") === "icmp";
      }
      else if (i.dataset.peer) LAYERS.peer[i.dataset.peer] = i.checked;
      else if (i.dataset.k) { LAYERS[i.dataset.k] = i.checked; if (i.dataset.k === "rmap") RM.at = 0; if (i.dataset.k === "vxlan") VX.at = 0; }
      saveLayers();

      if (before.links !== LAYERS.links) {
        prevCounters = null;
        linkLoad = {};
        focusFlowId = null;
      }
      if (!showPeers()) { PEERS.prev = {}; }
      legendLast = null;
      renderLayers();
      overlayTick();
      if (LAYERS.links === "vlans") switchTick();
    });

    // Floating Top flows, VLAN empty note, and Legend inside #vMap
    const fb = document.createElement("div");
    fb.id = "vFlowBox";
    fb.className = "float flowbox vlay-flowbox";
    map.appendChild(fb);

    const vn = document.createElement("div");
    vn.id = "vVlanNote";
    vn.className = "float vlay-vnote";
    vn.hidden = true;
    map.appendChild(vn);

    const leg = document.createElement("div");
    leg.id = "vLegend";
    leg.className = "float legend vlay-legend folded";
    map.appendChild(leg);

    // Redraw overlays when zooming or toggling Real path
    const svg = $("#vSvg");
    if (svg) {
      svg.addEventListener("wheel", () => {
        if (zoomRaf) return;
        zoomRaf = requestAnimationFrame(() => { zoomRaf = 0; renderLayers(); });
      }, {passive: true});
    }
    const fitBtn = $("#vFit");
    if (fitBtn) fitBtn.addEventListener("click", () => setTimeout(() => renderLayers(), 50));
    const liveBtn = $("#vLive");
    if (liveBtn) liveBtn.addEventListener("click", () => setTimeout(() => renderLayers(), 0));

    document.addEventListener("visibilitychange", () => {
      if (isVisible()) startPolling();
      else stopPolling();
    });

    // Sync if another tab/panel (e.g. main GUI) changes pyite.layers
    window.addEventListener("storage", e => {
      if (e.key === LAB_KEY()) {   // the workspace changed this lab's route ends (its Layers menu, right-click ▸ Route path)
        try { const own = JSON.parse(e.newValue || "null"); if (own?.route) { LAYERS.route = {...LAYERS_DEFAULT.route, ...own.route}; ROUTE.key = ""; lm.innerHTML = layersMenuHtml(); renderLayers(); overlayTick(); } } catch {}
        return;
      }
      if (e.key !== LAYERS_KEY) return;
      try {
        Object.assign(LAYERS, TL.merge(LAYERS_DEFAULT, JSON.parse(e.newValue || "{}")));
        lm.innerHTML = layersMenuHtml();
        legendLast = null;
        renderLayers();
        overlayTick();
      } catch {}
    });
  }

  // Register on viewer.js extension point
  EXT.map.push(world => {
    renderLayers(world);
    if (V.lab && !overlayTimer && isVisible()) startPolling();
  });

  mountUI();
})();
