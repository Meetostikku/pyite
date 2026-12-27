// The viewer's Runs tab: the lever strip on top, measured runs per class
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

// Runs declared in data (workload: probes, #1476): basics-dns times five lookups. The tiles, the first verdict
// rule that holds, the chart, pin and compare, and the DNS ladder as a second mode. Shaped like real runs (Dec 23).
const DNS = "basics-dns";
const dig = (t, ms, ttl) => ({ t, ok: true, v: { query_ms: ms, ttl, ok: 1, rc: 0, elapsed_ms: 120 } });
const dnsRun = (id, delay, first, rest, ttl0) => ({ id, kind: "probes", started: 1765000000 + id, seconds: 6,
  measured_on: "client asking resolver", values: { cache: "empty", delay },
  levers: [{ id: "cache", label: "Resolver's cache", value: "empty", text: "Emptied first" }, { id: "delay", label: "Delay on ns1's replies", value: delay, text: `${delay} ms` }],
  steps: [], probes: [{ id: "ask", label: "client asks resolver for www.pyite.lab", node: "client", out: ";; Query time: 1 msec",
    samples: [dig(0, first, ttl0), ...rest.map((ms, i) => dig(i + 1, ms, ttl0 - i - 1))] }],
  tiles: [{ id: "first", label: "First answer", unit: "ms", better: "lower", value: first },
    { id: "cached", label: "The four after it", unit: "ms", better: "lower", value: rest.reduce((a, b) => a + b, 0) / rest.length },
    { id: "ttl0", label: "TTL of the first answer", unit: "s", value: ttl0 }, { id: "answered", label: "Answered", value: 5 }],
  chart: { kind: "series", title: "Each lookup's Query time", probe: "ask", metrics: ["query_ms"], unit: "ms", labels: ["Query time"] },
  verdict: [{ if: "answered < 5", say: "Only {answered} of 5 lookups got an answer." },
    { if: "ttl0 < 300", say: "Every answer came from the resolver's cache, the first one too: {first}." },
    { if: "first > 2 * cached", say: "The first answer took {first}; the four after it came from the resolver's cache in {cached}.",
      why: ["ns1's replies were delayed by {lever.delay}: only the first lookup waited for ns1."] },
    { say: "The first answer took {first}, the four after it {cached} on average." }] });

test("Runs declared in data: tiles, a verdict from the lab's rules, a chart, pin and compare, and the ladder beside", async ({ page }) => {
  await page.route(`**/api/labs/${DNS}/measure`, r => r.fulfill({ json: { job: {}, now: 0, results: [
    dnsRun(1, 0, 9, [0, 1, 4, 0], 300), dnsRun(2, 100, 138, [0, 1, 4, 0], 300)] } }));
  await page.goto(`/viewer.html#${DNS}`);
  await expect(page.locator("#rvStrip")).toContainText("Resolver's cache");
  await expect(page.locator("#rvStrip")).toContainText("Delay on ns1's replies");
  await expect(page.locator(".cv-tiles .cv-tile")).toHaveCount(4);
  await expect(page.locator(".cv-tiles")).toContainText("138 ms");
  await expect(page.locator(".cv-why summary")).toContainText("The first answer took 138 ms; the four after it came from the resolver's cache in 1.3 ms.");
  await page.locator(".cv-why summary").click();
  await expect(page.locator(".cv-why")).toContainText("delayed by 100 ms");
  await expect(page.locator(".cv-chart polyline")).toHaveCount(1);
  await page.locator("#rvPick").selectOption({ index: 0 });
  await page.locator("#rvPin").click();
  await page.locator("#rvPick").selectOption({ index: 1 });
  await expect(page.locator(".cv-tiles")).toContainText("pinned: 9.0 ms");
  await expect(page.locator(".cv-tile[data-tile=first] .rv-worse")).toHaveCount(1);   // 138 ms against 9 ms: worse
  await expect(page.locator(".rv-levs")).toContainText("(pinned: 0 ms)");
  await expect(page.locator(".cv-chart polyline.pin")).toHaveCount(1);
  await expect(page.locator(".cv-why")).toContainText("Against the pinned run: Delay on ns1's replies: 0 ms → 100 ms.");
  // the lab's DNS ladder stays: a second mode beside the runs
  await page.locator("#rvModes button[data-m=ladder]").click();
  await expect(page.locator("#rvModes button[data-m=ladder]")).toHaveClass(/on/);
  await expect(page.locator(".cv-tiles")).toHaveCount(0);
  await page.locator("#rvModes button[data-m=runs]").click();
  await expect(page.locator(".cv-tiles .cv-tile")).toHaveCount(4);
});

// The host-state pilot (#1477): logs-performance-cpu-memory's Live panel and a run's tiles, bars-free.
const PERF = "logs-performance-cpu-memory";
test("Host state: the Live panel polls srv1's units, and an out-of-memory run says so", async ({ page }) => {
  let n = 0;
  await page.route(`**/api/labs/${PERF}/hoststate`, r => { n += 1; r.fulfill({ json: { up: true, now: 1765000000 + 2 * n, probes: [
    { id: "load", label: "pyite-load", node: "srv1", state: { units: ["pyite-load"] }, ok: false, v: { "pyite-load.active": 0, "pyite-load.state": "inactive (dead)" } },
    { id: "srv1", label: "srv1", node: "srv1", state: { units: ["cachesvc"], load: true }, ok: true,
      v: { "cachesvc.active": 1, "cachesvc.state": "active (running)", "cachesvc.mem_mib": 40 + n, "cachesvc.cpu_s": 1 + 0.02 * n, "cachesvc.restarts": 3, load1: 0.5, cpus: 4, mem_avail_mib: 2000 } }] } }); });
  const oomRun = { id: 5, kind: "probes", started: 1765000005, seconds: 14, values: { hold: 60, mem: 40, cpu: 100 },
    levers: [{ id: "hold", label: "Memory the load holds", value: 60, text: "60 MiB" }, { id: "mem", label: "MemoryMax=", value: 40, text: "40 MiB" }, { id: "cpu", label: "CPUQuota=", value: 100, text: "100 %" }],
    steps: [{ id: "start", label: "pyite-load starts", node: "srv1", at: 1, t: 1.0, rc: 0 }],
    probes: [{ id: "load", label: "pyite-load", node: "srv1", samples: [{ t: 0, ok: false, v: { "pyite-load.oom_ended": 1, ok: 0 } }], out: "" }],
    tiles: [{ id: "cpu_used", label: "Processor", unit: "%", value: 0 }, { id: "mem_peak", label: "Memory, at most", unit: "MiB", value: null },
      { id: "oom", label: "Ended by the out-of-memory killer", value: 1 }, { id: "ran", label: "Seconds it ran", unit: "s", value: 0 }, { id: "quota", label: "CPUQuota=", unit: "%", value: 100 }],
    chart: { kind: "series", probe: "load", metrics: ["pyite-load.mem_mib"], unit: "MiB" },
    verdict: [{ if: "oom >= 1 and mem_peak is present", say: "The out-of-memory killer ended the load: it needed more than MemoryMax={lever.mem}." },
      { if: "oom >= 1", say: "The out-of-memory killer ended the load within its first second: {lever.hold} doesn't fit under MemoryMax={lever.mem}." }] };
  await page.route(`**/api/labs/${PERF}/measure`, r => r.fulfill({ json: { job: {}, now: 0, results: [oomRun] } }));
  await page.goto(`/viewer.html#${PERF}`);
  await expect(page.locator("#rvLive")).toBeVisible();
  await expect(page.locator("#rvLive tr[data-unit=cachesvc]")).toContainText("active (running)");
  await expect(page.locator("#rvLive tr[data-unit=pyite-load]")).toContainText("inactive (dead)");
  await expect(page.locator("#rvLive")).toContainText("on 4 processors");
  await expect.poll(() => n, { timeout: 8000 }).toBeGreaterThan(2);                    // polled again and again
  await expect(page.locator("#rvLive tr[data-unit=cachesvc] .rv-spark")).toHaveCount(2); // memory and processor, over time
  await expect(page.locator(".cv-why summary")).toContainText("ended the load within its first second: 60 MiB doesn't fit under MemoryMax=40 MiB");
  await expect(page.locator(".cv-tile[data-tile=mem_peak]")).toContainText("none");
  await page.locator("#vViews button[data-v=path]").click();
  const before = n;
  await page.waitForTimeout(4500);
  expect(n - before).toBeLessThanOrEqual(1);   // no polling while the tab is hidden
});

// One task done two ways (workload: method, #1577): measured from system records only. The tiles, the commands
// typed in order with the failed one marked, pin and compare, and a waiting strip with no seconds in it.
test("Method runs: tiles from the records, the commands typed, and no time of the learner's anywhere", async ({ page }) => {
  const lev = { levers: [{ id: "method", kind: "knob", label: "Method", default: "hand", value: "hand",
    choices: [{ value: "hand", label: "Runbook by hand" }, { value: "workflow", label: "Workflow" }] }],
    note: null, form: "runs", run: null, measures: true, live: false, workload: "method", seconds: null,
    prompt: "Do the task now: drain edge2, then restore it." };
  const mrun = (id, how, typed, failed, lost) => ({ id, kind: "method", started: 1765000000 + id, finished: true,
    values: { method: how }, levers: [{ id: "method", label: "Method", value: how, text: how === "hand" ? "Runbook by hand" : "Workflow" }],
    measured_on: "ctl's command log and cust1's probes",
    logs: [{ id: "you", label: "Typed on ctl", node: "ctl", found: true, typed, failed, more: 0,
      entries: [{ cmd: "ssh edge2", rc: 0 }, { cmd: "vtysh -c 'conf t'", rc: failed ? 1 : 0 }] }],
    customers: [{ id: "cust1", label: "cust1", node: "cust1", found: true, probes: 120, failed: lost, failed_seconds: lost }],
    drained: { node: "edge2", seconds: 40, spells: 1, seen: true }, steps: [], probes: [],
    tiles: [{ id: "typed", label: "Commands typed", value: typed, better: "lower" }, { id: "failed", label: "Commands that failed", value: failed, better: "lower" },
      { id: "lost", label: "Probes lost", value: lost, better: "lower" }, { id: "done", label: "Task done", value: 1, show: false }],
    chart: { kind: "bars", title: "Against the pinned run", tiles: ["typed", "failed", "lost"] },
    verdict: [{ if: "lost > 0", say: "Customers lost {lost} probes with {lever.method}." }, { say: "No customer lost a probe; {typed} commands typed." }] });
  let job = {};
  await page.route(`**/api/labs/${PERF}/levers`, r => r.fulfill({ json: lev }));
  await page.route(`**/api/labs/${PERF}/measure`, r => r.fulfill({ json: { job, now: 0,
    results: [mrun(1, "hand", 9, 1, 4), mrun(2, "workflow", 1, 0, 0)] } }));
  await page.goto(`/viewer.html#${PERF}`);
  await expect(page.locator("#rvStrip")).toContainText("Method");
  await expect(page.locator(".cv-tiles .cv-tile")).toHaveCount(3);
  await expect(page.locator(".cv-why summary")).toContainText("No customer lost a probe; 1 commands typed.");
  await expect(page.locator("#rvBody")).toContainText("Never your time.");
  await page.locator("#rvPick").selectOption({ index: 0 });
  await expect(page.locator(".cv-why summary")).toContainText("Customers lost 4 probes with Runbook by hand.");
  await page.locator(".rv-log summary").click();
  await expect(page.locator(".rv-cmdlist li")).toHaveCount(2);
  await expect(page.locator(".rv-cmdlist li.bad")).toContainText("exit 1");
  await page.locator("#rvPin").click();
  await page.locator("#rvPick").selectOption({ index: 1 });
  await expect(page.locator(".cv-tiles")).toContainText("pinned: 9");
  await expect(page.locator(".rv-bars rect.pin")).toHaveCount(3);
  await expect(page.locator("#rvBody")).not.toContainText(/\d+ s\b/);   // no window length, no learner's time
  // a run going on: the strip waits for the task and counts nothing
  job = { state: "running", task: true, note: "Do the task now: drain edge2, then restore it.", started: 0, t0: 0 };
  await page.reload();
  await expect(page.locator("#rvStrip .rv-prog.task")).toHaveCount(1);   // a full, faded bar: no countdown
  await page.waitForTimeout(1500);                                         // a poll or two
  await expect(page.locator("#rvStrip")).not.toContainText(/\d+ s\b/);
});
