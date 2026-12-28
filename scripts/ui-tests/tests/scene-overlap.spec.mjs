// No label covers another, and no arrow or line crosses a label, on any scene card at any step, at
// 1920x1080 (user, Dec 19: table arrows must stay readable). A scene card (```show with a `scene:`,
// scene.js) draws lanes, a tree, tables with arrows between rows, a ladder or a terminal. This draws every
// state each card can reach (its start, then after each step), measures what the browser drew, and fails on:
//   * two labels (texts, chips, cells' text) from different items covering each other;
//   * an arrow or line (table refs, commit edges, outline lines, ladder messages) passing through a label
//     that isn't its own;
//   * a label outside the drawing (cut off).
// It walks the fixture (scene-fixture.md, one card of every type) and every scene card in the course, so a
// new card is covered without touching this file. SCENE_IDS=<id>,<id> checks only those labs or lessons.
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const FIXTURE = readFileSync(new URL("./scene-fixture.md", import.meta.url), "utf8");
const HOST = "ospf-reading-lsas-lsdb-and-spf";   // a reading lesson whose workbook the fixture stands in for

// Runs in the page: the problems on one scene card, as text lines.
function checkCard(card) {
  const spec = SHOW_SPECS[+card.dataset.show], out = new Set(), n = (spec.simulate || []).length;
  const K = 1.5;   // a cover of more than 1.5 px each way counts (as labels.spec.mjs)
  const cover = (a, b) => Math.min(a.right, b.right) - Math.max(a.left, b.left) > K && Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > K;
  const inside = (p, b) => p.x > b.left + K && p.x < b.right - K && p.y > b.top + K && p.y < b.bottom - K;
  for (let k = 0; k <= n; k++) {
    const {state, changed} = SIMSTEPS.stateAt(spec, k);
    SCENEDRAW.draw(card, spec, state, k ? changed : null, {k});
    card.querySelectorAll("svg.scene").forEach(svg => {
      const box = svg.getBoundingClientRect(), labels = [];
      // a label: a text, or a chip (its pill and its text are one item); its item is the nearest group
      // with data-item / data-row, or the label itself
      svg.querySelectorAll("text").forEach((t, i) => {
        if (!t.textContent.trim()) return;
        const chip = t.closest(".sc-chip"), el = chip ? chip.querySelector("rect") : t;
        const owner = t.closest(".sc-chip, .sc-msg, .sc-tr, [data-item]") || t;
        const b = el.getBoundingClientRect(); if (b.width < 0.5) return;
        labels.push({b, owner, text: t.textContent, el: t});
        if (b.left < box.left - K || b.right > box.right + K || b.top < box.top - K || b.bottom > box.bottom + K)
          out.add(`step ${k}: "${t.textContent}" is cut off at the edge of the drawing`);
      });
      for (let i = 0; i < labels.length; i++) for (let j = i + 1; j < labels.length; j++) {
        const a = labels[i], b = labels[j];
        if (a.owner === b.owner || a.owner.contains(b.el) && b.owner.contains(a.el)) continue;
        if (a.el.closest(".sc-chip") && a.el.closest(".sc-chip") === b.el.closest(".sc-chip")) continue;
        if (cover(a.b, b.b)) out.add(`step ${k}: "${a.text}" × "${b.text}"`);
      }
      // lines and arrows: sample each path every 2 px and look for a point inside a label it doesn't own
      svg.querySelectorAll(".sc-ref, .sc-edge, .sc-tline, .sc-msg line, .sc-grid").forEach(line => {
        const own = line.closest(".sc-msg");
        const len = line.getTotalLength ? line.getTotalLength() : 0, m = line.getScreenCTM(); if (!len || !m) return;
        for (let d = 0; d <= len; d += 2) {
          const p = line.getPointAtLength(d), q = new DOMPoint(p.x, p.y).matrixTransform(m);
          const hit = labels.find(l => l.owner !== own && !(own && own.contains(l.el)) && inside(q, l.b));
          if (hit) { out.add(`step ${k}: a ${line.getAttribute("class") || "line"} crosses "${hit.text}"`); break; }
        }
      });
    });
    // a terminal never scrolls sideways: its lines wrap
    card.querySelectorAll(".sc-term pre").forEach(pre => { if (pre.scrollWidth > pre.clientWidth + 1) out.add(`step ${k}: the terminal is wider than its box`); });
  }
  SCENEDRAW.draw(card, spec, SIMSTEPS.stateAt(spec, 0).state, null, null);
  return [...out];
}

async function checkAll(page) {
  return page.evaluate(src => {
    const check = new Function("return " + src)();
    return [...document.querySelectorAll(".panel.md .scenecard[data-show]")].map(card =>
      ({title: card.querySelector(".t").textContent.replace(/^▶\s*/, "").trim(), probs: check(card)}));
  }, checkCard.toString());
}

test("no labels overlap and no arrow crosses a label on the fixture's scene cards, at 1920x1080", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  await page.route(new RegExp(`/api/labs/${HOST}$`), async r => { const j = await (await r.fetch()).json(); j.readme = FIXTURE; await r.fulfill({ json: j }); });
  // a busy Mac can leave the app at "loading…" past the default 8 s (#2725): wait as the course parts do below
  // (45 s, then one fresh page load and 90 s), then count the cards
  test.setTimeout(180_000);
  const opened = timeout => page.waitForFunction(id => typeof lab !== "undefined" && lab && lab.id === id &&
    document.querySelector(".panel.md .scenecard[data-show]"), HOST, { timeout });
  await page.goto(`/#${HOST}`);
  try { await opened(45_000); } catch { await page.goto(`/#${HOST}`); await opened(90_000); }
  await expect(page.locator(".panel.md .scenecard[data-show]")).toHaveCount(13);
  const res = await checkAll(page);
  expect(res.flatMap(({title, probs}) => probs.map(p => `${title} | ${p}`))).toEqual([]);
});

// The whole course is checked in PARTS tests, each with its own time limit: one test over every card
// ran into its 240 s limit on a busy CI Mac as the course grew, and a retry then redid all of it (#1201);
// four parts then ran close to 4 min each, so a slow shard ran out of its job limit (#1321).
// The course scan (every lab's workbook) runs once per worker, in parallel batches; the first part a worker
// runs gets extra time for it, so the scan no longer eats that part's own 240 s (#1539). 12 parts as the course grows.
const PARTS = 12;
let sceneIds = null;   // the labs and lessons whose workbook has a scene card, found once per worker
async function idsWithScenes(request) {
  const only = (process.env.SCENE_IDS || "").split(",").filter(Boolean);
  if (only.length) return only;
  if (sceneIds) return sceneIds;
  const labs = (await (await request.get("/api/labs")).json()).map(l => l.id);
  // CI works the list out once, before the shards (scripts/ci/scene-ids.py, ~6 s; this scan took ~124-140 s in
  // each shard that ran a part, Gitea #1767). Labs it didn't look at (one a test made, say) are scanned here.
  const known = new Set((process.env.SCENE_KNOWN || "").split(",").filter(Boolean));
  const given = new Set((process.env.SCENE_ALL || "").split(",").filter(Boolean));
  const todo = known.size ? labs.filter(id => !known.has(id)) : labs;
  const has = new Map();
  for (let i = 0; i < todo.length; i += 16) {
    await Promise.all(todo.slice(i, i + 16).map(async id => {
      const r = await request.get(`/api/labs/${encodeURIComponent(id)}`); if (!r.ok()) return;
      const readme = (await r.json()).readme || "";
      has.set(id, /^```show[^\n]*\n(?:(?!^```)[\s\S])*?^scene:/m.test(readme));
    }));
  }
  return (sceneIds = labs.filter(id => has.has(id) ? has.get(id) : given.has(id)));   // course order, as before
}

for (let part = 0; part < PARTS; part++) {
  test(`no labels overlap and no arrow crosses a label on any scene card in the course, at 1920x1080 (part ${part + 1}/${PARTS})`, async ({ page, request }) => {
    test.setTimeout(sceneIds ? 240_000 : 420_000);
    await page.setViewportSize({ width: 1920, height: 1080 });
    const all = await idsWithScenes(request);
    const ids = all.filter((_, i) => i % PARTS === part);
    test.skip(!ids.length, "no scene cards in this part of the course");
    const problems = [];
    await page.goto("/");
    const open = id => page.evaluate(id => {   // AS_LINKED: open an FRR version as it is, not the version the lab mode lists
      const p = document.querySelector(".panel.md"); if (p) p.dataset.old = "1"; AS_LINKED.add(id); location.hash = id; }, id);
    const opened = (id, timeout) => page.waitForFunction(id => typeof lab !== "undefined" && lab && lab.id === id &&
      document.querySelector(".panel.md:not([data-old])"), id, { timeout });
    const stuck = [];
    for (const id of ids) {
      await open(id);
      // a lesson that sits at "loading…" (Dec 24: one hang cost the whole 420 s test limit, then a retry of the
      // whole part) gets one fresh page load; stuck twice fails as before. Each stuck lesson is logged.
      try { await opened(id, 45_000); } catch {
        stuck.push(id);
        await page.goto("/"); await open(id); await opened(id, 90_000);
      }
      for (const {title, probs} of await checkAll(page)) for (const p of probs) problems.push(`${id} | ${title} | ${p}`);
    }
    console.log(`part ${part + 1}/${PARTS}: ${ids.length} of ${all.length} labs and lessons with scene cards, ${problems.length} problems` +
      (stuck.length ? `; stuck at loading, opened again: ${stuck.join(", ")}` : ""));
    expect(problems).toEqual([]);
  });
}
