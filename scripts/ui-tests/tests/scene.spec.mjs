// Scene cards (ICD §6.1 "Scenes", scene.js): pictures that aren't a network, stepped one caption at a
// time like every show card. The fixture (scene-fixture.md) stands in for a reading lesson's workbook.
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const FIXTURE = readFileSync(new URL("./scene-fixture.md", import.meta.url), "utf8");
const HOST = "ospf-reading-lsas-lsdb-and-spf";

async function open(page) {
  await page.route(new RegExp(`/api/labs/${HOST}$`), async r => { const j = await (await r.fetch()).json(); j.readme = FIXTURE; await r.fulfill({ json: j }); });
  await page.goto(`/#${HOST}`);
  await expect(page.locator(".panel.md .scenecard[data-show]")).toHaveCount(13);
}
const cardOf = (page, title) => page.locator(".panel.md .scenecard").filter({ has: page.locator(".t", { hasText: title }) });
// start the card, pause it, and go to step k by hand
async function stepTo(card, k) {
  await card.locator('[data-mode="sim"]').click();
  await card.locator('[data-sim="play"]').click();
  await expect(card.locator(".simpos")).toHaveText(/^step 1 of/);
  for (let i = 1; i < k; i++) await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".simpos")).toHaveText(new RegExp(`^step ${k} of`));
}

test("every scene type draws at rest, needs no topology panel, and says what it simplifies", async ({ page }) => {
  await open(page);
  for (const t of ["lanes", "tree", "table", "ladder", "terminal"]) await expect(page.locator(`.panel.md .scenecard .scenepart[data-type="${t}"]`).first()).toBeVisible();
  const lanes = cardOf(page, "One run of site.yml, task by task");
  await expect(lanes.locator(".stagenote")).toContainText("Simplified:");
  await expect(lanes.locator(".sc-cell")).toHaveCount(10);
  await expect(lanes.locator(".sc-cell.ok, .sc-cell.warn, .sc-cell.bad")).toHaveCount(0);   // at rest: nothing has run
  await stepTo(lanes, 1);
  await expect(page.locator(".dv-tab", { hasText: "Topology" })).toHaveCount(0);
  await expect(lanes.locator(".sc-now")).toHaveCount(1);
  await expect(lanes.locator(".sc-cell.ok")).toHaveCount(2);
  await lanes.locator('[data-sim="next"]').click(); await lanes.locator('[data-sim="next"]').click(); await lanes.locator('[data-sim="next"]').click();
  await expect(lanes.locator('.sc-cell.bad[data-item="srv2.hello"]')).toContainText("failed");
  await expect(lanes.locator(".simcap")).toContainText("srv2 leaves the play");
  await lanes.locator('[data-mode="stop"]').click();
  await expect(lanes.locator(".simsteps")).toBeHidden();
  await expect(lanes.locator(".sc-cell.ok, .sc-cell.warn, .sc-cell.bad, .sc-now")).toHaveCount(0);   // back at rest
});

test("a Git graph adds commits and moves its branch and HEAD chips; going back rebuilds the state", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "Pull request #1 is merged");
  await expect(card.locator(".sc-commit")).toHaveCount(2);
  await stepTo(card, 4);
  await expect(card.locator(".sc-commit")).toHaveCount(5);
  await expect(card.locator(".sc-edge")).toHaveCount(5);   // four first parents and the merge's second
  await expect(card.locator(".sc-pin", { hasText: "main" })).toHaveCount(1);
  const x = async (sel) => (await card.locator(sel).boundingBox()).x;
  expect(Math.abs(await x('.sc-pin:has-text("main")') - await x('.sc-commit[data-item="51ce9aa"] circle'))).toBeLessThan(30);
  await card.locator('[data-sim="prev"]').click();
  await expect(card.locator(".sc-commit")).toHaveCount(4);
});

test("a table scene draws its tables as the picture, tones cells, and draws arrows between related rows", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "Interfaces and the devices they belong to");
  await expect(card.locator(".sc-ref")).toHaveCount(1);
  await stepTo(card, 3);
  await expect(card.locator(".sc-ref")).toHaveCount(3);
  await expect(card.locator(".simtab")).toHaveCount(0);   // the tables are the picture, not repeated under the caption
  await expect(card.locator('.sc-tab[data-table="dcim.interfaces"] .sc-tr[data-row="r2-eth2"] .sc-td.bad')).toContainText("9000");
  await expect(card.locator('.sc-tab[data-table="dcim.devices"] .sc-tr[data-row="r2"] .sc-td.ok')).toContainText("active");
  await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".sc-tr.gone")).toContainText("r1-eth1");
  await expect(card.locator(".sc-ref")).toHaveCount(2);
});

test("a ladder keeps earlier messages in grey, plays the current one, and shows a dropped one", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "Two REST calls to NetBox");
  await stepTo(card, 1);
  await expect(card.locator(".pdu, .pdutab, .pdus").first()).toBeVisible();   // the step's header table (pdu.js)
  await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".sc-msg")).toHaveCount(4, { timeout: 10_000 });
  await expect(card.locator(".sc-msg.cur")).toHaveCount(3);
  await card.locator('[data-sim="next"]').click(); await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".sc-msg")).toHaveCount(6, { timeout: 10_000 });
  await expect(card.locator(".sc-msg.cur.drop .sc-why")).toHaveText("timeout");
  await expect(card.locator(".sc-chip")).toContainText("status → active");
});

test("a terminal shows each command and its output, highlights what matters, and greys earlier steps", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "A branch and a commit");
  await stepTo(card, 2);
  await expect(card.locator(".sc-term .old.cmd")).toContainText("git switch -c add-r3-peer");
  await expect(card.locator(".sc-term .cur.cmd")).toContainText('git commit -am "Peer r1 with r3"');
  await expect(card.locator(".sc-term mark.sc-hl.ok")).toHaveText("c9d0e12");
  await expect(card.locator(".sc-term .old mark")).toHaveCount(0);
  // a step with only hl: moves the highlight on the same output and prints nothing again (#1363)
  await card.locator('[data-sim="next"]').click();
  await expect(card.locator(".simpos")).toHaveText(/^step 3 of/);
  await expect(card.locator(".sc-term .cur.cmd")).toHaveCount(1);
  await expect(card.locator(".sc-term")).toContainText("3 insertions(+)");
  await expect(card.locator(".sc-term mark.sc-hl")).toHaveCount(1);
  await expect(card.locator(".sc-term mark.sc-hl.info")).toHaveText("3 insertions(+)");
  expect((await card.locator(".sc-term pre").innerText()).split("c9d0e12").length).toBe(2);
});

test("a pair steps a terminal and its grid together", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "ansible-playbook site.yml, and the grid");
  await stepTo(card, 2);
  await expect(card.locator(".sc-term mark.sc-hl.bad")).toHaveText("fatal: [srv2]: FAILED!");
  await expect(card.locator('.sc-cell.bad[data-item="srv2.key"]')).toContainText("failed");
});

test("two terminals sit side by side, and each step's run goes to the terminal it names", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "The same route on two routers");
  await expect(card.locator(".sc-term")).toHaveCount(2);
  await stepTo(card, 2);
  const [srl, frr] = [card.locator('.scenepart[data-part="0"]'), card.locator('.scenepart[data-part="1"]')];
  await expect(srl.locator(".sc-termbar")).toHaveText("admin@r1 (SR Linux)");
  await expect(srl.locator("pre")).toContainText("ospfv2");
  await expect(srl.locator("pre")).not.toContainText("via eth1");
  await expect(frr.locator("mark.sc-hl.ok")).toHaveText("10.1.2.2");
  await expect(srl.locator("mark.sc-hl")).toHaveCount(0);   // srl has no run in step 2: nothing of its own is current
});

test("a ladder message can carry a time and land late, crossing the one sent after it", async ({ page }) => {
  await open(page);
  const card = cardOf(page, "A CANCEL crosses the 200 OK");
  await stepTo(card, 3);
  await expect(card.locator(".sc-time")).toHaveCount(5);
  await expect(card.locator(".sc-time").first()).toHaveText("0 ms");
  const ys = async row => card.locator(`.sc-msg[data-row="${row}"] line`).evaluate(l => [+l.getAttribute("y1"), +l.getAttribute("y2")]);
  const [cancel, ok, after] = [await ys(2), await ys(3), await ys(4)];
  expect(cancel[1]).toBeGreaterThan(cancel[0]);           // CANCEL slopes down two rows
  expect(ok[0]).toBeGreaterThan(cancel[0]);               // 200 OK leaves while CANCEL is on its way ...
  expect(ok[0]).toBeLessThan(cancel[1]);
  expect(Math.abs(ok[1] - cancel[1])).toBeLessThan(4);    // ... and both land on the same row
  expect(after[0]).toBeGreaterThan(cancel[1]);            // nothing leaves from the row where they land
});

test("Open large shows a scene card in its own window, the steps beside it", async ({ page, context }) => {
  await open(page);
  await context.route(new RegExp(`/api/labs/${HOST}$`), async r => { const j = await (await r.fetch()).json(); j.readme = FIXTURE; await r.fulfill({ json: j }); });
  const card = cardOf(page, "Interfaces and the devices they belong to");
  const [win] = await Promise.all([context.waitForEvent("page"), card.locator(".stagebig").click()]);
  await expect(win.locator(".scenecard .t")).toContainText("Interfaces and the devices they belong to");
  await expect(win.locator(".scenecard .sc-ref").first()).toBeVisible();
  await expect(win.locator(".scenecard .simpos")).toHaveText(/step \d of 4/);
  await win.close();
});

test("a scene card with an error says so instead of drawing", async ({ page }) => {
  const broken = FIXTURE.replace("type: ladder", "type: swimlane");
  await page.route(new RegExp(`/api/labs/${HOST}$`), async r => { const j = await (await r.fetch()).json(); j.readme = broken; await r.fulfill({ json: j }); });
  await page.goto(`/#${HOST}`);
  await expect(page.locator(".panel.md .scenecard.err")).toContainText("scene type 'swimlane' is not one of");
});
