"""ci-obs exporter (infra/ci-obs/exporter/ci_exporter.py): one refresh with the slow sources stubbed (#3018).

PipelineStalled judges pipeline.json's age as of the refresh that read it:
pyite_ci_exporter_last_refresh_timestamp_seconds - pyite_ci_pipeline_last_save_timestamp_seconds. Both must come from
the same pass, and the mtime must be read fresh each pass, never carried over. Each part's duration is exported.
"""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "infra" / "ci-obs" / "exporter"))
import ci_exporter  # noqa: E402


def gauge(ex, name, **labels):
    return ex.gauges.get((name, tuple(sorted(labels.items()))))


def exporter(tmp_path, monkeypatch):
    ci = tmp_path / "ci"; ci.mkdir()
    (ci / "pipeline.json").write_text(json.dumps({"branches": {"b1": {"state": "added", "added": time.time()}}}))
    ex = ci_exporter.Exporter({"CI_DIR": str(ci)}, tmp_path / "state")
    (tmp_path / "state").mkdir(exist_ok=True)
    for part in ("history", "gitea", "logs", "video_traces"):
        monkeypatch.setattr(ex, part, lambda: None)
    monkeypatch.setattr(ex, "traces", lambda br: None)
    monkeypatch.setattr(ex.overview, "step", lambda: None)
    monkeypatch.setattr(ex.boards, "collect", lambda doc: {})
    monkeypatch.setattr(ex.tooling, "collect", lambda: {})
    monkeypatch.setattr(ex.failrec, "collect", lambda: {})
    return ex, ci / "pipeline.json"


def test_the_pipeline_age_comes_from_the_same_refresh(tmp_path, monkeypatch):
    ex, pj = exporter(tmp_path, monkeypatch)
    old = time.time() - 60
    os.utime(pj, (old, old))
    ex.refresh()
    saved = gauge(ex, "pyite_ci_pipeline_last_save_timestamp_seconds")
    refreshed = gauge(ex, "pyite_ci_exporter_last_refresh_timestamp_seconds")
    assert saved == round(old)
    assert 55 <= refreshed - saved <= 70          # the age the rule sees: as of this refresh


def test_each_refresh_reads_the_mtime_again(tmp_path, monkeypatch):
    ex, pj = exporter(tmp_path, monkeypatch)
    os.utime(pj, (1000, 1000)); ex.refresh()
    assert gauge(ex, "pyite_ci_pipeline_last_save_timestamp_seconds") == 1000
    os.utime(pj, (2000, 2000)); ex.refresh()
    assert gauge(ex, "pyite_ci_pipeline_last_save_timestamp_seconds") == 2000


def test_each_part_of_a_refresh_is_timed(tmp_path, monkeypatch):
    ex, _ = exporter(tmp_path, monkeypatch)
    monkeypatch.setattr(ex.tooling, "collect", lambda: time.sleep(0.2) or {})
    ex.refresh()
    parts = {dict(k)["part"]: v for (n, k), v in ex.gauges.items() if n == "pyite_ci_exporter_part_seconds"}
    assert {"history", "gitea", "live", "overview", "boards", "tooling", "failrec", "logs", "traces"} <= set(parts)
    assert parts["tooling"] >= 0.2 and parts["live"] >= 0
    assert "pyite_ci_exporter_part_seconds" in ex.text
