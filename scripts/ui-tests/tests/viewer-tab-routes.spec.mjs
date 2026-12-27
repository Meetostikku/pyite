// The viewer's Route table tab (provider cloud-routes, labctl/pyite/tabs/cloud_routes.py; ADR-0020, area plan V2):
// one route table in cloud terms beside its kernel table or VRF. The test server runs no containers, so the lab is
// stood in for as running and the tab's two routes answer with what the provider really made of the captured
// output of cloud-hybrid-dc-vpn-two-tunnels (labctl/tests/fixtures/tabs/cloud_routes/ui.json, kept current by
// test_tab_cloud_routes.py).
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const LAB = "cloud-hybrid-dc-vpn-two-tunnels";
const UI = JSON.parse(readFileSync(new URL("../../../labctl/tests/fixtures/tabs/cloud_routes/ui.json", import.meta.url), "utf8"));
const TGW = UI.tabs[0].form[0].default;
const APP = UI.tabs[0].form[0].choices.find(c => c.label.startsWith("rt-app ")).value;

async function standIn(page, asked) {
  await page.route(`**/api/labs/${LAB}/startup`, r => r.fulfill({ json: { topo_up: true, running: true, job: null, nodes_up: [], bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${LAB}/tabs`, r => r.fulfill({ json: { tabs: UI.tabs } }));
  await page.route(`**/api/labs/${LAB}/tab/cloud-routes*`, r => {
    const q = new URL(r.request().url()).searchParams;
    asked.push(Object.fromEntries(q));
    const d = q.get("table") === APP ? UI.vpc : q.get("dst") ? UI.tgw_dst : UI.tgw;
    return r.fulfill({ json: { ...d, t: Date.now() / 1000 } });
  });
}

test("the Route table tab lists a transit gateway route table beside its VRF, and marks the route for one destination", async ({ page }) => {
  const asked = [];
  await standIn(page, asked);
  await page.goto(`/viewer.html#${LAB}`);
  const tab = page.locator('#vTabs button[data-tab="tab:cloud-routes"]');
  await expect(tab).toHaveText("Route table");
  await tab.click();
  const box = page.locator('#vSideBody .ptab[data-p="cloud-routes"]');
  // the picker: grouped by transit gateway and VPC, opened on the table that routes the attachments
  const pick = box.locator('select[data-f="table"]');
  await expect(pick).toHaveValue(TGW);
  await expect(pick.locator("optgroup")).toHaveCount(new Set(UI.tabs[0].form[0].choices.map(c => c.group)).size);
  // the table: both routes, the VPN's from the hub's BGP, and the VRF it lives in
  await expect(box.locator(".pt-caption")).toContainText("VRF tgw-rt (table 201) on hub");
  const rows = box.locator("tr.pt-row");
  await expect(rows).toHaveCount(UI.tgw.rows.length);
  await expect(rows.filter({ hasText: "192.168.10.0/24" })).toContainText("Site-to-Site VPN");
  await expect(rows.filter({ hasText: "192.168.10.0/24" })).toContainText("(BGP)");
  await expect(rows.filter({ hasText: "10.20.0.0/16" })).toContainText("propagated");
  await expect(box.locator(".pt-about")).toContainText("show ip route vrf tgw-rt json");
  // a destination address: the one route that matches it is marked
  await box.locator('input[data-f="dst"]').fill("192.168.10.5");
  await box.locator('input[data-f="dst"]').press("Enter");
  await expect(box.locator("td.pt-mark")).toHaveText(UI.tgw_dst.rows.map(r => r.mark || ""));
  expect(UI.tgw_dst.rows.filter(r => r.mark).map(r => r.cells.dst)).toEqual(["192.168.10.0/24"]);
  await expect(rows.filter({ hasText: "192.168.10.0/24" })).toHaveClass(/ok/);
  await expect(box.locator("td.pt-mark").last()).toBeInViewport();
  await expect(box.locator(".pt-note").first()).toContainText("most specific route");
  expect(asked.at(-1)).toEqual({ table: TGW, dst: "192.168.10.5" });
  // a click opens the row's detail
  await rows.filter({ hasText: "192.168.10.0/24" }).click();
  await expect(box.locator("tr.pt-detail:not([hidden])")).toContainText("BGP route the hub learned");
});

test("a VPC route table shows its kernel table on the VPC router", async ({ page }) => {
  const asked = [];
  await standIn(page, asked);
  await page.goto(`/viewer.html#${LAB}`);
  await page.locator('#vTabs button[data-tab="tab:cloud-routes"]').click();
  const box = page.locator('#vSideBody .ptab[data-p="cloud-routes"]');
  // the first answer is drawn before the pick changes (a pick made while a read is in flight is dropped, Gitea #1884)
  await expect(box.locator(".pt-caption")).toContainText("VRF tgw-rt");
  await box.locator('select[data-f="table"]').selectOption(APP);
  await expect(box.locator(".pt-caption")).toContainText("kernel table 101 (rt-app) on vrouter");
  await expect(box.locator("tr.pt-row").filter({ hasText: "192.168.0.0/16" })).toContainText("via 10.255.1.1 dev eth2 (kernel route)");
  await expect(box.locator("tr.pt-row").filter({ hasText: "10.20.0.0/16" })).toContainText("the router's main table");
  expect(asked.at(-1).table).toBe(APP);
});
