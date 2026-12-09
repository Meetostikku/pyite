// Course-wide: one lab from every module opens without errors, and a module check-in runs end to end.
import { test, expect, api } from "./fixtures.mjs";

// one lab from every module, as steps of one test (the lab list comes from the server, which the
// runner starts after it has read the test files)
test("one lab from every module opens without errors", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  // Mixed mode (the default) hides the FRR copies (`variant_of`): opening one redirects to the lab it
  // copies, so only the labs this mode lists are opened here (Gitea #23)
  const shown = labs.filter(l => !l.variant_of);
  const firstOfEach = [...new Map(shown.map(l => [l.module, l])).values()].reverse();
  test.setTimeout(30_000 + 15_000 * firstOfEach.length);   // grows with the course (Gitea #23)
  expect(firstOfEach.length).toBeGreaterThan(5);
  for (const l of firstOfEach) await test.step(`${l.module}: ${l.id}`, async () => {
    await page.goto(`/#${l.id}`);
    await expect(page.locator("#labTitle")).toHaveText(l.title);
    await expect(page.locator(".panel.md").first()).toBeVisible();
    if (l.type === "reading") await expect(page.locator("body")).toHaveClass(/reading/);
    else await page.waitForFunction(id => typeof cy !== "undefined" && cy && lab && lab.id === id && cy.nodes().length > 0, l.id);
  });
});

test("a module check-in runs to a result", async ({ page, request }) => {
  // the dashboard offers a check-in on a learner's untouched modules (#298)
  const who = await api.add(request, "Checker");
  await page.addInitScript(id => localStorage.setItem("pyite-profile", id), who.id);
  await page.goto("/");
  const btn = page.locator("#home button.ckin").first();
  await btn.click();
  const quiz = page.locator(".quiz");
  await expect(quiz).toBeVisible();
  const total = Number((await quiz.locator(".qhead .muted").textContent()).split("/")[1]);
  for (let i = 0; i < total; i++) {
    await quiz.locator(".qopts input").first().check();
    await quiz.locator(".qgo").click();
    await expect(quiz.locator(".qwhy")).not.toBeEmpty();
    await quiz.locator(".qgo").click();
  }
  await expect(quiz.locator(".qres")).toContainText(`/ ${total}`);
  await quiz.locator(".qdone").click();
  await expect(quiz).toHaveCount(0);
  await api.remove(request, who.id);
});
