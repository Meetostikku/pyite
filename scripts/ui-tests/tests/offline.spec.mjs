// PYITE runs with no internet connection after it is built (Gitea #955). Every request to a host other than
// this UI server is aborted (fixtures.mjs), as on a plane: each page still loads its libraries, draws its
// diagrams and maths with KaTeX's own fonts, and asks nothing from outside.
import { test, expect, STP, isLocal } from "./fixtures.mjs";

const LIBS = ["cytoscape", "marked", "jsyaml", "dockview-core", "katex", "mermaid", "Terminal", "FitAddon"];

test("the workbook page loads every library from this server", async ({ page }) => {
  const asked = [];
  page.on("request", r => asked.push(r.url()));
  await page.goto(`/#${STP}`);
  await page.waitForFunction(() => typeof cy !== "undefined" && cy && cy.nodes().length > 0);
  const missing = await page.evaluate(libs => libs.filter(n => typeof window[n] === "undefined"), LIBS);
  expect(missing).toEqual([]);
  expect(asked.filter(u => /\/vendor\//.test(u)).length).toBeGreaterThanOrEqual(10);
  expect(asked.filter(u => !isLocal(u))).toEqual([]);
});

test("a mermaid diagram is drawn offline", async ({ page }) => {
  await page.goto("/#switching-mac-learning");
  await expect(page.locator(".panel.md .diagram svg").first()).toBeAttached();
});

test("KaTeX's maths and its fonts come from this server", async ({ page }) => {
  const fonts = [];
  page.on("response", r => { if (/\/vendor\/katex-[^/]+\/fonts\//.test(r.url())) fonts.push(r.status()); });
  await page.goto("/#pstn-reading-t1-and-e1");
  await expect(page.locator(".panel.md .katex-display").first()).toBeAttached();
  await page.evaluate(() => document.fonts.ready);
  expect(fonts.length).toBeGreaterThan(0);
  expect(fonts.every(s => s === 200)).toBe(true);
  expect(await page.evaluate(() => [...document.fonts].some(f => f.family.includes("KaTeX") && f.status === "loaded"))).toBe(true);
});

for (const path of ["/builder.html", "/help.html", "/stage.html", `/viewer.html#${STP}`, "/popout.html"]) {
  test(`${path} loads with no outside request`, async ({ page }) => {
    const asked = [];
    page.on("request", r => asked.push(r.url()));
    await page.goto(path);
    await page.waitForLoadState("networkidle");
    expect(asked.filter(u => !isLocal(u))).toEqual([]);
  });
}
