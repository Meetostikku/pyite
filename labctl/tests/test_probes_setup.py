"""The generic Runs workload's setup, settle, restore, captures and ratio tiles (probes.py, #1847): a lab
switches its own state (a choice or a number lever filled into commands on several nodes), waits until a ready
command succeeds, captures on another node's interface during the window, derives one tile from two, and puts
the lab back after every run, also a failed one. Nothing here is specific to one area."""
import subprocess
import types

import pytest

from pyite import core, levers, measure, probes

NODES = {"cp": {"kind": "host"}, "w1": {"kind": "host"}, "leaf1": {"kind": "frr"}}


def lab_with(runs):
    return types.SimpleNamespace(id="k8s-encap", nodes=NODES, data={"views": [{"runs": runs}]})


def encap(**kw):
    """The Kubernetes area's need: CNI encapsulation mode and MTU, iperf3 between pods, VXLAN on the wire."""
    s = {"workload": "probes", "seconds": 3,
         "levers": [{"id": "mode", "label": "Encapsulation", "default": "vxlan",
                     "choices": [{"value": "vxlan", "label": "VXLAN"}, {"value": "ipip", "label": "IP in IP"},
                                 {"value": "none", "label": "None"}]},
                    {"id": "mtu", "label": "Pod MTU", "range": [1200, 1500], "unit": "B", "default": 1450}],
         "setup": [{"node": "cp", "cmd": "kubectl patch ippool default --type merge -p '{\"spec\":{\"mode\":\"{mode}\",\"mtu\":{mtu}}}'"},
                   {"node": "cp", "cmd": "kubectl rollout status ds/calico-node --timeout=5s", "ready": 10},
                   {"node": "w1", "cmd": "echo only for ipip", "when": {"mode": ["ipip"]}}],
         "settle": 0.2,
         "captures": [{"id": "wire", "label": "leaf1 eth1", "node": "leaf1", "iface": "eth1", "filter": "udp port 4789"}],
         "probes": [{"id": "perf", "node": "cp", "cmd": "kubectl exec a -- iperf3 -c b -n 20M -J", "at": 0,
                     "metrics": {"payload": {"json": "end.sum_sent.bytes"}, "retr": {"json": "end.sum_sent.retransmits"}}},
                    {"id": "route", "node": "w1", "at": "end", "cmd": "ip route get 10.0.0.2",
                     "metrics": {"mtu": {"regex": r"mtu (\d+)"}}}],
         "restore": [{"node": "cp", "cmd": "kubectl delete pod probe --ignore-not-found"}],
         "tiles": [{"id": "payload", "label": "Payload", "probe": "perf", "metric": "payload", "value": "first", "unit": "MB", "scale": 0.000001},
                   {"id": "wire_b", "label": "On the wire", "probe": "wire", "metric": "bytes", "value": "first", "unit": "MB", "scale": 0.000001},
                   {"id": "pkts", "label": "Packets", "probe": "wire", "metric": "packets", "value": "first", "unit": "count"},
                   {"id": "overhead", "label": "Wire bytes per payload byte", "ratio_of": ["wire_b", "payload"]},
                   {"id": "path_mtu", "label": "Route MTU", "probe": "route", "metric": "mtu", "value": "first"}],
         "chart": {"kind": "bars", "tiles": ["payload", "wire_b"]},
         "verdict": [{"if": "overhead > 1.02", "say": "{lever.mode}: {overhead} bytes on the wire per payload byte."},
                     {"say": "Little overhead with {lever.mode}."}]}
    s.update(kw)
    return s


IPERF = '{"end": {"sum_sent": {"bytes": 20000000, "retransmits": 3}}}'


@pytest.fixture
def fake(monkeypatch, tmp_path):
    state = {"ready_tries": 0, "fail": set()}
    ran = []

    def run(lab, node, cmd, via=None, timeout=60):
        ran.append((node, cmd))
        if any(f in cmd for f in state["fail"]):
            return subprocess.CompletedProcess([], 1, "", "boom")
        if "rollout status" in cmd:
            state["ready_tries"] += 1
            ok = state["ready_tries"] >= 2
            return subprocess.CompletedProcess([], 0 if ok else 1, "rolled out" if ok else "waiting", "")
        if "tcpdump -i" in cmd:
            return subprocess.CompletedProcess([], 0, "tcpdump: listening on eth1, link-type EN10MB", "")
        if "tcpdump -r" in cmd:
            return subprocess.CompletedProcess([], 0, "packets 14000\nbytes 21000000\n", "")
        if "iperf3" in cmd:
            return subprocess.CompletedProcess([], 0, IPERF, "")
        if "ip route get" in cmd:
            return subprocess.CompletedProcess([], 0, "10.0.0.2 dev vxlan.calico src 10.0.0.1 uid 0 \n    cache mtu 1450", "")
        return subprocess.CompletedProcess([], 0, "", "")

    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "run", run)
    monkeypatch.setattr(probes, "READY_EVERY", 0.01)

    def make(**kw):
        lab = lab_with(encap(**kw))
        lab.ran, lab.state = ran, state
        return lab
    return make


# ---------------------------------------------------------------- the declaration
def test_the_k8s_declaration_passes():
    assert levers.validate(lab_with(encap())) == []


def test_bad_setup_restore_and_captures_are_named():
    errs = levers.validate(lab_with(encap(
        settle=900,
        setup=[{"node": "nope", "cmd": "x {nolever}"}, {"node": "cp", "cmd": "x", "ready": 0, "when": {"mode": ["gre"]}},
               {"node": "cp", "cmd": "x", "when": {"zzz": ["a"]}, "extra": 1}],
        restore=[{"node": "cp", "cmd": "x", "ready": 5}],
        captures=[{"id": "wire", "node": "leaf1", "iface": "eth1;rm", "filter": "port 1'; reboot"},
                  {"id": "perf", "node": "zz", "iface": "eth1"}],
        tiles=encap()["tiles"][:3] + [{"id": "overhead", "label": "x", "ratio_of": ["wire_b", "nope"]}])))
    text = "\n".join(errs)
    for want in ("settle is seconds", "setup item 1: needs node", "uses {nolever}", "setup item 2: ready is seconds",
                 "'gre' is not one of the lever's values", "when names 'zzz'", "unknown keys extra",
                 "restore item 1: ready is seconds", "needs iface", "filter is a tcpdump filter",
                 "probe 'perf': needs a distinct id", "capture 'perf': needs node", "ratio_of names a tile that isn't there"):
        assert want in text, (want, errs)


def test_when_values_are_checked_for_number_levers_too():
    errs = levers.validate(lab_with(encap(setup=[{"node": "cp", "cmd": "x", "when": {"mtu": [1400, 9000]}}])))
    assert any("9000 is not one of the lever's values" in e for e in errs)
    assert probes.applies({"when": {"mtu": [1400]}}, {"mtu": 1400.0}) and not probes.applies({"when": {"mtu": [1400]}}, {"mtu": 1450.0})
    assert probes.applies({}, {}) and probes.applies({"when": {"mode": ["ipip", "none"]}}, {"mode": "none"})


def test_ratio_tiles():
    s = {"tiles": [{"id": "a", "label": "a", "probe": "p", "metric": "x", "value": "first"},
                   {"id": "b", "label": "b", "probe": "p", "metric": "y", "value": "first"},
                   {"id": "r", "label": "r", "ratio_of": ["a", "b"], "scale": 100}]}
    out = probes.tiles(s, [{"id": "p", "samples": [{"t": 0, "ok": True, "v": {"x": 3.0, "y": 4.0}}]}], [])
    assert out[2]["value"] == 75.0
    out = probes.tiles(s, [{"id": "p", "samples": [{"t": 0, "ok": True, "v": {"x": 3.0, "y": 0.0}}]}], [])
    assert out[2]["value"] is None                                     # no number divided by zero


def test_capture_commands_quote_the_filter_and_never_outlive_the_window():
    c = {"id": "wire", "node": "leaf1", "iface": "eth1", "filter": "udp port {port}"}
    start = probes.cap_start_cmd(c, {"port": 4789.0}, 20)
    assert "timeout 140 tcpdump -i eth1 -nn -U -w /tmp/pyite-cap-wire.pcap 'udp port 4789'" in start
    assert "tcpdump -r /tmp/pyite-cap-wire.pcap -nn -e" in probes.cap_stop_cmd(c)
    x = probes.sample({"metrics": probes.CAP_METRICS}, 0, 0, "packets 12\nbytes 9000\n", 5)
    assert x["v"]["packets"] == 12 and x["v"]["bytes"] == 9000


# ---------------------------------------------------------------- a run
def test_a_run_sets_up_waits_until_ready_captures_and_restores(fake):
    lab = fake()
    s = levers.spec(lab)
    job = {"state": "applying", "started": 0}
    measure._work(lab, s, {"mode": "ipip", "mtu": 1400}, job)
    assert job["state"] == "done", job
    r = measure.results(lab)[-1]
    cmds = [c for _, c in lab.ran]
    patch = next(c for c in cmds if c.startswith("kubectl patch"))
    assert '"mode":"ipip","mtu":1400}' in patch                       # a choice and a number, filled in
    assert lab.state["ready_tries"] == 2                               # tried again until it succeeded
    assert ("w1", "echo only for ipip") in lab.ran                     # when: mode ipip
    i_cap, i_perf, i_stop = (next(i for i, c in enumerate(cmds) if k in c) for k in ("tcpdump -i", "iperf3", "tcpdump -r"))
    i_rest = cmds.index("kubectl delete pod probe --ignore-not-found")
    assert i_cap < i_perf < i_stop < i_rest                            # capture around the window, restore last
    tiles = {t["id"]: t["value"] for t in r["tiles"]}
    assert tiles["payload"] == 20.0 and tiles["wire_b"] == 21.0 and tiles["pkts"] == 14000
    assert tiles["overhead"] == 1.05 and tiles["path_mtu"] == 1450
    assert [x["cmd"] for x in r["setup"]][1].startswith("kubectl rollout") and r["restore"][0]["rc"] == 0
    assert any(c.startswith("cp# kubectl patch") for c in r["commands"])
    assert any(c.endswith("[after the run]") for c in r["commands"])
    wire = next(p for p in r["probes"] if p["id"] == "wire")
    assert wire["label"] == "leaf1 eth1" and wire["samples"][0]["v"]["bytes"] == 21000000


def test_when_skips_setup_for_other_values(fake):
    lab = fake()
    measure._work(lab, levers.spec(lab), {"mode": "vxlan"}, {"state": "applying", "started": 0})
    assert ("w1", "echo only for ipip") not in lab.ran


def test_a_failed_setup_stops_the_run_and_still_restores(fake):
    lab = fake()
    lab.state["fail"].add("kubectl patch")
    job = {"state": "applying", "started": 0}
    measure._work(lab, levers.spec(lab), {}, job)
    assert job["state"] == "failed" and "setup on cp failed" in job["error"]
    cmds = [c for _, c in lab.ran]
    assert "kubectl delete pod probe --ignore-not-found" in cmds and not any("iperf3" in c for c in cmds)


def test_a_ready_command_that_never_succeeds_fails_the_run(fake):
    lab = fake(setup=[{"node": "cp", "cmd": "kubectl rollout status ds/calico-node --timeout=5s", "ready": 1}])
    lab.state["fail"].add("rollout status")
    job = {"state": "applying", "started": 0}
    measure._work(lab, levers.spec(lab), {}, job)
    assert job["state"] == "failed" and "after 1 s" in job["error"]


def test_a_capture_that_does_not_start_fails_the_run(fake):
    lab = fake()
    lab.state["fail"].add("tcpdump -i")
    job = {"state": "applying", "started": 0}
    measure._work(lab, levers.spec(lab), {}, job)
    assert job["state"] == "failed" and "capture wire on leaf1 eth1 did not start" in job["error"]
    assert "kubectl delete pod probe --ignore-not-found" in [c for _, c in lab.ran]


def test_a_restore_failure_is_reported_not_fatal(fake):
    lab = fake()
    lab.state["fail"].add("kubectl delete")
    job = {"state": "applying", "started": 0}
    measure._work(lab, levers.spec(lab), {}, job)
    r = measure.results(lab)[-1]
    assert job["state"] == "done" and r["restore"][0]["rc"] == 1
    assert any("[after the run] [exit 1]" in c for c in r["commands"])


def test_labs_without_the_new_keys_run_as_before(fake):
    lab = fake(setup=None, restore=None, captures=None, settle=None,
               tiles=[{"id": "payload", "label": "Payload", "probe": "perf", "metric": "payload", "value": "first"}],
               chart=None, verdict=[{"say": "ok"}])
    assert levers.validate(lab) == []
    job = {"state": "applying", "started": 0}
    measure._work(lab, levers.spec(lab), {}, job)
    r = measure.results(lab)[-1]
    assert job["state"] == "done" and r["setup"] == [] and r["restore"] == []
    assert not any("tcpdump" in c for _, c in lab.ran)


# ---------------------------------------------------------------- the labs that use it
OBS_RUNS = ("snmp-scale-poll", "snmp-scale-traps", "syslog-pipeline-transport", "flow-edge-timeouts", "flow-edge-sampling")


@pytest.mark.parametrize("lab_id", OBS_RUNS)
def test_the_observability_runs_declarations_pass(lab_id):
    lab = core.find_lab(lab_id)
    s = levers.spec(lab)
    assert s and s["workload"] == "probes" and s["tiles"]
    assert levers.validate(lab) == []
    for v in (levers.defaults(s), {l["id"]: (l["range"][0] if "range" in l else l["choices"][0]["value"]) for l in s["levers"]}):
        for _, cmd in levers.commands(lab, s, levers.resolve(s, v, {})):
            assert "{" not in cmd or "{\"" in cmd, cmd               # every placeholder filled


def test_the_traps_count_reads_snmptrapds_log():
    p = next(x for x in levers.spec(core.find_lab("snmp-scale-traps"))["probes"] if x["id"] == "log")
    x = probes.sample(p, 0, 0, '{"traps_lost": 12, "informs_lost": 0, "inform_dups": 0}\n', 1)
    assert x["v"]["traps_lost"] == 12 and x["v"]["informs_lost"] == 0
