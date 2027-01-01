"""The status host's overview fetch (infra/ci-obs/agent/overview-fetch.py): it keeps the last good file when the
exporter is down, never writes an empty one, and flags headline numbers that differ from Prometheus."""
import importlib.util
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("ci_obs_overview_fetch", ROOT / "infra" / "ci-obs" / "agent" / "overview-fetch.py")
fetch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fetch)

DOC = {"updated": "2026-12-27T00:00:00Z", "main": {"commit": "abc123"}, "queue": {"counts": {"landing": 2}, "waiting": ["a"]},
       "nodes": [{"node": "mac", "cpu_pct": 12.5, "mem_pct": 40}], "yoga_vm": {"cpu_pct": 3, "mem_pct": 50}}


def run(monkeypatch, out, textfile, get):
    monkeypatch.setattr(fetch, "get", get)
    monkeypatch.setattr(sys, "argv", ["overview-fetch", "--out", str(out), "--textfile", str(textfile)])
    fetch.main()


def down(*a, **k):
    raise OSError("connection refused")


def test_a_failed_fetch_keeps_the_last_file_marks_it_stale_and_keeps_its_age(monkeypatch, tmp_path):
    out = tmp_path / "overview.json"; out.write_text(json.dumps(DOC)); os.utime(out, (1000, 1000))
    run(monkeypatch, out, tmp_path, down)
    d = json.loads(out.read_text())
    assert d["main"] == DOC["main"] and d["updated"] == DOC["updated"]
    assert d["stale"]["since"] and "connection refused" in d["stale"]["why"]
    assert os.path.getmtime(out) == 1000
    assert "pyite_overview_fetch_ok 0" in (tmp_path / "overview.prom").read_text()


def test_a_failed_fetch_with_no_file_yet_writes_none(monkeypatch, tmp_path):
    out = tmp_path / "overview.json"
    run(monkeypatch, out, tmp_path, down)
    assert not out.exists()


def test_a_reply_that_is_not_an_overview_is_not_written(monkeypatch, tmp_path):
    out = tmp_path / "overview.json"; out.write_text(json.dumps(DOC))
    run(monkeypatch, out, tmp_path, lambda *a, **k: b"{}")
    assert json.loads(out.read_text())["main"] == DOC["main"]


def prom_with(values, built):
    def prom(base, q):
        if q.startswith("pyite_overview_built"): return [{"metric": {}, "value": [0, str(built)]}]
        if q.startswith("pyite_board_main"): return [{"metric": {"commit": values["commit"]}, "value": [0, "0"]}]
        if q.startswith("pyite_board_queue"):
            return [{"metric": {"what": "count_landing"}, "value": [0, str(values["landing"])]},
                    {"metric": {"what": "waiting_n"}, "value": [0, "1"]}]
        return [{"metric": {"node": "mac", "what": "cpu_pct"}, "value": [0, "12.5"]},
                {"metric": {"node": "mac", "what": "mem_pct"}, "value": [0, "40"]},
                {"metric": {"node": "yoga", "what": "cpu_pct"}, "value": [0, "3"]},
                {"metric": {"node": "yoga", "what": "mem_pct"}, "value": [0, "50"]}]
    return prom


def recent(built):
    return [[built, [[list(k), v] for k, v in fetch.headline(DOC).items()]]]


def test_the_same_pass_in_prometheus_agrees(monkeypatch):
    monkeypatch.setattr(fetch, "prom", prom_with({"commit": "abc123", "landing": 2}, 100.0))
    assert fetch.check(recent(100.0), "") == (True, [])


def test_a_different_queue_count_or_commit_is_a_mismatch(monkeypatch):
    monkeypatch.setattr(fetch, "prom", prom_with({"commit": "def456", "landing": 3}, 100.0))
    compared, bad = fetch.check(recent(100.0), "")
    assert compared and len(bad) == 2 and any("main_commit" in b for b in bad) and any("count_landing" in b for b in bad)


def test_a_pass_the_fetch_never_saw_is_not_compared(monkeypatch):
    monkeypatch.setattr(fetch, "prom", prom_with({"commit": "def456", "landing": 3}, 200.0))
    assert fetch.check(recent(100.0), "") == (False, [])
