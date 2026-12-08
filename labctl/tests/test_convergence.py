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
    vals = [str(t), mac, ip, sta, diag, "4" if lsas else "", ty, ids, adv, seq, lsp[0] if lsp else "", lsp[1] if lsp else ""]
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
    v = verdict(crun(4, "carrier", 6.1, 6100))                 # noticed at once, back six seconds later: the waits
    assert v["head"] == ("The interface went down at once (4.0 ms), but traffic came back only 6.10 s after that: "
                         "the new LSA reached every router in 2.0 ms, so the time went in waiting before SPF and the route change.")
    assert any("r2 waits 0 ms before an SPF" in w and "5000 ms between two copies" in w for w in v["why"])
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


def test_downtime_comes_from_the_answers_own_times():
    assert convergence.downtime({"down_s": 29.28, "stopped_at": 100.0, "back_at": 132.95}) == 32.95
    assert convergence.downtime({"down_s": 0.0, "stopped_at": None, "back_at": None}) == 0.0


def test_isis_spf_runs_from_frrs_summary():
    j = {"vrfs": [{"vrf": "default", "areas": [{"area": "core", "levels": [{"id": 2, "last-run-elapsed": "00:00:20", "last-run-count": 7}]}]}]}
    assert convergence.isis_spf_runs(j) == 7 and convergence.isis_spf_runs({}) == 0
