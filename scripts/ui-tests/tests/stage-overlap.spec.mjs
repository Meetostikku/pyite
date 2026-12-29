// No label covers another on any stage card, at any step, in any reading lesson (user, Dec 11, Q60).
// A stage card (```show with a `stage:`, stage.js) draws its own small topology and plays its captioned
// steps on it. This walks every one of them: for each step it draws the state before it, plays the
// step's frames on a stepped clock (so it is fast and the same every run), measures every label as the
// browser draws it, and then checks the state after the step with its drop marks. Labels are node names
// and captions, link labels, port chips, frame labels, frame tags (the key fields under a dot) and drop
// marks; any two of them that cover each other fail the test, as does a label on another node's shape.
//
// The lessons come from the course itself (/api/labs, type "reading"), split over a few tests that each
// keep one page and switch lessons in it, so a new lesson is covered without touching this file.
// STAGE_IDS=<id>,<id> runs the same check on the given labs (or lessons), for stage cards in a lab workbook.
// Q60_DEBUG=1 adds, for a moving label, how long it covered the other one and where the frames were.
import { test, expect } from "./fixtures.mjs";

const SHARDS = 4;

// Known overlaps, each with its Gitea issue: "<lesson> | <card title> | <hit> #N", the part before " #"
// matched as a prefix of the reported line. Keep it empty if you can: fix the placement (stage.js,
// place.js) or the lesson's stage instead.
const ALLOW = [
];

// Everything below runs in the page. Returns the problems on one stage card, as text lines.
function checkCard(card, debug) {
  const spec = SHOW_SPECS[+card.dataset.show], box = card.querySelector(".stagebox");
  const st = STAGE.parse(spec.stage), svg = () => box.querySelector("svg");
  const steps = spec.simulate || [];
  const out = new Set();
  // the drawing's own units: a hit is a cover of more than 1.5 units each way (as labels.spec.mjs counts)
  const scale = () => { const s = svg(), vb = s.viewBox.baseVal, r = s.getBoundingClientRect(); return r.width / vb.width; };
  const items = () => {
    const s = svg(), L = [], add = (kind, group, el, text, moving = false) => {
      const b = el.getBoundingClientRect(); if (b.width > 0.5 && b.height > 0.5) L.push({kind, group, b, text, moving});
    };
    s.querySelectorAll(".st-node").forEach(g => {
      const id = g.dataset.n, shape = g.querySelector(":scope > rect, :scope > circle"), cap = g.querySelector(".st-under");
      if (shape) add("node", "n:" + id, shape, id);
      if (cap) add("caption", "n:" + id, cap, cap.textContent);
    });
    s.querySelectorAll(".st-llabel").forEach((g, i) => add("link label", "l" + i, g.querySelector("rect"), g.textContent));
    s.querySelectorAll(".st-chip").forEach((g, i) => add("chip", "c" + i, g.querySelector("rect"), g.querySelector("text").textContent));
    s.querySelectorAll(".st-pkt").forEach((g, i) => {
      const lbl = g.querySelector(":scope > text"), tag = g.querySelector(".st-tag");
      if (!g.getAttribute("transform")) return;   // not drawn yet
      // a frame sets off from a node's centre and arrives at one, among that node's caption and chips:
      // there its label and tag go where they cover least (stage.js), so they count only between nodes
      const [x, y] = g.getAttribute("transform").match(/-?[\d.]+/g).map(Number), path = g.dataset.path.split(","), h = +g.dataset.hop;
      if ([path[h], path[h + 1]].some(id => { const n = st.nodes.find(m => m.id === id); return n && Math.hypot(n.x - x, n.y - y) < NEAR; })) return;
      // a label with nowhere clear fades (stage.js, #135): it is drawn see-through on purpose
      if (lbl && lbl.style.opacity === "") add("frame label", "p" + i, lbl, lbl.textContent, true);
      if (tag && tag.style.opacity === "") add("frame tag", "p" + i, tag.querySelector("rect"), tag.textContent, true);
    });
    s.querySelectorAll(".st-drop").forEach((g, i) => {
      add("drop", "d" + i, g.querySelector("circle"), "✕"); add("drop", "d" + i, g.querySelector(".why"), g.querySelector(".why").textContent);
    });
    return L;
  };
  const hits = () => {
    const L = items(), k = 1.5 * scale(), res = [];
    for (let i = 0; i < L.length; i++) for (let j = i + 1; j < L.length; j++) {
      const a = L[i], b = L[j];
      if (a.group === b.group || (a.kind === "node" && b.kind === "node")) continue;
      // two frames passing each other on their way is motion, not a layout
      if (a.moving && b.moving) continue;
      if (Math.min(a.b.right, b.b.right) - Math.max(a.b.left, b.b.left) > k && Math.min(a.b.bottom, b.b.bottom) - Math.max(a.b.top, b.b.top) > k)
        res.push({key: `${a.kind} "${a.text}" × ${b.kind} "${b.text}"`, moving: a.moving || b.moving});
    }
    return res;
  };
  // a stepped clock for the frames' animation (stage.js uses requestAnimationFrame, performance.now and
  // setTimeout, which takes a frame off 250 ms after it arrives)
  const raf = window.requestAnimationFrame, pnow = performance.now, sto = window.setTimeout, cto = window.clearTimeout;
  let now = 0, queue = [], timers = new Map(), seq = 0;
  window.requestAnimationFrame = cb => { queue.push(cb); return queue.length; };
  performance.now = () => now;
  window.setTimeout = (cb, ms) => { timers.set(++seq, {due: now + (+ms || 0), cb}); return seq; };
  window.clearTimeout = id => timers.delete(id);
  const tick = () => {
    for (const [id, t] of [...timers]) if (t.due <= now) { timers.delete(id); t.cb(); }
    const q = queue; queue = []; q.forEach(cb => cb(now));
  };
  const DT = 20, K = 2;   // 20 ms a tick; K = ANIM.k at the default 1× speed
  // a moving label that covers something only while it glides (220 ms) or brushes past is fine: it
  // counts when it covers the same thing for longer than this
  const SUSTAIN = 300, NEAR = 45;
  try {
    box.innerHTML = STAGEDRAW.svg(st);
    const sim = {timers: []}, surf = STAGEDRAW.surface(card, spec);
    for (let k = 0; k <= steps.length; k++) {
      const after = SIMSTEPS.stateAt(spec, k);
      if (k > 0) {
        surf.clear(); timers.clear(); queue = [];
        surf.draw(sim, SIMSTEPS.stateAt(spec, k - 1).state, null);
        const frames = SIMSTEPS.frames(steps[k - 1], K).sort((a, b) => a.at - b.at);
        const end = SIMSTEPS.duration(steps[k - 1], K) + 300;   // and the last frame's 250 ms at its end
        let next = 0;
        const run = new Map(), worst = new Map();   // hit -> how long it has lasted, and its longest stretch
        for (now = 0; now <= end; now += DT) {
          while (next < frames.length && frames[next].at * 1000 <= now) {
            const f = frames[next++];
            surf.frame(sim, f);
            const g = box.querySelector(".st-fx > .st-pkt:last-child"); if (g) g.dataset.path = f.path.join(",");
          }
          tick();
          const seen = new Set();
          for (const h of hits()) {
            seen.add(h.key);
            const t = (run.get(h.key) || 0) + DT; run.set(h.key, t);
            if (!h.moving) { out.add(`step ${k}: ${h.key}`); continue; }
            if (!worst.has(h.key) || worst.get(h.key).t < t) worst.set(h.key, {t, at: now - t + DT,
              where: debug ? [...box.querySelectorAll(".st-pkt")].map(g => `${g.getAttribute("transform")} hop ${g.dataset.hop} tag ${g.querySelector(".st-tag")?.getAttribute("transform")} label ${g.querySelector(":scope > text")?.getAttribute("transform")}`).join("; ") : ""});
          }
          for (const key of run.keys()) if (!seen.has(key)) run.delete(key);
        }
        for (const [key, w] of worst) if (w.t > SUSTAIN)
          out.add(`step ${k} (moving): ${key}` + (debug ? ` for ${w.t} ms from ${w.at} ms: ${w.where}` : ""));
      }
      surf.draw(sim, after.state, after.changed);   // the step settles: its chips, beside its drop marks
      for (const h of hits()) out.add(`step ${k}: ${h.key}`);
    }
    timers.clear();
    surf.stop();
  } finally {
    window.requestAnimationFrame = raf; performance.now = pnow; window.setTimeout = sto; window.clearTimeout = cto;
  }
  return [...out];
}

for (let shard = 0; shard < SHARDS; shard++) {
  test(`no labels overlap on any stage card in reading lessons, part ${shard + 1} of ${SHARDS}`, async ({ page, request }) => {
    test.setTimeout(240_000 + 180_000);   // and room for one stuck lesson's reload (#2724)
    await page.setViewportSize({ width: 1920, height: 1080 });
    // STAGE_IDS=lab-a,lab-b checks those labs or lessons instead (a lab's stage cards, which CI doesn't walk)
    const only = (process.env.STAGE_IDS || "").split(",").filter(Boolean);
    const labs = only.length ? only : (await (await request.get("/api/labs")).json()).filter(l => l.type === "reading").map(l => l.id);
    if (!only.length) expect(labs.length).toBeGreaterThan(50);
    const mine = labs.filter((_, i) => i % SHARDS === shard);
    const problems = [];
    let cards = 0;
    await page.goto("/");
    // AS_LINKED: open an FRR version as it is. Under Lab versions = Mixed (the default) its hash opens the SR Linux
    // original instead, so lab.id never became the FRR id once a lab was open (Gitea #1648); scene-overlap does the same
    const open = id => page.evaluate(id => { const p = document.querySelector(".panel.md"); if (p) p.dataset.old = "1";
      AS_LINKED.add(id); location.hash = id; }, id);
    const opened = (id, timeout) => page.waitForFunction(id => typeof lab !== "undefined" && lab && lab.id === id
      && document.querySelector(".panel.md:not([data-old])"), id, { timeout });
    const stuck = [];
    for (const id of mine) {
      await open(id);
      // a lesson that sits at "loading…" on a busy machine gets one fresh page load, as in scene-overlap (#2724):
      // 45 s, then 90 s; stuck twice fails as before. Each stuck lesson is logged.
      try { await opened(id, 45_000); } catch {
        stuck.push(id);
        await page.goto("/"); await open(id); await opened(id, 90_000);
      }
      // all of a lesson's cards in one go: the workbook can be drawn again between two calls (a learner's
      // progress loading), and nothing here needs the card on screen
      const res = await page.evaluate(([src, debug]) => {
        const check = new Function("return " + src)();
        return [...document.querySelectorAll(".panel.md .stagecard[data-show]")].map(card =>
          ({title: card.querySelector(".t").textContent.replace(/^▶\s*/, "").trim(), probs: check(card, debug)}));
      }, [checkCard.toString(), !!process.env.Q60_DEBUG]);
      cards += res.length;
      for (const {title, probs} of res) for (const p of probs) {
        const line = `${id} | ${title} | ${p}`;
        if (!ALLOW.some(a => line.startsWith(a.split(" #")[0].trim()))) problems.push(line);
      }
    }
    console.log(`part ${shard + 1}: ${mine.length} lessons, ${cards} stage cards, ${problems.length} overlaps` +
      (stuck.length ? `; stuck at loading, opened again: ${stuck.join(", ")}` : ""));
    expect(problems).toEqual([]);
  });
}
