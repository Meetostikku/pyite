// Lesson videos (videos.yaml, labctl/ui/videos.js): a reading with videos shows a collapsed video card under
// each Part that has one, and opening the lesson asks no outside host for anything (Gitea #955: only opening a
// card may).
// Streaming and downloading need the internet, so they're checked by hand and in labctl/tests/test_videos.py.
import { test, expect } from "./fixtures.mjs";

const OSPF = "ospf-reading-adjacencies-and-network-types";
// videos.yaml can list no lessons (Dec 26: the male-voice videos were deleted until the female-voice ones are up);
// the tests that need a listed lesson skip then.
async function ospfListed(page) {
  const listed = await (await page.request.get("/api/videos")).json();
  return listed.lessons && listed.lessons[OSPF] ? listed : null;
}

test("a reading with videos shows the line and a closed video card per listed Part, with no outside request", async ({ page }) => {
  const listed = await ospfListed(page);
  test.skip(!listed, "videos.yaml lists no OSPF lesson");
  const parts = listed.lessons[OSPF].parts;
  await page.goto(`/#${OSPF}`);
  await expect(page.locator(".vidbar")).toContainText("videos.pyite.network");
  await expect(page.locator(".vidbar")).toContainText("needs internet");
  await expect(page.locator("details.vsection")).toHaveCount(parts.length);
  // each card sits under the Part heading it belongs to: the N-th teaching ## section
  const under = await page.locator("details.vsection").evaluateAll(cs => cs.map(c => c.previousElementSibling.tagName));
  expect(under.every(t => t === "H2")).toBe(true);
  await expect(page.locator("details.vsection summary").first()).toContainText(/Narrated video of this Part\s*\d+:\d\d/);
  await expect(page.locator("details.vsection[open]")).toHaveCount(0);
  await expect(page.locator(".vplayer")).toHaveCount(0);
});

test("offline, the video cards are greyed, say why, and stay closed", async ({ page }) => {
  // the browser says it's offline (context.setOffline would cut off this UI server too)
  test.skip(!(await ospfListed(page)), "videos.yaml lists no OSPF lesson");
  await page.addInitScript(() => Object.defineProperty(Navigator.prototype, "onLine", {get: () => false}));
  await page.goto(`/#${OSPF}`);
  const card = page.locator("details.vsection").first();
  await expect(card).toHaveClass(/off/);
  await expect(card.locator("summary")).toHaveAttribute("data-tip", /Needs internet/);
  await expect(page.locator("details.vsection[open], .vplayer")).toHaveCount(0);   // (a click re-checks the internet: allowed, but not here)
});

test("a lesson without videos has no video line", async ({ page }) => {
  await page.goto("/#start-bits-binary-hex");
  await expect(page.locator(".panel.md h1")).toBeVisible();
  await expect(page.locator(".vidbar, details.vsection")).toHaveCount(0);
});

test("Labs ▸ Videos lists the lessons with videos", async ({ page }) => {
  await page.goto("/#");
  await expect(page.locator("#home .mhead")).toBeVisible();   // the drawer is built once the labs are loaded
  await page.locator("#btnLabs").click();
  await page.locator("#drawer a.videos").click();
  await expect(page.locator(".vidpage")).toContainText("Lesson videos");
  const listed = await (await page.request.get("/api/videos")).json();
  await expect(page.locator(".vidpage .vidlist tr")).toHaveCount(Object.keys(listed.lessons).length);
  await expect(page.locator(".vidpage")).toContainText("Downloaded: 0 MB");
});
