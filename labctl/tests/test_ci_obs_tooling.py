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
