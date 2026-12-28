// Home page: each subject folds; the choice is kept (user, Dec 15).
import { test, expect } from "./fixtures.mjs";

test("a subject on the home page closes and opens, and stays as left", async ({ page }) => {
  await page.goto("/");
  await expect(page.locator("#home .mhead")).toBeVisible();
  const heads = page.locator("#home button.marea");
  test.skip(await heads.count() < 2, "only one subject: nothing folds");
  await page.locator("#home .mall[data-open='1']").click();
  const first = heads.first(), id = await first.getAttribute("data-a");
  await expect(first).toHaveAttribute("aria-expanded", "true");
  const rows = await page.locator("#home .mrow").count();
  await first.click();
  await expect(page.locator(`#home button.marea[data-a='${id}']`)).toHaveAttribute("aria-expanded", "false");
  expect(await page.locator("#home .mrow").count()).toBeLessThan(rows);
  await page.reload();
  await expect(page.locator(`#home button.marea[data-a='${id}']`)).toHaveAttribute("aria-expanded", "false");
  await page.locator("#home .mall[data-open='']").click();
  await expect(page.locator("#home .mrow")).toHaveCount(0);
});
