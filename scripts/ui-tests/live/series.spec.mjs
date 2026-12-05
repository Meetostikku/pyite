// A lab from start to stop in the real VM, through the UI only: start, checks fail, apply the solution,
// checks pass, a test runs, Next lab moves along the series without a redeploy, reset, stop.
// Uses the l2-security series (four small host nodes). It refuses to run while any other lab is up,
// so it never stops someone else's lab.
import { test, expect } from "@playwright/test";

const SERIES = "switching-l2-security";
const STEP1 = `${SERIES}-port-security`, STEP2 = `${SERIES}-dhcp-snooping`;

const running = async request => (await (await request.get("/api/host")).json()).running || [];
const state = page => page.locator("#state");
async function until(page, text, ms = 300_000) { await expect(state(page)).toHaveText(text, { timeout: ms }); }

test.beforeEach(async ({ page, request }) => {
  const up = await running(request);
  test.skip(up.some(n => n !== SERIES), `other labs are running in the VM (${up.join(", ")}): stop them first`);
  await page.addInitScript(() => { try { localStorage.setItem("pyite-profile-asked", "1"); } catch {} });
  page.on("dialog", d => d.accept());           // Reset's confirm and Apply solution's report
});

test("a series lab from start to stop", async ({ page, request }) => {
  const errors = [];
  page.on("pageerror", e => errors.push(e.message));

  await page.goto(`/#${STEP1}`);
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  if ((await running(request)).includes(SERIES)) { await page.locator("#btnStop").click(); await until(page, "stopped"); }

  await test.step("start", async () => {
    await page.locator("#btnStart").click();
    await until(page, "running");
    await expect(page.locator("#btnStop")).toBeEnabled();
  });

  const checks = page.locator(".dv-tab", { hasText: "Checks" }).first();
  await test.step("checks fail on the starting network", async () => {
    await checks.click();
    await page.getByRole("button", { name: "Run checks" }).click();
    await expect(page.getByText(/\d+\/\d+ passed/)).toBeVisible({ timeout: 120_000 });
    await expect(page.locator(".check b.bad").first()).toBeVisible();
  });

  await test.step("apply the solution, then checks pass", async () => {
    await page.locator("#btnSolve").click();
    await page.getByRole("button", { name: "Run again" }).click();
    const sum = page.getByText(/\d+\/\d+ passed/);
    await expect(sum).toBeVisible({ timeout: 120_000 });
    const [n, of] = (await sum.textContent()).match(/(\d+)\/(\d+)/).slice(1);
    expect(n).toBe(of);
  });

  await test.step("a lab scenario runs in the Tests panel", async () => {
    await page.locator(".dv-tab", { hasText: "Tests" }).first().click();
    await page.locator(".test button", { hasText: "Run" }).first().click();
    await expect(page.locator(".runbox")).toBeVisible();
    await expect(page.locator(".testout")).not.toBeEmpty({ timeout: 60_000 });
  });

  await test.step("Next lab moves along the series without a redeploy", async () => {
    await checks.click();
    await page.locator(".ckfoot .nextlab").click();
    await expect(page).toHaveURL(new RegExp(`#${STEP2}$`), { timeout: 120_000 });
    await expect(page.locator("#labTitle")).toHaveText((await (await request.get(`/api/labs/${STEP2}`)).json()).title);
    await until(page, "running");
  });

  await test.step("reset", async () => {
    await page.locator("#btnReset").click();
    await expect.poll(async () => (await (await request.get(`/api/labs/${STEP2}/job`)).json()),
      { timeout: 300_000 }).toMatchObject({ action: "reset", state: "done" });
    await until(page, "running");
  });

  await test.step("stop", async () => {
    await page.locator("#btnStop").click();
    await until(page, /stopped|series at/);
    await expect.poll(async () => (await running(request)).includes(SERIES), { timeout: 180_000 }).toBe(false);
  });

  expect(errors).toEqual([]);
});
