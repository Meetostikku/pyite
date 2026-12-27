// Video-mode fixes found by the first reading videos (Dec 21): #1255–#1259.
import { test, expect } from "@playwright/test";

test.beforeEach(async ({ page }) => { await page.goto("/"); await page.waitForFunction(() => typeof markOne === "function"); });

test("a mark names a stage node by its label or its id, though the caption reads 'id · label' (#1257)", async ({ page }) => {
  const lit = await page.evaluate(() => {
    const root = document.createElement("div");
    root.innerHTML = `<svg><g class="node"><text>def · role defaults</text></g><g class="node"><text>grp · group file</text></g></svg>`;
    document.body.appendChild(root);
    const out = [markOne(root, "role defaults"), markOne(root, "grp"), markOne(root, "defaults")];
    root.remove(); return out;
  });
  expect(lit).toEqual([1, 1, 0]);
});

test("a step after a section with no play block takes its own section's title (#1255)", async ({ page }) => {
  const titles = await page.evaluate(() => {
    const md = document.createElement("div");
    md.innerHTML = `<h2>Concepts for this lesson</h2><ul><li>term</li></ul>
      <h2>The whole order</h2><p>Text.</p><div class="playstep" data-src="say: The order."></div>`;
    if (!lab) lab = {id: "t", title: "T", nodes: [{id: "r1"}]};   // no lab opened on this page
    return playSteps(md).map(s => s.title);
  });
  expect(titles).toEqual(["The whole order"]);
});

test("code in a zoomed video table scales with the table, and card cells wrap long words (#1256, #1259)", async ({ page }) => {
  const r = await page.evaluate(() => {
    document.body.classList.add("video");
    const main = document.createElement("div"); main.id = "vmain";
    main.innerHTML = `<table class="vfig"><tr><td><code>group_vars/all</code></td></tr></table>
      <div class="show"><table style="width:120px"><tr><td>group_vars/webservers_and_more</td><td>9000</td></tr></table></div>`;
    document.body.appendChild(main);
    const code = parseFloat(getComputedStyle(main.querySelector("code")).fontSize);
    const cell = main.querySelector(".show td"); const fits = cell.scrollWidth <= cell.clientWidth + 1;
    main.remove(); document.body.classList.remove("video"); return {code, fits};
  });
  expect(r.code).toBeGreaterThan(20);
  expect(r.fits, "the long word wraps inside its cell").toBe(true);
});

test("a show step on a scene card fills the video frame, in a reading with no topology (#1333)", async ({ page }) => {
  const r = await page.evaluate(async () => {
    for (const id of ["vstage", "vmain", "vside"]) if (!document.getElementById(id)) {
      const d = document.createElement("div"); d.id = id; (id === "vstage" ? document.body : document.getElementById("vstage")).appendChild(d);
    }
    const card = document.createElement("div"); card.className = "show scenecard"; card.innerHTML = `<div class="t">▶ A scene</div>`;
    document.body.appendChild(card);
    lab = {id: "t", title: "T", type: "reading", nodes: []};
    let err = null;
    try { const s = {show: card, say: "A sentence."}; await videoView(s, {sent: 0, steps: [s], i: 0}, "before"); } catch (e) { err = String(e); }
    return {err, inMain: card.parentElement && card.parentElement.id, stage: document.getElementById("vstage").className};
  });
  expect(r.err).toBeNull();
  expect(r.inMain).toBe("vmain");
  expect(r.stage).toContain("v-card");
});

test("a scene card taller than the video frame shrinks to fit, and is full size again in the workbook (#1335)", async ({ page }) => {
  const r = await page.evaluate(async () => {
    for (const id of ["vstage", "vmain", "vside"]) if (!document.getElementById(id)) {
      const d = document.createElement("div"); d.id = id; (id === "vstage" ? document.body : document.getElementById("vstage")).appendChild(d);
    }
    document.body.classList.add("video");
    const main = document.getElementById("vmain"); main.style.height = "600px";
    const card = document.createElement("div"); card.className = "show scenecard";
    card.innerHTML = `<div class="t">▶ Tall</div><div class="scenebox"><div style="height:1500px"></div></div>`;
    document.body.appendChild(card);
    lab = {id: "t", title: "T", type: "reading", nodes: []};
    const s = {show: card, say: "A sentence."}; await videoView(s, {sent: 0, steps: [s], i: 0}, "before");
    const z = parseFloat(card.style.zoom) || 1, fits = card.scrollHeight * z <= main.clientHeight;
    vclear(); const back = card.style.zoom;
    document.body.classList.remove("video"); main.style.height = "";
    return {z, fits, back};
  });
  expect(r.z).toBeLessThan(1);
  expect(r.fits).toBe(true);
  expect(r.back).toBe("");
});

test("in video mode a removed card-table row shows as it was removed, not with its key's later value (#1377)", async ({ page }) => {
  const gone = await page.evaluate(() => {
    const spec = {title: "t", tables: {fdb: {columns: ["MAC", "port", "type"], rows: [["srv", "p1", "dynamic"]]}},
      simulate: [{caption: "ages out", tables: {fdb: {del: ["srv"]}}}, {caption: "static", tables: {fdb: {set: [["srv", "p1", "static"]]}}}]};
    document.body.classList.add("video");
    const sim = {spec, k: 1, shown: SIMSTEPS.stateAt(spec, 1)};
    const box = document.createElement("div"); box.innerHTML = simCardHtml(sim);
    document.body.classList.remove("video");
    return [...box.querySelectorAll(".simtab tr.gone")].map(tr => tr.textContent);
  });
  expect(gone).toEqual(["srvp1dynamic"]);
});
