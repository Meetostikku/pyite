// Protocol fields on show cards (ICD §6.1 "Protocol fields"): a frame's `pdu:` puts a one-line tag under
// its moving dot and, in a step card, a compact header table under the caption (tabs past two frames).
import { readFileSync } from "node:fs";
import { test, expect, openLab } from "./fixtures.mjs";

// The stage-card tests use their own card, served in place of a reading lesson's workbook, so a course
// card can change without breaking them (#1289).
const STAGE = readFileSync(new URL("./pdu-stage-fixture.md", import.meta.url), "utf8");
const HOST = "bgp-reading-sessions-and-ribs";
const serveStage = ctx => ctx.route(new RegExp(`/api/labs/${HOST}$`), async r => { const j = await (await r.fetch()).json(); j.readme = STAGE; await r.fulfill({ json: j }); });

test("a step card on the topology shows each step's PDU as a table and tags the moving packet", async ({ page }) => {
  await openLab(page, "tcp-connections-handshake");
  const card = page.locator(".panel.md .show", { hasText: "Three packets before any data" }).first();
  await card.scrollIntoViewIfNeeded();
  await card.locator('[data-mode="sim"]').click();
  await expect(card.locator('[data-sim="play"]')).toHaveText(/Pause/);   // one press plays it through
  await card.locator('[data-sim="play"]').click();                       // pause, then step by hand
  await expect(card.locator(".simpos")).toHaveText("step 1 of 3");
  const table = card.locator("table.pdutab");
  await expect(table).toHaveCount(1);
  await expect(table.locator("tr.pduhead")).toContainText("TCP SYN");
  await expect(table.locator("tr.pduhead")).toContainText("client → server");
  await expect(table.locator("tr", { hasText: "Window" })).toContainText("64240");
  // the dot carries its tag: a small label that follows it along the path
  await page.waitForFunction(() => cy.nodes(".pkttag").length > 0);
  const tag = await page.evaluate(() => {
    const t = cy.nodes(".pkttag")[0], dot = cy.getElementById(t.id().replace("pkttag:", ""));
    return {label: t.data("label"), same: Math.hypot(t.position().x - dot.position().x, t.position().y - dot.position().y) < 1};
  });
  expect(tag.label).toBe("Seq x (3767359610) · Window 64240");
  expect(tag.same).toBe(true);

  await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".simpos")).toHaveText("step 2 of 3");
  await expect(table.locator("tr.pduhead")).toContainText("TCP SYN-ACK");
  await expect(table.locator("tr.chg")).toHaveCount(2);          // new: [Flags, Ack]
  await expect(table.locator("tr.chg").nth(1)).toContainText("x+1");

  await card.locator('[data-mode="stop"]').click();
  await expect(card.locator("table.pdutab")).toHaveCount(0);
  expect(await page.evaluate(() => cy.nodes(".pkttag").length)).toBe(0);
});

test("a stage card shows tabs for three frames, two tables for two, and tags on its own drawing", async ({ page }) => {
  await serveStage(page);
  await page.goto(`/#${HOST}`);
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  const card = page.locator(".panel.md .stagecard", { hasText: "From Idle to Established" }).first();
  await card.scrollIntoViewIfNeeded();
  await card.locator('[data-mode="sim"]').click();
  await card.locator('[data-sim="play"]').click();                       // pause the autoplay
  await expect(card.locator(".simpos")).toHaveText("step 1 of 6");
  await expect(card.locator(".pdutabs button")).toHaveCount(3);   // SYN, SYN-ACK, ACK
  await expect(card.locator("table.pdutab")).toHaveCount(1);
  await expect(card.locator("svg.stage .st-tag text").first()).toHaveText("Destination port 179");
  await card.locator(".pdutabs button").nth(1).click();
  await expect(card.locator("table.pdutab tr.pduhead")).toContainText("TCP SYN-ACK");
  await expect(card.locator(".pdutabs button.on")).toHaveCount(1);

  await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".simpos")).toHaveText("step 2 of 6");
  await expect(card.locator(".pdutabs")).toHaveCount(0);
  await expect(card.locator("table.pdutab")).toHaveCount(2);      // both OPENs side by side
  await expect(card.locator("table.pdutab").nth(1)).toContainText("10.255.0.2");
});

test("Open large shows the same tables beside the stage", async ({ page, context }) => {
  await serveStage(context);
  await page.goto(`/#${HOST}`);
  const card = page.locator(".panel.md .stagecard", { hasText: "From Idle to Established" }).first();
  await card.scrollIntoViewIfNeeded();
  const [win] = await Promise.all([context.waitForEvent("page"), card.locator(".stagebig").click()]);
  const errors = [];
  win.on("pageerror", e => errors.push(e.message));
  await win.locator('[data-sim="play"]').click();                        // pause the autoplay
  await expect(win.locator(".simpos")).toHaveText("step 1 of 6");
  for (let i = 0; i < 3; i++) await win.locator('[data-sim="next"]').click();
  await expect(win.locator(".simpos")).toHaveText("step 4 of 6");
  await expect(win.locator("table.pdutab tr.chg")).toContainText("203.0.113.0/24");   // new: [NLRI]
  expect(errors).toEqual([]);
});
