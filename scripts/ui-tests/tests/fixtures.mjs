// Shared setup: skip the first-visit "who's learning?" prompt (unless a test wants it), fail any
// test whose page throws or logs an error, and fail any test whose pages ask an outside host for
// anything: PYITE runs with no internet connection after it is built (Gitea #955). Outside requests are
// aborted, as with the network unplugged, so every test also runs as if offline.
import { test as base, expect } from "@playwright/test";

// this UI server, and lab web pages under *.localhost (labctl/pyite/webproxy.py)
export const isLocal = url => {
  let u;
  try { u = new URL(url); } catch { return true; }
  if (u.protocol !== "http:" && u.protocol !== "https:" && u.protocol !== "ws:" && u.protocol !== "wss:") return true;   // data:, blob:
  return ["127.0.0.1", "localhost", "[::1]"].includes(u.hostname) || u.hostname.endsWith(".localhost");
};

export const test = base.extend({
  askName: [false, { option: true }],
  // console errors a test expects (e.g. the browser's "Failed to load resource" for a refused upload)
  okErrors: [[], { option: true }],
  page: async ({ page, askName, okErrors }, use) => {
    const errors = [], outside = [];
    await page.context().route(url => !isLocal(url.href), r => { outside.push(r.request().url()); r.abort("internetdisconnected"); });
    page.on("pageerror", e => errors.push(`pageerror: ${e.message}`));
    page.on("console", m => { if (m.type() === "error") errors.push(`console: ${m.text()}`); });
    if (!askName) await page.addInitScript(() => { try { localStorage.setItem("pyite-profile-asked", "1"); } catch {} });
    await use(page);
    expect(outside, "the page asked an outside host for something (Gitea #955)").toEqual([]);
    expect(errors.filter(e => !okErrors.some(re => re.test(e))), "the page threw or logged errors").toEqual([]);
  },
});
export { expect };

// the lab every topology test uses: three switches in a triangle and two PCs
export const STP = "switching-spanning-tree-root";

// opens a lab page and waits until its topology is drawn (the map's test surface, app.js)
export async function openLab(page, id) {
  await page.goto(`/#${id}`);
  await expect(page.locator("#labTitle")).not.toHaveText("Pick a lab");
  await page.evaluate(() => window.pyite.topo.ready());
}

// the profiles API, for setting up and cleaning up learners without clicking
export const api = {
  async profiles(request) { return (await request.get("/api/profiles")).json(); },
  async add(request, name) { return (await request.post("/api/profiles", { data: { name } })).json(); },
  async remove(request, id) { await request.post(`/api/profiles/${id}/delete`, { data: {} }); },
};

// scrolls to something in the workbook, opening its section first, as a learner would: Parts after the
// first unfinished one start folded (wbfold.js)
export async function showInWorkbook(loc) {
  await loc.evaluate(e => { if (typeof wbReveal === "function") wbReveal(e); });
  await loc.scrollIntoViewIfNeeded();
}
