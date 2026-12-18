// The viewer on any lab (docs/BIG_LABS.md, "Flows from the capture"; user, 2026-12-01: one picker, a
// "Seen right now" group under the lab's own flows; the CLI writes lab.yaml, the viewer only shows the YAML).
// What the lab's capture sees now is offered in the flow picker; picking one asks the server for its
// skeleton (labctl/pyite/flowgen.py: hops, packet operations, why commands, ECMP) and walks it like a
// hand-written flow, with a generated note per hop instead of the author's `say`.
// Loaded before viewer.js: everything here runs after boot, when V, api and esc exist.
"use strict";
const GEN = {seen: null, at: 0, busy: false, items: {}};   // items: "cap:<capture id>" -> {flow, yaml, cli}
const isDataFlow = f => !f.control && f.dst && (f.hops || []).length;

// the capture's flows, when the Flows tab shows (again after 15 s) or on ⟳
async function genLoad(force = false) {
  if (!V.startup || !V.startup.running) { GEN.seen = null; return; }
  if (GEN.busy || (!force && GEN.seen && Date.now() - GEN.at < 15000)) return;
  GEN.busy = true;   // the picker says "looking…" until the answer (callers render after this call)
  let seen = [];
  try {
    // the capture thread starts on the first look: an empty first answer is asked again
    for (let i = 0; i < 3; i++) {
      seen = (await api(`/labs/${LAB_ID}/flows`)).filter(isDataFlow);
      if (seen.length) break;
      await new Promise(r => setTimeout(r, 1500));
    }
  } catch { seen = []; }
  GEN.seen = seen.sort((a, b) => a.label.localeCompare(b.label));
  GEN.busy = false; GEN.at = Date.now();
  if (V.tab === "flows") renderSide();
}

function genOptions(sel) {
  const seen = [...(GEN.seen || [])];
  if (sel && sel.startsWith("cap:") && GEN.items[sel] && !seen.some(f => "cap:" + f.id === sel))
    seen.unshift({id: sel.slice(4), label: GEN.items[sel].flow.title, hops: GEN.items[sel].flow.hops});
  if (!seen.length) return "";
  return `<optgroup label="Seen right now (capture)">${seen.map(f => `<option value="cap:${esc(f.id)}" ${sel === "cap:" + f.id ? "selected" : ""}>${esc(f.label)}${f.pps != null ? ` · ${f.pps} pkt/s` : ""}</option>`).join("")}</optgroup>`;
}

// the picker: the lab's flows, or, in a lab with none, what the capture sees
function genPicker() {
  const fl = V.lab.flows || [], f = V.flow, sel = f ? f.id : "";
  const mine = fl.map(x => `<option value="${esc(x.id)}" ${x.id === sel ? "selected" : ""}>${esc(x.title)}</option>`).join("");
  // a lab with its own flows offers only those, the worked examples (user, 2026-12-02); the capture's
  // flows are for a lab without any
  const cap = mine ? "" : genOptions(sel);
  const running = V.startup && V.startup.running && !mine;
  const note = !running ? "" : GEN.busy ? `<span class="muted">looking at the links…</span>`
    : GEN.seen && !GEN.seen.length ? `<span class="muted">no traffic seen right now</span>` : "";
  if (!mine && !cap) return `<div class="empty">This lab has no flows yet${running ? "" : ". Start it to see what the capture finds"}.</div>
    ${running ? `<div class="row gen-row"><button id="vGenLook">⟳ Look at the links</button> ${note}</div>` : ""}`;
  return `<label class="vs-h" for="vFlow">Flow</label>
    <div class="row gen-row"><select id="vFlow">${f ? "" : `<option value="" selected>Pick a flow…</option>`}
      ${mine ? `<optgroup label="This lab's flows">${mine}</optgroup>` : ""}${cap}</select>
      ${running ? `<button id="vGenLook" aria-label="Look at the links again: the flows the capture sees now" data-tip>⟳</button>` : ""}</div>${note ? `<div>${note}</div>` : ""}`;
}

// under the summary: what a generated flow is, and its YAML for lab.yaml
function genBlock(f) {
  if (!f || !f.generated) return "";
  const item = GEN.items[f.id];
  if (!item) return `<div class="gen-note"><span class="pill gen">skeleton</span> Generated from the capture on ${esc(f.generated.on || "?")}: add its story, about and each hop's say in lab.yaml.</div>`;
  return `<div class="gen-note"><span class="pill gen" title="Built from the capture: hops, headers and lookups are real; the words are not written yet">generated</span>
      Built from the packets the capture saw: its hops, what each one did to the headers and the lookup that chose the way.
      <div class="row"><button id="vGenYaml">Copy as YAML</button><button id="vGenCli">Copy CLI command</button></div>
      <pre class="gen-yaml" id="vGenOut" hidden></pre></div>`;
}
function genStory(f) {
  if (!f || !f.generated || (f.story || []).length) return "";
  return `<div class="empty">No story yet: this flow was generated from the capture. Save it with the CLI command, then write its story, about and each hop's say.</div>`;
}

function genWire() {
  const look = $("#vGenLook"); if (look) look.onclick = () => { genLoad(true); renderSide(); };
  const f = V.flow, item = f && GEN.items[f.id];
  const show = (text, btn) => {
    const pre = $("#vGenOut"); pre.hidden = false; pre.textContent = text;
    const done = () => { const t = btn.textContent; btn.textContent = "copied ✓"; setTimeout(() => btn.textContent = t, 1500); };
    try { navigator.clipboard.writeText(text).then(done, () => {}); } catch {}
  };
  const y = $("#vGenYaml"); if (y && item) y.onclick = () => show(item.yaml, y);
  const c = $("#vGenCli"); if (c && item) c.onclick = () => show(item.cli, c);
}

// a captured flow picked: its skeleton from the server, then played like any other
async function genSelect(id) {
  if (!GEN.items[id]) {
    $("#vSnap").textContent = "building the flow from the capture…";
    try { GEN.items[id] = await api(`/labs/${LAB_ID}/skeleton?flow=${encodeURIComponent(id.slice(4))}`); }
    catch (e) {
      $("#vSnap").textContent = "could not build it: " + e.message;
      const first = (V.lab.flows || [])[0];
      selectFlow(first ? first.id : null);
      return;
    }
    GEN.items[id].flow.id = id;
  }
  selectFlow(id);
}
const genFlow = id => (GEN.items[id] || {}).flow || null;

// a hop's line when nobody has written its `say`: what the packet operations were, in words
function genSay(f, k) {
  if (!f.generated) return "";
  const h = f.hops[k], p = h.packet || {}, last = k === f.hops.length - 1;
  const P = s => String(s).replace(/^outer\s+/i, "").split(/\s+/)[0].toUpperCase().replace("IPV", "IPv");
  if (k === 0) return `Generated: ${h.at} sends it (${(p.left || []).map(P).join(" / ") || "?"}).`;
  if (last) return `Generated: ${h.at} receives it.`;
  const parts = [];
  if ((p.pop || []).length) parts.push(`unwraps ${p.pop.map(P).join(", ")}`);
  if ((p.rewrite || []).length) parts.push(`rewrites ${p.rewrite.join("; ")}`);
  if ((p.push || []).length) parts.push(`wraps it in ${[...p.push].reverse().map(P).join(", ")}`);
  const outs = [].concat(h.out || []);
  return `Generated: ${h.at} ${parts.length ? parts.join(", then ") : "forwards it unchanged"}${outs.length > 1 ? `, and picks one of ${outs.length} equal paths` : ""}.`;
}

// nodes without a map position (an imported topology): on a circle, in the order of the lab's nodes
function genLayout(nodes) {
  const ids = Object.keys(nodes).filter(id => !nodes[id].pos);
  if (!ids.length) return;
  const r = Math.max(160, ids.length * 34), cx = r + 80, cy = r + 80;
  ids.forEach((id, k) => {
    const a = -Math.PI / 2 + 2 * Math.PI * k / ids.length;
    nodes[id].pos = [Math.round(cx + r * Math.cos(a)), Math.round(cy + r * Math.sin(a))];
  });
}
