// Section 3's later ideas (user, Jan 1): right-click a node ▸ Route path from / to here in the workspace, and the same
// Paths and overlays rows in the viewer's own Layers menu. The test server runs no containers: the labs read as
// running and the endpoints answer what the routers answered on the Yoga (route-layers-fixture.json).
import { readFileSync } from "node:fs";
import { test, expect, openLab } from "./fixtures.mjs";

const FX = JSON.parse(readFileSync(new URL("./route-layers-fixture.json", import.meta.url)));
const SHOTS = process.env.PYITE_SHOTS;
const HOPS = ["1 · kernel", "2 · push 16005", "3 · swap 16005", "4 · pop", "5 · connected"];
const fresh = page => page.addInitScript(() => { if (!sessionStorage.getItem("t")) { localStorage.clear(); localStorage.setItem("pyite-profile-asked", "1"); sessionStorage.setItem("t", "1"); } });

async function running(page, id) {   // the workspace's lab record and the viewer's start-up both say running, links up
  const up = { ...(await (await page.request.get(`/api/labs/${id}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${id}$`), r => r.fulfill({ json: up }));
  await page.route(`**/api/labs/${id}/startup`, r => r.fulfill({ json: { topo_up: true, running: true, job: null, nodes_up: up.nodes.map(n => n.id), bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${id}/links`, r => r.fulfill({ json: Object.fromEntries(up.links.map(l => [l.id, { up: true, a_tx: 0, b_tx: 0 }])) }));
  return up;
}
const at = (page, id) => page.evaluate(i => window.pyite.topo.clientPos(i), id);
async function viewer(page, lab) {
  await page.goto(`/viewer.html#${lab}`);
  await page.waitForFunction(() => typeof V !== "undefined" && V.lab && V.startup && V.startup.running);
}
const vLayers = page => page.locator("#vMap .menu.layers");
async function vOpenLayers(page) {
  if (await vLayers(page).isHidden()) await page.locator("#vMap .layersBtn").click();
  await expect(vLayers(page)).toBeVisible();
}

test("right-click a node ▸ Route path from here / to here sets Layers ▸ Route path, kept for the lab", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const { lab, answer } = FX.route_path;
  const asked = [];
  await running(page, lab);
  await page.route(`**/api/labs/${lab}/route-path?**`, r => { asked.push(new URL(r.request().url()).searchParams.toString()); r.fulfill({ json: answer }); });
  await fresh(page);
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  const menu = page.locator("#ctxmenu"), svg = page.locator(".cy svg");
  let p = await at(page, "h1");
  await page.mouse.click(p.x, p.y, { button: "right" });
  await expect(menu).toContainText("Route path from here");
  await menu.getByText("Route path from here").click();
  p = await at(page, "h2");
  await page.mouse.click(p.x, p.y, { button: "right" });
  if (SHOTS) await page.locator(".topo").screenshot({ path: `${SHOTS}/route-rightclick-menu.png` });
  await menu.getByText("Route path to here").click();
  for (const t of HOPS) await expect(svg).toContainText(t);   // both ends set: the path is on
  expect(asked.at(-1)).toBe("from=h1&dst=h2");
  // the Layers menu shows the same ends, and the node's menu marks its end and offers to turn the path off
  await page.locator(".layersBtn").click();
  const m = page.locator(".toolbar .layers");
  await expect(m.locator('input[data-route="on"]')).toBeChecked();
  await expect(m.locator('select[data-route="from"]')).toHaveValue("h1");
  await expect(m.locator('select[data-route="to"]')).toHaveValue("h2");
  await page.locator(".layersBtn").click();
  p = await at(page, "h1");
  await page.mouse.click(p.x, p.y, { button: "right" });
  await expect(menu).toContainText("Route path from here ✓");
  // a node can't be both ends: picking h1 as the far end clears the near one, and the path waits for it
  await menu.getByText("Route path to here").click();
  await expect(svg).not.toContainText("1 · kernel");
  p = await at(page, "h2");
  await page.mouse.click(p.x, p.y, { button: "right" });
  await menu.getByText("Route path from here").click();
  for (const t of HOPS) await expect(svg).toContainText(t);
  p = await at(page, "h2");
  await page.mouse.click(p.x, p.y, { button: "right" });
  await menu.getByText("Turn the route path off").click();
  await expect(svg).not.toContainText("1 · kernel");
  // kept for the lab: its own record holds the ends
  const own = await page.evaluate(l => JSON.parse(localStorage.getItem(`pyite.layers.${l}`)).route, lab);
  expect(own).toMatchObject({ on: false, from: "h2", to: "h1" });
});

test("the viewer's Layers menu: Route path with the lab's ends from the workspace, hop labels on its map", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const { lab, answer } = FX.route_path;
  const asked = [];
  await running(page, lab);
  await page.route(`**/api/labs/${lab}/route-path?**`, r => { asked.push(new URL(r.request().url()).searchParams.toString()); r.fulfill({ json: answer }); });
  await fresh(page);
  await page.addInitScript(l => { if (!localStorage.getItem(`pyite.layers.${l}`)) localStorage.setItem(`pyite.layers.${l}`, JSON.stringify({ route: { on: true, from: "h1", to: "h2" } })); }, lab);
  await viewer(page, lab);
  const map = page.locator("#vLayers");
  for (const t of HOPS) await expect(map.locator("text.vl-hop", { hasText: t })).toHaveCount(1);
  expect(asked[0]).toBe("from=h1&dst=h2");
  await expect(map.locator("line.vl-route")).toHaveCount(answer.paths[0].reduce((n, h) => n + (h.links || []).length, 0));
  await vOpenLayers(page);
  const m = vLayers(page);
  await expect(m.locator(".hdr", { hasText: "Paths and overlays" })).toBeVisible();
  await expect(m.locator('select[data-route="from"]')).toHaveValue("h1");
  await expect(m.locator('select[data-route="to"]')).toHaveValue("h2");
  await expect(m.locator(".routeMsg")).toHaveText("h1 → 192.168.2.10: 5 hops");
  if (SHOTS) { await m.screenshot({ path: `${SHOTS}/viewer-layers-rows.png` }); }
  await m.locator('input[data-route="on"]').uncheck();
  await expect(map.locator("text.vl-hop")).toHaveCount(0);
  await m.locator('input[data-route="on"]').check();
  await expect(map.locator("text.vl-hop")).toHaveCount(HOPS.length);
  await page.locator("#vMap .layersBtn").click();
  if (SHOTS) { await page.waitForTimeout(400); await page.locator("#vMap").screenshot({ path: `${SHOTS}/viewer-route-path.png` }); }
  // the ends are the lab's: what the viewer sets, the workspace opens with
  const own = await page.evaluate(l => JSON.parse(localStorage.getItem(`pyite.layers.${l}`)).route, lab);
  expect(own).toMatchObject({ on: true, from: "h1", to: "h2" });
});

test("the viewer's map: route-map hits as chips and a VXLAN tunnel as a session line, each off in Layers", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const rm = FX.route_maps, vx = FX.vxlan;
  await running(page, rm.lab);
  await page.route(`**/api/labs/${rm.lab}/route-maps`, r => r.fulfill({ json: rm.answer }));
  await fresh(page);
  await viewer(page, rm.lab);
  const map = page.locator("#vLayers");
  await expect(map.locator(".vl-chip", { hasText: "RM in import-isp1: 10 ✓1 · 100 ✓14" })).toHaveCount(1);
  await expect(map.locator(".vl-chip", { hasText: "no match ✗25" }).first()).toBeVisible();
  if (SHOTS) { await page.waitForTimeout(400); await page.locator("#vMap").screenshot({ path: `${SHOTS}/viewer-route-map-hits.png` }); }
  await vOpenLayers(page);
  await vLayers(page).locator('input[data-k="rmap"]').uncheck();
  await expect(map.locator(".vl-chip", { hasText: "RM in" })).toHaveCount(0);
  await vLayers(page).locator('input[data-k="rmap"]').check();

  await running(page, vx.lab);
  await page.route(`**/api/labs/${vx.lab}/vxlan`, r => r.fulfill({ json: vx.answer }));
  await viewer(page, vx.lab);
  const t = vx.answer.tunnels[0];
  await expect(page.locator(`#vLayers path.vl-sess[data-sess="vxlan:${t.a}:${t.b}"]`)).toHaveCount(1);
  await expect(page.locator("#vLayers text.vl-sess-lbl", { hasText: `VNI ${t.vnis[0]}` })).toHaveCount(2);
  if (SHOTS) { await page.waitForTimeout(400); await page.locator("#vMap").screenshot({ path: `${SHOTS}/viewer-vxlan.png` }); }
});

test("the viewer's Probe ACLs: fw1's rule as a chip, red at a drop, and the path ends there", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const P = FX.acl_probe, lab = P.lab;
  const up = await running(page, lab);
  const via = (a, b) => up.links.find(l => (l.a === a && l.b === b) || (l.a === b && l.b === a)).id;
  const route = { from: "ext1", dst: "192.168.2.10", dst_node: "srv1", end: ["reached"], paths: [[
    { node: "ext1", next: "fw1", op: "ip", proto: "kernel", stack: [], links: [via("ext1", "fw1")] },
    { node: "fw1", next: "srv1", op: "ip", proto: "kernel", stack: [], links: [via("fw1", "srv1")] }]] };
  await page.route(`**/api/labs/${lab}/route-path?**`, r => r.fulfill({ json: route }));
  await page.route(`**/api/labs/${lab}/acl-probe`, r => r.fulfill({ json: r.request().postDataJSON().port === "80" ? P.tcp80 : P.tcp22 }));
  await fresh(page);
  await page.addInitScript(l => { if (!localStorage.getItem(`pyite.layers.${l}`)) localStorage.setItem(`pyite.layers.${l}`, JSON.stringify({ route: { on: true, from: "ext1", to: "srv1", proto: "tcp", port: "22" } })); }, lab);
  await viewer(page, lab);
  const map = page.locator("#vLayers");
  await expect(map.locator("text.vl-hop", { hasText: "2 · kernel" })).toHaveCount(1);
  await vOpenLayers(page);
  const m = vLayers(page);
  await m.locator('[data-probe="send"]').click();
  await expect(m.locator(".routeMsg")).toContainText("TCP 22: no answer in 1 s · dropped at fw1");
  await expect(map.locator(".vl-chip.bad", { hasText: "→ nft drop: forward policy" })).toHaveCount(1);
  await expect(map.locator("text.vl-hop.untaken")).toHaveText("not reached");
  await expect(map.locator("text.vl-hop", { hasText: "2 · kernel" })).toHaveCount(0);
  await page.locator("#vMap .layersBtn").click();
  if (SHOTS) { await page.waitForTimeout(400); await page.locator("#vMap").screenshot({ path: `${SHOTS}/viewer-acl-drop.png` }); }
});
