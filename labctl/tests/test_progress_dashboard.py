"""Learner progress: the home dashboard's maths (tasks, assisted share, lab mode) and recent events. No lab runs."""
import calendar

import pytest

from pyite import core, progress


@pytest.fixture
def prog(tmp_path, monkeypatch):
    monkeypatch.setattr(progress, "FILE", tmp_path / "profiles.json")
    monkeypatch.setattr(core, "progress_id", lambda lab_id: lab_id.removesuffix("-frr"))
    monkeypatch.setattr(core, "module_progress_key", lambda m: m)   # fake modules: keys stay as they are
    monkeypatch.setattr(core, "find_module", lambda m: None)
    return progress


def T(day, hh=12, mm=0, ss=0):
    """A UTC timestamp on a December 2026 day (Mon 7, Tue 8, ...)."""
    return calendar.timegm((2026, 12, day, hh, mm, ss))


def _labs():
    return [
        {"id": "ospf-a", "module": "06-ospf", "type": "lab", "tasks": 3, "needs_srl": True},
        {"id": "ospf-a-frr", "module": "06-ospf", "type": "lab", "tasks": 3, "variant_of": "ospf-a"},
        {"id": "ospf-b", "module": "06-ospf", "type": "lab", "tasks": 2},
        {"id": "ospf-read", "module": "06-ospf", "type": "reading", "tasks": 0},
        {"id": "big-x", "module": "19-big-labs", "type": "lab", "tasks": 0},
        {"id": "srl-only", "module": "06-ospf", "type": "lab", "tasks": 4, "needs_srl": True},
        {"id": "mine", "module": "90-my-labs", "type": "lab", "tasks": 1},
        {"id": "demo-1", "module": "00-start-here", "type": "lab", "tasks": 1},
    ]


def test_credit_rules():
    c = progress.credit
    assert c({}, 3, False) == (3, 0, 0)
    assert c({"tasks": [1]}, 3, False) == (3, 1, 0)
    assert c({"done": "checks", "tasks": [1, 2, 3]}, 3, False) == (3, 3, 0)
    assert c({"done": "manual"}, 3, False) == (3, 3, 0)
    # solution used: counts in full, the part not passed by own checks is assisted
    assert c({"seen": True}, 3, False) == (3, 0, 3)
    assert c({"seen": True, "tasks": [1]}, 3, False) == (3, 1, 2)
    assert c({"seen": True, "done": "manual"}, 3, False) == (3, 0, 3)
    assert c({"seen": True, "done": "checks", "tasks": [1, 2, 3]}, 3, False) == (3, 3, 0)
    # a lab without checks weighs 1 and needs a done mark; a reading lesson counts once marked read, not once opened (#341)
    assert c({"opened": 1}, 0, False) == (1, 0, 0)
    assert c({"done": "manual"}, 0, False) == (1, 1, 0)
    assert c({}, 0, True) == (1, 0, 0)
    assert c({"opened": 1}, 0, True) == (1, 0, 0)
    assert c({"done": "manual"}, 0, True) == (1, 1, 0)
    # tasks recorded beyond the lab's current count (a lab that lost a task) never exceed the weight
    assert c({"tasks": [1, 2, 3, 4]}, 3, False) == (3, 3, 0)


def test_course_labs_respects_mode():
    mixed = {l["id"] for l in progress.course_labs(_labs(), "mixed")}
    frr = {l["id"] for l in progress.course_labs(_labs(), "frr")}
    assert mixed == {"ospf-a", "ospf-b", "ospf-read", "big-x", "srl-only"}
    assert frr == {"ospf-a-frr", "ospf-b", "ospf-read", "big-x"}


def test_dashboard_percentages(prog):
    pid = prog.create("Fluffhead")["id"]
    d = prog._load()
    d["profiles"][pid]["labs"] = {
        "ospf-a": {"tasks": [1], "seen": True},             # 1 own + 2 assisted
        "ospf-b": {"tasks": [1, 2], "done": "checks"},      # 2 own
        "ospf-read": {"opened": 1, "done": "manual"},       # 1 own
    }
    prog._save(d)
    mixed = prog.dashboard(pid, _labs(), "mixed", now=T(8))
    m = mixed["modules"]["06-ospf"]
    assert (m["tasks"], m["own"], m["assisted"]) == (3 + 2 + 1 + 4, 4, 2)
    assert (m["pct"], m["light_pct"], m["skipped"]) == (60, 20, 0)
    assert (m["labs"], m["labs_done"], m["labs_assisted"]) == (4, 3, 1)
    c = mixed["course"]
    assert c["tasks"] == 11 and c["pct"] == int(100 * 6 / 11) and c["labs"] == 5 and c["labs_done"] == 3
    # FRR only: the FRR version shares its original's progress; the SR Linux-only lab is left out
    frr = prog.dashboard(pid, _labs(), "frr", now=T(8))
    assert frr["modules"]["06-ospf"]["tasks"] == 6 and frr["modules"]["06-ospf"]["pct"] == 100
    assert frr["course"]["pct"] == int(100 * 6 / 7)


def test_reading_lesson_opened_is_not_read(prog):
    """Opening a reading lesson doesn't count it; Mark as read does, like the Labs menu (#341)."""
    pid = prog.create("Fluffhead")["id"]
    prog.opened(pid, "ospf-read")
    m = prog.dashboard(pid, _labs(), "mixed", now=T(8))["modules"]["06-ospf"]
    assert (m["own"], m["labs_done"]) == (0, 0)
    prog.mark(pid, "ospf-read", True)
    m = prog.dashboard(pid, _labs(), "mixed", now=T(8))["modules"]["06-ospf"]
    assert (m["own"], m["labs_done"]) == (1, 1)


def test_skipped_module_counts_lighter(prog):
    """A module skipped by a passed check-in counts as done; what wasn't own work or assisted is "skipped"."""
    pid = prog.create("Fluffhead")["id"]
    d = prog._load()
    d["profiles"][pid]["labs"] = {"ospf-a": {"tasks": [1], "seen": True}, "ospf-b": {"done": "checks", "tasks": [1, 2]}}
    prog._save(d)
    prog.checkin(pid, {"module": "06-ospf", "score": 5, "of": 5, "passed": True})
    m = prog.dashboard(pid, _labs(), "mixed", now=T(8))["modules"]["06-ospf"]
    assert (m["tasks"], m["own"], m["assisted"], m["skipped"]) == (10, 3, 2, 5)
    assert (m["pct"], m["light_pct"], m["labs_done"], m["labs_skipped"]) == (100, 70, 4, 2)
    big = prog.dashboard(pid, _labs(), "mixed", now=T(8))["modules"]["19-big-labs"]
    assert big["pct"] == 0 and big["skipped"] == 0   # other modules are untouched
    prog.clear_checkin(pid, "06-ospf")                 # undo: back to the learner's own record
    assert prog.dashboard(pid, _labs(), "mixed", now=T(8))["modules"]["06-ospf"]["pct"] == 50


def test_pct_never_rounds_up_to_done():
    assert progress._pct(199, 200) == 99 and progress._pct(200, 200) == 100 and progress._pct(0, 0) == 0


def test_recent_events(prog, monkeypatch):
    pid = prog.create("Fluffhead")["id"]
    checks = [{"name": "Task 1: a"}, {"name": "Task 2: b"}]
    prog.checks_ran(pid, "ospf-b", checks, [{"name": "Task 1: a", "ok": True}, {"name": "Task 2: b", "ok": False}])
    prog.checks_ran(pid, "ospf-b", checks, [{"name": "Task 1: a", "ok": True}, {"name": "Task 2: b", "ok": True}])
    prog.checks_ran(pid, "ospf-b", checks, [{"name": "Task 1: a", "ok": True}, {"name": "Task 2: b", "ok": True}])
    prog.mark(pid, "ospf-a", True)
    prog.mark(pid, "ospf-a", True)               # already done: no second event
    prog.checkin(pid, {"module": "07-isis", "score": 4, "of": 5, "passed": True})
    ev = prog.dashboard(pid, _labs(), "mixed")["recent"]
    assert [(e["kind"], e.get("lab") or e.get("module")) for e in ev] == [
        ("checkin", "07-isis"), ("done", "ospf-a"), ("done", "ospf-b")]
    for _ in range(40):
        prog.mark(pid, "ospf-a", False)
        prog.mark(pid, "ospf-a", True)
    assert len(prog._load()["profiles"][pid]["recent"]) == progress.RECENT_MAX


def test_older_checkins_show_in_recent(prog):
    pid = prog.create("Fluffhead")["id"]
    d = prog._load()
    d["profiles"][pid]["modules"] = {"07-isis": {"checkin": {"score": 3, "of": 5, "passed": False, "at": T(7)}}}
    prog._save(d)
    ev = prog.dashboard(pid, _labs(), "mixed")["recent"]
    assert ev == [{"t": T(7), "kind": "checkin", "module": "07-isis", "score": 3, "of": 5, "passed": False}]


def test_ticket_checks_group_like_tasks():
    """Troubleshooting labs name their checks "Ticket N: …": two checks of one ticket are one task (#477)."""
    checks = [{"name": "Baseline: all up"}, {"name": "Ticket 1: pc1 gets an address"},
              {"name": "Ticket 2: pc2 reaches the server room"}, {"name": "Ticket 4: intranet from pc2"},
              {"name": "Ticket 4: intranet from pc1"}]
    assert progress.lab_tasks(checks) == [1, 2, 4]
    assert progress.task_of("ticket 3: lower case", 0) == 3
    assert progress.task_of("Tickets are fun", 7) == 1007


def test_recent_names_labs_kept_by_uid(prog):
    # progress keeps labs by uid (ADR-0017); the page needs the id it lists (#1499)
    pid = prog.create("Fluffhead")["id"]
    prog.mark(pid, "U1", True)                 # the fixture's progress_id leaves the key as given: a uid
    labs = [{"id": "ospf-a", "pkey": "U1", "module": "06-ospf", "type": "lab", "tasks": 1},
            {"id": "ospf-a-frr", "pkey": "U1", "variant_of": "U1", "module": "06-ospf", "type": "lab", "tasks": 1}]
    assert prog.dashboard(pid, labs, "mixed")["recent"][0]["lab"] == "ospf-a"
    assert prog.dashboard(pid, labs, "frr")["recent"][0]["lab"] == "ospf-a-frr"
