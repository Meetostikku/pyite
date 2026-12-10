// The viewer's Runs tab (docs/VISUALIZATION_PLAN.md §9.1): the lever strip on top, measured runs per class
// below, pin and compare; TCP's ladder and Results under the same tab. The test server runs no containers,
// so a lab's measured runs (/measure) are stood in for with the shape of a real QoS run.
import { test, expect } from "./fixtures.mjs";

const QOS = "qos-queuing-aqm";
const cls = (id, label, off, got, avg, drops = 0) => ({ id, label, detail: `source ${id}`, offered_mbit: off, delivered_mbit: got,
  delay: { avg_ms: avg, max_ms: avg * 1.2, series: [[0, 0], [1000, avg], [2000, avg]] }, drops: { queue: drops, police: 0 }, marks: 0, probes: { sent: 60, lost: 0 } });
const run = (id, sched, be) => ({ id, kind: "classes", started: 1765000000 + id, seconds: 10, lead: 1, measured_on: "r1's egress interface eth2",
  levers: [{ id: "sched", label: "Scheduler", value: sched, text: sched }],
  classes: [cls("voice", "Voice · EF", 0.1, 0.1, 1.6), cls("video", "Video · AF41", 5, 3.7, 286, 990), be] });

test("QoS: the lever strip, a verdict, one row per class, and pin and compare", async ({ page }) => {
  await page.route(`**/api/labs/${QOS}/measure`, r => r.fulfill({ json: { job: {}, now: 0, results: [
    run(1, "ETS", cls("be", "Best effort", 10, 1.46, 38, 46)), run(2, "Strict priority", cls("be", "Best effort", 10, 0, 8300, 60))] } }));
  await page.goto(`/viewer.html#${QOS}`);
  await expect(page.locator("#vViews")).toContainText("Experiments");
  await expect(page.locator("#rvStrip")).toContainText("Scheduler");
  await expect(page.locator("#rvStrip")).toContainText("Start the lab to use the levers.");
  await expect(page.locator("#rvRun")).toBeDisabled();
  await expect(page.locator(".cv-why summary")).toContainText("Best effort was starved: Video · AF41 was served first");
  await expect(page.locator(".rv-table tbody tr")).toHaveCount(3);
  await page.locator("#rvPick").selectOption({ index: 0 });
  await page.locator("#rvPin").click();
  await page.locator("#rvPick").selectOption({ index: 1 });
  await expect(page.locator(".rv-table")).toContainText("pinned: 1.46 Mbit/s");
  await expect(page.locator(".rv-levs")).toContainText("(pinned: ETS)");
  await expect(page.locator(".cv-chart polyline.pin")).toHaveCount(3);
});

test("TCP: Connections now live under Runs, with the netem levers on the strip", async ({ page }) => {
  await page.goto("/viewer.html#tcp-network-conditions");
  await expect(page.locator("#vViews button[data-v=runs]")).toHaveClass(/on/);
  for (const l of ["Delay", "Jitter", "Loss", "Rate"]) await expect(page.locator("#rvStrip")).toContainText(l);
  await expect(page.locator("#rvBody")).toContainText(/No TCP connection|Loading/);
  await page.locator("#vViews button[data-v=path]").click();
  await expect(page.locator("#vRuns")).toBeHidden();
});

// Convergence runs (§9.2): four tiles, the verdict with Why, the event strip from the fault to traffic back,
// the pinned run grey under it. Shaped like real runs on ospf-convergence-bfd (Dec 6).
const OSPF = "ospf-convergence-bfd";
const conv = (id, bfd, det, down, back) => ({ id, kind: "convergence", protocol: "ospf", started: 1765000000 + id, seconds: 50,
  fault: { label: "r1–r2 goes silent (carrier stays up)" }, probe: { node: "h1", dst: "192.168.2.10" },
  levers: [{ id: "bfd", label: "BFD on r1–r2–r4", role: "bfd", value: bfd.toLowerCase(), text: bfd }],
  tiles: { downtime_s: down, lost: Math.round(down * 100), sent: 600, back: true, detected_ms: det, flooded_ms: 1.4 },
  detection: { t_ms: det, by: bfd === "On" ? "bfd" : "timer", node: "r2" }, flooded: { ms: 1.4, of: "r2's Router-LSA", all: true },
  floods: [{ label: "r2's Router-LSA", seq: "0x8000001c", origin: "r2", t_ms: det, receipts: [{ node: "r4", t_ms: det }, { node: "r3", t_ms: det + 0.2 }, { node: "r1", t_ms: det + 1.4 }], missing: [] }],
  timers: { r2: { dead_s: 40, ...(bfd === "On" ? { bfd: { remote_tx_ms: 1000, remote_mult: 3, detect_ms: 3000 } } : {}) } },
  spf: { r2: { runs: 2 }, r4: { runs: 2 } },
  events: [{ t_ms: 0, kind: "fault", text: "r1–r2 goes silent", src: "the run's own clock" },
    { t_ms: det, kind: "adj", node: "r2", text: "OSPF neighbor 10.255.0.1 down on r2", src: "r2's FRR log" },
    { t_ms: det, kind: "flood", node: "r2", text: "r2 floods Router-LSA seq 0x8000001c", src: "recorder" },
    { t_ms: det + 0.2, kind: "receipt", node: "r4", text: "r4 has it", src: "recorder" },
    { t_ms: det + 12, kind: "route", node: "r4", text: "r4: route 192.168.1.0/24 via 10.0.4.0", src: "ip monitor route on r4" },
    { t_ms: det + 360, kind: "spf", node: "r4", text: "SPF on r4", src: "show ip ospf json" },
    { t_ms: back, kind: "back", text: "traffic back", src: "the probe" }, { t_ms: back + 2000, kind: "restore", text: "fault repaired", src: "clock" }] });

test("OSPF convergence: tiles, verdict, event strip, pin and compare", async ({ page }) => {
  await page.route(`**/api/labs/${OSPF}/measure`, r => r.fulfill({ json: { job: {}, now: 0, results: [
    conv(1, "Off", 38100, 38.4, 38600), conv(2, "On", 2808, 2.91, 3329)] } }));
  await page.goto(`/viewer.html#${OSPF}`);
  await expect(page.locator("#rvStrip")).toContainText("BFD on r1–r2–r4");
  await expect(page.locator("#rvStrip")).toContainText("Failure");
  await expect(page.locator(".cv-tiles .cv-tile")).toHaveCount(4);
  await expect(page.locator(".cv-tiles")).toContainText("2.81 s");
  await expect(page.locator(".cv-why summary")).toContainText("BFD noticed the failure in 2.81 s");
  await expect(page.locator(".rv-strip-svg .rv-ev")).not.toHaveCount(0);
  await expect(page.locator(".rv-events")).toContainText("r2 floods Router-LSA");
  await expect(page.locator(".rv-events")).toContainText("▸ r1");
  await page.locator("#rvPick").selectOption({ index: 0 });
  await page.locator("#rvPin").click();
  await page.locator("#rvPick").selectOption({ index: 1 });
  await expect(page.locator(".cv-tiles")).toContainText("pinned: 38.1 s (dead interval)");
  await expect(page.locator(".cv-why summary")).toContainText("without it the dead interval took 38.1 s");
  await expect(page.locator(".rv-strip-svg .rv-ev.pin")).not.toHaveCount(0);
  await page.locator("#rvReplay").click();
  await expect(page.locator("#rvCursor")).toHaveAttribute("visibility", "visible");
});

// the y labels of a chart fit inside it: "9.8 Mbit/s" was cut at the left edge (#70)
test("chart y-axis labels are not clipped at the left edge", async ({ page }) => {
  await page.goto("/viewer.html#tcp-network-conditions");
  await expect(page.locator("#vViews button[data-v=runs]")).toHaveClass(/on/);
  const lefts = await page.evaluate(() => {
    const box = document.createElement("div");
    box.style.cssText = "position:fixed;left:0;top:0;width:600px;background:#fff;z-index:99999";
    const pts = [[0, 0], [1000, 9.8], [2000, 9.1]];
    box.innerHTML = RUNS.chart("Goodput", "Mbit/s", 600, 104, [{ pts, cls: "good" }])
      + RUNS.chart("Delay", "ms", 600, 170, [{ pts: [[0, 1], [1000, 8300]], cls: "q" }], { log: true });
    document.body.append(box);
    const out = [...box.querySelectorAll("text.cv-tick")].map(t => ({ text: t.textContent, x: t.getBBox().x }));
    box.remove();
    return out;
  });
  expect(lefts.map(l => l.text)).toContain("9.8 Mbit/s");
  for (const l of lefts) expect(l.x, `"${l.text}" starts inside the chart`).toBeGreaterThanOrEqual(0);
});
