// The capture panel (click a link): tshark's decoded stream, one card per packet. The test server runs no
// containers, so the lab reads as running and the stream is stood in for with tshark's real output
// (a ping on basics-ethernet-arp-frr, Dec 9: the banner, then each packet's summary line and its decode).
import { test, expect, openLab } from "./fixtures.mjs";

const LAB = "basics-ethernet-arp";
const ping = (n, kind, seq) => [
  `    ${n} 0.${n}00000000 192.168.10.11 → 192.168.10.1 ICMP 98 Echo (ping) ${kind}  id=0x152b, seq=${seq}/256, ttl=64`,
  `Frame ${n}: 98 bytes on wire (784 bits), 98 bytes captured (784 bits) on interface eth1, id 0`,
  "Internet Control Message Protocol", `    Type: 8 (Echo (ping) ${kind})`, "    Data (40 bytes)", "",
  "0000  10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 1e 1f   ................",
  "0010  20 21 22 23 24 25 26 27 28 29 2a 2b 2c 2d 2e 2f    !\"#$%&'()*+,-./",
  "        Data: 101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f3031323334353637", "        [Length: 40]", ""].join("\n");
const STREAM = 'Running as user "root" and group "root". This could be dangerous.\n' + ping(1, "request", 1) + "\n" + ping(2, "reply", 1) + "\n";

test("capture: every packet from the first, its hex dump inside it, and the lit preset follows the filter (#339)", async ({ page }) => {
  const up = { ...(await (await page.request.get(`/api/labs/${LAB}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${LAB}$`), r => r.fulfill({ json: up }));
  await page.route(`**/api/labs/${LAB}/capture?**`, r => r.fulfill({ contentType: "text/plain; charset=utf-8", body: STREAM }));
  await openLab(page, LAB);
  await page.waitForFunction(() => lab && lab.running);
  await page.evaluate(() => cy.edges(".link").first().emit("tap"));   // a click on the link
  const panel = page.locator(".panel:has(.capbar)");
  await expect(panel).toBeVisible();
  await panel.locator(".presets button", { hasText: "ICMP" }).click();
  await expect(panel.locator(".presets button.on")).toHaveText("ICMP");
  await panel.locator(".go").click();
  await expect(panel.locator(".count")).toHaveText("2 packets");
  await expect(panel.locator("details.pkt")).toHaveCount(2);
  await expect(panel.locator("details.pkt .n")).toHaveText(["1", "2"]);
  const first = panel.locator("details.pkt").first();
  await first.locator("summary").click();
  await expect(first.locator("pre")).toContainText("0010  20 21 22");
  await expect(first.locator("pre")).toContainText("[Length: 40]");
  // another filter typed in: no preset is lit; the preset's own filter typed back: it is
  await panel.locator(".filter").fill("icmp and host 192.168.10.1");
  await expect(panel.locator(".presets button.on")).toHaveCount(0);
  await panel.locator(".filter").fill("icmp or icmp6");
  await expect(panel.locator(".presets button.on")).toHaveText("ICMP");
});
