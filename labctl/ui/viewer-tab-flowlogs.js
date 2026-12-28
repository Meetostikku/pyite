// viewer-tab-flowlogs.js: V4 Flow logs. Provider: labctl/pyite/tabs/cloud_flowlogs.py (ADR-0020).
// The answer is the generic `table` shape: the record's version 2 fields as columns, in AWS's order, plus a
// `decided` column that is derived and not part of the record. This renderer keeps the record's 14 columns as one
// row and puts "decided by" on its own line under it (italic, set apart), so the record stays the record, with a tag
// saying how it is known (cells.how: "recorded" = the drop rule the flow log reader saw on the packets, "derived" =
// matched against today's rules); a click opens the row's detail (which entry decided, the router's drop counter). Rows the provider marks ok/bad are
// tinted, except in a troubleshooting lab (ctx.evidence: state only, no red marks).
"use strict";
TABS.custom["cloud-flowlogs"] = {draw(el, d, ctx) {
  const rows = d.rows || [], cols = (d.columns || []).filter(c => c.id !== "decided");
  const dec = (d.columns || []).find(c => c.id === "decided");
  if (!rows.length) { el.innerHTML = `<div class="muted pt-empty">${esc(d.empty || "No records yet.")}</div>`; return; }
  el.innerHTML = `${dec ? `<div class="fl-key">Under each record, in italics: <span class="fl-dec-label">${esc(dec.label)}</span>. Click a record for how it was found.</div>` : ""}
    <div class="fl-scroll"><table class="hops pt-table fl-table">
      <tr>${cols.map(c => `<th>${esc(c.label)}</th>`).join("")}</tr>
      ${rows.map((r, i) => {
        const t = TABS.tone(r.tone, ctx.evidence), c = r.cells || {};
        return `<tr class="pt-row fl-rec ${t} ${r.detail ? "pt-has" : ""}" data-i="${i}">${cols.map(k => `<td>${esc(c[k.id] ?? "")}</td>`).join("")}</tr>
          ${dec ? `<tr class="fl-dec ${t}" data-i="${i}"><td colspan="${cols.length}">${c.how ? `<span class="fl-how fl-${esc(c.how)}">${esc(c.how)}</span> ` : ""}${esc(c.decided ?? "")}</td></tr>` : ""}
          ${r.detail ? `<tr class="pt-detail" data-d="${i}" hidden><td colspan="${cols.length}">${esc(r.detail)}</td></tr>` : ""}`;
      }).join("")}
    </table></div>`;
  el.querySelectorAll("tr.pt-has, tr.fl-dec").forEach(tr => tr.onclick = () => {
    const x = el.querySelector(`tr.pt-detail[data-d="${tr.dataset.i}"]`); if (x) x.hidden = !x.hidden;
  });
}};
