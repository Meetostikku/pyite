// Prerequisites as data (Gitea #1478): a lesson's "Before you start" box lists what it builds on (its
// module's requires: and after:, and its own requires:), each marked met or not yet. Never a gate.
import { test, expect, api } from "./fixtures.mjs";

const reqsOf = l => [...(l.module_requires || []), ...(l.requires || [])];

// the lesson whose first prerequisite is the module with the fewest lessons (quickest to mark done)
function pick(labs) {
  const size = m => labs.filter(l => l.module === m).length;
  return labs.filter(l => !l.variant_of && reqsOf(l).some(t => t.kind === "module" && size(t.ref) > 0))
    .map(l => ({ lab: l, mod: reqsOf(l).find(t => t.kind === "module" && size(t.ref) > 0).ref }))
    .sort((a, b) => size(a.mod) - size(b.mod))[0];
}

test("a lesson's Before you start box shows what it builds on, met once done", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const { lab, mod } = pick(labs);
  const who = await api.add(request, "Prereq Tester");
  await page.addInitScript(id => localStorage.setItem("pyite-profile", id), who.id);
  await page.goto(`/#${lab.id}`);
  const box = page.locator(".md .prereqs");
  await expect(box).toBeVisible();
  await expect(box.locator(".pr")).toHaveCount(new Set(reqsOf(lab).map(t => t.kind + t.ref)).size);
  const modTitle = labs.find(l => l.module === mod).module_title || mod;
  const row = box.locator(".pr", { hasText: modTitle }).first();
  await expect(row.locator(".pm.todo")).toBeVisible();
  await expect(box).toContainText("A guide, not a gate");
  // finishing every lesson of that module marks it met, without a reload
  for (const l of labs.filter(x => x.module === mod && !x.variant_of))
    await request.post(`/api/profiles/${who.id}/labs/${l.id}`, { data: { action: "done" } });
  await page.reload();
  await expect(box.locator(".pr", { hasText: modTitle }).first().locator(".pm.ok")).toBeVisible();
  // the module row's tooltip on the home page says so too
  await page.goto("/");
  const all = page.locator("#home .mall[data-open='1']");
  if (await all.count()) await all.click();
  const mrow = page.locator(`#home .mrow[data-m="${lab.module}"]`);
  await expect(mrow).toHaveAttribute("title", new RegExp(`Builds on: .*${modTitle} ✓`));
  await expect(mrow.locator(".mreq")).toHaveAttribute("title", new RegExp(`${modTitle} ✓`));
  await expect(mrow.locator(".mreq")).toHaveText(/⚑ \d+ to do|✓ ready/);
  await api.remove(request, who.id);
});

test("an area's prerequisites in other areas get one line; a module badge opens the first not met", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const areaOfMod = m => (labs.find(l => l.module === m) || {}).area;
  const cross = labs.find(l => !l.variant_of && (l.module_requires || []).some(t => t.kind === "module" && areaOfMod(t.ref) && areaOfMod(t.ref) !== l.area));
  const t = cross.module_requires.find(t => t.kind === "module" && areaOfMod(t.ref) && areaOfMod(t.ref) !== cross.area);
  const who = await api.add(request, "Area Tester");
  await page.addInitScript(id => localStorage.setItem("pyite-profile", id), who.id);
  await page.goto("/");
  await expect(page.locator("#home .msum").first()).toContainText("labs done");   // the learner's dashboard is drawn
  await page.locator("#home .mall[data-open='1']").click();
  const title = labs.find(l => l.module === t.ref).module_title || t.ref;
  await expect(page.locator(`#home .mareq[data-a="${cross.area}"]`)).toContainText(title);
  const badge = page.locator(`#home .mrow[data-m="${cross.module}"] .mreq`);
  await expect(badge).toHaveText(/⚑ \d+ to do/);
  await badge.click();
  await expect(page.locator("#drawer")).toHaveClass(/open/);
  await api.remove(request, who.id);
});

test("without a learner the box lists prerequisites with no marks", async ({ page, request }) => {
  const labs = await (await request.get("/api/labs")).json();
  const { lab } = pick(labs);
  await page.goto(`/#${lab.id}`);
  await expect(page.locator(".md .prereqs .pm.muted").first()).toBeVisible();
  await expect(page.locator(".md .prereqs .pm.ok, .md .prereqs .pm.todo")).toHaveCount(0);
});
