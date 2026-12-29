// Impair this link (#810): the link menu opens a panel that sets netem on one link and shows the tc commands
// the server ran. The test server runs no containers, so the lab reads as running and /impair is stood in for.
import { test, expect, openLab } from "./fixtures.mjs";

const LAB = "basics-ethernet-arp";
const end = (e, over = {}) => ({ end: e, qdisc: "noqueue", replaceable: true, delay_ms: 0, jitter_ms: 0, loss_pct: 0,
  rate_mbit: null, limit: null, corrupt_pct: 0, own: null, original: {}, ...over });

async function asRunning(page, id) {
  const up = { ...(await (await page.request.get(`/api/labs/${id}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${id}$`), r => r.fulfill({ json: up }));
  return up;
}
// the link menu of the map's first link, where a right-click on it opens it (the map's test surface, app.js)
const rightClickFirstLink = page => page.evaluate(() => {
  const id = window.pyite.topo.links()[0], p = window.pyite.topo.clientPos(id);
  linkMenu(p.x, p.y, id, document);
  return id;
});

test("impair: the link menu opens the panel; Apply sends the values and shows the tc commands; Reset (#810)", async ({ page }) => {
  const up = await asRunning(page, LAB);
  const posts = [];
  await page.route(`**/api/labs/${LAB}/impair**`, async r => {
    const link = up.links[0], A = `${link.a}:${link.a_if}`, B = `${link.b}:${link.b_if}`;
    if (r.request().method() === "GET") return r.fulfill({ json: { link: link.id, ends: [end(A), end(B)] } });
    const b = r.request().postDataJSON(); posts.push(b);
    if (b.op === "reset") return r.fulfill({ json: { link: link.id, commands: [`${link.a}# tc qdisc del dev ${link.a_if} root`], ends: [end(A), end(B)] } });
    const cmd = `tc qdisc replace dev ${link.a_if} root netem delay 40ms 5ms loss 1% rate 0mbit reorder 0% corrupt 0.5% duplicate 0% limit 1000`;
    return r.fulfill({ json: { link: link.id, commands: [`${link.a}# ${cmd}`],
      ends: [end(A, { qdisc: "netem", delay_ms: 40, jitter_ms: 5, loss_pct: 1, corrupt_pct: 0.5 }), end(B)] } });
  });
  await openLab(page, LAB);
  await page.waitForFunction(() => lab && lab.running);
  const id = await rightClickFirstLink(page);
  await page.locator("#ctxmenu .item", { hasText: "Impair this link" }).click();
  const panel = page.locator(".panel.impair");
  await expect(panel).toBeVisible();
  await expect(panel).toContainText("sends");                       // egress, said plainly
  await expect(panel.locator(".imptab tr")).toHaveCount(3);         // header + both ends
  await expect(panel.locator(".end option")).toHaveCount(3);        // both, or either end alone
  await panel.locator(".f-delay_ms").fill("40");
  await panel.locator(".f-jitter_ms").fill("5");
  await panel.locator(".f-loss_pct").fill("1");
  await panel.locator(".f-corrupt_pct").fill("0.5");
  await panel.locator(".end").selectOption({ index: 1 });
  await panel.locator(".apply").click();
  await expect(panel.locator(".msg")).toHaveText("applied");
  expect(posts[0]).toMatchObject({ link: id, delay_ms: 40, jitter_ms: 5, loss_pct: 1, corrupt_pct: 0.5 });
  expect(posts[0].end).toMatch(/:/);                                // one end, node:interface
  expect(posts[0]).not.toHaveProperty("rate_mbit");                 // empty rate: no limit, not sent
  await expect(panel.locator(".cmds")).toContainText("root netem delay 40ms 5ms loss 1%");
  await expect(panel.locator(".imptab")).toContainText("corruption 0.5%");
  await panel.locator(".reset").click();
  await expect(panel.locator(".msg")).toHaveText("reset");
  expect(posts[1]).toEqual({ link: id, op: "reset" });
  await expect(panel.locator(".cmds")).toContainText("tc qdisc del dev");
});

test("impair: not offered in a troubleshooting lab (#810)", async ({ page }) => {
  await asRunning(page, "basics-troubleshooting");
  await openLab(page, "basics-troubleshooting");
  await rightClickFirstLink(page);
  await expect(page.locator("#ctxmenu .item", { hasText: "Take link down" })).toBeVisible();
  await expect(page.locator("#ctxmenu .item", { hasText: "Impair" })).toHaveCount(0);
});
