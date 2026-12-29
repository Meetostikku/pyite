// The lab builder: write a topology, save it into your own pack, and find it in the lab list; draw one on the
// canvas. The canvas is the map's SVG renderer (topo-svg.js) and answers the test surface (window.pyite.topo,
// builder.js).
import { test, expect, STP } from "./fixtures.mjs";

async function open(page, hash = "") {
  await page.addInitScript(() => localStorage.removeItem("nf-builder-draft"));
  await page.goto(`/builder.html${hash}`);
  await expect(page.locator(".yaml textarea")).toBeVisible();
  return page.evaluate(() => window.pyite.topo.ready());
}
// a point on the canvas, from its top left corner (clear of the palette)
async function spot(page, x, y) {
  const b = await page.locator(".topo .cy").boundingBox();
  return {x: b.x + x, y: b.y + y};
}
const at = (page, id) => page.evaluate(i => window.pyite.topo.clientPos(i), id);
const model = page => page.evaluate(() => JSON.parse(JSON.stringify(model.topology)));

test.describe("the builder's canvas", () => {
  test("build a two-router lab from YAML and open it", async ({ page }) => {
    const r = await open(page);
    expect(r.renderer).toBe("svg");
    const id = "ui-test-pair";
    const yaml = page.locator(".yaml textarea");
    await yaml.fill([
      `id: ${id}`, "title: UI test pair", "module: 90-my-labs",
      "topology:", "  nodes:", "    r1: {kind: frr}", "    r2: {kind: frr}",
      "  links:", "    - r1:eth1 -- r2:eth1", ""].join("\n"));
    await expect(page.locator(".yaml .bar")).toContainText("parsed");
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes().length)).toBe(2);
    expect(await page.evaluate(() => window.pyite.topo.links())).toEqual(["l0"]);
    await expect(page.locator('.topo [data-node="r1"]')).toHaveCount(1);
    await expect(page.locator('.topo [data-link="l0"]')).toHaveCount(1);
    await page.locator("#btnSave").click();
    await expect(page.locator("#banner")).toContainText("Saved to");
    await page.locator("#banner a", { hasText: "Open in the workspace" }).click();
    // the first load after a save rescans the course, which is slow on a cold server
    await expect(page.locator("#labTitle")).toHaveText("UI test pair", { timeout: process.env.CI ? 60_000 : 25_000 });
    await page.waitForFunction(() => window.pyite.topo.nodes().length === 2);   // the workspace's map now
    expect(await page.evaluate(() => window.pyite.topo.renderer)).toBe("svg");
  });

  test("place nodes from the palette, connect them, select, move and delete", async ({ page }) => {
    await open(page);
    expect(await page.evaluate(() => window.pyite.topo.nodes())).toEqual([]);
    // a palette tool stays on: each click on the canvas places one, where it was clicked
    await page.locator('.palette button[data-kind="frr"]').click();
    await expect(page.locator(".cvhint")).toContainText("Click the canvas to place FRR nodes");
    for (const [x, y] of [[300, 200], [520, 200]]) { const p = await spot(page, x, y); await page.mouse.click(p.x, p.y); }
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes())).toEqual(["r1", "r2"]);
    const m = await model(page);
    expect(m.nodes.r1).toEqual({kind: "frr", pos: [300, 200]});   // the view starts unzoomed, at the origin
    expect(m.nodes.r2.pos).toEqual([520, 200]);
    await page.keyboard.press("Escape");
    await expect(page.locator(".palette button.tool.on")).toHaveCount(0);

    // L, then two nodes: a link, selected
    await page.keyboard.press("l");
    await expect(page.locator(".cvhint")).toHaveText("Link: click the first node");
    let p = await at(page, "r1"); await page.mouse.click(p.x, p.y);
    await expect(page.locator(".cvhint")).toHaveText("Link from r1: click the other end");
    p = await at(page, "r2"); await page.mouse.click(p.x, p.y);
    await expect.poll(() => page.evaluate(() => window.pyite.topo.links())).toEqual(["l0"]);
    expect((await model(page)).links).toEqual(["r1:eth1 -- r2:eth1"]);
    await expect(page.locator(".props h3")).toHaveText("Link r1 ⟷ r2");
    await page.keyboard.press("l");   // the link tool off again

    // a click on a node selects it; on empty space, nothing; on a link, the link
    p = await at(page, "r2"); await page.mouse.click(p.x, p.y);
    await expect(page.locator(".props h3")).toHaveText("Node r2");
    expect(await page.evaluate(() => window.pyite.topo.selected())).toEqual({node: "r2"});
    await page.waitForTimeout(600);   // two clicks close together are a double-click, which adds a node
    p = await spot(page, 420, 420); await page.mouse.click(p.x, p.y);
    await expect(page.locator(".props h3")).toHaveText("Lab");
    p = await at(page, "l0"); await page.mouse.click(p.x, p.y);
    await expect(page.locator(".props h3")).toHaveText("Link r1 ⟷ r2");

    // dragging a node moves it, and the model keeps where it was dropped
    const k = (await page.evaluate(() => window.pyite.topo.view())).k;
    p = await at(page, "r1");
    await page.mouse.move(p.x, p.y); await page.mouse.down();
    await page.mouse.move(p.x + 40, p.y + 30, {steps: 5}); await page.mouse.move(p.x + 80, p.y + 60, {steps: 5});
    await page.mouse.up();
    await expect.poll(async () => (await model(page)).nodes.r1.pos[0]).toBeGreaterThan(300 + 70 / k);
    const moved = await page.evaluate(() => window.pyite.topo.pos("r1")), kept = (await model(page)).nodes.r1.pos;
    expect(Math.abs(moved.x - (300 + 80 / k))).toBeLessThan(3); expect(Math.abs(moved.y - (200 + 60 / k))).toBeLessThan(3);
    expect(kept).toEqual([Math.round(moved.x), Math.round(moved.y)]);
    await expect(page.locator(".yaml textarea")).toHaveValue(new RegExp(`pos: \\[${kept[0]}, ${kept[1]}\\]`));

    // a double-click on empty space adds a node of the last kind
    await page.waitForTimeout(600);
    p = await spot(page, 420, 380); await page.mouse.dblclick(p.x, p.y);
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes())).toEqual(["r1", "r2", "r3"]);

    // Delete removes the selected node and its links
    p = await at(page, "r1"); await page.mouse.click(p.x, p.y);
    await expect(page.locator(".props h3")).toHaveText("Node r1");
    await page.keyboard.press("Delete");
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes())).toEqual(["r2", "r3"]);
    expect(await page.evaluate(() => window.pyite.topo.links())).toEqual([]);
    expect((await model(page)).links).toEqual([]);
  });

  test("drag a kind from the palette onto the canvas; rename it; Arrange and Fit", async ({ page }) => {
    await open(page);
    const target = page.locator(".topo .cy");
    await page.locator('.palette button[data-kind="host"]').dragTo(target, {targetPosition: {x: 400, y: 300}});
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes())).toEqual(["h1"]);
    expect((await model(page)).nodes.h1).toEqual({kind: "host", pos: [400, 300]});
    await page.locator('.palette button[data-kind="frr"]').dragTo(target, {targetPosition: {x: 600, y: 300}});
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes())).toEqual(["h1", "r1"]);
    // the Properties panel renames the selected node (the new one), and the canvas follows
    await page.locator(".props .nm").fill("edge1");
    await page.locator(".props .nm").press("Enter");
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes())).toEqual(["h1", "edge1"]);
    await expect.poll(() => page.evaluate(() => window.pyite.topo.label("edge1"))).toBe("edge1");
    // Arrange lays the nodes out again, inside the canvas; the model keeps the new places
    await page.locator('[data-act="layout"]').click();
    const box = await target.boundingBox();
    for (const id of ["h1", "edge1"]) {
      const c = await at(page, id);
      expect(c.x).toBeGreaterThan(box.x); expect(c.x).toBeLessThan(box.x + box.width);
      expect(c.y).toBeGreaterThan(box.y); expect(c.y).toBeLessThan(box.y + box.height);
      const pos = await page.evaluate(i => window.pyite.topo.pos(i), id);
      expect((await model(page)).nodes[id].pos).toEqual([Math.round(pos.x) || 0, Math.round(pos.y) || 0]);   // JSON has no -0
    }
    // Fit zooms back onto the nodes after the view moved away
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
    await page.mouse.wheel(0, 600);
    const zoomedOut = (await page.evaluate(() => window.pyite.topo.view())).k;
    await page.locator('[data-act="fit"]').click();
    await expect.poll(async () => (await page.evaluate(() => window.pyite.topo.view())).k).toBeGreaterThan(zoomedOut);
  });

  test("a click on an IPAM row lights its hosts and their link on the canvas", async ({ page }) => {
    await open(page);
    await page.locator(".yaml textarea").fill(["id: ui-test-ipam", "topology:", "  nodes:", "    r1: {kind: frr, pos: [200, 200]}",
      "    r2: {kind: frr, pos: [420, 200]}", "    r3: {kind: frr, pos: [420, 380]}", "  links:", "    - r1:eth1 -- r2:eth1", "    - r2:eth2 -- r3:eth1", ""].join("\n"));
    await expect.poll(() => page.evaluate(() => window.pyite.topo.links().length)).toBe(2);
    const row = page.locator("table.ipam tr[data-i]").filter({ hasText: "r1 eth1" });
    await row.click();
    // r1, r2 and the link between them in green (--ok); r3 and the other link as they were
    const lit = () => page.evaluate(() => {
      const ok = getComputedStyle(document.documentElement).getPropertyValue("--ok").trim();
      return [...document.querySelectorAll(".topo [data-node] > :is(rect, ellipse)")].filter(e => e.getAttribute("stroke") === ok).map(e => e.parentNode.dataset.node)
        .concat([...document.querySelectorAll(".topo [data-link] line:not(.ts-hit)")].filter(e => e.getAttribute("stroke") === ok).map(e => e.parentNode.dataset.link)).sort();
    });
    await expect.poll(lit).toEqual(["l0", "r1", "r2"]);
  });

  test("a curriculum lab opens as a copy, drawn where its lab.yaml puts the nodes, fitted", async ({ page }) => {
    const r = await open(page, `#${STP}`);
    await expect(page.locator("#banner")).toContainText("Copy of a curriculum lab");
    await expect.poll(() => page.evaluate(() => window.pyite.topo.nodes().length)).toBeGreaterThan(2);
    expect(r.renderer).toBe("svg");
    const m = await model(page);
    expect((await page.evaluate(() => window.pyite.topo.nodes())).sort()).toEqual(Object.keys(m.nodes).sort());
    expect((await page.evaluate(() => window.pyite.topo.links())).length).toBe(m.links.length);
    // every node is inside the canvas, and the zoom is at most 1.3
    await page.waitForTimeout(300);
    const box = await page.locator(".topo .cy").boundingBox();
    for (const id of Object.keys(m.nodes)) {
      const c = await at(page, id);
      expect(c.x).toBeGreaterThan(box.x); expect(c.x).toBeLessThan(box.x + box.width);
      expect(c.y).toBeGreaterThan(box.y); expect(c.y).toBeLessThan(box.y + box.height);
    }
    expect((await page.evaluate(() => window.pyite.topo.view())).k).toBeLessThanOrEqual(1.3 + 1e-9);
  });
});
