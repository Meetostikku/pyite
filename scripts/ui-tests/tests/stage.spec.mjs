// Stage cards (ICD §6.1 "Stages"): a show card in a reading lesson draws its own small topology and
// plays its captioned steps on it; "Open large" opens the same card in its own window.
import { test, expect, openLab } from "./fixtures.mjs";

const LESSON = "ospf-reading-lsas-lsdb-and-spf";

test("a stage card draws at rest, steps through its frames, chips and tables, and stops", async ({ page }) => {
  await page.goto(`/#${LESSON}`);
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  const card = page.locator(".panel.md .stagecard").filter({ has: page.locator(".t", { hasText: "One changed LSA floods across the area" }) });
  await card.scrollIntoViewIfNeeded();
  await expect(card.locator("svg.stage .st-node")).toHaveCount(4);
  await expect(card.locator("svg.stage .st-link")).toHaveCount(4);
  await expect(card.locator(".stagenote")).toContainText("Simulated, not real packets.");
  await expect(card.locator(".simsteps")).toBeHidden();

  await card.locator('[data-mode="sim"]').click();
  await expect(card.locator('[data-sim="play"]')).toHaveText(/Pause/);   // one press plays it through
  await card.locator('[data-sim="play"]').click();                       // pause, then step by hand
  await expect(card.locator(".simpos")).toHaveText("step 1 of 7");
  await expect(page.locator(".dv-tab", { hasText: "Topology" })).toHaveCount(0);   // a stage needs no topology panel
  await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".simpos")).toHaveText("step 2 of 7");
  await expect(card.locator("svg.stage .st-pkt")).toHaveCount(2);                   // r4 floods out both interfaces
  await expect(card.locator("svg.stage .st-chip")).toHaveCount(2);                  // then waits for two acks
  await expect(card.locator(".simtab tr.chg")).toHaveCount(2);
  for (let i = 0; i < 3; i++) await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".simpos")).toHaveText("step 5 of 7");
  await expect(card.locator("svg.stage .st-drop")).toContainText("lost");          // r3's LSAck is dropped

  await card.locator('[data-mode="stop"]').click();
  await expect(card.locator(".simsteps")).toBeHidden();
  await expect(card.locator("svg.stage .st-pkt, svg.stage .st-drop, svg.stage .st-chip")).toHaveCount(0);
});

test("Open large shows the same card in its own window", async ({ page, context }) => {
  await page.goto(`/#${LESSON}`);
  const card = page.locator(".panel.md .stagecard").filter({ has: page.locator(".t", { hasText: "One changed LSA floods across the area" }) });
  await card.scrollIntoViewIfNeeded();
  const [win] = await Promise.all([context.waitForEvent("page"), card.locator(".stagebig").click()]);
  const errors = [];
  win.on("pageerror", e => errors.push(e.message));
  await expect(win.locator(".stagecard .t")).toContainText("One changed LSA floods across the area");
  await win.locator('[data-sim="play"]').click();                        // pause the autoplay
  await expect(win.locator(".simpos")).toHaveText("step 1 of 7");
  await win.locator('[data-sim="next"]').click();
  await expect(win.locator(".simpos")).toHaveText("step 2 of 7");
  await expect(win.locator("svg.stage .st-chip")).toHaveCount(2);
  expect(errors).toEqual([]);
});

// Labels keep apart (#100): port chips and link labels slide along their link, then off it, until
// they clear node shapes, captions and each other. These lessons each had a collision before.
for (const [lesson, title] of [["qos-primer", "The trust boundary at the edge router"],
                               ["switching-primer", "pc1 reaches pc2 through a router"],
                               ["inet-reading-spoofing-and-ddos", "The pipe is full before"]]) {
  test(`no two labels overlap in "${title}", at any step`, async ({ page }) => {
    await page.setViewportSize({ width: 1920, height: 1080 });
    await page.goto(`/#${lesson}`);
    const card = page.locator(".panel.md .stagecard").filter({ has: page.locator(".t", { hasText: title }) });
    await card.locator("svg.stage").scrollIntoViewIfNeeded();
    const hits = await card.evaluate(c => {
      const spec = SHOW_SPECS[+c.dataset.show], box = c.querySelector(".stagebox"), st = STAGE.parse(spec.stage), out = [];
      const ov = (a, b) => Math.min(a.right, b.right) - Math.max(a.left, b.left) > 2 && Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 2;
      for (let k = 0; k <= spec.simulate.length; k++) {
        STAGEDRAW.drawState(box, st, SIMSTEPS.stateAt(spec, k).state, null);
        const t = [...box.querySelectorAll("svg text")].map(e => ({ s: e.textContent, b: e.getBoundingClientRect() }));
        for (let i = 0; i < t.length; i++) for (let j = i + 1; j < t.length; j++) if (ov(t[i].b, t[j].b)) out.push(`step ${k}: ${t[i].s} × ${t[j].s}`);
      }
      return out;
    });
    expect(hits).toEqual([]);
  });
}

// A chip's text fits its pill, and the pill keeps off the node shapes (#223: "LOWERLAYERDOWN" ran past
// its pill onto ns1, its width estimated from the letter count).
test("a stage chip is as wide as its text and keeps off the nodes", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  await openLab(page, "platform-linux-namespaces");
  const card = page.locator(".panel.md .stagecard").filter({ has: page.locator(".t", { hasText: "A veth pair is a cable with two plugs" }) });
  await card.locator("svg.stage").scrollIntoViewIfNeeded();
  const bad = await card.evaluate(c => {
    const spec = SHOW_SPECS[+c.dataset.show], box = c.querySelector(".stagebox"), st = STAGE.parse(spec.stage), out = [];
    const ov = (a, b) => Math.min(a.right, b.right) - Math.max(a.left, b.left) > 0.5 && Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 0.5;
    const shapes = [...box.querySelectorAll(".st-node rect, .st-node circle")].map(e => e.getBoundingClientRect());
    for (let k = 0; k <= spec.simulate.length; k++) {
      STAGEDRAW.drawState(box, st, SIMSTEPS.stateAt(spec, k).state, null);
      for (const g of box.querySelectorAll(".st-chip")) {
        const r = g.querySelector("rect").getBoundingClientRect(), t = g.querySelector("text").getBoundingClientRect(), s = g.querySelector("text").textContent;
        if (t.left < r.left || t.right > r.right) out.push(`step ${k}: ${s} is wider than its pill`);
        if (shapes.some(n => ov(r, n))) out.push(`step ${k}: ${s} is on a node`);
      }
    }
    return out;
  });
  expect(bad).toEqual([]);
});

test("a card started the moment the workbook loads keeps playing (#80)", async ({ page }) => {
  await page.goto(`/#${LESSON}`);
  const card = page.locator(".panel.md .show").first();
  await card.locator('[data-mode="sim"]').click();   // no wait for the workbook to settle
  await page.waitForTimeout(2500);                     // past the late first-render work
  await expect(card).toHaveClass(/active/);
  await expect(card.locator('[data-sim="play"]')).toHaveText(/Pause/);
  await expect(card.locator(".simsteps")).toBeVisible();
});
