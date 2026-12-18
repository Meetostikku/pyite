"""Q75: a check's own `wait:` retries it while it fails (FRR IS-IS routes take about 30 s), and
validate keeps the field to 0-90 seconds."""
import types

from pyite import core


def _lab(checks):
    return types.SimpleNamespace(data={"checks": checks})


def _fake(monkeypatch, passes_after):
    """eval_check passes check `name` from its n-th call on; time runs 3 s per sleep."""
    calls, clock = {}, [0.0]
    monkeypatch.setattr(core.time, "time", lambda: clock[0])
    monkeypatch.setattr(core.time, "sleep", lambda s: clock.__setitem__(0, clock[0] + s))

    def ev(lab, c):
        calls[c["name"]] = calls.get(c["name"], 0) + 1
        return {"name": c["name"], "ok": calls[c["name"]] >= passes_after[c["name"]]}
    monkeypatch.setattr(core, "eval_check", ev)
    return calls, clock


def test_no_wait_runs_each_check_once(monkeypatch):
    calls, _ = _fake(monkeypatch, {"a": 5})
    assert [r["ok"] for r in core.run_checks(_lab([{"name": "a"}]))] == [False]
    assert calls == {"a": 1}


def test_check_wait_retries_until_pass(monkeypatch):
    calls, clock = _fake(monkeypatch, {"slow": 4, "fast": 1})
    res = core.run_checks(_lab([{"name": "slow", "wait": 45}, {"name": "fast"}]))
    assert [r["ok"] for r in res] == [True, True]
    assert calls == {"slow": 4, "fast": 1}
    assert clock[0] == 9   # three 3 s retries, then it passed: no waiting out the whole 45 s


def test_check_wait_gives_up(monkeypatch):
    calls, clock = _fake(monkeypatch, {"never": 999, "plain": 999})
    res = core.run_checks(_lab([{"name": "never", "wait": 10}, {"name": "plain"}]))
    assert [r["ok"] for r in res] == [False, False]
    assert calls["never"] == 5 and clock[0] == 12
    assert calls["plain"] == 5   # read again while the wait ran, but its failure stands


def test_quick_check_passes_while_a_slow_one_waits(monkeypatch):
    calls, clock = _fake(monkeypatch, {"adjacency": 3, "route": 10})
    res = core.run_checks(_lab([{"name": "adjacency"}, {"name": "route", "wait": 45}]))
    assert [r["ok"] for r in res] == [True, True]
    assert calls == {"adjacency": 3, "route": 10} and clock[0] == 27


def test_no_wait_left_stops_retrying(monkeypatch):
    calls, clock = _fake(monkeypatch, {"slow": 2, "broken": 999})
    res = core.run_checks(_lab([{"name": "slow", "wait": 45}, {"name": "broken"}]))
    assert [r["ok"] for r in res] == [True, False]
    assert calls == {"slow": 2, "broken": 2} and clock[0] == 3   # slow passed: broken's failure stands


def test_check_waits_off_for_fail_before(monkeypatch):
    calls, _ = _fake(monkeypatch, {"slow": 999})
    core.run_checks(_lab([{"name": "slow", "wait": 45}]), check_waits=False)
    assert calls == {"slow": 1}


def test_global_wait_still_applies(monkeypatch):
    calls, clock = _fake(monkeypatch, {"a": 3})
    assert core.run_checks(_lab([{"name": "a"}]), wait=60)[0]["ok"]
    assert clock[0] == 10   # --wait keeps its 5 s step


def test_validate_wait_range(tmp_path, monkeypatch):
    labs = tmp_path / "labs"
    (labs / "02-x" / "01-y").mkdir(parents=True)
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", tmp_path / "packs")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    (labs / "02-x" / "module.yaml").write_text("title: X\ntrack: x\n")
    base = "title: Y\nobjectives: [y]\ntopology:\n  nodes:\n    h1: {kind: host}\nchecks:\n" \
           "  - {name: c, node: h1, via: sh, cmd: 'true', contains: '', wait: %s}\n"
    for value, bad in (("45", False), ("0", False), ("90", False), ("91", True), ("-1", True), ("soon", True), ("true", True)):
        (labs / "02-x" / "01-y" / "lab.yaml").write_text(base % value)
        errs = [e for e in core.validate(core.find_lab("x-y")) if "wait is" in e]
        assert bool(errs) == bad, (value, errs)
