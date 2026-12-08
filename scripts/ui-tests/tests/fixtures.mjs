// Shared setup: skip the first-visit "who's learning?" prompt (unless a test wants it), and fail any
// test whose page throws or logs an error.
import { test as base, expect } from "@playwright/test";

export const test = base.extend({
  askName: [false, { option: true }],
  // console errors a test expects (e.g. the browser's "Failed to load resource" for a refused upload)
  okErrors: [[], { option: true }],
  page: async ({ page, askName, okErrors }, use) => {
    const errors = [];
    page.on("pageerror", e => errors.push(`pageerror: ${e.message}`));
    page.on("console", m => { if (m.type() === "error") errors.push(`console: ${m.text()}`); });
    if (!askName) await page.addInitScript(() => { try { localStorage.setItem("pyite-profile-asked", "1"); } catch {} });
    await use(page);
    expect(errors.filter(e => !okErrors.some(re => re.test(e))), "the page threw or logged errors").toEqual([]);
  },
});
export { expect };

// the lab every topology test uses: three switches in a triangle and two PCs
export const STP = "switching-spanning-tree-root";

// opens a lab page and waits until its topology is drawn
export async function openLab(page, id) {
  await page.goto(`/#${id}`);
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  await page.waitForFunction(() => typeof cy !== "undefined" && cy && cy.nodes().length > 0);
}

// the profiles API, for setting up and cleaning up learners without clicking
export const api = {
  async profiles(request) { return (await request.get("/api/profiles")).json(); },
  async add(request, name) { return (await request.post("/api/profiles", { data: { name } })).json(); },
  async remove(request, id) { await request.post(`/api/profiles/${id}/delete`, { data: {} }); },
};
