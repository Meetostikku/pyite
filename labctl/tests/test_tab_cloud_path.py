"""Cloud path tab (labctl/pyite/tabs/cloud_path.py, ADR-0020, area plan V1) on real captured output.

Fixtures (labctl/tests/fixtures/tabs/cloud_path/) are dispatch.py captures whose commands are the provider's own
(written from its command builders): each file is one capture section, `### node (shell): command` then the output.
The end-to-end tests run query() with core.run replaying those outputs."""
import json
import re
import subprocess
from pathlib import Path

import pytest

from pyite import core, tabs
from pyite.tabs import _cloud
from pyite.tabs import cloud_path as cp

FIX = Path(__file__).parent / "fixtures/tabs/cloud_path"
HEAD = re.compile(r"^### (\S+) \(shell\): (.*)$")


def capture(name: str) -> list[tuple[str, str, str]]:
    """[(node, command, output)] of one fixture file."""
    out, cur = [], None
    for line in (FIX / name).read_text().splitlines(keepends=True):
        m = HEAD.match(line.rstrip("\n"))
        if m:
            cur = [m.group(1), m.group(2), ""]
            out.append(cur)
        elif cur is not None:
            cur[2] += line
    return [(n, c, o.rstrip("\n") + "\n") for n, c, o in out]


def output(name: str, node: str, cmd: str) -> str:
    return next(o for n, c, o in capture(name) if n == node and c == cmd)


class Replay:
    """core.run standing in: each (node, command) answers what the capture recorded, in order (the last answer
    repeats)."""

    def __init__(self, *names):
        self.q: dict[tuple, list[str]] = {}
        for name in names:
            for n, c, o in capture(name):
                self.q.setdefault((n, c), []).append(o)
        self.asked: list[tuple[str, str]] = []

    def __call__(self, lab, node, cmd, via=None, timeout=60):
        self.asked.append((node, cmd))
        q = self.q.get((node, cmd))
        if not q:
            if cmd == _cloud.EXPORT:
                return subprocess.CompletedProcess([], 127, "", "cloudsync: not found")
            raise AssertionError(f"not in the capture: {node}: {cmd}")
        o = q.pop(0) if len(q) > 1 else q[0]
        return subprocess.CompletedProcess([], 0, o, "")


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    _cloud._cache.clear()
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(cp, "MONITOR_S", 60)
    yield


def run(monkeypatch, lab_id, names, tokens, **params):
    rp = Replay(*names)
    monkeypatch.setattr(core, "run", rp)
    toks = iter(tokens)
    monkeypatch.setattr(cp, "_token", lambda: next(toks))
    lab = core.find_lab(lab_id)
    return tabs.answer(lab, "cloud-path", params), rp


def query(monkeypatch, lab_id, names, tokens, **params):
    """The provider's own answer (with the verdict a troubleshooting lab's server would drop)."""
    monkeypatch.setattr(core, "run", Replay(*names))
    toks = iter(tokens)
    monkeypatch.setattr(cp, "_token", lambda: next(toks))
    return cp.query(core.find_lab(lab_id), {}, params)


TS, TS_OK = "troubleshooting-start.txt", "troubleshooting-solved.txt"     # round 1: the request only
HS, HS_OK = "hand-start.txt", "hand-solved.txt"     # round 2: the request and its reply
ZONES = "zones-availability-zones-solved.txt"
HUB = "platform-cloud-troubleshooting"
AZ = "cloud-design-zones-availability-zones"


def hop_out(name, node, dst, src, iif):
    return cp.parse_hop(output(name, node, cp.hop_cmd(dst, src, iif)))


def trace_out(name, node, token):
    return cp.parse_trace(output(name, node, cp.collect_cmd(token)))


# ---------------------------------------------------------------- the pure parts, on the captured output

def test_route_get():
    r = cp.parse_route_get(output(TS, "app1", cp.source_cmd("10.30.1.10")))
    assert (r["ok"], r["dev"], r["via"], r["src"]) == (True, "eth1", "10.20.2.1", "10.20.2.10")
    h = hop_out(TS, "vrouter", "10.30.1.10", "10.20.2.10", "eth3")
    assert (h["route"]["table"], h["route"]["via"], h["route"]["dev"]) == ("rt-private", "10.255.12.1", "eth7")
    bad = hop_out(TS, "vrouter", "203.0.113.10", "10.20.3.10", "eth5")["route"]
    assert not bad["ok"] and bad["error"]


def test_links_rules_and_routes():
    za = hop_out(ZONES, "za", "10.32.16.10", "10.32.0.10", "eth2")
    assert za["links"]["eth2"]["slave"] == "bridge" and za["links"]["eth2"]["master"] == "br0"
    assert za["links"]["br0"]["kind"] == "bridge" and not za["route"]["ok"]
    v = hop_out(TS, "vrouter", "203.0.113.10", "10.20.3.10", "eth5")
    rules = {r["pref"]: r for r in v["rules"]}
    assert (rules[105]["iif"], rules[105]["action"], rules[105]["table"]) == ("eth5", "lookup", "rt-main")
    assert rules[905]["action"] == "blackhole" and rules[10]["to"] == "10.20.0.0/16"
    z = hop_out(ZONES, "vrouter", "10.32.16.10", "10.32.0.10", "eth1")
    assert {(r["type"], r["prefix"], r["table"]) for r in z["routes"]} >= {
        ("unicast", "0.0.0.0/0", "rt-public"), ("blackhole", "10.32.0.0/16", "main"), ("unicast", "10.32.16.10/32", "main")}


def test_route_decision_walks_the_rules():
    h = hop_out(TS, "vrouter", "203.0.113.10", "10.20.3.10", "eth5")
    d = cp.route_decision(h, "eth5", "10.20.3.10", "203.0.113.10")
    assert not d["ok"] and d["rule"]["pref"] == 905 and d["route"] is None     # rt-main is empty: the blackhole rule
    assert cp._tables_tried(h, "eth5", "10.20.3.10", "203.0.113.10") == ["rt-main"]
    h = hop_out(TS_OK, "vrouter", "203.0.113.10", "10.20.3.10", "eth5")       # after the fix: rt-private's default
    d = cp.route_decision(h, "eth5", "10.20.3.10", "203.0.113.10")
    assert d["ok"] and d["table"] == "rt-private" and d["route"]["prefix"] == "0.0.0.0/0"
    z = hop_out(ZONES, "vrouter", "10.32.16.10", "10.32.0.10", "eth1")
    d = cp.route_decision(z, "eth1", "10.32.0.10", "10.32.16.10")
    assert d["ok"] and d["rule"]["pref"] == 10 and d["route"]["prefix"] == "10.32.16.10/32"


def test_trace_passes_and_their_ends():
    ps = cp.passes(trace_out(ZONES, "vrouter", "z1"))
    ours = [p for p in ps if cp.entry(p)["pre"].get("saddr") == "10.32.0.10"]
    assert len(ours) == 1 and len(ps) > 1          # the load balancer's health checks match the rule too
    io = cp.entry(ours[0])
    assert (io["pre"]["iif"], io["post"]["oif"], io["post"]["daddr"]) == ("eth1", "eth2", "10.32.16.10")
    rules = [e for e in ours[0] if e["ev"] == "rule" and e["comment"]]
    assert any(e["comment"].startswith("web inbound: TCP 80") and e["verdict"] == "continue" for e in rules)
    drop = cp.dropped(trace_out(TS, "vrouter", "h2"))
    assert (drop["chain"], drop["comment"], drop["verdict"]) == ("sg_app_in", "no rule allows it", "drop")


def test_nat_shows_in_the_post_packet():
    p = cp.passes(trace_out(TS, "igw", "h5"))[0]
    io = cp.entry(p)
    assert (io["pre"]["daddr"], io["post"]["daddr"], io["post"]["oif"]) == ("198.51.100.10", "10.20.1.10", "eth1")


def test_probe_results():
    assert cp.probe_result("tcp", output(ZONES, "web1", cp.probe_cmd("tcp", "10.32.16.10", 80)))["reached"] is True
    no = cp.probe_result("tcp", output(ZONES, "web1", cp.probe_cmd("tcp", "203.0.113.10", 80)))
    assert no["reached"] is None and "1 s" in no["words"]
    assert cp.probe_result("icmp", output(ZONES, "web1", cp.probe_cmd("icmp", "10.32.16.10", "")))["reached"]


def test_the_trace_table_is_its_own_and_goes_away():
    start, stop = cp.trace_start_cmd(cp.match_words("tcp", ["10.0.0.1"], 80), "ab12cd"), cp.collect_cmd("ab12cd")
    assert "table inet pyite_trace_ab12cd" in start and "priority -350" in start and "meta nftrace set 1" in start
    assert "nft delete table inet pyite_trace_ab12cd" in start          # the monitor removes it when it stops
    assert "nft delete table inet pyite_trace_ab12cd" in stop and "nft delete table inet pyite_trace_ab12cd" in \
        cp.cleanup_cmd("ab12cd")
    left = output(ZONES, "vrouter", "nft list tables; ls /tmp/pyite-trace-* 2>&1; pgrep -fa 'nft monitor' || echo none")
    assert "pyite_trace" not in left and "No such file" in left and "nft monitor trace" not in left


# ---------------------------------------------------------------- query() end to end, core.run replaying captures

def test_hand_built_lab_names_from_comments_and_tables(monkeypatch):
    d = query(monkeypatch, HUB, [HS], ["t1"], src="batch1", dst="inet", proto="tcp", port="8080")
    assert d["verdict"]["text"] == "Dropped at route table rt-main on vrouter: no route for 203.0.113.10"
    assert d["hops"][0]["detail"] == "looked up: rt-main; ip rule 905: blackhole" and d["reply"] == []
    d = query(monkeypatch, HUB, [HS], ["t2"], src="web1", dst="app1", proto="tcp", port="8080")
    assert d["verdict"] == {"ok": False, "text": "Dropped by security group sg-app: no rule allows it"}
    assert [(h["kind"], h["name"]) for h in d["hops"]] == [("network ACL", "nacl-public"), ("route table", "local route"),
                                                           ("security group", "sg-app")]
    assert d["reply"] == []          # the request never arrived: no reply to follow


def test_the_request_arrives_the_reply_has_no_route(monkeypatch):
    """Ticket 3: VPC B's router has no route back to VPC A, so the reply is dropped there."""
    d = query(monkeypatch, HUB, [HS], ["t3"], src="app1", dst="inv1", proto="tcp", port="8080")
    assert d["verdict"] == {"ok": False, "text": "The request arrives; the reply is dropped at route table main on "
                                                 "vpcb: no route for 10.20.2.10"}
    assert [h["node"] for h in d["hops"]] == ["vrouter", "vpcb", "inv1"]
    assert d["hops"][-1]["entry"].startswith("it sent a reply; the source got none")
    assert not any(h["decided"] for h in d["hops"])
    (r,) = d["reply"]
    assert (r["kind"], r["node"], r["ok"], r["decided"], r["entry"]) == ("route table", "vpcb", False, True,
                                                                         "no route for 10.20.2.10")


def test_the_reply_through_frr_and_a_stateful_security_group(monkeypatch):
    """Solved: VPC B's route back is FRR's static route; the security group lets the reply in by connection
    tracking."""
    d = query(monkeypatch, HUB, [HS_OK], ["u3"], src="app1", dst="inv1", proto="tcp", port="8080")
    assert d["verdict"] == {"ok": True, "text": "Reached inv1 on TCP 8080: the connection opened"}
    frr, local, sg, back = d["reply"]
    assert (frr["node"], frr["entry"], frr["detail"]) == ("vpcb", "10.20.0.0/16 via 10.255.12.0 dev eth2",
                                                          "FRR's route: static route; next: vrouter")
    assert (sg["kind"], sg["name"], sg["entry"]) == ("security group", "sg-app", "reply of an allowed connection "
                                                     "(ct state established,related accept)")
    assert sg["detail"] == "inbound, at the source's network interface"
    assert (back["kind"], back["name"], back["entry"]) == ("source", "app1 (10.20.2.10)", "the reply arrived")
    assert any("Security groups are stateful" in n for n in d["notes"])
    assert any("vtysh -c 'show ip route 10.20.2.10 json'" in x for x in d["source"])
    d = query(monkeypatch, HUB, [HS_OK], ["u4"], src="app1", dst="inv1", proto="icmp")
    assert d["verdict"]["text"] == "Reached inv1 on ping: it answered the ping" and d["reply"][-1]["kind"] == "source"


def test_the_trace_rules_for_the_reply(monkeypatch):
    """One probe: the trace table holds the request's rule and the reply's two, and nft took them."""
    rp = Replay(HS)
    monkeypatch.setattr(core, "run", rp)
    monkeypatch.setattr(cp, "_token", lambda: "t3")
    cp.query(core.find_lab(HUB), {}, {"src": "app1", "dst": "inv1", "proto": "tcp", "port": "8080"})
    starts = [(n, c) for n, c in rp.asked if "nftrace set 1" in c]
    assert [n for n, _ in starts] == ["vrouter", "vpcb"]
    assert all(c.count("meta nftrace set 1") == 3 for _, c in starts)
    assert "ip saddr 10.30.1.10 tcp sport 8080 tcp flags & (syn | rst) != 0" in starts[0][1]
    assert len([c for n, c in rp.asked if "/dev/tcp/" in c]) == 1
    evs = cp.parse_trace(output(HS, "vpcb", cp.collect_cmd("t3")))
    reply = [p for p in cp.passes(evs) if cp.entry(p)["pre"].get("saddr") == "10.30.1.10"]
    assert reply and not cp.entry(reply[0])["post"]          # the SYN-ACK came in and went nowhere


def test_troubleshooting_lab_answers_evidence_only(monkeypatch):
    d, rp = run(monkeypatch, HUB, [HS], ["t3"], src="app1", dst="inv1", proto="tcp", port="8080")
    assert d["evidence"] is True and "verdict" not in d
    assert d["reply"][-1]["decided"]       # the hop is still marked: the renderer draws it neutral
    starts = [n for n, c in rp.asked if "nftrace set 1" in c]
    stops = [n for n, c in rp.asked if c == cp.collect_cmd("t3")]
    assert starts == stops == ["vrouter", "vpcb"]


def test_cleanup_runs_when_the_probe_fails(monkeypatch):
    rp = Replay(HS)
    calls = []

    def run_(lab, node, cmd, via=None, timeout=60):
        calls.append((node, cmd))
        if "/dev/tcp/" in cmd:
            raise RuntimeError("docker exec went away")
        return rp(lab, node, cmd)
    monkeypatch.setattr(core, "run", run_)
    monkeypatch.setattr(cp, "_token", lambda: "t2")
    monkeypatch.setattr(cp, "_out", lambda lab, node, cmd, timeout=20: (lambda r: r.stdout)(
        run_(lab, node, cmd, timeout=timeout)) if "/dev/tcp/" in cmd or cmd != cp.cleanup_cmd("t2") else
        calls.append((node, cmd)) or "")
    with pytest.raises(RuntimeError):
        cp.query(core.find_lab(HUB), {}, {"src": "web1", "dst": "app1", "proto": "tcp", "port": "8080"})
    assert ("vrouter", cp.cleanup_cmd("t2")) in calls


def test_gateway_translation_round_one(monkeypatch):
    """inet to an elastic IP: the internet gateway's trace shows the request translated and, by the reply's own
    rules, the reply translated back (round 1 of 2; the capture's second round had no probe)."""
    p = cp.passes(cp.parse_trace(output(HS, "igw", cp.collect_cmd("t4"))))
    req, rep = (cp.entry(x) for x in p)
    assert (req["pre"]["daddr"], req["post"]["daddr"]) == ("198.51.100.10", "10.20.1.10")
    assert (rep["pre"]["saddr"], rep["post"]["saddr"], rep["post"]["daddr"]) == ("10.20.1.10", "198.51.100.10",
                                                                                 "203.0.113.10")


def test_gateway_translation_takes_a_second_round(monkeypatch):
    """Round 1's capture (the request only): past the translation the lookups go on from the VPC router."""
    hops, end = stitched(monkeypatch, TS, HUB, ("vrouter", "eth6"), "203.0.113.10", "10.20.1.10", {"vrouter": "h5b"})
    assert end == {"how": "arrived", "at": "web1", "dst": "10.20.1.10", "src": "203.0.113.10"}
    assert [h["kind"] for h in hops] == ["route table"] and hops[0]["node"] == "vrouter"


def test_one_trace_at_a_time(monkeypatch):
    lab = core.find_lab(HUB)
    lk = cp._lock(lab)
    lk.acquire()
    try:
        with pytest.raises(tabs.TabError, match="already running"):
            cp.query(lab, {}, {"src": "web1", "dst": "app1", "proto": "tcp", "port": "8080"})
    finally:
        lk.release()


@pytest.mark.parametrize("params,err", [
    ({"dst": "app1"}, "pick a source"),
    ({"src": "web1", "dst": "addr", "addr": "not-an-ip"}, "IPv4 or IPv6"),
    ({"src": "web1", "dst": "app1", "proto": "gre"}, "tcp, udp or icmp"),
    ({"src": "web1", "dst": "app1", "proto": "tcp", "port": "70000"}, "1 to 65535"),
    ({"src": "web1", "dst": "web1", "proto": "icmp"}, "same node"),
    ({"src": "web1", "dst": "app1", "ip": "IPv5"}, "IPv4 or IPv6"),
])
def test_bad_picks(params, err):
    with pytest.raises(tabs.TabError, match=err):
        cp.query(core.find_lab(HUB), {}, params)


def test_pickers_without_cloudsync():
    f = {x["id"]: x for x in cp.form(core.find_lab(HUB), {})}
    src = [c["value"] for c in f["src"]["choices"]]
    assert {"web1", "app1", "app2", "batch1", "inv1", "inet"} <= set(src) and "vrouter" not in src
    assert f["dst"]["choices"][-1] == {"value": "addr", "label": "the address below"}
    assert f["proto"]["choices"] == ["tcp", "udp", "icmp"]
    assert "ip" not in f      # no IPv6 in the lab's plan: no IPv4/IPv6 picker


def test_the_ip_picker_only_with_ipv6(monkeypatch):
    """IPv4 is the default; the picker shows when the lab has IPv6 (here the VPC's IPv6 routes in the export: its
    network interfaces list IPv4 only)."""
    monkeypatch.setattr(core, "run", Replay(V6))
    f = {x["id"]: x for x in cp.form(core.find_lab(V6_LAB), {})}
    assert (f["ip"]["choices"], f["ip"]["default"]) == (["IPv4", "IPv6"], "IPv4")
    _cloud._cache.clear()
    monkeypatch.setattr(core, "run", Replay(ZONES))
    assert "ip" not in {x["id"] for x in cp.form(core.find_lab(AZ), {})}


def test_pickers_from_the_export(monkeypatch):
    monkeypatch.setattr(core, "run", Replay(ZONES))
    f = {x["id"]: x for x in cp.form(core.find_lab(AZ), {})}
    vms = [c["value"] for c in f["src"]["choices"] if c.get("group") == "VMs"]
    assert {"web1", "web2"} <= set(vms) and "vrouter" not in vms and "api" not in [c["value"] for c in
                                                                                    f["src"]["choices"]]
    web1 = next(c for c in f["src"]["choices"] if c["value"] == "web1")
    assert web1["label"] == "web1 (10.32.0.10)"


def test_options():
    lab = core.find_lab(HUB)
    assert cp.validate(lab, {"routers": ["vrouter", "vpcb"]}) == []
    assert cp.validate(lab, {"routers": ["nope"]}) == ["routers: no node nope"]
    assert cp.validate(lab, {"routers": "vrouter"}) == ["routers: a list of node names"]
    assert set(cp.PROVIDER.options) == {"api", "routers"}


# ---------------------------------------------------------------- the UI spec's stand-in answers

UI = {   # file -> (lab, fixtures, {name: (tokens, params)})
    "answer-zones-ipv6.json": ("cloud-design-zones-ipv6-dual-stack", None, {
        "reply_drop": ((["y5"], ["zones-ipv6-no-reply-rule.txt", "zones-ipv6.txt"]),
                       {"src": "web1", "dst": "user", "ip": "IPv6", "proto": "tcp", "port": "80"}),
        "pass": ((["y1"], ["zones-ipv6.txt"]), {"src": "web1", "dst": "user", "ip": "IPv6", "proto": "tcp", "port": "80"})}),
    "answer-troubleshooting.json": (HUB, None, {
        "reply_stop": ((["t3"], [HS]), {"src": "app1", "dst": "inv1", "proto": "tcp", "port": "8080"})}),
}


def ui_answers(monkeypatch, lab_id, _, flows):
    """flows: {name: ((tokens, fixtures), params)}: the listing from the first flow's fixtures."""
    first = next(iter(flows.values()))[0][1]
    monkeypatch.setattr(core, "run", Replay(*first))
    lab = core.find_lab(lab_id)
    listing = [t for t in tabs.listing(lab) if t["id"] == "cloud-path"]
    answers = {}
    for k, ((toks, names), params) in flows.items():
        _cloud._cache.clear()
        monkeypatch.setattr(core, "run", Replay(*names))
        it = iter(toks)
        monkeypatch.setattr(cp, "_token", lambda: next(it))
        a = tabs.answer(lab, "cloud-path", params)
        a.pop("t", None)
        answers[k] = a
    return {"listing": listing, "answers": answers}


@pytest.mark.parametrize("fname", sorted(UI))
def test_ui_spec_answers_are_the_providers(monkeypatch, fname):
    """scripts/ui-tests/tests/viewer-tab-path.spec.mjs stands in with these files: they must be what the provider
    answers on the captures (PYITE_WRITE_UI=1 writes them again)."""
    import os
    got = ui_answers(monkeypatch, *UI[fname])
    f = FIX / fname
    if os.environ.get("PYITE_WRITE_UI"):
        f.write_text(json.dumps(got, indent=1, ensure_ascii=False) + "\n")
    assert json.loads(f.read_text()) == json.loads(json.dumps(got))


INSP = "inspection-ingress-routing-solved.txt"
INSP_LAB = "cloud-inspection-path-ingress-routing"


def test_transit_gateway_route_and_vrf_lookup():
    hub = hop_out(INSP, "hub", "10.40.2.10", "10.30.1.10", "eth1")
    assert hub["links"]["eth1"]["slave"] == "vrf" and hub["links"]["eth1"]["master"] == "tgw-rt"
    assert hub["route"]["table"] == "201" and any(r.get("l3mdev") for r in hub["rules"])


INSP2 = "inspection-ingress-routing-solved-2.txt"      # the monitor at 60 s: every trace came back


def stitched(monkeypatch, fixture, lab_id, start, s, d, tokens: dict, dst_node=None):
    """A round-1 capture (its trace tables matched the request only) stitched as a round of today's Flow: the
    lookups and the traces are the capture's, so the hops are what the provider draws from them."""
    monkeypatch.setattr(core, "run", Replay(fixture))
    lab = core.find_lab(lab_id)
    c = cp.context(lab, {})
    f = cp.Flow(c, "", d, dst_node, "tcp", "")
    f.traces = {n: trace_out(fixture, n, t) for n, t in tokens.items()}
    path, end = f.stitch(start, s, d)
    return cp._hops(c, f, path, []), end


EIP, WEB, APP, E = "198.51.100.10", "10.30.1.10", "10.40.2.10", "203.0.113.10"


def test_the_appliance_in_the_path(monkeypatch):
    """Past the internet gateway's translation: the VPC router, the appliance fw1, the VPC router again."""
    hops, end = stitched(monkeypatch, INSP2, INSP_LAB, ("wrouter", "eth4"), E, WEB, {"wrouter": "j1b", "fw1": "j1b"})
    assert end["how"] == "arrived" and end["at"] == "web1"
    kinds = [(h["kind"], h["node"]) for h in hops]
    # the appliance subnet's ACL and the appliance's security group run on the VPC router's port to fw1
    assert kinds[:5] == [("route table", "wrouter"), ("network ACL", "wrouter"), ("security group", "wrouter"),
                         ("appliance", "fw1"), ("security group", "wrouter")]
    rt, app = hops[0], hops[3]
    assert (rt["entry"], rt["detail"]) == ("10.30.1.0/24 → eni-48915fc7bb6578c53", "next: fw1")
    assert (app["name"], app["entry"]) == ("appliance fw1 · zone a", "the payment pages, from the Internet")
    assert not any(h["kind"] == "rule" for h in hops)


def test_the_appliance_decides(monkeypatch):
    hops, end = stitched(monkeypatch, INSP2, INSP_LAB, ("wrouter", "eth4"), E, WEB, {"wrouter": "j2b", "fw1": "j2b"})
    assert end["how"] == "dropped" and hops[-1]["kind"] == "appliance" and hops[-1]["decided"]
    assert cp.verdict_text(hops[-1]) == "Dropped by appliance fw1 · zone a: no SSH to web1 from the Internet"


def test_through_the_transit_gateway(monkeypatch):
    """The hub's VRF port hands the packet to the VRF device: two trace passes, one hop."""
    hops, end = stitched(monkeypatch, INSP2, INSP_LAB, ("wrouter", "eth1"), WEB, APP,
                         {"wrouter": "j3", "hub": "j3", "arouter": "j3"})
    assert end["how"] == "arrived"
    tgw = next(h for h in hops if h["kind"] == "transit gateway route table")
    assert (tgw["name"], tgw["ok"], tgw["detail"]) == ("tgw-rt (tgw-rtb-d89555311eb7312f6)", True, "next: arouter")
    assert tgw["entry"] == "10.40.0.0/16 → tgw-attach-3782d4a07afe22f8c (vpc-5bbcb188827214293, propagated)"
    assert [h["node"] for h in hops][-3:] == ["arouter", "arouter", "arouter"]


def test_the_nacl_star_rule_decides(monkeypatch):
    hops, end = stitched(monkeypatch, INSP2, INSP_LAB, ("wrouter", "eth1"), WEB, APP,
                         {"wrouter": "j4", "hub": "j4", "arouter": "j4"})
    assert cp.verdict_text(cp._first_decided(hops)) == \
        "Dropped by NACL rule * on subnet egress (acl-a3fc94c5bd139aeff, subnet web-a)"
    assert [h["entry"] for h in hops] == ["rule *: deny"]


# ---------------------------------------------------------------- FRR's routes and IPsec tunnels (cloud-hybrid-dc)

HYB, HYB_LAB = "hybrid-vpn-two-tunnels.txt", "cloud-hybrid-dc-vpn-two-tunnels"


def test_frr_route_and_bgp_peer():
    fr = cp.parse_frr(output(HYB, "hub", cp.frr_cmd("tgw-rt", "192.168.10.10")))
    assert (fr["prefix"], fr["protocol"], fr["vrf"]) == ("192.168.10.0/24", "bgp", "tgw-rt")
    assert [(h["ip"], h["dev"]) for h in fr["nexthops"]] == [("169.254.10.2", "vpn0t1"), ("169.254.10.6", "vpn0t2")]
    assert {p["peer"] for p in fr["paths"]} == {"169.254.10.2", "169.254.10.6"}
    assert all(p["aspath"] == "65010" and p["hostname"] == "onprem1" for p in fr["paths"])
    entry, detail = cp.frr_entry(fr)
    assert entry == "192.168.10.0/24 via 169.254.10.2 dev vpn0t1, via 169.254.10.6 dev vpn0t2"
    assert detail.startswith("FRR's route: BGP, peers 169.254.10.2 (onprem1, AS path 65010)")
    # cloudsync's transit gateway routes are kernel routes, which stay the kernel's (and the export's)
    hub = hop_out(HYB, "hub", "10.20.1.10", "192.168.10.10", "vpn0t2")
    best = cp.route_decision(hub, "vpn0t2", "192.168.10.10", "10.20.1.10")["route"]
    assert best["prefix"] == "10.20.0.0/16" and best["proto"] == ""
    hub = hop_out(HYB, "hub", "192.168.10.10", "10.20.1.10", "eth1")
    assert cp.route_decision(hub, "eth1", "10.20.1.10", "192.168.10.10")["route"]["proto"] == "bgp"


def test_xfrm_tunnels_and_policies():
    t = cp.parse_xfrm(output(HYB, "hub", cp.tunnel_cmd()))
    assert {n: (d["kind"], d["if_id"], d["parent"]) for n, d in t["links"].items()} == {
        "vpn0t1": ("xfrm", 0x65, "eth2"), "vpn0t2": ("xfrm", 0x66, "eth3")}
    out = [p for p in t["policies"] if p["dir"] == "out"]
    assert {(p["src"], p["dst"], p["if_id"]) for p in out} == {("203.0.113.11", "198.51.100.10", 0x65),
                                                               ("203.0.113.13", "198.51.100.10", 0x66)}


def test_through_a_vpn_tunnel_both_ways(monkeypatch):
    """app1 to the data center: the hub's route is FRR's (BGP, the customer's routers announce it), the packet goes
    into an IPsec tunnel and comes out on onprem1; the reply comes back through a tunnel to cloudsync's kernel route
    on the hub, and the security group lets it in by connection tracking."""
    d = query(monkeypatch, HYB_LAB, [HYB], ["h1"], src="app1", dst="lan1", proto="tcp", port="80")
    assert d["verdict"] == {"ok": True, "text": "Reached lan1 on TCP 80: the connection opened"}
    assert [h["kind"] for h in d["hops"]] == ["security group", "network ACL", "route table",
                                              "transit gateway route table", "tunnel", "gateway", "destination"]
    tgw, tun, gw = d["hops"][3:6]
    assert tgw["name"] == "tgw-rt (tgw-rtb-6699e52c18ce3e032)" and tgw["entry"].startswith("192.168.10.0/24 via")
    assert "FRR's route: BGP, peers 169.254.10.2 (onprem1" in tgw["detail"] and tgw["detail"].endswith("next: onprem1")
    assert (tun["name"], tun["entry"]) == ("vpn0t2 → onprem1 tunnel2", "IPsec (ESP) 203.0.113.13 → 198.51.100.10, out eth3")
    assert gw["node"] == "onprem1"
    r = d["reply"]
    assert [h["kind"] for h in r] == ["gateway", "tunnel", "transit gateway route table", "route table", "network ACL",
                                      "security group", "source"]
    assert r[0]["entry"].startswith("10.20.0.0/16 via 169.254.10.1 dev tunnel1") and "BGP" in r[0]["detail"]
    assert r[2]["entry"] == "10.20.0.0/16 → tgw-attach-22d649b7d1f37e05b (vpc-40e993c3511f029fb, propagated)"
    assert "as the reply enters subnet app" in r[4]["detail"] and "stateless" in r[4]["detail"]
    assert r[5]["entry"].startswith("reply of an allowed connection")
    assert "hub: vtysh -c 'show ip route vrf tgw-rt 192.168.10.10 json' -c 'show bgp vrf tgw-rt ipv4 unicast " \
           "192.168.10.10 json'" in d["source"]


def test_a_request_through_the_tunnel_inbound(monkeypatch):
    d = query(monkeypatch, HYB_LAB, [HYB], ["h2"], src="lan1", dst="app1", proto="tcp", port="80")
    assert d["verdict"]["ok"] is True
    sg = next(h for h in d["hops"] if h["kind"] == "security group")
    assert sg["entry"] == "inbound rule: TCP 80, source 192.168.0.0/16"
    assert [h["kind"] for h in d["reply"]][-1] == "source" and d["reply"][0]["entry"].startswith("reply of an allowed")
    d = query(monkeypatch, HYB_LAB, [HYB], ["h3"], src="app1", dst="lan1", proto="icmp")
    assert d["verdict"]["text"] == "Reached lan1 on ping: it answered the ping"


# ---------------------------------------------------------------- IPv6 (cloud-design-zones-ipv6-dual-stack)

V6, V6_LAB = "zones-ipv6.txt", "cloud-design-zones-ipv6-dual-stack"
V6_CUT = "zones-ipv6-no-reply-rule.txt"     # the same deploy, after the ACL lost its inbound rule 120
W16, U6 = "2400:6500:1::a", "2001:db8:ffff::10"


def test_ipv6_commands_and_parsing():
    assert cp.source_cmd(U6).startswith("ip -6 route get 2001:db8:ffff::10")
    assert "ip -6 rule show" in cp.hop_cmd(U6, W16, "eth1") and cp.probe_cmd("icmp", U6, "").startswith("ping -6 ")
    assert cp.match_words("tcp", [U6], 80) == "ip6 daddr 2001:db8:ffff::10 tcp dport 80 tcp flags & (syn | ack) == syn"
    assert cp.reply_words("icmp", [U6], [W16], "") == ["ip6 saddr 2001:db8:ffff::10 icmpv6 type echo-reply",
                                                         "ip6 daddr 2400:6500:1::a icmpv6 type echo-reply"]
    assert cp.reply_words("udp", [U6], [W16], 53) == []
    h = hop_out(V6, "vrouter", U6, W16, "eth1")
    assert (h["route"]["dev"], h["route"]["via"]) == ("eth8", "fe80::2")
    d = cp.route_decision(h, "eth1", W16, U6)
    assert d["ok"] and d["route"]["prefix"] == "::/0" and d["table"] == "rt-private-a"
    assert cp.parse_addr6(output(V6, "user", cp.addr6_cmd()))[0] == ("eth1", U6)
    p = cp.passes(trace_out(V6, "eigw", "y1"))
    assert any(cp.entry(x)["pre"].get("saddr") == U6 for x in p)      # the reply's own trace rule caught it


def test_ipv6_both_ways_through_the_egress_only_gateway(monkeypatch):
    d = query(monkeypatch, V6_LAB, [V6], ["y1"], src="web1", dst="user", ip="IPv6", proto="tcp", port="80")
    assert d["verdict"] == {"ok": True, "text": "Reached user on TCP 80: the connection opened"}
    assert (d["flow"]["src"], d["flow"]["dst"], d["flow"]["ip"]) == (W16, U6, "IPv6")
    sg, nacl, rt, eigw, inet, dst = d["hops"]
    assert nacl["entry"] == "rule 120 allow: TCP 80 ::/0"
    assert (rt["name"], rt["entry"]) == ("rt-private-a (rtb-ea0dc976307b1f986)", "::/0 → eigw-b33410549bd85c980")
    assert (eigw["kind"], inet["kind"], dst["name"]) == ("gateway", "gateway", "user (2001:db8:ffff::10)")
    inet_r, eigw_r, local, nacl_r, sg_r, back = d["reply"]
    # the Internet router's route back is FRR's static route; the gateway passes the reply by connection tracking
    assert (inet_r["entry"], inet_r["detail"]) == ("2400:6500:1::/64 via 2001:db8:ff01::1 dev eth2",
                                                   "FRR's route: static route; next: eigw")
    assert eigw_r["entry"] == "a reply to what the VPC started"
    assert (local["name"], local["entry"]) == ("local route of vpc-prod", "2400:6500:1::a/128 dev eth1")
    assert nacl_r["entry"] == "rule 120 allow: TCP 1024-65535 ::/0" and "stateless" in nacl_r["detail"]
    assert sg_r["entry"].startswith("reply of an allowed connection") and back["kind"] == "source"


def test_ipv6_the_reply_needs_its_own_nacl_rule(monkeypatch):
    """The classic fault: a stateless ACL without the ephemeral ports inbound lets the request out and drops the
    reply."""
    d = query(monkeypatch, V6_LAB, [V6_CUT, V6], ["y5"], src="web1", dst="user", ip="IPv6", proto="tcp", port="80")
    assert d["verdict"] == {"ok": False, "text": "The request arrives; the reply is dropped by NACL rule * on subnet "
                                                 "ingress (acl-006d81ec4a9d05030, subnet a-private)"}
    assert d["hops"][-1]["ok"] is True and d["hops"][-1]["entry"].startswith("it sent a reply")
    assert not any(h["decided"] for h in d["hops"])
    r = d["reply"][-1]
    assert (r["kind"], r["entry"], r["decided"]) == ("network ACL", "rule *: deny", True)


def test_ipv6_drops(monkeypatch):
    d = query(monkeypatch, V6_LAB, [V6], ["y2"], src="web1", dst="user", ip="IPv6", proto="tcp", port="5201")
    assert d["verdict"]["text"] == "Dropped by NACL rule * on subnet egress (acl-006d81ec4a9d05030, subnet a-private)"
    d = query(monkeypatch, V6_LAB, [V6], ["y3"], src="user", dst="web1", ip="IPv6", proto="tcp", port="80")
    assert d["verdict"]["text"] == ("Dropped at eigw · egress-only internet gateway: eigw-b33410549bd85c980: started "
                                    "from outside, dropped")
    d = query(monkeypatch, V6_LAB, [V6], ["y4"], src="web1", dst="web2", ip="IPv6", proto="icmp")
    assert d["verdict"]["text"] == "Reached web2 on ping: it answered the ping"
    assert next(h for h in d["hops"] if h["kind"] == "security group" and h["detail"]
                .startswith("inbound"))["entry"] == "inbound rule: all ICMPV6, source 2400:6500:1::/56"


def test_ipv4_unchanged_with_the_reply(monkeypatch):
    """IPv4 in the same series (its availability-zones step, captured without the export): request and reply."""
    d = query(monkeypatch, AZ, ["zones-az.txt"], ["z1"], src="web1", dst="web2", proto="tcp", port="80")
    assert d["verdict"] == {"ok": True, "text": "Reached web2 on TCP 80: the connection opened"}
    assert d["flow"]["ip"] == "IPv4" and [h["kind"] for h in d["reply"]][-1] == "source"
    assert all("ip6" not in c for c in d["source"])


# ---------------------------------------------------------------- VLAN subinterfaces

def _links(name, node, cmd):
    return output(name, node, cmd).split("\n---\n")[0] + "\n"


def test_a_vlan_subinterface_reaches_the_same_tag_on_the_far_end(monkeypatch):
    """cloud-design-zones: the VPC router sends the NAT gateway's subnet out eth1.240 (802.1Q tag 240 on eth1); za
    takes the tag on br0.240, the bridge eth1 belongs to (its NAT gateway's VRF). And back: br0.240's frames leave
    by the bridge's ports, and only vrouter has tag 240 on its end."""
    za = _links("zones-az.txt", "za", cp.hop_cmd("10.32.16.10", "10.32.0.10", "eth2"))
    vr = _links("zones-az.txt", "vrouter", cp.hop_cmd("10.32.16.10", "10.32.0.10", "eth1"))
    web1 = "1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536\n"
    lv, lz = cp.parse_links(vr), cp.parse_links(za)
    assert (lv["eth1.240"]["kind"], lv["eth1.240"]["vlan"], lv["eth1.240"]["parent"]) == ("vlan", 240, "eth1")
    assert (lz["br0.240"]["vlan"], lz["br0.240"]["parent"], lz["br0.240"]["master"]) == (240, "br0", "natgw")
    assert "vlan" not in lz["br0"] and lz["br0"]["kind"] == "bridge"
    asked = {"za": za, "vrouter": vr, "web1": web1}
    monkeypatch.setattr(core, "run", lambda lab, node, cmd, via=None, timeout=60:     # no export in this capture
                        subprocess.CompletedProcess([], 0, asked[node], "") if cmd == cp.links_cmd() else
                        subprocess.CompletedProcess([], 127, "", "cloudsync: not found"))
    f = cp.Flow(cp.context(core.find_lab(AZ), {}), "web1", "203.0.113.10", None, "tcp", "80")
    assert f.next_of("vrouter", "eth1.240", lv) == ("za", "br0.240")
    assert f.next_of("za", "br0.240", lz) == ("vrouter", "eth1.240")
    assert f.next_of("vrouter", "eth1", lv) == ("za", "eth1")      # the untagged link as before


DX, DX_LAB = "hybrid-direct-connect.txt", "cloud-hybrid-dc-direct-connect"
DXB, DXB_LAB = "hybrid-dx-vpn-backup.txt", "cloud-hybrid-dc-dx-vpn-backup"


def test_through_a_direct_connect_vlan(monkeypatch):
    """cloud-hybrid-dc-direct-connect: the transit gateway's BGP route (both circuit locations, ECMP) sends the ping
    to dx2, whose transit virtual interface is VLAN 102 on eth1: it arrives on onprem2's eth2.102, the same tag on
    the other end of the cross-connect, and the trace there picks it up. (onprem1's trace was lost in the capture:
    the provider says so instead of guessing.)"""
    d = query(monkeypatch, DX_LAB, [DX], ["d2b"], src="app1", dst="lan1", proto="icmp")
    assert d["verdict"]["ok"] is True and "the trace missed the hops from onprem1 on" in d["verdict"]["text"]
    tgw, dx2, onprem2 = [h for h in d["hops"] if h["node"] in ("hub", "dx2", "onprem2")]
    assert tgw["entry"] == "192.168.10.0/24 via 10.255.101.0 dev eth4, via 10.255.102.0 dev eth5"
    assert tgw["detail"].startswith("FRR's route: BGP, peers 10.255.101.0 (dx1, AS path 65010), 10.255.102.0 (dx2")
    assert (dx2["entry"], dx2["detail"]) == ("192.168.10.0/24 via 169.254.102.2 dev eth1.102",
                                             "FRR's route: BGP, peer 169.254.102.2 (onprem2, AS path 65010); "
                                             "next: onprem2")
    assert onprem2["name"] == "onprem2 · circuit router · AS 65010" and onprem2["detail"].endswith("next: onprem1")
    assert any("iif eth2.102" in s for s in d["source"] if s.startswith("onprem2:"))


def test_the_data_center_prefers_the_circuits(monkeypatch):
    """cloud-hybrid-dc-dx-vpn-backup: onprem1 now sends the cloud's range to onprem2 (iBGP, learned over the
    circuits: AS 64513, the Direct Connect gateway's), not into its own tunnels."""
    d = query(monkeypatch, DXB_LAB, [DXB], ["e1b"], src="lan1", dst="app1", proto="tcp", port="80")
    h = d["hops"][0]
    assert (h["node"], h["entry"]) == ("onprem1", "10.20.0.0/16 via 192.168.255.1 dev eth4")
    assert h["detail"].startswith("FRR's route: BGP, peer 192.168.255.1 (onprem2, AS path 64513)")
