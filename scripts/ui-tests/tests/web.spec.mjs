// A lab's web pages (labctl/pyite/webproxy.py): workbook buttons and the node window's Web pages row,
// greyed while the lab is stopped (the test server runs no labs), and nothing framed.
import { test, expect, openLab } from "./fixtures.mjs";

const LAB = "auto-observability-dashboards";

test("lab detail lists the declared pages, each on its own origin", async ({ request }) => {
  const lab = await (await request.get(`/api/labs/${LAB}`)).json();
  expect(lab.web.map(w => w.label)).toEqual(["Grafana", "Prometheus", "Alertmanager"]);
  for (const w of lab.web) {
    expect(w.url).toMatch(/^http:\/\/auto-observability--monitor--\d+\.localhost:8081\/$/);
    expect(w.window).toBe(`pyite-web-auto-observability--monitor--${w.port}`);
  }
});

test("workbook web: links are buttons, greyed while the lab is stopped", async ({ page }) => {
  await openLab(page, LAB);
  const b = page.locator(".panel.md .webbtn", { hasText: "Open Grafana" }).first();
  await expect(b).toBeVisible();
  await expect(b).toBeDisabled();
  await expect(b).toHaveAttribute("title", /press Start first/);
  await expect(page.locator(".panel.md iframe")).toHaveCount(0);
});

test("the node window lists the node's web pages", async ({ page }) => {
  await openLab(page, LAB);
  await page.evaluate(() => openNode("monitor"));
  const row = page.locator(".nodepanel .webpages");
  await expect(row.locator(".webbtn")).toHaveText(["Grafana ↗", "Prometheus ↗", "Alertmanager ↗"]);
  for (const b of await row.locator(".webbtn").all()) await expect(b).toBeDisabled();
  await page.evaluate(() => openNode("r1"));
  await expect(page.locator(".nodepanel .webpages")).toHaveCount(0);   // r1 declares none
});
