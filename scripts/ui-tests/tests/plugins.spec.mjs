// Plugin panels (ADR-0021, docs/PLUGINS.md): with none installed the Labs menu has no plugin item; a panel
// registered through window.pyite.hooks.panels.register shows as one item, and opening it mounts the panel's
// same-origin ES module. The test server has no plugins, so the module is served by a route here.
import { test, expect } from "./fixtures.mjs";

test("a registered panel is one Labs-menu item and mounts its module", async ({ page }) => {
  const openLabs = async () => {
    if (!(await page.locator("#drawer.open").count())) await page.locator("#btnLabs").click();
    await expect(page.locator("#drawer.open")).toHaveCount(1);
  };
  await page.route("**/plugins/dummy/panel.js", r => r.fulfill({contentType: "text/javascript", body:
    "export function mount(el, api) { el.innerHTML = '<p class=\"dummy\">Dummy panel content</p>'; " +
    "api.get('/plugins').then(d => { el.querySelector('.dummy').dataset.n = d.plugins.length; }); " +
    "return () => { window.unmounted = true; }; }"}));
  await page.goto("/");
  await page.waitForFunction(() => window.pyite && window.pyite.hooks && window.pyite.hooks.version === 1);
  // none installed: no plugin item at all
  await openLabs();
  await expect(page.locator("#drawer a.import")).toBeVisible();
  await expect(page.locator("#drawer a.plugin")).toHaveCount(0);

  await page.evaluate(() => window.pyite.hooks.panels.register("dummy:main", {title: "Dummy panel", module: "/plugins/dummy/panel.js"}));
  await openLabs();
  const item = page.locator("#drawer a.plugin");
  await expect(item).toHaveCount(1);
  await expect(item.locator("b")).toHaveText("◫ Dummy panel");
  await item.click();
  const panel = page.locator(".quiz.plugpanel");
  await expect(panel.locator(".qhead b")).toHaveText("Dummy panel");
  await expect(panel.locator(".dummy")).toHaveText("Dummy panel content");
  await expect(panel.locator(".dummy")).toHaveAttribute("data-n", "0");   // api.get reached /api/plugins
  await panel.locator(".qx").click();
  await expect(panel).toHaveCount(0);
  expect(await page.evaluate(() => window.unmounted)).toBe(true);

  // a module on another origin is refused, never imported
  await page.evaluate(() => window.pyite.hooks.panels.register("dummy:main", {title: "Remote", module: "https://example.invalid/x.js"}));
  await openLabs();
  await page.locator("#drawer a.plugin").click();
  await expect(page.locator(".quiz.plugpanel .plugbody")).toContainText("not on this server");
  await page.keyboard.press("Escape");
  // and unregistering removes the item
  await page.evaluate(() => window.pyite.hooks.panels.register("dummy:main", null));
  await openLabs();
  await expect(page.locator("#drawer a.plugin")).toHaveCount(0);
});
