// The shared tooltip on icon controls (#295) and the Help panel with the user guide (#296).
import { test, expect, openLab, STP } from "./fixtures.mjs";

test("icon controls are named and show the shared tooltip on hover and keyboard focus", async ({ page }) => {
  await openLab(page, STP);
  // every icon-only button in the top bar has a name for screen readers and no native title
  for (const id of ["#btnSearch", "#btnReport", "#btnHelp", "#btnDisplay"]) {
    await expect(page.locator(id)).toHaveAttribute("aria-label", /\w/);
    await expect(page.locator(id)).not.toHaveAttribute("title", /./);
  }
  const tip = page.locator(".nf-hint");
  await page.locator("#btnHelp").hover();
  await expect(tip).toBeVisible();
  await expect(tip).toHaveText("Help: the user guide");
  // below the control, not over it, and on screen
  const t = await tip.boundingBox(), b = await page.locator("#btnHelp").boundingBox();
  expect(t.y).toBeGreaterThanOrEqual(b.y + b.height);
  expect(t.x + t.width).toBeLessThanOrEqual(page.viewportSize().width);
  await page.keyboard.press("Escape");
  await expect(tip).toBeHidden();
  // keyboard focus shows it too
  await page.mouse.move(5, 500);
  await page.locator("#btnPanels").focus();
  await page.keyboard.press("Tab");
  await expect(tip).toBeVisible();
  await expect(tip).toHaveText(/^Search every workbook/);
  await page.keyboard.press("Tab");
  await expect(tip).toHaveText(/^Report a problem/);   // report.js (#2845)
  await page.keyboard.press("Tab");
  await expect(tip).toHaveText("Help: the user guide");
});

test("Help opens the user guide in its own window, with contents and in-guide links", async ({ page, context }) => {
  await openLab(page, STP);
  const [w] = await Promise.all([context.waitForEvent("page"), page.locator("#btnHelp").click()]);
  await w.setViewportSize({ width: 1180, height: 860 });
  const help = w.locator(".panel.help");
  await expect(help.locator(".hbody h1")).toBeVisible();
  await expect(help.locator(".htoc a").first()).toBeVisible();   // wide: the contents on the side
  // a contents link scrolls the guide to its heading
  const toc = help.locator(".htoc a").nth(2);
  const slug = await toc.getAttribute("data-slug");
  await toc.click();
  await expect(help.locator(`#help-${slug}`)).toBeInViewport();
  // images come from docs/
  const img = help.locator(".hbody img").first();
  if (await img.count()) {
    await img.scrollIntoViewIfNeeded();
    await expect.poll(() => img.evaluate(i => i.complete && i.naturalWidth > 0)).toBe(true);
  }
  // narrow: the contents fold behind a button
  await w.setViewportSize({ width: 560, height: 800 });
  await expect(help.locator(".htoc a").first()).toBeHidden();
  await help.locator(".htoggle").click();
  await expect(help.locator(".htoc a").first()).toBeVisible();
  // "?" again and Panels ▾ › Help bring the same window forward: no second one
  await page.locator("#btnHelp").click();
  await page.locator("#btnPanels").click();
  await page.locator("#ctxmenu .item", { hasText: "Help" }).click();
  await page.waitForTimeout(300);
  expect(context.pages().length).toBe(2);
});

test("Help opens from the home page too", async ({ page, context }) => {
  await page.goto("/");
  await expect(page.locator("#labTitle")).toHaveText("Home");
  const [w] = await Promise.all([context.waitForEvent("page"), page.locator("#btnHelp").click()]);
  await expect(w.locator(".panel.help .hbody h1")).toBeVisible();
  await expect(page.locator("#labTitle")).toHaveText("Home");
});
