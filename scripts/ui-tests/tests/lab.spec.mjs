// A lab page: workbook, topology, its legend and hover notes, the Layers menu, layouts and panels.
import { test, expect, STP, openLab } from "./fixtures.mjs";

test("a stopped lab: state, buttons and the default Learn layout", async ({ page }) => {
  await openLab(page, STP);
  await expect(page.locator("#state")).toHaveText("stopped");
  await expect(page.locator("#btnStart")).toBeEnabled();
  await expect(page.locator("#btnStop")).toBeDisabled();
  await expect(page).toHaveTitle("Electing the root bridge · PYITE");
  for (const tab of ["Workbook", "Topology", "Tests", "Checks", "Flows"])
    await expect(page.locator(".dv-tab", { hasText: tab }).first()).toBeVisible();
});

test("the workbook renders, with paste buttons and glossary notes", async ({ page }) => {
  await openLab(page, STP);
  const wb = page.locator(".panel.md").first();
  await expect(wb.locator("h1")).toHaveText("Electing the root bridge");
  await expect(wb.locator("table").first()).toBeVisible();
  await expect(wb.getByRole("button", { name: /paste/ }).first()).toBeVisible();
  const term = wb.locator("abbr.gl").first();
  await term.hover();
  await expect(page.locator(".gl-tip")).toBeVisible();
  await expect(page.locator(".gl-tip .gl-head")).toContainText(await term.textContent());
});

test("a term with two meanings: the lab's module picks one, else the tip lists both (ICD §6.4)", async ({ page }) => {
  // switching isn't a hint for either CE: the tip lists Customer Edge and Congestion Experienced
  await openLab(page, STP);
  await page.evaluate(() => {
    const p = document.createElement("p"); p.id = "gl-two"; p.textContent = "A CE mark.";
    document.querySelector(".panel.md").appendChild(p); glossarize(p);
  });
  await page.locator("#gl-two abbr.gl").hover();
  const tip = page.locator(".gl-tip");
  await expect(tip.locator(".gl-head")).toContainText("CE · 2 meanings");
  await expect(tip.locator(".gl-mean")).toHaveCount(2);
  await expect(tip.locator(".gl-mean").nth(0)).toContainText("Customer Edge");
  await expect(tip.locator(".gl-mean").nth(1)).toContainText("Congestion Experienced");
  // an MPLS VPN lab: Customer Edge, and a line naming the other meaning
  await openLab(page, "mpls-l3vpn-vrf-pe-ce");
  // hover again until the tip reads the new lab: one hover right after the switch can still see the old one (#859)
  await expect(async () => {
    await page.mouse.move(0, 0);
    await page.locator(".panel.md abbr.gl[data-term='CE']").first().hover();
    await expect(tip.locator(".gl-head")).toContainText("CE · Customer Edge", {timeout: 1000});
  }).toPass();
  await expect(tip).toContainText("CE also means: Congestion Experienced");
  await expect(tip.locator(".gl-mean")).toHaveCount(0);
});

test("the topology draws every node of the lab", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${STP}`)).json();
  await openLab(page, STP);
  const ids = await page.evaluate(() => cy.nodes(":not(.pkt):not(.peerchip)").map(n => n.id()).sort());
  expect(ids).toEqual(lab.nodes.map(n => n.id).sort());
});

test("a node's caption names it once (#342)", async ({ page }) => {
  // basics-ethernet-arp: pc1's label is "pc1", pc3's "pc3 · new", r1's "r1 · gateway"
  await openLab(page, "basics-ethernet-arp");
  const cap = await page.evaluate(() => Object.fromEntries(["pc1", "pc3", "r1"].map(id => [id, cy.getElementById(id).data("label")])));
  expect(cap).toEqual({ pc1: "pc1", pc3: "pc3\nnew", r1: "r1\ngateway" });
});

test("node labels sit on the side away from their links", async ({ page }) => {
  await openLab(page, STP);
  // sw1 tops the triangle (links go down-left and down-right), so its label goes above it;
  // the PCs hang below their switches, so theirs stay below
  const side = await page.evaluate(() => Object.fromEntries(cy.nodes(":not(.pkt):not(.peerchip)").map(n =>
    [n.id(), ["top", "right", "left"].find(s => n.hasClass("lbl-" + s)) || "bottom"])));
  expect(side.sw1).toBe("top");
  expect(side.pc1).toBe("bottom");
  expect(side.pc2).toBe("bottom");
  expect(["left", "right"]).toContain(side.sw2);
  expect(["left", "right"]).toContain(side.sw3);
});

test("the legend starts folded, opens within a third of the diagram, and folds back from ✕ or the Layers menu", async ({ page }) => {
  await openLab(page, STP);
  const legend = page.locator(".float.legend");
  await expect(legend.locator(".lopen")).toBeVisible();   // folded by default (Gitea #24)
  await legend.locator(".lopen").click();
  await expect(legend.locator(".lx")).toBeVisible();
  const [lb, tb] = [await legend.boundingBox(), await page.locator(".topo").first().boundingBox()];
  expect(lb.height, "the open legend leaves most of the diagram free").toBeLessThanOrEqual(tb.height * 0.36);
  await legend.locator(".lx").click();
  await expect(legend.locator(".lopen")).toBeVisible();
  await legend.locator(".lopen").click();
  await expect(legend.locator(".lx")).toBeVisible();
  await page.locator(".layersBtn").click();
  const box = page.locator('.menu.layers input[data-k="legend"]');
  await expect(box).toBeChecked();
  await box.uncheck();
  await expect(legend).toHaveClass(/folded/);          // off leaves a small "ⓘ Legend" button
  await expect(legend.locator(".lx")).toHaveCount(0);
  await box.check();
  await expect(legend.locator(".lx")).toBeVisible();
});

test("hovering a node explains it without covering it", async ({ page }) => {
  await openLab(page, STP);
  const tip = page.locator(".cytip");
  let pos;
  // Any viewport change (the map still fitting itself after load) hides the note, so hover afresh
  // until it stays: move off the map, read sw2's position again, move onto it (#829).
  await expect(async () => {
    await page.mouse.move(1, 1);
    pos = await page.evaluate(() => { const n = cy.getElementById("sw2"), p = n.renderedPosition(),
      r = cy.container().getBoundingClientRect(); return { x: r.left + p.x, y: r.top + p.y }; });
    await page.mouse.move(pos.x, pos.y);
    await expect(tip).toBeVisible({ timeout: 1500 });
  }).toPass({ timeout: 20000 });
  await expect(tip).toContainText("sw2");
  const b = await tip.boundingBox();
  const inside = pos.x >= b.x && pos.x <= b.x + b.width && pos.y >= b.y && pos.y <= b.y + b.height;
  expect(inside, "the hover note sits on top of the node it describes").toBe(false);
});

test("Layout presets and the Panels menu", async ({ page }) => {
  await openLab(page, STP);
  await page.locator("#btnLayout").click();
  await page.locator("#ctxmenu .item", { hasText: "Focus" }).click();
  await expect(page.locator(".dv-tab", { hasText: "Tests" })).toHaveCount(0);
  await expect(page.locator(".dv-tab", { hasText: "Topology" })).toHaveCount(1);
  await page.locator("#btnPanels").click();
  await page.locator("#ctxmenu .item", { hasText: "IPAM" }).click();
  await expect(page.locator(".dv-tab", { hasText: "IPAM" })).toBeVisible();
  // the layout is remembered per lab
  await page.reload();
  await expect(page.locator(".dv-tab", { hasText: "IPAM" })).toBeVisible();
  await page.locator("#btnLayout").click();
  await page.locator("#ctxmenu .item", { hasText: "Reset to default" }).click();
  await expect(page.locator(".dv-tab", { hasText: "Tests" })).toBeVisible();
  await expect(page.locator(".dv-tab", { hasText: "IPAM" })).toHaveCount(0);
});

test("Tests and Checks panels list the lab's scenarios and checks", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${STP}`)).json();
  await openLab(page, STP);
  await page.locator(".dv-tab", { hasText: "Tests" }).first().click();
  await expect(page.getByText(lab.tests[0].name, { exact: false }).first()).toBeVisible();
  await page.locator(".dv-tab", { hasText: "Checks" }).first().click();
  await expect(page.getByText(lab.checks[0].name, { exact: false }).first()).toBeVisible();
});

test("the Labs menu shows each lab's kind as an icon (#300)", async ({ page }) => {
  await openLab(page, STP);
  await page.locator("#btnLabs").click();
  const kinds = page.locator("#drawer .lk");
  await expect(kinds.first()).toBeVisible();
  const labels = await kinds.evaluateAll(els => [...new Set(els.map(e => e.getAttribute("aria-label")))]);
  for (const l of labels) expect(["Reading lesson", "Hands-on lab", "Troubleshooting lab", "Big lab"]).toContain(l);
});

test("a troubleshooting lab offers neither the lab builder nor an export: its lab.yaml can hold the faults (#297)", async ({ page }) => {
  await page.goto("/#tshoot-mtu-blackholes");
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  await page.locator("#btnPanels").click();
  await expect(page.locator("#ctxmenu .item", { hasText: "Workbook" })).toBeVisible();
  await expect(page.locator("#ctxmenu .item", { hasText: "Edit in lab builder" })).toHaveCount(0);
  await expect(page.locator("#ctxmenu .item", { hasText: "Export this" })).toHaveCount(0);
  await page.keyboard.press("Escape");
  await page.goto(`/#${STP}`);
  // a hash change: the page stays, so wait for the STP lab itself before its Panels menu (#343)
  await expect(page.locator("#labTitle")).toContainText("Electing the root bridge");
  await expect(page.locator("#state")).not.toHaveText("loading…");
  await page.locator("#btnPanels").click();
  await expect(page.locator("#ctxmenu .item", { hasText: "Edit in lab builder" })).toHaveCount(1);
  await expect(page.locator("#ctxmenu .item", { hasText: "Export this" })).toHaveCount(1);
});

test("BGP still converging: a muted note beside the running state, gone once BGP is up (Q82)", async ({ page }) => {
  const id = "inet-ddos-rtbh";
  const base = { ...(await (await page.request.get(`/api/labs/${id}`)).json()), running: true, topo_up: true };
  let wait = { state: "converging", up: 1, total: 4, since: 12, text: "BGP still converging (1/4 sessions up)" };
  await page.route(new RegExp(`/api/labs/${id}$`), r => r.fulfill({ json: { ...base, bgp_wait: wait } }));
  await openLab(page, id);
  await expect(page.locator("#state")).toHaveText("running");
  const note = page.locator("#bgpWait");
  await expect(note).toBeVisible();
  await expect(note).toHaveText("BGP converging · 1/4 up");
  await expect(note).toHaveAttribute("title", /^BGP still converging \(1\/4 sessions up\)\. .*routes and pings may fail/);
  wait = null;   // every session Established: the server sends no bgp_wait, and the note goes (polled every 3 s)
  await expect(note).toBeHidden({ timeout: 8000 });
});

test("a failed node setup script: an amber pill, and a dialog with its last lines and Reset (#1948)", async ({ page }) => {
  const id = "inet-ddos-rtbh";
  const base = { ...(await (await page.request.get(`/api/labs/${id}`)).json()), running: true, topo_up: true };
  // the server sends only the nodes whose setup failed: a node that succeeded has nothing stored, so nothing shows
  let failed = { edge: { command: "bash /pyite-init.sh", rc: 1, tail: ["gitea: waiting for the API", "gave up after 120 s"] } };
  await page.route(new RegExp(`/api/labs/${id}$`), r => r.fulfill({ json: { ...base, setup_failed: failed } }));
  await openLab(page, id);
  const pill = page.locator("#setupFail");
  await expect(pill).toBeVisible();
  await expect(pill).toHaveText("⚠ setup failed on edge");
  await expect(pill).toHaveCSS("color", await page.evaluate(() => {
    const e = document.createElement("span"); e.style.color = "var(--warn)"; document.body.appendChild(e);
    const c = getComputedStyle(e).color; e.remove(); return c; }));
  await pill.click();
  const dlg = page.getByRole("dialog", { name: "Setup failed" });
  await expect(dlg).toContainText("The setup script of node edge stopped with exit code 1");
  await expect(dlg.locator("pre.setuptail")).toHaveText("gitea: waiting for the API\ngave up after 120 s");
  await expect(dlg).toContainText("Try Reset");
  await expect(dlg).not.toContainText("mail");   // mail's setup succeeded: none of its output exists to show
  await dlg.getByRole("button", { name: "OK" }).click();
  await expect(dlg).toBeHidden();
  failed = {};   // a good start (or a stop): the server sends no failed node, and the pill goes (polled every 10 s)
  await expect(pill).toBeHidden({ timeout: 15000 });
});

test("no setup pill on a lab whose setup succeeded", async ({ page }) => {
  await openLab(page, STP);
  await expect(page.locator("#setupFail")).toBeHidden();
});

test("no BGP note on a stopped lab", async ({ page }) => {
  await openLab(page, STP);
  await expect(page.locator("#state")).toHaveText("stopped");
  await expect(page.locator("#bgpWait")).toBeHidden();
});
