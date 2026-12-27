// The viewer's Streams pane (#1482): a lab's `streams:` (syslog, IPFIX/NetFlow) get tabs beside its exchange
// ladders in the Experiments tab: counter tiles, a chart with one line per sender and the newest records.
// The test server runs no containers, so the lab's views gain `streams:` here and /streams answers with the
// shape labctl/pyite/streams.py builds from the fixtures in labctl/tests/fixtures/decoders/.
import { test, expect } from "./fixtures.mjs";

const LAB = "basics-ethernet-arp";
const NOW = 1766500000;
const line = (at, n) => Array.from({ length: 60 }, (_, i) => (i === at ? n : 0));
const SYSLOG = {
  now: NOW, window: 300, enabled: true, protos: ["syslog", "ipfix"], names: { syslog: "Syslog", ipfix: "IPFIX and NetFlow" },
  proto: "syslog", name: "Syslog", how: "Send a message from a node", total: 3,
  columns: [["node", "From"], ["severity", "Severity"], ["facility", "Facility"], ["app", "App"], ["msg", "Message"]],
  tiles: [{ label: "messages", value: 3 }, { label: "senders", value: 2 }, { label: "err or worse", value: 1, tip: "Severity 0–3" }],
  series: { bucket: 5, start: NOW - 300, lines: { h1: line(58, 2), h2: line(59, 1) } },
  senders: [{ sender: "192.168.10.11", node: "h1", count: 2, last: NOW - 3 }],
  recent: [
    { t: NOW - 2, sender: "192.168.10.12", node: "h2", severity: "err", sev: 3, facility: "local7", app: "bgpd", msg: "<b>peer</b> down" },
    { t: NOW - 8, sender: "192.168.10.11", node: "h1", severity: "info", sev: 6, facility: "user", app: "test", msg: "hello" },
    { t: NOW - 9, sender: "192.168.10.11", node: "h1", severity: "notice", sev: 5, facility: "user", app: "test", msg: "again" }],
};
const EMPTY = { ...SYSLOG, proto: "ipfix", name: "IPFIX and NetFlow", how: "Send traffic through a router that exports flows",
  total: 0, tiles: [], recent: [], series: { bucket: 5, start: NOW - 300, lines: {} }, columns: [] };

test.beforeEach(async ({ page }) => {
  await page.route(`**/api/labs/${LAB}`, async r => {
    const d = await (await r.fetch()).json();
    return r.fulfill({ json: { ...d, views: [{ timeline: "arp" }, { streams: ["syslog", "ipfix"] }] } });
  });
  await page.route(`**/api/labs/${LAB}/streams?*`, r =>
    r.fulfill({ json: new URL(r.request().url()).searchParams.get("proto") === "ipfix" ? EMPTY : SYSLOG }));
});

test("streams get tabs beside the ladder: tiles, a line per sender, newest first, text escaped", async ({ page }) => {
  await page.goto(`/viewer.html#${LAB}`);
  await expect(page.locator("#vViews button[data-v=runs]")).toHaveAttribute("title", /ARP exchange, and syslog and flow export counters/);
  const tabs = page.locator(".lv-proto button");
  await expect(tabs).toHaveText(["ARP", "Syslog", "IPFIX and NetFlow"]);
  await tabs.nth(1).click();
  await expect(page.locator(".sv-tile")).toHaveCount(3);
  await expect(page.locator(".sv-tile.bad")).toContainText("err or worse");
  await expect(page.locator(".sv-chart polyline")).toHaveCount(2);
  await expect(page.locator(".sv-legend")).toContainText("h1");
  await expect(page.locator(".sv-table thead")).toContainText("Severity");
  await expect(page.locator(".sv-table tbody tr")).toHaveCount(3);
  await expect(page.locator(".sv-table tbody tr").first()).toHaveClass(/sv-bad/);
  await expect(page.locator(".sv-table tbody tr").first()).toContainText("<b>peer</b> down");   // shown as text
  if (process.env.SV_SHOT) await page.screenshot({ path: process.env.SV_SHOT });
  await tabs.nth(2).click();
  await expect(page.locator("#rvBody")).toContainText("No IPFIX and NetFlow traffic in the last 5 minutes.");
  // the test server's labs are stopped, but until the start-up state arrives the pane takes the lab as running
  await expect(page.locator("#rvBody")).toContainText(/Start the lab first\.|Send traffic through a router that exports flows/);
  await page.reload();
  await expect(page.locator(".lv-proto button.on")).toHaveText("IPFIX and NetFlow");   // the tab picked is kept
});
