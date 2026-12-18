// Impair this link (#810): delay, jitter, loss, rate and corruption on one link, from the topology's link
// menu, in any lab but a troubleshooting one. The server builds a netem line from checked numbers
// (conditions.py) and returns the tc command it ran, shown here as the conditions panel does.
// netem shapes what an interface SENDS: each end is one direction.
"use strict";
function openImpair(linkId) {
  const l = linkById(linkId);
  return openPanel(`imp:${linkId}`, "impair", `≋ ${l.a}–${l.b}`, {link: linkId}, "imp:*", "cap:*", ...WORK);
}
const IMPAIR_FIELDS = [   // the same limits as conditions.LIMITS; the server checks them again
  ["delay_ms", "Delay", "ms", 0, 1000, 1, "added to every packet this end sends"],
  ["jitter_ms", "Jitter", "ms", 0, 500, 1, "delay varies by up to this much each way, which can reorder packets"],
  ["loss_pct", "Loss", "%", 0, 50, 0.1, "the share of packets dropped at random"],
  ["rate_mbit", "Rate", "Mbit/s", 0.1, 10000, 0.1, "the most this end sends per second; empty is no limit"],
  ["corrupt_pct", "Corruption", "%", 0, 50, 0.1, "the share of packets with one bit flipped (receivers drop them on a bad checksum)"],
];
components.impair = (params, el) => {
  const l = linkById(params.link);
  if (!l) { el.innerHTML = '<div class="empty">This link is not in the current lab.</div>'; return; }
  if (lab.troubleshooting) {
    el.innerHTML = '<div class="empty">Not in a troubleshooting lab: an impairment could hide or mimic the fault you are looking for.</div>';
    return;
  }
  const A = `${l.a}:${l.a_if}`, B = `${l.b}:${l.b_if}`;
  el.innerHTML = `<div class="panel impair">
    <div class="row" style="margin-top:0"><b>${esc(A)} ⟷ ${esc(B)}</b></div>
    <p class="muted" style="margin:4px 0 8px">netem delays, drops or corrupts what an interface <b>sends</b>. Set on
      <code>${esc(A)}</code> it slows traffic toward ${esc(l.b)}; set on both ends it slows both directions.</p>
    <div class="row"><label>Apply to <select class="end">
      <option value="both">both directions (both ends)</option>
      <option value="${esc(A)}">${esc(l.a)} → ${esc(l.b)} only (${esc(A)} sends)</option>
      <option value="${esc(B)}">${esc(l.b)} → ${esc(l.a)} only (${esc(B)} sends)</option></select></label></div>
    <div class="impgrid">${IMPAIR_FIELDS.map(([k, label, unit, min, max, step, tip]) =>
      `<label title="${esc(tip)}">${label}</label><input class="f-${k}" type="number" min="${min}" max="${max}" step="${step}"
        ${k === "rate_mbit" ? 'placeholder="no limit"' : 'value="0"'} aria-label="${label} (${unit})"><span class="muted">${unit} · ${min}–${max}</span>`).join("")}</div>
    <div class="row"><button class="primary apply">Apply</button><button class="reset" title="Back to the lab's own netem line on each end, or none">Reset</button>
      <span class="muted msg"></span></div>
    <div class="now"></div>
    <pre class="cmds" hidden></pre></div>`;
  const fmt = e => {
    if (e.qdisc !== "netem") return e.replaceable ? "nothing set" : `the lab's own ${e.qdisc} queue (left alone)`;
    const p = [`delay ${e.delay_ms} ms`]; if (e.jitter_ms) p[0] += ` ± ${e.jitter_ms} ms`;
    if (e.loss_pct) p.push(`loss ${e.loss_pct}%`); if (e.rate_mbit) p.push(`rate ${e.rate_mbit} Mbit/s`); if (e.corrupt_pct) p.push(`corruption ${e.corrupt_pct}%`);
    return p.join(", ");
  };
  const show = r => {
    $(".now", el).innerHTML = `<table class="imptab"><tr><th>End</th><th>Sends with now</th><th>The lab's own</th></tr>${r.ends.map(e =>
      `<tr><td><code>${esc(e.end)}</code></td><td>${esc(fmt(e))}</td><td class="muted">${e.own ? `<code>${esc(e.own)}</code>` : "none"}</td></tr>`).join("")}</table>`;
    if (r.commands) { const pre = $(".cmds", el); pre.hidden = !r.commands.length; pre.textContent = r.commands.join("\n"); }
  };
  const msg = t => { $(".msg", el).textContent = t; };
  const load = async () => {
    if (!lab.running) return msg("Start the lab to impair this link.");
    try { show(await api(`/labs/${lab.id}/impair?link=${encodeURIComponent(params.link)}`)); msg(""); } catch (e) { msg(e.message); }
  };
  const send = async body => {
    if (!lab.running) return alert("Start the lab first.");
    msg("…");
    try { show(await post(`/labs/${lab.id}/impair`, {link: params.link, ...body})); msg(body.op === "reset" ? "reset" : "applied"); }
    catch (e) { msg(e.message); }
  };
  $(".apply", el).onclick = () => {
    const want = {end: $(".end", el).value};
    for (const [k] of IMPAIR_FIELDS) { const v = $(`.f-${k}`, el).value; if (v !== "") want[k] = Number(v); }
    send(want);
  };
  $(".reset", el).onclick = () => send({op: "reset"});
  load();
};
