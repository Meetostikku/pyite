// A moving frame's label and tag keep one spot for a hop (#308, user: "the cards flip back and forth during
// transit"). The spot is planned once per hop; it may move mid-hop at most once (a sustained stretch where
// it would cover something), gliding there. Steps are played one at a time at the authored speed (2x), and
// every animation frame's label/tag offset is recorded; a "move" is a run of frames in which it changes.
import { test, expect, openLab } from "./fixtures.mjs";

// records [hop key, part, offset] per animation frame, for stage frames (SVG) and topology frames (cytoscape)
async function record(page) {
  await page.evaluate(() => {
    window.__mv = [];
    const tick = () => {
      document.querySelectorAll(".stagecard .st-pkt").forEach((g, i) => {
        const l = g.querySelector(":scope > text"), t = g.querySelector(".st-tag"), id = g.__id ||= `st${window.__mvN = (window.__mvN || 0) + 1}`;
        if (l) window.__mv.push([`${id}/${g.dataset.hop}`, `${id}/label`, l.getAttribute("transform")]);
        if (t) window.__mv.push([`${id}/${g.dataset.hop}`, `${id}/tag`, t.getAttribute("transform")]);
      });
      if (typeof cy !== "undefined" && cy) cy.nodes(".pkt").forEach(n => {
        const h = n.scratch("_hop"), key = `${n.id()}/${h ? `${h.b.x},${h.b.y}` : "-"}`;
        const m = e => `${e.pstyle("text-margin-x").pfValue.toFixed(1)},${e.pstyle("text-margin-y").pfValue.toFixed(1)}`;
        window.__mv.push([key, `${n.id()}/label`, m(n)]);
        const t = cy.getElementById("pkttag:" + n.id());
        if (t.nonempty()) window.__mv.push([key, `${n.id()}/tag`, m(t)]);
      });
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  });
}
// the largest number of mid-hop moves of any label or tag in any hop (the glide into a hop's spot as
// the hop starts is not counted), and how many hops were seen
async function movesPerHop(page) {
  const rows = await page.evaluate(() => window.__mv);
  const by = new Map();
  for (const [hop, part, off] of rows) { const k = `${hop}|${part}`; if (!by.has(k)) by.set(k, []); by.get(k).push(off); }
  let worst = 0;
  for (const offs of by.values()) {
    let moves = 0, moving = false;
    for (let i = 1; i < offs.length; i++) {
      const ch = offs[i] !== offs[i - 1];
      if (ch && !moving && i > 3) moves++;   // the first frames of a hop: gliding into its spot
      moving = ch;
    }
    worst = Math.max(worst, moves);
  }
  return {worst, hops: new Set(rows.map(r => r[0])).size};
}
async function playEachStep(page, card) {
  await card.locator('[data-mode="sim"]').click();
  await card.locator('[data-sim="play"]').click();                 // pause the autoplay: step by hand
  const n = Number((await card.locator(".simpos").textContent()).match(/of (\d+)/)[1]);
  for (let k = 1; k <= n; k++) {
    if (k > 1) await card.locator('[data-sim="next"]').click();
    await expect(card.locator(".simpos")).toHaveText(`step ${k} of ${n}`);
    // the step's frame may start a moment after the counter changes (a slow CI runner): see it appear first,
    // else "no frame on screen" is already true and the next click skips this step's hops
    const moving = () => !!document.querySelector(".st-pkt") || (typeof cy !== "undefined" && !!cy && cy.nodes(".pkt").nonempty());
    await page.waitForFunction(moving, null, { timeout: 5_000 }).catch(() => {});   // a step may send no frame
    await page.waitForFunction(m => !(new Function(`return (${m})()`))(), moving.toString(), { timeout: 15_000 });
  }
  return n;
}
test.describe.configure({ timeout: 90_000 });
test.beforeEach(async ({ page }) => { await page.addInitScript(() => localStorage.setItem("pyite.animSpeed", "2")); });

test("the DHCP relay stage card: a frame's label keeps one spot per hop", async ({ page }) => {
  await page.goto("/#basics-reading-dhcp-dns");
  const card = page.locator(".panel.md .stagecard").filter({ has: page.locator(".t", { hasText: "DORA through a relay agent" }) });
  await card.scrollIntoViewIfNeeded();
  await record(page);
  await playEachStep(page, card);
  const { worst, hops } = await movesPerHop(page);
  expect(hops).toBeGreaterThanOrEqual(8);         // 4 one-hop frames and 2 two-hop frames
  expect(worst).toBe(0);                          // a clear spot exists for each whole hop: it never moves
});

test("the relayed DHCP card on the topology: a frame's label and tag move at most once per hop", async ({ page }) => {
  await openLab(page, "basics-dhcp");
  const card = page.locator(".panel.md .show").filter({ has: page.locator(".t", { hasText: "Relayed DHCP across r1" }) }).first();
  await card.scrollIntoViewIfNeeded();
  await record(page);
  await playEachStep(page, card);
  const { worst, hops } = await movesPerHop(page);
  expect(hops).toBeGreaterThanOrEqual(8);
  expect(worst).toBeLessThanOrEqual(1);           // before #308: a label or tag jumped up to 10 times in one frame
});
