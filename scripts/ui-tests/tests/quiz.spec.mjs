// ```quiz cards (ICD §6.7): a "Check your understanding" question whose every choice explains itself.
import { test, expect, openLab, showInWorkbook } from "./fixtures.mjs";

const LAB = "ospf-adjacencies-dr-bdr";

test("a quiz card marks each choice and explains them all once the right one is found", async ({ page }) => {
  await openLab(page, LAB);
  const card = page.locator(".panel.md .qz").first();
  await showInWorkbook(card);   // its section starts folded
  await expect(card.locator(".qz-t")).toHaveText("Check your understanding");
  const choices = card.locator(".qz-c");
  await expect(choices).toHaveCount(4);
  await expect(card.locator(".qz-why:visible")).toHaveCount(0);
  // choices are shown shuffled (#93): find them by what they are, not where they sit
  const wrong = card.locator('.qz-c[data-ok=""]'), right = card.locator('.qz-c[data-ok="1"]');

  // a wrong choice: marked wrong, its own why shown, the others still hidden, the verdict announced
  await wrong.nth(0).click();
  await expect(wrong.nth(0)).toHaveClass(/wrong/);
  await expect(card.locator(".qz-why:visible")).toHaveCount(1);
  await expect(card.locator(".qz-live")).toContainText("Not this one.");
  await expect(card.locator(".qz-live")).toContainText("Try another.");

  // the right one, by keyboard: every choice now explains itself
  await right.focus();
  await page.keyboard.press("Enter");
  await expect(right).toHaveClass(/right/);
  await expect(card).toHaveClass(/solved/);
  await expect(card.locator(".qz-why:visible")).toHaveCount(4);
  await expect(card.locator(".qz-live")).toContainText("Right.");
  // trying another afterwards still works and says why
  await wrong.nth(2).click();
  await expect(wrong.nth(2)).toHaveClass(/wrong/);
});

test("choices are shuffled, the same way on every visit, and the right one is not always first", async ({ page }) => {
  await page.goto("/#ospf-reading-lsas-lsdb-and-spf");   // many quizzes; the order is fixed per question
  await expect(page.locator(".panel.md .qz").first()).toBeVisible();
  const firstRight = async () => page.locator(".panel.md .qz").evaluateAll(qs => qs.map(q => q.querySelector(".qz-c").dataset.ok === "1"));
  const a = await firstRight();
  await page.reload(); await expect(page.locator(".panel.md .qz").first()).toBeVisible();
  expect(await firstRight()).toEqual(a);                 // stable across visits
  expect(a.length).toBeGreaterThan(1);
  expect(a.every(Boolean)).toBe(false);                  // not "always A"
});

test("a reading lesson shows its quiz cards", async ({ page }) => {
  await page.goto("/#ospf-reading-lsas-lsdb-and-spf");
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  await expect(page.locator(".panel.md .qz").first()).toBeVisible();
  expect(await page.locator(".panel.md .qz").count()).toBeGreaterThanOrEqual(3);   // lessons gain quizzes over time
  await expect(page.locator(".panel.md .qz.err")).toHaveCount(0);
});

test("quizzes don't stretch the workbook view into a second scrollbar (#95)", async ({ page }) => {
  await page.goto("/#tcp-congestion-control-slow-start");
  const qz = page.locator(".panel.md .qz").first();
  await showInWorkbook(qz);   // its section starts folded
  await expect(qz).toBeVisible();
  // only the workbook panel scrolls; its dock view must not (a hidden .qz-live line once stretched it)
  const view = await page.locator(".panel.md").first().evaluate(p => { const v = p.closest(".dv-view"); return [v.scrollHeight, v.clientHeight]; });
  expect(view[0]).toBeLessThanOrEqual(view[1] + 1);
});
