// topo-history.js: the flow history (ICD §8.7), the parts that don't depend on a page's own panel: colors,
// time and link labels, the event filters and grouping, recording and decoding. The workspace's Flows panel
// (app.js, History mode) and the viewer's History tab (viewer-history.js) both load it and draw their own.
// A page keeps its state in one object (app.js HIST, viewer-history.js VH) with at least
// {data, proto, link, kind, zoom, playing, dec, recUntil}; the functions here read and fill it.
// Everything is under window.PyiteTopo.history.
"use strict";

(() => {
  const PROTO_COLORS = ["#1c7ed6", "#2b8a3e", "#e8590c", "#ae3ec9", "#0c8599", "#d6336c", "#5c940d", "#f08c00"];
  const protoColor = p => { let h = 0; for (const c of String(p || "").split(" ")[0]) h = (h * 31 + c.charCodeAt(0)) >>> 0; return PROTO_COLORS[h % PROTO_COLORS.length]; };
  // rounded to a tenth before the minutes are split off: 119.97 s is -2:00.0, not -1:60.0 (#2958)
  const fmtAgo = s => { s = Math.round(Math.max(0, s) * 10) / 10; const m = Math.floor(s / 60); return `-${m}:${(s - m * 60).toFixed(1).padStart(4, "0")}`; };
  // "r1:eth1--r2:eth1" -> "r1–r2"
  const linkShort = id => {
    const parts = String(id || "").split("--");
    return parts.length < 2 ? String(id || "") : `${parts[0].split(":")[0]}–${parts[1].split(":")[0]}`;
  };
  const exKey = e => `${e.t}|${e.proto}`;

  // the recorded events that pass the page's filters (protocol, link, control/data, zoomed time range)
  const histEvents = st => (st.data?.events || []).filter(e =>
    (!st.proto || e.proto === st.proto) && (!st.link || e.link === st.link) &&
    (st.kind === "all" || (st.kind === "control") === e.control) &&
    (!st.zoom || (e.t >= st.zoom[0] && e.t <= st.zoom[1])));
  // One conversation (ROADMAP "smarter grouping by conversation"): the packets that belong together, each
  // within 1 s of the conversation's last one. Who it is between: a DHCP exchange by its transaction ID; any
  // other protocol by the two that talk (an OSPF neighbor, an ARP request and its reply, one ping). A packet
  // to a group address (OSPF hellos to 224.0.0.5, broadcasts) belongs to the two ends of its link.
  const GROUP_ADDR = /^(22[4-9]|23\d|255)\.|^ff[0-9a-f]{2}:/i;
  function convKey(e) {
    const p = String(e.proto || "").split(" ")[0].toUpperCase();
    if (p === "DHCP" || p === "BOOTP") {
      const x = /Transaction ID (0x[0-9a-f]+)/i.exec(e.info || "");
      if (x) return {key: `DHCP|${x[1].toLowerCase()}`, label: `xid ${x[1].toLowerCase()}`};
    }
    const pair = !e.dst || GROUP_ADDR.test(e.dst) ? [e.from, e.to] : [e.src, e.dst];
    const two = pair.map(v => String(v ?? "")).sort();
    return {key: `${p}|${two.join("|")}`, label: two.filter(Boolean).join(" ↔ ")};
  }
  // Returns [{idx: [event indexes], label, frames}] in the order of each conversation's first packet; the
  // indexes of two conversations may interleave (two OSPF neighbors coming up at once each get their own row).
  // frames: idx in frames, each one frame with its copies on other links (as histGroup: same protocol and info
  // within 5 ms), so a DHCP exchange the recorder saw on the client's and the server's link is four, not eight.
  function histConversations(evs) {
    const out = [], open = new Map();   // key -> its conversation while it is still going
    evs.forEach((e, i) => {
      const {key, label} = convKey(e), g = open.get(key);
      if (g && e.t - evs[g.idx[g.idx.length - 1]].t <= 1) g.idx.push(i);
      else { const n = {idx: [i], label}; out.push(n); open.set(key, n); }
    });
    for (const g of out) {
      g.frames = [];
      for (const i of g.idx) {
        const e = evs[i], f = g.frames.find(f => e.t - evs[f[0]].t < 0.005 && evs[f[0]].info === e.info && evs[f[0]].proto === e.proto
                                                && !f.some(j => evs[j].link === e.link));
        if (f) f.push(i); else g.frames.push([i]);
      }
    }
    return out;
  }
  // the same frame seen on several links within a few ms: one flooded or forwarded frame
  function histGroup(all, i) {
    const e = all[i], out = [i];
    for (let j = i + 1; j < all.length && all[j].t - e.t < 0.005; j++) if (all[j].info === e.info && all[j].proto === e.proto) out.push(j);
    return out;
  }
  // is the event on one of the lab's links (by id, or by "a:if--b:if")
  const onLinks = (links, e) => links.some(l => l.id === e.link || `${l.a}:${l.a_if}--${l.b}:${l.b_if}` === e.link);

  // api is the page's own fetch; base is "/labs/<id>" as the page writes it.
  // Loads the history into st.data (or {events: [], error}); true when it loaded.
  async function fetchHistory(api, base, st) {
    try { st.data = await api(`${base}/history`); st.recUntil = (st.data.recording_until || 0) * 1000; return true; }
    catch (e) { st.data = {events: [], error: e.message}; return false; }
  }
  // records every packet's headers for seconds; sets st.recUntil
  async function recordData(post, base, st, seconds) {
    const r = await post(`${base}/record`, {seconds});
    st.recUntil = (r.until || 0) * 1000;
  }
  // decodes one packet into st.dec ({pk} while it loads, then {pk, text} or {pk, err}), then after(e)
  function loadDecode(api, base, st, e, after) {
    if (!e?.pk || st.playing || (st.dec && st.dec.pk === e.pk)) return;
    st.dec = {pk: e.pk};
    api(`${base}/decode?pk=${encodeURIComponent(e.pk)}&t=${e.t}`)
      .then(r => { st.dec = {pk: e.pk, text: r.text}; }, err => { st.dec = {pk: e.pk, err: err.message}; })
      .then(() => after(e));
  }

  window.PyiteTopo = window.PyiteTopo || {};
  window.PyiteTopo.history = {
    PROTO_COLORS, protoColor, fmtAgo, linkShort, exKey,
    histEvents, histConversations, convKey, histGroup, onLinks,
    fetchHistory, recordData, loadDecode,
  };
})();
