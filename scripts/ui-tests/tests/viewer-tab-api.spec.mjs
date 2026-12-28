// The viewer's "API to data plane" tab (V7, labctl/pyite/tabs/cloud_api.py, ADR-0020): one tofu apply drawn as a
// ladder with the exchange ladder's renderer (viewer-ladder.js LADDER, viewer-tab-api.js). The test server runs no
// containers: the lab is stood in as running, and the tab's answers are what the provider really produced from the
// recorded capture (labctl/tests/fixtures/tabs/cloud_api/, written by test_tab_cloud_api.py).
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const LAB = "cloud-design-zones-availability-zones";
const FIX = new URL("../../../labctl/tests/fixtures/tabs/cloud_api/", import.meta.url);
const answer = JSON.parse(readFileSync(new URL("answer.json", FIX), "utf8"));
const tabs = JSON.parse(readFileSync(new URL("tabs.json", FIX), "utf8"));

async function standIn(page, asked) {
  await page.route(`**/api/labs/${LAB}/startup`, r => r.fulfill({ json: { topo_up: true, running: true, job: null, nodes_up: [], bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${LAB}/tabs`, r => r.fulfill({ json: tabs }));
  await page.route(`**/api/labs/${LAB}/tab/cloud-api*`, r => { asked.push(r.request().url()); r.fulfill({ json: answer }); });
  await page.route(`**/api/labs/${LAB}/tab/cloud-path*`, r => r.fulfill({ json: { hops: [] } }));
}

test("one apply as a ladder: OpenTofu's calls, cloudsync's decision, each node's commands and its kernel", async ({ page }) => {
  const asked = [];
  await standIn(page, asked);
  await page.goto(`/viewer.html#${LAB}`);
  // a lab with a Runs tab opens in Experiments with the sidebar hidden: the provider tabs are in Packet walk's sidebar
  await expect(page.locator('#vTabs button[data-tab^="tab:"]').first()).toBeAttached();
  if (await page.locator('#vViews [data-v="path"]').count()) await page.locator('#vViews [data-v="path"]').click();
  await page.locator('#vTabs button', { hasText: "API to data plane" }).click();
  const tab = page.locator('#vSideBody .ptab[data-p="cloud-api"]');
  await expect(tab.locator(".pt-caption")).toHaveText(answer.title);
  // the pickers: which apply (newest first) and which node
  await expect(tab.locator('select[data-f="apply"] option').first()).toHaveText("the newest");
  await expect(tab.locator('select[data-f="node"] option').first()).toHaveText("every node it changed");
  // the lanes and one row per message, as the provider answered
  const svg = tab.locator(".ta-ladder svg");
  for (const l of answer.lanes) await expect(svg.locator("text.cv-lane", { hasText: l.id }).first()).toBeVisible();
  await expect(svg.locator("g.cv-row")).toHaveCount(answer.messages.length);
  // the first message is picked; clicking an agent's apply shows its commands and the AWS object it comes from
  await expect(tab.locator(".ta-detail .hh").first()).toContainText(answer.messages[0].label);
  const k = answer.messages.findIndex(m => m.src === m.dst && m.label.startsWith("apply "));
  expect(k).toBeGreaterThan(0);
  await svg.locator(`g.cv-row[data-m="${k}"]`).click();
  await expect(tab.locator(".ta-detail .hh").first()).toContainText(answer.messages[k].label);
  await expect(tab.locator(".ta-detail")).toContainText("AWS object");
  if ((answer.messages[k].code || []).length) await expect(tab.locator(".ta-detail pre")).toContainText(answer.messages[k].code[0].split("\n")[0]);
  // the kernel's end state: the routes and rules the apply left
  const kn = answer.messages.findIndex(m => m.label.startsWith("kernel now"));
  if (kn >= 0) {
    await svg.locator(`g.cv-row[data-m="${kn}"]`).click();
    await expect(tab.locator(".ta-detail pre")).toContainText(answer.messages[kn].code[0]);
  }
  await expect(tab.locator(".pt-note").first()).toContainText("Times: milliseconds after the first message");
  expect(asked.length).toBeGreaterThan(0);
  // picking the apply before it asks the provider again with apply=1
  await tab.locator('select[data-f="apply"]').selectOption("1");
  await expect.poll(() => asked.some(u => u.includes("apply=1"))).toBe(true);
});
