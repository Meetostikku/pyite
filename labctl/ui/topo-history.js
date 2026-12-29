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
  const fmtAgo = s => { s = Math.max(0, s); return `-${Math.floor(s / 60)}:${(s % 60).toFixed(1).padStart(4, "0")}`; };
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
  // One exchange: consecutive packets of the same protocol, each within 1 s of the last (an OSPF
  // adjacency coming up, a DHCP handshake, an ARP request and its reply). Returns [[first, last], …].
  function histExchanges(evs) {
    const out = [];
    evs.forEach((e, i) => {
      const g = out[out.length - 1];
      if (g && evs[g[1]].proto === e.proto && e.t - evs[g[1]].t <= 1) g[1] = i; else out.push([i, i]);
    });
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
    histEvents, histExchanges, histGroup, onLinks,
    fetchHistory, recordData, loadDecode,
  };
})();
