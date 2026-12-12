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

// the global button hover is a fallback: a component's own border colour (a red danger button, a quiz
// card's right/wrong) stays while the pointer is on it (#77)
test("hovering a button keeps its component's border colour", async ({ page }) => {
  await homeLoaded(page);
  const colour = await page.evaluate(() => {
    const b = document.createElement("button");
    b.className = "danger"; b.id = "hov77"; b.textContent = "Delete"; b.style.cssText = "position:fixed;left:20px;top:20px;z-index:99999";
    document.body.append(b);
    const probe = document.createElement("span"); probe.style.color = "var(--bad)"; document.body.append(probe);
    const bad = getComputedStyle(probe).color; probe.remove();
    return bad;
  });
  await page.locator("#hov77").hover();
  await expect(page.locator("#hov77")).toHaveCSS("border-top-color", colour);
});

// Lab versions = Mixed (the default): a link to an FRR version opens the SR Linux one, and says so (#349)
test("a link to an FRR version notes that Mixed opened the SR Linux one", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const frr = labs.find(l => l.variant_of && l.type !== "reading");
  const orig = labs.find(l => l.id === frr.variant_of);
  await page.goto(`/#${frr.id}`);
  await expect(page).toHaveURL(new RegExp(`#${orig.id}$`));
  await expect(page.locator("#labTitle")).toHaveText(orig.title);
  const note = page.locator(".md .vnote");
  await expect(note).toContainText("Opened the SR Linux version of this lab");
  await expect(note).toContainText("Mixed");
  // its link opens the FRR version as linked, without the note
  await note.locator("a.vother").click();
  await expect(page).toHaveURL(new RegExp(`#${frr.id}$`));
  await expect(page.locator("#labTitle")).toContainText("FRR version");
  await expect(page.locator(".md .vnote")).toHaveCount(0);
  // opening the SR Linux lab directly shows no note
  await page.goto(`/#${orig.id}`);
  await expect(page.locator("#labTitle")).toHaveText(orig.title);
  await expect(page.locator(".panel.md").first()).toBeVisible();
  await expect(page.locator(".md .vnote")).toHaveCount(0);
});

test("the Lab versions note can be hidden", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const frr = labs.find(l => l.variant_of && l.type !== "reading");
  await page.goto(`/#${frr.id}`);
  await expect(page).toHaveURL(new RegExp(`#${frr.variant_of}$`));
  const note = page.locator(".md .vnote");
  await expect(note).toBeVisible();
  await note.locator("button.vx").click();
  await expect(page.locator(".md .vnote")).toHaveCount(0);
});

test("subjects in the Labs drawer fold, and only the first starts open on Home", async ({ page }) => {
  await homeLoaded(page);
  await page.locator("#btnLabs").click();
  const subjects = page.locator("#navlist .darea.fold");
  if (await subjects.count() < 2) test.skip(true, "one subject only: no subject headings");
  await expect(subjects.first()).toHaveAttribute("aria-expanded", "true");
  await expect(subjects.nth(1)).toHaveAttribute("aria-expanded", "false");
  const before = await page.locator("#navlist .dmod").count();
  await subjects.first().click();
  await expect(page.locator("#navlist .darea.fold").first()).toHaveAttribute("aria-expanded", "false");
  await expect(page.locator("#navlist .dmod")).toHaveCount(0);
  await page.locator("#navlist .darea.fold").nth(1).click();
  await expect(page.locator("#navlist .darea.fold").nth(1)).toHaveAttribute("aria-expanded", "true");
  expect(await page.locator("#navlist .dmod").count()).toBeGreaterThan(0);
  expect(before).toBeGreaterThan(0);
  await page.locator("#navq").fill("electing the root");   // a filter opens every subject
  await expect(page.locator(`#navlist a[data-id="${STP}"]`)).toBeVisible();
});
