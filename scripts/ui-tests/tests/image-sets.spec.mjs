// Image sets (install.sh --areas, Gitea #1487): a lab whose images this install leaves out is listed greyed with a
// "not installed" chip, its workbook opens with a note naming the set and the command that adds it, and it doesn't
// start. The test writes the throwaway server's own settings file (serve.py: <state>/settings.yaml).
// A default-off set (images.yaml `default: off`, such as opensearch) is left out of every install until
// `sets_on:` names it, so with no settings file its labs are greyed too.
import { writeFileSync, rmSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const PORT = Number(process.env.PYITE_UI_TEST_PORT || 8099);
const SETTINGS = new URL(`../.state/${PORT}/settings.yaml`, import.meta.url).pathname;

test.afterEach(() => rmSync(SETTINGS, {force: true}));

test("a lab whose image set is left out is greyed, says how to add it, and won't start", async ({ page, request }) => {
  writeFileSync(SETTINGS, 'sets_off: [telephony]\nsets_on: [opensearch]\nrerun: cd "/Users/x/pyite" && ./vm/up.sh\n');
  const labs = await (await request.get("/api/labs")).json();
  const off = labs.filter(l => l.not_installed && l.not_installed.length);
  expect(off.length).toBeGreaterThan(0);
  expect(off.every(l => l.not_installed.includes("telephony"))).toBe(true);
  expect(labs.filter(l => l.module === "basics").every(l => !l.not_installed.length)).toBe(true);
  const lab = off.find(l => l.type !== "reading" && !l.series) || off.find(l => l.type !== "reading");

  await page.goto(`/#${lab.id}`);
  const note = page.locator(".md .ninote");
  await expect(note).toContainText("needs the telephony");
  await expect(note.locator("code")).toHaveText('cd "/Users/x/pyite" && ./vm/up.sh --add-areas telephony');
  await expect(page.locator("#btnStart")).toBeDisabled();
  await expect(page.locator("#btnStart")).toHaveAttribute("title", /Not installed/);

  await page.locator("#btnLabs").click();
  await page.locator("#navq").fill(lab.id);
  const row = page.locator(`#navlist a[data-id="${lab.id}"]`);
  await expect(row).toHaveClass(/\bni\b/);
  await expect(row.locator(".nichip")).toHaveText("not installed");

  const install = await (await request.get("/api/install")).json();
  expect(install.sets.find(s => s.id === "telephony").off).toBe(true);
  expect(install.sets_add.telephony).toContain("--add-areas telephony");

  // the server refuses to start it too
  const r = await request.post(`/api/labs/${lab.id}/start`, {data: {}});
  expect(JSON.stringify(await r.json())).toContain("leaves out");
});

test("with nothing left out, no lab is greyed", async ({ request }) => {
  // with no settings file the sets left out are the default-off ones; turn them all on, as --add-areas writes it
  const install0 = await (await request.get("/api/install")).json();
  const defaultOff = install0.sets.filter(s => s.off).map(s => s.id);
  writeFileSync(SETTINGS, `sets_on: [${defaultOff.join(", ")}]\n`);
  const labs = await (await request.get("/api/labs")).json();
  expect(labs.filter(l => l.not_installed && l.not_installed.length).map(l => l.id)).toEqual([]);
});

test("with no settings file, only the labs of default-off sets are greyed, and say how to add them", async ({ page, request }) => {
  const install = await (await request.get("/api/install")).json();
  const defaultOff = install.sets.filter(s => s.off).map(s => s.id);   // no settings file: the default-off sets
  expect(defaultOff).toEqual(["opensearch"]);
  expect(install.sets_add.opensearch).toContain("--add-areas opensearch");
  const labs = await (await request.get("/api/labs")).json();
  const off = labs.filter(l => l.not_installed && l.not_installed.length);
  expect(off.map(l => l.id)).toContain("syslog-opensearch");
  expect(off.every(l => l.not_installed.every(s => defaultOff.includes(s)))).toBe(true);

  await page.goto("/#syslog-opensearch");
  const note = page.locator(".md .ninote");
  await expect(note).toContainText("needs the opensearch");
  await expect(note).toContainText("--add-areas opensearch");
  await expect(page.locator("#btnStart")).toBeDisabled();
});
