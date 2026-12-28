// viewer-tabs.js: provider tabs (docs/adr/0020-provider-tabs.md). A lab's `views: - tabs: [cloud-path, …]` gives
// one sidebar tab per provider (labctl/pyite/tabs/). This file is the machinery every such tab shares:
//   - GET /api/labs/<id>/tabs: each tab's title, renderer, pickers (form), refresh (poll seconds or a button)
//   - the pickers above the answer, kept per lab in localStorage, and GET /api/labs/<id>/tab/<provider>?<picks>
//   - the answer's common parts: an error, notes, the commands it ran, "simulated", and in a troubleshooting lab
//     the evidence rule (state only: no verdict, no red marks; VISUALIZATION_PLAN Q5 b)
//   - the renderers, by the provider's `render`: `table` lives here; `hops` (viewer-tab-path.js) and `ladder`
//     (viewer-tab-api.js) register theirs in TABS.renderers. A tab with drawing of its own sets TABS.custom[id].
// A renderer is {draw(el, data, ctx)}: el is the answer's box, data the provider's answer, ctx {tab, params,
// evidence, rerun()}. Renderers draw only the entries the answer holds (§10: the one entry asked about).
"use strict";
const TABS = (() => {
  const renderers = {}, custom = {};
  const tone = (t, evidence) => evidence && (t === "bad" || t === "ok") ? "" : t || "";

  // ---------------------------------------------------------------- the table renderer
  renderers.table = {draw(el, d, ctx) {
    const cols = d.columns || [], rows = d.rows || [];
    if (!rows.length) { el.innerHTML = `<div class="muted pt-empty">${esc(d.empty || "Nothing to show yet.")}</div>`; return; }
    el.innerHTML = `${d.caption ? `<div class="pt-caption">${esc(d.caption)}</div>` : ""}
      <table class="hops pt-table"><tr>${cols.map(c => `<th>${esc(c.label)}</th>`).join("")}${rows.some(r => r.mark) ? "<th></th>" : ""}</tr>
      ${rows.map((r, i) => `<tr class="pt-row ${tone(r.tone, ctx.evidence)} ${r.detail ? "pt-has" : ""}" data-i="${i}" ${r.detail ? `title="${esc(r.detail)}"` : ""}>
        ${cols.map(c => `<td>${esc((r.cells || {})[c.id] ?? "")}</td>`).join("")}${rows.some(x => x.mark) ? `<td class="pt-mark">${esc(r.mark || "")}</td>` : ""}</tr>
        ${r.detail ? `<tr class="pt-detail" data-d="${i}" hidden><td colspan="${cols.length + 1}">${esc(r.detail)}</td></tr>` : ""}`).join("")}</table>`;
    el.querySelectorAll("tr.pt-has").forEach(tr => tr.onclick = () => {
      const d2 = el.querySelector(`tr.pt-detail[data-d="${tr.dataset.i}"]`); if (d2) d2.hidden = !d2.hidden;
    });
  }};

  // ---------------------------------------------------------------- per-tab state
  const S = {};   // provider id -> {tab, params, data, err, busy, key, timer}
  const sideId = id => "tab:" + id;
  const key = (id, k) => `pyite-viewer-tab:${LAB_ID}:${id}:${k}`;
  const running = () => !!((V.startup && V.startup.running) || (V.lab && V.lab.running));
  const on = id => V.tab === sideId(id);
  const LID = () => encodeURIComponent(LAB_ID);
  const declared = () => (V.lab.tabs || []).length > 0;   // the server's list: a series step inherits the series' tabs

  async function listing() {
    const r = await api(`/labs/${LID()}/tabs`);
    for (const t of r.tabs || []) {
      const s = S[t.id] || (S[t.id] = {params: {}, data: null, err: "", busy: false});
      s.tab = t;
      for (const f of t.form || []) {
        const choices = (f.choices || []).map(c => Array.isArray(c) ? String(c[0]) : c && typeof c === "object" ? String(c.value) : String(c));
        let v = s.params[f.id] ?? store.get(key(t.id, f.id), f.default ?? "");
        if (choices.length && !choices.includes(String(v))) v = f.default ?? choices[0];
        s.params[f.id] = v ?? "";
      }
    }
    return r.tabs || [];
  }

  EXT.boot.push(async () => {
    if (!declared()) return;
    let tabs;
    try { tabs = await listing(); } catch (e) { console.warn("provider tabs", e); return; }
    for (const t of tabs) {
      EXT.side[sideId(t.id)] = {title: t.title, locked: () => !running(), html: () => html(t.id), wire: B => wire(t.id, B)};
    }
    renderTabs();
    document.addEventListener("visibilitychange", () => { for (const id of Object.keys(S)) if (!document.hidden && on(id) && S[id].tab.poll) load(id, true); });
  });

  // ---------------------------------------------------------------- the sidebar
  function html(id) {
    return `<div class="ptab" data-p="${esc(id)}"><div class="pt-form"></div><div class="pt-head"></div><div class="pt-body"></div><div class="pt-foot"></div></div>`;
  }
  async function wire(id, B) {
    const s = S[id];
    form(id, B);
    body(id);
    clearInterval(s.timer);
    if (s.tab.error || (s.tab.form || []).some(f => f.kind === "select" && !(f.choices || []).length)) {   // asked before the lab was up
      try { await listing(); if (on(id)) form(id, B); } catch {}
    }
    if (running() && !s.tab.button) load(id);   // a tab with a button (a probe) waits for it
    if (s.tab.poll) s.timer = setInterval(() => { if (!on(id)) { clearInterval(s.timer); s.timer = null; return; } if (!document.hidden) load(id, true); }, s.tab.poll * 1000);
    requestAnimationFrame(() => typeof fit === "function" && fit());
  }
  function form(id, B) {
    const s = S[id], t = s.tab, F = B.querySelector(".pt-form"); if (!F) return;
    const field = f => {
      const v = s.params[f.id] ?? "";
      if (f.kind === "select") {
        const opts = (f.choices || []).map(c => Array.isArray(c) ? {value: c[0], label: c[1] ?? c[0]} : c && typeof c === "object" ? c : {value: c, label: c});
        const groups = [...new Set(opts.map(o => o.group || ""))];
        const opt = o => `<option value="${esc(o.value)}" ${String(o.value) === String(v) ? "selected" : ""}>${esc(o.label ?? o.value)}</option>`;
        const inner = groups.length > 1 ? groups.map(g => `<optgroup label="${esc(g)}">${opts.filter(o => (o.group || "") === g).map(opt).join("")}</optgroup>`).join("") : opts.map(opt).join("");
        return `<label class="pt-f">${esc(f.label || "")} <select data-f="${esc(f.id)}">${inner}</select></label>`;
      }
      return `<label class="pt-f">${esc(f.label || "")} <input data-f="${esc(f.id)}" value="${esc(v)}" placeholder="${esc(f.placeholder || "")}" size="${f.size || 12}"></label>`;
    };
    F.innerHTML = `${t.evidence ? `<div class="pt-evidence">Evidence, as the nodes' own commands show it: what each step decided, never what is wrong.</div>` : ""}
      ${t.error ? `<div class="pt-err">${esc(t.error)}</div>` : ""}
      <div class="pt-pick">${(t.form || []).map(field).join("")}${t.button ? `<button class="pt-go" ${running() ? "" : "disabled"}>${esc(goLabel(s))}</button>` : ""}</div>`;
    F.querySelectorAll("[data-f]").forEach(x => x.onchange = () => {
      s.params[x.dataset.f] = x.value.trim(); store.set(key(id, x.dataset.f), s.params[x.dataset.f]);
      if (!t.button) { s.data = null; s.key = null; body(id); load(id); }
    });
    const go = F.querySelector(".pt-go"); if (go) go.onclick = () => load(id);
  }
  // after the first answer the button asks again: "Trace" becomes "Trace again" (user, 2026-12-26)
  const goLabel = s => s.data ? `${s.tab.button} again` : s.tab.button;
  const box = (id, q) => { const B = $(`#vSideBody .ptab[data-p="${CSS.escape(id)}"]`); return B && B.querySelector(q); };

  // A pick made while a read is in flight is kept: that read's answer (for the old picks) is dropped and the tab
  // reads again with the new ones (#1884).
  const query = s => new URLSearchParams(Object.entries(s.params).filter(([, v]) => v !== "")).toString();
  async function load(id, quiet) {
    const s = S[id]; if (!s) return;
    if (!running()) { body(id); return; }
    if (s.busy) { if (!quiet) s.again = true; return; }
    s.busy = true; s.again = false;
    if (!quiet) { const go = box(id, ".pt-go"); if (go) go.disabled = true; if (!s.data) body(id); }
    const qs = query(s);
    let stale = false, same = false;
    try {
      const d = await api(`/labs/${LID()}/tab/${encodeURIComponent(id)}${qs ? "?" + qs : ""}`);
      stale = qs !== query(s);
      const k = JSON.stringify({...d, t: 0});
      same = quiet && k === s.key;   // nothing new: don't redraw under the reader (#92)
      if (!stale && !same) { s.key = k; s.data = d; s.err = ""; }
    } catch (e) { stale = qs !== query(s); if (!stale) { s.err = e.message; if (!quiet) s.data = null; } }
    finally {
      s.busy = false;
      const go = box(id, ".pt-go"); if (go) { go.disabled = !running(); go.textContent = goLabel(s); }
    }
    if (stale || s.again) { load(id); return; }
    if (!same && on(id)) body(id, quiet);
  }

  function body(id, auto) {
    const s = S[id], el = box(id, ".pt-body"), head = box(id, ".pt-head"), foot = box(id, ".pt-foot"); if (!el) return;
    const f = document.activeElement, P = $(`#vSideBody .ptab[data-p="${CSS.escape(id)}"]`);
    if (auto && P && P.contains(f) && (f.tagName === "SELECT" || f.tagName === "INPUT")) return;   // never redraw under the learner's hands
    const d = s.data, t = s.tab;
    if (!running()) { head.innerHTML = ""; foot.innerHTML = ""; el.innerHTML = `<div class="muted">Start the lab: this tab reads the lab's own nodes.</div>`; return; }
    if (s.err && !d) { head.innerHTML = ""; el.innerHTML = `<div class="pt-err">${esc(s.err)}</div>`; return; }
    if (!d) { head.innerHTML = ""; el.innerHTML = `<div class="muted">${s.busy ? "Reading…" : t.button ? `Pick, then ${esc(t.button)}.` : ""}</div>`; return; }
    const evidence = !!(d.evidence || t.evidence);
    head.innerHTML = `${s.err ? `<div class="pt-err">${esc(s.err)} <span class="muted">(showing the last answer)</span></div>` : ""}
      ${d.simulated ? `<div class="pt-sim">Simulated, not real packets${d.simplifies ? `: ${esc(d.simplifies)}` : ""}</div>` : ""}
      ${d.error ? `<div class="pt-err">${esc(d.error)}</div>` : ""}`;
    const ctx = {tab: t, params: {...s.params}, evidence, rerun: () => load(id)};
    const R = custom[id] || renderers[t.render];
    try { if (R) R.draw(el, d, ctx); else el.innerHTML = `<div class="pt-err">No renderer for ${esc(t.render)}.</div>`; }
    catch (e) { console.warn("provider tab", id, e); el.innerHTML = `<div class="pt-err">Could not draw this answer: ${esc(e.message)}</div>`; }
    foot.innerHTML = `${(d.notes || []).map(n => `<div class="pt-note">${esc(n)}</div>`).join("")}
      ${(d.source || []).length || t.about ? `<div class="stagenote pt-about">${t.about ? `${esc(t.about)} ` : ""}${(d.source || []).length ? `Read with ${d.source.map(c => `<code>${esc(c)}</code>`).join(", ")}.` : ""}</div>` : ""}`;
  }

  return {renderers, custom, tone, state: S, load};
})();
