// viewer-tab-api.js: the provider tabs' `ladder` renderer (TABS.renderers.ladder, ADR-0020), first for V7 "API to
// data plane" (labctl/pyite/tabs/cloud_api.py): one tofu apply, the API calls, cloudsync's decision per node, each
// node agent's commands and the kernel's routes and rules after them. It draws with the exchange ladder's own SVG
// and detail pane (viewer-ladder.js, LADDER.svg / LADDER.detail): the answer has the exchanges' shape
// {title, pills, lanes, messages: [{src, dst, label, kind, t (ms after the first), fields, what, code}]}.
// Click a message to read it; the pick survives the tab's refreshes while the same apply is shown.
"use strict";
(() => {
  const SEL = {};   // tab id -> {key: which answer, i: picked message}
  TABS.renderers.ladder = {draw(el, d, ctx) {
    const id = ctx.tab.id, msgs = d.messages || [];
    if (!msgs.length) { el.innerHTML = `<div class="muted pt-empty">${esc(d.empty || "Nothing to show yet.")}</div>`; return; }
    const key = d.key || d.title || "";
    const s = SEL[id] && SEL[id].key === key ? SEL[id] : (SEL[id] = {key, i: 0});
    if (s.i >= msgs.length) s.i = 0;
    const pill = p => `<span class="pill ${p.tone ? "cv-" + (p.tone === "ok" ? "closed" : TABS.tone(p.tone, ctx.evidence)) : ""}" ${p.tip ? `title="${esc(p.tip)}"` : ""}>${esc(p.text)}</span>`;
    const paint = () => {
      const L = el.querySelector(".ta-ladder"), w = Math.max(420, ((L && L.clientWidth) || el.clientWidth || 460) - 8);
      el.innerHTML = `${d.title ? `<div class="pt-caption">${esc(d.title)}</div>` : ""}
        <div class="cv-pills">${(d.pills || []).map(pill).join("")}</div>
        <div class="ta-ladder">${LADDER.svg(d, {width: w, sel: s.i, idp: "taHead", label: d.title || "ladder"})}
          ${d.more ? `<div class="muted cv-more">${esc(d.more)}</div>` : ""}</div>
        <div class="cv-detail ta-detail">${LADDER.detail(d, s.i, {})}</div>`;
      el.querySelectorAll(".ta-ladder [data-m]").forEach(g => g.onclick = () => { s.i = +g.dataset.m; paint(); });
    };
    paint();
  }};
})();
