// Labels on the lab topology keep apart (place.js, user Dec 8): a step card's port chips and drop marks
// never cover a node, its caption or each other, and port names keep off the captions. These cards each
// had a chip or a drop mark on a caption or another chip before the shared placement pass (#124, #126, #134).
import { test, expect, openLab } from "./fixtures.mjs";

// Until the cause is found (#1238): three tries, not two, so a first-run flake doesn't need a manual rerun.
// Remove this line once a week of CI runs shows no retry here (CI review, 2026-12-21).
test.describe.configure({ retries: 2 });

// every label box drawn on the topology, and which of them cover each other (cytoscape's own label bounds)
const overlaps = () => {
  const out = [], add = (kind, group, movable, b, text) => { if (b && b.w > 0.5) out.push({kind, group, movable, b, text}); };
  cy.nodes().forEach(n => {
    if (!n.visible() || n.hasClass("pkt") || n.hasClass("pkttag")) return;
    const all = n.boundingBox(), lb = n._private.labelBounds && n._private.labelBounds.main;
    if (n.is(".simchip, .peerchip")) return add(n.classes()[0], n.id(), true, all, n.data("label"));
    if (n.is(".simdrop")) { add("drop", n.id(), true, n.boundingBox({includeLabels: false}), "dot"); return add("drop", n.id(), true, lb, n.data("label")); }
    add("body", n.id(), false, n.boundingBox({includeLabels: false}), n.id());
    if (n.style("label")) add("caption", n.id(), false, lb, n.style("label"));
  });
  cy.edges(".link").forEach(e => { e.boundingBox(); for (const w of ["source", "target"]) {
    const t = e.pstyle(w + "-label").strValue; if (t) add("port", e.id() + w, true, e._private.labelBounds[w], t); } });
  const hits = [];
  for (let i = 0; i < out.length; i++) for (let j = i + 1; j < out.length; j++) {
    const a = out[i], b = out[j]; if ((!a.movable && !b.movable) || a.group === b.group) continue;
    // a port name may sit under a drop mark when nothing else is free (it is "soft" in place.js); never
    // under a chip (Q73), nor under another port name
    const drop = k => k === "drop";
    if ((a.kind === "port" && drop(b.kind)) || (b.kind === "port" && drop(a.kind)) || (a.kind === "port" && b.kind === "port")) continue;
    if (Math.min(a.b.x2, b.b.x2) - Math.max(a.b.x1, b.b.x1) > 1.5 && Math.min(a.b.y2, b.b.y2) - Math.max(a.b.y1, b.b.y1) > 1.5)
      hits.push(`${a.kind} ${a.text} × ${b.kind} ${b.text}`);
  }
  return hits;
};

for (const [lab, title] of [["wan-sd-wan-by-hand", "A dead tunnel, with and without BFD"],
                            ["bgp-policy-communities-ingress-filters", "Two checks at isp's ingress"],
                            ["bgp-best-path-med-comparison", "always-compare-med on both border routers"],
                            // a drop mark on a chip on the same short link (#223)
                            ["security-segmentation-microsegmentation", "Lateral movement inside VLAN 20"],
                            ["platform-cloud-vpc-route-tables", "A route is not enough, an elastic IP is the second half"],
                            // LABEL_CARDS="<lab>|<card title>;…" checks those step cards too (a new card before it lands)
                            ...(process.env.LABEL_CARDS || "").split(";").filter(Boolean).map(x => x.split("|"))]) {
  test(`no label covers another on "${title}", at every step${process.env.LABEL_CARDS ? ` (${lab})` : ""}`, async ({ page }) => {
    await page.setViewportSize({ width: 1920, height: 1080 });
    await page.addInitScript(() => localStorage.setItem("pyite.animSpeed", "2"));
    await openLab(page, lab);
    const card = page.locator(".panel.md .show").filter({ has: page.locator(".t", { hasText: title }) }).first();
    await card.scrollIntoViewIfNeeded();
    await card.locator('[data-mode="sim"]').click();
    await card.locator('[data-sim="play"]').click();   // pause, then step by hand
    const n = await page.evaluate(() => show.sim.spec.simulate.length);
    for (let k = 1; k <= n; k++) {
      if (k > 1) await card.locator('[data-sim="next"]').click();
      await page.waitForFunction(() => show && show.sim && show.sim.settled, null, { timeout: 15000 });
      await page.waitForTimeout(300);
      expect(await page.evaluate(overlaps), `step ${k}`).toEqual([]);
    }
  });
}

// Chips keep off the port names (user, Dec 11, Q73): on a short link a live peering chip used to sit on
// eth1 (ospf totally-stubby r1-r2, mpls ldp-discovery pe1-p1). Two-line chips (OSPF and LDP, the tallest a
// router's end gets) on every router-to-router link, as drawPeers draws them from the VM's peering data.
for (const lab of ["ospf-external-stub-nssa-totally-stubby", "mpls-ldp-discovery", "srv6-l3vpn-end-dt4-dt6", "mpls-l3vpn-vrf-pe-ce"]) {
  test(`live peering chips cover no port name, node or caption on ${lab}`, async ({ page }) => {
    await page.setViewportSize({ width: 1920, height: 1080 });
    await openLab(page, lab);
    const r = await page.evaluate(() => {
      const ends = [], router = id => !/host|pc|switch|server|client/i.test(JSON.stringify(cy.getElementById(id).data()).slice(0, 300));
      for (const l of lab.links) if (l.a_if && l.b_if && router(l.a) && router(l.b))
        for (const proto of ["ospf", "ldp"]) {
          const state = proto === "ldp" ? "OPERATIONAL" : "Full";
          ends.push({node: l.a, if: l.a_if, proto, peer: l.b, state, level: "up", self_role: proto === "ospf" ? "DR" : undefined},
                    {node: l.b, if: l.b_if, proto, peer: l.a, state, level: "up"});
        }
      LAYERS.peer.ospf = LAYERS.peer.ldp = true;
      drawPeers({ends, sessions: []});
      return {chips: cy.nodes(".peerchip").length};
    });
    expect(r.chips).toBeGreaterThan(1);
    expect(await page.evaluate(overlaps)).toEqual([]);
  });
}

test("the Top flows box moves to a corner where it covers no node", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  await openLab(page, "qos-queuing-aqm");
  // a running lab shows the box; here the lab is stopped, so show it as drawFlows does and place it
  const hit = await page.evaluate(() => {
    const box = topoEl.querySelector(".flowbox");
    box.style.display = "block"; box.innerHTML = "<h4>Top flows</h4><div class='muted'>No data-plane traffic right now.</div>";
    placeFlowbox();
    const fr = box.getBoundingClientRect(), cr = cy.container().getBoundingClientRect();
    return cy.nodes().filter(n => { const b = n.renderedBoundingBox();
      return cr.left + b.x1 < fr.right && fr.left < cr.left + b.x2 && cr.top + b.y1 < fr.bottom && fr.top < cr.top + b.y2; }).map(n => n.id());
  });
  expect(hit).toEqual([]);
});
