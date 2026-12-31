// The flow history's grouping (topo-history.js histConversations): one row per conversation, not per burst of
// one protocol. Two OSPF neighbors coming up at once get a row each; a DHCP exchange is one transaction ID.
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const EVENTS = [
  {t: 0.0, proto: "OSPF", src: "r1", dst: "224.0.0.5", from: "r1", to: "r2", info: "Hello Packet"},
  {t: 0.1, proto: "OSPF", src: "r3", dst: "224.0.0.5", from: "r3", to: "r4", info: "Hello Packet"},
  {t: 0.2, proto: "OSPF", src: "r2", dst: "r1", from: "r2", to: "r1", info: "DB Description"},
  {t: 0.3, proto: "OSPF", src: "r4", dst: "r3", from: "r4", to: "r3", info: "DB Description"},
  {t: 0.4, proto: "DHCP", src: "0.0.0.0", dst: "255.255.255.255", from: "h1", to: "sw1", info: "DHCP Discover - Transaction ID 0x5a1B"},
  {t: 0.6, proto: "DHCP", src: "10.0.0.1", dst: "10.0.0.50", from: "r1", to: "sw1", info: "DHCP Offer    - Transaction ID 0x5a1b"},
  {t: 0.7, proto: "DHCP", src: "0.0.0.0", dst: "255.255.255.255", from: "h2", to: "sw1", info: "DHCP Discover - Transaction ID 0x77"},
  {t: 3.0, proto: "OSPF", src: "r1", dst: "r2", from: "r1", to: "r2", info: "LS Update"},   // 2.8 s later: a new row
];

test("history groups packets by conversation", async ({ page }) => {
  await page.goto("/viewer.html");
  await page.waitForFunction(() => window.PyiteTopo?.history?.histConversations);
  const rows = await page.evaluate(evs => window.PyiteTopo.history.histConversations(evs), EVENTS);
  expect(rows.map(({idx, label}) => ({idx, label}))).toEqual([
    {idx: [0, 2], label: "r1 ↔ r2"},
    {idx: [1, 3], label: "r3 ↔ r4"},
    {idx: [4, 5], label: "xid 0x5a1b"},
    {idx: [6], label: "xid 0x77"},
    {idx: [7], label: "r1 ↔ r2"},
  ]);
  expect(rows[2].frames).toEqual([[4], [5]]);   // on one link: every packet is a frame of its own
});

// One real DHCP exchange (basics-dhcp-frr, recorded on pc3's link and the server's link): one row by its
// transaction ID, ×4, and it opens to the four messages, each naming both links it was seen on.
const DORA = JSON.parse(readFileSync(new URL("../../../labctl/tests/fixtures/history/dhcp-dora-two-links.json", import.meta.url))).events;
const LAB = "basics-dhcp-frr";

test("a DHCP exchange seen on two links is one row of four messages", async ({ page }) => {
  const T0 = 1767100000, evs = DORA.map(e => ({...e, t: T0 + e.t}));
  await page.route(`**/api/labs/${LAB}/startup`, r => r.fulfill({ json: { topo_up: true, running: true, job: null, nodes_up: [], bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${LAB}/flows`, r => r.fulfill({ json: [] }));
  await page.route(`**/api/labs/${LAB}/history*`, r => r.fulfill({ json: { now: T0 + 5, start: T0 - 295, window: 300, recording_until: 0, events: evs, truncated: false } }));
  await page.goto(`/viewer.html#${LAB}`);
  await page.locator("#vSideBtn").click();   // this lab opens on its Experiments tab, the sidebar folded away
  await page.locator('#vTabs button[data-tab="history"]').click();
  const body = page.locator("#vSideBody");
  const grp = body.locator(".vh-grp");
  await expect(grp).toHaveCount(1);
  await expect(grp).toContainText("DHCP ×4");
  await expect(grp).toContainText("xid 0xff224141");
  await grp.click();
  const m = body.locator(".vh-ev.member");
  await expect(m).toHaveCount(4);
  await expect(m.locator(".vh-info")).toHaveText([/Discover/, /Offer/, /Request/, /ACK/]);
  for (const lk of await m.locator(".vh-lk").allTextContents()) expect(lk.split(", ")).toHaveLength(2);
});
