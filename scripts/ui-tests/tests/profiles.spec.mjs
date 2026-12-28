// Who's learning: adding a learner, keeping progress apart, rename and delete.
import { test, expect, api } from "./fixtures.mjs";

// Until the cause is fixed and shown in CI: three tries, not two, so a first-run flake doesn't need a manual rerun
// (#1234, fixed in the server; this is a safety net). Remove this line once a week of CI runs shows no retry here (CI review, 2026-12-21).
test.describe.configure({ retries: 2 });

test.describe("first visit", () => {
  test.use({ askName: true });
  test("asks who's learning, and the name sticks", async ({ page, request }) => {
    await page.goto("/");
    const input = page.locator("input[placeholder='e.g. Sam']");
    await expect(input).toBeVisible();
    await input.fill("Pat Tester");
    await input.press("Enter");
    await expect(page.locator("#btnProfile")).toHaveText(/Pat Tester/);
    await expect(page.locator("#home h2").first()).toHaveText("Welcome back, Pat Tester");
    await page.reload();
    await expect(page.locator("#btnProfile")).toHaveText(/Pat Tester/);     // remembered by this browser
    await expect(page.locator("input[placeholder='e.g. Sam']")).toHaveCount(0); // and not asked again
    const p = (await api.profiles(request)).find(x => x.name === "Pat Tester");
    await api.remove(request, p.id);
  });
});

test("switch, rename and delete a learner from the 👤 menu", async ({ page, request }) => {
  const a = await api.add(request, "Ada");
  const b = await api.add(request, "Bo");
  page.on("dialog", d => d.accept());                     // the delete confirm()
  await page.goto("/");
  await page.locator("#btnProfile").click();
  await page.locator("#ctxmenu .item", { hasText: "Ada" }).click();
  await expect(page.locator("#btnProfile")).toHaveText(/Ada/);
  await page.locator("#btnProfile").click();
  await page.locator("#ctxmenu .item", { hasText: "Rename Ada" }).click();
  const box = page.locator("input:focus");
  await box.fill("Ada L");
  await box.press("Enter");
  await expect(page.locator("#btnProfile")).toHaveText(/Ada L/);
  await page.locator("#btnProfile").click();
  await page.locator("#ctxmenu .item", { hasText: "Delete Ada L" }).click();
  await expect(page.locator("#btnProfile")).toHaveText(/Who's learning/);
  const left = await api.profiles(request);
  expect(left.map(p => p.id)).not.toContain(a.id);
  await api.remove(request, b.id);
});

test("reading a lesson counts for that learner only", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const lesson = labs.find(l => l.type === "reading");
  const a = await api.add(request, "Reader");
  const b = await api.add(request, "Other");
  await page.addInitScript(id => localStorage.setItem("pyite-profile", id), a.id);
  await page.goto(`/#${lesson.id}`);
  await expect(page.locator("body")).toHaveClass(/reading/);
  await page.locator(".readfoot button.mark").click();
  await expect(page.locator(".readfoot")).toContainText("✓ Read");
  const pa = await (await request.get(`/api/profiles/${a.id}`)).json();
  const pb = await (await request.get(`/api/profiles/${b.id}`)).json();
  expect(pa.labs[lesson.id].done).toBeTruthy();
  expect((pb.labs || {})[lesson.id]?.done).toBeFalsy();
  // Next ▶ goes to the following lab in the course
  const next = labs[labs.findIndex(l => l.id === lesson.id) + 1];
  await page.locator(".readfoot a.btn.primary").click();
  await expect(page).toHaveURL(new RegExp(`#${next.id}$`));
  await api.remove(request, a.id); await api.remove(request, b.id);
});

// opening a reading lesson doesn't count it as read anywhere: only Mark as read does (#341)
test("a reading lesson counts on the dashboard only once marked read", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const lesson = labs.find(l => l.type === "reading");
  const who = await api.add(request, "Opener");
  await page.addInitScript(id => localStorage.setItem("pyite-profile", id), who.id);
  const labsDone = page.locator("#home .htile").filter({ hasText: "Labs done" }).locator(".tv");
  await page.goto(`/#${lesson.id}`);
  await expect(page.locator(".readfoot button.mark")).toBeVisible();
  await expect.poll(async () => (await (await request.get(`/api/profiles/${who.id}`)).json()).labs?.[lesson.id]?.opened).toBeTruthy();
  await page.locator("header h1").click();
  await expect(labsDone).toHaveText(/^0 \//);
  await expect(page.locator("#home .hcont")).toContainText("Continue:");
  await expect(page.locator("#home .hcont")).toContainText(lesson.title);
  await page.goto(`/#${lesson.id}`);
  await page.locator(".readfoot button.mark").click();
  await expect(page.locator(".readfoot")).toContainText("✓ Read");
  await page.locator("header h1").click();
  await expect(labsDone).toHaveText(/^1 \//);
  await expect(page.locator("#home .hcont")).not.toContainText(lesson.title);
  await api.remove(request, who.id);
});
