"""The CI observability exporter's tooling-health series (#2946): failure signatures and ps elapsed times."""
import importlib.util
import json
import time
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "tooling", Path(__file__).resolve().parents[2] / "infra/ci-obs/exporter/tooling.py")
tooling = importlib.util.module_from_spec(spec); spec.loader.exec_module(tooling)


def test_a_browser_test_failure_gives_its_failed_parts_with_digits_folded():
    why = "browser test (labs: a,b): ui-chromium;ui-webkit timeout;verify-webkit shard 1/1 timeout\nlog: x"
    assert tooling.signatures("browser test", why) == {"ui-chromium", "ui-webkit timeout", "verify-webkit shard N/N timeout"}


def test_the_same_part_from_two_kinds_of_run_matches():
    assert tooling.signatures("browser test", "browser test (ui): ui-webkit timeout") == \
        tooling.signatures("browser test", "browser test (sweep): ui-webkit timeout")


def test_a_lab_test_failure_gives_each_failed_lab():
    why = "lab test: 23 pass, 2 fail: hardening-selinux-guest (mac/ms5tg, BAD), big-the-internet (win/ws0lv, BAD)"
    assert tooling.signatures("lab test", why) == {"lab hardening-selinux-guest", "lab big-the-internet"}


def test_branch_specific_failures_have_no_signature():
    assert tooling.signatures("rebase", "rebase onto 7e9bfa06 failed") == set()


def test_ps_elapsed_times():
    assert [tooling.etime(s) for s in ("01:38", "02:03:04", "1-00:00:05")] == [98, 7384, 86405]


def test_the_outbox_gives_its_size_and_oldest_note_age(tmp_path, monkeypatch):
    now = time.time()
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {}, "outbox": [
        {"id": 1, "to": "x", "text": "a", "at": int(now - 2400)}, {"id": 2, "to": "x", "text": "b", "at": int(now - 60)}]}))
    t = tooling.Tooling({"CI_DIR": str(tmp_path)}, tmp_path)
    monkeypatch.setattr(t, "screen_locked", lambda: 0); monkeypatch.setattr(t, "procs", lambda: [])
    g = {n: v for (n, _), v in t.collect().items()}
    assert g["ci_pipeline_outbox_messages"] == 2
    assert 2395 <= g["ci_pipeline_outbox_oldest_seconds"] <= 2410
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {}, "outbox": []}))
    t.at = 0
    g = {n: v for (n, _), v in t.collect().items()}
    assert g["ci_pipeline_outbox_messages"] == 0 and g["ci_pipeline_outbox_oldest_seconds"] == 0


def test_queue_ahead_is_zero_for_a_machine_no_gate_run_can_go_to(tmp_path, monkeypatch):
    (tmp_path / "nodes").mkdir()
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {
        "b1": {"state": "ready", "browser": {"state": "wait", "mode": "full"}}}}))
    t = tooling.Tooling({"CI_DIR": str(tmp_path)}, tmp_path)
    monkeypatch.setattr(t, "screen_locked", lambda: 0); monkeypatch.setattr(t, "procs", lambda: [])
    ahead = lambda: {dict(k)["lock"]: v for (n, k), v in t.collect().items() if n == "ci_lock_queue_ahead_seconds"}
    a = ahead()
    assert a["browser-yoga"] > 0 and a["browser"] > 0
    (tmp_path / "nodes" / "browser-yoga.off").write_text("")
    (tmp_path / "nodes" / "mac2.drain").write_text("")
    t.at = 0; a = ahead()
    assert a["browser-yoga"] == 0 and a["browser-mac2"] == 0 and a["browser"] > 0


def test_host_cpu_goes_to_the_category_of_what_started_it():
    cats = tooling.Tooling.comp(tooling.CPU_CATEGORIES)
    rows = [
        (100, 1, 1.0, "/Applications/Claude.app/claude.app/Contents/MacOS/claude --args-from-env"),
        (200, 100, 0.5, "bash pyite-agents/ci/prehandover.sh wt"),
        (201, 200, 80.0, "Python -X faulthandler -m pytest labctl/tests"),
        (300, 1, 0.2, "act_runner daemon"),
        (301, 300, 0.1, "bash pyite-runner/work/abc/hostexecutor/vm/up.sh"),
        (302, 301, 40.0, "Python -m pytest labctl/tests"),
        (400, 100, 0.3, "bash ci/browser-run.sh b1"),
        (401, 400, 60.0, "ms-playwright/chromium_headless_shell-1255/chrome-headless-shell --type=renderer"),
        (500, 1, 100.0, "/System/Library/Frameworks/CoreServices.framework/Support/fseventsd"),
        (600, 100, 30.0, "/Library/Developer/CommandLineTools/usr/bin/git -C pyite log"),
        (700, 1, 20.0, "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer -daemon"),
        (800, 1, 37.5, "/System/Library/Frameworks/Virtualization.framework/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/x"),
    ]
    out = tooling.Tooling.cpu_by_category(rows, cats)
    assert out["prehandover"] == [80.5, 2]
    assert out["gitea-runner"] == [40.3, 3]          # its pytest is the runner's, not prehandover's
    assert out["browser-gates"] == [60.3, 2]
    assert out["git-fs"] == [130.0, 2]               # git under a Claude session is still git
    assert out["claude"] == [1.0, 1]
    assert out["vms"] == [37.5, 1]
    assert out["other"] == [20.0, 1]
    assert set(out) == {c[0] for c in tooling.CPU_CATEGORIES} | {"other"}


def test_host_cpu_categories_from_the_env_file(tmp_path):
    t = tooling.Tooling({"CI_DIR": str(tmp_path), "HOST_CPU_CATEGORIES": '[["builds", "make", true]]'}, tmp_path)
    assert [c[0] for c in t.cats] == ["builds"]
    t = tooling.Tooling({"CI_DIR": str(tmp_path), "HOST_CPU_CATEGORIES": "not json"}, tmp_path)
    assert [c[0] for c in t.cats] == [c[0] for c in tooling.CPU_CATEGORIES]


def test_an_agents_own_scripts_count_as_claude():
    cats = tooling.Tooling.comp(tooling.CPU_CATEGORIES)
    rows = [(100, 1, 1.0, "/x/claude.app/Contents/MacOS/claude --args-from-env"),
            (101, 100, 2.0, "/bin/zsh -c source snapshot.sh"),
            (102, 101, 70.0, "Python scratchpad/fixguides.py")]
    assert tooling.Tooling.cpu_by_category(rows, cats)["claude"] == [73.0, 3]


def test_tests_an_agent_runs_itself_are_adhoc_not_prehandover_or_gates():
    cats = tooling.Tooling.comp(tooling.CPU_CATEGORIES)
    rows = [(100, 1, 1.0, "/x/claude.app/Contents/MacOS/claude --args-from-env"),
            (101, 100, 1.0, "/bin/zsh -c source snapshot.sh"),
            (102, 101, 90.0, "Python -m pytest labctl/tests/test_x.py"),               # ad hoc
            (103, 101, 5.0, "node browser/tests/ui.mjs webkit"),                      # ad hoc, no lock
            (104, 103, 60.0, "ms-playwright/webkit-2395/WebKitWebContent"),
            (110, 101, 0.5, "bash ci/browser-lock.sh mac node browser/tests/ui.mjs"),  # lock-held: a gate
            (111, 110, 40.0, "node browser/tests/ui.mjs chromium"),
            (120, 101, 0.5, "bash pyite-agents/ci/prehandover.sh wt"),
            (121, 120, 70.0, "Python -m pytest labctl/tests"),
            (130, 1, 30.0, "Python -m pytest labctl/tests")]                           # no agent above: other
    out = tooling.Tooling.cpu_by_category(rows, cats)
    assert out["adhoc-tests"] == [155.0, 3]
    assert out["browser-gates"] == [40.5, 2]
    assert out["prehandover"] == [70.5, 2]
    assert out["claude"] == [2.0, 2]
    assert out["other"] == [30.0, 1]


def test_a_waiters_idle_time_counts_only_passes_with_the_lock_free(tmp_path, monkeypatch):
    (tmp_path / "nodes").mkdir()
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {}}))
    t = tooling.Tooling({"CI_DIR": str(tmp_path)}, tmp_path)
    monkeypatch.setattr(t, "screen_locked", lambda: 0)
    lock = f"{tmp_path}/nodes/browser-mac2.lock"
    waiter = (500, 1, 100, f"/usr/bin/python3 -c lock {lock}")
    holder = [(600, 1, 50, f"/usr/bin/python3 -c lock {lock}"), (601, 600, 40, "node ui.mjs")]
    clock = [1000.0]
    monkeypatch.setattr(tooling.time, "time", lambda: clock[0])
    def idle(rows):
        monkeypatch.setattr(t, "procs", lambda: rows)
        clock[0] += 60
        return {dict(k)["lock"]: v for (n, k), v in t.collect().items()
                if n == "ci_lock_oldest_waiter_idle_seconds"}["browser-mac2"]
    assert idle([waiter] + holder) == 0       # first pass: nothing measured yet
    assert idle([waiter] + holder) == 0       # held: the queue working
    assert idle([waiter]) == 0                # free now, but it may have just been handed over
    assert idle([waiter]) == 60               # free at both ends of an interval
    assert idle([waiter]) == 120
    assert idle([waiter] + holder) == 120     # held again: no more idle
    assert idle([]) == 0                      # gone: forgotten
    # a trial behind many gate runs, the lock seen free for one pass at each hand-over: never idle
    for _ in range(40):
        assert idle([waiter] + holder) == 0
        assert idle([waiter]) == 0


def test_open_files_are_read_from_sysctl(monkeypatch):
    class R:
        def __init__(self, out, rc=0): self.stdout, self.returncode = out, rc
    calls = []
    monkeypatch.setattr(tooling.subprocess, "run", lambda a, **k: calls.append(a) or R("114469\n276480\n"))
    assert tooling.Tooling.open_files() == (114469, 276480)
    assert calls[0][-2:] == ["kern.num_files", "kern.maxfiles"]
    monkeypatch.setattr(tooling.subprocess, "run", lambda a, **k: R("", 1))    # no such counters: no series
    assert tooling.Tooling.open_files() is None


def test_open_files_give_two_series_for_the_mac(tmp_path, monkeypatch):
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {}}))
    t = tooling.Tooling({"CI_DIR": str(tmp_path)}, tmp_path)
    monkeypatch.setattr(t, "screen_locked", lambda: 0); monkeypatch.setattr(t, "procs", lambda: [])
    monkeypatch.setattr(t, "open_files", lambda: (207360, 276480))
    monkeypatch.setattr(t, "cpu_rows", lambda: [])
    g = t.collect()
    assert g[("ci_host_open_files", (("host", "mac"), ("project", "pyite")))] == 207360
    assert g[("ci_host_open_files_max", (("host", "mac"), ("project", "pyite")))] == 276480
    t.at = 0; monkeypatch.setattr(t, "open_files", lambda: None)
    assert not [k for k in t.collect() if k[0].startswith("ci_host_open_files")]


def test_the_five_processes_with_most_open_files_and_the_launch_count(tmp_path, monkeypatch):
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {}}))
    t = tooling.Tooling({"CI_DIR": str(tmp_path)}, tmp_path)
    monkeypatch.setattr(t, "screen_locked", lambda: 0); monkeypatch.setattr(t, "procs", lambda: [])
    monkeypatch.setattr(t, "cpu_rows", lambda: []); monkeypatch.setattr(t, "open_files", lambda: None)
    rows = [(6862, 43634, "com.apple.Virtualization.VirtualMachine.with.a.long.name"), (543, 34093, "language_server"),
            (226, 33777, "UserEventAgent"), (160, 33817, "Claude"), (116, 43592, "limactl"), (9, 1, "launchd")]
    monkeypatch.setattr(t, "proc_fds", lambda: ([r[1] for r in rows] + [2, 3], rows))
    probes = iter([1000, 1121])
    monkeypatch.setattr(t, "probe_pid", lambda: next(probes))
    g = t.collect()
    top = {(dict(k)["process"], dict(k)["pid"]): v for (n, k), v in g.items() if n == "ci_host_process_open_files"}
    assert len(top) == 5 and ("launchd", "1") not in top
    assert top[("com.apple.Virtualization.VirtualMachine.", "43634")] == 6862          # names cut at 40
    assert g[("ci_host_processes", (("host", "mac"), ("project", "pyite")))] == 8
    assert g[("ci_host_process_launches_total", (("host", "mac"), ("project", "pyite")))] == 0   # first probe: a base
    t.at = 0; g = t.collect()
    assert g[("ci_host_process_launches_total", (("host", "mac"), ("project", "pyite")))] == 120  # 1001..1120


def test_launches_between_two_probes_wrap_at_the_top_pid():
    assert tooling.Tooling.launches_between(1000, 1121) == 120
    assert tooling.Tooling.launches_between(99998, 3) == 4          # 99999, 1, 2 and one for pid 0, never used: a wrap reads a little high
    assert tooling.Tooling.launches_between(7, 8) == 0


def test_memory_pressure_is_read_from_sysctl(monkeypatch):
    class R:
        def __init__(self, out, rc=0): self.stdout, self.returncode = out, rc
    calls = []
    monkeypatch.setattr(tooling.subprocess, "run", lambda a, **k: calls.append(a) or R("2\n9\n"))
    assert tooling.Tooling.memory_pressure() == (2, 9)
    assert calls[0][-2:] == ["kern.memorystatus_vm_pressure_level", "kern.memorystatus_level"]
    monkeypatch.setattr(tooling.subprocess, "run", lambda a, **k: R("", 1))
    assert tooling.Tooling.memory_pressure() is None


def test_memory_pressure_gives_two_series_for_the_mac(tmp_path, monkeypatch):
    (tmp_path / "pipeline.json").write_text(json.dumps({"branches": {}}))
    t = tooling.Tooling({"CI_DIR": str(tmp_path)}, tmp_path)
    for name, v in (("screen_locked", 0), ("procs", []), ("cpu_rows", []), ("open_files", None), ("proc_fds", None),
                    ("probe_pid", 0)):
        monkeypatch.setattr(t, name, lambda v=v: v)
    monkeypatch.setattr(t, "memory_pressure", lambda: (4, 6))
    g = t.collect()
    assert g[("ci_host_memory_pressure_level", (("host", "mac"), ("project", "pyite")))] == 4
    assert g[("ci_host_memory_available_percent", (("host", "mac"), ("project", "pyite")))] == 6
