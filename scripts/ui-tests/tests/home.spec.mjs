// The home page and the ☰ Labs drawer: finding a lab and getting to it.
import { test, expect, STP } from "./fixtures.mjs";

test("home page lists the course module by module", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  // the dashboard (#298): one row per course module (your own labs and demos stay in the Labs menu)
  const modules = [...new Set(labs.filter(l => l.module !== "90-my-labs" && !l.id.startsWith("demo-")).map(l => l.module))];
  await page.goto("/");
  await expect(page.locator("#home")).toBeVisible();
  await expect(page.locator("#home h2").first()).toHaveText("Welcome to PYITE");
  await expect(page.locator("#home .hcard").first()).toContainText("Pick who's learning");
  await expect(page.locator("#home .mrow")).toHaveCount(modules.length);
  await expect(page.locator("#home .mrow").first()).toHaveAttribute("data-m", modules[0]);
});

test("Start here opens the first lab", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  await page.goto("/");
  await page.locator("#home .hcard a.btn.primary").first().click();
  await expect(page).toHaveURL(new RegExp(`#${labs[0].id}$`));
  await expect(page.locator("#labTitle")).toHaveText(labs[0].title);
  await expect(page.locator("#home")).toBeHidden();
});

// the first render of the home page closes the drawer, so wait for it before opening the drawer
async function homeLoaded(page) {
  await page.goto("/");
  await expect(page.locator("#home .mrow").first()).toBeVisible();
}

test("the Labs drawer filters and opens a lab", async ({ page }) => {
  await homeLoaded(page);
  await page.locator("#btnLabs").click();
  await expect(page.locator("#drawer")).toHaveClass(/open/);
  await page.locator("#navq").fill("electing the root");
  await expect(page.locator("#drawer")).toHaveClass(/open/);
  const hit = page.locator(`#navlist a[data-id="${STP}"]`);
  await expect(hit).toBeVisible();
  await expect(page.locator("#navlist a[data-id]")).toHaveCount(1);
  await hit.click();
  await expect(page).toHaveURL(new RegExp(`#${STP}$`));
  await expect(page.locator("#drawer")).not.toHaveClass(/open/);
  await expect(page.locator("#labTitle")).toHaveText("Electing the root bridge");
});

test("a filter with no match says so", async ({ page }) => {
  await homeLoaded(page);
  await page.locator("#btnLabs").click();
  await page.locator("#navq").fill("zzz-no-such-lab");
  await expect(page.locator("#navlist .navnone")).toContainText("No labs match");
});

test("the PYITE title goes back home", async ({ page }) => {
  await page.goto(`/#${STP}`);
  await expect(page.locator("#home")).toBeHidden();
  await page.locator("header h1").click();
  await expect(page.locator("#home")).toBeVisible();
  await expect(page.locator("#labTitle")).toHaveText("Home");
});

test("the Display menu switches the theme", async ({ page }) => {
  await page.goto("/");
  await page.locator("#btnDisplay").click();
  await page.locator('#nfprefs button[data-theme="light"]').click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light");
  await page.locator('#nfprefs button[data-theme="dark"]').click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await page.reload();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");   // kept across a reload
});
