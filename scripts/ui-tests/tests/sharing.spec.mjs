// Lab sharing (P06): export a lab from the Panels menu, import the file through the Import labs dialog,
// handle a second import of the same pack, and remove a pack.
import { test, expect, STP, openLab } from "./fixtures.mjs";

async function openImport(page) {
  await page.goto("/");
  await expect(page.locator("#home section.hmod").first()).toBeVisible();
  await page.locator("#btnLabs").click();
  await page.locator("#drawer a.import").click();
  await expect(page.locator(".imp")).toBeVisible();
}

test("export a series, import it, open it, import it again under another name, remove it", async ({ page, request }) => {
  // a retry reuses this server: take away what a failed first attempt installed, or the import below
  // goes in as spanningtree2 and every later step looks for the wrong name (#101)
  for (const id of ["spanningtree", "spanning2"]) await request.post(`/api/packs/${id}/delete`, { data: {} });
  // export: Panels ▾ ▸ Export this series
  await openLab(page, STP);
  await page.locator("#btnPanels").click();
  const [download] = await Promise.all([
    page.waitForEvent("download"),
    page.locator("#ctxmenu .item", { hasText: "Export this series" }).click(),
  ]);
  expect(download.suggestedFilename()).toBe("spanningtree.pyite.tgz");
  const file = await download.path();

  // import it: review shows the three labs and the trust note, then install
  await openImport(page);
  await page.locator(".impfile").setInputFiles(file);
  await page.locator(".impgo").click();
  await expect(page.locator(".imp .qhead")).toContainText("Loops and spanning tree");
  await expect(page.locator(".implabs li")).toHaveCount(3);
  await expect(page.locator(".imp")).toContainText("only from people you trust");
  await expect(page.locator(".impasks")).toHaveCount(0);
  await page.locator(".impok").click();
  await expect(page.locator(".imp")).toContainText("installed as pack spanningtree");
  await page.locator(".imp a.btn.primary").click();
  await expect(page).toHaveURL(/#spanningtree\.switching-spanning-tree-root$/);
  await expect(page.locator("#labTitle")).toHaveText("Electing the root bridge");
  await page.waitForFunction(() => cy && cy.nodes(":not(.pkt):not(.peerchip)").length === 5);

  // the same file again: it's already installed, so it goes in under another name
  await openImport(page);
  await page.locator(".impfile").setInputFiles(file);
  await page.locator(".impgo").click();
  await expect(page.locator(".impclash")).toContainText("already installed");
  await page.locator(".impas").fill("spanning2");
  await page.locator(".impok").click();
  await expect(page.locator(".imp")).toContainText("installed as pack spanning2");
  await page.locator(".imp .impcancel").click();

  // both are listed in the dialog; remove the second
  await openImport(page);
  const rows = page.locator(".imppacks tr");
  await expect(rows.filter({ hasText: "spanning2" })).toHaveCount(1);
  page.once("dialog", d => d.accept());
  await page.locator('.impdel[data-id="spanning2"]').click();
  await expect(rows.filter({ hasText: "spanning2" })).toHaveCount(0);
  await expect(rows.filter({ hasText: "spanningtree" })).toHaveCount(1);
  await page.locator(".imp .qx").click();

  await request.post("/api/packs/spanningtree/delete", { data: {} });
});

test.describe("refused uploads", () => {
  test.use({ okErrors: [/Failed to load resource.*400/] });
  test("a file that is not a pack is refused with a reason", async ({ page }) => {
  await openImport(page);
  await page.locator(".impfile").setInputFiles({ name: "notes.pyite.tgz", mimeType: "application/gzip", buffer: Buffer.from("hello") });
  await page.locator(".impgo").click();
  await expect(page.locator(".imperr")).toContainText("not a PYITE pack");
});
});
