"""Learner lab time (progress.py): running intervals reconciled against the labs really up, and
active-time heartbeats; the dashboard's totals and the routes over HTTP. No lab runs."""
import pytest

from pyite import core, progress
from test_progress_dashboard import T, _labs


@pytest.fixture
def prog(tmp_path, monkeypatch):
    monkeypatch.setattr(progress, "FILE", tmp_path / "profiles.json")
    monkeypatch.setattr(core, "progress_id", lambda lab_id: lab_id.removesuffix("-frr"))
    monkeypatch.setattr(core, "module_progress_key", lambda m: m)   # fake modules: keys stay as they are
    monkeypatch.setattr(core, "find_module", lambda m: None)
    progress.BEATS.clear()
    return progress


def test_running_time_start_stop(prog):
    pid = prog.create("Fluffhead")["id"]
    prog.run_started(pid, "ospf-a", "ospf-a", now=T(8, 10))
    for m in range(1, 30):                       # the server's keeper looks every minute
        prog.reconcile({"ospf-a"}, now=T(8, 10, m))
    prog.run_stopped("ospf-a", now=T(8, 10, 30, 0))
    r = prog.get(pid)["labs"]["ospf-a"]
    assert r["run_s"] == 30 * 60 and r["days"]["2026-12-08"] == [1800, 0]
    assert not prog._load()["profiles"][pid].get("open")
    # a stop with nothing open changes nothing
    prog.run_stopped("ospf-a", now=T(8, 11))
    assert prog.get(pid)["labs"]["ospf-a"]["run_s"] == 1800


def test_stopped_outside_the_ui_ends_at_last_seen(prog):
    pid = prog.create("Fluffhead")["id"]
    prog.run_started(pid, "ospf-a", "ospf-a", now=T(8, 10))
    prog.reconcile({"ospf-a"}, now=T(8, 10, 5))
    prog.reconcile(set(), now=T(8, 18))         # labctl stop or a VM restart: gone, nothing more counted
    assert prog.get(pid)["labs"]["ospf-a"]["run_s"] == 300
    assert not prog.has_open()


def test_server_down_gap_counts_nothing(prog):
    pid = prog.create("Fluffhead")["id"]
    prog.run_started(pid, "ospf-a", "ospf-a", now=T(8, 10))
    prog.reconcile({"ospf-a"}, now=T(8, 13))     # 3 h with no observation: unknown, not counted
    prog.beat(pid, "ospf-a", 30, now=T(8, 13, 5))
    prog.reconcile({"ospf-a"}, now=T(8, 13, 10))
    assert prog.get(pid)["labs"]["ospf-a"]["run_s"] == 600


def test_idle_learner_stops_running_time(prog):
    """A lab left running: 30 minutes after the learner's last activity it stops counting, and it counts
    again from when they're back (not the idle time before)."""
    pid = prog.create("Fluffhead")["id"]
    t = T(8, 0)
    prog.run_started(pid, "ospf-a", "ospf-a", now=t)
    for _ in range(12):                          # 2 h, seen every 10 minutes, no activity
        t += 600
        prog.reconcile({"ospf-a"}, now=t)
    assert prog.get(pid)["labs"]["ospf-a"]["run_s"] == progress.IDLE
    prog.beat(pid, "ospf-b", 20, now=t + 60)     # back, on any lab page
    prog.reconcile({"ospf-a"}, now=t + 600)
    r = prog.get(pid)["labs"]["ospf-a"]
    assert r["run_s"] == progress.IDLE + 600
    assert sum(b[0] for b in r["days"].values()) == r["run_s"]
    prog.beat(pid, "ospf-b", 0, now=t + 900)     # a heartbeat with no active time isn't activity
    for k in range(2, 7):                        # up to an hour later: counts until 30 min after t + 60
        prog.reconcile({"ospf-a"}, now=t + k * 600)
    assert prog.get(pid)["labs"]["ospf-a"]["run_s"] == progress.IDLE + 600 + (60 + 1800 - 600)


def test_idle_is_per_learner(prog):
    pid, other = prog.create("Fluffhead")["id"], prog.create("Sam")["id"]
    prog.run_started(pid, "ospf-a", "ospf-a", now=T(8, 9))
    prog.run_started(other, "ospf-b", "ospf-b", now=T(8, 9))
    t = T(8, 9)
    for _ in range(9):                           # 90 minutes; only Sam keeps using a lab
        t += 600
        prog.beat(other, "ospf-b", 30, now=t - 1)
        prog.reconcile({"ospf-a", "ospf-b"}, now=t)
    assert prog.get(pid)["labs"]["ospf-a"]["run_s"] == progress.IDLE
    assert prog.get(other)["labs"]["ospf-b"]["run_s"] == 90 * 60


def test_next_series_step_ends_the_previous(prog):
    pid = prog.create("Fluffhead")["id"]
    other = prog.create("Sam")["id"]
    prog.run_started(pid, "ser-01", "ser", now=T(8, 10))
    prog.run_started(other, "ser-02", "ser", now=T(8, 10, 10))   # same topology: the first run ends
    labs = prog.get(pid)["labs"]
    assert labs["ser-01"]["run_s"] == 600
    opened = {k: v for p in prog._load()["profiles"].values() for k, v in (p.get("open") or {}).items()}
    assert list(opened) == ["ser-02"]


def test_active_time_heartbeats(prog):
    pid = prog.create("Fluffhead")["id"]
    t = T(8, 9)
    prog.beat(pid, "ospf-a", 30, tz=60, now=t)
    prog.beat(pid, "ospf-a", 30, now=t + 30)
    prog.beat(pid, "ospf-b", 30, now=t + 31)     # another tab at the same time: clamped to wall time
    prog.beat(pid, "ospf-a", 9999, now=t + 3600)  # clamped to BEAT_MAX
    labs = prog.get(pid)["labs"]
    assert labs["ospf-a"]["active_s"] == 30 + 30 + progress.BEAT_MAX
    assert labs["ospf-b"]["active_s"] == 2
    with pytest.raises(core.LabError):
        prog.beat(pid, "ospf-a", "x", now=t + 4000)


def test_days_use_the_learner_offset_and_are_bounded(prog):
    pid = prog.create("Fluffhead")["id"]
    prog.beat(pid, "ospf-a", 10, tz=-300, now=T(8, 2))   # 02:00 UTC is still Dec 7 at UTC-5
    assert list(prog.get(pid)["labs"]["ospf-a"]["days"]) == ["2026-12-07"]
    for day in range(9, 31):
        prog.beat(pid, "ospf-a", 10, now=T(day, 12))
    days = prog.get(pid)["labs"]["ospf-a"]["days"]
    assert len(days) == progress.DAYS_KEPT and max(days) == "2026-12-30"
    assert prog.get(pid)["labs"]["ospf-a"]["active_s"] == 230


def test_dashboard_time_and_week(prog):
    pid = prog.create("Fluffhead")["id"]
    prog.beat(pid, "ospf-a", 60, tz=0, now=T(4))       # Friday of last week
    prog.beat(pid, "ospf-a", 60, now=T(8))             # Tuesday
    prog.run_started(pid, "ospf-b", "ospf-b", now=T(7, 10))
    prog.run_stopped("ospf-b", now=T(7, 10, 10))
    d = prog.dashboard(pid, _labs(), "mixed", now=T(8, 15))
    assert d["week_start"] == "2026-12-07"
    assert d["time"] == {"run": 600, "active": 120, "week_run": 600, "week_active": 60}
    assert d["modules"]["06-ospf"]["time"]["active"] == 120


def test_routes_beat_and_dashboard_over_http(prog, monkeypatch):
    """The real Handler: a heartbeat POST (its body read once) and the dashboard GET."""
    import json
    import threading
    import urllib.request
    from http.server import ThreadingHTTPServer

    from pyite import ui_server
    monkeypatch.setattr(core, "running_labs", lambda every_session=False: set())
    monkeypatch.setattr(core, "kinds_off", lambda: set())
    pid = prog.create("Fluffhead")["id"]
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), ui_server.Handler)
    httpd.daemon_threads = True
    threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
    base = f"http://127.0.0.1:{httpd.server_address[1]}/api/profiles/{pid}"
    try:
        req = urllib.request.Request(f"{base}/labs/shell-first-steps-commands", method="POST", headers={"Content-Type": "application/json"},
                                     data=json.dumps({"action": "beat", "secs": 25, "tz": 60}).encode())
        assert json.load(urllib.request.urlopen(req, timeout=5)) == {"ok": True, "counted": 25.0}
        d = json.load(urllib.request.urlopen(f"{base}/dashboard", timeout=20))
        assert d["time"]["active"] == 25 and d["course"]["tasks"] > 0 and d["mode"] == "mixed"
    finally:
        httpd.shutdown()
