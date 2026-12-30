"""Convergence runs (convergence.py, levers.py's fault levers and CLI knobs, viewer-runs.js's RUNS.convVerdict):
the declaration, values refused outside it, the readers of FRR logs, `ip monitor route` and tshark, the floods
and the event strip built from them, and the verdict rules. Shapes follow real runs on ospf-convergence-bfd
(Dec 6)."""
import json
import shutil
import subprocess
import types
from pathlib import Path

import pytest

from pyite import convergence, core, faults, levers

NODES = {"h1": {"kind": "host"}, "h2": {"kind": "host"}, "r1": {"kind": "srl"}, "r2": {"kind": "frr"},
         "r3": {"kind": "srl"}, "r4": {"kind": "frr"}}
L = lambda a, ai, b, bi: types.SimpleNamespace(a=a, a_if=ai, b=b, b_if=bi, id=f"{a}:{ai}--{b}:{bi}")
LINKS = [L("h1", "eth1", "r1", "e1-1"), L("r1", "e1-2", "r2", "eth1"), L("r1", "e1-3", "r3", "e1-1"),
         L("r2", "eth2", "r4", "eth1"), L("r3", "e1-2", "r4", "eth2"), L("r4", "eth3", "h2", "eth1")]


def conv_spec(**kw):
    s = {
        "workload": "convergence", "protocol": "ospf", "probe": {"node": "h1", "dst": "192.168.2.10"}, "seconds": 50, "settle": 6,
        "levers": [
            {"id": "fault", "kind": "fault", "label": "Failure", "default": "silent", "choices": [
                {"value": "silent", "label": "r1–r2 goes silent", "fault": "silent", "link": "r2:eth1"},
                {"value": "cut", "label": "Pull r1–r2", "fault": "cut", "link": "r2:eth1"},
                {"value": "hang", "label": "Freeze r2", "fault": "hang", "node": "r2"}]},
            {"id": "bfd", "label": "BFD", "role": "bfd", "default": "on", "choices": [
                {"value": "on", "label": "On", "cmd": {"r1": ["enter candidate", "set / x enable-bfd true", "commit now"],
                                                     "r2": ["configure terminal", "interface eth1", " ip ospf bfd", "end"]}},
                {"value": "off", "label": "Off", "cmd": {"r2": ["configure terminal", "interface eth1", " no ip ospf bfd", "end"]}}]},
            {"id": "dead", "label": "Dead interval", "role": "hello", "range": [4, 40], "step": 1, "default": 40,
             "cmd": {"r2": ["configure terminal", "interface eth1", " ip ospf dead-interval {v}", "end"]}},
        ],
    }
    s.update(kw)
    return s


def lab_with(spec, lab_id="ospf-convergence-bfd"):
    return types.SimpleNamespace(id=lab_id, nodes=NODES, links=LINKS, data={"views": [{"runs": spec}]})


# ---------------------------------------------------------------- the declaration
def test_a_convergence_declaration_passes():
    assert levers.validate(lab_with(conv_spec())) == []


def test_bad_fault_levers_and_cli_knobs_are_named():
    s = conv_spec(seconds=200, settle=-1, protocol="rip", probe={"node": "h1", "dst": "h2"}, classes=[{"id": "x", "label": "X"}])
    s["levers"] = [
        {"id": "fault", "kind": "fault", "default": "x", "choices": [
            {"value": "x", "fault": "explode", "link": "r2:eth1"},
            {"value": "y", "fault": "silent", "link": "r9:eth1"},
            {"value": "z", "fault": "hang", "node": "nobody"},
            {"value": "w", "fault": "cut", "link": "r2:eth1", "cmd": "reboot"}]},
        {"id": "bfd", "role": "magic", "default": "on", "choices": [{"value": "on", "cmd": {"h1": "ip link set eth1 down", "r7": ["x"]}}]},
        {"id": "yes", "default": True, "choices": [{"value": True, "cmd": {"r2": ["x"]}}]},   # YAML's unquoted on
        {"id": "t", "range": [1, 9], "default": 2, "cmd": {"r2": ["timers {nolever}"]}},
    ]
    errs = "\n".join(levers.validate(lab_with(s)))
    for want in ("fault must be one of cut, silent, hang", "'y': silent needs link", "'z': hang needs node",
                 "a fault lever runs no commands", "role must be one of", "'h1', which is no router", "'r7', which is no router",
                 "'yes': choices need distinct values", "uses {nolever}", "protocol must be one of", "probe needs node",
                 "seconds must be a whole number from 5 to 90", "settle must be", "has no classes"):
        assert want in errs, want
    no_fault = conv_spec(levers=[conv_spec()["levers"][1]])
    assert any("needs a lever of kind fault" in e for e in levers.validate(lab_with(no_fault)))
    assert any("workload must be convergence" in e for e in levers.validate(lab_with(conv_spec(workload="chaos"))))


def test_troubleshooting_labs_get_no_convergence_levers():
    errs = levers.validate(lab_with(conv_spec(), "ospf-troubleshooting"))
    assert errs and "troubleshooting" in errs[0]


def test_values_outside_the_declaration_are_refused():
    s = levers.spec(lab_with(conv_spec()))
    for bad in ({"fault": "reboot"}, {"fault": "silent; reboot"}, {"fault": 1}, {"bfd": "maybe"}, {"bfd": True},
                {"dead": 3}, {"dead": 41}, {"dead": "40; reboot"}, {"dead": float("inf")}, {"nolever": "on"}):
        with pytest.raises(ValueError):
            levers.resolve(s, bad, {})


def test_cli_blocks_one_session_per_node_and_the_fault_chosen():
    lab = lab_with(conv_spec())
    s = levers.spec(lab)
    v = levers.resolve(s, {"dead": 12, "fault": "cut"}, {})
    assert levers.commands(lab, s, v) == []                 # nothing for a shell: these levers type into the CLI
    assert levers.cli_blocks(lab, s, v) == [
        ("r1", ["enter candidate", "set / x enable-bfd true", "commit now"]),
        ("r2", ["configure terminal", "interface eth1", " ip ospf bfd", "end",
                "configure terminal", "interface eth1", " ip ospf dead-interval 12", "end"])]
    assert levers.fault_of(s, v) == {"value": "cut", "label": "Pull r1–r2", "fault": "cut", "link": "r2:eth1", "node": None}
    assert levers.fault_of(s, levers.resolve(s, {"fault": "hang"}, {}))["node"] == "r2"


def test_apply_types_into_the_cli_and_reset_repairs_a_fault(monkeypatch, tmp_path):
    lab = lab_with(conv_spec())
    typed, repaired = [], []
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "run", lambda *a, **k: subprocess.CompletedProcess([], 0, "", ""))
    monkeypatch.setattr(core, "run_lines", lambda lab, node, lines, timeout=120: typed.append((node, lines)) or subprocess.CompletedProcess([], 0, "r2# end", ""))
    monkeypatch.setattr(faults, "restore_all", lambda lab: repaired.append(1) or ["link:r1:e1-2--r2:eth1"])
    r = levers.apply(lab, {"bfd": "off"})
    assert typed == [("r2", ["configure terminal", "interface eth1", " no ip ospf bfd", "end",
                             "configure terminal", "interface eth1", " ip ospf dead-interval 40", "end"])]
    assert "r2#  no ip ospf bfd" in r["commands"] and not repaired
    r = levers.apply(lab, {}, reset=True)
    assert repaired and r["commands"][0] == "# repaired link:r1:e1-2--r2:eth1" and levers.saved(lab)["bfd"] == "on"
    # the CLI's own error stops the apply and says what it was
    monkeypatch.setattr(core, "run_lines", lambda *a, **k: subprocess.CompletedProcess([], 0, "r2(config-if)#  ip ospf bfdx\n% Unknown command:  ip ospf bfdx\n", ""))
    with pytest.raises(core.LabError, match="Unknown command"):
        levers.apply(lab, {})


def test_the_silent_fault_drops_egress_on_both_ends_and_only_its_own_filter_goes(monkeypatch, tmp_path):
    lab = types.SimpleNamespace(id="x", nodes=NODES, links=LINKS)
    ran = []
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "pid", lambda lab, n: {"r1": 11, "r2": 22}[n])
    monkeypatch.setattr(core, "find_link", lambda lab, ref: LINKS[1])
    monkeypatch.setattr(core, "sh", lambda argv, timeout=10: ran.append(argv) or subprocess.CompletedProcess(argv, 0, "", ""))
    faults._state.pop("x", None)
    f = faults.apply(lab, "link", "r2:eth1", "silent")
    assert f["mode"] == "silent" and f["links"] == []           # no link goes down: carrier stays up
    adds = [a for a in ran if "filter" in a]
    assert [a[2] for a in adds] == ["11", "22"] and all(a[-6:] == ["egress", "pref", "49152", "matchall", "action", "drop"] for a in adds)
    ran.clear()
    faults.restore(lab, f["id"])
    assert [a[5:] for a in ran] == [["filter", "del", "dev", "e1-2", "egress", "pref", "49152"],
                                    ["filter", "del", "dev", "eth1", "egress", "pref", "49152"]]
    faults._state.pop("x", None)


# ---------------------------------------------------------------- readers
FRR_LOG = """2026/12/07 04:12:39.059192 OSPF: [Y05P2-YJVXY] AdjChg: Nbr 10.255.0.1, NbrIP 10.0.1.0 (default) on eth1:10.0.1.1: Full -> Deleted (InactivityTimer)
2026/12/07 04:12:44.100000 OSPF: [Y05P2-YJVXY] AdjChg: Nbr 10.255.0.1, NbrIP 10.0.1.0 (default) on eth1:10.0.1.1: Init -> Full (LoadingDone)
2026/12/07 04:13:01.5 ISIS: [J1D8B-7XN0W] %ADJCHANGE: Adjacency to r3 (eth2) for level-2 changed from Up to Down, holding time expired
some other line
"""


def test_frr_log_lines_become_adjacency_events():
    ev = convergence.parse_frr_log(FRR_LOG)
    assert [(e["proto"], e["down"]) for e in ev] == [("ospf", True), ("ospf", False), ("isis", True)]
    assert ev[0]["t"] == pytest.approx(1796616759.059192) and ev[0]["iface"] == "eth1" and ev[0]["reason"] == "InactivityTimer"
    assert ev[2]["neighbor"] == "r3" and ev[2]["reason"] == "holding time expired"
    assert convergence.parse_frr_log(FRR_LOG, "+0100")[0]["t"] == pytest.approx(1796616759.059192 - 3600)


def test_ip_monitor_route_lines():
    text = """[2026-12-07T04:12:39.069785] 192.168.1.0/24 nhid 34 via 10.0.4.0 dev eth2 proto ospf metric 20
[2026-12-07T04:12:39.069800] id 34 via 10.0.4.0 dev eth2 scope link proto ospf
[2026-12-07T04:12:40.000001] Deleted 10.0.1.0/31 nhid 30 dev eth1 proto ospf metric 20
"""
    r = convergence.parse_monitor(text)
    assert [(x["prefix"], x["via"], x["dev"], x["deleted"]) for x in r] == [("192.168.1.0/24", "10.0.4.0", "eth2", False),
                                                                          ("10.0.1.0/31", None, "eth1", True)]
    assert r[0]["t"] == pytest.approx(1796616759.069785)


def row(t, mac, *, ip="", sta="", diag="", lsas=None, lsp=None):
    ty = ids = adv = seq = ""
    if lsas:
        ty, ids, adv, seq = (",".join(x[i] for x in lsas) for i in range(4))
    vals = [str(t), mac, ip, sta, diag, "4" if lsas else "", ty, ids, adv, seq, lsp[0] if lsp else "", lsp[1] if lsp else "", "", ""]
    return "\x1f".join(vals)


MAC = {("r1", "e1-2"): {"1a:15:02:ff:00:02"}, ("r2", "eth1"): {"aa:00:00:00:02:01"}, ("r1", "e1-3"): {"1a:15:02:ff:00:03"},
       ("r3", "e1-1"): {"1a:7d:04:ff:00:01"}, ("r2", "eth2"): {"aa:00:00:00:02:02"}, ("r4", "eth1"): {"aa:00:00:00:04:01"},
       ("r3", "e1-2"): {"1a:7d:04:ff:00:02"}, ("r4", "eth2"): {"aa:00:00:00:04:02"}}
LINKD = {l.id: {"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in LINKS}
T0 = 1796616756.30


def captured():
    """Shaped like the real run: r2 (FRR) detects at +2.76 s and floods; r1 floods its own 0.17 s later."""
    r2lsa = [("1", "10.255.0.2", "10.255.0.2", "0x80000006")]
    r1lsa = [("1", "10.255.0.1", "10.255.0.1", "0x8000000b")]
    rows = {
        "r1:e1-2--r2:eth1": [row(T0 - 0.5, "1a:15:02:ff:00:02", ip="10.0.1.0", sta="0x03", diag="0x00")],
        "r2:eth2--r4:eth1": [row(T0 - 20, "aa:00:00:00:02:02", ip="10.0.3.0", lsas=[("1", "10.255.0.2", "10.255.0.2", "0x80000005")]),
                             row(T0 + 2.7594, "aa:00:00:00:02:02", ip="10.0.3.0", lsas=r2lsa),
                             row(T0 + 2.9361, "aa:00:00:00:04:01", ip="10.0.3.1", lsas=r1lsa)],
        "r3:e1-2--r4:eth2": [row(T0 + 2.7596, "aa:00:00:00:04:02", ip="10.0.4.1", lsas=r2lsa),
                             row(T0 + 2.9360, "1a:7d:04:ff:00:02", ip="10.0.4.0", lsas=r1lsa)],
        "r1:e1-3--r3:e1-1": [row(T0 + 2.7611, "1a:7d:04:ff:00:01", ip="10.0.2.1", lsas=r2lsa),
                             row(T0 + 2.9340, "1a:15:02:ff:00:03", ip="10.0.2.0", lsas=r1lsa),
                             row(T0 + 3.0, "1a:15:02:ff:00:03", ip="10.0.2.0", lsas=r2lsa)],   # flooded back: not new
        "h1:eth1--r1:e1-1": [], "r4:eth3--h2:eth1": [],
    }
    return {k: convergence.parse_tshark("\n".join(v)) for k, v in rows.items()}


def test_tshark_rows_and_the_floods_they_show():
    cap = captured()
    assert cap["r1:e1-2--r2:eth1"][0]["bfd"] == 3
    assert cap["r2:eth2--r4:eth1"][1]["lsas"][0] == {"key": "1/10.255.0.2/10.255.0.2", "seq": 0x80000006, "type": "1",
                                                      "id": "10.255.0.2", "adv": "10.255.0.2"}
    fl = convergence.floods(cap, LINKD, MAC, T0, ["r1", "r2", "r3", "r4"])
    assert [(f["origin"], hex(f["seq"])) for f in fl] == [("r2", "0x80000006"), ("r1", "0x8000000b")]
    assert {n: round((t - fl[0]["t"]) * 1000, 1) for n, t in fl[0]["receipts"].items()} == {"r2": 0.0, "r4": 0.0, "r3": 0.2, "r1": 1.7}
    assert fl[0]["missing"] == [] and set(fl[1]["receipts"]) == {"r1", "r2", "r3", "r4"}   # r2 gets r1's via r4
    lsp = convergence.parse_tshark(row(T0 + 1, "aa:00:00:00:04:02", lsp=("0000.0000.0004.00-00", "0x0000000c")))
    assert lsp[0]["lsas"] == [{"key": "lsp/0000.0000.0004.00-00", "seq": 12, "id": "0000.0000.0004.00-00"}]
    hung = convergence.floods(cap, LINKD, MAC, T0, ["r1", "r2", "r3", "r4"], hung=["r3"])
    assert "r3" not in hung[0]["receipts"] and hung[0]["missing"] == []


def test_build_the_strip_bfd_detection_from_the_log():
    cap = captured()
    logs = {"r2": convergence.parse_frr_log(FRR_LOG.splitlines()[0]), "r4": []}
    probe = {"down_s": 2.92, "lost": 292, "sent": 587, "back_at": T0 + 3.304}
    mons = {"r4": convergence.parse_monitor("[2026-12-07T04:12:39.069785] 192.168.1.0/24 nhid 34 via 10.0.4.0 dev eth2 proto ospf metric 20")}
    spf = {"r4": {"runs": 2, "last_t": T0 + 2.64}, "r2": {"runs": 0, "last_t": T0 - 100}}
    fault = {"label": "r1–r2 goes silent", "fault": "silent", "link": "r2:eth1", "link_id": "r1:e1-2--r2:eth1"}
    out = convergence.build(LINKD, fault, T0, T0 + 5.5, probe, logs, cap, MAC, mons, spf, {"r2": {"dead_s": 40}},
                            ["r1", "r2", "r3", "r4"], "192.168.1.10", "192.168.2.10", "ospf")
    assert out["bfd_on_link"] and out["detection"] == {"t_ms": 2759.2, "by": "bfd", "node": "r2"}
    assert out["tiles"] == {"downtime_s": 2.92, "lost": 292, "sent": 587, "back": True, "detected_ms": 2759.2, "flooded_ms": 1.7}
    kinds = [e["kind"] for e in out["events"]]
    assert kinds[0] == "fault" and kinds[-1] == "restore" and kinds.index("adj") < kinds.index("flood") < kinds.index("back")
    adj = next(e for e in out["events"] if e["kind"] == "adj")
    assert adj["text"] == "OSPF neighbor 10.255.0.1 down on r2 (BFD told it)" and "FRR log" in adj["src"]
    assert [e["node"] for e in out["events"] if e["kind"] == "spf"] == ["r4"]   # r2 ran none during the run
    assert next(e for e in out["events"] if e["kind"] == "route")["text"] == "r4: route 192.168.1.0/24 via 10.0.4.0"
    assert all(e["src"] for e in out["events"])                               # every event says where it comes from


def test_how_a_router_noticed():
    e = {"reason": "InactivityTimer"}
    assert convergence._how(e, {"fault": "silent"}, True, 2.8, 40) == "bfd"
    assert convergence._how(e, {"fault": "silent"}, False, 39.9, 40) == "timer"
    assert convergence._how(e, {"fault": "silent"}, True, 39.0, 40) == "timer"     # BFD was up but the timer ran out first
    assert convergence._how({"reason": "InterfaceDown"}, {"fault": "silent"}, False, 0.01, 40) == "carrier"
    assert convergence._how(e, {"fault": "cut"}, True, 0.01, 40) == "carrier"
    assert convergence._how({"reason": "holding time expired"}, {"fault": "silent"}, False, 27, None) == "timer"
    assert convergence._how({"reason": "bfd session went down"}, {"fault": "silent"}, False, 1, None) == "bfd"


# ---------------------------------------------------------------- the verdict (viewer-runs.js, under node)
RUNS_JS = Path(__file__).resolve().parents[1] / "ui" / "viewer-runs.js"
STUBS = """
const vm = require("vm"), fs = require("fs");
const ctx = vm.createContext({EXT: {boot: [], map: [], side: {}}, V: {lab: {views: []}}, LAB_ID: "x",
  store: {get: (k, d) => d, set() {}}, addEventListener() {}, $: () => null, $$: () => [], esc: s => String(s),
  api: async () => ({}), post: async () => ({}), fit() {}, console});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), ctx);
console.log(vm.runInContext(`JSON.stringify(${process.argv[2]})`, ctx));
"""


def verdict(run, pinned=None):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    r = subprocess.run([node, "-e", STUBS, str(RUNS_JS), f"RUNS.convVerdict({json.dumps(run)}, {json.dumps(pinned)})"],
                       capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


def crun(det_ms, by, down_s, back_ms, bfd="On", **kw):
    r = {"kind": "convergence", "protocol": "ospf", "seconds": 50, "fault": {"label": "r1–r2 goes silent"},
         "tiles": {"downtime_s": down_s, "lost": int(down_s * 100), "sent": 600, "back": True, "detected_ms": det_ms, "flooded_ms": 2},
         "flooded": {"ms": 2, "of": "r2's Router-LSA", "all": True},
         "detection": {"t_ms": det_ms, "by": by, "node": "r2"},
         "events": [{"t_ms": 0, "kind": "fault"}, {"t_ms": back_ms, "kind": "back"}],
         "floods": [{"label": "r2's Router-LSA", "seq": "0x80000006", "origin": "r2", "t_ms": det_ms,
                     "receipts": [{"node": "r4", "t_ms": det_ms}, {"node": "r1", "t_ms": det_ms + 2}], "missing": []}],
         "timers": {"r2": {"dead_s": 40, **({"bfd": {"remote_tx_ms": 1000, "remote_mult": 3, "detect_ms": 3000}} if by == "bfd" else {})}},
         "spf": {"r2": {"runs": 2, "delay_ms": 0, "hold_min_ms": 50, "hold_max_ms": 5000, "lsa_min_ms": 5000}},
         "levers": [{"id": "bfd", "label": "BFD", "role": "bfd", "value": bfd.lower(), "text": bfd}]}
    r.update(kw)
    return r


def test_verdict_bfd_against_the_dead_interval():
    bfd, dead = crun(2759, "bfd", 2.92, 3304), crun(38100, "timer", 38.4, 38600, bfd="Off")
    v = verdict(bfd, dead)
    assert v["head"] == "BFD noticed the failure in 2.76 s; without it the dead interval took 38.1 s."
    assert any("after 3 missed packets at the slower side's pace (1000 ms): 3.00 s at most" in w for w in v["why"])
    assert any("Against the pinned run (BFD: Off → On): detection 38.1 s → 2.76 s, downtime 38.4 s → 2.92 s" in w for w in v["why"])
    v = verdict(dead, bfd)
    assert v["head"].startswith("The dead interval noticed the failure: 38.1 s after it began.")
    assert any("dead interval (40 s)" in w and "BFD was off" in w for w in v["why"])
    assert any("With BFD (the pinned run) the same failure was noticed in 2.76 s." in w for w in v["why"])


def test_verdict_carrier_throttling_and_no_way_back():
    v = verdict(crun(4, "carrier", 0.6, 600))
    assert v["head"] == "The routers knew at once: the interface went down 4.0 ms after r1–r2 goes silent. Traffic was back after 600 ms."
    v = verdict(crun(4, "carrier", 6.1, 6100))                 # noticed at once, back six seconds later, no route change seen
    assert v["head"] == ("The interface went down at once (4.0 ms), but traffic came back only 6.10 s after that, though "
                         "the new LSA reached every router in 2.0 ms. The run saw no route change on its routers, so it cannot say where the rest of the time went.")
    assert any("r2 waits 0 ms before an SPF" in w and "5000 ms between two copies" in w for w in v["why"])
    late = crun(4, "carrier", 6.1, 6100, events=[{"t_ms": 0, "kind": "fault"}, {"t_ms": 6050, "kind": "route", "node": "r3"},
                                                 {"t_ms": 6100, "kind": "back"}])
    assert verdict(late)["head"] == ("The interface went down at once (4.0 ms), but the routes changed only at +6.05 s (r3 at +6.05 s) "
                                     "and traffic came back at +6.10 s: most of the time went between noticing the failure and the route change.")


def test_verdict_routes_changed_early_traffic_late():
    """#222: TI-LFA, BFD on: the routes changed by +318 ms, traffic was back at +1.27 s. No waits before SPF to blame."""
    run = crun(206, "bfd", 1.27, 1270, protocol="isis", events=[{"t_ms": 0, "kind": "fault"}, {"t_ms": 279, "kind": "route", "node": "r3"},
                                                                {"t_ms": 318, "kind": "route", "node": "r1"}, {"t_ms": 1270, "kind": "back"}])
    v = verdict(run)
    assert v["head"] == ("BFD noticed the failure in 206 ms and routes changed by +318 ms (r3 at +279 ms, r1 at +318 ms), "
                         "but traffic only came back at +1.27 s: 952 ms after that.")
    assert "SPF" not in v["head"] and not any("waits 0 ms before an SPF" in w for w in v["why"])
    assert any("do not show what held traffic up after +318 ms" in w for w in v["why"])
    run = crun(900, "bfd", 50, 0, protocol="isis")
    run["tiles"]["back"] = False
    run["levers"].append({"id": "ol", "label": "r2's overload bit", "role": "drain", "value": "on", "text": "Set"})
    v = verdict(run)
    assert v["head"] == "Traffic never came back: r2's overload bit kept it off the only other path."
    run["levers"].pop()
    assert verdict(run)["head"] == "Traffic did not come back within 50 s of r1–r2 goes silent."
    isis = crun(27000, "timer", 27.5, 27600, protocol="isis")
    assert verdict(isis)["head"].startswith("The hold time noticed the failure: 27.0 s after it began.")


def test_a_router_that_keeps_no_log_has_noticed_by_its_first_new_lsa():
    """SR Linux keeps no log the run can read: its new LSA is the evidence, and it says so."""
    fault = {"label": "r1–r2 goes silent", "fault": "silent", "link": "r2:eth1", "link_id": "r1:e1-2--r2:eth1"}
    out = convergence.build(LINKD, fault, T0, T0 + 5.5, {"down_s": 2.9, "lost": 290, "sent": 580, "back_at": T0 + 3.3},
                            {}, captured(), MAC, {}, {}, {"r2": {"dead_s": 40}}, ["r1", "r2", "r3", "r4"], None, "192.168.2.10", "ospf")
    assert out["detection"] == {"t_ms": 2759.4, "by": "bfd", "node": "r2", "seen": "lsa"}
    assert not [e for e in out["events"] if e["kind"] in ("adj", "route", "spf")]   # nothing measured: nothing drawn


def test_a_silent_failure_noticed_by_ldp_and_ldp_igp_sync():
    """#329: no BFD, no adjacency-down log line, a new LSA long before the dead interval, and the faulted
    interface "Sync not achieved" just before the repair: LDP noticed and synchronization moved the traffic."""
    fault = {"label": "r1–r2 goes silent", "fault": "silent", "link": "r2:eth1", "link_id": "r1:e1-2--r2:eth1"}
    cap = captured()
    cap["r1:e1-2--r2:eth1"] = []                     # no BFD on the link
    probe = {"down_s": 2.9, "lost": 290, "sent": 580, "back_at": T0 + 3.3}
    args = (LINKD, fault, T0, T0 + 5.5, probe, {}, cap, MAC, {}, {})
    tail = (["r1", "r2", "r3", "r4"], None, "192.168.2.10", "isis")
    out = convergence.build(*args, {"r2": {"dead_s": 30, "ldp_hold_s": 15, "ldpsync": "held"}}, *tail)
    assert out["detection"] == {"t_ms": 2759.4, "by": "ldpsync", "node": "r2", "seen": "lsa"}
    for timers in ({"r2": {"dead_s": 30}}, {"r2": {"dead_s": 30, "ldpsync": "achieved"}},
                   {"r2": {"dead_s": 3, "ldpsync": "held"}}):   # no sync, or the hold time could have run out by then
        assert convergence.build(*args, timers, *tail)["detection"]["by"] == "timer"


def test_ldp_sync_state_and_ldp_hold_from_frr():
    assert convergence.parse_ldpsync("eth1\n  LDP-IGP Synchronization enabled: yes\n  holddown timer in seconds: 0\n"
                                     "  State: Sync not achieved\n") == "held"
    assert convergence.parse_ldpsync("  State: Sync achieved\n") == "achieved"
    assert convergence.parse_ldpsync("  State: Sync not required\n") is None and convergence.parse_ldpsync("") is None
    disc = """Local:
  LSR Id: 10.255.0.1:0
  Transport Address (IPv4): 10.255.0.1
Discovery Sources:
  Interfaces:
    eth1: 
      LSR Id: 10.255.0.2:0
          Source address: 10.0.1.1
          Transport address: 10.255.0.2
          Hello hold time: 15 secs (due in 12 secs)
          Dual-stack capability TLV: no
    eth3: 
      LSR Id: 10.255.0.6:0
          Source address: 10.0.3.1
          Transport address: 10.255.0.6
          Hello hold time: 45 secs (due in 40 secs)
  Targeted Hellos:
"""
    assert convergence.parse_ldp_hold(disc, "eth1") == 15 and convergence.parse_ldp_hold(disc, "eth3") == 45
    assert convergence.parse_ldp_hold(disc, "eth2") is None
    assert convergence.ldpsync_cmd("ospf", "eth1") == "show ip ospf mpls ldp-sync interface eth1"


def test_verdict_credits_ldp_and_sync_not_the_hold_time():
    run = crun(12057, "ldpsync", 13.2, 13197, protocol="isis",
               timers={"r2": {"dead_s": 30, "ldp_hold_s": 15, "ldpsync": "held"}})
    v = verdict(run)
    assert v["head"] == ("LDP noticed the failure first: 12.1 s after it began, r2 advertised the link at its maximum metric, "
                         "before IS-IS's own hold time (30 s) ran out. Traffic was lost for 13.2 s.")
    assert any("Hello hold time is 15 s" in w and "Sync not achieved" in w for w in v["why"])
    assert not any("heard no IS-IS Hello" in w for w in v["why"])


def test_downtime_comes_from_the_answers_own_times():
    assert convergence.downtime({"down_s": 29.28, "stopped_at": 100.0, "back_at": 132.95}) == 32.95
    assert convergence.downtime({"down_s": 0.0, "stopped_at": None, "back_at": None}) == 0.0
    # one probe lost (#228): not 0 ms, but the gap between the answers around it, or 10 ms a probe without them
    assert convergence.downtime({"down_s": 0.0, "lost": 1, "brief": {"probes": 1, "stopped_at": 100.0, "back_at": 100.021}}) == 0.021
    assert convergence.downtime({"down_s": 0.0, "lost": 2, "brief": {"probes": 2, "stopped_at": None, "back_at": None}}) == 0.02


def test_isis_spf_runs_from_frrs_summary():
    j = {"vrfs": [{"vrf": "default", "areas": [{"area": "core", "levels": [{"id": 2, "last-run-elapsed": "00:00:20", "last-run-count": 7}]}]}]}
    assert convergence.isis_spf_runs(j) == 7 and convergence.isis_spf_runs({}) == 0


# ---------------------------------------------------------------- a gateway's failover (VRRP)
def vrow(t, ip, vrid, prio):
    f = {k: "" for k in convergence.TSHARK_FIELDS}
    f.update({"frame.time_epoch": str(t), "eth.src": "00:00:5e:00:01:01", "ip.src": ip, "vrrp.virt_rtr_id": str(vrid), "vrrp.prio": str(prio)})
    return "\x1f".join(f[k] for k in convergence.TSHARK_FIELDS)


def test_vrrp_new_master_by_source_address():
    ips = {"192.168.1.2": "r1", "192.168.1.3": "r2"}
    lan = convergence.parse_tshark("\n".join([vrow(T0 - 2, "192.168.1.2", 1, 200), vrow(T0 - 1, "192.168.1.2", 1, 200),
                                             vrow(T0 + 3.4, "192.168.1.3", 1, 100), vrow(T0 + 4.4, "192.168.1.3", 1, 100)]))
    assert lan[0]["vrrp"] == {"vrid": 1, "prio": 200}
    [v] = convergence.vrrp_changes({"sw1:eth2--r1:eth1": lan}, ips, T0)
    assert (v["kind"], v["node"], v["old"], round(v["t"] - T0, 1)) == ("master", "r2", "r1", 3.4)
    fault = {"label": "r1's LAN port goes silent", "fault": "silent", "link": "r1:eth1", "link_id": "sw1:eth2--r1:eth1"}
    links = {"sw1:eth2--r1:eth1": {"a": "sw1", "a_if": "eth2", "b": "r1", "b_if": "eth1"}}
    out = convergence.build(links, fault, T0, T0 + 6, {"down_s": 3.5, "lost": 350, "sent": 600, "back_at": T0 + 3.5},
                            {}, {"sw1:eth2--r1:eth1": lan}, {}, {}, {}, {}, ["r1", "r2"], "192.168.1.10", "192.168.2.10", "vrrp", ips)
    assert out["detection"] == {"t_ms": 3400.0, "by": "masterdown", "node": "r2"}
    assert any(e["kind"] == "vrrp" and "new master" in e["text"] for e in out["events"])
    # the master resigning (priority 0): the backup waits only its skew time
    lan2 = lan[:2] + convergence.parse_tshark(vrow(T0 + 0.01, "192.168.1.2", 1, 0) + "\n" + vrow(T0 + 0.62, "192.168.1.3", 1, 100))
    out = convergence.build(links, fault, T0, T0 + 6, {"down_s": 0.7, "lost": 70, "sent": 600, "back_at": T0 + 0.7},
                            {}, {"sw1:eth2--r1:eth1": lan2}, {}, {}, {}, {}, ["r1", "r2"], None, "192.168.2.10", "vrrp", ips)
    assert out["detection"]["by"] == "resign" and [e["text"].split(" (")[0] for e in out["events"] if e["kind"] == "vrrp"] == \
        ["r1 resigns as master of VRRP 1", "r2 is the new master of VRRP 1"]


def test_vrrp_states_from_frr():
    j = [{"vrid": 1, "priority": 100, "v4": {"status": "Backup", "addresses": ["192.168.1.1"]}, "v6": {"status": "Initialize", "addresses": []}}]
    assert convergence.vrrp_states(j) == {(1, "v4"): "Backup"}


def test_verdict_vrrp_takeover_and_the_tilfa_note():
    run = {"kind": "convergence", "protocol": "vrrp", "seconds": 30, "fault": {"label": "r1 goes silent"},
           "tiles": {"downtime_s": 3.62, "lost": 362, "sent": 600, "back": True, "detected_ms": 3580},
           "detection": {"t_ms": 3580, "by": "masterdown", "node": "r2"}, "events": [{"t_ms": 3620, "kind": "back"}],
           "timers": {"r2": {"vrrp": {"adver_ms": 1000, "master_down_ms": 3609, "skew_ms": 609, "priority": 100}}}, "levers": []}
    v = verdict(run)
    assert v["head"] == "r2 took over as master 3.58 s after r1 goes silent: it waited for its master down interval. Traffic was lost for 3.62 s."
    assert any("advertisements every 1.00 s, master down interval 3.61 s (skew 609 ms), priority 100" in w for w in v["why"])
    # silent master port: the takeover happens, but the way back still leads to the old master
    silent = {**run, "tiles": {"downtime_s": 30.07, "lost": 2656, "sent": 2746, "back": False}, "events": [{"t_ms": 30069, "kind": "restore"}]}
    assert verdict(silent)["head"] == "r2 took over as master 3.58 s after r1 goes silent, but traffic did not come back within 30 s."
    # back only after the fault was taken away is no recovery
    late = {**run, "tiles": {"downtime_s": 30.2, "back": True}, "events": [{"t_ms": 30128, "kind": "restore"}, {"t_ms": 30220, "kind": "back"}]}
    assert "did not come back" in verdict(late)["head"]
    # a pulled cable: traffic flowed on before the takeover
    cut = {**run, "fault": {"label": "r1's cable is pulled"}, "tiles": {"downtime_s": 0.0, "lost": 1, "sent": 2753, "back": True},
           "detection": {"t_ms": 2992, "by": "masterdown", "node": "r2"}, "events": [{"t_ms": 19.9, "kind": "route", "node": "r1"}]}
    assert verdict(cut)["head"] == "Traffic kept flowing before r2 took over as master (2.99 s after r1's cable is pulled)."
    cut1 = {**cut, "tiles": {"downtime_s": 0.021, "lost": 1, "sent": 2753, "back": True},   # #228: one probe lost is not 0 ms
            "events": cut["events"] + [{"t_ms": 25.0, "kind": "back"}]}
    assert verdict(cut1)["head"] == "Traffic was lost for 21 ms, and was back before r2 took over as master (2.99 s after r1's cable is pulled)."
    r = crun(310, "bfd", 0.33, 330, spf={"r1": {"runs": 1}}, events=[{"t_ms": 0, "kind": "fault"}, {"t_ms": 330, "kind": "back"}, {"t_ms": 900, "kind": "spf", "node": "r1"}])
    r["levers"].append({"id": "frr", "label": "Fast reroute on r1", "role": "frr", "value": "tilfa", "text": "TI-LFA (Lab 2)"})
    v = verdict(r)
    assert v["why"][0] == "Fast reroute on r1: TI-LFA (Lab 2). Traffic was back 20 ms after the failure was noticed, before any SPF run (the first at +900 ms): the repair path was already in place."


def test_a_short_loss_ends_the_run_once_the_routers_can_have_noticed():   # #246
    t0 = 1000.0
    brief = {"brief": {"probes": 2, "stopped_at": t0 + 0.5, "back_at": t0 + 0.53}, "back_at": None, "down_s": 0.0}
    floor = convergence.min_run(30, 3.6)                     # VRRP: master down 3.6 s, plus TAIL, under MIN_RUN
    assert floor == convergence.MIN_RUN == 8.0
    # traffic back after a short loss, still answering: not before the floor, then a few seconds after it
    assert not convergence.finished({**brief, "last_at": t0 + 7.0}, t0 + 7.0, t0, 30, floor)
    assert convergence.finished({**brief, "last_at": t0 + 8.1}, t0 + 8.1, t0, 30, floor)
    # a new loss under way (no answer for a second): keep running
    assert not convergence.finished({**brief, "last_at": t0 + 8.0}, t0 + 9.0, t0, 30, floor)
    # SHORT_TAIL after the answers came back, even past the floor
    late = {"brief": {"probes": 1, "back_at": t0 + 9.0}, "back_at": None, "last_at": t0 + 10.0}
    assert not convergence.finished(late, t0 + 10.0, t0, 30, floor)
    assert convergence.finished({**late, "last_at": t0 + 12.1}, t0 + 12.1, t0, 30, floor)
    assert convergence.min_run(30, 9.0) == 11.0       # a slower detection (a 9 s master down) raises the floor
    # an outage ends TAIL after traffic is back, as before
    assert convergence.finished({"back_at": t0 + 3.0, "last_at": t0 + 5.0}, t0 + 5.0, t0, 30, floor)
    assert convergence.finished({"back_at": None, "down_s": 0.0}, t0 + 30, t0, 30, floor)


def test_a_run_that_loses_nothing_ends_at_the_floor():   # #272
    t0 = 1000.0
    floor = convergence.min_run(30, 3.6)
    none = {"back": True, "lost": 0, "back_at": None, "down_s": 0.0}
    assert convergence.no_loss({**none, "last_at": t0 + 5.0}, t0 + 5.2)
    assert not convergence.no_loss({**none, "last_at": t0 + 1.0}, t0 + 2.0)   # an outage under way: none counted yet
    assert not convergence.finished({**none, "last_at": t0 + 7.9}, t0 + 7.9, t0, 30, floor)
    assert convergence.finished({**none, "last_at": t0 + 8.0}, t0 + 8.05, t0, 30, floor)
    assert not convergence.finished({**none, "last_at": t0 + 7.0}, t0 + 8.05, t0, 30, floor)   # no answer for a second
    # an unknown detection time keeps the whole window
    assert not convergence.finished({**none, "last_at": t0 + 20}, t0 + 20, t0, 30, convergence.min_run(30, None))
    # a probe or two lost, or traffic not back, is not "no loss"
    assert not convergence.no_loss({**none, "lost": 2, "brief": {"probes": 2}, "last_at": t0 + 5}, t0 + 5)
    assert not convergence.no_loss({"back": False, "lost": 0, "down_s": 3.0, "last_at": t0 + 5}, t0 + 5)
    assert not convergence.finished({"back": False, "lost": 0, "down_s": 20.0, "last_at": t0 + 0.5}, t0 + 20, t0, 30, floor)


def test_the_floor_is_the_slowest_detection_and_unknown_means_the_whole_window():   # #246
    f = lambda kind: {"fault": kind, "link": "r2:eth1"}
    assert convergence.detect_s(f("cut"), "ospf", {}, [("r1", None)]) == 0.0           # carrier: at once
    assert convergence.detect_s(f("silent"), "ospf", {}, [("r1", 0.3), ("r2", 40)]) == 40
    assert convergence.detect_s(f("silent"), "ospf", {}, [("r1", 0.3), ("r2", None)]) is None
    assert convergence.detect_s({"fault": "hang", "node": "r2"}, "isis", {}, []) is None
    vr = {"r2": {"vrrp": {"master_down_ms": 3609}}}
    assert convergence.detect_s(f("cut"), "vrrp", vr, []) == pytest.approx(3.609)
    assert convergence.min_run(30, None) == 30.0
    assert convergence.min_run(30, 0.0) == convergence.MIN_RUN
    assert convergence.min_run(30, 40) == 30.0                                         # the window caps it


def test_measure_says_when_the_last_answer_came():
    lines = [f"[{100 + q * 0.01:.3f}] 64 bytes from 192.168.2.10: icmp_seq={q} ttl=62 time=0.1 ms" for q in range(1, 51)]
    assert faults.measure(lines, 100.1, 100.6)["last_at"] == pytest.approx(100.5)


# ---------------------------------------------------------------- waiting for the network to settle (#274)
SEP = convergence.SNAP_SEP
OSPF_NBRS = json.dumps({"neighbors": {
    "10.255.0.2": [{"nbrState": "Full/-", "ifaceName": "eth2:10.0.2.1"}],
    "10.255.0.1": [{"nbrState": "ExStart/-", "ifaceName": "eth1:10.0.1.1"}],
    "10.255.0.9": [{"nbrState": "2-Way/DROther", "ifaceName": "eth4:10.0.9.1"}]}})
ISIS_NBRS = """Area 1:
 System Id           Interface   L  State         Holdtime SNPA
 r2                  eth1        2  Up            28       2020.2020.2020
 r4                  eth3        2  Initializing  29       2020.2020.2020
"""
BGP_SUM = json.dumps({"default": {"ipv4Vpn": {"peers": {"10.255.0.2": {"state": "Established"}, "10.255.0.3": {"state": "Active"}}}},
                      "cust-a": {"ipv4Unicast": {"peers": {"10.0.11.1": {"state": "Established"}}}}})
LDP_NBRS = json.dumps({"neighbors": [{"neighborId": "10.255.0.2", "state": "OPERATIONAL"}, {"neighborId": "10.255.0.3", "state": "INITIALIZED"}]})
VRRP_R1 = json.dumps([{"vrid": 1, "preemptMode": True, "priority": 200,
                       "v4": {"status": "Backup", "effectivePriority": 200, "addresses": ["192.168.1.1"]},
                       "v6": {"status": "Initialize", "effectivePriority": 200, "addresses": []}}])


def snap_text(ospf="", isis="", bgp="", ldp="", vrrp="", routes=("192.168.2.10 via 10.0.1.1 dev eth2 src 10.0.1.0 uid 0", "192.168.1.10 dev eth1 src 192.168.1.2 uid 0")):
    return "".join(f"{x}\n{SEP}\n" for x in (ospf, isis, bgp, ldp, vrrp, *routes))


def test_a_routers_snapshot_lists_what_is_up_and_its_routes():
    addrs = ["192.168.2.10", "192.168.1.10"]
    assert "; ".join(["vtysh -c 'show ip ospf neighbor json' 2>/dev/null", f"echo {SEP}"]) in convergence.snap_script(addrs)
    s = convergence.parse_snap(snap_text(OSPF_NBRS, ISIS_NBRS, BGP_SUM, LDP_NBRS, VRRP_R1), addrs)
    assert s["adj"] == ["BGP session to 10.0.11.1 (ipv4Unicast, vrf cust-a)", "BGP session to 10.255.0.2 (ipv4Vpn)",
                        "IS-IS neighbor r2 on eth1 (L2)", "LDP session to 10.255.0.2",
                        "OSPF neighbor 10.255.0.2 on eth2", "OSPF neighbor 10.255.0.9 on eth4"]
    assert s["vrrp"] == {"1/v4": {"status": "Backup", "priority": 200, "preempt": True}}
    assert s["routes"] == {"192.168.2.10": "via 10.0.1.1 dev eth2", "192.168.1.10": "dev eth1"}
    # a router that runs none of them, and an address with no route
    s = convergence.parse_snap(snap_text(routes=("RTNETLINK answers: Network is unreachable", "")), addrs)
    assert s["adj"] == [] and s["vrrp"] == {} and s["routes"]["192.168.1.10"] == ""


def test_vrrp_is_settled_only_with_one_master_that_nobody_will_preempt():
    g = lambda st, p, pre=True: {"1/v4": {"status": st, "priority": p, "preempt": pre}}
    assert convergence.vrrp_unsettled({"r1": g("Master", 200), "r2": g("Backup", 100)}) is None
    # the uplink is back: r1 has its 200 again, but r2 is master until r1's master down interval runs out
    assert convergence.vrrp_unsettled({"r1": g("Backup", 200), "r2": g("Master", 100)}) == \
        "VRRP 1 (v4): r1 (priority 200) is about to take over from r2 (100)"
    assert convergence.vrrp_unsettled({"r1": g("Backup", 200, False), "r2": g("Master", 100)}) is None   # no pre-emption
    assert convergence.vrrp_unsettled({"r1": g("Master", 200), "r2": g("Master", 100)}) == "VRRP 1 (v4) has 2 masters, not one"
    assert convergence.vrrp_unsettled({"r1": {}, "r3": None}) is None


def test_a_run_waits_until_the_network_is_back_as_the_last_run_saw_it():
    base = {"r1": {"adj": ["OSPF neighbor 10.255.0.3 on eth2"], "routes": {"192.168.1.10": "dev eth1"},
                   "vrrp": {"1/v4": {"status": "Master"}}},
            "r3": {"adj": ["OSPF neighbor 10.255.0.1 on eth1", "OSPF neighbor 10.255.0.2 on eth2"],
                   "routes": {"192.168.1.10": "via 10.0.1.0 dev eth1"}, "vrrp": {}}}
    now = {"r1": {"adj": ["OSPF neighbor 10.255.0.3 on eth2"], "routes": {"192.168.1.10": "dev eth1"},
                  "vrrp": {"1/v4": {"status": "Master"}}},
           "r3": {"adj": ["OSPF neighbor 10.255.0.1 on eth1", "OSPF neighbor 10.255.0.2 on eth2"],
                  "routes": {"192.168.1.10": "via 10.0.2.0 dev eth2"}, "vrrp": {}}}
    # L2's case: r3 still reaches the office LAN through r2
    assert convergence.not_back(now, base, True) == \
        "r3's route toward 192.168.1.10 is not back yet (via 10.0.2.0 dev eth2, was via 10.0.1.0 dev eth1)"
    assert convergence.not_back(now, base, False) is None          # other levers: routes may differ, adjacencies may not
    now["r3"]["adj"] = ["OSPF neighbor 10.255.0.2 on eth2"]
    assert convergence.not_back(now, base, False) == "OSPF neighbor 10.255.0.1 on eth1 on r3 is not up again yet"
    now["r3"] = base["r3"]
    now["r1"]["vrrp"] = {"1/v4": {"status": "Backup"}}
    assert convergence.not_back(now, base, True) == "r1 is not the VRRP 1/v4 master again yet"
    now["r1"]["vrrp"] = base["r1"]["vrrp"]
    now["r3"] = {**base["r3"], "adj": base["r3"]["adj"] + ["BGP session to 10.9.9.9 (ipv4Unicast)"]}   # more is fine
    assert convergence.not_back(now, base, True) is None
    assert convergence.not_back(now, {}, True) is None              # no run yet: nothing to compare with


def test_hold_times_come_from_the_hellos_each_end_sent():   # #273
    link = {"a": "r3", "a_if": "e1-2", "b": "r4", "b_if": "eth2"}
    macs = {("r3", "e1-2"): {"1a:00:00:00:00:01"}, ("r4", "eth2"): {"aa:c1:ab:00:00:02"}}
    row = lambda t, mac, isis="", ospf="": "\x1f".join([str(t), mac, isis, ospf])
    text = "\n".join([row(10.0, "1a:00:00:00:00:01", "27"), row(11.0, "aa:c1:ab:00:00:02", "30"),
                      row(12.0, "1a:00:00:00:00:01", "9"), row(13.0, "02:00:00:00:00:99", "5"), "junk"])
    h = convergence.parse_holds(text, link, macs)
    assert h == {"a": {"isis": 9}, "b": {"isis": 30}}                  # the last Hello of each end; strangers ignored
    # each end waits for the hold time its NEIGHBOUR advertised
    assert convergence.hold_of(h, "a", "isis") == 30 and convergence.hold_of(h, "b", "isis") == 9
    assert convergence.hold_of({}, "a", "isis") is None
    o = convergence.parse_holds(row(5.0, "aa:c1:ab:00:00:02", "", "40"), link, macs)
    assert convergence.hold_of(o, "b", "ospf") == 40 and convergence.hold_of(o, "a", "ospf") == 40
    # with the hold time known, a silent IS-IS failure without BFD has a floor short of the window
    assert convergence.min_run(45, convergence.detect_s({"fault": "silent", "link": "r4:eth2"}, "isis", {}, [("r3", 30), ("r4", 9)])) == 32.0


def ping_lines(n, lost=(), t0=100.0, every=0.01, summary=True):
    out = [f"[{t0 + q * every:.3f}] 64 bytes from 192.168.2.10: icmp_seq={q} ttl=62 time=0.1 ms" for q in range(1, n + 1) if q not in lost]
    return out + ([f"{n} packets transmitted, {n - len(lost)} received, 1% packet loss"] if summary else [])


def test_after_the_repair_the_probe_counts_what_it_loses_then():   # #275
    # fault at 101.0 (seq 100), traffic back at 102.0 (seq 200); repair at 103.0 (seq 300); lost again
    # 104.0-105.5 (seq 400-549), as a link coming back without LDP-IGP sync would; probe ends at 110.0
    lines = ping_lines(1000, set(range(101, 201)) | set(range(400, 550)))
    rl = convergence.restore_loss(lines, 103.0, 110.0)
    assert rl["lost"] == 150 and rl["runs"] == [[400, 549]]
    assert rl["stopped_at"] == pytest.approx(103.99) and rl["back_at"] == pytest.approx(105.50) and rl["down_s"] == pytest.approx(1.51)
    assert rl["sent"] == 700
    # nothing lost after the repair, and a probe or two is not an outage
    clean = convergence.restore_loss(ping_lines(1000, set(range(101, 201)) | {500}), 103.0, 110.0)
    assert clean["lost"] == 1 and clean["down_s"] == 0.0 and clean["stopped_at"] is None
    # traffic never came back during the fault: the first answer after the repair is what the strip shows
    nb = convergence.restore_loss(ping_lines(1000, set(range(101, 351))), 103.0, 110.0)
    assert nb["first_answer"] == pytest.approx(103.51) and nb["lost"] == 50   # 301-350, sent after the repair
    # the fault's part, cut where the probe used to stop, reads as before
    cut = convergence.cut_lines(lines, 103.0)
    assert cut[-1] == "300 packets transmitted, 200 received"
    m = faults.measure(cut, 101.0, 103.0)
    assert m["lost"] == 100 and m["back_at"] == pytest.approx(102.01)
    assert convergence.seq_at({1: 100.0, 11: 101.0}, 100.5) == pytest.approx(6.0)


def test_restore_events_after_the_repair():
    logs = {"pe1": [{"t": 104.0, "proto": "isis", "neighbor": "p1", "old": "Initializing", "new": "Up", "down": False},
                    {"t": 102.0, "proto": "isis", "neighbor": "p1", "old": "Up", "new": "Down", "down": True}]}
    mons = {"pe1": [{"t": 104.5, "prefix": "192.168.2.0/24", "via": "10.0.1.1", "dev": "eth1", "deleted": False},
                    {"t": 104.6, "prefix": "10.9.9.0/24", "via": "10.0.1.1", "dev": "eth1", "deleted": False}]}
    rl = {"stopped_at": 104.5, "back_at": 106.0}
    ev = convergence.restore_events(100.0, 103.0, logs, mons, rl, 108.0, "192.168.2.10", "192.168.1.10")
    assert [(e["kind"], e["t_ms"]) for e in ev] == [("radj", 4000.0), ("rroute", 4500.0), ("rlost", 4500.0), ("rback", 6000.0), ("settled", 8000.0)]
    assert ev[0]["text"] == "IS-IS neighbor p1 Initializing -> Up on pe1"


def test_after_repair_is_validated():
    lab = types.SimpleNamespace(nodes={"h1": {}})
    base = {"protocol": "ospf", "probe": {"node": "h1", "dst": "192.168.2.10"}, "levers": [{"kind": "fault"}], "classes": []}
    assert convergence.validate(lab, {**base, "after_repair": 40}) == []
    assert convergence.validate(lab, {**base, "after_repair": 120}) == ["views: runs after_repair must be a whole number of seconds from 0 to 90"]


def test_verdict_covers_what_came_after_the_repair():   # #275
    r = crun(120, "bfd", 0.4, 520, fault_ms=8000.0,
             restore={"after_s": 40, "probed_s": 21.5, "lost": 1450, "sent": 1980, "down_s": 14.6, "stopped_ms": 9100.0,
                      "back_ms": 23700.0, "first_answer_ms": 8010.0, "settled_ms": 24500.0, "not_back": None})
    v = verdict(r)
    assert v["head"].endswith("After the repair, traffic was lost again for 14.6 s (from +9.10 s).")
    assert v["why"][-1] == ("The fault was repaired at +8.00 s and the probe kept going for 21.5 s (at most 40 s): 1,450 of 1,980 probes "
                            "sent after the repair got no answer, the longest gap 14.6 s, traffic back at +23.7 s. Every adjacency, "
                            "session and route toward the probe's ends that the run saw before the fault was back at +24.5 s.")
    quiet = crun(120, "bfd", 0.4, 520, fault_ms=8000.0, restore={"after_s": 40, "probed_s": 6.0, "lost": 0, "sent": 550, "down_s": 0.0,
                                                                 "settled_ms": 9000.0, "not_back": None})
    v2 = verdict(quiet, r)
    assert v2["head"].endswith("After the repair, nothing was lost.")
    assert v2["why"][-1] == "Against the pinned run, after the repair: 1,450 probes lost, 14.6 s → 0, no outage."
    assert "After the repair" not in verdict(crun(120, "bfd", 0.4, 520))["head"]


# ---------------------------------------------------------------- LDP-IGP sync and watched routes (#316)
def sync_lab(tmp_path, protocol="isis", **lever):
    (tmp_path / "r2.conf").write_text("hostname r2\nrouter isis core\n net 49.0001.0000.0000.0002.00\n")
    (tmp_path / "r4.conf").write_text("hostname r4\nrouter isis core\n")
    sync = {"id": "sync", "label": "LDP–IGP sync", "role": "ldpsync", "nodes": ["r2", "r4"], "default": "on",
            "choices": [{"value": "on", "label": "On"}, {"value": "off", "label": "Off"}], **lever}
    s = conv_spec(protocol=protocol, levers=[conv_spec()["levers"][0], sync])
    lab = lab_with(s)
    lab.cfg_dir = tmp_path
    return lab


def test_ldpsync_lever_types_frrs_own_commands(tmp_path):
    lab = sync_lab(tmp_path)
    assert levers.validate(lab) == []
    s = levers.spec(lab)
    on = ["configure terminal", "router isis core", " mpls ldp-sync", "end"]
    assert levers.cli_blocks(lab, s, levers.resolve(s, {}, {})) == [("r2", on), ("r4", on)]
    off = levers.cli_blocks(lab, s, levers.resolve(s, {"sync": "off"}, {}))
    assert off[0] == ("r2", ["configure terminal", "router isis core", " no mpls ldp-sync", "end"])
    lab = sync_lab(tmp_path, protocol="ospf")
    s = levers.spec(lab)
    assert levers.cli_blocks(lab, s, levers.resolve(s, {}, {}))[0] == ("r2", ["configure terminal", "router ospf", " mpls ldp-sync", "end"])
    assert levers.public(lab, s, levers.resolve(s, {}, {}))[1]["role"] == "ldpsync"


def test_ldpsync_lever_is_checked(tmp_path):
    (tmp_path / "r4.conf").write_text("hostname r4\n")
    errs = "\n".join(levers.validate(sync_lab(tmp_path)))
    assert errs == ""                                               # sync_lab writes r4's router isis back
    lab = sync_lab(tmp_path)
    (tmp_path / "r4.conf").write_text("hostname r4\n")
    assert "no `router isis <name>` in r4's config file" in "\n".join(levers.validate(lab))
    lab.data["views"][0]["runs"]["levers"][1]["instance"] = "core"     # or say it
    assert levers.validate(lab) == []
    for bad, want in ((dict(nodes=["r1", "h1"]), "r1 is SR Linux: PYITE's SR Linux (7220 IXR-D2L) has no LDP"),
                      (dict(nodes=["h1"]), "'h1', which is no FRR router"),
                      (dict(choices=[{"value": "on"}, {"value": "yes"}], default="on"), "exactly the choices \"on\" and \"off\""),
                      (dict(choices=[{"value": "on", "cmd": {"r2": ["x"]}}, {"value": "off"}]), "leave cmd out"),
                      (dict(nodes="r2"), "nodes must be a list")):
        assert want in "\n".join(levers.validate(sync_lab(tmp_path, **bad))), want
    assert "protocol isis or ospf only" in "\n".join(levers.validate(sync_lab(tmp_path, protocol="vrrp")))
    # nodes on another lever, and a role-ldpsync lever with the lab's own commands (no nodes) is fine
    s = conv_spec()
    s["levers"][1]["nodes"] = ["r2"]
    assert "nodes is for role ldpsync" in "\n".join(levers.validate(lab_with(s)))
    s = conv_spec()
    s["levers"][1]["role"] = "ldpsync"
    assert levers.validate(lab_with(s)) == []


def test_watch_routes_are_checked():
    ok = conv_spec(watch_routes=[{"node": "r2", "dst": "10.255.0.4"}, {"node": "r4", "dst": "10.255.0.0/24"}])
    assert levers.validate(lab_with(ok)) == []
    bad = conv_spec(watch_routes=[{"node": "r1", "dst": "10.255.0.4"}, {"node": "r2", "dst": "pe2"}, {"node": "r2", "dst": "1.1.1.1", "x": 1}])
    errs = "\n".join(levers.validate(lab_with(bad)))
    for want in ("#1: node must be an FRR router", "#2: dst must be an address or a prefix", "#3: must be {node, dst}"):
        assert want in errs, want
    assert "at most 8" in "\n".join(levers.validate(lab_with(conv_spec(watch_routes=[{"node": "r2", "dst": "1.1.1.1"}] * 9))))
    assert convergence.watch_of(levers.spec(lab_with(ok))) == {"r2": ["10.255.0.4"], "r4": ["10.255.0.0/24"]}
    assert convergence.watch_of(levers.spec(lab_with(conv_spec()))) == {}


ROUTE = lambda metric, hops, sel=True: json.dumps({"10.255.0.3/32": [
    {"prefix": "10.255.0.3/32", "protocol": "isis", "selected": sel, "distance": 115, "metric": metric, "installed": sel,
     "nexthops": [{"ip": ip, "afi": "ipv4", "interfaceName": ifc, "active": True, **({"labels": [lbl]} if lbl else {})}
                  for ip, ifc, lbl in hops]}]})


def test_a_watched_route_in_one_line():
    assert convergence.route_text(json.loads(ROUTE(30, [("10.0.1.1", "eth1", 16)]))) == "isis metric 30 via 10.0.1.1 eth1, labeled"
    assert convergence.route_text(json.loads(ROUTE(30, [("10.0.1.1", "eth1", None)]))) == "isis metric 30 via 10.0.1.1 eth1, unlabeled"
    assert convergence.route_text(json.loads(ROUTE(50, [("10.0.3.1", "eth3", 17), ("10.0.1.1", "eth1", None)]))) == \
        "isis metric 50 via 10.0.1.1 eth1, via 10.0.3.1 eth3, unlabeled"
    assert convergence.route_text(json.loads(ROUTE(30, [("10.0.1.1", "eth1", 16)], sel=False))) == ""
    assert convergence.route_text({}) == "" and convergence.route_text(None) == ""


def test_a_snapshot_reads_watched_routes_only_when_asked():
    addrs = ["192.168.2.10", "192.168.1.10"]
    assert "show ip route" not in convergence.snap_script(addrs)
    assert convergence.snap_script(addrs, []) == convergence.snap_script(addrs)
    assert f"vtysh -c 'show ip route 10.255.0.3 json' 2>/dev/null; echo {SEP}" in convergence.snap_script(addrs, ["10.255.0.3"])
    assert "watch" not in convergence.parse_snap(snap_text(), addrs)
    s = convergence.parse_snap(snap_text() + f"{ROUTE(30, [('10.0.1.1', 'eth1', 16)])}\n{SEP}\n", addrs, ["10.255.0.3"])
    assert s["watch"] == {"10.255.0.3": "isis metric 30 via 10.0.1.1 eth1, labeled"}
    assert s["routes"] == {"192.168.2.10": "via 10.0.1.1 dev eth2", "192.168.1.10": "dev eth1"}


def test_not_back_until_a_watched_route_is_as_before():
    was = "isis metric 30 via 10.0.1.1 eth1, labeled"
    base = {"pe1": {"adj": [], "routes": {}, "vrrp": {}, "watch": {"10.255.0.3": was}}}
    held = {"pe1": {"adj": [], "routes": {}, "vrrp": {}, "watch": {"10.255.0.3": "isis metric 50 via 10.0.3.1 eth3, labeled"}}}
    assert convergence.not_back(held, base, True) == \
        f"pe1's route toward 10.255.0.3 is not back yet (isis metric 50 via 10.0.3.1 eth3, labeled, was {was})"
    assert convergence.not_back(held, base, False) is None          # other levers: routes may differ
    assert convergence.not_back(base, base, True) is None
    nolabel = {"pe1": {**base["pe1"], "watch": {"10.255.0.3": "isis metric 30 via 10.0.1.1 eth1, unlabeled"}}}
    assert "is not back yet" in convergence.not_back(nolabel, base, True)
    assert convergence.not_back(held, {"pe1": {"adj": [], "routes": {}}}, True) is None   # a base from before watch_routes


def test_watched_routes_over_the_polls_and_in_the_strip():
    was, held = "isis metric 30 via 10.0.1.1 eth1, labeled", "isis metric 50 via 10.0.3.1 eth3, labeled"
    base = {"pe1": {"watch": {"10.255.0.3": was}}}
    w = lambda x: {"pe1": {"watch": {"10.255.0.3": x}}}
    polls = [(103.5, w(held)), (104.5, w(held)), (105.0, {}), (106.0, w(was)), (107.0, w(was))]
    t = convergence.watch_track(polls, base, w(held), 100.0)
    assert t == [{"node": "pe1", "dst": "10.255.0.3", "before": was, "at_repair": held,
                  "changes": [{"t_ms": 6000.0, "text": was}], "back_ms": 6000.0}]
    # sync off: straight back onto the link, unlabeled at first
    off = convergence.watch_track([(103.5, w(was.replace("labeled", "unlabeled"))), (104.5, w(was))], base, w(held), 100.0)
    assert [c["t_ms"] for c in off[0]["changes"]] == [3500.0, 4500.0] and off[0]["back_ms"] == 4500.0
    # never back
    assert convergence.watch_track([(103.5, w(held))], base, w(held), 100.0)[0]["back_ms"] is None
    mons = {"pe1": [{"t": 105.9, "prefix": "10.255.0.3/32", "via": "10.0.1.1", "dev": "eth1", "deleted": False},
                    {"t": 105.9, "prefix": "10.255.0.9/32", "via": "10.0.1.1", "dev": "eth1", "deleted": False}],
            "p1": [{"t": 105.9, "prefix": "10.255.0.3/32", "via": "10.0.2.1", "dev": "eth2", "deleted": False}]}
    ev = convergence.restore_events(100.0, 103.0, {}, mons, {}, 107.0, "192.168.2.10", "192.168.1.10", t)
    assert [(e["kind"], e["node"] if "node" in e else "", e["t_ms"]) for e in ev] == \
        [("rroute", "pe1", 5900.0), ("wroute", "pe1", 6000.0), ("settled", "", 7000.0)]
    assert ev[1]["text"] == f"pe1: route toward 10.255.0.3: {was} (as before the fault)"
    assert ev[-1]["src"].endswith(", and every route it watches")
    assert "watches" not in convergence.restore_events(100.0, 103.0, {}, mons, {}, 107.0, "192.168.2.10", None)[-1]["src"]


def test_verdict_says_when_watched_routes_were_back_and_what_sync_did():
    was, held = "isis metric 30 via 10.0.1.1 eth1, labeled", "isis metric 50 via 10.0.3.1 eth3, labeled"
    rst = {"after_s": 90, "probed_s": 12.0, "lost": 0, "sent": 1100, "down_s": 0.0, "settled_ms": 15000.0, "not_back": None,
           "watch": [{"node": "pe1", "dst": "10.255.0.3", "before": was, "at_repair": held,
                      "changes": [{"t_ms": 9800.0, "text": was}], "back_ms": 9800.0}]}
    sync = lambda v: [{"id": "sync", "label": "LDP–IGP sync", "role": "ldpsync", "value": v, "text": "On" if v == "on" else "Off"}]
    v = verdict(crun(120, "carrier", 0.4, 520, fault_ms=8000.0, restore=rst, levers=sync("on")))
    assert v["head"].endswith("After the repair, nothing was lost.")
    assert "and every route the run watches, that the run saw before the fault was back at +15.0 s." in v["why"][-3]
    assert v["why"][-2] == (f"pe1's route toward 10.255.0.3: before the fault {was}; just before the repair {held}; "
                            f"after the repair +9.80 s {was}. Back as before at +9.80 s (read about once a second).")
    assert v["why"][-1].startswith("LDP–IGP sync: On. When the repaired link's adjacency came up, the IGP advertised it at its maximum metric")
    assert v["why"][-1].endswith("the watched routes were back as before at +9.80 s.")
    off = verdict(crun(120, "carrier", 0.4, 520, fault_ms=8000.0, restore=rst, levers=sync("off")))
    assert off["why"][-1].startswith("LDP–IGP sync: off. The IGP used the repaired link at its normal metric")


def test_a_run_waits_until_no_new_lsa_is_flooding():
    # #340: right after a lever change r2 flooded its Router-LSA 0.47 s into the run (held back by
    # MinLSInterval while the network settled), and the run took it for r2 detecting the silent failure
    cap = captured()
    fl = convergence.floods(cap, LINKD, MAC, T0, ["r1", "r2", "r3", "r4"])   # r2's at +2.76 s, r1's at +2.94 s
    why = convergence.still_flooding(fl, T0 + 4)
    assert why and why.startswith("r1 flooded a new Router-LSA 1 s ago")
    assert convergence.still_flooding(fl, T0 + 2.94 + convergence.FLOOD_QUIET + 0.1) is None
    assert convergence.still_flooding([], T0) is None
    lsp = [{"t": T0, "origin": "r4", "id": "0000.0000.0004.00-00", "type": None}]
    assert "a new LSP 0000.0000.0004.00-00" in convergence.still_flooding(lsp, T0 + 1)
    assert convergence.FLOOD_QUIET > 5      # longer than OSPF's MinLSInterval (RFC 2328 Appendix B)


# ---------------------------------------------------------------- a command that starts before the fault
LATE = {"value": "late", "label": "Drained 0.5 s before", "cmd": {"r2": ["configure terminal", "router ospf", " no max-metric router-lsa administrative", "end"]},
        "before_fault": {"seconds": 0.5, "cmd": {"r2": ["configure terminal", "router ospf", " max-metric router-lsa administrative", "end"]}}}


def with_late(**bf):
    s = conv_spec()
    s["levers"].append({"id": "drain", "label": "Drain", "role": "drain", "default": "late", "choices": [
        {"value": "off", "label": "No drain"}, {**LATE, "before_fault": {**LATE["before_fault"], **bf}}]})
    return s


def test_before_fault_passes_and_bad_ones_are_named():
    assert levers.validate(lab_with(with_late())) == []
    errs = "\n".join(levers.validate(lab_with(with_late(seconds=45, cmd={"h1": ["x"], "r9": "y"}))))
    for want in ("seconds must be a number from 0.1 to 30", "'h1', which is no router", "'r9', which is no router"):
        assert want in errs, want
    probes = conv_spec(workload="probes")
    probes["levers"] = [{"id": "drain", "default": "late", "choices": [LATE]}]
    assert any("before_fault is for convergence runs" in e for e in levers.validate(lab_with(probes)))


def test_before_fault_blocks_for_the_chosen_value_only():
    s = levers.spec(lab_with(with_late()))
    assert levers.before_fault(s, {"fault": "cut", "bfd": "on", "dead": 40, "drain": "off"}) == []
    [b] = levers.before_fault(s, {"fault": "cut", "bfd": "on", "dead": 40, "drain": "late"})
    assert b["seconds"] == 0.5 and b["label"] == "Drained 0.5 s before" and b["lever"] == "Drain"
    assert b["blocks"] == [("r2", ["configure terminal", "router ospf", " max-metric router-lsa administrative", "end"])]
    assert b["restore"] == [("r2", ["configure terminal", "router ospf", " no max-metric router-lsa administrative", "end"])]
    assert "before_fault" not in json.dumps(levers.public(lab_with(with_late()), s, {}))   # never sent to the browser


def test_before_fault_events_sit_before_the_fault_and_name_a_refusal():
    b = {"seconds": 0.5, "label": "Drained 0.5 s before", "lever": "Drain"}
    ev = convergence.before_fault_events([{"t": 99.48, "node": "r2", "block": b, "result": ""},
                                          {"t": 99.49, "node": "r4", "block": b, "result": "% Unknown command: max-metric\n"}], 100.0)
    assert [(e["kind"], e["node"], e["t_ms"]) for e in ev] == [("pre", "r2", -520.0), ("pre", "r4", -510.0)]
    assert "0.5 s before the fault" in ev[0]["text"] and "refused" not in ev[0]["text"]
    assert "the CLI refused it: % Unknown command: max-metric" in ev[1]["text"]


def test_send_before_fault_returns_when_the_fault_is_due(monkeypatch):
    sent = []
    monkeypatch.setattr(core, "run_lines", lambda lab, node, lines, timeout=30: sent.append(node) or subprocess.CompletedProcess([], 0, "", ""))
    pre = [{"seconds": 0.3, "label": "a", "lever": "A", "blocks": [("r2", ["x"])], "restore": []},
           {"seconds": 0.1, "label": "b", "lever": "B", "blocks": [("r4", ["y"])], "restore": []}]
    import time
    t0 = time.time()
    out = convergence.send_before_fault(None, pre, 0.3)
    for x in out:
        x["thread"].join(2)
    assert 0.28 <= time.time() - t0 < 1.0
    assert sorted(sent) == ["r2", "r4"] and round(out[1]["t"] - out[0]["t"], 1) == 0.2
