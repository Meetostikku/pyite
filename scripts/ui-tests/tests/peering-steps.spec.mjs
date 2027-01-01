// Peering v2 (ROADMAP §3): a poll every few seconds misses OSPF's short states, so /peers also brings each
// router's own log of its state changes (peerlog.py, `trans`). Before a poll is drawn, the chip steps through
// the states logged since the last one. These are the states routing-vrrp's r3 logged when r1 reopened its
// link (labctl/tests/fixtures/peerlog), a few milliseconds apart, so no poll ever showed them.
import { test, expect, openLab } from "./fixtures.mjs";

const LAB = "ospf-adjacencies-p2p";
const t0 = 1798686500;

test("a chip steps through the states the router logged between two polls", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  await openLab(page, LAB);
  const seen = await page.evaluate(async ({t0, trs}) => {
    const l = lab.links.find(x => x.a_if && x.b_if && !/sw|host|h\d/.test(x.a + x.b)) || lab.links[0];
    const end = st => ({node: l.a, if: l.a_if, proto: "ospf", peer: "10.255.0.9", addr: "", state: st, role: "", level: st === "Full" ? "up" : "progress"});
    LAYERS.peer.ospf = true;
    window.clearPeers = () => {};   // the lab isn't running here: the refresh would clear the chips each tick
    const text = () => (TOPO.chipsShown().find(c => c.node === l.a && c.link === l.id) || {}).text || "";
    drawPeers({ends: [end("Full")], sessions: [], t: t0, trans: []});   // the first poll: nothing to play
    const first = [text()];
    const trans = trs.map(([dt, from, to]) => ({t: t0 + dt, node: l.a, if: l.a_if, proto: "ospf", peer: "10.255.0.9", addr: "", from, to, why: ""}));
    drawPeers({ends: [end("Full")], sessions: [], t: t0 + 10, trans});
    const got = [];
    for (let i = 0; i < 80; i++) { const s = text(); if (s !== got[got.length - 1]) got.push(s); await new Promise(r => setTimeout(r, 50)); }
    return {first, got};
  }, {t0, trs: [[1, "Full", "Down"], [4, "Down", "Init"], [4.006, "Init", "ExStart"], [4.007, "ExStart", "Exchange"], [4.009, "Exchange", "Full"]]});
  expect(seen.first).toEqual(["OSPF Full"]);
  expect(seen.got).toEqual(["OSPF Down", "OSPF Init", "OSPF ExStart", "OSPF Exchange", "OSPF Full"]);
});

test("a neighbor the poll no longer lists shows its logged states, then the poll's chips", async ({ page }) => {
  await page.setViewportSize({ width: 1920, height: 1080 });
  await openLab(page, LAB);
  const r = await page.evaluate(({t0}) => {
    const l = lab.links[0];
    const frames = TOPO_L.peerFrames({ends: [], t: t0 + 5, trans: [
      {t: t0 + 1, node: l.a, if: l.a_if, proto: "ospf", peer: "10.255.0.9", from: "Full", to: "Down"},
      {t: t0 - 1, node: l.a, if: l.a_if, proto: "ospf", peer: "10.255.0.9", from: "Init", to: "Full"}]}, t0);
    return {n: frames.length, ends: frames.map(f => f.ends.map(e => `${e.node}:${e.if} ${e.state} ${e.level}`)),
            none: TOPO_L.peerFrames({ends: [], trans: [{t: t0 + 1, node: "x", if: "e", proto: "ospf", to: "Full"}]}, null).length};
  }, {t0});
  expect(r.n).toBe(1);   // only the change after the last poll
  expect(r.ends[0][0]).toMatch(/ Down down$/);
  expect(r.none).toBe(0);   // the first poll plays nothing
});
