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
  await page.evaluate(() => window.pyite.topo.click(window.pyite.topo.links()[0]));   // a click on the link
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

test("capture presets: the lab's own protocols first, the rest under More ▾ by area, searchable (protocols.yaml)", async ({ page }) => {
  await openLab(page, LAB);
  await page.evaluate(() => window.pyite.topo.click(window.pyite.topo.links()[0]));
  const panel = page.locator(".panel:has(.capbar)");
  const row = panel.locator(".presets");
  // an ARP lab: ARP and ICMP are its own; BGP is not; Everything and More ▾ close the row
  await expect(row.locator("button", { hasText: /^ARP$/ })).toBeVisible();
  await expect(row.locator("button", { hasText: /^ICMP$/ })).toBeVisible();
  await expect(row.locator("button", { hasText: /^BGP$/ })).toHaveCount(0);
  await expect(row.locator("button").last()).toHaveText("More ▾");
  await expect(row.locator("button").nth(-2)).toHaveText("Everything");
  await expect(row.locator('button[data-name="ARP"]')).toHaveAttribute("title", /EtherType 0x0806/);
  // More ▾: grouped by area, own protocols not repeated
  await row.locator(".more").click();
  const menu = page.locator(".capmore");
  await expect(menu).toBeVisible();
  await expect(menu.locator(".capgroup-h")).toContainText(["L2", "IP", "Routing", "Multicast"]);
  await expect(menu.locator('button[data-name="ARP"]')).toHaveCount(0);
  // BFD: a Routing preset this lab never names (its README did name VRRP since the depth sweep, #2507)
  await expect(menu.locator(".capgroup:has(.capgroup-h:text-is('Routing')) button[data-name='BFD']")).toBeVisible();
  // search by name or what it is; Enter picks the first hit, which joins the row lit
  await menu.locator(".capsearch").fill("3784");
  await expect(menu.locator("button:visible")).toHaveText(["BFD"]);
  await menu.locator(".capsearch").press("Enter");
  await expect(menu).toHaveCount(0);
  await expect(panel.locator(".filter")).toHaveValue("udp port 3784 or udp port 3785 or udp port 4784");
  await expect(row.locator("button.on")).toHaveText("BFD");
  await expect(row.locator("button").nth(-3)).toHaveText("BFD");   // before Everything
  // a click outside closes it; Escape too
  await row.locator(".more").click();
  await expect(menu).toBeVisible();
  await page.mouse.click(5, 5);
  await expect(menu).toHaveCount(0);
});

test("capture: Export these packets saves this capture's own packets; Wireshark ▾ says what each way needs (#817)", async ({ page }) => {
  const up = { ...(await (await page.request.get(`/api/labs/${LAB}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${LAB}$`), r => r.fulfill({ json: up }));
  const asked = [];
  await page.route(`**/api/labs/${LAB}/capture?**`, r => { asked.push(r.request().url()); r.fulfill({ contentType: "text/plain; charset=utf-8", body: STREAM }); });
  await page.route(`**/api/labs/${LAB}/wireshark?**`, r => r.fulfill({ json: {
    command: `containerlab capture --name ${LAB} --target pc1:eth1 -w -`, target: "pc1:eth1",
    lima: `limactl shell pyite -- containerlab capture --name ${LAB} --target pc1:eth1 -w - | /Applications/Wireshark.app/Contents/MacOS/Wireshark -k -i -`,
    ssh: `ssh <pyite-host> containerlab capture --name ${LAB} --target pc1:eth1 -w - | wireshark -k -i -` } }));
  await openLab(page, LAB);
  await page.waitForFunction(() => lab && lab.running);
  await page.evaluate(() => window.pyite.topo.click(window.pyite.topo.links()[0]));
  const panel = page.locator(".panel:has(.capbar)");
  await expect(panel.locator(".export")).toBeHidden();               // nothing captured yet
  await panel.locator(".go").click();
  await expect(panel.locator(".count")).toHaveText("2 packets");
  const exp = panel.locator(".export");
  await expect(exp).toBeVisible();
  await expect(exp).toHaveText("⇩ Export these 2 packets");
  const id = new URL(asked[0]).searchParams.get("save");
  expect(id).toMatch(/^[0-9a-f]{16}$/);                              // the capture saved under this id…
  await expect(exp).toHaveAttribute("href", new RegExp(`/capture-file\\?id=${id}&`));   // …is what Export fetches
  await expect(exp).toHaveAttribute("download", /\.pcapng$/);       // a download here, VS Code's Save dialog there
  await expect(panel.locator(".pcap")).toHaveText("⇩ Capture to .pcap");
  // Wireshark ▾: Edgeshark's link with what it needs, containerlab's capture to copy, and where to get Wireshark
  await panel.locator(".wshark").click();
  const m = page.locator(".wsmenu");
  await expect(m).toBeVisible();
  await expect(m.locator("a", { hasText: "Open in Wireshark" })).toHaveAttribute("href", /^packetflix:ws:\/\/localhost:5001\/capture\?/);
  await expect(m).toContainText("If nothing opens, they aren't installed");
  await expect(m.locator(".wsh-cmd code").first()).toContainText(`limactl shell pyite -- containerlab capture --name ${LAB}`);
  await expect(m.locator(".copy")).toHaveCount(2);
  await expect(m.locator('a[href="https://www.wireshark.org/download.html"]').first()).toBeVisible();
  await page.mouse.click(5, 5);
  await expect(m).toHaveCount(0);
});

test("capture on a node's simulated Wi-Fi radio: in its menu, one end, the radio's own interface (ADR-0018)", async ({ page }) => {
  const up = { ...(await (await page.request.get(`/api/labs/${LAB}`)).json()), running: true, topo_up: true };
  const node = up.nodes[0].id;
  up.nodes = up.nodes.map(n => n.id === node ? { ...n, radios: ["mon0"] } : n);
  await page.route(new RegExp(`/api/labs/${LAB}$`), r => r.fulfill({ json: up }));
  let asked = "";
  await page.route(`**/api/labs/${LAB}/capture?**`, r => { asked = r.request().url(); r.fulfill({ contentType: "text/plain; charset=utf-8", body: STREAM }); });
  await openLab(page, LAB);
  await page.waitForFunction(() => lab && lab.running);
  await page.evaluate(n => nodeMenu(200, 200, n), node);
  const item = page.getByText("mon0  (Wi-Fi radio)");
  await expect(item).toBeVisible();
  await item.click();
  const panel = page.locator(".panel:has(.capbar)");
  await expect(panel).toContainText(`${node}:mon0 (simulated Wi-Fi radio)`);
  await expect(panel.locator(".ep option")).toHaveCount(1);
  await panel.locator(".go").click();
  await expect(panel.locator(".count")).toHaveText("2 packets");
  expect(asked).toContain(`node=${encodeURIComponent(node)}&iface=mon0`);
});
