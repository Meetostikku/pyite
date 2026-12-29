// The node window's view buttons fit the lab (Gitea #2783, layout A): the lab's protocols first, then
// Interfaces, Routes, LLDP and Config, the rest under ▾more.
import { test, expect, openLab } from "./fixtures.mjs";

const BASICS = ["Interfaces", "Routes", "LLDP", "Config"];

// the first lab the server answers for loads the whole course (seconds on a busy Mac): do it before the clock starts
test.beforeAll(async ({ request }) => { await request.get("/api/labs/ospf-adjacencies-p2p", { timeout: 180_000 }); });

async function rowOf(page, labId, node) {
  if (labId) await openLab(page, labId);
  await page.evaluate(id => openNode(id), node);
  const panel = page.locator(".nodepanel").filter({ has: page.locator(`h3:text-is("${node}")`) });
  await expect(panel).toBeVisible();
  const row = await panel.locator(".views > button[data-v]").evaluateAll(bs => bs.map(b => b.dataset.v).filter(v => !v.startsWith("__")));
  return { panel, row };
}

test("an OSPF lab's routers show OSPF first", async ({ page }) => {
  await openLab(page, "ospf-adjacencies-p2p");
  for (const node of ["r1", "r2"]) {   // SR Linux and FRR
    const { row } = await rowOf(page, null, node);
    expect(row[0]).toBe("OSPF");
    expect(row.slice(-4)).toEqual(BASICS);
  }
});

test("an MPLS lab's PE shows MPLS, LDP, BGP first, then the basics, the rest under ▾more", async ({ page }) => {
  const { panel, row } = await rowOf(page, "mpls-l3vpn-vrf-pe-ce", "pe1");
  expect(row.slice(0, 3)).toEqual(["MPLS", "LDP", "BGP"]);
  expect(row.slice(-4)).toEqual(BASICS);
  const menu = panel.locator(".vmenu");
  await expect(menu).toBeHidden();
  await panel.locator(".morebtn").click();
  await expect(menu).toBeVisible();
  await expect(menu.locator('button[data-v="Kernel"]')).toBeVisible();
  await menu.locator('button[data-v="Kernel"]').click();   // runs the view; the lab is stopped here
  await expect(menu).toBeHidden();
  await expect(panel.locator(".morebtn")).toHaveClass(/\bon\b/);
  await expect(panel.locator(".out")).toContainText("Start the lab");
});

test("a VLAN lab's switch has no focus views: the basics first", async ({ page }) => {
  const { panel, row } = await rowOf(page, "switching-inter-vlan-routing-router-on-a-stick", "sw1");
  expect(row).toEqual(BASICS);
  await expect(panel.locator('.vmenu button[data-v="BGP"]')).toHaveCount(1);
});

test("a host keeps its own views and no ▾more", async ({ page }) => {
  const { panel, row } = await rowOf(page, "mpls-l3vpn-vrf-pe-ce", "h1");
  expect(row).toEqual(["Config", "LLDP", "Listeners", "Neighbors", "SRv6", "Traffic help"]);
  await expect(panel.locator(".morebtn")).toHaveCount(0);
});
