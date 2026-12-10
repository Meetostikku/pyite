"""The Runs tab's levers and measured runs (levers.py, measure.py): declarations, checked values and the
commands built from them, the readers of tc / ping / iperf3 output, and the two endpoints."""
import io
import json
import subprocess
import types

import pytest

from pyite import core, levers, measure, ui_server

NODES = {"phone": {"kind": "host"}, "cam": {"kind": "host"}, "pc": {"kind": "host"}, "server": {"kind": "host"},
         "r1": {"kind": "frr"},
         "r2": {"kind": "frr", "exec": ["tc qdisc replace dev eth1 root netem delay 10ms limit 1000"]}}


def runs_spec(**kw):
    s = {
        "note": "After Task 4",
        "seconds": 8,
        "levers": [
            {"id": "sched", "label": "Scheduler", "node": "r1", "default": "ets", "choices": [
                {"value": "prio", "label": "Strict priority", "cmd": ["tc qdisc add dev eth2 parent 1:10 handle 10: prio bands 3"]},
                {"value": "ets", "label": "ETS", "cmd": ["tc qdisc add dev eth2 parent 1:10 handle 10: ets bands 3 strict 1 quanta {af} 2000"]}],
             "cmd": ["tc qdisc add dev eth2 parent 10:1 handle 101: pfifo limit 100"]},
            {"id": "police", "label": "Voice cap", "node": "r1", "unit": "kbit/s", "range": [100, 4000], "step": 100, "default": 500,
             "cmd": "tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1 action police rate {v}kbit burst 10k drop"},
            {"id": "af", "label": "Video weight", "unit": "bytes", "range": [500, 9000], "default": 3000, "when": {"sched": ["ets"]}},
            {"id": "delay", "kind": "netem", "param": "delay_ms", "links": ["r2:eth1"], "range": [0, 100], "default": 10},
            {"id": "video", "label": "Video", "unit": "Mbit/s", "range": [0, 6], "default": 2},
        ],
        "classes": [
            {"id": "video", "label": "Video · AF41", "load": {"node": "cam", "rate": "video", "cmd": "iperf3 -u -c 192.168.2.10 -b {video}M -t {seconds} -J"},
             "probe": {"node": "cam", "dst": "192.168.2.10", "tos": 136}, "queue": [{"node": "r1", "dev": "eth2", "class": "10:2"}]},
            {"id": "be", "label": "Best effort", "probe": {"node": "pc", "dst": "192.168.2.10"},
             "queue": [{"node": "r1", "dev": "eth2", "class": "10:3"}, {"node": "r2", "dev": "eth1", "ingress": True}], "contract": 4},
        ],
    }
    s.update(kw)
    return s


def lab_with(views, lab_id="qos-queuing-aqm"):
    return types.SimpleNamespace(id=lab_id, nodes=NODES, data={"views": views})


# ---------------------------------------------------------------- declarations
def test_a_good_declaration_passes():
    assert levers.validate(lab_with([{"runs": runs_spec()}])) == []
    assert levers.validate(lab_with([])) == []


def test_bad_declarations_are_named():
    bad = runs_spec(levers=[
        {"id": "Bad id", "range": [0, 1], "default": 0},
        {"id": "x", "range": [5, 1], "default": 3},
        {"id": "y", "choices": [{"value": "a b", "cmd": "true"}], "default": "a b", "node": "r1"},
        {"id": "z", "range": [0, 10], "default": 1, "cmd": "tc qdisc replace dev eth2 root tbf rate {nolever}mbit"},
        {"id": "w", "range": [0, 10], "default": 20},
        {"id": "n", "kind": "netem", "param": "delay_ms", "links": ["r1:eth2"], "range": [0, 100]},
        {"id": "k", "range": [0, 10], "default": 1, "cmd": "true"},
    ])
    errs = "\n".join(levers.validate(lab_with([{"runs": bad}])))
    for want in ("'Bad id'", "'x': needs range", "'y': choices need distinct values", "uses {nolever}",
                 "'w': default must be a number inside", "no 'tc qdisc ... dev eth2 root netem'", "'k': commands need node"):
        assert want in errs, want


def test_class_declarations_are_checked():
    s = runs_spec(seconds=99, classes=[
        {"id": "a", "label": "A", "load": {"node": "nobody", "cmd": "x"}},
        {"id": "b", "label": "B", "probe": {"node": "pc", "dst": "not-an-address"}},
        {"id": "c", "label": "C", "queue": [{"node": "r1", "dev": "eth2; reboot", "class": "10:1"}]},
        {"id": "d", "label": "D", "queue": [{"node": "r1", "dev": "eth2", "class": "10:1", "root": True}]},
        {"id": "e", "label": "E", "load": {"node": "pc", "rate": "sched", "cmd": "iperf3 -c x"}},
    ])
    errs = "\n".join(levers.validate(lab_with([{"runs": s}])))
    for want in ("seconds must be", "'a': load needs node", "'b': probe needs", "'c': each queue needs",
                 "'d': each queue needs", "'e': load rate must name a lever with a range"):
        assert want in errs, want


def test_troubleshooting_labs_get_no_levers():
    errs = levers.validate(lab_with([{"runs": runs_spec()}], "qos-troubleshooting"))
    assert errs and "troubleshooting" in errs[0]


def test_the_tcp_conditions_form_becomes_four_netem_levers():
    nodes = {"r1": {"kind": "frr", "exec": ["tc qdisc replace dev eth2 root netem delay 20ms rate 10mbit limit 200"]},
             "client": {"kind": "host"}}
    lab = types.SimpleNamespace(id="tcp-network-conditions", nodes=nodes,
                                data={"views": [{"timeline": "tcp"}, {"conditions": {"links": ["r1:eth2"], "run": {"node": "client", "cmd": "iperf3 -c x"}}}]})
    s = levers.spec(lab)
    assert s["form"] == "conditions" and [l["id"] for l in s["levers"]] == ["delay", "jitter", "loss", "rate"]
    assert {l["id"]: l["default"] for l in s["levers"]} == {"delay": 20.0, "jitter": 0.0, "loss": 0.0, "rate": 10.0}
    assert levers.validate(lab) == []
    vals = levers.resolve(s, {"delay": 40, "loss": 1.5}, {})
    assert levers.commands(lab, s, vals) == [("r1", "tc qdisc replace dev eth2 root netem delay 40ms loss 1.5% rate 10mbit reorder 0% corrupt 0% duplicate 0% limit 200")]


# ---------------------------------------------------------------- values: only the declared range or choices
def test_values_outside_the_declaration_are_refused():
    s = levers.spec(lab_with([{"runs": runs_spec()}]))
    for bad in ({"police": 99}, {"police": 4001}, {"police": "500; reboot"}, {"police": True}, {"police": float("nan")},
                {"police": None}, {"sched": "drr"}, {"sched": "ets; reboot"}, {"sched": 1}, {"nolever": 1}, {"delay": 101}):
        with pytest.raises(ValueError):
            levers.resolve(s, bad, {})


def test_commands_are_the_labs_text_with_checked_values():
    lab = lab_with([{"runs": runs_spec()}])
    s = levers.spec(lab)
    vals = levers.resolve(s, {"police": 1200, "af": 4500, "delay": 0}, {})
    cmds = levers.commands(lab, s, vals)
    assert cmds == [
        ("r2", "tc qdisc replace dev eth1 root netem delay 0ms rate 0mbit reorder 0% corrupt 0% duplicate 0% limit 1000"),
        ("r1", "tc qdisc add dev eth2 parent 1:10 handle 10: ets bands 3 strict 1 quanta 4500 2000"),
        ("r1", "tc qdisc add dev eth2 parent 10:1 handle 101: pfifo limit 100"),
        ("r1", "tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1 action police rate 1200kbit burst 10k drop"),
    ]
    vals = levers.resolve(s, {"sched": "prio", "police": 150.5}, vals)   # earlier values carry over
    assert levers.commands(lab, s, vals)[1] == ("r1", "tc qdisc add dev eth2 parent 1:10 handle 10: prio bands 3")
    assert "rate 150.5kbit" in levers.commands(lab, s, vals)[3][1]
    assert levers.text(0.1 + 0.2) == "0.3" and levers.text(1e-5) == "0" and levers.text(3800.0) == "3800"


def test_apply_runs_every_command_and_reset_puts_the_labs_own_back(monkeypatch, tmp_path):
    lab = lab_with([{"runs": runs_spec()}])
    ran = []
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "run", lambda lab, node, cmd, via=None, timeout=60: ran.append((node, cmd)) or subprocess.CompletedProcess([], 0, "qdisc netem 1: root delay 5ms", ""))
    r = levers.apply(lab, {"police": 800, "delay": 5})
    assert "r1# tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1 action police rate 800kbit burst 10k drop" in r["commands"]
    assert levers.saved(lab)["police"] == 800
    assert {l["id"]: l["value"] for l in levers.current(lab)["levers"]}["police"] == 800
    ran.clear()
    levers.apply(lab, {}, reset=True)
    assert ("r2", "tc qdisc replace dev eth1 root netem delay 10ms limit 1000") in ran
    assert any("rate 500kbit" in c for _, c in ran) and levers.saved(lab)["police"] == 500


# ---------------------------------------------------------------- reading tc, ping and iperf3
TC = "\n".join([
    json.dumps([{"kind": "htb", "handle": "1:", "root": True, "bytes": 900, "drops": 0, "backlog": 0},
                {"kind": "pfifo", "handle": "102:", "parent": "10:2", "drops": 3, "backlog": 4500},
                {"kind": "red", "handle": "13:", "parent": "10:3", "drops": 7, "backlog": 3000, "marked": 12, "early": 7}]),
    "@@", json.dumps([{"class": "ets", "handle": "10:3", "stats": {"bytes": 5000}}]),
    "@@", json.dumps([{"kind": "flower", "options": {"classid": "10:3", "actions": [{"kind": "police", "stats": {"drops": 2}}]}}]), "",
    "@@", json.dumps([{"kind": "matchall", "options": {"actions": [{"kind": "police", "stats": {"drops": 41}}]}}]),
])


def test_tc_counters_per_queue():
    tc = measure.parse_tc(TC)
    assert measure.counters(tc, {"class": "10:3"}) == {"drops": 7, "police": 2, "marks": 12, "backlog": 3000, "bytes": 5000}
    assert measure.counters(tc, {"class": "10:2"})["drops"] == 3
    assert measure.counters(tc, {"root": True})["bytes"] == 900
    assert measure.counters(tc, {"ingress": True})["police"] == 41
    assert measure.parse_tc("") == {"qdiscs": [], "classes": [], "filters": [], "ingress": []}


def test_ping_and_iperf_readers():
    ping = "\n".join([f"[{100 + i * 0.2:.6f}] 64 bytes from 192.168.2.10: icmp_seq={i + 1} ttl=62 time={20 + i} ms" for i in range(5) if i != 2]
                     + ["5 packets transmitted, 4 received, 20% packet loss, time 800ms"])
    p = measure.parse_ping(ping)
    assert p["sent"] == 5 and p["lost"] == 1 and len(p["replies"]) == 4
    assert measure.delays(p, 20.0, 99.0) == [[0.0, 0.0], [1000.0, 2.67]]   # by the time each probe was sent
    tcp = json.dumps({"start": {"test_start": {"protocol": "TCP"}}, "end": {"sum_received": {"bytes": 3_750_000, "seconds": 8.0}, "sum_sent": {"retransmits": 4}}})
    assert measure.parse_iperf("noise\n" + tcp) == {"proto": "tcp", "mbit": 3.75, "resent": 4}
    udp = json.dumps({"start": {"test_start": {"protocol": "UDP"}}, "end": {"sum": {"bytes": 1_000_000, "seconds": 8.0, "lost_percent": 50, "jitter_ms": 1.2}}})
    assert measure.parse_iperf(udp)["mbit"] == 0.5
    assert measure.parse_iperf("iperf3: error - unable to connect")["error"].startswith("iperf3: error")
    # a count, not a deadline: ping -w exits at the first ICMP error (#87)
    assert measure.probe_cmd({"dst": "192.168.2.10", "tos": 136}, 11) == "ping -D -n -i 0.2 -W 1 -c 55 -Q 136 192.168.2.10"
    assert " -w " not in measure.probe_cmd({"dst": "192.168.2.10"}, 7.4)
    with pytest.raises(ValueError):
        measure.probe_cmd({"dst": "192.168.2.10; reboot"}, 11)
    with pytest.raises(ValueError):
        measure.poll_script("eth2; reboot")


def test_summary_per_class():
    lab = lab_with([{"runs": runs_spec()}])
    s = levers.spec(lab)
    vals = levers.resolve(s, {"video": 5}, {})
    t0 = 1000.0
    a = {"drops": 0, "police": 0, "marks": 0, "backlog": 0, "bytes": 0}
    samples = {"video": [(t0, a), (t0 + 5, {**a, "drops": 30, "backlog": 150000})],
               "be": [(t0, {**a, "police": 5}), (t0 + 5, {**a, "police": 9, "marks": 3})]}
    pings = {"video": {"replies": [(t0 + 0.02, 1, 20.0), (t0 + 2.2, 2, 220.0)], "sent": 3, "lost": 1},
             "be": {"replies": [(t0 + 0.03, 1, 21.0)], "sent": 1, "lost": 0}}
    loads = {"video": {"proto": "udp", "mbit": 3.9, "lost_pct": 22}}
    rows = {r["id"]: r for r in measure.summarise(s, vals, t0, samples, pings, loads, 8)}
    v, b = rows["video"], rows["be"]
    assert v["offered_mbit"] == 5 and v["delivered_mbit"] == 3.9 and v["drops"] == {"queue": 30, "police": 0}
    assert v["delay"]["max_ms"] == 200.0 and v["backlog_max"] == 150000 and v["probes"]["lost"] == 1
    assert b["drops"] == {"queue": 0, "police": 4} and b["marks"] == 3 and b["contract_mbit"] == 4.0 and "offered_mbit" not in b


# ---------------------------------------------------------------- the endpoints
def call(monkeypatch, method, path, body=None, headers=None):
    h = ui_server.Handler.__new__(ui_server.Handler)
    data = json.dumps(body).encode() if body is not None else b""
    h.headers = {"Host": "localhost:8080", "Content-Type": "application/json", "Content-Length": str(len(data)), **(headers or {})}
    h.path, h.rfile, h.wfile, sent = path, io.BytesIO(data), io.BytesIO(), {}
    h.send_response = lambda code, *a: sent.__setitem__("code", int(code))
    h.send_header = lambda *a: None
    h.end_headers = lambda: None
    h._route(method)
    return sent["code"], json.loads(h.wfile.getvalue() or b"null")


@pytest.fixture
def fake_lab(monkeypatch, tmp_path):
    lab = lab_with([{"runs": runs_spec()}])
    ran = []
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "find_lab", lambda ref: lab)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "run", lambda lab, node, cmd, via=None, timeout=60: ran.append((node, cmd)) or subprocess.CompletedProcess([], 0, "", ""))
    lab.ran = ran
    return lab


def test_levers_endpoint(monkeypatch, fake_lab):
    code, d = call(monkeypatch, "GET", "/api/labs/qos-queuing-aqm/levers")
    assert code == 200 and [l["id"] for l in d["levers"]] == ["sched", "police", "af", "delay", "video"]
    assert d["levers"][0]["choices"] == [{"value": "prio", "label": "Strict priority"}, {"value": "ets", "label": "ETS"}]
    assert "cmd" not in json.dumps(d["levers"][0]["choices"])     # commands are shown when run, not sent ahead
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/levers", {"values": {"police": 700}})
    assert code == 200 and any("rate 700kbit" in c for c in d["commands"])
    fake_lab.ran.clear()
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/levers", {"values": {"police": "700kbit; reboot"}})
    assert code == 400 and "number" in d["error"] and fake_lab.ran == []
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/levers", {"values": {"sched": "cbq"}})
    assert code == 400 and fake_lab.ran == []
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/levers", {"op": "reset"})
    assert code == 200 and any("rate 500kbit" in c for c in d["commands"])


def test_endpoints_keep_the_guard(monkeypatch, fake_lab):
    code, _ = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/levers", {"values": {}}, {"Content-Type": "text/plain"})
    assert code == 403
    code, _ = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/measure", {}, {"Origin": "http://evil.example"})
    assert code == 403
    code, _ = call(monkeypatch, "GET", "/api/labs/qos-queuing-aqm/levers", None, {"Host": "evil.example:8080"})
    assert code == 403
    assert fake_lab.ran == []


def test_measure_endpoint_checks_before_it_starts(monkeypatch, fake_lab):
    started = []
    monkeypatch.setattr(measure.threading, "Thread", lambda target, args, daemon: types.SimpleNamespace(start=lambda: started.append(args)))
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/measure", {"values": {"video": 7}})
    assert code == 400 and not started
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/measure", {"values": {"video": 5}})
    assert code == 200 and d["state"] == "applying" and len(started) == 1
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/measure", {"values": {}})
    assert code == 400 and "already" in d["error"]
    code, d = call(monkeypatch, "GET", "/api/labs/qos-queuing-aqm/measure")
    assert code == 200 and d["job"]["state"] == "applying" and d["results"] == []
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/levers", {"values": {}})   # no lever moves under a run
    assert code == 400 and "run is going on" in d["error"]
    measure.clear(fake_lab)


def test_measure_refuses_troubleshooting_and_stopped_labs(monkeypatch, fake_lab):
    fake_lab.id = "qos-troubleshooting"
    code, d = call(monkeypatch, "POST", "/api/labs/qos-troubleshooting/measure", {"values": {}})
    assert code == 400 and "troubleshooting" in d["error"]
    fake_lab.id = "qos-queuing-aqm"
    monkeypatch.setattr(core, "topo_up", lambda lab: False)
    code, d = call(monkeypatch, "POST", "/api/labs/qos-queuing-aqm/measure", {"values": {}})
    assert code == 400 and "start the lab" in d["error"]


def test_a_command_run_is_kept_with_its_levers(monkeypatch, fake_lab):
    """The TCP form: the levers, then one command; its result is the connection it opened."""
    fake_lab.data = {"views": [{"runs": runs_spec(classes=[], run={"node": "pc", "cmd": "iperf3 -c 192.168.2.10 -t {seconds}"}, seconds=5)}]}
    s = levers.spec(fake_lab)
    job = {"state": "applying", "started": 0}
    measure._work(fake_lab, s, {"police": 900}, job)
    assert job["state"] == "done", job
    r = measure.results(fake_lab)[-1]
    assert r["kind"] == "command" and r["values"]["police"] == 900 and r["cmd"] == "iperf3 -c 192.168.2.10 -t 5"
    assert {"id": "police", "label": "Voice cap", "value": 900.0, "text": "900 kbit/s"} in r["levers"]
    assert fake_lab.ran[-1][0] == "pc"
