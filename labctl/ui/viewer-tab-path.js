// viewer-tab-path.js: V1 Cloud path: the hops renderer (TABS.renderers.hops). Provider: labctl/pyite/tabs/cloud_path.py
// (ADR-0020). One traced flow as a strip of hops, in the order the nodes ran them: each hop's kind (route table,
// network ACL, security group, transit gateway route table, gateway, appliance), its name, the one entry that matched
// and pass or drop; the hop that dropped it says "decided here". The reply (destination back to source), traced in the
// same probe, is a strip of its own under the request's. A map layer numbers the nodes the request crossed and rings
// the node where the reply stopped.
// Troubleshooting labs (ctx.evidence): no verdict, no red or green, the stop is "stopped here", never "wrong".
"use strict";
(() => {
  const KIND = {"route table": "Route table", "network ACL": "Network ACL", "security group": "Security group",
    "transit gateway route table": "Transit gateway route table", "gateway": "Gateway", "appliance": "Appliance",
    "destination": "Destination", "source": "Source", "rule": "nftables rule", "tunnel": "IPsec tunnel"};
  const P = {data: null, evidence: false};
  const on = () => V.tab === "tab:cloud-path";

  function pill(h, evidence) {
    if (h.kind === "destination") return h.ok === true ? `<span class="tp-pill ${evidence ? "" : "ok"}">answered</span>`
      : `<span class="tp-pill">no answer</span>`;
    if (h.kind === "source") return `<span class="tp-pill ${evidence ? "" : "ok"}">arrived</span>`;
    if (h.ok === false) return `<span class="tp-pill ${evidence ? "stop" : "bad"}">${evidence ? "stopped here" : "drop"}</span>`;
    if (h.ok === true) return `<span class="tp-pill ${evidence ? "" : "ok"}">pass</span>`;
    return `<span class="tp-pill">?</span>`;
  }

  function strip(hops, ev, base) {
    return hops.length ? `<ol class="tp-hops">${hops.map((h, i) => `
        <li class="tp-hop ${ev ? "" : h.ok === false ? "bad" : h.ok === true ? "ok" : ""} ${h.decided ? "decided" : ""}" data-i="${base + i}" data-node="${esc(h.node)}">
          <div class="tp-top"><span class="tp-kind">${esc(KIND[h.kind] || h.kind)}</span>
            <span class="tp-name">${esc(h.name)}</span>${pill(h, ev)}</div>
          ${h.entry ? `<div class="tp-entry"><span class="muted">${["destination", "source"].includes(h.kind) ? "" : "matched:"}</span> ${esc(h.entry)}</div>` : ""}
          <div class="tp-sub"><span class="muted">on ${esc(h.node)}</span>${h.detail ? ` · ${esc(h.detail)}` : ""}
            ${h.decided ? `<span class="tp-decided">${ev ? "the flow stopped here" : "decided here"}</span>` : ""}</div>
        </li>`).join("")}</ol>` : `<div class="muted">No hop to show.</div>`;
  }

  TABS.renderers.hops = {draw(el, d, ctx) {
    const hops = d.hops || [], reply = d.reply || [], ev = !!ctx.evidence, f = d.flow;
    P.data = d; P.evidence = ev;
    const v = d.verdict && !ev ? d.verdict : null;
    const tone = v ? (v.ok === true ? "ok" : v.ok === false ? "bad" : "warn") : "";
    const what = f ? (f.proto === "icmp" ? (f.ip === "IPv6" ? "ping (ICMPv6)" : "ping") : `${f.proto.toUpperCase()} ${f.port}`) : "";
    const arrived = hops.some(h => h.kind === "destination");
    el.innerHTML = `${f ? `<div class="tp-flow">Source <b>${esc(f.source)}</b> <span class="muted">${esc(f.src)}</span>
        → destination <b>${esc(f.destination)}</b> <span class="muted">${esc(f.dst)}</span>, ${esc(what)}${f.ip === "IPv6" ? " over IPv6" : ""}</div>` : ""}
      ${v ? `<div class="tp-verdict ${tone}">${esc(v.text)}</div>` : ""}
      ${f && "reply" in d ? `<div class="tp-dir">Request <span class="muted">source → destination</span></div>` : ""}
      ${strip(hops, ev, 0)}
      ${reply.length ? `<div class="tp-dir tp-reply">Reply <span class="muted">destination → source</span></div>${strip(reply, ev, hops.length)}`
        : arrived && "reply" in d ? `<div class="tp-dir tp-reply">Reply <span class="muted">${f && f.proto === "udp" ? "UDP: one datagram, no reply" : "none seen"}</span></div>` : ""}`;
    el.querySelectorAll(".tp-hop").forEach(li => {
      li.onmouseenter = () => mark(li.dataset.node, true);
      li.onmouseleave = () => mark(li.dataset.node, false);
    });
    drawLayer();
  }};

  function mark(n, onn) { const e = $(`.nd[data-n="${CSS.escape(n)}"]`); if (e) e.classList.toggle("tp-hi", onn); }

  // the map: each node the flow crossed gets a ring and its number in the path; the stop (or drop) is marked
  function layer(W) {
    let g = $("#vPathG", W);
    if (!g) { g = el("g", {id: "vPathG"}); const nodesG = [...W.children].find(c => c.querySelector(":scope > .nd")); W.insertBefore(g, nodesG || null); }
    g.innerHTML = "";
    const d = P.data;
    if (!on() || !d || !(d.hops || []).length) return;
    const order = [];
    const f = d.flow;
    if (f && V.nodes[f.source]) order.push({n: f.source, ok: true, src: true});
    for (const h of d.hops) {
      if (!V.nodes[h.node]) continue;
      const last = order[order.length - 1];
      if (last && last.n === h.node) { if (h.ok === false) last.ok = false; continue; }
      order.push({n: h.node, ok: h.ok !== false, dst: h.kind === "destination"});
    }
    const rstop = (d.reply || []).find(h => h.ok === false);
    if (rstop && V.nodes[rstop.node]) {
      const o = order.find(x => x.n === rstop.node);
      if (o) { o.ok = false; o.reply = true; } else order.push({n: rstop.node, ok: false, reply: true});
    }
    const pts = order.map(o => anchorOf(o.n).pt);
    if (pts.length > 1) el("polyline", {class: "tp-line", points: pts.map(p => p.join(",")).join(" ")}, g);
    order.forEach((o, i) => {
      const [x, y] = pts[i];
      const cls = `tp-ring ${P.evidence ? "" : o.ok ? "ok" : "bad"} ${o.ok ? "" : "stop"}`;
      el("circle", {class: cls, cx: x, cy: y, r: 26}, g);
      const b = el("g", {class: "tp-num"}, g);
      el("circle", {cx: x + 20, cy: y - 20, r: 9}, b);
      const t = el("text", {x: x + 20, y: y - 16, "text-anchor": "middle"}, b);
      t.textContent = o.src ? "S" : o.reply && !d.hops.some(h => h.node === o.n) ? "R" : String(i);
    });
  }
  EXT.map.push(layer);
  function drawLayer() { const W = $("#vWorld"); if (W) layer(W); }
  // the layer shows only while the tab is open: redraw when the learner switches tabs
  document.addEventListener("click", e => { if (e.target.closest && e.target.closest("#vTabs button")) setTimeout(drawLayer, 0); }, true);
})();
