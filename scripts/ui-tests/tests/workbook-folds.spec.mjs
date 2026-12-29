// Workbook sections that fold, with auto-advance (wbfold.js, user Dec 28: "A plus auto-advance"): every ##
// section has a header button and a summary, Expand all / Collapse all, a finished Part folds and the next
// opens, open/closed is kept per lab, links into a section open it, and what a folded section holds draws.
import { test, expect } from "./fixtures.mjs";

const LAB = "basics-ethernet-arp";   // Parts 1–4, one task each, figures in its Concepts
const READING = "basics-reading-addressing-arp";

const sec = (page, title) => page.locator(".panel.md .wbsec", { has: page.locator(".wbhead h2", { hasText: title }) });
const toggle = (page, title) => sec(page, title).locator(".wbtog");

async function open(page, id = LAB) {
  await page.goto(`/#${id}`);
  await expect(page.locator(".panel.md .wbsec").first()).toBeVisible({ timeout: 30_000 });   // the first lab a run opens is slow
}
// a check run where the named tasks pass (no lab runs here: the server's answer is stood in)
async function passTasks(page, tasks) {
  await page.route(`**/api/labs/${LAB}/check`, r => r.fulfill({ json: {
    results: [1, 2, 3, 4].map(t => ({ node: "pc1", name: `Task ${t}: stand-in`, ok: tasks.includes(t), detail: "", cmd: "true", output: "" })) } }));
  await page.locator(".dv-tab", { hasText: "Checks" }).first().click();
  await page.locator("button.go").click();
  await expect(page.locator(".check b.ok").first()).toBeVisible();
}

test("every section folds from a header button with a summary", async ({ page }) => {
  await open(page);
  const t = toggle(page, "Scenario"), body = sec(page, "Scenario").locator(".wbbody");
  await expect(t).toHaveAttribute("aria-expanded", "true");
  const id = await t.getAttribute("aria-controls");
  expect(await body.getAttribute("id")).toBe(id);
  await expect(body).toBeVisible();
  await t.click();
  await expect(t).toHaveAttribute("aria-expanded", "false");
  await expect(body).toBeHidden();
  expect(await body.locator("*").count()).toBeGreaterThan(0);   // folded, not removed
  // the keyboard: Enter and Space toggle
  await t.focus(); await page.keyboard.press("Enter");
  await expect(body).toBeVisible();
  await page.keyboard.press(" ");
  await expect(body).toBeHidden();
  // the summaries: tasks for a Part, read time, key terms, goals
  await expect(sec(page, "Part 1").locator(".wbsum")).toHaveText("0/1 task");
  await expect(sec(page, "Concepts for this lab").locator(".wbsum")).toHaveText(/^\d+ min read$/);
  await expect(sec(page, "Summary").locator(".wbsum")).toHaveText(/^\d+ terms$/);
  await expect(page.locator(".md .objectives .wbsum")).toHaveText(/^\d+ goals?$/);
  await expect(page.locator(".md .objectives")).toBeVisible();
});

test("Expand all and Collapse all set every section", async ({ page }) => {
  await open(page);
  const n = await page.locator(".panel.md .wbsec").count();
  await page.locator(".wbfoldbar .wbcol").click();
  await expect(page.locator(".panel.md .wbsec.closed")).toHaveCount(n);
  await expect(page.locator(".panel.md .wbtog[aria-expanded='true']")).toHaveCount(0);
  await page.locator(".wbfoldbar .wbexp").click();
  await expect(page.locator(".panel.md .wbsec.closed")).toHaveCount(0);
});

test("a first visit opens only the next Part; other sections stay open", async ({ page }) => {
  await open(page);
  await expect(sec(page, "Part 1")).not.toHaveClass(/closed/);
  for (const t of ["Part 2", "Part 3", "Part 4"]) await expect(sec(page, t)).toHaveClass(/closed/);
  for (const t of ["Before you start", "Scenario", "Concepts for this lab", "Summary"]) await expect(sec(page, t)).not.toHaveClass(/closed/);
});

test("a check run that finishes a Part folds it and opens the next", async ({ page }) => {
  await open(page);
  await expect(sec(page, "Part 2")).toHaveClass(/closed/);   // later Parts start folded
  await passTasks(page, [1]);
  await expect(sec(page, "Part 1")).toHaveClass(/done/);
  await expect(sec(page, "Part 1")).toHaveClass(/closed/);
  await expect(sec(page, "Part 1").locator(".wbsum")).toHaveText("✓ 1/1 task");
  await expect(sec(page, "Part 2")).not.toHaveClass(/closed/);
  await expect(sec(page, "Part 2").locator(".wbhead")).toBeInViewport();
});

test("a Part opened by hand and being read is only marked done", async ({ page }) => {
  await open(page);
  const p2 = sec(page, "Part 2");
  await toggle(page, "Part 2").click();   // folded at first, opened by hand
  // scroll so the learner is reading inside it
  await p2.evaluate(s => { const md = s.closest(".panel.md"); md.scrollTop += s.getBoundingClientRect().top - md.getBoundingClientRect().top + 120; });
  await passTasks(page, [1, 2]);
  await expect(p2).toHaveClass(/done/);
  await expect(p2).not.toHaveClass(/closed/);
  await expect(sec(page, "Part 1")).toHaveClass(/closed/);   // auto-opened, not being read: folds
});

test("open and closed are kept per lab; finished Parts start folded", async ({ page }) => {
  await open(page);
  await toggle(page, "Scenario").click();
  await expect(sec(page, "Scenario")).toHaveClass(/closed/);
  await page.reload();
  await expect(page.locator(".panel.md .wbsec").first()).toBeVisible();
  await expect(sec(page, "Scenario")).toHaveClass(/closed/);
  await expect(sec(page, "Concepts for this lab")).not.toHaveClass(/closed/);
  const kept = await page.evaluate(id => JSON.parse(localStorage.getItem("pyite-wbfold:" + id)), LAB);
  expect(kept).toMatchObject({ scenario: false });
  // a learner's finished task: that Part starts folded, the first unfinished one open
  await page.evaluate(id => localStorage.removeItem("pyite-wbfold:" + id), LAB);
  await page.route(`**/api/profiles/*`, async r => {
    if (r.request().method() !== "GET") return r.continue();
    const res = await r.fetch(); const j = await res.json();
    j.labs = { ...(j.labs || {}), [LAB]: { tasks: [1], total: 4 } }; await r.fulfill({ response: res, json: j });
  });
  const who = await (await page.request.post("/api/profiles", { data: { name: "Fold Tester" } })).json();
  await page.evaluate(id => localStorage.setItem("pyite-profile", id), who.id);
  await page.reload();
  await expect(sec(page, "Part 1")).toHaveClass(/closed/);
  await expect(sec(page, "Part 1")).toHaveClass(/done/);
  await expect(sec(page, "Part 2")).not.toHaveClass(/closed/);
  await expect(sec(page, "Part 3")).toHaveClass(/closed/);
  await page.request.post(`/api/profiles/${who.id}/delete`, { data: {} });
});

test("links and search hits into a folded section open it", async ({ page }) => {
  await open(page);
  await page.locator(".wbfoldbar .wbcol").click();
  // a #part-N link in the workbook
  await page.evaluate(() => { const a = document.createElement("a"); a.href = "#part-3"; a.id = "plink"; a.textContent = "Part 3";
    document.querySelector(".panel.md .objectives").append(a); });
  await page.locator("#plink").click();
  await expect(page).toHaveURL(new RegExp(`#${LAB}$`));   // the lab stays open
  await expect(sec(page, "Part 3")).not.toHaveClass(/closed/);
  await expect(sec(page, "Part 3").locator(".wbhead")).toBeInViewport();
  // a search hit that names a Part (search.js)
  await page.evaluate(id => { SEARCH.jump = { lab: id, n: 5, h: "Part 4 — Two hosts, one address", words: [] }; searchJump(document.querySelector("#dv .panel.md").parentElement); }, LAB);
  await expect(sec(page, "Part 4")).not.toHaveClass(/closed/);
  // a show card started in a folded section opens it
  await page.locator(".wbfoldbar .wbcol").click();
  await page.evaluate(() => { const c = document.querySelector(".panel.md .wbsec.closed .show"); c.closest(".wbsec").dataset.t = "1"; wbReveal(c); });
  await expect(page.locator(".panel.md .wbsec[data-t='1']")).not.toHaveClass(/closed/);
});

test("a figure in a folded section draws once it opens", async ({ page }) => {
  await open(page);
  await toggle(page, "Concepts for this lab").click();
  await page.reload();
  const c = sec(page, "Concepts for this lab"), fig = c.locator(".figure svg").first();
  await expect(c).toHaveClass(/closed/);
  await expect(fig).toBeHidden();
  expect(await fig.count()).toBe(1);   // mounted while folded
  await toggle(page, "Concepts for this lab").click();
  await expect(fig).toBeVisible();
  const box = await fig.boundingBox();
  expect(box.width).toBeGreaterThan(50);
  expect(box.height).toBeGreaterThan(20);
});

test("a reading lesson folds the same way, with no tasks", async ({ page }) => {
  await open(page, READING);
  await expect(page.locator(".panel.md .wbsec.ispart")).toHaveCount(0);
  await expect(page.locator(".panel.md .wbsec .wbsum").first()).toHaveText(/min read|terms/);
  const first = page.locator(".panel.md .wbsec").first();
  await first.locator(".wbtog").click();
  await page.reload();
  await expect(page.locator(".panel.md .wbsec").first()).toHaveClass(/closed/);
});
