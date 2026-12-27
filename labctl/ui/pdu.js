// =====================================================================================
// Protocol fields on show cards (WORKBOOK_ICD §6.1 "Protocol fields"): a moving packet carries a
// one-line tag of its key fields under the dot, and a step card shows the step's PDUs as compact
// header tables under the caption. Simulated frames say what they carry in the YAML (`pdu:`, with
// `new:` and `tag:`); live cards get the same compact form from the capture (detail=pdu, pdu.py).
//
// PDU (first half) is pure, no DOM, so it runs under node for the unit tests. The second half draws:
// the tag that follows a dot on the topology, and the tables on the card. A stage card draws its tag
// in stage.js (SVG), with the same text.
// =====================================================================================
const PDU = (() => {
  const LIMITS = {fields: 12, key: 16, value: 40, proto: 32, tag: 4, tagChars: 56};
  const scalar = v => v == null ? "" : Array.isArray(v) ? v.map(scalar).join(", ")
    : typeof v === "object" ? "" : typeof v === "boolean" ? (v ? "yes" : "no") : String(v);
  const names = v => Array.isArray(v) ? v.map(String) : v == null ? [] : [String(v)];
  // Which fields the tag shows: the author's (or the decoder's) list, else the first three.
  const pickTag = (fields, want) => {
    const have = new Set(fields.map(f => f[0]));
    const t = names(want).filter(k => have.has(k));
    return (t.length ? t : fields.slice(0, 3).map(f => f[0])).slice(0, LIMITS.tag);
  };

  // A simulated frame (or timed entry) with `pdu: {proto, <field>: <value>, ...}`, `new:` and `tag:`.
  // Keys keep their order (display order). Returns null when there is no usable pdu.
  function norm(f) {
    const p = f && f.pdu;
    if (!p || typeof p !== "object" || Array.isArray(p)) return null;
    const fields = Object.entries(p).filter(([k]) => k !== "proto").map(([k, v]) => [String(k), scalar(v)]).slice(0, LIMITS.fields);
    const keys = new Set(fields.map(x => x[0]));
    return {proto: scalar(p.proto) || "PDU", fields, fresh: names(f.new).filter(k => keys.has(k)), tag: pickTag(fields, f.tag)};
  }
  // A live packet's pdu from the capture: {proto, fields: [[k, v], ...], tag: [k, ...]}.
  function live(p) {
    if (!p || typeof p !== "object" || !Array.isArray(p.fields)) return null;
    const fields = p.fields.filter(x => Array.isArray(x) && x.length === 2).map(([k, v]) => [String(k), scalar(v)]).slice(0, LIMITS.fields);
    return {proto: scalar(p.proto) || "PDU", fields, fresh: [], tag: pickTag(fields, p.tag)};
  }
  // The one-line tag: "key value · key value", cut with … past `max` characters.
  function tagText(n, max = LIMITS.tagChars) {
    if (!n) return "";
    const val = Object.fromEntries(n.fields);
    const s = n.tag.map(k => `${k} ${val[k]}`).join(" · ");
    return s.length > max ? s.slice(0, max - 1).trimEnd() + "…" : s;
  }
  // A line of the live capture (detail=pdu): {src, dst, proto, info, egress?, pdu?}, or null.
  function parseLive(line) {
    const s = String(line).trim();
    if (!s.startsWith("{")) return null;
    try { const o = JSON.parse(s); return o && typeof o === "object" ? o : null; } catch { return null; }
  }
  // Which end of the captured link sent a live packet (#337): the capture runs on `node`'s interface,
  // whose other end is `peer`, so every frame it sees runs along that link, one way or the other.
  // `egress` (the captured interface's MAC is the frame's source MAC) says it outright. Without it,
  // the node that owns the source address (`addrs`: IP -> {node}) sent it if that is `node`; any other
  // owner (a host behind a switch, a router on a shared LAN) is reached through `peer`, so the frame
  // came in from there. Unknown source: a frame to an address of `node` came in, else `node` sent it.
  // Returns [from, to].
  function ends(o, node, peer, addrs = {}) {
    const own = a => (addrs && a && addrs[a] && addrs[a].node) || "";
    let from;
    if (o && typeof o.egress === "boolean") from = o.egress ? node : peer;
    else {
      const s = own(o && o.src);
      from = s === node ? node : s ? peer : own(o && o.dst) === node ? peer : node;
    }
    return [from, from === node ? peer : node];
  }
  return {LIMITS, norm, live, tagText, parseLive, ends};
})();
if (typeof module !== "undefined") module.exports = PDU;

// ---------------------------------------------------------------- drawing (browser only)
// One header table: the protocol/PDU name as its title row (with a muted note, e.g. "r1 → r2"),
// then field and value; the fields this step added or changed (`new:`) are marked like changed rows.
function pduTableHtml(n, note, bad = []) {   // bad: the fields that failed the receiver's check (a dropped frame's tag)
  const e = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  const rows = n.fields.map(([k, v]) => `<tr class="${bad.includes(k) ? "bad" : n.fresh.includes(k) ? "chg" : ""}"><th>${e(k)}</th><td>${e(v)}</td></tr>`).join("");
  return `<table class="pdutab"><tr class="pduhead"><th colspan="2">${e(n.proto)}${note ? `<span class="pdunote">${e(note)}</span>` : ""}</th></tr>
    ${rows || `<tr><td colspan="2" class="muted">(no fields: the header says it all)</td></tr>`}</table>`;
}
// The PDUs of one step, under its caption: one table each, side by side when they fit; with more
// than two, tabs pick one (`sel`). `items` are [{n, note, label}].
function pduStepHtml(items, sel = 0) {
  if (!items.length) return "";
  const e = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  if (items.length <= 2) return `<div class="pdubox">${items.map(it => pduTableHtml(it.n, it.note, it.bad)).join("")}</div>`;
  const i = Math.max(0, Math.min(items.length - 1, sel));
  const tabs = items.map((it, k) => `<button data-pdutab="${k}" class="${k === i ? "on" : ""}" title="${e(it.n.proto)} · ${e(it.note)}">${e(it.label || it.n.proto)}<span class="pdunote">${e(it.note)}</span></button>`).join("");
  return `<div class="pdubox tabs"><div class="pdutabs">${tabs}</div>${pduTableHtml(items[i].n, items[i].note, items[i].bad)}</div>`;
}

// The tag under a moving dot on the topology: a small muted label on its own node that follows the
// dot (cytoscape emits "position" while it animates) and goes when the dot goes.
function pduAttachTag(dot, text) {
  if (typeof cy === "undefined" || !cy || !text || !dot || dot.removed()) return;
  if (cy.scratch("_pduHooked") !== true) {
    cy.scratch("_pduHooked", true);
    const tagOf = n => cy.getElementById("pkttag:" + n.id());
    cy.on("position", "node.pkt", ev => { const t = tagOf(ev.target); if (t.nonempty()) t.position({...ev.target.position()}); });
    cy.on("remove", "node.pkt", ev => { const t = tagOf(ev.target); if (t.nonempty() && !t.removed()) cy.remove(t); });
  }
  cy.add({group: "nodes", classes: "pkttag", data: {id: "pkttag:" + dot.id(), label: text}, position: {...dot.position()}});
}
// Its style, merged into the topology's (sim.js's simGraphStyle). Small, muted, below the dot, so the
// dot's own label stays on top and the tag covers as little of the map as it can.
function pduGraphStyle(s) {
  const css = v => getComputedStyle(document.documentElement).getPropertyValue(v).trim();
  return [{selector: "node.pkttag", style: {"width": 1, "height": 1, "background-opacity": 0, "border-width": 0,
    "label": "data(label)", "font-size": 9 * s, "font-weight": 500, "color": css("--ink"), "text-valign": "bottom",
    "text-halign": "center", "text-margin-y": 6 * s, "text-background-color": css("--bg"), "text-background-opacity": 0.92,
    "text-background-shape": "roundrectangle", "text-background-padding": 2 * s, "text-border-width": 1,
    "text-border-color": css("--line"), "text-border-opacity": 0.9, "events": "no", "z-index": 98}}];
}
