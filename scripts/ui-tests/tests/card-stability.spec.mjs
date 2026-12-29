// Narrated videos: a card must not jump while its steps play (user, 2026-12-20). In Play's video mode
// (replay, so no lab is needed), every step that steps a show card is walked through every card step,
// and each part of the card (the card, its caption, its tables, its drawing) and the topology's
// viewport must stay where it is, within a few pixels. A change may fade or highlight in place.
// The outputs are this test's own fixtures: no lab runs here.
import { test, expect } from "./fixtures.mjs";

const LABS = ["ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr", "ospf-adjacencies-p2p", "ospf-adjacencies-mtu-exstart"];
const TOL = 4;   // px

function fixture(lab, steps) {
  const out = {};
  for (const s of steps) {
    if (!(s.run || s.solve || s.check || s.test)) continue;
    const r = out[s.i] = {};
    if (s.run) r.run = { node: s.run.node, cmd: s.run.cmd, out: s.run.cmd.split("\n").filter(c => c.trim()).map(() => "fixture") };
    if (s.solve) r.solve = { task: s.solve, result: [] };
    if (s.check) r.check = [];
    if (s.test) r.test = { name: s.test, node: "r1", cmd: "true", out: "fixture" };
  }
  return { lab, captured: "fixture", steps: out };
}

for (const LAB of LABS) {
  test(`${LAB}: cards keep their place through every step`, async ({ page }) => {
    test.setTimeout(240_000);
    await page.setViewportSize({ width: 1920, height: 1080 });
    await page.goto(`/?video=1#${LAB}`);
    await page.waitForSelector("#btnPlay", { state: "visible" });
    await page.waitForFunction(() => window.pyitePlayNeeds && window.pyitePlayNeeds());
    const steps = await page.evaluate(() => window.pyitePlayNeeds());
    // the learner's 2× speed (the authored timings, ANIM in sim.js): the same frames in half the time; where a
    // card sits doesn't depend on how fast its packets move
    await page.addInitScript(([r]) => { window.PYITE_REPLAY = r; localStorage.setItem("pyite.animSpeed", "2"); }, [fixture(LAB, steps)]);
    await page.goto(`/?video=1&replay=1#${LAB}`);
    await page.waitForSelector("#btnPlay", { state: "visible" });
    await page.click("#btnPlay");
    await page.waitForSelector("#vstage");
    await page.evaluate(() => { document.querySelector("#player .pvoice").click(); document.querySelector("#player .ptog").click(); });   // muted, paused
    const cards = await page.evaluate(() => playSteps(document.querySelector(".panel.md")).map((s, i) => s.show && s.card ? i : -1).filter(i => i >= 0));
    const moves = [];
    for (const i of cards) {
      await page.evaluate(n => { const s = document.querySelector("#player .pscrub"); s.value = n; s.dispatchEvent(new Event("input")); }, i + 1);
      // paused, a jump only marks the step: open its card as playAct does (the video view first, then the card), so
      // this card is the one measured, in the place it plays. videoView waits for any view change still running,
      // such as the first step's own from the Play click: without it, that one moved the card after the first
      // measurement under load (Gitea #1645)
      await page.evaluate(async n => { const s = player.steps[n]; await videoView(s, player, "before");
        showSim(s.show, SHOW_SPECS[+s.show.dataset.show] || {}, {auto: false}); simReserve(show.sim); }, i);
      await page.waitForTimeout(1500);
      if (!await page.evaluate(() => !!(show && show.sim))) { moves.push(`step ${i + 1}: its card did not open`); continue; }
      const info = await page.evaluate(n => { const s = player.steps[n]; return { title: (SHOW_SPECS[+s.show.dataset.show] || {}).title, n: (SHOW_SPECS[+s.show.dataset.show] || {}).simulate.length }; }, i);
      let first = null;
      for (let k = 0; k <= info.n; k++) {
        await page.evaluate(k => simGo(show.sim, k, false), k);
        // the step's frames play, then its changes settle: wait for the card's own settled mark (sim.js simGo
        // sets it after the step's last frame), then for every CSS transition and animation to finish, so the
        // boxes are measured at rest. A fixed 2.6 s wait made this the longest test in CI (908 s, Dec 24) and
        // could measure a long step before it settled.
        await page.waitForFunction(() => show && show.sim && show.sim.settled, null, { timeout: 30_000 });
        await page.evaluate(() => Promise.race([   // finite ones only: a spinner or blink never finishes
          Promise.all(document.getAnimations().filter(a => a.effect && a.effect.getComputedTiming().endTime !== Infinity)
            .map(a => a.finished.catch(() => null))),
          new Promise(r => setTimeout(r, 3000))])
          .then(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))));
        const boxes = await page.evaluate(() => {
          const box = e => { if (!e || !e.getBoundingClientRect) return null; const r = e.getBoundingClientRect(); return r.width ? [r.x, r.y, r.width, r.height].map(Math.round) : null; };
          const card = show.sim.card, out = { card: box(card), caption: box(card.querySelector(".simcap")), stage: box(card.querySelector("svg.stage")) };
          card.querySelectorAll(".simtab table").forEach((t, j) => { out[`table ${j + 1}`] = box(t); });
          const v = window.pyite.topo.view();
          if (v && !card.querySelector("svg.stage")) out.topology = [Math.round(v.k * 1000), Math.round(v.x), Math.round(v.y), 0];
          return out;
        });
        if (!first) { first = boxes; continue; }
        for (const [part, b] of Object.entries(boxes)) {
          const a = first[part];
          if (!a || !b) { if (a || b) moves.push(`step ${i + 1} "${info.title}" card step ${k}: ${part} ${a ? "disappears" : "appears"}`); continue; }
          const d = b.map((v, j) => v - a[j]);
          if (d.some(v => Math.abs(v) > TOL)) moves.push(`step ${i + 1} "${info.title}" card step ${k}: ${part} moved/resized by [${d.join(", ")}] (x, y, w, h${part === "topology" ? "; zoom×1000, pan" : ""})`);
        }
      }
    }
    console.log(`${LAB}: ${moves.length} moves\n` + moves.join("\n"));
    expect(moves, "a card moved or resized between its steps").toEqual([]);
  });
}
