// LaTeX math in the Workbook (ICD §4.3): $$…$$ display and $…$ inline, drawn by KaTeX (#692).
import { test, expect } from "./fixtures.mjs";

test("a display formula in the T1 and E1 reading is drawn, not shown as TeX", async ({ page }) => {
  await page.goto("/#pstn-reading-t1-and-e1");
  const md = page.locator(".panel.md");
  await expect(md.locator(".math .katex-display").first()).toBeAttached();
  // what a reader sees: KaTeX keeps the TeX in hidden MathML for screen readers, so leave that out
  const seen = await md.evaluate(el => { const c = el.cloneNode(true); c.querySelectorAll(".katex-mathml").forEach(x => x.remove()); return c.textContent; });
  expect(seen).toContain("1.544");
  expect(seen).not.toContain("\\text{");                        // no raw TeX left
  expect(seen).not.toContain("$$");
});

test("inline math is drawn, and prices and code keep their dollar signs", async ({ page }) => {
  await page.goto("/#basics-ipv4-addressing");
  const md = page.locator(".panel.md");
  await expect(md.locator(".katex").first()).toBeAttached();
  await expect(md).not.toContainText("$2^{32");
  // the same rules on a made-up snippet: Pandoc's rule keeps "$5 to $10" as text, code spans are untouched
  const html = await page.evaluate(() => marked.parse("Costs $5 to $10. Hosts: $2^h - 2$. Run `echo $HOME$`."));
  expect(html).toContain("$5 to $10");
  expect(html).toContain("<code>echo $HOME$</code>");
  expect(html).toMatch(/class="katex"/);
});
