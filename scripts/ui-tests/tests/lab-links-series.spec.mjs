// A series id written as code in a workbook links to the series' first lab (Gitea #877).
import { test, expect } from "./fixtures.mjs";

test("a series id becomes a link to the series' first lab", async ({ page }) => {
  await page.goto("/");
  await page.waitForFunction(() => typeof ALL_LABS !== "undefined" && ALL_LABS.some(l => l.series));
  const {sid, first, html} = await page.evaluate(() => {
    const l = ALL_LABS.find(x => x.series && !ALL_LABS.some(y => y.id === x.series.id));
    const steps = ALL_LABS.filter(x => x.series && x.series.id === l.series.id).sort((a, b) => a.series.step - b.series.step);
    return {sid: l.series.id, first: steps[0].id, html: marked.parse("See `" + l.series.id + "`.")};
  });
  expect(html).toContain(`href="#${first}"`);
  expect(html).toContain(`<code>${sid}</code>`);
  expect(html).toContain("Series:");
});
