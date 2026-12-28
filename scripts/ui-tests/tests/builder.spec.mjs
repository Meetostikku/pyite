// The lab builder: write a topology, save it into your own pack, and find it in the lab list.
import { test, expect } from "./fixtures.mjs";

test("build a two-router lab from YAML and open it", async ({ page }) => {
  await page.addInitScript(() => localStorage.removeItem("nf-builder-draft"));
  await page.goto("/builder.html");
  const yaml = page.locator(".yaml textarea");
  await expect(yaml).toBeVisible();
  await yaml.fill([
    "id: ui-test-pair", "title: UI test pair", "module: 90-my-labs",
    "topology:", "  nodes:", "    r1: {kind: frr}", "    r2: {kind: frr}",
    "  links:", "    - r1:eth1 -- r2:eth1", ""].join("\n"));
  await expect(page.locator(".yaml .bar")).toContainText("parsed");
  await page.waitForFunction(() => typeof cy !== "undefined" && cy && cy.nodes().length === 2);
  await page.locator("#btnSave").click();
  await expect(page.locator("#banner")).toContainText("Saved to");
  await page.locator("#banner a", { hasText: "Open in the workspace" }).click();
  // the first load after a save rescans the course, which is slow on a cold server
  await expect(page.locator("#labTitle")).toHaveText("UI test pair", { timeout: process.env.CI ? 60_000 : 25_000 });
  await page.waitForFunction(() => cy && cy.nodes(":not(.pkt):not(.peerchip)").length === 2);
});
