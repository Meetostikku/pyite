// Layers ▸ Paths and overlays: the route path between two chosen nodes and the VXLAN tunnels. The test server
// runs no containers, so the lab reads as running and the two endpoints answer what they answered on the Yoga
// (route-layers-fixture.json: fibpath.walk and vxlan.tunnels on the routers' recorded output).
import { readFileSync } from "node:fs";
import { test, expect, openLab } from "./fixtures.mjs";

const FX = JSON.parse(readFileSync(new URL("./route-layers-fixture.json", import.meta.url)));
const SHOTS = process.env.PYITE_SHOTS;
// the recordings are the FRR versions of these labs: the page lists them in FRR mode (Display ▸ lab mode)
const frrMode = page => page.addInitScript(() => localStorage.setItem("nf-labmode", "frr"));   // a folder: also save screenshots of the rows and the map (for review)

async function running(page, id) {
  const up = { ...(await (await page.request.get(`/api/labs/${id}`)).json()), running: true, topo_up: true };
  await page.route(new RegExp(`/api/labs/${id}$`), r => r.fulfill({ json: up }));
  if (!SHOTS) return;
  // screenshots for review: the demo learner (no name prompt) and every link up, as on a running lab
  await page.route(`**/api/labs/${id}/links`, r => r.fulfill({ json: Object.fromEntries(up.links.map(l => [l.id, { up: true, a_tx: 0, b_tx: 0 }])) }));
  await page.addInitScript(() => { localStorage.setItem("pyite-profile-asked", "1"); });
}
async function shot(page, path, menuToo) {
  if (!menuToo && await layers(page).isVisible()) await page.locator(".layersBtn").click();
  await page.waitForTimeout(400);
  await page.locator(".cy").screenshot({ path });
}
const layers = page => page.locator(".toolbar .layers");
async function openLayers(page) {
  if (await layers(page).isHidden()) await page.locator(".layersBtn").click();
  await expect(layers(page)).toBeVisible();
}

test("route path: pick both ends in Layers, see each hop's label operation, kept for the lab", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const { lab, answer } = FX.route_path;
  const asked = [];
  await running(page, lab);
  await page.route(`**/api/labs/${lab}/route-path?**`, r => { asked.push(new URL(r.request().url()).searchParams.toString()); r.fulfill({ json: answer }); });
  await page.addInitScript(() => { if (!sessionStorage.getItem("t")) { const a = localStorage.getItem("pyite-profile-asked"); localStorage.clear(); if (a) localStorage.setItem("pyite-profile-asked", a); sessionStorage.setItem("t", "1"); } });
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  await openLayers(page);
  const m = layers(page);
  await expect(m.locator(".hdr", { hasText: "Paths and overlays" })).toBeVisible();
  await m.locator('input[data-route="on"]').check();
  await expect(m.locator(".routeMsg")).toHaveText("Pick where the packet starts and where it goes");
  await m.locator('select[data-route="from"]').selectOption("h1");
  await m.locator('select[data-route="to"]').selectOption("h2");
  await expect(m.locator(".routeMsg")).toHaveText("h1 → 192.168.2.10: 5 hops");
  expect(asked.at(-1)).toBe("from=h1&dst=h2");
  // each hop's label on its link, in order: the host's route, push the Node-SID, swap, PHP pop, the last router's own LAN
  const svg = page.locator(".cy svg");
  for (const t of ["1 · kernel", "2 · push 16005", "3 · swap 16005", "4 · pop", "5 · connected"]) await expect(svg).toContainText(t);
  // every hop label whole and clear of the port names and the node captions (a diagonal r1-r2 label sat under eth1)
  await page.locator(".layersBtn").click();   // the menu shut, the map settled
  await page.waitForTimeout(500);
  const clash = await page.evaluate(() => {
    const box = e => e.getBoundingClientRect(), map = document.querySelector(".topo .cy"), out = [], k = TOPO.view().k;
    const hop = [...map.querySelectorAll("[data-linklabel]")].map(g => [g.textContent, box(g.querySelector("rect") || g)]);
    const other = [...map.querySelectorAll("[data-port]")].map(g => [g.textContent, box(g.querySelector("rect") || g)])
      .concat([...map.querySelectorAll(".ts-caption")].map(g => [g.textContent, box(g)]));
    for (const [a, r] of hop) for (const [b, q] of other)
      if (Math.min(r.right, q.right) - Math.max(r.left, q.left) > 1.5 * k && Math.min(r.bottom, q.bottom) - Math.max(r.top, q.top) > 1.5 * k) out.push(`${a} / ${b}`);
    return out;
  });
  expect(clash).toEqual([]);
  await openLayers(page);
  if (SHOTS) {
    await m.screenshot({ path: `${SHOTS}/layers-route-row.png` });
    await shot(page, `${SHOTS}/route-path-srmpls.png`);
    await openLayers(page);
  }
  // remembered for this lab: it opens with the same two ends and the layer on
  await page.reload();
  await page.waitForFunction(() => lab && lab.running);
  await openLayers(page);
  await expect(m.locator('select[data-route="from"]')).toHaveValue("h1");
  await expect(m.locator('select[data-route="to"]')).toHaveValue("h2");
  await expect(svg).toContainText("2 · push 16005");
  // off: the path goes
  await m.locator('input[data-route="on"]').uncheck();
  await expect(svg).not.toContainText("2 · push 16005");
});

test("route path: where the walk stopped is said in the menu, and nothing is lit", async ({ page }) => {
  const { lab } = FX.route_path;
  await running(page, lab);
  await page.route(`**/api/labs/${lab}/route-path?**`, r => r.fulfill({ json: { from: "h1", dst: "10.255.0.9", paths: [[]], end: ["h1 has no route to 10.255.0.9"] } }));
  await page.addInitScript(() => { if (!sessionStorage.getItem("t")) { const a = localStorage.getItem("pyite-profile-asked"); localStorage.clear(); if (a) localStorage.setItem("pyite-profile-asked", a); sessionStorage.setItem("t", "1"); } });
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  await openLayers(page);
  const m = layers(page);
  await m.locator('select[data-route="from"]').selectOption("h1");
  await m.locator('select[data-route="to"]').selectOption("r5");
  await m.locator('input[data-route="on"]').check();
  await expect(m.locator(".routeMsg")).toHaveText("h1 has no route to 10.255.0.9");
  await expect(page.locator(".cy svg")).not.toContainText("1 · kernel");
});

test("VXLAN tunnels: a dashed line between the two VTEPs with the VNI they carry, off in Layers", async ({ page }) => {
  const { lab, answer } = FX.vxlan;
  await running(page, lab);
  await page.route(`**/api/labs/${lab}/vxlan`, r => r.fulfill({ json: answer }));
  await page.addInitScript(() => { if (!sessionStorage.getItem("t")) { const a = localStorage.getItem("pyite-profile-asked"); localStorage.clear(); if (a) localStorage.setItem("pyite-profile-asked", a); sessionStorage.setItem("t", "1"); } });
  await frrMode(page);
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  const line = page.locator('[data-session="vxlan:leaf1:leaf2"]');
  await expect(line).toHaveCount(1);
  await expect(page.locator(".cy svg")).toContainText("VNI 10010 · HER");
  if (SHOTS) await shot(page, `${SHOTS}/vxlan-tunnel.png`);
  await openLayers(page);
  await layers(page).locator('input[data-k="vxlan"]').uncheck();
  await expect(line).toHaveCount(0);
});

test("VXLAN tunnels: an end that has no tunnel back says so", async ({ page }) => {
  const { lab, answer } = FX.vxlan;
  await running(page, lab);
  const one = { ...answer, tunnels: answer.tunnels.map(t => ({ ...t, from: ["leaf1"] })) };
  await page.route(`**/api/labs/${lab}/vxlan`, r => r.fulfill({ json: one }));
  await page.addInitScript(() => { if (!sessionStorage.getItem("t")) { const a = localStorage.getItem("pyite-profile-asked"); localStorage.clear(); if (a) localStorage.setItem("pyite-profile-asked", a); sessionStorage.setItem("t", "1"); } });
  await frrMode(page);
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  await expect(page.locator(".cy svg")).toContainText("no tunnel back");
});

test("route-map hits: each eBGP neighbor's route-map rules and their counts at the router's end of the link", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const { lab, answer } = FX.route_maps;
  await running(page, lab);
  await page.route(`**/api/labs/${lab}/route-maps`, r => r.fulfill({ json: answer }));
  await page.addInitScript(() => { if (!sessionStorage.getItem("t")) { const a = localStorage.getItem("pyite-profile-asked"); localStorage.clear(); if (a) localStorage.setItem("pyite-profile-asked", a); sessionStorage.setItem("t", "1"); } });
  await frrMode(page);
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  const svg = page.locator(".cy svg");
  // edge1 toward isp1: LOCAL_PREF 200 matched one route (seq 10), the catch-all the other 14; out: 4 sent, 25 held back
  await expect(svg).toContainText("RM in import-isp1: 10 ✓1 · 100 ✓14");
  await expect(svg).toContainText("RM out export-ebgp: 10 ✓4 · no match ✗25");
  await expect(svg).toContainText("RM in ISP-IN: 10 ✓10");
  // no chip covers a port name, a caption or another chip
  await page.waitForTimeout(500);
  const clash = await page.evaluate(() => {
    const map = document.querySelector(".topo .cy"), k = TOPO.view().k, out = [], box = e => e.getBoundingClientRect();
    const chips = [...map.querySelectorAll("[data-chip]")].map(g => [g.textContent, box(g.querySelector(":scope > rect:not(.ts-under)") || g)]);
    const other = [...map.querySelectorAll("[data-port]")].map(g => [g.textContent, box(g.querySelector("rect") || g)])
      .concat([...map.querySelectorAll(".ts-caption")].map(g => [g.textContent, box(g)]));
    const hit = (r, q) => Math.min(r.right, q.right) - Math.max(r.left, q.left) > 1.5 * k && Math.min(r.bottom, q.bottom) - Math.max(r.top, q.top) > 1.5 * k;
    chips.forEach(([a, r], i) => { for (const [b, q] of other) if (hit(r, q)) out.push(`${a} / ${b}`); chips.slice(i + 1).forEach(([b, q]) => { if (hit(r, q)) out.push(`${a} / ${b}`); }); });
    return out;
  });
  expect(clash).toEqual([]);
  if (SHOTS) await shot(page, `${SHOTS}/route-map-hits.png`);
  await openLayers(page);
  await layers(page).locator('input[data-k="rmap"]').uncheck();
  await expect(svg).not.toContainText("RM in import-isp1");
});

test("Probe ACLs: one packet along the path, the nftables rule fw1 matched as a chip, red when it dropped", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  const P = FX.acl_probe, lab = P.lab;
  await running(page, lab);
  const links = (await (await page.request.get(`/api/labs/${lab}`)).json()).links;
  const via = (a, b) => links.find(l => (l.a === a && l.b === b) || (l.a === b && l.b === a)).id;
  const route = { from: "ext1", dst: "192.168.2.10", dst_node: "srv1", end: ["reached"], paths: [[
    { node: "ext1", next: "fw1", op: "ip", proto: "kernel", stack: [], links: [via("ext1", "fw1")] },
    { node: "fw1", next: "srv1", op: "ip", proto: "kernel", stack: [], links: [via("fw1", "srv1")] }]] };
  await page.route(`**/api/labs/${lab}/route-path?**`, r => r.fulfill({ json: route }));
  const sent = [];
  await page.route(`**/api/labs/${lab}/acl-probe`, r => { const b = r.request().postDataJSON(); sent.push(b); r.fulfill({ json: b.port === "80" ? P.tcp80 : P.tcp22 }); });
  await page.addInitScript(() => { if (!sessionStorage.getItem("t")) { const a = localStorage.getItem("pyite-profile-asked"); localStorage.clear(); if (a) localStorage.setItem("pyite-profile-asked", a); sessionStorage.setItem("t", "1"); } });
  await openLab(page, lab);
  await page.waitForFunction(() => lab && lab.running);
  await openLayers(page);
  const m = layers(page), svg = page.locator(".cy svg");
  // the menu fits in the topology panel and scrolls inside it: its last rows are reachable in a short panel
  const [mb, pb] = [await m.boundingBox(), await page.locator(".topo").first().boundingBox()];
  expect(mb.y + mb.height).toBeLessThanOrEqual(pb.y + pb.height + 1);
  await m.locator('[data-reset="lab"]').scrollIntoViewIfNeeded();
  await expect(m.locator('[data-reset="lab"]')).toBeInViewport();
  await m.locator('select[data-route="from"]').selectOption("ext1");
  await m.locator('select[data-route="to"]').selectOption("srv1");
  await m.locator('input[data-route="on"]').check();
  await expect(m.locator(".routeMsg")).toContainText("ext1 → 192.168.2.10: 2 hops");
  await m.locator('select[data-route="proto"]').selectOption("tcp");
  await expect(m.locator('input[data-route="port"]')).toBeVisible();
  await m.locator('input[data-route="port"]').fill("80");
  await m.locator('input[data-route="port"]').press("Tab");
  await m.locator('[data-probe="send"]').click();
  await expect(m.locator(".routeMsg")).toContainText("TCP 80: the connection opened");
  await expect(svg).toContainText("→ nft accept: Internet to the intranet page");
  await expect(svg).toContainText("← nft accept: ct state established,related accept");
  expect(sent.at(-1)).toEqual({ from: "ext1", to: "srv1", proto: "tcp", port: "80" });
  if (SHOTS) { await m.locator(".probeRow").scrollIntoViewIfNeeded(); await m.screenshot({ path: `${SHOTS}/layers-probe-row.png` }); await shot(page, `${SHOTS}/acl-probe-accept.png`); await openLayers(page); }
  await m.locator('input[data-route="port"]').fill("22");
  await m.locator('input[data-route="port"]').press("Tab");
  await m.locator('[data-probe="send"]').click();
  await expect(m.locator(".routeMsg")).toContainText("TCP 22: no answer in 1 s · dropped at fw1");
  await expect(svg).toContainText("→ nft drop: forward policy");
  // the path ends at the drop: the hop past fw1 is grey and dashed, unnumbered, "not reached"
  const far = svg.locator(`[data-linklabel="${via("fw1", "srv1")}"]`);
  await expect(far).toHaveText("not reached");
  await expect(svg).not.toContainText("2 · kernel");
  await expect(svg).toContainText("1 · kernel");
  if (SHOTS) { await shot(page, `${SHOTS}/acl-probe-drop.png`); await openLayers(page); }
  // a probe that gets through draws the whole path again
  await m.locator('input[data-route="port"]').fill("80");
  await m.locator('input[data-route="port"]').press("Tab");
  await m.locator('[data-probe="send"]').click();
  await expect(svg).toContainText("2 · kernel");
  await expect(svg).not.toContainText("not reached");
});
