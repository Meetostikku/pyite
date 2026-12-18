// Lab and module ids written as code in a workbook link to that lab or module (user, Dec 15).
import { test, expect } from "./fixtures.mjs";

test("a prerequisite's lab id in a workbook is a link to that lab", async ({ page }) => {
  await page.goto("/#hostnet-linux-namespaces");
  const link = page.locator(".panel.md a.lablink", {hasText: "hostnet-linux-stack"}).first();
  await expect(link).toHaveAttribute("href", "#hostnet-linux-stack");
  await expect(link).toHaveAttribute("title", /socket to NIC/);
  await link.click();
  await expect(page).toHaveURL(/#hostnet-linux-stack$/);
});

test("only exact lab or module ids become links; commands stay code", async ({ page }) => {
  await page.goto("/#hostnet-linux-namespaces");
  await expect(page.locator(".panel.md")).toBeVisible();
  // an old id (an alias) links to the lab's id now
  const html = await page.evaluate(() => marked.parse("See `05-tcp`, `platform-linux-stack`, `ip link show` and `no-such-lab`."));
  expect(html).toMatch(/<a class="lablink mod" href="#[a-z0-9-]+"[^>]*><code>05-tcp<\/code><\/a>/);
  expect(html).toContain('href="#hostnet-linux-stack"');
  expect(html).toContain("<code>ip link show</code>");
  expect(html).toContain("<code>no-such-lab</code>");
  expect(html).not.toContain('href="#no-such-lab"');
});
