// Play's video replay (ICD §6.5 "Video replay"; labctl/ui/play.js REPLAY): with ?video=1&replay=1 the
// recorder (scripts/dev/record-lab.mjs --replay) plays a lab with no lab running, from the outputs one
// real run saved. The test server runs no containers, so these outputs are this test's own fixtures.
import { test, expect } from "./fixtures.mjs";

const LAB = "ospf-adjacencies-dr-bdr";

// Play's steps and what each needs from a lab, as the recorder reads them
async function needs(page) {
  await page.goto(`/?video=1#${LAB}`);
  await page.waitForSelector("#btnPlay", { state: "visible" });
  await page.waitForFunction(() => window.pyitePlayNeeds && window.pyitePlayNeeds());
  return page.evaluate(() => window.pyitePlayNeeds());
}
// a saved run with fixture outputs for every step that needs the lab
function saved(steps, { skip = -1 } = {}) {
  const out = {};
  for (const s of steps) {
    if (s.i === skip || !(s.run || s.solve || s.check || s.test)) continue;
    const r = out[s.i] = {};
    if (s.run) r.run = { node: s.run.node, cmd: s.run.cmd, out: s.run.cmd.split("\n").filter(c => c.trim()).map(c => `fixture output of ${c}\nState Full Backup`) };
    if (s.solve) r.solve = { task: s.solve, result: [{ node: "r1", rc: 0, out: "" }] };
    if (s.check) r.check = [{ name: "fixture check", node: "r1", ok: true }];
    if (s.test) r.test = { name: s.test, node: "r1", cmd: "true", out: "fixture test output" };
  }
  return { lab: LAB, captured: "fixture", steps: out };
}
async function play(page, replay) {
  const started = [];
  page.on("request", r => { if (/\/api\/labs\/[^/]+\/(start|reset|solve|check|exec)$/.test(r.url())) started.push(r.url()); });
  await page.addInitScript(([r]) => {
    window.PYITE_REPLAY = r; window.pyiteEvents = [];
    window.addEventListener("pyite-play", e => window.pyiteEvents.push(e.detail));
  }, [replay]);
  await page.goto(`/?video=1&replay=1#${LAB}`);
  await page.waitForSelector("#btnPlay", { state: "visible" });
  await page.click("#btnPlay");
  return started;
}

test("the learner's page has no replay: the recorder's step list is only in video mode", async ({ page }) => {
  await page.goto(`/?replay=1#${LAB}`);
  await page.waitForSelector("#btnPlay", { state: "visible" });
  expect(await page.evaluate(() => typeof window.pyitePlayNeeds)).toBe("undefined");
  expect(await page.evaluate(() => REPLAY)).toBe(false);
});

test("the step list names every step that needs the lab", async ({ page }) => {
  const steps = await needs(page);
  expect(steps.length).toBeGreaterThan(10);
  const runs = steps.filter(s => s.run);
  expect(runs.length).toBeGreaterThan(0);
  for (const s of runs) { expect(s.run.node).toMatch(/^r\d$/); expect(s.run.cmd).toContain("show"); }
  expect(steps.some(s => s.solve === 1)).toBe(true);
  expect(steps.some(s => s.check)).toBe(true);
});

test("a step with no saved run stops replay before it starts, and nothing touches a lab", async ({ page }) => {
  const steps = await needs(page);
  const first = steps.find(s => s.run);
  const started = await play(page, saved(steps, { skip: first.i }));
  await expect(page.locator("#player .pcap")).toContainText(`no saved run for step ${first.i + 1}`);
  expect(await page.evaluate(() => window.pyiteEvents.map(e => e.kind))).toContain("error");
  expect(await page.evaluate(() => window.pyiteEvents.map(e => e.kind))).not.toContain("start");
  expect(started).toEqual([]);
});

test("replay shows the saved output in a terminal, with the highlights, and never starts the lab", async ({ page }) => {
  const steps = await needs(page);
  const run = steps.find(s => s.run);
  const started = await play(page, saved(steps));
  await page.waitForFunction(() => window.pyiteEvents.some(e => e.kind === "start"));
  await page.evaluate(() => document.querySelector("#player .pvoice").click());   // captions only (video mode hides the bar)
  await page.evaluate(n => { const s = document.querySelector("#player .pscrub"); s.value = n; s.dispatchEvent(new Event("input")); }, run.i + 1);
  const term = page.locator("#vmain .vreplay pre");
  const cmd = run.run.cmd.split("\n")[0];
  await expect(term).toContainText(`${run.run.node}# ${cmd}`);
  await expect(term).toContainText(`fixture output of ${cmd}`);
  if ((await page.evaluate(i => playSteps(document.querySelector(".panel.md"))[i].highlight, run.i)).some(h => /Full|Backup/.test(h)))
    await expect(term.locator("mark.rhl").first()).toBeVisible();
  expect(started).toEqual([]);
});

test("replay types each command at the router's own prompt, then the output, with the time since the fix", async ({ page }) => {
  // user, 2026-12-20: dead air while commands ran; the command is typed into a CLI under the narration
  const steps = await needs(page);
  const run = steps.find(s => s.run);
  const r = saved(steps); r.steps[run.i].run.since_solve = 28.1;
  await play(page, r);
  await page.waitForFunction(() => window.pyiteEvents.some(e => e.kind === "start"));
  await page.evaluate(() => document.querySelector("#player .pvoice").click());
  await page.evaluate(n => { const s = document.querySelector("#player .pscrub"); s.value = n; s.dispatchEvent(new Event("input")); }, run.i + 1);
  const cmd = run.run.cmd.split("\n")[0];
  const kind = await page.evaluate(n => lab.nodes.find(x => x.id === n).kind, run.run.node);
  const typed = page.locator("#vmain .vreplay pre b.typed").first();
  await expect(typed).toBeAttached();
  const part = await typed.textContent();   // caught while typing: a beginning of the command
  expect(cmd.startsWith(part) && part.length < cmd.length).toBe(true);
  await expect(page.locator("#vmain .vreplay pre b").first()).toContainText(`${kind === "srl" ? "A:" : ""}${run.run.node}# ${cmd}`);
  await expect(page.locator("#vstage > .vlater")).toHaveText("28 s after the fix");
});
