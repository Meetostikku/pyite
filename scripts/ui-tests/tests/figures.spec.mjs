// ```figure blocks (ICD §6.6) in the Workbook: each figure type drawn in a real lesson, with no error box.
import { test, expect, showInWorkbook } from "./fixtures.mjs";

// [lab, figure title, text the drawing must show]
const CASES = [
  ["tcp-segments-latency-keepalives", "A Linux keepalive probe from client to server, a header with no data after it",
    ["Data", "no data · 0 bytes"]],                                                    // bytes: 0
  ["srmpls-ti-lfa-ti-lfa-basics", "A repaired packet for r3 after r1–r2 fails, hop by hop round the south of the ring",
    ["16005", "15001", "16003", "+12 bytes", "+4 bytes", "no labels", "first on the wire →"]],   // labels, hops
  ["srv6-reading-sids-and-srh", "r2's SID fc00:0:2:1:: split into its fields",
    ["fc00:0:2:1::, written out in full:", "Block", "Node", "Function", "Locator", "48 bits · /48"]],   // address, IPv6
  ["basics-reading-addressing-arp", "192.168.30.70/26, bit by bit",
    ["Network prefix", "26 bits · /26", "Host", "6 bits", "192"]],                        // address, IPv4 in binary
  ["mcast-pim-ssm", "The SSM group ff3e::8000:1, field by field", ["Group ID", "ff3e"]],
  ["srmpls-reading-sids-and-igp", "r5's Prefix-SID sub-TLV for 10.255.0.5/32, index 5",
    ["The bytes on the wire: offset, hex, and as text", "0000", "03", "06", "40"]],   // header with hex:
  ["mpls-ldp-mtu-label-stack", "The label stack entry p1 sent toward p2: 00 01 41 fe", ["Label", "41", "fe"]],
];

for (const [lab, title, texts] of CASES) {
  test(`${lab}: the figure "${title.slice(0, 40)}…" is drawn`, async ({ page }) => {
    await page.goto(`/#${lab}`);
    await expect(page.locator(".panel.md .figure").first()).toBeAttached();
    await expect(page.locator(".panel.md .figure.err")).toHaveCount(0);
    const fig = page.locator(`.panel.md .figure svg[aria-label="${title}"]`);
    await expect(fig).toHaveCount(1);
    // the drawing itself, in the Workbook (a figure in a closed "Going deeper" fold is opened first)
    await fig.evaluate(el => { const d = el.closest("details"); if (d) d.open = true; });
    await showInWorkbook(fig);
    await expect(fig).toBeVisible();
    const shown = await fig.evaluate(el => [...el.querySelectorAll("text")].map(t => t.textContent));
    for (const t of texts) expect(shown.some(s => s.includes(t)), `"${t}" in ${JSON.stringify(shown)}`).toBe(true);
    // scaled to the Workbook column, never wider than it
    const [w, col] = await fig.evaluate(el => [el.getBoundingClientRect().width, el.closest(".figure").getBoundingClientRect().width]);
    expect(w).toBeLessThanOrEqual(col + 1);
  });
}

test("a hex dump highlights the bytes of the highlighted field, and names each byte's field", async ({ page }) => {
  await page.goto("/#srmpls-reading-sids-and-igp");
  const fig = page.locator('.panel.md .figure svg[aria-label^="r5\'s Prefix-SID"]');
  await fig.evaluate(el => { el.closest("details").open = true; });
  const bytes = fig.locator("g.fig-byte");
  await expect(bytes).toHaveCount(8);
  await expect(bytes.nth(2).locator("title")).toHaveText("byte 2: 0x40\nFlags");
  await expect(bytes.nth(2).locator("rect.fig-hl")).toHaveCount(2);     // its hex and its text cell
  await expect(bytes.nth(0).locator("rect.fig-hl")).toHaveCount(0);
});
