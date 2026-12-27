// viewer-streams.js: one-way streams (syslog, IPFIX/NetFlow) in the Runs tab (Experiments), for labs whose
// `views:` has `streams: syslog` (or `ipfix`, or a list). They have no replies, so no ladder: counter tiles,
// a chart with one line per sender (count per 5 s over the last 5 minutes) and a table of the newest
// messages or records (GET /api/labs/<id>/streams?proto=…, labctl/pyite/streams.py; #1482). Each protocol's
// tab name, table columns and hint come from its descriptor (labctl/pyite/decoders/).
// viewer-ladder.js draws the tab bar and calls STREAMS.draw for a stream's tab, so ladders and streams
// share one bar.
"use strict";
const STREAMS = (() => {
const NAMES = {syslog: "Syslog", ipfix: "IPFIX and NetFlow"};
const protos = () => {
  const out = [];
  for (const v of V.lab.views || []) if (v && typeof v === "object" && "streams" in v)
    for (const p of [].concat(v.streams)) if (p && !out.includes(p)) out.push(p);   // labctl validate checks the names
  return out;
};

async function load(proto) {
  let d;
  try { d = await api(`/labs/${encodeURIComponent(LAB_ID)}/streams?proto=${encodeURIComponent(proto)}`); }
  catch (e) { d = {error: e.message}; }
  Object.assign(NAMES, d.names || {});
  return d;
}
// what changed, leaving out the clock: an unchanged stream isn't drawn again (a redraw loses the reader's place)
const key = d => JSON.stringify([d.error, d.total, d.tiles, d.recent && d.recent[0] && d.recent[0].t]);

const ago = (now, t) => { const s = Math.max(0, Math.round(now - t)); return s < 60 ? `${s} s ago` : `${Math.floor(s / 60)} min ${s % 60} s ago`; };
const cell = (r, k) => { const v = r[k]; if (k === "node") return esc(v || r.sender || "?");
  if (Array.isArray(v)) return esc(v.join(", ") || "–"); return v == null || v === "" ? "–" : esc(String(v)); };
const tone = r => r.sev != null && r.sev <= 3 ? "sv-bad" : r.sev === 4 ? "sv-warn" : "";

function chart(d, W) {
  const s = d.series || {}, lines = Object.entries(s.lines || {}).slice(0, 5);
  const n = lines.length ? lines[0][1].length : 60, H = 150, L = 36, R = 10, T = 14, B = 22;
  const max = Math.max(1, ...lines.flatMap(([, v]) => v));
  const x = i => L + (i + 0.5) * (W - L - R) / n, y = v => T + (H - T - B) * (1 - v / max);
  const unit = d.proto === "syslog" ? "messages" : "flow records";
  let g = `<svg class="cv-chart sv-chart" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(unit)} per ${s.bucket || 5} s, by sender">`;
  for (const f of [0, 0.5, 1]) g += `<line class="cv-grid" x1="${L}" x2="${W - R}" y1="${y(max * f)}" y2="${y(max * f)}"/><text class="cv-tick" x="${L - 4}" y="${y(max * f) + 4}" text-anchor="end">${Math.round(max * f)}</text>`;
  for (const [m, lbl] of [[0, "5 min ago"], [n / 2, "2.5 min"], [n, "now"]]) g += `<text class="cv-tick" x="${L + m * (W - L - R) / n}" y="${H - 6}" text-anchor="${m === 0 ? "start" : m === n ? "end" : "middle"}">${lbl}</text>`;
  lines.forEach(([, v], c) => { g += `<polyline class="cv-line rv-c${c}" fill="none" stroke-width="2" points="${v.map((val, i) => `${x(i).toFixed(1)},${y(val).toFixed(1)}`).join(" ")}"/>`; });
  g += `</svg>`;
  const legend = lines.map(([who], c) => `<span><i class="k rv-c${c}"></i>${esc(who)}</span>`).join("");
  return `<div class="sv-ctitle">${esc(unit[0].toUpperCase() + unit.slice(1))} per ${s.bucket || 5} s, by sender</div>${g}<div class="cv-legend sv-legend">${legend}</div>`;
}

// the pane under the tab bar (`bar`: the bar's HTML, from viewer-ladder.js)
function draw(B, bar, proto, d) {
  const name = esc(NAMES[proto] || proto);
  if (!d) { B.innerHTML = `${bar}<div class="cv-empty muted">Reading the recorder…</div>`; return; }
  if (d.error) { B.innerHTML = `${bar}<div class="cv-empty muted">Could not read the ${name} stream: ${esc(d.error)}</div>`; return; }
  const running = V.startup ? V.startup.running : true;
  if (!d.total) {
    B.innerHTML = `${bar}<div class="cv-empty"><b>No ${name} traffic in the last 5 minutes.</b><br><span class="muted">${running
      ? `${d.how || "Make some of its traffic"}: it appears here within a few seconds.` : "Start the lab first."}</span></div>`;
    return;
  }
  const tiles = (d.tiles || []).map(t => `<div class="sv-tile ${t.label === "lost" && t.value ? "bad" : t.label === "err or worse" && t.value ? "bad" : ""}" ${t.tip ? `title="${esc(t.tip)}"` : ""}><b>${esc(String(t.value))}</b><span>${esc(t.label)}</span></div>`).join("");
  const cols = d.columns || [];
  const rows = (d.recent || []).map(r => `<tr class="${tone(r)}"><td class="muted">${esc(ago(d.now, r.t))}</td>${cols.map(([k]) => `<td class="sv-${esc(k)}">${cell(r, k)}</td>`).join("")}</tr>`).join("");
  const W = Math.max(420, (B.clientWidth || 800) - 24);
  B.innerHTML = `${bar}<div class="sv-pane">
    <div class="sv-tiles">${tiles}</div>
    <div class="sv-chartwrap">${chart(d, W)}</div>
    <div class="sv-ttitle">Newest first${d.total > (d.recent || []).length ? ` (the last ${(d.recent || []).length} of ${d.total})` : ""}</div>
    <table class="rv-table sv-table"><thead><tr><th>When</th>${cols.map(([, h]) => `<th>${esc(h)}</th>`).join("")}</tr></thead><tbody>${rows}</tbody></table></div>`;
}

return {protos, names: NAMES, load, key, draw};
})();
