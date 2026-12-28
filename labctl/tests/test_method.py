"""The method workload (method.py, #1577): one task done two ways, measured from system records only. Reading
command and probe logs, the window filter, counts, drained spells, when the task is done, the declaration's
checks (never the window's length), and a run end to end on a fake lab."""
import json
import subprocess
import types

import pytest

from pyite import core, levers, measure, method, probes

NODES = {n: {"kind": "host"} for n in ("ctl", "git", "cust1", "cust2")}
NODES["edge2"] = {"kind": "frr"}


def lab_with(runs, lab_id="rb-run-compare"):
    return types.SimpleNamespace(id=lab_id, nodes=NODES, data={"views": [{"runs": runs}]})


def spec(**kw):
    s = {"workload": "method", "seconds": 900, "settle": 10,
         "prompt": "Do the task now: drain edge2, then restore it.",
         "measured_on": "ctl's command log, the workflow's log on git, cust1's and cust2's probes, edge2's BGP state",
         "levers": [{"id": "method", "label": "Method", "default": "hand",
                     "choices": [{"value": "hand", "label": "Runbook by hand"}, {"value": "workflow", "label": "Workflow"}]}],
         "logs": [{"id": "you", "label": "Typed on ctl", "node": "ctl", "path": "/var/log/pyite/commands.jsonl"},
                  {"id": "workflow", "node": "git", "path": "/var/log/pyite/workflow-commands.jsonl", "by": "workflow"}],
         "customers": [{"id": "cust1", "node": "cust1", "path": "/var/log/ops-probe.jsonl"},
                       {"id": "cust2", "node": "cust2", "path": "/var/log/ops-probe.jsonl"}],
         "drained": {"node": "edge2", "cmd": "vtysh -c 'show running-config bgpd' | grep -c 'bgp graceful-shutdown'", "match": "^[1-9]"},
         "tiles": [{"id": "typed", "label": "Commands typed", "value": "typed", "log": "you", "better": "lower"},
                   {"id": "failed", "label": "Commands that failed", "value": "failed", "better": "lower"},
                   {"id": "lost", "label": "Probes lost", "value": "loss_probes", "better": "lower"},
                   {"id": "lost1", "label": "Customer 1 lost", "value": "loss_probes", "customer": "cust1"},
                   {"id": "lost_s", "label": "Seconds with loss", "value": "loss_seconds", "unit": "s", "better": "lower"},
                   {"id": "drained_s", "label": "Time drained", "value": "drained_seconds", "unit": "s"},
                   {"id": "spells", "label": "Drained spells", "value": "drained_spells"},
                   {"id": "done", "label": "Task done", "value": "finished", "show": False}],
         "chart": {"kind": "bars", "title": "This run against the pinned one", "tiles": ["typed", "failed", "lost"]},
         "verdict": [{"if": "done == 0", "say": "The task wasn't finished."},
                     {"if": "lost > 0", "say": "Customers lost {lost} probes over {lost_s} with {lever.method}."},
                     {"say": "No customer lost a probe; {typed} commands were typed and {failed} failed."}]}
    s.update(kw)
    return s


def cmdlog(*rows):
    return "\n".join(json.dumps({"t": t, "cmd": c, "rc": rc, "by": by}) for t, c, rc, by in rows) + "\n"


# ---------------------------------------------------------------- reading records
def test_jsonl_skips_what_is_no_object():
    text = '{"t": 1, "cmd": "a"}\nnot json\n[1, 2]\n{"t": 2, "cmd": "b"\n\n  {"t": 3, "cmd": "c"}  \n'
    assert [x["cmd"] for x in method.parse_jsonl(text)] == ["a", "c"]


def test_the_window_keeps_entries_inside_it_in_time_order():
    es = [{"t": 5.0, "cmd": "late"}, {"t": 1.0, "cmd": "before"}, {"t": 2.0, "cmd": "first"}, {"t": "3.5", "cmd": "str"},
          {"cmd": "no time"}, {"t": True, "cmd": "bool"}, {"t": 4.0, "cmd": "edge"}]
    assert [x["cmd"] for x in method.in_window(es, 2.0, 4.0)] == ["first", "str", "edge"]
    assert [x["when"] for x in method.in_window([{"when": 9}, {"when": 2}], 0, 10, field="when")] == [2, 9]


def test_clock_readings():
    assert method.parse_clock("1766500000.123456789\n") == pytest.approx(1766500000.123456789)
    assert method.parse_clock("1766500000.N") == 1766500000.0        # busybox without %N
    assert method.parse_clock("1766500000") == 1766500000.0
    assert method.parse_clock("date: bad format") is None and method.parse_clock("") is None


def test_commands_in_order_with_exit_codes_and_no_times():
    es = method.parse_jsonl(cmdlog((1, "vtysh -c 'conf t'", 0, "you"), (2, "  ", 0, "you"), (3, "systemctl restart frr", 5, "you"),
                                   (4, "echo hi", 0, "workflow"), (5, "ls /nope", 2, "you")))
    cmds = method.commands(es)
    assert [c["cmd"] for c in cmds] == ["vtysh -c 'conf t'", "systemctl restart frr", "echo hi", "ls /nope"]
    assert all(set(c) == {"cmd", "rc"} for c in cmds)                # no times in what the UI gets
    assert [c["cmd"] for c in method.failed(cmds)] == ["systemctl restart frr", "ls /nope"]
    assert [c["cmd"] for c in method.commands(es, by="workflow")] == ["echo hi"]
    assert method.commands([{"cmd": "x", "rc": "oops"}]) == [{"cmd": "x", "rc": None}]
    assert method.failed([{"cmd": "x", "rc": None}]) == []


def test_customer_loss_counts_probes_and_seconds():
    es = [{"t": 100.1, "target": "www", "ok": True}, {"t": 100.2, "target": "dns", "ok": False},
          {"t": 100.9, "target": "www", "ok": False}, {"t": 101.5, "target": "www", "ok": False},
          {"t": 102.0, "target": "www", "ok": "true"}, {"target": "www", "ok": False}]
    x = method.loss(es, {"t": "t"})
    assert x["probes"] == 5 and x["failed"] == 3 and x["seconds"] == {100, 101}
    w = method.loss(es, {"t": "t"}, target="www")
    assert w["probes"] == 4 and w["failed"] == 2 and w["seconds"] == {100, 101}
    other = [{"ts": 7.2, "host": "a", "up": 0}, {"ts": 8.0, "host": "a", "up": 1}]
    y = method.loss(other, {"t": "ts", "ok": "up", "target": "host"})
    assert y == {"probes": 2, "failed": 1, "seconds": {7}}


def test_ops_probe_lines_with_iso_times_and_the_shop_aggregate():
    text = "\n".join(json.dumps(x) for x in [
        {"ts": "2026-12-24T18:02:03.000Z", "node": "cust1", "target": "web1", "kind": "http", "ok": False, "status": 0, "ms": 800.0, "error": "timeout"},
        {"ts": "2026-12-24T18:02:03.000Z", "node": "cust1", "target": "shop", "kind": "any", "ok": True, "ms": 2.0},
        {"ts": "2026-12-24T18:02:04.500Z", "node": "cust1", "target": "shop", "kind": "any", "ok": False, "ms": None},
        {"ts": "2026-12-24T18:02:09.000Z", "node": "cust1", "target": "shop", "kind": "any", "ok": False, "ms": None}])
    t0 = method.epoch("2026-12-24T18:02:03Z")
    assert t0 == method.epoch("2026-12-24T18:02:03") == method.epoch(str(t0)) and method.epoch("soon") is None
    es = method.in_window(method.parse_jsonl(text), t0, t0 + 5, field="ts")
    assert len(es) == 3                                              # 18:02:09 is after the window
    x = method.loss(es, target="shop")                               # the default fields are ops-probe's
    assert x["probes"] == 2 and x["failed"] == 1 and x["seconds"] == {int(t0) + 1}


def test_drained_spells_and_seconds():
    S = [(0, False), (1, True), (2, True), (3, False), (4, True), (5, False), (6, False)]
    assert method.drained_stats(S) == {"seconds": 3.0, "spells": 2, "seen": True}
    assert method.drained_stats([(0, True), (1, True)]) == {"seconds": 1.0, "spells": 1, "seen": True}
    assert method.drained_stats([(0, False)]) == {"seconds": 0.0, "spells": 0, "seen": False}
    assert method.drained_of({"match": "^[1-9]"}, "1\n") and not method.drained_of({"match": "^[1-9]"}, "0\n")


def test_the_task_is_done_after_on_off_and_the_settle():
    assert method.phase([(0, False), (1, False)], 10) == "waiting"
    assert method.phase([(0, False), (1, True)], 10) == "drained"
    S = [(0, False), (1, True), (2, False)]
    assert method.phase(S, 10) == "restored"
    assert method.phase(S + [(11, False)], 10) == "restored"
    assert method.phase(S + [(12, False)], 10) == "done"
    assert method.phase(S + [(5, True), (6, False), (12, False)], 10) == "restored"   # drained again: the settle starts over
    assert method.phase([(0, True), (1, False)], 0) == "done"


def test_tiles_from_the_records():
    s = spec()
    logs_out = [{"id": "you", "found": True, "typed": 7, "failed": 2}, {"id": "workflow", "found": True, "typed": 3, "failed": 1}]
    cust = [{"id": "cust1", "found": True, "failed": 4, "_seconds": {10, 11}}, {"id": "cust2", "found": True, "failed": 1, "_seconds": {11, 12}}]
    t = {x["id"]: x["value"] for x in method.tiles(s, logs_out, cust, {"seconds": 41.0, "spells": 1}, True)}
    assert t == {"typed": 7, "failed": 3, "lost": 5, "lost1": 4, "lost_s": 3, "drained_s": 41.0, "spells": 1, "done": 1}
    gone = [{"id": "you", "found": False, "typed": 0, "failed": 0}, {"id": "workflow", "found": False, "typed": 0, "failed": 0}]
    t = {x["id"]: x["value"] for x in method.tiles(s, gone, [], {"seconds": 0.0, "spells": 0}, False)}
    assert t["typed"] is None and t["failed"] is None and t["lost"] is None and t["done"] == 0   # no log: none, not 0
    assert probes.verdict_rule(s, t)["say"] == "The task wasn't finished."
    assert probes.verdict_rule(s, {"done": 1, "lost": 3})["say"].startswith("Customers lost")


# ---------------------------------------------------------------- declarations
def test_a_good_declaration_passes():
    assert levers.validate(lab_with(spec())) == []
    s = levers.spec(lab_with(spec()))
    assert s["workload"] == "method" and s["drained"]["node"] == "edge2" and s["settle"] == 10


def test_bad_declarations_are_named():
    s = spec(seconds=30, settle=500, probes=[{"id": "x"}], prompt="",
             logs=[{"id": "you", "node": "nobody", "path": "relative/path"}, {"id": "you", "node": "ctl", "path": "/a/../etc/shadow", "by": "a b"}],
             customers=[{"id": "c1", "node": "cust1", "path": "/var/log/p.jsonl", "fields": {"when": "t"}, "rate": 0}],
             drained={"node": "edge2", "cmd": "echo {x}", "match": "(", "every": 99},
             tiles=[{"id": "took", "label": "Took", "value": "elapsed"},
                    {"id": "win", "label": "Window", "value": "window_seconds"},
                    {"id": "dur", "label": "Duration", "value": "duration"},
                    {"id": "typed", "label": "T", "value": "typed", "log": "nolog"},
                    {"id": "lost", "label": "L", "value": "loss_probes", "customer": "nocust", "probe": "ask"},
                    {"id": "bad", "value": "median", "unit": "furlongs"}],
             chart={"kind": "series", "probe": "x"},
             verdict=[{"if": "nosuch > 1", "say": "{nosuch} with {lever.none}"}])
    errs = "\n".join(levers.validate(lab_with(s)))
    for want in ("seconds (the most a method run waits for the task) must be a whole number from 60 to 1800",
                 "settle is whole seconds", "has no probes", "prompt is the words", "log 'you': needs node",
                 "log 'you': path is the log file's absolute path", "needs a distinct id", "by is a name",
                 "customer 'c1': fields maps t, ok and target", "rate is lines a second",
                 "drained: match", "no {placeholders}", "every is seconds between polls",
                 "tile 'took': a method run never shows the window's length", "tile 'win': a method run never shows",
                 "tile 'dur': a method run never shows", "tile 'typed': log names one of the logs",
                 "tile 'lost': customer names one of the customers", "probe is for workload probes",
                 "tile 'bad': needs a label", "tile 'bad': value is one of", "unit is one of",
                 "chart for workload method is kind: bars", "if names 'nosuch'", "{lever.none} names no lever"):
        assert want in errs, want


def test_what_a_method_run_needs():
    errs = "\n".join(levers.validate(lab_with(spec(logs=[], customers=[], drained=None,
                                                   tiles=[{"id": "lost", "label": "L", "value": "loss_seconds"}]))))
    for want in ("needs logs", "needs drained", "value loss_seconds needs customers"):
        assert want in errs, want
    assert "needs tiles" in "\n".join(levers.validate(lab_with(spec(tiles=[], chart=None, verdict=[]))))
    assert "must be a whole number from 60 to 1800" in "\n".join(levers.validate(lab_with(spec(seconds=4000))))


def test_a_choice_lever_without_commands_is_fine_and_runs_nothing():
    lab = lab_with(spec())
    s = levers.spec(lab)
    assert levers.commands(lab, s, {"method": "workflow"}) == [] and levers.cli_blocks(lab, s, {"method": "workflow"}) == []


# ---------------------------------------------------------------- a run on a fake lab
@pytest.fixture
def fake(monkeypatch, tmp_path):
    lab = lab_with(spec(settle=0))
    ran = []
    polls = iter(["0\n", "1\n", "1\n", "0\n"])
    clock = {"t": 1050.0}   # every node's clock: 1050 when the window opens, 1200 when it closes

    def run(lab, node, cmd, via=None, timeout=60):
        ran.append((node, cmd))
        if cmd == method.CLOCK:
            return subprocess.CompletedProcess([], 0, f"{clock['t']:.6f}\n", "")
        if node == "edge2":
            clock["t"] = 1200.0
            return subprocess.CompletedProcess([], 0 if cmd else 1, next(polls, "0\n"), "")
        if "workflow-commands" in cmd:   # the workflow never ran: its log isn't there
            return subprocess.CompletedProcess([], 3, "", "")
        if "commands.jsonl" in cmd:   # ctl's: one before the window, three in it, one after it
            return subprocess.CompletedProcess([], 0, cmdlog((1000, "old", 0, "you"), (1100, "ssh edge2", 0, "you"),
                                                             (1101, "vtysh -c 'bgp graceful-shutdown'", 1, "you"),
                                                             (1102, "vtysh -c 'conf t'", 0, "you"), (9999, "later", 0, "you")), "")
        if node == "cust1":
            return subprocess.CompletedProcess([], 0, "\n".join(json.dumps(x) for x in [
                {"ts": 1100.2, "target": "www", "ok": True, "ms": 1.2}, {"ts": 1101.3, "target": "www", "ok": False, "ms": None},
                {"ts": 1101.8, "target": "dns", "ok": False, "ms": None}, {"ts": 1102.1, "target": "www", "ok": True, "ms": 1.0}]), "")
        if node == "cust2":
            return subprocess.CompletedProcess([], 0, json.dumps({"ts": 1100.5, "target": "www", "ok": True, "ms": 2}) + "\n", "")
        return subprocess.CompletedProcess([], 0, "", "")
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "find_lab", lambda ref: lab)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "run", run)
    monkeypatch.setattr(method.time, "sleep", lambda d: None)
    lab.ran = ran
    return lab


def test_a_method_run_end_to_end(fake):
    s = levers.spec(fake)
    job = {"state": "applying", "started": 0}
    measure._work(fake, s, {"method": "hand"}, job)
    assert job["state"] == "done", job
    assert job.get("task") is True and "seconds" not in job
    r = measure.results(fake)[-1]
    assert r["kind"] == "method" and r["finished"] is True and r["values"] == {"method": "hand"}
    assert "seconds" not in r and "ended" not in r                    # no window length in the result
    you = next(x for x in r["logs"] if x["id"] == "you")
    assert [c["cmd"] for c in you["entries"]] == ["ssh edge2", "vtysh -c 'bgp graceful-shutdown'", "vtysh -c 'conf t'"]
    assert you["typed"] == 3 and you["failed"] == 1 and you["found"] is True
    wf = next(x for x in r["logs"] if x["id"] == "workflow")
    assert wf["found"] is False and wf["typed"] == 0
    c1 = next(x for x in r["customers"] if x["id"] == "cust1")
    assert c1 == {"id": "cust1", "label": "cust1", "node": "cust1", "found": True, "probes": 4, "failed": 2, "failed_seconds": 1}
    assert r["drained"]["spells"] == 1 and r["drained"]["seen"] is True
    t = {x["id"]: x["value"] for x in r["tiles"]}
    assert t["typed"] == 3 and t["failed"] == 1 and t["lost"] == 2 and t["lost1"] == 2 and t["lost_s"] == 1
    assert t["spells"] == 1 and t["done"] == 1
    assert probes.verdict_rule(r, t)["say"].startswith("Customers lost")
    assert sum(1 for n, c in fake.ran if c == method.CLOCK) == 8     # each log's node read at open and close
    assert all(c.startswith("test -f ") for n, c in fake.ran if n in ("ctl", "git", "cust1", "cust2") and c != method.CLOCK)


def test_status_never_says_how_long_a_method_run_has_been_waiting(fake):
    measure._jobs[fake.id] = {"state": "running", "started": 0, "t0": 0, "task": True, "note": "Do the task now."}
    try:
        j = measure.status(fake)["job"]
        assert "elapsed" not in j and j["note"] == "Do the task now."
    finally:
        measure.clear(fake)


def test_never_drained_is_not_finished(monkeypatch, fake):
    monkeypatch.setattr(method, "phase", lambda samples, settle: "waiting")
    ticks = iter(range(0, 100000, 1000))
    monkeypatch.setattr(method.time, "monotonic", lambda: float(next(ticks)))
    s = levers.spec(fake)
    job = {}
    res = method.run(fake, s, {"method": "hand"}, job)
    assert res["finished"] is False and {x["id"]: x["value"] for x in res["tiles"]}["done"] == 0
