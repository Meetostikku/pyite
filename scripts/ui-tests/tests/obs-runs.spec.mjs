// The Observability area's five Runs (workload: probes, #1847), each shown with the numbers real runs measured.
// obs-runs-fixture.json holds, per lab, run results built with probes.py's own code (samples, tiles) from the
// dispatcher captures named in each run's "capture", with the lab's tiles, chart and verdict as on this branch.
// The test server runs no containers, so /measure is stood in for: one run at a time, each checked for its tiles
// and a verdict whose every {placeholder} was filled.
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const RUNS = JSON.parse(readFileSync(new URL("./obs-runs-fixture.json", import.meta.url), "utf8"));

// lab id -> one entry per fixture run, in order: the verdict's head as the viewer must write it, and tile texts
const WANT = {
  "syslog-pipeline-transport": [
    { say: "44 of 1,000 lines never reached logs over UDP, with 5 % loss on relay–logs.", tiles: ["44", "4.4%"] },
    { say: "All 1,000 lines reached logs over TCP, through 5 % loss on relay–logs.", tiles: ["0"] }],
  "snmp-scale-poll": [
    { say: "With max-repetitions 1, GetBulk works like GetNext: 182 packets for 90 values, 54 ms a walk.", tiles: ["54 ms", "182", "90"] },
    { say: "With max-repetitions 1, GetBulk works like GetNext: 182 packets for 90 values, 1.10 s a walk with 10 ms added toward nms.", tiles: ["1.10 s", "182"] },
    { say: "90 values in 8 packets (25 per response), 59 ms a walk.", tiles: ["59 ms", "8"] },
    { say: "90 values in 8 packets (25 per response), 339 ms a walk with 50 ms added toward nms.", tiles: ["339 ms"] }],
  "snmp-scale-traps": [
    { say: "Every trap and every inform reached nms, with 0 % loss toward it.", tiles: ["1.00 s"] },
    { say: "10 of 40 traps never reached nms, and 0 of 40 informs, with 30 % loss toward it.", tiles: ["10", "17.0 s"] }],
  "flow-edge-timeouts": [
    { say: "The 30-second transfer arrived as 3 records, the first 15.8 s after it began: one per active timeout (15 s).", tiles: ["3", "15.8 s", "15.5 s"] },
    { say: "The 30-second transfer arrived as 2 record(s), the first 65 s after it began: nothing cut it while it ran, and its records still waited for the active timeout (60 s).", tiles: ["2", "65 s", "13.8 s"] }],
  "flow-edge-sampling": [
    { say: "At 1 in 10, the 5,000-packet flows came out within 7.5%, the 5-packet ones off by 100%: only 50% of them had a record at all.", tiles: ["7.5%", "100%", "50%"] },
    { say: "At 1 in 100, the 5,000-packet flows came out within 8%, the 5-packet ones off by 190%: only 5% of them had a record at all.", tiles: ["8%", "190%", "5%"] }],
};

for (const [lab, wants] of Object.entries(WANT)) {
  wants.forEach((want, i) => {
    const run = RUNS[lab][i];
    test(`${lab}: ${run.levers.map(l => `${l.label} ${l.text}`).join(", ")} shows the measured numbers`, async ({ page }) => {
      await page.route(`**/api/labs/${lab}/measure`, r => r.fulfill({ json: { job: {}, now: 0, results: [run] } }));
      await page.goto(`/viewer.html#${lab}`);
      for (const l of run.levers) await expect(page.locator("#rvStrip")).toContainText(l.label);
      await expect(page.locator(".cv-tiles .cv-tile")).toHaveCount(run.tiles.filter(t => t.show !== false).length);
      for (const t of want.tiles) await expect(page.locator(".cv-tiles")).toContainText(t);
      const head = page.locator(".cv-why summary");
      const re = new RegExp(`^${want.say.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}( Why)?$`);   // the summary's own Why toggle
      await expect(head).toHaveText(re);
      await head.click();
      await expect(page.locator(".cv-why")).not.toContainText("{");
      await expect(page.locator(".cv-tiles")).not.toContainText("–");
    });
  });
}
