// The viewer's Cloud path tab (V1, labctl/pyite/tabs/cloud_path.py, ADR-0020): pick source, destination, IP version,
// protocol and port, Trace, and see each hop of the request and of its reply with the one entry that matched, pass or
// drop, the drop marked "decided here". The test server runs no containers: the lab's start-up state, its tabs and the
// provider's answer are stood in for with JSON the provider really produced from captured lab output
// (labctl/tests/test_tab_cloud_path.py writes and checks labctl/tests/fixtures/tabs/cloud_path/answer-*.json).
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const FIX = new URL("../../../labctl/tests/fixtures/tabs/cloud_path/", import.meta.url);
const load = f => JSON.parse(readFileSync(new URL(f, FIX), "utf8"));
const KIND = {"security group": "Security group", "network ACL": "Network ACL", "route table": "Route table",
  "destination": "Destination", "source": "Source", "gateway": "Gateway", "appliance": "Appliance",
  "transit gateway route table": "Transit gateway route table", "tunnel": "IPsec tunnel"};

async function standIn(page, lab, listing, answer) {
  const asked = [];
  await page.route(`**/api/labs/${lab}/startup`, r => r.fulfill({ json: { topo_up: true, running: true, job: null, nodes_up: [], bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${lab}/tabs`, r => r.fulfill({ json: { tabs: listing } }));
  await page.route(`**/api/labs/${lab}/tab/cloud-path*`, r => { asked.push(new URL(r.request().url()).searchParams); r.fulfill({ json: answer }); });
  return asked;
}

async function open(page, lab) {
  await page.goto(`/viewer.html#${lab}`);
  // a lab with a Runs tab opens in Experiments with the sidebar hidden: the provider tabs are in Packet walk's sidebar
  await expect(page.locator('#vTabs button[data-tab^="tab:"]').first()).toBeAttached();
  if (await page.locator('#vViews [data-v="path"]').count()) await page.locator('#vViews [data-v="path"]').click();
  await page.locator('#vTabs button[data-tab="tab:cloud-path"]').click();
  return page.locator('#vSideBody .ptab[data-p="cloud-path"]');
}

test("IPv6 in a cloudsync lab: the request passes, the reply is dropped by a stateless network ACL", async ({ page }) => {
  const lab = "cloud-design-zones-ipv6-dual-stack";
  const { listing, answers } = load("answer-zones-ipv6.json");
  const ans = answers.reply_drop;
  const asked = await standIn(page, lab, listing, ans);
  const tab = await open(page, lab);
  await expect(tab.locator(".pt-body")).toContainText("Pick, then Trace.");
  await tab.locator('select[data-f="src"]').selectOption(ans.flow.source);
  await tab.locator('select[data-f="dst"]').selectOption(ans.flow.destination);
  // a lab with IPv6: the IPv4/IPv6 picker, IPv4 first
  await expect(tab.locator('select[data-f="ip"]')).toHaveValue("IPv4");
  await tab.locator('select[data-f="ip"]').selectOption("IPv6");
  await tab.locator('input[data-f="port"]').fill(String(ans.flow.port));
  await tab.locator('input[data-f="port"]').dispatchEvent("change");
  await expect(tab.locator(".pt-go")).toHaveText("Trace");
  await tab.locator(".pt-go").click();
  await expect(tab.locator(".tp-verdict")).toHaveText(ans.verdict.text);
  await expect(tab.locator(".pt-go")).toHaveText("Trace again");   // a new probe on demand, after the 60 s trace
  await expect(tab.locator(".tp-verdict")).toHaveClass(/bad/);
  await expect(tab.locator(".tp-flow")).toContainText(ans.flow.dst);
  await expect(tab.locator(".tp-flow")).toContainText("over IPv6");
  // two strips: the request's hops, then the reply's
  await expect(tab.locator("ol.tp-hops")).toHaveCount(2);
  await expect(tab.locator("ol.tp-hops").first().locator(".tp-hop")).toHaveCount(ans.hops.length);
  await expect(tab.locator(".tp-reply")).toContainText("Reply");
  const reply = tab.locator("ol.tp-hops").nth(1);
  await expect(reply.locator(".tp-hop")).toHaveCount(ans.reply.length);
  // exactly one hop decided, the reply's drop
  await expect(tab.locator(".tp-hop.decided")).toHaveCount(1);
  await expect(reply.locator(".tp-hop.decided .tp-pill")).toHaveText("drop");
  await expect(reply.locator(".tp-hop.decided")).toContainText("decided here");
  const d = ans.reply.find(h => h.decided);
  await expect(reply.locator(".tp-hop.decided .tp-entry")).toContainText(d.entry);
  await expect(reply.locator(".tp-hop.decided .tp-sub")).toContainText("stateless");
  await expect(page.locator("#vPathG .tp-ring")).not.toHaveCount(0);
  const q = asked[asked.length - 1];
  expect([q.get("src"), q.get("dst"), q.get("ip"), q.get("proto"), q.get("port")]).toEqual([ans.flow.source, ans.flow.destination, "IPv6", "tcp", String(ans.flow.port)]);
  // the same flow with the network ACL's rule for the replies: both ways pass
  await page.unroute(`**/api/labs/${lab}/tab/cloud-path*`);
  const ok = answers.pass;
  await page.route(`**/api/labs/${lab}/tab/cloud-path*`, r => r.fulfill({ json: ok }));
  await tab.locator(".pt-go").click();
  await expect(tab.locator(".tp-verdict")).toHaveText(ok.verdict.text);
  await expect(tab.locator(".tp-verdict")).toHaveClass(/ok/);
  await expect(tab.locator(".tp-hop.decided")).toHaveCount(0);
  expect(await tab.locator(".tp-kind").allTextContents()).toEqual([...ok.hops, ...ok.reply].map(h => KIND[h.kind]));
  await expect(tab.locator("ol.tp-hops").nth(1)).toContainText("reply of an allowed connection");
  await expect(tab.locator("ol.tp-hops").nth(1).locator(".tp-pill").last()).toHaveText("arrived");
  // leaving the tab takes the map layer away
  await page.locator('#vTabs button[data-tab="flows"]').click();
  await expect(page.locator("#vPathG .tp-ring")).toHaveCount(0);
});

test("a troubleshooting lab: evidence only, no verdict and no red or green, the reply's stop shown", async ({ page }) => {
  const lab = "platform-cloud-troubleshooting";
  const { listing, answers } = load("answer-troubleshooting.json");
  const ans = answers.reply_stop;
  await standIn(page, lab, listing, ans);
  const tab = await open(page, lab);
  await expect(tab.locator(".pt-evidence")).toContainText("Evidence");
  await expect(tab.locator('select[data-f="ip"]')).toHaveCount(0);    // no IPv6 in this lab: no IP picker
  await tab.locator(".pt-go").click();
  await expect(tab.locator(".tp-hop")).toHaveCount(ans.hops.length + ans.reply.length);
  await expect(tab.locator(".tp-verdict")).toHaveCount(0);
  await expect(tab.locator(".tp-hop.bad, .tp-hop.ok, .tp-pill.bad, .tp-pill.ok")).toHaveCount(0);
  await expect(tab.locator("ol.tp-hops").nth(1).locator(".tp-pill.stop")).toHaveText("stopped here");
  await expect(page.locator("#vPathG .tp-ring.bad, #vPathG .tp-ring.ok")).toHaveCount(0);
});
