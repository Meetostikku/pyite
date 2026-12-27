// viewer-history.js: Flows History sidebar tab and SVG packet replay for the viewer.
// Ported from components.flows (History mode) in app.js. Registers through EXT in viewer.js.
"use strict";

(() => {
  const PROTO_COLORS = ["#1c7ed6", "#2b8a3e", "#e8590c", "#ae3ec9", "#0c8599", "#d6336c", "#5c940d", "#f08c00"];
  const protoColor = p => {
    let h = 0;
    for (const c of String(p || "").split(" ")[0]) h = (h * 31 + c.charCodeAt(0)) >>> 0;
    return PROTO_COLORS[h % PROTO_COLORS.length];
  };
  const fmtAgo = s => {
    s = Math.max(0, s);
    return `-${Math.floor(s / 60)}:${(s % 60).toFixed(1).padStart(4, "0")}`;
  };
  const linkShort = id => {
    const parts = String(id || "").split("--");
    if (parts.length < 2) return String(id || "");
    return `${parts[0].split(":")[0]}–${parts[1].split(":")[0]}`;
  };
  const exKey = e => `${e.t}|${e.proto}`;

  const VH = {
    data: null,
    sel: -1,
    proto: "",
    link: "",
    kind: "all",
    playing: null,
    timer: null,
    recTimer: null,
    recUntil: 0,
    speed: 1,
    zoom: null,
    group: true,
    open: new Set(),
    dec: null,
    loading: false,
    scrollTop: 0,
    scrollSel: false,
  };

  // Active SVG packet animations on the map: [{id, from, to, label, color, start, dur, linger}]
  const PKTS = [];
  let pktSeq = 0;
  let pktRaf = null;

  const isRunning = () => !!(V.startup && V.startup.running);

  function histEvents() {
    return (VH.data?.events || []).filter(e =>
      (!VH.proto || e.proto === VH.proto) &&
      (!VH.link || e.link === VH.link) &&
      (VH.kind === "all" || (VH.kind === "control") === e.control) &&
      (!VH.zoom || (e.t >= VH.zoom[0] && e.t <= VH.zoom[1]))
    );
  }

  // Consecutive packets of the same protocol within 1 s (OSPF adjacency, DHCP handshake, ARP req/rep).
  function histExchanges(evs) {
    const out = [];
    evs.forEach((e, i) => {
      const g = out[out.length - 1];
      if (g && evs[g[1]].proto === e.proto && e.t - evs[g[1]].t <= 1) g[1] = i;
      else out.push([i, i]);
    });
    return out;
  }

  // Same frame seen on several links within 5 ms: one flooded or forwarded frame.
  function histGroup(all, i) {
    const e = all[i], out = [i];
    for (let j = i + 1; j < all.length && all[j].t - e.t < 0.005; j++) {
      if (all[j].info === e.info && all[j].proto === e.proto) out.push(j);
    }
    return out;
  }

  function histStop() {
    clearTimeout(VH.playing);
    VH.playing = null;
  }

  function stopTimers() {
    clearInterval(VH.timer);
    VH.timer = null;
    clearInterval(VH.recTimer);
    VH.recTimer = null;
  }

  function ensureRecTimer() {
    if ((VH.recUntil || 0) <= Date.now()) {
      clearInterval(VH.recTimer);
      VH.recTimer = null;
      return;
    }
    if (VH.recTimer) return;
    VH.recTimer = setInterval(() => {
      if (V.tab !== "history") {
        clearInterval(VH.recTimer);
        VH.recTimer = null;
        return;
      }
      const btn = $("#vSideBody .vh-recdata");
      const rec = (VH.recUntil || 0) > Date.now() ? Math.ceil((VH.recUntil - Date.now()) / 1000) : 0;
      if (btn) {
        btn.textContent = rec
          ? `⏺ Recording data… ${Math.floor(rec / 60)}:${String(rec % 60).padStart(2, "0")}`
          : "⏺ Record data 2 min";
        btn.classList.toggle("recording", rec > 0);
      }
      if (!rec) {
        clearInterval(VH.recTimer);
        VH.recTimer = null;
      }
    }, 1000);
  }

  function redraw() {
    if (V.tab !== "history") return;
    const list = $("#vSideBody .vh-evlist");
    if (list) VH.scrollTop = list.scrollTop;
    renderSide();
  }

  async function loadHist() {
    if (!LAB_ID || VH.loading) return;
    VH.loading = true;
    try {
      VH.data = await api(`/labs/${encodeURIComponent(LAB_ID)}/history`);
      VH.recUntil = (VH.data.recording_until || 0) * 1000;
      ensureRecTimer();
    } catch (e) {
      VH.data = {events: [], error: e.message};
    } finally {
      VH.loading = false;
    }
    if (V.tab === "history") redraw();
  }

  async function recordData(seconds) {
    if (!isRunning()) return alert("Start the lab first.");
    const r = await post(`/labs/${encodeURIComponent(LAB_ID)}/record`, {seconds});
    VH.recUntil = (r.until || 0) * 1000;
    ensureRecTimer();
    redraw();
  }

  function loadDecode(e) {
    if (!e?.pk || VH.playing || (VH.dec && VH.dec.pk === e.pk)) return;
    VH.dec = {pk: e.pk};
    api(`/labs/${encodeURIComponent(LAB_ID)}/decode?pk=${encodeURIComponent(e.pk)}&t=${e.t}`)
      .then(r => { VH.dec = {pk: e.pk, text: r.text}; }, err => { VH.dec = {pk: e.pk, err: err.message}; })
      .then(() => {
        if (V.tab === "history" && histEvents()[VH.sel]?.pk === e.pk) redraw();
      });
  }

  // ---------------------------------------------------------------------------
  // SVG packet animation on the viewer map (EXT.map)
  // ---------------------------------------------------------------------------
  function easeInOutSine(t) {
    return -(Math.cos(Math.PI * t) - 1) / 2;
  }

  function drawHistPkts() {
    const G = $("#vHistPkts");
    if (!G) return;
    G.innerHTML = "";
    const now = performance.now();
    const k = 1 / (V.view.k || 1);
    for (let i = PKTS.length - 1; i >= 0; i--) {
      const p = PKTS[i];
      const elapsed = now - p.start;
      if (elapsed >= p.dur + p.linger) {
        PKTS.splice(i, 1);
        continue;
      }
      if (!V.nodes[p.from] || !V.nodes[p.to]) {
        PKTS.splice(i, 1);
        continue;
      }
      const a = anchorOf(p.from);
      const b = anchorOf(p.to);
      const rawT = Math.min(1, Math.max(0, elapsed / p.dur));
      const t = easeInOutSine(rawT);
      const fade = elapsed > p.dur ? Math.max(0, 1 - (elapsed - p.dur) / p.linger) : 1;

      if (a.key === b.key) {
        // Both endpoints are inside the same closed group box: pulse at the box centre
        const r = (10 + 14 * t) * k;
        el("circle", {
          class: "vh-pkt-halo",
          cx: a.pt[0], cy: a.pt[1], r: r.toFixed(2),
          fill: p.color, opacity: (0.45 * fade).toFixed(3),
        }, G);
        continue;
      }

      const x = a.pt[0] + (b.pt[0] - a.pt[0]) * t;
      const y = a.pt[1] + (b.pt[1] - a.pt[1]) * t;

      el("line", {
        class: "vh-pkt-link",
        x1: a.pt[0], y1: a.pt[1], x2: b.pt[0], y2: b.pt[1],
        stroke: p.color, opacity: (0.55 * fade).toFixed(3),
      }, G);
      el("circle", {
        class: "vh-pkt-halo",
        cx: x.toFixed(2), cy: y.toFixed(2), r: (14 * k).toFixed(2),
        fill: p.color, opacity: (0.28 * fade).toFixed(3),
      }, G);
      el("circle", {
        class: "vh-pkt-dot",
        cx: x.toFixed(2), cy: y.toFixed(2), r: (6.5 * k).toFixed(2),
        fill: p.color, opacity: fade.toFixed(3),
      }, G);
      if (p.label) {
        const lbl = el("text", {
          class: "vh-pkt-lbl",
          x: x.toFixed(2), y: (y - 11 * k).toFixed(2),
          "text-anchor": "middle",
          opacity: fade.toFixed(3),
        }, G);
        lbl.textContent = p.label;
      }
    }
  }

  function tickPkts() {
    drawHistPkts();
    if (PKTS.length) {
      pktRaf = requestAnimationFrame(tickPkts);
    } else {
      pktRaf = null;
    }
  }

  function histSend(e) {
    if (!e || !V.links || !V.nodes) return;
    const hasLink = V.links.some(l => l.id === e.link || `${l.a}:${l.a_if}--${l.b}:${l.b_if}` === e.link);
    if (!hasLink || !V.nodes[e.from] || !V.nodes[e.to]) return;
    PKTS.push({
      id: ++pktSeq,
      from: e.from,
      to: e.to,
      label: e.proto || "",
      color: protoColor(e.proto),
      start: performance.now(),
      dur: 600,
      linger: 250,
    });
    if (!pktRaf) pktRaf = requestAnimationFrame(tickPkts);
  }

  EXT.map.push(world => {
    el("g", {id: "vHistPkts", class: "vh-pkts"}, world);
    if (PKTS.length) drawHistPkts();
  });

  // ---------------------------------------------------------------------------
  // Sidebar rendering
  // ---------------------------------------------------------------------------
  function headerHtml() {
    const rec = (VH.recUntil || 0) > Date.now() ? Math.ceil((VH.recUntil - Date.now()) / 1000) : 0;
    const label = rec
      ? `⏺ Recording data… ${Math.floor(rec / 60)}:${String(rec % 60).padStart(2, "0")}`
      : "⏺ Record data 2 min";
    return `<div class="vh-bar">
      <button class="vh-recdata${rec ? " recording" : ""}" title="Record every packet's headers on every link, so data traffic shows in History too">${label}</button>
      <a class="vh-btn" href="/api/labs/${encodeURIComponent(LAB_ID)}/history.pcap" download title="Everything recorded, as a pcap for Wireshark">⤓ pcap</a>
    </div>`;
  }

  function histHtml() {
    const d = VH.data;
    if (!d) {
      return `<div class="vh-root">${headerHtml()}<div class="empty">Loading history…</div></div>`;
    }
    if (VH.zoom && (VH.zoom[1] < d.start || VH.zoom[0] > d.now)) VH.zoom = null;
    const [t0, t1] = VH.zoom || [d.start || 0, d.now || 0];
    const span = Math.max(t1 - t0, 1e-3);
    const evs = histEvents();
    const X = t => ((t - t0) / span * 1000).toFixed(1);
    const protos = [...new Set((d.events || []).map(e => e.proto))].sort();
    const links = [...new Set((d.events || []).map(e => e.link))].sort();
    if (VH.sel >= evs.length) VH.sel = -1;
    const sel = evs[VH.sel];

    const ticks = evs.map((e, i) =>
      `<line x1="${X(e.t)}" x2="${X(e.t)}" y1="${e.control ? 2 : 12}" y2="${e.control ? 20 : 30}" stroke="${protoColor(e.proto)}" stroke-width="${i === VH.sel ? 4 : 1.5}" data-i="${i}"/>`
    ).join("");
    const cursor = sel
      ? `<line x1="${X(sel.t)}" x2="${X(sel.t)}" y1="0" y2="32" stroke="var(--ink)" stroke-width="2"/>`
      : "";

    const row = (e, i, cls = "") => {
      const tip = `${e.src || ""} → ${e.dst || ""}${e.info ? " · " + e.info : ""}`;
      return `<div class="vh-ev${cls}${i === VH.sel ? " sel" : ""}" data-i="${i}" title="${esc(tip)}">
        <div class="vh-r1">
          <span class="vh-t muted">${fmtAgo(d.now - e.t)}</span>
          <span class="vh-proto"><span class="sw" style="background:${protoColor(e.proto)}"></span>${esc(e.proto)}${e.control ? "" : ' <span class="pill">data</span>'}</span>
          <span class="vh-lk muted">${esc(linkShort(e.link))}</span>
        </div>
        <div class="vh-r2">
          <span class="vh-addr">${esc(e.src)} → ${esc(e.dst || "")}</span>
          <span class="vh-info muted">${esc(e.info)}</span>
        </div>
      </div>`;
    };

    let rows;
    if (!VH.group) {
      rows = evs.map((e, i) => row(e, i)).join("");
    } else {
      rows = histExchanges(evs).map(([a, b]) => {
        if (a === b) return row(evs[a], a);
        const k = exKey(evs[a]);
        const open = VH.open.has(k) || (VH.sel >= a && VH.sel <= b);
        const ls = [...new Set(evs.slice(a, b + 1).map(e => linkShort(e.link)))];
        const dur = evs[b].t - evs[a].t;
        const durStr = dur < 1 ? `${Math.round(dur * 1000)} ms` : `${dur.toFixed(1)} s`;
        return `<div class="vh-grp${open ? " open" : ""}" data-k="${esc(k)}" data-a="${a}" data-b="${b}" title="${esc(evs[a].info || "")}">
          <div class="vh-r1">
            <span class="vh-t muted">${fmtAgo(d.now - evs[a].t)}</span>
            <span class="vh-proto"><span class="caret">${open ? "▾" : "▸"}</span><span class="sw" style="background:${protoColor(evs[a].proto)}"></span>${esc(evs[a].proto)} <b>×${b - a + 1}</b></span>
            <span class="vh-lk muted">${esc(ls.length > 2 ? `${ls.length} links` : ls.join(", "))}</span>
          </div>
          <div class="vh-r2">
            <span class="vh-dur muted">${durStr}</span>
            <span class="vh-info muted">${esc(evs[a].info)}</span>
          </div>
        </div>` + (open ? evs.slice(a, b + 1).map((e, j) => row(e, a + j, " member")).join("") : "");
      }).join("");
    }

    const dec = sel && VH.dec && VH.dec.pk === sel.pk ? VH.dec : null;
    const decodeHtml = !sel ? "" : `<div class="vh-decode">
      <div class="vh-dhead">
        <b>Packet decode</b>
        <span class="muted vh-dmeta">${esc(sel.proto)} · ${esc(linkShort(sel.link))}, ${fmtAgo(d.now - sel.t)}</span>
        <button class="icon dx" aria-label="Close the decode" data-tip>✕</button>
      </div>
      <pre>${VH.playing ? "Pause the replay to decode a packet." : !sel.pk ? "This packet can't be decoded." : !dec ? "Decoding…" : esc(dec.err || dec.text)}</pre>
    </div>`;

    const emptyMsg = d.error
      ? esc(d.error)
      : VH.zoom
        ? "No packets in the zoomed range."
        : isRunning()
          ? "Nothing recorded in the last 5 minutes yet. Protocol traffic (hellos, ARP, DHCP…) appears here as it happens; press Record data to include pings and other traffic."
          : "Start the lab: protocol traffic is recorded from the moment it starts.";

    return `<div class="vh-root${sel ? " has-dec" : ""}">
      ${headerHtml()}
      <div class="vh-tlwrap">
        <svg class="vh-timeline" viewBox="0 0 1000 32" preserveAspectRatio="none">
          <rect x="0" y="0" width="1000" height="32" fill="var(--code)"/>
          ${ticks}${cursor}
          <rect class="zr" x="0" y="0" width="0" height="32"/>
        </svg>
      </div>
      <div class="vh-axis muted">
        <span>${fmtAgo(d.now - t0)}</span>
        <span class="vh-axmid">${VH.zoom
          ? `zoomed to ${(t1 - t0).toFixed(1)} s · <a href="#" class="unzoom">show all</a>`
          : `<span class="tl-hint">drag timeline to zoom</span>`}</span>
        <span>${t1 >= d.now - 0.5 ? "now" : fmtAgo(d.now - t1)}</span>
      </div>
      <div class="vh-ctl">
        <button class="play">${VH.playing ? "⏸ Pause" : "▶ Replay"}</button>
        <select class="f-speed" title="Replay speed">${[0.5, 1, 2, 4].map(v => `<option value="${v}" ${v === VH.speed ? "selected" : ""}>${v}×</option>`).join("")}</select>
        <label class="vh-grplbl muted" title="Fold each exchange (packets of one protocol less than a second apart) into one row"><input type="checkbox" class="f-group" ${VH.group ? "checked" : ""}> group</label>
        <span class="vh-cnt muted">${evs.length} pkts${d.truncated ? " (newest)" : ""}</span>
      </div>
      <div class="vh-filters">
        <select class="f-proto" title="Filter by protocol"><option value="">all protocols</option>${protos.map(p => `<option ${p === VH.proto ? "selected" : ""}>${esc(p)}</option>`).join("")}</select>
        <select class="f-link" title="Filter by link"><option value="">all links</option>${links.map(l => `<option value="${esc(l)}" ${l === VH.link ? "selected" : ""}>${esc(linkShort(l))}</option>`).join("")}</select>
        <select class="f-kind" title="Filter by control or data plane">${["all", "control", "data"].map(k => `<option ${k === VH.kind ? "selected" : ""}>${k}</option>`).join("")}</select>
      </div>
      ${evs.length ? `<div class="vh-evlist">${rows}</div>` : `<div class="empty vh-empty">${emptyMsg}</div>`}
      ${decodeHtml}
    </div>`;
  }

  function histWire(body) {
    // Ensure polling timer is running while on the History tab
    if (!VH.timer) {
      VH.timer = setInterval(() => {
        if (V.tab !== "history") {
          stopTimers();
          histStop();
          return;
        }
        if (!VH.playing) loadHist();
      }, 5000);
    }
    ensureRecTimer();

    const recBtn = $(".vh-recdata", body);
    if (recBtn) recBtn.onclick = () => recordData(120).catch(e => alert(e.message));

    if (!VH.data) {
      loadHist();
      return;
    }

    const d = VH.data;
    const [t0, t1] = VH.zoom || [d.start || 0, d.now || 0];
    const span = Math.max(t1 - t0, 1e-3);

    // Restore scroll position or bring selected row into view
    const list = $(".vh-evlist", body);
    if (list) {
      list.scrollTop = VH.scrollTop;
      if (VH.scrollSel && VH.sel >= 0) {
        VH.scrollSel = false;
        $(`.vh-ev[data-i="${VH.sel}"]`, list)?.scrollIntoView({block: "nearest"});
      }
    }

    const select = (i, send = true, scroll = false) => {
      VH.sel = i;
      const e = histEvents()[i];
      if (!e) return;
      VH.scrollSel = scroll;
      loadDecode(e);
      redraw();
      if (send) histSend(e);
    };

    const sel = histEvents()[VH.sel];
    if (sel) loadDecode(sel);

    $$(".vh-ev", body).forEach(r => {
      r.onclick = () => { histStop(); select(+r.dataset.i, true, false); };
    });
    $$(".vh-grp", body).forEach(r => {
      r.onclick = () => {
        const k = r.dataset.k, a = +r.dataset.a, b = +r.dataset.b;
        if (r.classList.contains("open")) {
          VH.open.delete(k);
          if (VH.sel >= a && VH.sel <= b) VH.sel = -1;
        } else {
          VH.open.add(k);
        }
        redraw();
      };
    });

    const dx = $(".vh-decode .dx", body);
    if (dx) dx.onclick = () => { VH.sel = -1; redraw(); };

    const unz = $(".unzoom", body);
    if (unz) unz.onclick = ev => { ev.preventDefault(); VH.zoom = null; VH.sel = -1; redraw(); };

    // Timeline: click picks nearest packet, drag zooms to dragged range
    const svg = $("svg.vh-timeline", body);
    const zr = svg && $(".zr", svg);
    if (svg && zr) {
      svg.onmousedown = ev => {
        if (ev.button !== 0) return;
        const box = svg.getBoundingClientRect(), x0 = ev.clientX;
        const vx = cx => Math.min(1000, Math.max(0, (cx - box.left) / box.width * 1000));
        const move = m => {
          const a = vx(x0), b = vx(m.clientX);
          zr.setAttribute("x", Math.min(a, b));
          zr.setAttribute("width", Math.abs(b - a));
        };
        const up = u => {
          document.removeEventListener("mousemove", move);
          document.removeEventListener("mouseup", up);
          const tAt = cx => t0 + vx(cx) / 1000 * span;
          if (Math.abs(u.clientX - x0) > 6) {
            const a = tAt(Math.min(x0, u.clientX)), b = tAt(Math.max(x0, u.clientX));
            VH.zoom = [a, b];
            VH.sel = -1;
            histStop();
            return redraw();
          }
          const all = histEvents();
          if (!all.length) return;
          const t = tAt(u.clientX);
          let best = 0;
          all.forEach((e, i) => { if (Math.abs(e.t - t) < Math.abs(all[best].t - t)) best = i; });
          histStop();
          select(best, true, true);
        };
        document.addEventListener("mousemove", move);
        document.addEventListener("mouseup", up);
        ev.preventDefault();
      };
    }

    const fProto = $(".f-proto", body);
    if (fProto) fProto.onchange = e => { VH.proto = e.target.value; VH.sel = -1; redraw(); };
    const fLink = $(".f-link", body);
    if (fLink) fLink.onchange = e => { VH.link = e.target.value; VH.sel = -1; redraw(); };
    const fKind = $(".f-kind", body);
    if (fKind) fKind.onchange = e => { VH.kind = e.target.value; VH.sel = -1; redraw(); };
    const fSpeed = $(".f-speed", body);
    if (fSpeed) fSpeed.onchange = e => { VH.speed = +e.target.value; };
    const fGroup = $(".f-group", body);
    if (fGroup) fGroup.onchange = e => { VH.group = e.target.checked; redraw(); };

    const playBtn = $(".play", body);
    if (playBtn) {
      playBtn.onclick = () => {
        if (VH.playing) { histStop(); return redraw(); }
        const all = histEvents();
        if (!all.length) return;
        const step = i => {
          if (V.tab !== "history" || i >= all.length) { histStop(); return redraw(); }
          const grp = histGroup(all, i), next = grp[grp.length - 1] + 1;
          select(i, true, true);
          grp.slice(1).forEach(j => histSend(all[j]));
          const gap = next < all.length ? all[next].t - all[i].t : 0;
          VH.playing = setTimeout(() => step(next), Math.min(800, Math.max(150, gap * 1000)) / VH.speed);
        };
        VH.playing = -1;
        step(VH.sel >= 0 && VH.sel < all.length - 1 ? VH.sel : 0);
      };
    }
  }

  EXT.side.history = {
    title: "History",
    locked: () => !isRunning(),
    html: histHtml,
    wire: histWire,
  };
})();
