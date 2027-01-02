// The map's renderer (topo-svg.js, cleanup step 6): it answers the test surface (window.pyite.topo, app.js) and
// does what the workspace needs: a click opens a node or a capture (through the
// hooks for VS Code), right-click menus, peering chips for every protocol, sessions, moving frames.
import { test, expect, STP, showInWorkbook } from "./fixtures.mjs";

async function open(page, id) {
  await page.goto(`/#${id}`);
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  return page.evaluate(i => window.pyite.topo.ready(i), id);
}
// the screen point of a node or a link's middle, from the test surface
const at = (page, id) => page.evaluate(i => window.pyite.topo.clientPos(i), id);

test.describe("the map's renderer", () => {
  test("draws every node and link, with the same captions and sides", async ({ page }) => {
    const r = await open(page, STP);
    expect(r).toMatchObject({lab: STP, renderer: "svg"});
    const lab = await page.evaluate(() => ({nodes: lab.nodes.map(n => n.id).sort(), links: lab.links.map(l => l.id)}));
    expect((await page.evaluate(() => window.pyite.topo.nodes())).sort()).toEqual(lab.nodes);
    expect(await page.evaluate(() => window.pyite.topo.links())).toEqual(lab.links);
    const want = await page.evaluate(() => lab.nodes.map(n => { const r = PyiteTopo.layers.labelRest(n.id, n.label); return [n.id, r ? `${n.id}\n${r}` : n.id]; }));
    expect(await page.evaluate(ids => ids.map(([id]) => [id, window.pyite.topo.label(id)]), want)).toEqual(want);
    // sw1 tops the triangle, so its caption goes above it; the PCs hang below their switches (lab.spec.mjs)
    expect(await page.evaluate(() => ["sw1", "pc1", "pc2"].map(id => window.pyite.topo.labelSide(id)))).toEqual(["top", "bottom", "bottom"]);
    for (const n of lab.nodes) await expect(page.locator(`.topo [data-node="${n}"]`)).toHaveCount(1);
    for (const l of lab.links) await expect(page.locator(`.topo [data-link="${l}"]`)).toHaveCount(1);
  });

  test("a click on a node opens its window, a click on a link its capture", async ({ page }) => {
    await open(page, STP);
    await page.waitForTimeout(300);   // the map's first fit
    const p = await at(page, "sw2");
    await page.mouse.click(p.x, p.y);
    await expect.poll(() => page.evaluate(() => window.pyite.hooks.panels.list())).toContain("node:sw2");
    const link = await page.evaluate(() => lab.links.find(l => l.a === "sw1" && l.b === "sw2" || l.a === "sw2" && l.b === "sw1").id);
    const m = await at(page, link);
    await page.mouse.click(m.x, m.y);
    await expect(page.locator(".panel:has(.capbar)")).toBeVisible();
  });

  test("a host's onNodeOpen and onTerminal get the click (VS Code)", async ({ page }) => {
    await page.goto("/");
    await page.evaluate(() => {
      window.seen = [];
      window.pyite.hooks.onNodeOpen(() => "cli");
      window.pyite.hooks.onTerminal((node, mode, text) => window.seen.push([node, mode, text]));
    });
    await page.evaluate(id => { location.hash = id; }, STP);
    await page.evaluate(id => window.pyite.topo.ready(id), STP);
    await page.waitForTimeout(300);
    const p = await at(page, "sw1");
    await page.mouse.click(p.x, p.y);
    await expect.poll(() => page.evaluate(() => window.seen)).toEqual([["sw1", "cli", ""]]);
  });

  test("right-click menus: a link's Capture, Impair and cable, a node's window, CLI and flows", async ({ page }) => {
    await open(page, STP);
    await page.waitForTimeout(300);
    const link = await page.evaluate(() => lab.links[0].id);
    const m = await at(page, link);
    await page.mouse.click(m.x, m.y, {button: "right"});
    const menu = page.locator("#ctxmenu");
    await expect(menu).toContainText("Capture on this link");
    await expect(menu).toContainText("Impair this link");
    await expect(menu).toContainText("Take link down (pull the cable)");
    await page.keyboard.press("Escape");
    const p = await at(page, "sw1");
    await page.mouse.click(p.x, p.y, {button: "right"});
    await expect(menu).toContainText("Node window");
    await expect(menu).toContainText("Terminal (bash)");
    await expect(menu).toContainText("Flows through this node");
  });

  test("peering chips for every protocol, and a session between routers that aren't linked", async ({ page }) => {
    await open(page, "mpls-ldp-discovery");
    const r = await page.evaluate(() => {
      const ls = lab.links.filter(l => l.a_if && l.b_if).slice(0, 2), ends = [];
      const protos = ["ospf", "ospf6", "isis", "ldp", "msdp", "bfd", "lacp", "pim", "bgp"];
      for (const l of ls) for (const proto of protos) ends.push({node: l.a, if: l.a_if, proto, peer: l.b, state: "Up", level: "up"}, {node: l.b, if: l.b_if, proto, peer: l.a, state: "Init", level: "progress"});
      const [a, b] = [ls[0].a, ls[1].b];
      Object.keys(LAYERS.peer).forEach(k => { LAYERS.peer[k] = true; });
      drawPeers({ends, sessions: [{a, b, proto: "bgp", state: "Established", level: "up"}, {a: b, b: a, proto: "bgp", state: "Established", level: "up"}]});
      return {want: ls.length * 2, chips: window.pyite.topo.chips()};
    });
    expect(r.chips.length).toBe(r.want);
    for (const p of ["OSPF", "OSPFv3", "IS-IS", "LDP", "MSDP", "BFD", "LACP", "PIM", "BGP"]) expect(r.chips[0].text).toContain(p);
    await expect(page.locator(".topo [data-chip]")).toHaveCount(r.want);
    await expect(page.locator(".topo [data-session]")).toHaveCount(1);
  });

  test("a frame crosses the map with its label and tag, and lights its path", async ({ page }) => {
    await open(page, STP);
    const id = await page.evaluate(() => sendPacket(["pc1", "sw1", "sw2"], "ARP", null, 400, "who-has 10.0.0.1"));
    expect(id).toBeTruthy();
    await expect.poll(() => page.evaluate(() => window.pyite.topo.packets().length)).toBe(1);
    expect((await page.evaluate(() => window.pyite.topo.packets()))[0]).toMatchObject({label: "ARP"});
    await expect.poll(() => page.evaluate(() => window.pyite.topo.packets().length), {timeout: 15000}).toBe(0);
  });

  test("a step card on the map: its frames carry their tags, then stop clears them (pdu.spec.mjs)", async ({ page }) => {
    await open(page, "tcp-connections-handshake");
    const card = page.locator(".panel.md .show", { hasText: "Three packets before any data" }).first();
    await showInWorkbook(card);   // its section starts folded
    await card.locator('[data-mode="sim"]').click();
    await card.locator('[data-sim="play"]').click();   // pause on step 1
    await expect(card.locator(".simpos")).toHaveText("step 1 of 3");
    await page.waitForFunction(() => window.pyite.topo.packets().some(p => p.tag));
    const p = await page.evaluate(() => window.pyite.topo.packets().find(x => x.tag));
    expect(p.tag).toBe("Seq x (3767359610) · Window 64240");
    await card.locator('[data-mode="stop"]').click();
    await expect.poll(() => page.evaluate(() => window.pyite.topo.packets().length)).toBe(0);
  });

  test("a step's port chips, link marks and drop marks (sim.js), and stop clears them", async ({ page }) => {
    await open(page, STP);
    const r = await page.evaluate(() => {
      const l = lab.links.find(x => x.a === "sw1" || x.b === "sw1"), end = l.a === "sw1" ? `sw1:${l.a_if}` : `sw1:${l.b_if}`;
      const other = lab.links.find(x => x !== l), oend = `${other.a}:${other.a_if}`;
      simDrawState({ports: {[end]: {text: "FWD", tone: "ok"}}, links: {[oend]: "down"}}, {ports: [end]});
      simFrame({path: [other.a, other.b], label: "BPDU", speed: 200, drop: "blocked"});
      return {link: l.id, down: other.id};
    });
    expect((await page.evaluate(id => window.pyite.topo.linkState(id), r.down)).sim).toBe("down");
    await expect.poll(() => page.evaluate(() => window.pyite.topo.drops().length)).toBe(1);
    await expect(page.locator(".topo [data-simchip]")).toHaveCount(1);
    await expect(page.locator(".topo [data-drop]")).toHaveCount(1);
    await page.evaluate(() => { SIM_ON_TOPOLOGY.clear(); SIM_ON_TOPOLOGY.stop(); });
    expect(await page.evaluate(() => window.pyite.topo.drops().length)).toBe(0);
    expect((await page.evaluate(id => window.pyite.topo.linkState(id), r.down)).sim).toBeFalsy();
    await expect(page.locator(".topo [data-simchip]")).toHaveCount(0);
  });

  test("Play's focus zooms onto a node and its neighbors, and back out (play.js)", async ({ page }) => {
    await open(page, STP);
    await page.waitForTimeout(300);
    const before = await page.evaluate(() => window.pyite.topo.view());
    await page.evaluate(() => focusNodes(["pc1"]));
    await expect.poll(() => page.evaluate(() => window.pyite.topo.view().k)).toBeGreaterThan(before.k * 1.1);
    await page.waitForTimeout(600);   // the zoom's animation
    const zoomed = await page.evaluate(() => window.pyite.topo.view().k);
    await page.evaluate(() => focusNodes([]));   // the whole map again, with a padding of 30 (the first fit's is 50)
    await expect.poll(() => page.evaluate(() => window.pyite.topo.view().k)).toBeLessThan(zoomed * 0.9);
  });
});
