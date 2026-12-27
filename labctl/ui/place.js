// =====================================================================================
// One placement pass for the labels drawn on a topology (user, Dec 8: "one general placement pass in
// the renderer that nudges any label off captions/chips"). Every renderer (the lab topology in app.js
// and sim.js, the stage cards in stage.js, the overlay boxes over the topology) lays its labels out
// as before, then hands the movable ones to this pass with the boxes that never move (node bodies and
// their captions). Each movable label moves to the nearest free spot among the candidates its renderer
// offers: along its own link for a port chip, a drop mark or a port name, around the dot for a moving
// frame's label, the panel's corners for an overlay. The steps are bounded, so a label stays next to
// what it belongs to; where no spot is free it keeps the one that covers least.
//
// Pure: no DOM, no cytoscape, so it runs under node for the unit tests. A box is {x1, y1, x2, y2}.
// =====================================================================================
const PLACE = (() => {
  const box = (cx, cy, w, h) => ({x1: cx - w / 2, y1: cy - h / 2, x2: cx + w / 2, y2: cy + h / 2});
  const shift = (b, dx, dy) => ({x1: b.x1 + dx, y1: b.y1 + dy, x2: b.x2 + dx, y2: b.y2 + dy});
  // How much two boxes cover each other (0 when they only touch); `pad` keeps a small gap.
  const cover = (a, b, pad = 0) => Math.max(0, Math.min(a.x2, b.x2) - Math.max(a.x1, b.x1) + pad)
    * Math.max(0, Math.min(a.y2, b.y2) - Math.max(a.y1, b.y1) + pad);
  const hit = (a, b, pad = 0) => a.x1 < b.x2 + pad && b.x1 < a.x2 + pad && a.y1 < b.y2 + pad && b.y1 < a.y2 + pad;

  // Candidate spots along a link from p to q, for a label whose preferred spot is at fraction t0 of the
  // way and `off0` to the side (the side's unit normal is n). It may slide towards tMax and move up to
  // `outs` steps of `out` further out (and, with `flip`, to the other side). Sorted nearest first:
  // sliding along the link costs its distance, moving off it costs 1.5 times as much.
  function along(p, q, {t0, tMax = 0.5, step = 4, off0 = 0, n = null, out = 6, outs = 3, flip = true}) {
    const d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
    const nx = n ? n.x : -(q.y - p.y) / d, ny = n ? n.y : (q.x - p.x) / d;
    const offs = [off0];
    for (let k = 1; k <= outs; k++) offs.push(off0 + Math.sign(off0 || 1) * out * k);
    if (flip) for (let k = off0 ? 0 : 1; k <= outs; k++) offs.push(-(off0 + Math.sign(off0 || 1) * out * k));
    const spots = [], dir = tMax >= t0 ? 1 : -1, dt = step / d;
    for (let t = t0; dir * (tMax - t) >= -1e-9; t += dir * dt)
      for (const o of offs) spots.push({x: p.x + (q.x - p.x) * t + nx * o, y: p.y + (q.y - p.y) * t + ny * o, t, off: o,
        cost: Math.abs(t - t0) * d + 1.5 * Math.abs(o - off0)});
    if (!spots.length) spots.push({x: p.x + (q.x - p.x) * t0 + nx * off0, y: p.y + (q.y - p.y) * t0 + ny * off0, t: t0, off: off0, cost: 0});
    return spots.sort((a, b) => a.cost - b.cost);
  }
  // Candidate moves {dx, dy} for a w x h label whose centre sits `by` below a dot of radius r (negative:
  // above it): none first, then further out on its own side, then the other side of the dot, then beside
  // it; `step` apart, `steps` deep. For a moving frame's label (above its dot) and tag (below it).
  function around({by = 0, w = 0, h = 0, r = 6, step = 6, steps = 3}) {
    const sgn = by < 0 ? -1 : 1, out = [];
    for (let k = 0; k <= steps; k++) out.push({dx: 0, dy: sgn * step * k});
    for (let k = 0; k <= steps + 1; k++) out.push({dx: 0, dy: -sgn * (r + h / 2 + 2 + step * k) - by});
    for (const s of [1, -1]) for (let k = 0; k <= 1; k++) out.push({dx: s * (w / 2 + r + 4 + step * k), dy: -by});
    return out;
  }
  // The first spot (in the order given) where a w x h box, centred at the spot plus (cx, cy), covers
  // nothing in `taken`; else the first that covers only `soft` boxes (labels that may be covered when
  // nothing better is free, such as port names); else the one that covers least (the first such).
  // A spot with `parts` ([{cx, cy, w, h}]) is that many boxes instead (a drop mark: its dot and its reason).
  function choose(spots, w, h, taken, {cx = 0, cy = 0, pad = 0, soft = []} = {}) {
    let best = null, least = Infinity, softOnly = null;
    const covered = (bs, list) => { let o = 0; for (const b of bs) for (const t of list) if (hit(b, t, pad)) o += cover(b, t, pad) || 0.01; return o; };
    for (const s of spots) {
      const boxes = s.parts ? s.parts.map(q => box(s.x + q.cx, s.y + q.cy, q.w, q.h)) : [box(s.x + cx, s.y + cy, w, h)];
      const o = covered(boxes, taken), b = boxes[0];
      if (o === 0) {
        if (!soft.length || covered(boxes, soft) === 0) return {...s, clear: true, box: b, boxes};
        if (!softOnly) softOnly = {...s, clear: true, box: b, boxes, covers: 0};
      } else if (o < least) { least = o; best = {...s, clear: false, box: b, boxes, covers: o}; }
    }
    return softOnly || best;
  }
  // A moving frame's label (or tag) for one whole hop, decided once when the hop starts (#308: re-choosing
  // every animation frame made labels jump from side to side of the dot as it passed captions and chips).
  // `samples` are points along the hop ({x, y}, evenly spaced, start to end; a sample's `also` are extra
  // boxes to keep off there: the same frame's label, for its tag). `offs` are the candidate moves around the
  // dot (around(), preferred first). Each spot scores, at each sample, 1 when it covers nothing, 0.75 when
  // it covers only `soft` boxes, 0 when it covers a hard one. The plan is the spot that scores best over the
  // whole hop (the earlier on a tie); it moves to a second spot, once, only where that is clear for longer
  // than the first by at least `minRun` of the hop (a sustained stretch, not a chip it brushes past).
  // A sample's `avoid` are boxes that cost more than a hard one: `avoidCost` taken off the score where the spot
  // covers one (another frame's label, moving at the same time: two labels on each other read as neither, #1400).
  // Returns {spots: [o] or [o1, o2], at: the first sample of o2 (n when there is none), clear: per sample,
  // whether the spot in use there covers no hard box (where it does the label fades, #135)}.
  function plan(samples, offs, w, h, taken, {cx = 0, cy = 0, pad = 0, soft = [], minRun = 0.2, minFade = 4, avoidCost = 1} = {}) {
    const n = samples.length, m = offs.length;
    if (!n || !m) return {spots: [offs[0] || {dx: 0, dy: 0}], at: n, clear: samples.map(() => false)};
    const touches = (b, list) => list.some(t => hit(b, t, pad));   // as choose() counts it
    const score = [], hard = [];
    for (const o of offs) {
      const sc = [], hd = [];
      for (const s of samples) {
        const b = box(s.x + o.dx + cx, s.y + o.dy + cy, w, h);
        const ok = !touches(b, taken) && !(s.also && touches(b, s.also)), away = !(s.avoid && touches(b, s.avoid));
        hd.push(ok && away); sc.push(!away ? -avoidCost : !ok ? 0 : soft.length && touches(b, soft) ? 0.75 : 1);
      }
      score.push(sc); hard.push(hd);
    }
    const pre = score.map(sc => { const p = [0]; for (const v of sc) p.push(p[p.length - 1] + v); return p; });
    const tie = i => i * 1e-6;   // the earlier spot wins a tie
    let one = 0;
    for (let i = 1; i < m; i++) if (pre[i][n] - tie(i) > pre[one][n] - tie(one)) one = i;
    let best = {total: pre[one][n] - tie(one), spots: [one], at: n};
    for (let k = 1; k < n; k++) {
      let a = 0, b = -1;
      for (let i = 1; i < m; i++) if (pre[i][k] - tie(i) > pre[a][k] - tie(a)) a = i;
      for (let i = 0; i < m; i++) if (i !== a && (b < 0 || pre[i][n] - pre[i][k] - tie(i) > pre[b][n] - pre[b][k] - tie(b))) b = i;
      if (b < 0) continue;
      const total = pre[a][k] + pre[b][n] - pre[b][k] - tie(a) - tie(b);
      if (total > best.total + 1e-9 && total - (pre[one][n] - tie(one)) >= Math.max(1, minRun * n)) best = {total, spots: [a, b], at: k};
    }
    const clear = steady(samples.map((_, k) => hard[best.spots[k < best.at ? 0 : 1]][k]), minFade);
    return {spots: best.spots.map(i => offs[i]), at: best.at, clear};
  }
  // Fading follows the plan's covered stretches, not every sample: a covered run shorter than `k` samples
  // (a chip's corner) stays clear, then a clear gap shorter than `k` between two covered runs fades with
  // them, so the label doesn't blink as it passes a row of small things.
  function steady(clear, k) {
    const out = [...clear], runs = v => { const r = []; for (let i = 0; i < out.length;) { let j = i; while (j < out.length && out[j] === out[i]) j++; r.push([i, j, out[i]]); i = j; } return r; };
    for (const [i, j, v] of runs()) if (!v && j - i < k) out.fill(true, i, j);
    for (const [i, j, v] of runs()) if (v && j - i < k && i > 0 && j < out.length) out.fill(false, i, j);
    return out;
  }
  // Where a frame is in its hop's plan: `f` is how far along the hop it is (0..1). Returns {o, clear}.
  function planAt(pl, f) {
    const n = pl.clear.length, k = Math.max(0, Math.min(n - 1, Math.round(f * (n - 1))));
    return {o: pl.spots[k < pl.at ? 0 : 1], clear: n ? pl.clear[k] : true};
  }
  // How far along p -> q a point is (0..1), and `n` evenly spaced samples of that line (at least 2).
  const progress = (p, q, c) => { const dx = q.x - p.x, dy = q.y - p.y, d2 = dx * dx + dy * dy;
    return d2 ? Math.max(0, Math.min(1, ((c.x - p.x) * dx + (c.y - p.y) * dy) / d2)) : 1; };
  const samplesOf = (p, q, step) => { const n = Math.max(2, Math.min(80, Math.ceil(Math.hypot(q.x - p.x, q.y - p.y) / (step || 4)) + 1));
    return Array.from({length: n}, (_, k) => ({x: p.x + (q.x - p.x) * k / (n - 1), y: p.y + (q.y - p.y) * k / (n - 1)})); };
  // A label that has to move (a new hop, or its plan's one change) glides there in `ms` instead of jumping:
  // where it is `t` ms after it set off from `from` towards `to`.
  function glide(from, to, t, ms = 220) {
    if (!from || t >= ms) return to;
    const e = (1 - Math.cos(Math.PI * Math.max(0, t) / ms)) / 2;
    return {dx: from.dx + (to.dx - from.dx) * e, dy: from.dy + (to.dy - from.dy) * e};
  }
  // The pass: `items` in order (those placed first keep the better spots), each
  //   {w, h, cx, cy, spots, set(spot), soft}: its box size, its box centre relative to a spot, the
  //   candidate spots nearest first, what to do with the chosen one, and whether a later label may cover
  //   it when nothing else is free (port names: a chip on top of one still reads).
  // `fixed` are the boxes nothing may cover. Each placed label joins them (or the soft ones), so later
  // labels keep clear of it. Returns {hard, soft}: the boxes taken.
  function settle(items, fixed, pad = 0) {
    const hard = [...fixed], soft = [];
    for (const it of items) {
      if (!it || !it.spots || !it.spots.length) continue;
      const c = choose(it.spots, it.w, it.h, hard, {cx: it.cx || 0, cy: it.cy || 0, pad, soft});
      if (!c) continue;
      if (it.set) it.set(c);
      (it.soft ? soft : hard).push(...c.boxes);
    }
    return {hard, soft};
  }
  return {box, shift, cover, hit, along, around, choose, plan, steady, planAt, progress, samplesOf, glide, settle};
})();
if (typeof module !== "undefined") module.exports = PLACE;
