// Full-text search (Gitea #1486): MiniSearch in a worker, so its index (about 100 MB of term maps over
// 10,000 hits) never sits in the page. The page starts this worker on the first search and ends it when
// search has been idle a while (search.js), which frees all of it.
//
// The index comes from the UI server (labctl/pyite/search.py builds it in MiniSearch's own serialized
// form); its `meta` says how the text was split, and a query is split the same way.
importScripts("vendor/minisearch-7.3.0/index.js");

let ready = null;   // Promise<{ms, tokenize, keep}>
const load = () => ready || (ready = (async () => {
  const r = await fetch("/api/search/index", {cache: "no-cache"});
  if (!r.ok) throw new Error(`the search index didn't load (${r.status})`);
  const {meta, index} = await r.json();
  const re = new RegExp(meta.token, "g"), stop = new Set(meta.stop);
  const tokenize = s => s.toLowerCase().normalize("NFKD").replace(/[̀-ͯ]/g, "").match(re) || [];
  const keep = t => !stop.has(t) && !(meta.drop_single_letters && t.length === 1 && !/\d/.test(t));
  const ms = MiniSearch.loadJS(index, {fields: meta.fields, storeFields: meta.store, tokenize,
    processTerm: t => keep(t) ? t : null});
  return {ms, tokenize, keep, boost: meta.boost};
})().catch(e => { ready = null; throw e; }));

// Every word must match (the last one as a prefix, while it is still being typed); a word of five
// letters or more may be off by one. With no hit at all, any word may match instead.
function find({ms, tokenize, keep, boost}, q, limit) {
  const words = tokenize(q).filter(keep);
  if (!words.length) return {hits: [], total: 0, words};
  const opt = {boost, prefix: (t, i, all) => i === all.length - 1 && t.length > 1,
    fuzzy: t => t.length >= 5 ? 1 : 0, weights: {fuzzy: 0.3, prefix: 0.6}};
  let res = ms.search(words.join(" "), {...opt, combineWith: "AND"}), any = false;
  if (!res.length && words.length > 1) { res = ms.search(words.join(" "), {...opt, combineWith: "OR"}); any = true; }
  return {total: res.length, any, words,
    hits: res.slice(0, limit).map(r => ({id: r.id, k: r.k, l: r.l, h: r.h, n: r.n, x: r.x, terms: r.terms}))};
}

onmessage = async ({data}) => {
  if (data.warm) { load().catch(() => {}); return; }
  try {
    const idx = await load();
    postMessage({seq: data.seq, ...find(idx, data.q || "", data.limit || 200)});
  } catch (e) {
    postMessage({seq: data.seq, error: e.message});
  }
};
