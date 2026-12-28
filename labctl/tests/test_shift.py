"""The shift workload (shift.py, #1580): counting an on-call shift's pages from the pager's log, the
declaration checks, and a run end to end on a fake lab."""
import json
import subprocess
import types

import pytest

from pyite import core, levers, measure, shift
from test_levers import call

NODES = {n: {"kind": "host"} for n in ("mon", "web1", "web2", "git")}
NODES["core1"] = {"kind": "frr"}
START, END = 1000.0, 1900.0
CLOCK = {"t0": 1000.0, "day": 900, "quiet": [[600, 900]]}


def lab_with(runs, lab_id="oncall-shift-fatigue"):
    return types.SimpleNamespace(id=lab_id, nodes=NODES, data={"views": [{"runs": runs}]})


def decl(**kw):
    s = {"workload": "shift", "seconds": 960, "measured_on": "pyite-pager's log on mon",
         "play": {"node": "mon", "cmd": "oncall-shift play --json --config {alerts}"},
         "pager": {"node": "mon", "log": "/var/log/pyite-pager.jsonl", "clock": "/var/lib/oncall/clock.json"},
         "outage": ["ShopDown"], "acted": ["ShopDown", "DiskFilling"],
         "levers": [{"id": "alerts", "label": "Alert configuration", "default": "found",
                     "choices": [{"value": "found", "label": "As found"}, {"value": "tuned", "label": "Tuned"}]}],
         "verdict": [{"if": "outage_paged == 0", "say": "The outage paged nobody."},
                     {"if": "pages > 2 * pinned.pages", "say": "{pages} pages against {pinned.pages}."},
                     {"say": "{pages} pages with {lever.alerts}; {no_action} needed nothing."}]}
    s.update(kw)
    return s


def iso(ts):
    from datetime import datetime, timezone
    return datetime.fromtimestamp(ts, timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def page(ts, name, pid="P0001", fps=None, dup_of=None, labels=None):
    """A `page` line as pyite-pager writes it (docs/ITOPS_COMPONENTS.md §2.5)."""
    al = {"alertname": name, "severity": "critical", "labels": {"alertname": name, **(labels or {})}}
    if fps:
        al["fingerprint"] = fps[0]
    return {"ts": iso(ts), "event": "page", "page": pid, "alerts": [al], "fingerprints": fps or [],
            "primary": "you", "dup_of": dup_of}


def send(ts, pid, step, kind="page", to="jo"):
    return {"ts": iso(ts), "event": "send", "page": pid, "to": to, "step": step, "kind": kind, "ok": True}


# ---------------------------------------------------------------- count (pure)
def test_pages_escalations_and_the_window():
    evs = [page(1010, "LinkDown", "P1", ["a"]), send(1010, "P1", 0, to="you"), send(1070, "P1", 1),
           send(1080, "P1", 1, kind="resolved"), page(999, "LinkDown", "P0", ["z"]), page(1901, "LinkDown", "P9", ["z"]),
           {"ts": iso(1030), "event": "ack", "page": "P1", "by": "jo"},
           page(1040, "Held", "P2", ["h"]), {"ts": iso(1040), "event": "suppressed", "page": "P2", "to": "you", "reason": "quiet"}]
    v = shift.count(evs, START, END, CLOCK, ["ShopDown"], ["ShopDown"])
    assert v["pages"] == 1 and v["escalations"] == 1 and v["duplicates"] == 0


def test_duplicates_by_dup_of_or_a_fingerprint_seen_before():
    evs = [page(1010, "LinkDown", "P1", ["a"]), page(1050, "LinkDown", "P2", ["a"]),      # flapped: paged again
           page(1060, "LinkDown", "P3", ["b"]),
           page(1070, "Other", "P4", ["c"], dup_of="P3"),                                  # the pager says so
           page(1100, "WebDown", "P5", labels={"instance": "web1"}),
           page(1110, "WebDown", "P6", labels={"instance": "web1"}),                       # no fingerprints: labels
           page(1120, "WebDown", "P7", labels={"instance": "web2"})]
    v = shift.count(evs, START, END)
    assert v["pages"] == 7 and v["duplicates"] == 3


def test_after_hours_is_modulo_the_lab_day():
    evs = [page(1000 + 599, "A", "P1", ["1"]), page(1000 + 600, "B", "P2", ["2"]), page(1000 + 899, "C", "P3", ["3"]),
           page(1000 + 900 + 650, "D", "P4", ["4"]), page(1000 + 900 + 100, "E", "P5", ["5"])]
    v = shift.count(evs, START, 3000, CLOCK)
    assert v["after_hours"] == 3                                   # B, C and D: [600, 900) of each 900 s day
    assert shift.count(evs, START, 3000, None)["after_hours"] is None   # no clock: not known
    assert shift.count(evs, START, 3000, {"t0": 1000})["after_hours"] is None


def test_no_action_by_the_acted_list_and_by_marks():
    evs = [page(1010, "DiskFilling", "P1", ["1"]),                       # acted alert, unmarked: needed action
           page(1020, "LinkDown", "P2", ["2"]),                          # not in acted, unmarked: no action
           page(1030, "LinkDown", "P3", ["3"]),                          # not in acted, but marked acted
           {"ts": iso(1040), "event": "mark", "page": "P3", "by": "you", "outcome": "acted"},
           page(1050, "DiskFilling", "P4", ["4"]),
           {"ts": iso(1060), "event": "mark", "page": "P4", "by": "you", "outcome": "acted"},
           {"ts": iso(1070), "event": "mark", "page": "P4", "by": "you", "outcome": "no-action"}]   # the last mark wins
    v = shift.count(evs, START, END, None, [], ["ShopDown", "DiskFilling"])
    assert v["pages"] == 4 and v["no_action"] == 2


def test_outage_paged_and_its_time_to_page():
    evs = [page(1634.5, "ShopDown", "P1", ["s"]), page(1700, "ShopDown", "P2", ["s"])]
    v = shift.count(evs, START, END, None, ["ShopDown"], ["ShopDown"], outage_at=1630)
    assert v["outage_paged"] == 1 and v["outage_page_s"] == 4.5 and v["pages"] == 2
    assert shift.count(evs, START, END, None, ["ShopDown"])["outage_page_s"] is None     # no outage fault marked
    v = shift.count([page(1640, "WebDown", "P1", ["w"])], START, END, None, ["ShopDown"], outage_at=1630)
    assert v["outage_paged"] == 0 and v["outage_page_s"] is None
    t = {x["id"]: x for x in shift.tiles(v)}
    assert t["outage_paged"]["text"] == "no" and t["outage_paged"]["value"] == 0 and list(t) == shift.TILE_IDS
    assert t["outage_page_s"]["unit"] == "s" and "better" not in t["outage_page_s"]   # a system time, no target


def test_junk_lines_and_missing_fields_are_tolerated():
    text = "\n".join(["not json", "[1, 2]", "", json.dumps(page(1010, "A", "P1")), '{"event": "page"}',
                      json.dumps({"ts": 1020, "event": "page", "page": "P2", "alerts": [{"labels": {"alertname": "B"}}]}),
                      json.dumps({"ts": iso(1030), "event": "page", "page": "P3", "alerts": "x"}),
                      json.dumps(send(1040, "P3", "1")), "{broken"])
    v = shift.count(text, START, END)
    assert v["pages"] == 3 and v["no_action"] == 3 and v["duplicates"] == 0 and v["escalations"] == 0
    sm = shift.timeline(text, START, END)
    assert [x["v"]["pages"] for x in sm] == [0, 1, 2, 3, 3] and sm[0]["t"] == 0 and sm[-1]["t"] == 900
    assert sm[2]["v"]["alert"] == "B"


def test_the_player_output():
    out = "starting\n" + "\n".join(json.dumps(x) for x in [
        {"fault": "flap", "label": "core1–core2 flaps", "node": "core1", "ts": 1030},
        {"fault": "outage", "label": "nginx stopped", "node": "web1", "ts": 1630},
        {"shift": "s1", "start": 1000, "end": 1900, "short": False}])
    faults, sh = shift.parse_play(out)
    assert [f["fault"] for f in faults] == ["flap", "outage"] and sh["shift"] == "s1"


# ---------------------------------------------------------------- the declaration
def test_a_good_declaration_passes():
    assert levers.validate(lab_with(decl())) == []
    assert levers.validate(lab_with(decl(acted=None, record="/var/lib/oncall/shift-results.jsonl"))) == []
    s = levers.spec(lab_with(decl()))
    assert s["play"]["node"] == "mon" and s["outage"] == ["ShopDown"] and s["seconds"] == 960


@pytest.mark.parametrize("change, want", [
    ({"seconds": 30}, "seconds must be a whole number from 60 to 1800"),
    ({"seconds": 4000}, "seconds must be a whole number from 60 to 1800"),
    ({"play": {"node": "nope", "cmd": "x"}}, "play needs node"),
    ({"play": {"node": "mon"}}, "play needs node"),
    ({"play": {"node": "mon", "cmd": "oncall-shift play {nolever}"}}, "uses {nolever}, which is no lever"),
    ({"pager": {"node": "mon", "log": "relative.log"}}, "pager needs node"),
    ({"pager": {"node": "mon", "log": "/var/log/p.jsonl", "clock": "a; rm -rf"}}, "pager clock is an absolute path"),
    ({"outage": []}, "outage is a list of alertnames"),
    ({"outage": "ShopDown"}, "outage is a list of alertnames"),
    ({"acted": [1]}, "acted is a list of alertnames"),
    ({"record": "/tmp/x;y"}, "record is an absolute path"),
    ({"probes": [{"id": "x"}]}, "workload shift has no probes"),
    ({"verdict": [{"if": "pagez > 3", "say": "x"}]}, "if names 'pagez', which is no tile"),
    ({"verdict": [{"say": "{nope} and {lever.x}"}]}, "{nope} names no tile"),
    ({"verdict": [{"if": "pages >", "say": "x"}]}, "is not <tile or number>"),
])
def test_bad_declarations_say_why(change, want):
    errs = "\n".join(levers.validate(lab_with(decl(**change))))
    assert want in errs, errs


# ---------------------------------------------------------------- a run on a fake lab
PLAY = "\n".join(json.dumps(x) for x in [
    {"fault": "flap", "label": "core1–core2 flaps", "node": "core1", "ts": 1030},
    {"fault": "outage", "label": "nginx stopped on web1 and web2", "node": "web1", "ts": 1630, "outage": True},
    {"shift": "s1", "start": 1000, "end": 1900, "short": True}]) + "\n"
LOG = "\n".join(json.dumps(x) for x in [
    page(1035, "LinkDown", "P1", ["l"]), page(1080, "LinkDown", "P2", ["l"]),
    page(1633, "ShopDown", "P3", ["s"]), send(1700, "P3", 1), page(2000, "Late", "P5", ["x"])])


@pytest.fixture
def fake(monkeypatch, tmp_path):
    lab = lab_with(decl(seconds=60, record="/var/lib/oncall/shift-results.jsonl"))
    ran = []

    def run(lab, node, cmd, via=None, timeout=60):
        ran.append((node, cmd, timeout))
        if cmd.startswith("oncall-shift play"):
            return subprocess.CompletedProcess([], 0, "warming up\n" + PLAY, "")
        if cmd.startswith("tail -n"):
            return subprocess.CompletedProcess([], 0, LOG, "")
        if cmd.startswith("cat /var/lib/oncall/clock.json"):
            return subprocess.CompletedProcess([], 0, json.dumps(CLOCK), "")
        return subprocess.CompletedProcess([], 0, "", "")
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "find_lab", lambda ref: lab)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(core, "is_troubleshooting", lambda lab: False)
    monkeypatch.setattr(core, "run", run)
    lab.ran = ran
    return lab


def test_a_shift_run_end_to_end(fake):
    s = levers.spec(fake)
    job = {"state": "applying", "started": 0}
    measure._work(fake, s, {"alerts": "tuned"}, job)
    assert job["state"] == "done", job
    r = measure.results(fake)[-1]
    assert r["kind"] == "probes" and r["workload"] == "shift" and r["seconds"] == 900 and r["values"]["alerts"] == "tuned"
    play = next(x for x in fake.ran if x[1].startswith("oncall-shift"))
    assert play == ("mon", "oncall-shift play --json --config tuned", 120)          # timeout: seconds + 60
    assert [(x["id"], x["t"]) for x in r["steps"]] == [("flap", 30), ("outage", 630)]
    tiles = {t["id"]: t["value"] for t in r["tiles"]}
    assert tiles == {"pages": 3, "escalations": 1, "duplicates": 1, "after_hours": 1, "no_action": 2,
                     "outage_paged": 1, "outage_page_s": 3.0}
    p = r["probes"][0]
    assert p["id"] == "pages" and p["node"] == "mon" and [x["v"]["pages"] for x in p["samples"]] == [0, 1, 2, 3, 3, 3]
    assert all(0 <= x["t"] <= r["seconds"] for x in p["samples"]) and "ShopDown" in p["out"]
    assert r["chart"] == {"kind": "series", "title": "Pages over the shift", "probe": "pages", "metrics": ["pages"], "unit": "count"}
    assert r["verdict"][0]["say"] == "The outage paged nobody." and r["shift"]["short"] is True
    rec = next(x for x in fake.ran if ">> /var/lib/oncall/shift-results.jsonl" in x[1])
    assert rec[0] == "mon" and rec[1].startswith("mkdir -p /var/lib/oncall && printf")
    line = json.loads(rec[1].split("printf '%s\\n' ", 1)[1].rsplit(" >> ", 1)[0].strip("'"))
    assert line["tiles"]["pages"] == 3 and line["shift"] == "s1" and line["values"] == {"alerts": "tuned"}


def test_a_play_that_fails_says_why(fake, monkeypatch):
    monkeypatch.setattr(core, "run", lambda lab, node, cmd, via=None, timeout=60: subprocess.CompletedProcess([], 2, "", "no such fault"))
    job = {"state": "applying", "started": 0}
    measure._work(fake, levers.spec(fake), {}, job)
    assert job["state"] == "failed" and "did not play on mon" in job["error"] and "no such fault" in job["error"]


def test_the_levers_endpoint_says_it_measures(monkeypatch, fake):
    code, d = call(monkeypatch, "GET", "/api/labs/oncall-shift-fatigue/levers")
    assert code == 200 and d["measures"] is True and d["live"] is False and d["workload"] == "shift" and d["seconds"] == 60
