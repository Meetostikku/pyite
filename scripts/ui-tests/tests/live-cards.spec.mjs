// Live show cards (Live mode): real packets from the capture stream, animated on the topology. The test
// server runs no containers, so the lab reads as running and the capture stream (detail=pdu, pdu.py) is
// stood in for with lines shaped like real ones.
import { test, expect, openLab } from "./fixtures.mjs";

// the lab page as if the lab were up, and the capture stream answering with `lines`
async function liveLab(page, id, lines, addrs = {}) {
  const up = { ...(await (await page.request.get(`/api/labs/${id}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${id}$`), r => r.fulfill({ json: up }));
  await page.route(`**/api/labs/${id}/addrs`, r => r.fulfill({ json: addrs }));
  await page.route(`**/api/labs/${id}/capture?**`, r => r.fulfill({ contentType: "application/x-ndjson",
    body: lines.map(l => JSON.stringify(l)).join("\n") + "\n" }));
  await openLab(page, id);
  await page.waitForFunction(() => lab && lab.running);
}
// every frame's position while it moves, and whether it shows a label / a tag
async function watchFrames(page) {
  await page.evaluate(() => {
    window.__fr = [];
    const tick = () => {
      cy.nodes(".pkt").forEach(n => window.__fr.push({ id: n.id(), x: n.position().x, y: n.position().y, label: n.data("label"),
        tag: cy.getElementById("pkttag:" + n.id()).nonempty() }));
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  });
}
// how far p is from the segment a-b
const off = (p, a, b) => { const dx = b.x - a.x, dy = b.y - a.y, t = Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(p.x - a.x - t * dx, p.y - a.y - t * dy); };

test("a live frame runs along the captured link, from the end that sent it (#337)", async ({ page }) => {
  // pc1's flooded ARP request, seen on pc3's link: it comes in from sw1 (egress false)
  await liveLab(page, "basics-ethernet-arp", [{ src: "aa:c1:ab:9c:30:8a", dst: "", proto: "ARP", info: "Who has 192.168.10.1? Tell 192.168.10.11",
    egress: false, pdu: { proto: "ARP request", fields: [["Sender IP", "192.168.10.11"], ["Target IP", "192.168.10.1"]], tag: ["Sender IP", "Target IP"] } }]);
  const card = page.locator(".show:has(button[data-mode=live])").first();
  await card.scrollIntoViewIfNeeded();
  await watchFrames(page);
  await card.locator("button[data-mode=live]").click();
  await expect(card.locator(".status")).toContainText("last: sw1 → pc3");
  await expect(card.locator(".pdulive")).toContainText("sw1 → pc3");
  await page.waitForFunction(() => window.__fr.length > 5);
  await page.waitForFunction(() => cy.nodes(".pkt").empty(), null, { timeout: 15_000 });
  const [a, b, fr] = await page.evaluate(() => [cy.getElementById("sw1").position(), cy.getElementById("pc3").position(), window.__fr]);
  expect(Math.max(...fr.map(p => off(p, a, b)))).toBeLessThan(2);
  expect(Math.hypot(fr[0].x - a.x, fr[0].y - a.y)).toBeLessThan(Math.hypot(fr[0].x - b.x, fr[0].y - b.y));   // starts at sw1
});

test("without egress, a frame from a router behind the switch comes in from the switch (#337)", async ({ page }) => {
  // r4's Hello seen on r2's LAN port (r2:ethernet-1/1 to sw1): no egress in the line, r4 owns the source
  await liveLab(page, "ospf-adjacencies-hellos", [{ src: "10.0.10.4", dst: "224.0.0.5", proto: "OSPF", info: "Hello Packet" }],
    { "10.0.10.4": { node: "r4", iface: "e1-1" }, "10.0.10.2": { node: "r2", iface: "e1-1" } });
  const card = page.locator(".show:has(button[data-mode=live])").first();
  const [node, peer] = await page.evaluate(() => {
    const lv = SHOW_SPECS.find(s => s.live).live, [n, i] = lv.link.split(":");
    const l = lab.links.find(x => (x.a === n && x.a_if === i) || (x.b === n && x.b_if === i));
    return [n, l.a === n ? l.b : l.a];
  });
  await card.scrollIntoViewIfNeeded();
  await card.locator("button[data-mode=live]").click();
  await expect(card.locator(".status")).toContainText(`last: ${peer} → ${node}`);
});

test("at a high rate only one frame on the link shows its label and tag at a time (#338)", async ({ page }) => {
  // BFD both ways every few ms: many frames cross the link at once
  const bfd = (egress, i) => ({ src: egress ? "10.0.1.0" : "10.0.1.1", dst: egress ? "10.0.1.1" : "10.0.1.0", proto: "BFD Control", info: "Diag: No Diagnostic, State: Up, Flags: 0x00",
    egress, pdu: { proto: "BFD Control · Up", fields: [["State", "Up"], ["My disc", `0x${i}`], ["Min TX", "300 ms"]], tag: ["State", "Min TX"] } });
  await liveLab(page, "ospf-convergence-bfd", Array.from({ length: 12 }, (_, i) => bfd(i % 2 === 0, i)));
  const card = page.locator(".show:has(button[data-mode=live])").first();
  await card.scrollIntoViewIfNeeded();
  await watchFrames(page);
  await card.locator("button[data-mode=live]").click();
  await expect(card.locator(".status")).toContainText("12 matching packets");
  await page.waitForFunction(() => window.__fr.length > 5);
  await page.waitForFunction(() => cy.nodes(".pkt").empty(), null, { timeout: 15_000 });
  const fr = await page.evaluate(() => window.__fr);
  expect(new Set(fr.map(f => f.id)).size).toBe(12);                       // every frame is drawn
  const named = new Set(fr.filter(f => f.label || f.tag).map(f => f.id));
  expect(named.size).toBe(1);                                             // the first; the rest start while it crosses
  expect(fr.filter(f => named.has(f.id)).every(f => f.tag)).toBe(true);
});
