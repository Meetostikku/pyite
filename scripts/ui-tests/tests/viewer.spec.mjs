// The big-lab viewer: opens from a big lab's page, shows the start-up checklist while
// the lab converges (the map fills in), then plays every flow with the packet inspector (arrived vs left).
// The test server runs no containers, so the lab's live state (/startup, /flows, /exec) is stood in for.
import { test, expect, STP, openLab } from "./fixtures.mjs";

const BIG = "big-three-data-centers";
const viewer = `/viewer.html#${BIG}`;

// a /startup answer: `up` decides which nodes are up, `ok` which baseline checks pass
function startup(lab, { up = () => true, ok = () => true, job = null } = {}) {
  const nodes = lab.nodes.map(n => n.id).filter(up);
  return {
    topo_up: nodes.length > 0, running: nodes.length > 0 && !job, job,
    nodes_up: nodes,
    bgp: Object.fromEntries(lab.nodes.filter(n => n.kind !== "host" && nodes.includes(n.id)).map(n => [n.id, [1, 1]])),
    checks: lab.checks.filter(c => c.baseline).map(c => ({ name: c.name, node: c.node, stage: c.stage, box: c.box, ok: ok(c), detail: "" })),
  };
}
async function standIn(page, lab, state) {
  await page.route(`**/api/labs/${BIG}/startup`, r => r.fulfill({ json: state.now }));
  await page.route(`**/api/labs/${BIG}/exec`, r => r.fulfill({ json: { rc: 0, out: `output of ${r.request().postDataJSON().cmd}` } }));
  await page.route(`**/api/labs/${BIG}/flows`, r => r.fulfill({ json: state.live || [] }));
  await page.route(`**/api/labs/${BIG}/packets*`, r => r.fulfill({ json: state.packets || [] }));
}

test("every lab's page offers the viewer; a big lab's is the main button", async ({ page }) => {
  await openLab(page, BIG);
  await expect(page.locator("#btnViewer")).toBeVisible();
  await expect(page.locator("#btnViewer")).toHaveClass(/primary/);
  await openLab(page, STP);
  await expect(page.locator("#btnViewer")).toBeVisible();
  await expect(page.locator("#btnViewer")).not.toHaveClass(/primary/);
});

test("stopped: the checklist says so, every box is dashed and the flows are locked", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await page.goto(viewer);
  await expect(page).toHaveTitle(/Three data centers across the Internet · viewer/);
  await expect(page.locator("#vSideBody")).toContainText("The lab is stopped");
  await expect(page.getByRole("button", { name: "Start the lab" })).toBeVisible();
  // every top-level box is drawn (closed, so its pods are inside it); none is started
  const top = lab.groups.filter(g => !g.parent).length;
  await expect(page.locator(".gbox")).toHaveCount(top);
  await expect(page.locator(".gbox.prog, .gbox.ready")).toHaveCount(0);
  await expect(page.locator('#vTabs button[data-tab="flows"]')).toHaveClass(/locked/);
  await page.locator('#vTabs button[data-tab="flows"]').click();
  await expect(page.locator('#vTabs button[data-tab="startup"]')).toHaveClass(/on/);
});

test("starting: the map fills in, box by box, and the flows unlock when every box is green", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  const job = { action: "start", state: "running", started: Date.now() / 1000 - 5 };
  const state = { now: startup(lab, { up: () => false, job }) };
  await standIn(page, lab, state);
  await page.clock.install();
  await page.goto(viewer);
  await expect(page.locator("#vSideBody")).toContainText("Deploying");
  await expect(page.locator(".gbox.prog, .gbox.ready")).toHaveCount(0);

  // DC1's nodes come up; its checks don't pass yet: DC1 is in progress, the rest not started
  const dc1 = lab.groups.find(g => g.id === "dc1");
  state.now = startup(lab, { up: n => dc1.members.includes(n), ok: () => false, job });
  await page.clock.runFor(3000);
  await expect(page.locator('.gbox[data-g="dc1"]')).toHaveClass(/prog/);
  await expect(page.locator('.gbox[data-g="dc2"]')).not.toHaveClass(/prog|ready/);
  await expect(page.locator("#vSideBody")).toContainText(`Routers up${dc1.members.filter(m => lab.nodes.find(n => n.id === m).kind !== "host").length}/`);

  // everything up, but the services checks still failing: the boxes holding them stay amber
  state.now = startup(lab, { ok: c => c.stage !== "services" });
  await page.clock.runFor(3000);
  await expect(page.locator('.gbox[data-g="dc1"]')).toHaveClass(/ready/);
  await expect(page.locator('.gbox[data-g="users"]')).toHaveClass(/prog/);
  await expect(page.locator("#vReady")).toHaveText(/converging/);

  // all green: ready, the Flows tab opens on its own with the first flow
  state.now = startup(lab);
  await page.clock.runFor(3000);
  await expect(page.locator("#vReady")).toHaveText(/network ready/);
  await expect(page.locator('#vTabs button[data-tab="flows"]')).toHaveClass(/on/);
  await expect(page.locator(".gbox.ready")).toHaveCount(await page.locator(".gbox").count());
  await expect(page.locator("#vStory li")).not.toHaveCount(0);
});

test("every flow plays hop by hop, with the inspector's arrived vs left at every hop", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await page.emulateMedia({ reducedMotion: "reduce" });   // content here; the animation has its own test
  await standIn(page, lab, { now: startup(lab) });
  await page.goto(viewer);
  await expect(page.locator("#vReady")).toHaveText(/network ready/);
  expect(lab.flows.length).toBe(7);   // six with real apps, one crafted (ADR-0015)
  for (const f of lab.flows) {
    await page.locator("#vFlow").selectOption(f.id);
    await expect(page.locator("#vStory li")).toHaveCount(f.story.length);
    await page.locator("#vRestart").click();
    for (let i = 0; i < f.hops.length; i++) {
      await expect(page.locator("#vHopLabel")).toHaveText(`hop ${i + 1} of ${f.hops.length} · ${f.hops[i].at}`);
      await expect(page.locator("#vHop .hopname")).toContainText(f.hops[i].at);
      if (i === 0) await expect(page.locator("#vHop .insp")).toContainText("Born here");
      else await expect(page.locator('#vHop .lyr[data-side="a"]')).not.toHaveCount(0);
      if (i === f.hops.length - 1) await expect(page.locator("#vHop .insp")).toContainText("Delivered");
      else await expect(page.locator('#vHop .lyr[data-side="l"]')).not.toHaveCount(0);
      // red for what this router popped, green for what it pushed or rewrote, as many as the flow says
      const p = f.hops[i].packet || {};
      if (i > 0) {
        await expect(page.locator("#vHop .lyr.pop")).toHaveCount((p.pop || []).length);
        await expect(page.locator("#vHop .lyr.push")).toHaveCount((p.push || []).length);
        await expect(page.locator("#vHop .lyr.rewrite")).toHaveCount((p.rewrite || []).length);
      }
      // the why commands sit in layer tabs (L2, L3, VXLAN...), one tab shown at a time: open each tab
      const whys = f.hops[i].why || [];
      if (whys.length) {
        let shown = "";
        for (const t of await page.locator("#vHop .ltabs button").allTextContents()) {
          await page.locator(`#vHop .ltabs button[data-ltab="${t}"]`).click();
          await expect(page.locator(`#vHop .ltabs button[data-ltab="${t}"]`)).toHaveClass(/sel/);
          shown += await page.locator("#vHop").innerText();
        }
        for (const w of whys) expect(shown).toContain(w.shows);
      }
      await page.keyboard.press("ArrowRight");
    }
  }
});

test("a story step jumps the packet; a layer opens its real fields; the why commands run on the node", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  // the flow seen live on ISP-A's core link, with its last packet there, as the capture thread decodes it
  const L = (proto, title, f) => ({ proto, title, fields: Object.entries(f) });
  const live = [{ id: "10.1.10.12>10.2.10.12>TCP/5432", src: "10.1.10.12", dst: "10.2.10.12", proto: "TCP/5432", pps: 4, control: false,
    hops: [{ link: "ispa-pe1:eth1--ispa-pe2:eth1", dir: "ab", pps: 4, encap: "MPLS [80]" }] }];
  const packets = [{ link: "ispa-pe1:eth1--ispa-pe2:eth1", dir: "ab", t: 0, age: 0.4, same: true, packet: "IPv4 id 0x1a2b · TCP seq 4158971128", layers: [
    L("eth", "Ethernet a → b", { Source: "aa:c1:ab:67:3b:4d", Destination: "aa:c1:ab:56:a9:58" }),
    L("mpls", "MPLS label 80", { Label: "80", "Traffic class": "0", "Bottom of stack": "1", TTL: "63" }),
    L("ipv4", "IPv4 10.101.255.1 → 10.102.255.1", { Source: "10.101.255.1", Destination: "10.102.255.1", TTL: "63", Identification: "0x981f", "Total length": "316" })] }];
  await standIn(page, lab, { now: startup(lab), live, packets });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication");
  await page.locator("#vStory li", { hasText: "ISP-A sees" }).click();
  await expect(page.locator("#vHopLabel")).toHaveText("hop 5 of 11 · ispa-pe1");
  await expect(page.locator("#vStory li.on")).toContainText("ISP-A sees");
  // each layer carries its real values; the clicked one shows all of them, and where they were captured
  await expect(page.locator("#vHop .lyr.push", { hasText: "mpls" }).locator(".real")).toHaveText("label 80 · TTL 63 · S 1");
  await page.locator("#vHop .lyr.push", { hasText: "mpls" }).click();
  await expect(page.locator("#vHop .fields h5")).toHaveText("MPLS label 80");
  await expect(page.locator("#vHop .fields")).toContainText("Captured leaving by ispa-pe1 eth1 (to ispa-pe2)");
  await expect(page.locator("#vHop .fields")).toContainText("The same packet at every hop: IPv4 id 0x1a2b · TCP seq 4158971128");
  await expect(page.locator("#vSnap")).toContainText("following IPv4 id 0x1a2b");
  await expect(page.locator("#vHop .fields tr", { hasText: "TTL" })).toContainText("63");
  // a layer with no captured packet says so, nothing made up
  await page.locator('#vHop .lyr[data-side="a"]').first().click();
  await expect(page.locator("#vHop .fields")).toContainText("No packet of this flow seen on that link");
  await expect(page.locator("#vHop pre").first()).toContainText("output of show bgp vrf corp");
});

// crafted traffic (ADR-0015): the packet followed by its sequence number, loss per link (user, 2026-12-01:
// header, a red label on the map only where packets were lost, and the counts at the hop)
test("a crafted flow: following seq N, a red loss label on the link that lost packets, counts at the hop", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  const ok = { first: 180, last: 229, expected: 50, seen: 50, lost: 0, reordered: 0 };
  const bad = { first: 180, last: 229, expected: 50, seen: 47, lost: 3, reordered: 0 };
  const live = [{ id: "10.1.10.12>10.2.10.12>UDP/7001", src: "10.1.10.12", dst: "10.2.10.12", proto: "UDP/7001", pps: 5, control: false,
    tg: "replication-probe", hops: [
      { link: "dc1-border1:eth3--ispa-pe1:eth3", dir: "ab", pps: 5, encap: "VXLAN vni 50001", seq: ok },
      { link: "ispa-pe1:eth1--ispa-pe2:eth1", dir: "ab", pps: 5, encap: "MPLS [80]", seq: bad }] }];
  const L = (proto, title, f) => ({ proto, title, fields: Object.entries(f) });
  const packets = [{ link: "ispa-pe1:eth1--ispa-pe2:eth1", dir: "ab", t: 0, age: 0.2, same: true, packet: "seq 228", tg: "replication-probe",
    layers: [L("eth", "Ethernet a → b", { Source: "a", Destination: "b" }), L("pyite", "PYITE marker: flow 0x1, seq 228", { Sequence: "228" })] }];
  await standIn(page, lab, { now: startup(lab), live, packets });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication-probe");
  await expect(page.locator("#vSideBody")).toContainText("crafted · 5 pkt/s");
  await expect(page.locator("#vSnap")).toContainText("following seq 228 (crafted flow replication-probe)");
  // one red label: the link that lost packets, not the one that didn't
  await expect(page.locator("text.losslbl")).toHaveCount(1);
  await expect(page.locator("text.losslbl")).toHaveText(/^−3 · 6%/);   // then its tooltip: the counts
  await page.evaluate(() => VIEWER.goHop(4));
  await expect(page.locator("#vHopLabel")).toHaveText("hop 5 of 11 · ispa-pe1");
  await expect(page.locator("#vHop .seqs")).toContainText("In from dc1-border1: seq 180–229: 50 of 50, 0 lost, 0 reordered");
  await expect(page.locator("#vHop .seqs .bad")).toHaveText("Out to ispa-pe2: seq 180–229: 47 of 50, 3 lost, 0 reordered");
});

// the DC1 app-to-database flow, seen by the capture on four links (via spine2: the other ECMP path)
const DC1_LIVE = [{ id: "10.1.10.11>10.1.10.12>TCP/5432", src: "10.1.10.11", dst: "10.1.10.12", proto: "TCP/5432", pps: 9, control: false, hops: [
  { link: "dc1-leaf2:eth3--dc1-app:eth1", dir: "ba", pps: 9, encap: "IPv4" },
  { link: "dc1-spine2:eth2--dc1-leaf2:eth2", dir: "ba", pps: 9, encap: "VXLAN vni 10010" },
  { link: "dc1-spine2:eth3--dc1-leaf3:eth2", dir: "ab", pps: 9, encap: "VXLAN vni 10010" },
  { link: "dc1-leaf3:eth3--dc1-db:eth1", dir: "ab", pps: 9, encap: "IPv4" }] }];

test("Live captures once, then walks the packet hop by hop; nothing refreshes on its own", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await standIn(page, lab, { now: startup(lab), live: DC1_LIVE });
  // the capture's look is /flows then /packets; only the capture asks for /packets (the Layers overlay polls
  // /flows, /links and /peers every couple of seconds by design, e81aa25), so count the capture's /packets
  let looks = 0;
  page.on("request", r => { if (/\/api\/labs\/[^/]+\/packets/.test(r.url())) looks++; });
  // the page's clock is driven by the test: play lingers at each hop long enough to read it (8d1694f), many
  // seconds a hop, so the test moves time on instead of waiting it out
  await page.clock.install();
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("east-west-dc1");
  await expect(page.locator("#vSnap")).toContainText("captured");
  // let the capture's own requests finish first: under load one can still be on its way (#101)
  await page.waitForLoadState("networkidle");
  // left alone, the viewer asks for nothing more
  const settled = looks;
  await page.clock.runFor(4500);
  expect(looks).toBe(settled);
  await page.locator("#vSpeed").selectOption("fast");
  await page.getByRole("button", { name: "● Live" }).click();
  await expect(page.locator("#vPlay")).toHaveText(/Pause/);
  expect(looks).toBeGreaterThan(settled);   // Live took a fresh look
  await expect.poll(async () => {
    await page.clock.runFor(1000);
    return page.locator("#vHopLabel").textContent();
  }, { timeout: 20_000 }).toMatch(/hop 3 of 5/);
  await page.locator("#vPlay").click();
  await expect(page.locator("#vPlay")).toHaveText("● Live");
  await expect(page.locator("polyline.pfaint")).toHaveCount(1);
  await expect(page.locator("polyline.psolid")).toHaveCount(1);
});

test("push and pop are animated in the Left column: popped ones go red and leave, pushed ones drop on", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await standIn(page, lab, { now: startup(lab) });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication");
  await page.locator("#vStory li", { hasText: "The gateway unwraps" }).click();
  // first the packet as it arrived, the three tunnel headers marked to go
  await expect(page.locator("#vLeftCol .lyr.anim.pop")).toHaveCount(3);
  // then the packet as it left: three new tunnel headers on top, pushed
  await expect(page.locator("#vLeftCol .lyr.push:not(.entering)")).toHaveCount(3, { timeout: 6000 });
  await expect(page.locator("#vLeftCol .lyr.anim")).toHaveCount(0);
});

test("each flow tells what you're watching, and each hop says what happens there", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await standIn(page, lab, { now: startup(lab) });
  await page.goto(viewer);
  for (const f of lab.flows) {
    await page.locator("#vFlow").selectOption(f.id);
    await expect(page.locator("#vSideBody .about")).toContainText(f.about.watching);
    await expect(page.locator("#vSideBody .about")).toContainText(f.about.watch_for);
    for (let i = 0; i < f.hops.length; i++) {
      await page.evaluate(i => VIEWER.goHop(i), i);
      await expect(page.locator("#vHop .hopsay")).toHaveText(f.hops[i].say);
    }
  }
});

test("the header shows the VM's CPU and memory", async ({ page }) => {
  await page.route("**/api/resources", r => r.fulfill({ json: { pct: { cpu: 29, mem: 51, disk: 20 }, ncpu: 8,
    mem: { total_mb: 16000, used_mb: 8200 }, labs: [{ id: BIG, mem_mb: 4800, cpu: 11 }] } }));
  await page.goto(viewer);
  await expect(page.locator("#vRes")).toContainText("CPU");
  await expect(page.locator("#vRes")).toContainText("29%");
  await expect(page.locator("#vRes")).toContainText("51%");
  await expect(page.locator("#vRes")).toHaveAttribute("title", /8\.0 of 15\.6 GB[\s\S]*This lab: 4\.7 GB/);
});

test("boxes open and close in place; a closed box anchors the path", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await standIn(page, lab, { now: startup(lab) });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("east-west-dc2");
  // the flow opened the boxes it crosses: DC2 and its pods 1 and 2
  await expect(page.locator('.gbox.open[data-g="dc2"]')).toHaveCount(1);
  await expect(page.locator('.gbox.open[data-g="dc2/pod1"]')).toHaveCount(1);
  await expect(page.locator('.nd[data-n="dc2-p1-leaf1"]')).toHaveCount(1);
  await expect(page.locator("circle.anch")).toHaveCount(0);
  // close pod 1 from its title: its nodes go, and the path is anchored on the closed box
  await page.locator('.gbox[data-g="dc2/pod1"] .gt').click();
  await expect(page.locator('.gbox.closed[data-g="dc2/pod1"]')).toHaveCount(1);
  await expect(page.locator('.nd[data-n="dc2-p1-leaf1"]')).toHaveCount(0);
  await expect(page.locator("circle.anch")).toHaveCount(1);
  await page.locator("#vOpenAll").click();
  await expect(page.locator(".gbox.closed")).toHaveCount(0);
});

test("the capture lights the flow's real links, and the inspector says when they take the other ECMP path", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await standIn(page, lab, { now: startup(lab), live: DC1_LIVE });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("east-west-dc1");
  await expect(page.locator("line.lk.live")).toHaveCount(4);
  await page.keyboard.press("ArrowRight");
  await expect(page.locator("#vHop .live")).toContainText("VXLAN vni 10010");
  await expect(page.locator("#vHop .live")).toContainText("take dc1-spine2, not dc1-spine1");
  await page.locator("#vLive").click();
  await expect(page.locator("line.lk.live")).toHaveCount(0);
});

test("the packet model: pop, rewrite, push in order, outer layer first", async ({ page }) => {
  await page.goto(viewer);
  const r = await page.evaluate(() => VIEWER.packetsOf({ hops: [
    { at: "h1", out: "eth1", packet: { left: ["eth", "ipv4 a → b", "tcp → 80"] } },
    { at: "r1", out: "eth2", packet: { rewrite: ["ipv4 ttl −1"], push: ["vxlan vni 5", "udp → 4789", "ipv4 x → y"] } },
    { at: "r2", out: "eth3", packet: { pop: ["ipv4 outer", "udp 4789", "vxlan vni 5"], rewrite: ["eth → h2"] } },
    { at: "h2", in: "eth1" }] }).map(p => ({ a: p.arrived && p.arrived.map(l => `${l.op || ""}:${l.text}`), l: p.left && p.left.map(l => `${l.op || ""}:${l.text}`), d: p.delivered })));
  expect(r[1].l).toEqual(["push:ipv4 x → y", "push:udp → 4789", "push:vxlan vni 5", ":eth", "rewrite:ipv4 a → b", ":tcp → 80"]);
  expect(r[2].a.slice(0, 3)).toEqual(["pop:ipv4 x → y", "pop:udp → 4789", "pop:vxlan vni 5"]);
  expect(r[2].l).toEqual(["rewrite:eth → h2", ":ipv4 a → b", ":tcp → 80"]);
  expect(r[3].d).toBe(true);
  // NAT: a "src A → B" rewrite changes the address in the header, not just the note
  const n = await page.evaluate(() => VIEWER.packetsOf({ hops: [
    { at: "u", out: "eth1", packet: { left: ["ipv4 100.64.11.x → 192.0.2.80", "tcp → 443"] } },
    { at: "bng", out: "eth1", packet: { rewrite: ["ipv4 src 100.64.11.x → 198.18.115.x (CGNAT)", "ipv4 ttl −1"] } },
    { at: "c", in: "eth1" }] })[1].left.map(l => l.text));
  expect(n[0]).toBe("ipv4 198.18.115.x → 192.0.2.80");
});

test("the hop panel keeps its scroll when it re-renders on the same hop (#47)", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  await standIn(page, lab, { now: startup(lab) });
  await page.setViewportSize({ width: 1200, height: 560 });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication");
  await page.locator("#vStory li", { hasText: "ISP-A sees" }).click();
  const col = page.locator("#vHop > div").first();
  await expect(col).toContainText("tcp 5432");
  await expect(page.locator("#vLeftCol .lyr.anim")).toHaveCount(0, { timeout: 6000 });   // animation done
  expect(await col.evaluate(e => e.scrollHeight - e.clientHeight)).toBeGreaterThan(20);
  await col.evaluate(e => { e.scrollTop = e.scrollHeight; });
  const before = await col.evaluate(e => e.scrollTop);
  await page.locator("#vLive").click();   // Real path off and on: the panel is drawn again, changed
  await page.locator("#vLive").click();
  expect(await col.evaluate(e => e.scrollTop)).toBe(before);
});


// ---- any lab: a flat map, and flows the capture sees
async function standInFor(page, id, state) {
  await page.route(`**/api/labs/${id}/startup`, r => r.fulfill({ json: state.now }));
  await page.route(`**/api/labs/${id}/exec`, r => r.fulfill({ json: { rc: 0, out: `output of ${r.request().postDataJSON().cmd}` } }));
  await page.route(`**/api/labs/${id}/flows`, r => r.fulfill({ json: state.live || [] }));
  await page.route(`**/api/labs/${id}/packets*`, r => r.fulfill({ json: [] }));
  await page.route(`**/api/labs/${id}/skeleton*`, r => { state.asked = new URL(r.request().url()).searchParams.get("flow"); return r.fulfill({ json: state.skeleton }); });
}

test("a small lab: a flat map with no boxes; ready when every node is up", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${STP}`)).json();
  expect(lab.groups.length).toBe(0);
  const state = { now: startup(lab, { up: () => false }) };
  await standInFor(page, STP, state);
  await page.clock.install();
  await page.goto(`/viewer.html#${STP}`);
  await expect(page.locator("#vSideBody")).toContainText("The lab is stopped");
  await expect(page.locator(".gbox")).toHaveCount(0);
  await expect(page.locator(".nd")).toHaveCount(lab.nodes.length);
  await expect(page.locator("#vOpenAll")).toBeHidden();
  state.now = startup(lab);
  await page.clock.runFor(9000);
  await expect(page.locator("#vReady")).toHaveText(/network ready/);
  await expect(page.locator('#vTabs button[data-tab="flows"]')).toHaveClass(/on/);
  await expect(page.locator("#vSideBody")).toContainText("no traffic seen right now");
});

test("a flow the capture sees: picked under 'Seen right now', played as a generated skeleton, its YAML shown", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${STP}`)).json();
  const l = lab.links[0];
  const cap = "10.0.0.1>10.0.0.2>ICMP";
  const flow = {
    id: "", title: `${l.a} → ${l.b} ICMP`, from: { node: l.a, ip: "10.0.0.1" }, to: { node: l.b, ip: "10.0.0.2" },
    traffic: { proto: "icmp", running: true }, generated: { capture: cap, on: "2026-12-01" },
    hops: [
      { at: l.a, out: l.a_if, packet: { left: ["eth aa → bb", "ipv4 10.0.0.1 → 10.0.0.2", "icmp echo"] }, why: [{ cmd: "ip route get 10.0.0.2", via: "sh", shows: "" }] },
      { at: l.b, in: l.b_if },
    ],
  };
  const state = {
    now: startup(lab),
    live: [{ id: cap, src: "10.0.0.1", dst: "10.0.0.2", proto: "ICMP", label: `${l.a} → ${l.b} ICMP`, control: false, pps: 1,
             hops: [{ link: l.id, dir: "ab", pps: 1, encap: "IPv4" }] },
           { id: "x>y>LLDP", src: "x", dst: "", proto: "LLDP", label: "lldp", control: true, pps: 1, hops: [] }],
    skeleton: { flow, yaml: `  - id: ${l.a}-to-${l.b}\n    hops: []\n`, cli: `labctl flows capture ${STP} --from ${l.a} --to ${l.b} --id ${l.a}-to-${l.b}` },
  };
  await standInFor(page, STP, state);
  await page.goto(`/viewer.html#${STP}`);
  await expect(page.locator("#vReady")).toHaveText(/network ready/);
  // the control-plane flow isn't offered; the data flow is, in its own group
  await expect(page.locator('#vFlow optgroup[label="Seen right now (capture)"] option')).toHaveCount(1);
  await page.locator("#vFlow").selectOption("cap:" + cap);
  await expect(page.locator(".pill.gen")).toHaveText("generated");
  expect(state.asked).toBe(cap);
  await expect(page.locator("#vSideBody")).toContainText("No story yet");
  await expect(page.locator("#vHop .hopsay.gen")).toContainText(`Generated: ${l.a} sends it (ETH / IPv4 / ICMP)`);
  await expect(page.locator("#vHop .why code")).toHaveText("ip route get 10.0.0.2");
  await expect(page.locator("#vHop .shows")).toHaveCount(0);
  await expect(page.locator("line.lk.live")).toHaveCount(1);   // matched by the capture's own flow id
  await page.keyboard.press("ArrowRight");
  await expect(page.locator("#vHop .hopsay.gen")).toContainText(`${l.b} receives it`);
  await page.getByRole("button", { name: "Copy as YAML" }).click();
  await expect(page.locator("#vGenOut")).toContainText(`id: ${l.a}-to-${l.b}`);
  await page.getByRole("button", { name: "Copy CLI command" }).click();
  await expect(page.locator("#vGenOut")).toHaveText(state.skeleton.cli);
});

// faults: click a link or node on the map, pull the cable or
// lose the node; a probe times the outage; the old path stays as a ghost, the card gives the downtime,
// the loss, the hop that rerouted and its route change; every fault stays until Restore
const UPLINK = "dc1-spine2:eth3--dc1-leaf3:eth2";
const ROUTES_BEFORE = `VRF default:
Codes: K - kernel route, C - connected, L - local, S - static,
       B - BGP, > - selected route, * - FIB route

B>* 10.101.255.1/32 [20/0] via 10.101.0.4, eth1, weight 1, 00:41:07
  *                        via 10.101.0.20, eth2, weight 1, 00:41:07
C>* 10.101.0.20/31 is directly connected, eth2, weight 1, 00:41:09
B>* 10.101.255.9/32 [20/0] via 10.101.0.4, eth1, weight 1, 00:41:07
`;
const ROUTES_AFTER = `VRF default:
Codes: K - kernel route, C - connected, L - local, S - static,
       B - BGP, > - selected route, * - FIB route

B>* 10.101.255.1/32 [20/0] via 10.101.0.4, eth1, weight 1, 00:41:19
B>* 10.101.255.9/32 [20/0] via 10.101.0.4, eth1, weight 1, 00:41:19
`;
async function faultStandIn(page, lab, state) {
  const path = links => [{ id: "10.1.10.12>10.2.10.12>TCP/5432", src: "10.1.10.12", dst: "10.2.10.12", proto: "TCP/5432", pps: 4, control: false,
    hops: links.map(link => ({ link, dir: "ab", pps: 4, encap: "VXLAN vni 50001" })) }];
  const oldP = path(["dc1-leaf3:eth3--dc1-db:eth1", UPLINK, "dc1-spine2:eth9--dc1-border1:eth2", "dc1-border1:eth3--ispa-pe1:eth3"]);
  const newP = path(["dc1-leaf3:eth3--dc1-db:eth1", "dc1-spine1:eth3--dc1-leaf3:eth1", "dc1-spine1:eth9--dc1-border1:eth1", "dc1-border1:eth3--ispa-pe1:eth3"]);
  state.posts = [];
  state.faults = [];
  await standIn(page, lab, { now: startup(lab), live: oldP });
  // before the fault: the old path (spine2); the window up to the fault too; after it: spine1
  await page.route(`**/api/labs/${BIG}/flows?*`, r => r.fulfill({ json: new URL(r.request().url()).searchParams.get("until") || !state.cut ? oldP : newP }));
  await page.route(`**/api/labs/${BIG}/exec`, r => {
    const b = r.request().postDataJSON();
    r.fulfill({ json: { rc: 0, out: b.cmd === "show ip route vrf all" ? (state.cut ? ROUTES_AFTER : ROUTES_BEFORE) : `output of ${b.cmd}` } });
  });
  await page.route(`**/api/labs/${BIG}/faults*`, r => {
    if (r.request().method() === "POST") {
      const b = r.request().postDataJSON();
      state.posts.push(b);
      if (b.op === "apply") {
        state.cut = true;
        state.faults = [{ id: (b.kind === "link" ? "link:" : "node:") + b.target, kind: b.kind, target: b.target, mode: b.mode || "cut",
          links: b.kind === "link" ? [b.target] : [], t: 1000 }];
      } else { state.cut = false; state.faults = []; }
      state.probe = { state: "running", op: b.op, node: "dc1-db", dst: "10.2.10.12", pre: 1, post: 1, t_fault: 1000 };
      return r.fulfill({ json: { probe: state.probe } });
    }
    if (state.probe && state.probe.state === "running")
      state.probe = { ...state.probe, state: "done", t_end: 1007, sent: 611, received: 592, lost: 19, back: true, down_s: 0.21,
        back_at: 1000.22, stopped_at: 1000.01, runs: [[101, 119]] };
    r.fulfill({ json: { faults: state.faults, probe: state.probe || null, now: 1010 } });
  });
}

test("faults: pull a cable on the map, see the outage, the reroute and the route change, then restore", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  const state = {};
  await faultStandIn(page, lab, state);
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication");
  // no pps readouts any more (9bb318b): the bar under the map says the flow was seen on the wire
  await expect(page.locator("#vSnap")).toContainText("seen on the wire");
  await page.waitForTimeout(600);   // the map's zoom to the flow eases for .35 s
  // the cable is a line on the map: clicking it lists the cables there, the flow's own marked
  await page.locator(`.lkhit[data-seg="n:dc1-leaf3|n:dc1-spine2"]`).click({ force: true });
  const menu = page.locator("#vFMenu");
  await expect(menu).toContainText("dc1-spine2 eth3 ⇄ dc1-leaf3 eth2");
  await expect(menu).toContainText("carries this flow");
  await menu.locator(`button[data-cut="${UPLINK}"]`).click();   // crossing lines: every cable under the pointer is listed
  // measured against the flow: a probe from its source to its destination
  await expect(page.locator("#vFx")).toContainText("Down 210 ms · 19 of 611 probes lost");
  expect(state.posts[0]).toMatchObject({ op: "apply", kind: "link", target: UPLINK, probe: { node: "dc1-db", src: "10.1.10.12", dst: "10.2.10.12" } });
  await expect(page.locator("#vFx")).toContainText("Rerouted at dc1-leaf3: next hop dc1-spine2 → dc1-spine1.");
  // the route that changed on that hop, the VTEP the flow's packets head for, uptimes ignored
  await expect(page.locator("#vFx .rd")).toHaveCount(2);
  await expect(page.locator("#vFx .rd").first()).toContainText("10.101.255.1/32");
  await expect(page.locator("#vFx .rd").first().locator(".was")).toHaveCount(2);
  await expect(page.locator("#vFx .rd").nth(1)).toContainText("(gone)");   // the cut interface's own subnet, last
  // the map: the cable marked cut, the old path as a ghost, the rerouting hop marked
  await expect(page.locator("line.lk.cut")).toHaveCount(1);
  await expect(page.locator("text.cutmark")).toHaveCount(1);
  await expect(page.locator("line.lk.ghost")).not.toHaveCount(0);
  await expect(page.locator('.nd.rerouted[data-n="dc1-leaf3"]')).toHaveCount(1);
  await expect(page.locator("#vFaults .fchip")).toHaveText(/dc1-spine2 ⇄ dc1-leaf3/);
  // the hop that rerouted opens in "at this hop"
  await page.getByRole("button", { name: "Show hop 2: dc1-leaf3" }).click();
  await expect(page.locator("#vHopLabel")).toHaveText("hop 2 of 11 · dc1-leaf3");
  // restore: the cable comes back, measured the same way, and the fault list empties
  await page.getByRole("button", { name: "Restore the cable" }).click();
  await expect(page.locator("#vFx")).toContainText(/Restored ✂ dc1-spine2 ⇄ dc1-leaf3/);
  await expect.poll(() => state.posts.length).toBe(2);
  expect(state.posts[1]).toMatchObject({ op: "restore", id: "link:" + UPLINK });
  await expect(page.locator("#vFaults")).toBeHidden();
  await expect(page.locator("line.lk.cut")).toHaveCount(0);
});

test("faults: a node offers power off and hang; a lost node is marked on the map", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  const state = {};
  await faultStandIn(page, lab, state);
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication");
  await page.waitForTimeout(600);
  await page.locator('.nd[data-n="dc1-spine2"] circle').click();
  const menu = page.locator("#vFMenu");
  await expect(menu).toContainText("Power off");
  await expect(menu).toContainText("BGP's hold timer (9 s)");
  await menu.getByRole("button", { name: "Hang" }).click();
  await expect(page.locator("#vFx")).toContainText("❄ Hung dc1-spine2");
  await expect.poll(() => state.posts.length).toBe(1);
  expect(state.posts[0]).toMatchObject({ op: "apply", kind: "node", target: "dc1-spine2", mode: "hang" });
  await expect(page.locator('.nd.lost.hang[data-n="dc1-spine2"]')).toHaveCount(1);
  await expect(page.locator("#vFaults .fchip")).toHaveText(/dc1-spine2 hung/);
  // Escape closes a menu; the node's menu now offers Restore
  await page.locator('.nd[data-n="dc1-spine2"] circle').click();
  await expect(menu.getByRole("button", { name: "Restore" })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(menu).toHaveCount(0);
});

test("faults: route tables compare by route, paths part where a router chose differently", async ({ page }) => {
  await page.goto(viewer);
  await page.waitForFunction(() => window.VIEWER && VIEWER.V.links.length);
  const r = await page.evaluate(([a, b]) => {
    const V = VIEWER;
    const diff = V.routeDiff(a, b, "10.101.255.1");
    const oldP = V.orderedPath(["dc1-spine2:eth9--dc1-border1:eth2", "dc1-leaf3:eth3--dc1-db:eth1", "dc1-spine2:eth3--dc1-leaf3:eth2"], "dc1-db");
    const newP = V.orderedPath(["dc1-leaf3:eth3--dc1-db:eth1", "dc1-spine1:eth3--dc1-leaf3:eth1", "dc1-spine1:eth9--dc1-border1:eth1"], "dc1-db");
    const none = V.orderedPath([], "dc1-db");
    return {
      keys: diff.map(d => d.key), first: diff[0].after,
      same: V.routeDiff(a, a.replace(/00:41:07/g, "00:52:00")).length,
      oldNodes: oldP.nodes, at: V.divergence(oldP, newP, { links: new Set(), nodes: new Set() }),
      dies: V.divergence(oldP, none, { links: new Set(), nodes: new Set(["dc1-border1"]) }),
    };
  }, [ROUTES_BEFORE, ROUTES_AFTER]);
  expect(r.keys).toEqual(["default|10.101.255.1/32", "default|10.101.0.20/31"]);
  expect(r.first).toEqual(["B>* 10.101.255.1/32 [20/0] via 10.101.0.4, eth1, weight 1"]);
  expect(r.same).toBe(0);   // only uptimes changed: no route changed
  expect(r.oldNodes).toEqual(["dc1-db", "dc1-leaf3", "dc1-spine2", "dc1-border1"]);
  expect(r.at).toBe("dc1-leaf3");
  expect(r.dies).toBe("dc1-spine2");
});

test("faults: a crafted flow's own numbered packets are counted exactly, beside the probe", async ({ page, request }) => {
  const lab = await (await request.get(`/api/labs/${BIG}`)).json();
  const state = {};
  await faultStandIn(page, lab, state);
  // the server's answer for a crafted flow carries `crafted`: sent against delivered, by sequence number
  await page.route(`**/api/labs/${BIG}/faults`, async r => {
    if (r.request().method() === "POST") return r.fallback();
    if (state.probe && state.probe.state === "running")
      state.probe = { ...state.probe, state: "done", t_end: 1007, sent: 611, received: 592, lost: 19, back: true, down_s: 0.21, back_at: 1000.22, runs: [[101, 119]],
        crafted: { sent: 35, delivered: 33, lost: 2, runs: [[412, 413]], pps: 5, down_s: 0.4, back: true } };
    r.fulfill({ json: { faults: state.faults, probe: state.probe || null, now: 1010 } });
  });
  await page.goto(viewer);
  await page.locator("#vFlow").selectOption("replication-probe");
  await page.waitForTimeout(600);
  await page.locator(`.lkhit[data-seg="n:dc1-leaf3|n:dc1-spine2"]`).click({ force: true });
  await page.locator(`#vFMenu button[data-cut="${UPLINK}"]`).click();
  await expect(page.locator("#vFx")).toContainText("Down about 400 ms · 2 of its 35 numbered packets lost");
  await expect(page.locator("#vFx")).toContainText("#412–413");
  await expect(page.locator("#vFx")).toContainText("Probe: Down 210 ms · 19 of 611 probes lost");
});

test("the viewer draws SR Linux routers in the lab page's SR Linux blue (#342)", async ({ page, request }) => {
  const id = "ospf-adjacencies-hellos";   // r1 and r2 SR Linux, r3 and r4 FRR
  const lab = await (await request.get(`/api/labs/${id}`)).json();
  const srl = lab.nodes.filter(n => n.kind === "srl").map(n => n.id).sort();
  expect(srl.length).toBeGreaterThan(0);
  await page.goto(`/viewer.html#${id}`);
  await expect(page.locator(".nd")).toHaveCount(lab.nodes.length);
  expect((await page.locator(".nd.srl").evaluateAll(gs => gs.map(g => g.dataset.n))).sort()).toEqual(srl);
  const [fill, want] = await page.evaluate(() => {
    const probe = document.createElement("div"); probe.style.color = "var(--srl)"; document.body.append(probe);
    const w = getComputedStyle(probe).color; probe.remove();
    return [getComputedStyle(document.querySelector(".nd.srl circle")).fill, w];
  });
  expect(fill).toBe(want);
});
