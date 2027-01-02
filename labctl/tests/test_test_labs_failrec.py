"""scripts/test-labs.py writes a ci-failrec/1 record per check, solution, setup and deploy outcome (Gitea #2992),
through infra/ci-obs/failrec/failrec.py when that library is there, and runs exactly as before when it isn't.
The writer is a stand-in here, with the contract's API (Run(runner, case_kind=), record(), close())."""
import importlib.util
import types

import pytest

from pyite import core

spec = importlib.util.spec_from_file_location("test_labs_script_2992", core.REPO / "scripts" / "test-labs.py")
tl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tl)

STAND_IN = '''
RUNS = []

class Run:
    def __init__(self, runner, case_kind=None):
        self.runner, self.case_kind, self.calls, self.closed = runner, case_kind, [], False
        RUNS.append(self)

    def record(self, outcome, **kw):
        self.calls.append((outcome, kw))

    def close(self):
        self.closed = True
'''

CHECKS = [{"name": "Task 1: R1 sees R2 as FULL", "node": "r1", "cmd": "vtysh -c 'show ip ospf neighbor'",
           "contains": "Full"},
          {"name": "Baseline: r1 reaches r2", "node": "r1", "cmd": "ping -c1 r2", "contains": " 0% packet loss"},
          {"name": "Task 2: area", "node": "r2", "cmd": "vtysh -c 'show ip ospf json'", "jq": ".area",
           "equals": "0.0.0.1"}]


def res(c, ok, detail="", output=""):
    return {"name": c["name"], "node": c["node"], "cmd": c["cmd"], "ok": ok, "detail": detail, "hint": "",
            "output": output, "duration_s": 0.5}


@pytest.fixture
def writer(tmp_path, monkeypatch):
    f = tmp_path / "failrec.py"
    f.write_text(STAND_IN)
    mod = tl.load_failrec(f)
    monkeypatch.setattr(tl, "load_failrec", lambda path=None: mod)
    monkeypatch.setattr(tl.core, "eval_check", tl.core.eval_check)   # open_failrec wraps it: undone after the test
    tl.open_failrec()
    yield mod.RUNS[-1]
    tl.close_failrec()


def fake_lab(monkeypatch, before, after, rc=0, failed=None, solved=True):
    passes = {"n": 0}

    def run_checks(lab, wait=0, check_waits=True):
        passes["n"] += 1
        return before if check_waits is False else after

    monkeypatch.setattr(tl.time, "sleep", lambda s: None)
    monkeypatch.setattr(tl.core, "run_checks", run_checks)
    monkeypatch.setattr(tl.core, "setup_failed", lambda lab: failed or {})
    monkeypatch.setattr(tl.core, "exposed", lambda lab: [])
    monkeypatch.setattr(tl, "set_images", lambda lab: None)

    def labctl(*a, **k):
        if a[0] == "start":
            tl.LAST_OUTPUT[0] = "Error: containerlab deploy failed\nno such image frr:10.4\n" if rc else ""
            return rc
        return 0 if solved else 1
    monkeypatch.setattr(tl, "labctl", labctl)
    monkeypatch.setattr(tl, "LIVE", False)
    return types.SimpleNamespace(id="ospf-basics", data={"checks": CHECKS})


def test_missing_or_broken_library_means_no_records(tmp_path, monkeypatch):
    assert tl.load_failrec(tmp_path / "nope.py") is None
    bad = tmp_path / "failrec.py"
    bad.write_text("raise ImportError('half built')\n")
    assert tl.load_failrec(bad) is None
    monkeypatch.setattr(tl, "load_failrec", lambda path=None: None)
    tl.open_failrec()
    assert tl.FAILREC is None
    tl.fr_record("fail", types.SimpleNamespace(id="x"), "s", "n")   # a no-op, no error


def test_run_opens_as_test_labs_and_closes(writer):
    assert (writer.runner, writer.case_kind) == ("test-labs", "lab")
    assert getattr(tl.core.eval_check, "failrec_timed", False)
    tl.close_failrec()
    assert writer.closed and tl.FAILREC is None


def test_records_for_before_and_after(writer, monkeypatch, capsys):
    before = [res(CHECKS[0], False, "expected output to contain 'Full'", "Neighbor ID  State\n2.2.2.2 Init"),
              res(CHECKS[1], True), res(CHECKS[2], False, "jq .area = '0.0.0.0', expected '0.0.0.1'")]
    after = [res(CHECKS[0], True), res(CHECKS[1], True),
             res(CHECKS[2], False, "jq .area = '0.0.0.0', expected '0.0.0.1'", '{"area": "0.0.0.0"}')]
    line = tl._test_one("ospf-basics", fake_lab(monkeypatch, before, after), None, 0)
    out = capsys.readouterr().out
    assert line.startswith("BAD  ospf-basics  before=fails after=FAIL(1)")
    assert "  FAIL  [r2] Task 2: area" in out   # the printed output is unchanged

    calls = {kw["step"]: (o, kw) for o, kw in writer.calls}
    assert all(kw["case"] == "ospf-basics" for _, kw in writer.calls)
    # before the solution a failing task check is the test passing; the baseline passing is too (#3002: raw)
    o, kw = calls["before / Task 1: R1 sees R2 as FULL"]
    assert (o, kw["phase"], kw["raw"]) == ("pass", "before", "fail")
    o, kw = calls["before / Baseline: r1 reaches r2"]
    assert (o, kw["phase"], kw["raw"]) == ("pass", "before", "pass")
    o, kw = calls["after / Task 1: R1 sees R2 as FULL"]
    assert o == "pass" and kw["name"] == "Task 1: R1 sees R2 as FULL" and kw["duration_s"] == 0.5
    assert kw["phase"] == "after" and "raw" not in kw   # outcome is the raw result there
    assert kw["command"] == "vtysh -c 'show ip ospf neighbor'"
    o, kw = calls["after / Task 2: area"]
    assert o == "fail" and kw["phase"] == "after" and "raw" not in kw
    assert kw["command"] == "vtysh -c 'show ip ospf json'"
    assert (kw["expected"], kw["actual"]) == ("0.0.0.1", "0.0.0.0")
    assert kw["message"] == "jq .area = '0.0.0.0', expected '0.0.0.1'"
    assert kw["stdout"] == '{"area": "0.0.0.0"}' and kw["duration_s"] == 0.5


def test_contains_check_fail_carries_matcher_and_output(writer, monkeypatch):
    before = [res(CHECKS[0], False, "x"), res(CHECKS[1], True), res(CHECKS[2], False, "y")]
    after = [res(CHECKS[0], False, "expected output to contain 'Full'", "2.2.2.2 Init"),
             res(CHECKS[1], True), res(CHECKS[2], True)]
    tl._test_one("ospf-basics", fake_lab(monkeypatch, before, after), None, 0)
    o, kw = next((o, kw) for o, kw in writer.calls if kw["step"] == "after / Task 1: R1 sees R2 as FULL")
    assert o == "fail"
    assert kw["expected"] == "output contains 'Full'"
    assert kw["actual"] == kw["message"] == "expected output to contain 'Full'"
    assert kw["stdout"] == "2.2.2.2 Init"


def test_passed_before_is_a_fail(writer, monkeypatch, capsys):
    monkeypatch.setattr(tl, "EARLY_WAIT", 0)
    before = [res(CHECKS[0], True, output="2.2.2.2 Full"), res(CHECKS[1], True), res(CHECKS[2], False, "y")]
    after = [res(c, True) for c in CHECKS]
    line = tl._test_one("ospf-basics", fake_lab(monkeypatch, before, after), None, 0)
    assert "PASSED-BEFORE  [r1] Task 1: R1 sees R2 as FULL" in capsys.readouterr().out
    assert "1-passed-early" in line
    o, kw = next((o, kw) for o, kw in writer.calls if kw["step"] == "before / Task 1: R1 sees R2 as FULL")
    assert o == "fail" and kw["message"].startswith("passed before the solution")
    assert (kw["phase"], kw["raw"]) == ("before", "pass")   # the verdict fails because the check passed
    assert kw["stdout"] == "2.2.2.2 Full"


def test_deploy_fail_is_an_error_with_the_tail(writer, monkeypatch):
    line = tl._test_one("ospf-basics", fake_lab(monkeypatch, [], [], rc=1), 3, 0)
    assert line == "DEPLOY-FAIL ospf-basics"
    assert len(writer.calls) == 1
    o, kw = writer.calls[0]
    assert o == "error" and kw["step"] == "deploy" and kw["name"] == "labctl start"
    assert kw["phase"] == "deploy" and "raw" not in kw
    assert kw["command"] == "labctl start --keep ospf-basics --at 3"
    assert kw["actual"] == "exited 1" and kw["message"] == "labctl start exited 1"
    assert "no such image frr:10.4" in kw["stderr"]


def test_setup_fail_is_an_error_per_node(writer, monkeypatch, tmp_path):
    (tmp_path / core.SETUP_FILE).write_text("{}")
    failed = {"r2": {"command": "/setup/r2.sh", "rc": 2, "tail": ["ip: RTNETLINK answers: File exists"]}}
    lab = fake_lab(monkeypatch, [], [], rc=3, failed=failed)
    lab.run_dir = tmp_path
    line = tl._test_one("ospf-basics", lab, None, 0)
    assert line.startswith("BAD  ospf-basics  setup failed on r2 (exit 2)")
    assert len(writer.calls) == 1
    o, kw = writer.calls[0]
    assert o == "error" and kw["step"] == "setup / r2" and kw["command"] == "/setup/r2.sh"
    assert kw["phase"] == "setup" and "raw" not in kw
    assert kw["actual"] == "exited 2" and kw["stderr"] == "ip: RTNETLINK answers: File exists"
    assert kw["artifacts"] == [{"kind": "log", "path": str(tmp_path / core.SETUP_FILE)}]


def test_failed_solution_is_recorded(writer, monkeypatch):
    before = [res(CHECKS[0], False, "x"), res(CHECKS[1], True), res(CHECKS[2], False, "y")]
    after = [res(c, True) for c in CHECKS]
    line = tl._test_one("ospf-basics", fake_lab(monkeypatch, before, after, solved=False), None, 0)
    assert "solve=FAIL" in line
    assert ("fail", "solve") in [(o, kw["step"]) for o, kw in writer.calls]


def test_live_cards(writer):
    lab = types.SimpleNamespace(id="ospf-basics")
    tl.fr_live(lab, [{"ok": True, "title": "Hello on r1-r2", "link": "r1-r2", "detail": "3 matching of 9 packets"},
                     {"ok": False, "title": "LSU flood", "link": "r2-r3", "detail": "0 matching of 4 packets",
                      "filter": "proto ospf", "match": "ospf.msg == 4", "tests": ["flap"], "notes": ["x exited 1"]}])
    (o1, k1), (o2, k2) = writer.calls
    assert o1 == "pass" and k1["step"] == "live / Hello on r1-r2"
    assert k1["phase"] == k2["phase"] == "live" and "raw" not in k1 and "raw" not in k2
    assert o2 == "fail" and k2["actual"] == "0 matching of 4 packets"
    assert "proto ospf" in k2["expected"] and k2["stdout"] == "traffic: flap\nx exited 1"


def test_writer_errors_never_fail_the_test(writer, monkeypatch):
    def boom(*a, **k):
        raise OSError("disk full")
    monkeypatch.setattr(writer, "record", boom)
    tl.fr_checks("after", types.SimpleNamespace(id="x"), CHECKS[:1], [res(CHECKS[0], False, "d")])


def test_timed_eval_check_adds_duration():
    f = tl.timed(lambda lab, c: {"ok": True})
    assert "duration_s" in f(None, {})


def test_informational_lab_records_baseline_phase(writer):
    tl.fr_checks("baseline", types.SimpleNamespace(id="big"), CHECKS[1:2], [res(CHECKS[1], False, "loss")])
    (o, kw), = writer.calls
    assert (o, kw["phase"]) == ("fail", "baseline") and "raw" not in kw


def test_a_baseline_still_failing_before_the_solution_is_a_skip(writer):
    """#3036: BASELINE-FAILING (still converging before the solution) is not the verdict; the after phase judges the
    same check. A task check failing before the solution stays a pass, one passing there a fail."""
    lab = types.SimpleNamespace(id="gw-edge-lb-address")
    tl.fr_checks("before", lab, CHECKS, [res(CHECKS[0], False, "x"), res(CHECKS[1], False, "loss"),
                                        res(CHECKS[2], True)], before=True)
    got = [(o, kw["name"], kw["raw"]) for o, kw in writer.calls]
    assert got == [("pass", CHECKS[0]["name"], "fail"), ("skip", CHECKS[1]["name"], "fail"),
                   ("fail", CHECKS[2]["name"], "pass")]
    assert writer.calls[1][1]["phase"] == "before" and "after phase" in writer.calls[1][1]["message"]
    writer.calls.clear()
    tl.fr_checks("after", lab, CHECKS[1:2], [res(CHECKS[1], False, "loss")])      # after the solution it counts
    assert [o for o, _ in writer.calls] == ["fail"]
