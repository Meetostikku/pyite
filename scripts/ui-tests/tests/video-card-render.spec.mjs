// Video card rendering fixes (Dec 23): the think chip (#1340), in-flight packet labels on stage cards (#1400),
// marked sequence-diagram notes (#1401) and card table text size (#1404).
import { test, expect } from "@playwright/test";

test.beforeEach(async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });   // the video frame
  await page.goto("/");
  await page.waitForFunction(() => typeof vchip === "function" && typeof STAGEDRAW !== "undefined");
});

test("the 'Pause and decide' chip never covers the stage (#1340)", async ({ page }) => {
  const r = await page.evaluate(() => {
    const bar = document.createElement("div"); bar.id = "player"; document.body.appendChild(bar);
    videoStage(bar);
    document.getElementById("vtitle").innerHTML = "<b>A lab title</b><span>A step title</span><span class=muted>2 / 3</span>";
    const main = document.getElementById("vmain");
    main.innerHTML = `<div style="width:100%;height:100%;background:#333"></div>`;   // a card filling the stage
    const c = vchip("Pause and decide · 4", "vthink");
    const a = c.getBoundingClientRect(), m = main.getBoundingClientRect(), t = document.getElementById("vtitle").getBoundingClientRect();
    const overlap = Math.max(0, Math.min(a.right, m.right) - Math.max(a.left, m.left)) * Math.max(0, Math.min(a.bottom, m.bottom) - Math.max(a.top, m.top));
    const out = {overlap, shown: a.width > 0 && a.height > 0, inTitle: a.top >= t.top - 1 && a.bottom <= t.bottom + 1 && a.right <= innerWidth};
    videoEnd(); bar.remove();
    return out;
  });
  expect(r.shown).toBe(true);
  expect(r.overlap, "the chip covers none of the stage").toBe(0);
  expect(r.inTitle, "the chip sits inside the title line").toBe(true);
});

// Plays one stage card's first step on a stepped clock (as stage-overlap.spec.mjs does) and returns, per tick,
// each moving frame's label and tag rects, in the drawing's own units, and the drawing's view box.
async function playFrames(page, spec) {
  return page.evaluate(spec => {
    const card = document.createElement("div"); card.className = "show stagecard"; card.innerHTML = `<div class="stagebox"></div>`;
    card.style.width = "900px"; document.body.appendChild(card);
    const box = card.querySelector(".stagebox"), st = STAGE.parse(spec.stage); box.innerHTML = STAGEDRAW.svg(st);
    const svg = box.querySelector("svg"), vb = svg.viewBox.baseVal;
    const raf = window.requestAnimationFrame, pnow = performance.now, sto = window.setTimeout;
    let now = 0, queue = [], timers = [];
    window.requestAnimationFrame = cb => { queue.push(cb); return queue.length; };
    performance.now = () => now;
    window.setTimeout = (cb, ms) => { timers.push({due: now + (+ms || 0), cb}); return timers.length; };
    const toUser = r => { const m = svg.getScreenCTM().inverse(), p = new DOMPoint(r.left, r.top).matrixTransform(m), q = new DOMPoint(r.right, r.bottom).matrixTransform(m);
      return {x1: p.x, y1: p.y, x2: q.x, y2: q.y}; };
    const ticks = [];
    try {
      const sim = {timers: []}, surf = STAGEDRAW.surface(card, spec);
      surf.draw(sim, SIMSTEPS.stateAt(spec, 0).state, null);
      const frames = SIMSTEPS.frames(spec.simulate[0], 2), end = SIMSTEPS.duration(spec.simulate[0], 2);
      let next = 0;
      for (now = 0; now <= end; now += 20) {
        while (next < frames.length && frames[next].at * 1000 <= now) surf.frame(sim, frames[next++]);
        timers.filter(t => t.due <= now).forEach(t => { timers.splice(timers.indexOf(t), 1); t.cb(); });
        const q = queue; queue = []; q.forEach(cb => cb(now));
        ticks.push([...svg.querySelectorAll(".st-pkt")].filter(g => g.getAttribute("transform")).map(g => {
          const [x, y] = g.getAttribute("transform").match(/-?[\d.]+/g).map(Number);
          const parts = [g.querySelector(":scope > text"), g.querySelector(".st-tag rect")].filter(Boolean);
          return {x, y, boxes: parts.map(e => toUser(e.getBoundingClientRect()))};
        }));
      }
    } finally { window.requestAnimationFrame = raf; performance.now = pnow; window.setTimeout = sto; card.remove(); }
    return {vb: {x: vb.x, y: vb.y, w: vb.width, h: vb.height}, nodes: st.nodes.map(n => ({x: n.x, y: n.y})), ticks};
  }, spec);
}

test("an in-flight packet label stays inside the stage drawing (#1400)", async ({ page }) => {
  // a long label on a link along the drawing's right edge, as basics-primer Part 6 had it spill onto the panel
  const spec = {title: "edge", simplifies: "x", stage: {nodes: {pc1: {at: [40, 40], kind: "host"}, r1: [300, 40], r2: [300, 240], srv: {at: [40, 240], kind: "host"}},
    links: ["pc1-r1", "r1-r2", "r2-srv"]}, simulate: [{caption: "c", send: [{path: ["r1", "r2"], label: "echo request TTL 64, a long label"}]}]};
  const r = await playFrames(page, spec);
  const {vb} = r, out = [];
  for (const t of r.ticks) for (const p of t) for (const b of p.boxes)
    if (b.x1 < vb.x - 1 || b.x2 > vb.x + vb.w + 1 || b.y1 < vb.y - 1 || b.y2 > vb.y + vb.h + 1) out.push(`at ${p.x},${p.y}: ${JSON.stringify(b)}`);
  expect(r.ticks.flat().length).toBeGreaterThan(10);
  expect(out.slice(0, 3), "label boxes past the view box").toEqual([]);
});

test("the labels and tags of two packets in flight at once do not overlap (#1400)", async ({ page }) => {
  // routing-reading-ipv6-nd-and-mtu Part 4: two fragments, each with a label and a field tag, close behind each other
  const frag = (n, at, off, m) => ({path: ["h1", "r1", "r2"], label: `fragment ${n}`, at,
    pdu: {proto: "IPv6 Fragment header", Identification: "0x1a2b", Offset: off, "M flag": m}, tag: ["Offset", "M flag"]});
  const spec = {title: "frags", simplifies: "x", stage: {nodes: {h1: {at: [40, 135], kind: "host"}, r1: [300, 135], r2: [560, 135]}, links: ["h1-r1", "r1-r2"]},
    simulate: [{caption: "c", send: [frag(1, 0, "0", "1"), frag(2, 0.35, "181 (×8 bytes)", "0")]}]};   // half a hop behind
  const r = await playFrames(page, spec);
  const near = p => r.nodes.some(n => Math.hypot(n.x - p.x, n.y - p.y) < 45);   // leaving or reaching a node: crowded by design
  const cover = (a, b) => Math.max(0, Math.min(a.x2, b.x2) - Math.max(a.x1, b.x1)) > 1.5 && Math.max(0, Math.min(a.y2, b.y2) - Math.max(a.y1, b.y1)) > 1.5;
  let both = 0, hits = 0;
  for (const t of r.ticks) {
    if (t.length < 2 || t.every(near)) continue;   // one at a node and one on the link (as on the sheet) counts
    both++;
    if (t[0].boxes.some(a => t[1].boxes.some(b => cover(a, b)))) hits++;
  }
  expect(both, "ticks with both packets between nodes").toBeGreaterThan(5);
  expect(hits, `ticks (of ${both}) where one packet's label or tag covers the other's`).toBe(0);
});

test("a marked sequence-diagram note keeps its text inside its box (#1401)", async ({ page }) => {
  const r = await page.evaluate(() => {
    const root = document.createElement("div"); root.id = "vstage";
    const text = "too big for the narrow link: dropped";
    // as Mermaid draws a note: a rect sized to the text at its normal weight, then the text centred in it
    root.innerHTML = `<svg width="600" height="80" style="font-family: sans-serif"><g><rect class="note" x="10" y="10" height="40" width="10"/>
      <text class="noteText" x="0" y="35" style="font-size: 16px; text-anchor: middle"><tspan x="0">${text}</tspan></text></g></svg>`;
    document.body.appendChild(root);
    const t = root.querySelector("text"), rect = root.querySelector("rect"), w = t.getBBox().width;
    rect.setAttribute("width", String(w + 8)); t.setAttribute("x", String(10 + (w + 8) / 2)); t.querySelector("tspan").setAttribute("x", String(10 + (w + 8) / 2));
    const lit = markOne(root, text);
    const tb = t.getBBox(), rb = rect.getBBox();
    const out = {lit, marked: t.classList.contains("pmark") && rect.classList.contains("pmark"), inside: tb.x >= rb.x - 0.5 && tb.x + tb.width <= rb.x + rb.width + 0.5};
    root.remove(); return out;
  });
  expect(r.lit).toBeGreaterThan(0);
  expect(r.marked, "the note's text and box are marked").toBe(true);
  expect(r.inside, "the marked text fits its box").toBe(true);
});

test("a wide stage card's table text stays at least 18 px once its steps fill in (#1404)", async ({ page }) => {
  const r = await page.evaluate(async () => {
    const bar = document.createElement("div"); bar.id = "player"; document.body.appendChild(bar);
    videoStage(bar);
    document.getElementById("vstage").className = "v-card";
    const main = document.getElementById("vmain");
    // a wide, short stage above its text (as shell-primer Part 1): the drawing takes the height the text leaves
    main.innerHTML = `<div class="show stagecard vwide"><div class="t">▶ A wide stage</div><div class="muted">Step through it.</div>
      <div class="stagebox"><svg class="stage" viewBox="0 0 800 264" style="--stage-w:800px"><rect width="800" height="264" fill="#222"/><text x="20" y="40" style="font-size:9.5px">chip</text></svg></div>
      <div class="stagenote"><b>Simulated, not real packets.</b> A note.</div><div class="simsteps"></div></div>`;
    const card = main.firstElementChild;
    await new Promise(r => requestAnimationFrame(r)); vgrowCard(); vfitCard();
    // then the step area fills in: a caption and a table (sim.js), and the card is fitted again (playRedrawn)
    const rows = Array.from({length: 3}, (_, i) => `<tr><td>${i + 1}</td><td>program ${i}</td><td>asked the kernel to do thing ${i}</td></tr>`).join("");
    card.querySelector(".simsteps").innerHTML = `<div class="simcap">A caption that runs over two lines of the step area, as the step captions do in these cards, more or less.</div>
      <div class="simtab"><div class="muted">who did what</div><table class="hops"><tr><th>step</th><th>program</th><th>asked the kernel to</th></tr>${rows}</table></div>`;
    vfitCard();
    const z = parseFloat(card.style.zoom) || 1, px = e => parseFloat(getComputedStyle(e).fontSize) * z;
    const out = {td: px(card.querySelector(".simtab td")), title: px(card.querySelector(".simtab > .muted")),
      fits: card.getBoundingClientRect().bottom <= main.getBoundingClientRect().bottom + 1, stage: card.querySelector("svg.stage").getBoundingClientRect().height};
    out.stageText = out.stage / 264 * 9.5;   // the drawing's smallest text (a port chip, 9.5 units), px on screen
    videoEnd(); bar.remove();
    return out;
  });
  expect(r.fits, "the card fits the frame").toBe(true);
  // the drawing gave up the height its text could spare, so the card is not shrunk and the table keeps its
  // 24 px (it was shrunk with the whole card)
  expect(r.td, "table body text, px on screen").toBeGreaterThanOrEqual(23.3);
  expect(r.title, "table title, px on screen").toBeGreaterThanOrEqual(17);
  expect(r.stage, "the drawing keeps a fair share of the frame").toBeGreaterThan(0.4 * 866);
  expect(r.stageText, "and its smallest text still reads at about 18 px").toBeGreaterThanOrEqual(17.5);
});
