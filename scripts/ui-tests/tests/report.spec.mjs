// Report a problem (Gitea #2845): the header button opens the dialog, the line under the text box names what
// goes with the report, and Open on GitHub hands a prefilled issues/new link to a new tab. The page itself asks
// no outside host for anything (fixtures.mjs fails the test if it does): window.open is stubbed here, since a
// real tab to github.com would be such a request.
import { test, expect, openLab, STP } from "./fixtures.mjs";

const stubOpen = page => page.evaluate(() => { window.__opened = []; window.open = (u, t, f) => { window.__opened.push({u, t, f}); return null; }; });

test("Report a problem: the dialog, what goes with it, and the prefilled GitHub link", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.goto("/");
  await expect(page.locator("#btnReport")).toBeHidden();   // home: no lab to report on
  await openLab(page, STP);
  await stubOpen(page);
  // the Part the learner is reading goes with it
  const sec = page.locator('.wbsec[data-k="agree-on-a-tree"]');   // this lab's one Part with tasks
  await sec.locator(".wbtog").click();   // a fresh lab opens on its Introduction: step into the Part
  await sec.evaluate(s => s.scrollIntoView({block: "start"}));
  const part = "Agree on a tree";
  await page.locator("#btnReport").click();
  const dlg = page.getByRole("dialog", { name: "⚑ Report a problem" });
  await expect(dlg).toBeVisible();
  await expect(dlg.getByRole("radio")).toHaveCount(3);
  await expect(dlg.getByRole("radio", { name: "Something in the text is wrong" })).toBeChecked();
  await expect(dlg.getByLabel("What happened?")).toBeFocused();
  const sent = dlg.locator(".rpsent");
  await expect(sent).toContainText(STP);
  await expect(sent).toContainText(`Part: ${part}`);
  await expect(sent).toContainText(/browser: (Chrome|Chromium) \d+/);
  await expect(sent).toContainText(/PYITE \d+\.\d+\.\d+/);
  await expect(sent).toContainText("Nothing else.");
  // nothing to send until the learner writes something
  const open = dlg.getByRole("button", { name: "Open on GitHub" }), copy = dlg.getByRole("button", { name: "Copy report" });
  await expect(open).toBeDisabled();
  await expect(copy).toBeDisabled();

  await dlg.getByRole("radio", { name: "The lab didn't work" }).check();
  await dlg.getByLabel("What happened?").fill("Root bridge check fails & says <none>.\nSecond line.");
  await copy.click();
  await expect(dlg.locator(".rpnote")).toContainText("Copied.");
  const clip = await page.evaluate(() => navigator.clipboard.readText());
  expect(clip).toContain(`[${STP}] Lab didn't work: Root bridge check fails & says <none>.`);
  expect(clip).toContain(`- **Lab:** \`${STP}\``);

  await open.click();
  await expect(dlg).toBeHidden();
  const [{u, t, f}] = await page.evaluate(() => window.__opened);
  expect(t).toBe("_blank");
  expect(f).toContain("noopener");
  const url = new URL(u);
  expect(url.origin + url.pathname).toBe("https://github.com/Meetostikku/pyite/issues/new");
  expect(url.searchParams.get("labels")).toBe("bug");
  expect(url.searchParams.get("title")).toBe(`[${STP}] Lab didn't work: Root bridge check fails & says <none>.`);
  expect(url.searchParams.get("body")).toContain("Root bridge check fails & says <none>.\nSecond line.");
  expect(url.searchParams.get("body")).toContain(`- **Part:** ${part}`);
});

test("Report a problem on a fresh lab names the open section as a Section, not a Part (#3000)", async ({ page }) => {
  await openLab(page, STP);
  await stubOpen(page);
  const open = page.locator(".panel.md .wbsec:not(.closed)").first();   // the Introduction, or the first section while none
  const title = (await open.locator(".wbhead h2").textContent()).trim();
  await open.evaluate(s => s.scrollIntoView({block: "start"}));
  await page.locator("#btnReport").click();
  const sent = page.getByRole("dialog", { name: "⚑ Report a problem" }).locator(".rpsent");
  await expect(sent).toContainText(`Section: ${title}`);
  await expect(sent).not.toContainText("Part:");
});

test("Report a problem: too long for a link, offline, and Cancel", async ({ page }) => {
  await openLab(page, STP);
  await stubOpen(page);
  await page.locator("#btnReport").click();
  const dlg = page.getByRole("dialog", { name: "⚑ Report a problem" });
  await dlg.getByLabel("What happened?").fill("x".repeat(9000));
  await expect(dlg.getByRole("button", { name: "Open on GitHub" })).toBeDisabled();
  await expect(dlg.getByRole("button", { name: "Copy report" })).toBeEnabled();
  await expect(dlg.locator(".rpnote")).toContainText("too long for a GitHub link");
  await dlg.getByLabel("What happened?").fill("short");
  // offline (navigator.onLine; going offline for real would cut this page off its own UI server too)
  await page.evaluate(() => Object.defineProperty(Navigator.prototype, "onLine", {get: () => false, configurable: true}));
  await dlg.getByLabel("What happened?").fill("short, offline");
  await expect(dlg.locator(".rpnote")).toContainText("You seem to be offline");
  await expect(dlg.getByRole("button", { name: "Open on GitHub" })).toBeEnabled();   // onLine can be wrong: still allowed
  await dlg.getByRole("button", { name: "Cancel" }).click();
  await expect(dlg).toBeHidden();
  // Escape closes it too, and nothing was opened
  await page.locator("#btnReport").click();
  await expect(dlg).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(dlg).toBeHidden();
  expect(await page.evaluate(() => window.__opened)).toEqual([]);
});
