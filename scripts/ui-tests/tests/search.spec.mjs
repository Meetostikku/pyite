// Full-text search (Gitea #1486): the search window (🔍, Ctrl+K, or the line under the Labs filter) finds
// workbook Parts, glossary terms and labs from the real course, and a hit opens its lab at the Part with
// the found words marked. The index itself is tested in labctl/tests/test_search.py.
import { test, expect } from "./fixtures.mjs";

const READING = "ospf-reading-adjacencies-and-network-types";
const PART = "Broadcast LANs, DR/BDR election and network types";

// the home page drawn: before that, the start-up can still close the Labs drawer
async function home(page) {
  await page.goto("/");
  await expect(page.locator("#home .mhead")).toBeVisible();
}

async function search(page, q) {
  await page.locator("#btnSearch").click();
  const box = page.locator(".sbox");
  await expect(box).toBeVisible();
  await box.locator("input").fill(q);
  return box;
}

test("finds a workbook Part, a glossary term and a lab, offline, with snippets", async ({ page }) => {
  test.setTimeout(90_000);   // the first search may wait for the index to finish building
  await home(page);
  const box = await search(page, "dr election");
  const hit = box.locator(".shit", { hasText: PART }).first();
  await expect(hit).toBeVisible({ timeout: 60_000 });
  await expect(hit.locator(".ss b").first()).toHaveText(/^(dr|election)/i);   // the snippet marks the words
  await expect(box.locator(".sgrp", { hasText: "Workbooks" })).toBeVisible();
  await expect(box.locator(".sgrp", { hasText: "Labs" })).toBeVisible();
  // a glossary term by its letters, with its expansion
  await box.locator("input").fill("designated router");
  await expect(box.locator(".sgrp", { hasText: "Glossary" })).toBeVisible();
  await expect(box.locator(".shit", { hasText: "Designated Router" }).first()).toBeVisible();
  // the search ran in a worker; the page itself never loaded the index
  expect(await page.evaluate(() => typeof MiniSearch)).toBe("undefined");
  await page.keyboard.press("Escape");
  await expect(box).toBeHidden();
});

test("Enter opens the lab at the Part and marks the words there", async ({ page }) => {
  test.setTimeout(90_000);
  await home(page);
  const box = await search(page, "dr election");
  const hit = box.locator(".shit", { hasText: PART }).first();
  await expect(hit).toBeVisible({ timeout: 60_000 });
  // arrow down to it, then Enter
  const ids = await box.locator(".shit").evaluateAll(els => els.map(e => e.textContent));
  const i = ids.findIndex(t => t.includes(PART));
  for (let k = 0; k < i; k++) await page.keyboard.press("ArrowDown");
  await expect(box.locator(".shit.sel")).toContainText(PART);
  await page.keyboard.press("Enter");
  await expect(box).toBeHidden();
  await expect(page).toHaveURL(new RegExp(`#${READING}$`));
  const h2 = page.locator(".panel.md h2", { hasText: PART });
  await expect(h2).toBeInViewport();
  await expect(page.locator(".panel.md mark.shl").first()).toBeVisible();
  // the marks fade, then go, leaving the text as it was
  await expect(page.locator(".panel.md mark.shl")).toHaveCount(0, { timeout: 10_000 });
});

test("the Labs filter offers the workbooks, and Ctrl+K opens the window", async ({ page }) => {
  test.setTimeout(90_000);
  await home(page);
  await page.locator("#btnLabs").click();
  await expect(page.locator("#drawer")).toHaveClass(/open/);
  await page.locator("#navq").fill("hello interval");
  const line = page.locator("#navsearch");
  await expect(line).toBeVisible();
  await expect(line).toContainText(/\d+ more in workbooks/, { timeout: 60_000 });
  await expect(line).toContainText("hello interval");
  await line.click();
  const box = page.locator(".sbox");
  await expect(box.locator("input")).toHaveValue("hello interval");
  await expect(box.locator(".shit").first()).toBeVisible();
  await page.keyboard.press("Escape");
  await page.keyboard.press("Control+k");
  await expect(box).toBeVisible();
  await expect(box.locator("input")).toBeFocused();
});

test("a word in no workbook says so", async ({ page }) => {
  test.setTimeout(90_000);
  await home(page);
  const box = await search(page, "zzqxwvnotaword");
  await expect(box.locator(".snone")).toHaveText(/Nothing found/, { timeout: 60_000 });
});
