"""The CI observability exporter's failure-record series and Loki lines (ci-failrec/1, #2990)."""
import datetime
import importlib.util
import json
import os
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "failrec_metrics", Path(__file__).resolve().parents[2] / "infra/ci-obs/exporter/failrec_metrics.py")
fm = importlib.util.module_from_spec(spec); spec.loader.exec_module(fm)

NOW = 1_800_000_000.0
HOUR, DAY = 3600, 86400


def iso(t): return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def rec(outcome, age, runner="test-labs", case="ospf-basics", head="abc123", tr=1, node="mac", sig="s1", text=None, **kw):
    r = {"schema": "ci-failrec/1", "project": "pyite", "runner": runner, "run_id": "r", "ts": iso(NOW - age), "try": tr,
         "branch": "b", "head": head, "node": node, "case_kind": "lab", "case": case, "step": "Part 1",
         "outcome": outcome, "check": {"name": "n"}, "duration_s": 1.0,
         "signature": {"id": sig, "text": text or f"{runner}: n: {sig}"}}
    r.update(kw)
    return r


def write(folder, name, records, mtime=NOW):
    p = folder / name
    p.write_text("".join(json.dumps(r) + "\n" for r in records))
    os.utime(p, (mtime, mtime))
    return p


def collect(tmp_path):
    (tmp_path / "failrec").mkdir(exist_ok=True)
    m = fm.FailrecMetrics({"CI_DIR": str(tmp_path)}, tmp_path / "state")
    return m, m.collect(now=NOW)


def series(g, name):
    return {tuple(v for k, v in labels if k != "project"): val for (n, labels), val in g.items() if n == name}


def test_records_in_the_last_day_are_counted_per_runner_outcome_and_node(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "test-labs-1.jsonl", [rec("fail", HOUR), rec("pass", HOUR), rec("pass", HOUR), rec("fail", 2 * DAY)])
    write(d, "ui-1.jsonl", [rec("error", 60, runner="ui", node="yoga")])
    _, g = collect(tmp_path)
    # labels sorted by name: node, outcome, runner
    assert series(g, "ci_failrec_records") == {("mac", "fail", "test-labs"): 1, ("mac", "pass", "test-labs"): 2,
                                               ("yoga", "error", "ui"): 1}
    assert all(dict(labels)["project"] == "pyite" for (_, labels) in g)


def test_top_signatures_carry_count_first_and_last_seen(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [rec("fail", 20 * DAY, sig="old"), rec("fail", 3 * DAY, sig="old"), rec("fail", HOUR, sig="old"),
                         rec("fail", 2 * HOUR, sig="new"), rec("pass", HOUR, sig="p"), rec("fail", 10 * DAY, sig="gone")])
    _, g = collect(tmp_path)
    seen = series(g, "ci_failrec_signature_seen")
    assert seen == {("old", "test-labs: n: old"): 2, ("new", "test-labs: n: new"): 1}   # 7 d counts; passes and >7 d out
    first = series(g, "ci_failrec_signature_first_seen_timestamp")
    last = series(g, "ci_failrec_signature_last_seen_timestamp")
    assert first[("old", "test-labs: n: old")] == round(NOW - 20 * DAY)              # first seen over the 30 days kept
    assert last[("old", "test-labs: n: old")] == round(NOW - HOUR)


def test_only_the_top_20_signatures_are_exported(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [rec("fail", HOUR, sig=f"s{i:02}") for i in range(25) for _ in range(i + 1)])
    _, g = collect(tmp_path)
    seen = series(g, "ci_failrec_signature_seen")
    assert len(seen) == 20 and min(seen.values()) == 6


def test_flaky_ratio_is_the_share_of_failing_pairs_that_passed_on_a_later_try(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [
        rec("fail", 3 * HOUR, case="flaky", tr=1), rec("pass", 2 * HOUR, case="flaky", tr=2),        # flaky
        rec("fail", 3 * HOUR, case="real", tr=1), rec("fail", 2 * HOUR, case="real", tr=2),         # real
        rec("pass", 2 * HOUR, case="mixed", tr=2), rec("fail", 2 * HOUR, case="mixed", tr=2),
        rec("fail", 3 * HOUR, case="mixed", tr=1),                                                  # try 2 not clean: real
        rec("pass", 3 * HOUR, case="earlier", tr=1), rec("fail", 2 * HOUR, case="earlier", tr=2),   # pass came first: real
        rec("fail", HOUR, case="nohead", head=""),                                                   # no head: left out
        rec("pass", HOUR, case="green"),                                                             # never failed
        rec("fail", HOUR, runner="ui", case="x", tr=1), rec("pass", HOUR, runner="ui", case="x", tr=3)])
    _, g = collect(tmp_path)
    assert series(g, "ci_failrec_flaky_ratio") == {("test-labs",): 0.25, ("ui",): 1.0}


def test_top_file_lists_24h_and_7d_with_new_ones_marked(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [rec("fail", 5 * DAY, sig="old"), rec("fail", 5 * DAY, sig="old"), rec("fail", HOUR, sig="old"),
                         rec("fail", HOUR, sig="fresh")])
    collect(tmp_path)
    top = json.loads((tmp_path / "state" / "failrec-top.json").read_text())
    assert set(top) == {"generated", "24h", "7d"}
    assert [(x["id"], x["count"], x["new"]) for x in top["7d"]] == [("old", 3, False), ("fresh", 1, True)]
    assert sorted((x["id"], x["count"]) for x in top["24h"]) == [("fresh", 1), ("old", 1)]
    assert set(top["7d"][0]) == {"id", "count", "text", "first", "last", "new"}
    assert top["7d"][0]["first"] == iso(NOW - 5 * DAY)[:19] + "Z" and top["7d"][0]["last"] == iso(NOW - HOUR)[:19] + "Z"


def test_top_file_is_written_even_with_no_failures(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [rec("pass", HOUR)])
    collect(tmp_path)
    top = json.loads((tmp_path / "state" / "failrec-top.json").read_text())
    assert top["24h"] == [] and top["7d"] == [] and top["generated"].endswith("Z")


def test_damaged_lines_are_skipped_and_records_parse_again_when_the_file_changes(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    p = write(d, "a.jsonl", [rec("fail", HOUR)])
    with open(p, "a") as fh: fh.write('{"schema": "ci-failrec/1", "outc')          # a line still being written
    m, g = collect(tmp_path)
    assert series(g, "ci_failrec_records") == {("mac", "fail", "test-labs"): 1}
    p.write_text(p.read_text().rsplit("\n", 1)[0] + "\n" + json.dumps(rec("pass", 60)) + "\n"); os.utime(p, (NOW, NOW))
    g = m.collect(now=NOW + 61)
    assert series(g, "ci_failrec_records") == {("mac", "fail", "test-labs"): 1, ("mac", "pass", "test-labs"): 1}


def test_files_older_than_30_days_are_pruned_with_their_junit_twins(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    old = write(d, "test-labs-old.jsonl", [rec("fail", 31 * DAY)], mtime=NOW - 31 * DAY)
    twin = d / "test-labs-old.xml"; twin.write_text("<testsuite/>"); os.utime(twin, (NOW - 31 * DAY,) * 2)
    keep = write(d, "test-labs-new.jsonl", [rec("fail", HOUR)])
    _, g = collect(tmp_path)
    assert not old.exists() and not twin.exists() and keep.exists()
    assert series(g, "ci_failrec_records") == {("mac", "fail", "test-labs"): 1}


def test_a_missing_folder_gives_no_series(tmp_path):
    m = fm.FailrecMetrics({"CI_DIR": str(tmp_path), "FAILREC_DIR": str(tmp_path / "none")}, tmp_path / "state")
    assert m.collect(now=NOW) == {}


def test_loki_entry_labels_few_and_puts_case_and_signature_in_metadata():
    line = json.dumps(rec("fail", HOUR, text="test-labs: R1 sees R2 as FULL: neighbor A state INIT after Ns"))
    labels, meta, out = fm.loki_entry(line)
    assert labels == {"source": "failrec", "project": "pyite", "runner": "test-labs", "node": "mac", "outcome": "fail"}
    assert meta == {"case": "ospf-basics", "signature_id": "s1",
                    "signature_text": "test-labs: R1 sees R2 as FULL: neighbor A state INIT after Ns"}
    assert out == line


def test_loki_entry_skips_other_lines_and_shortens_huge_records():
    assert fm.loki_entry("not json") is None
    assert fm.loki_entry(json.dumps({"source": "other"})) is None
    big = json.dumps(rec("fail", HOUR, stdout="x" * 150_000, stderr="y" * 150_000))
    _, _, out = fm.loki_entry(big)
    r = json.loads(out)
    assert len(out) <= fm.LOKI_MAX and r["stdout"].startswith("[... cut for Loki ...]") and r["stderr"].endswith("y")
