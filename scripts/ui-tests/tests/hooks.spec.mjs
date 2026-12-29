// The hook API an embedding page uses (labctl/ui/hooks.js, ADR-0012; VS Code's embed.js): what it registers
// changes the page, what app.js answers is the page's real state. Without hooks the page is as the other specs see it.
import { test, expect, STP } from "./fixtures.mjs";

test("a host's hooks: its layout, its terminals, where panels open, the lab's state", async ({ page }) => {
  await page.goto("/");
  await page.waitForFunction(() => window.pyite && window.pyite.hooks && window.pyite.hooks.version === 1);
  await page.evaluate(() => {
    const H = window.pyite.hooks;
    window.seen = {terms: [], placed: [], states: []};
    H.layoutPreset("mapOnly", dv => dv.addPanel({id: "topology", component: "topology", title: "Topology"}));
    H.chooseLayout(l => l.type !== "reading" ? "mapOnly" : null);
    H.onTerminal((node, mode, text) => window.seen.terms.push([node, mode, text]));
    H.onNodeOpen((id, view) => view === "__shell" ? "shell" : "cli");
    H.placePanel((req, open) => { window.seen.placed.push(req.id); return open(); });
    H.labState.subscribe(s => window.seen.states.push(s));
  });
  await page.evaluate(id => { location.hash = id; }, STP);
  await page.evaluate(id => window.pyite.topo.ready(id), STP);
  const H = "window.pyite.hooks";
  expect(await page.evaluate(`${H}.panels.list()`)).toEqual(["topology"]);   // the host's preset, not Learn
  expect((await page.evaluate(`${H}.topology.links()`)).length).toBeGreaterThan(0);
  await expect.poll(() => page.evaluate(`${H}.labState.get().state.text`)).toBe("stopped");
  const s = await page.evaluate(() => window.seen.states.at(-1));
  expect(s.id).toBe(STP);
  expect(s.buttons.start).toEqual({disabled: false, text: "Start", title: ""});
  expect(s.buttons.stop.disabled).toBe(true);

  // a node clicked on the map: the host's terminal, no node window; a paste then goes to that terminal
  const node = await page.evaluate(() => lab.nodes[0].id);
  await page.evaluate(id => { openNode(id); terms[`${id}:cli`].paste("show version"); }, node);
  expect(await page.evaluate(() => window.seen.terms)).toEqual([[node, "cli", ""], [node, "cli", "show version"]]);
  expect(await page.evaluate(`${H}.panels.list()`)).toEqual(["topology"]);

  // a panel opens through placePanel; the node's own window is still there for the host to open
  await page.evaluate(id => { window.pyite.hooks.panels.open("checks"); window.pyite.hooks.panels.openNode(id, "__flows"); }, node);
  expect(await page.evaluate(() => window.seen.placed)).toEqual(expect.arrayContaining(["checks", `node:${node}`]));
  expect(await page.evaluate(`${H}.panels.list()`)).toEqual(expect.arrayContaining(["topology", "checks", `node:${node}`]));
  // its CLI tab is the host's terminal too
  await page.locator(".nodepanel .views button[data-v='__cli']").click();
  expect((await page.evaluate(() => window.seen.terms)).at(-1)).toEqual([node, "cli", ""]);
});
