// The big-lab viewer's video mode (labctl/ui/viewer-video.js, ?video=1): one chapter of the lab's `video:`,
// recorded by scripts/dev/record-lab.mjs --viewer. A capture keeps every answer the lab gave (viewer.js RP);
// replay plays the chapter from them with no lab; a question the capture didn't ask stops the video.
// The test server runs no containers: the "capture" here keeps the stood-in answers. fast=1 skips the reading time.
import { test, expect } from "./fixtures.mjs";

const LAB = "big-the-internet";

async function events(page) {
  await page.exposeBinding("pyiteEv", (_, d) => { page.ev.push(d); });
  page.ev = [];
  await page.addInitScript(() => window.addEventListener("pyite-play", e => window.pyiteEv && window.pyiteEv(e.detail)));
}
const kinds = page => page.ev.map(e => e.kind);

test("video mode: a chapter plays card, hops and watch-for, captured once and replayed with no lab", async ({ page, browser }) => {
  test.setTimeout(90_000);
  const lab = await (await page.request.get(`/api/labs/${LAB}`)).json();
  const ch = lab.video.chapters[4];
  const flow = lab.flows.find(f => f.id === ch.flows[0]);
  // capture: the lab's live answers stood in, every answer kept
  await events(page);
  await page.addInitScript(() => { window.PYITE_CAPTURE = true; });
  await page.route(`**/api/labs/${LAB}/startup`, r => r.fulfill({ json: { running: true, topo_up: true, nodes_up: lab.nodes.map(n => n.id), bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${LAB}/exec`, r => r.fulfill({ json: { rc: 0, out: `output of ${r.request().postDataJSON().cmd}\nRouting entry for 198.18.64.1/32` } }));
  await page.route(`**/api/labs/${LAB}/flows`, r => r.fulfill({ json: [] }));
  await page.route(`**/api/labs/${LAB}/packets*`, r => r.fulfill({ json: [] }));
  await page.goto(`/viewer.html?video=1&fast=1&part=5#${LAB}`);
  await expect(page.locator("#vVideo")).toBeAttached();
  // controls, sidebar and header are hidden; the caption bar is there
  await expect(page.locator("#vControls")).toBeHidden();
  await expect(page.locator("#vSide")).toBeHidden();
  await expect(page.locator(".vw > header")).toBeHidden();
  await page.evaluate(() => window.pyiteVideo.start());
  await expect(page.locator("#vVideo .vcard h1")).toHaveText(flow.title);
  await expect.poll(() => kinds(page).includes("end") || kinds(page).includes("error"), { timeout: 60_000 }).toBe(true);
  expect(kinds(page)).not.toContain("error");
  const k = kinds(page);
  expect(k[0]).toBe("start");
  expect(page.ev[0].steps).toBe(flow.hops.length + 2);
  expect(k.filter(x => x === "step")).toHaveLength(flow.hops.length + 2);
  expect(page.ev.find(e => e.kind === "chapter").flow).toBe(flow.id);
  const caps = page.ev.filter(e => e.kind === "caption").map(e => e.text);
  expect(caps).toContain(flow.about.watching);
  expect(caps).toContain(flow.hops[1].say);
  expect(caps).toContain(flow.about.watch_for);
  const got = await page.evaluate(() => window.pyiteVideo.captured());
  expect(Object.keys(got).some(key => key.startsWith(`POST /labs/${LAB}/exec`))).toBe(true);

  // replay: the saved answers only, nothing stood in
  const replay = async api => {
    const p = await browser.newPage();
    await events(p);
    await p.addInitScript(r => { window.PYITE_REPLAY = r; }, { lab: LAB, api });
    await p.goto(`/viewer.html?video=1&fast=1&replay=1&part=5#${LAB}`);
    await expect(p.locator("#vVideo")).toBeAttached();
    await p.evaluate(() => window.pyiteVideo.start());
    await expect.poll(() => kinds(p).includes("end") || kinds(p).includes("error"), { timeout: 60_000 }).toBe(true);
    return p;
  };
  const ok = await replay(got);
  expect(kinds(ok)).not.toContain("error");
  expect(kinds(ok).filter(x => x === "step")).toHaveLength(flow.hops.length + 2);
  // a lookup the capture never ran stops the replay (the real-runs rule)
  const short = Object.fromEntries(Object.entries(got).filter(([key]) => !key.includes(`POST /labs/${LAB}/exec`)));
  const bad = await replay(short);
  expect(bad.ev.find(e => e.kind === "error").text).toMatch(/no saved answer for POST/);
});

test("video mode: a chapter of two flows has an intro each and one shared watch-for card", async ({ page }) => {
  test.setTimeout(90_000);
  const lab = await (await page.request.get(`/api/labs/${LAB}`)).json();
  const part = lab.video.chapters.findIndex(c => c.flows.length > 1) + 1;
  const flows = lab.video.chapters[part - 1].flows.map(id => lab.flows.find(f => f.id === id));
  await events(page);
  await page.route(`**/api/labs/${LAB}/startup`, r => r.fulfill({ json: { running: true, topo_up: true, nodes_up: [], bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${LAB}/exec`, r => r.fulfill({ json: { rc: 0, out: "output" } }));
  await page.route(`**/api/labs/${LAB}/flows`, r => r.fulfill({ json: [] }));
  await page.goto(`/viewer.html?video=1&fast=1&part=${part}#${LAB}`);
  await expect(page.locator("#vVideo")).toBeAttached();
  await page.evaluate(() => window.pyiteVideo.start());
  await expect.poll(() => kinds(page).includes("end") || kinds(page).includes("error"), { timeout: 60_000 }).toBe(true);
  expect(kinds(page)).not.toContain("error");
  await expect(page.locator("#vVideo .vcard p span")).toHaveCount(flows.length);   // the last card held both flows
  const want = flows.reduce((n, f) => n + f.hops.length + 1, 0) + 1;
  expect(page.ev[0].steps).toBe(want);
  expect(kinds(page).filter(x => x === "step")).toHaveLength(want);
  expect(page.ev.filter(e => e.kind === "chapter").map(e => e.flow)).toEqual(flows.map(f => f.id));
  const caps = page.ev.filter(e => e.kind === "caption").map(e => e.text);
  for (const f of flows) expect(caps).toContain(f.about.watch_for);
  expect(caps.indexOf(flows[0].about.watch_for)).toBeGreaterThan(caps.indexOf(flows[1].hops.at(-1).say));   // after the last flow's walk
});
