// Flows ▸ History's timeline strip along the bottom of the topology (app.js drawStrip; ROADMAP §3, the user's choice A,
// 2027-01-01): one tick per recorded packet, a handle that lights the links active within 1 s of its moment, and ▶
// that replays from there with the History panel's own replay. The test server runs no containers: the lab reads as
// running and its history answers one real DHCP exchange (basics-dhcp-frr, recorded on two links).
import { readFileSync } from "node:fs";
import { test, expect, openLab } from "./fixtures.mjs";

const DORA = JSON.parse(readFileSync(new URL("../../../labctl/tests/fixtures/history/dhcp-dora-two-links.json", import.meta.url))).events;
const LAB = "basics-dhcp-frr", T0 = 1767100000, SHOTS = process.env.PYITE_SHOTS;

test("History's timeline strip: ticks, a handle that lights the links of its moment, ▶ from there, gone with Live", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  await page.addInitScript(() => { localStorage.setItem("nf-labmode", "frr"); localStorage.setItem("pyite-profile-asked", "1"); });
  const up = { ...(await (await page.request.get(`/api/labs/${LAB}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${LAB}$`), r => r.fulfill({ json: up }));
  await page.route(`**/api/labs/${LAB}/links`, r => r.fulfill({ json: Object.fromEntries(up.links.map(l => [l.id, { up: true, a_tx: 0, b_tx: 0 }])) }));
  await page.route(`**/api/labs/${LAB}/history*`, r => r.fulfill({ json: {
    now: T0 + 5, start: T0 - 295, window: 300, recording_until: 0, truncated: false, events: DORA.map(e => ({ ...e, t: T0 + e.t })) } }));
  await page.route(`**/api/labs/${LAB}/history/decode*`, r => r.fulfill({ json: { text: "" } }));
  await openLab(page, LAB);
  await page.waitForFunction(() => lab && lab.running);
  const strip = page.locator(".topo .hstrip");
  await expect(strip).toBeHidden();   // only with History on

  await page.locator(".dv-tab", { hasText: "Flows" }).first().click();
  await page.locator('.flowbar [data-mode="history"]').click();
  await expect(strip).toBeVisible();
  await expect(strip.locator(".hs-bar line:not(.hs-handle)")).toHaveCount(DORA.length);
  await expect(strip.locator(".hs-at")).toHaveText("now");
  // a moment 120 s back reads -2:00.0, never -1:60.0 (#2958)
  expect(await page.evaluate(() => window.PyiteTopo.history.fmtAgo(119.97))).toBe("-2:00.0");
  // the map, its legend and its hint sit above the strip: it covers none of them
  const sb = await strip.boundingBox();
  for (const sel of [".topo .cy", ".topo .legend"]) {
    const b = await page.locator(sel).boundingBox();
    expect(b.y + b.height, sel).toBeLessThanOrEqual(sb.y + 1);
  }
  const links = [...new Set(DORA.map(e => e.link))];
  const ids = links.map(n => up.links.find(l => `${l.a}:${l.a_if}--${l.b}:${l.b_if}` === n || l.id === n).id);
  const stroke = id => page.locator(`.cy [data-link="${id}"] [stroke]`).first().getAttribute("stroke");
  const dhcp = await page.evaluate(() => window.PyiteTopo.history.protoColor("DHCP"));
  for (const id of ids) expect(await stroke(id)).not.toBe(dhcp);   // nothing within 1 s of now

  // drag the handle back to the exchange (295 s into the 300 recorded): both links it crossed light up in DHCP's color
  const bar = await strip.locator(".hs-bar").boundingBox(), x = f => bar.x + f * bar.width, y = bar.y + bar.height / 2;
  if (SHOTS) {   // the handle away from the packets: the ticks alone
    await page.mouse.click(x(0.6), y); await page.waitForTimeout(400);
    await page.locator(".topo").screenshot({ path: `${SHOTS}/history-strip-ticks.png` });
    await strip.screenshot({ path: `${SHOTS}/history-strip-bar.png` });
  }
  await page.mouse.move(x(0.5), y); await page.mouse.down(); await page.mouse.move(x(295 / 300), y, { steps: 5 }); await page.mouse.up();
  await expect(strip.locator(".hs-at")).toHaveText(/^-0:0[45]\.\d$/);
  for (const id of ids) await expect.poll(() => stroke(id)).toBe(dhcp);
  const other = up.links.find(l => !ids.includes(l.id)).id, opacity = id => page.locator(`.cy [data-link="${id}"]`).getAttribute("opacity");
  await expect.poll(() => opacity(other)).toBe("0.3");   // the links the moment didn't use fade
  if (SHOTS) { await page.waitForTimeout(400); await page.locator(".topo").screenshot({ path: `${SHOTS}/history-strip.png` }); }

  // ▶ replays from the first packet at or after the handle: the History panel's replay runs, the handle follows it
  await strip.locator(".hs-play").click();
  await expect(page.locator(".hist .play")).toHaveText("⏸ Pause");
  await expect(strip.locator(".hs-play")).toHaveText("⏸");
  await expect(page.locator(".hist tr.sel")).toHaveCount(1);
  await strip.locator(".hs-play").click();
  await expect(strip.locator(".hs-play")).toHaveText("▶");

  // back to Live: the strip goes, and so do its lit links and the room it took
  await page.locator('.flowbar [data-mode="live"]').click();
  await expect(strip).toBeHidden();
  await expect(page.locator(".topo.has-strip")).toHaveCount(0);
  for (const id of ids) await expect.poll(() => stroke(id)).not.toBe(dhcp);
  await expect.poll(() => opacity(other)).not.toBe("0.3");
});
