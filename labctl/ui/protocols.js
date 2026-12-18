// Capture presets from protocols.yaml (one BPF filter per protocol a lesson teaches; ROADMAP, ICD §6.2).
// The Capture panel shows the open lab's own protocols as chips and the rest under "More ▾".
// labctl/pyite/protocols.py reads the same file (a Live card's `filter: VRRP`, validate's warnings).
"use strict";
const CAPTURE_PRESETS = (() => {
  let data = {groups: [], presets: []};
  const ready = fetch("protocols.yaml?v=1").then(r => r.ok ? r.text() : "").then(t => {
    const d = (t && jsyaml.load(t)) || {};
    data = {groups: d.groups || [], presets: (d.presets || []).map(p => ({...p, filter: p.filter || ""}))};
  }).catch(() => {});
  const all = () => data.presets;
  const byName = n => data.presets.find(p => p.name === n);
  // a preset's name stands for its filter; anything else is BPF as typed (`mpls` stays the keyword)
  const resolve = t => { const p = byName((t || "").trim()); return p ? p.filter : (t || "").trim(); };
  const words = p => [p.name, p.glossary, ...(p.aliases || [])].filter(Boolean).map(String);
  const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const count = (text, w) => (text.match(new RegExp(`(?<![\\w-])${esc(w)}(?![\\w-])`, "g")) || []).length;
  const DEFAULT = ["ICMP", "ARP", "TCP", "UDP"];
  // The lab's own protocols, most-taught first: a preset the workbook names (**OSPF** preset, a Live card's
  // filter) beats a lab.yaml tag, which beats mentions in the text. At most `max`, then Everything.
  function rank(lab, max = 8) {
    const readme = (lab && lab.readme) || "", tags = new Set(((lab && lab.tags) || []).map(t => String(t).toLowerCase()));
    const named = new Set([...readme.matchAll(/\*\*([^*\n]{1,30})\*\*\s+(?:capture\s+)?preset\b/g)].map(m => m[1]));
    const filters = new Set([...readme.matchAll(/^\s*filter:\s*(.+?)\s*$/gm)].map(m => m[1].replace(/^["']|["']$/g, "")));
    const scored = data.presets.filter(p => p.group !== "Everything").map(p => {
      const keys = [...words(p), ...(p.tags || [])].map(w => w.toLowerCase());
      const mentions = p.quiet ? 0 : words(p).reduce((n, w) => n + count(readme, w), 0);
      const score = (named.has(p.name) || filters.has(p.name) || (p.filter && filters.has(p.filter)) ? 1000 : 0)
        + (keys.some(k => tags.has(k)) ? 100 : 0) + mentions;
      return {p, score};
    }).filter(x => x.score >= 3).sort((a, b) => b.score - a.score);
    let own = scored.slice(0, max).map(x => x.p);
    if (!own.length) own = DEFAULT.map(byName).filter(Boolean);
    const every = data.presets.filter(p => p.group === "Everything");
    return {own: [...own, ...every], more: data.presets.filter(p => !own.includes(p) && !every.includes(p))};
  }
  return {ready, all, byName, resolve, rank, groups: () => data.groups};
})();
