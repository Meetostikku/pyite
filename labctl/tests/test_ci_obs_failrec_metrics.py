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
    assert set(top["7d"][0]) == {"id", "count", "text", "first", "last", "new", "where"}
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


def cancel(age, run_id):
    return rec("skip", age, run_id=run_id, step="run", check={"name": "run cancelled"}, message="cancelled (signal 15)",
               sig="c")


def test_fails_just_before_a_cancel_marker_are_not_failures(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    t = 2 * HOUR
    write(d, "test-labs-cut.jsonl", [rec("fail", t, run_id="cut", sig="teardown", case="a"),
                                     cancel(t - 10, "cut")])                        # marker 10 s later: dropped
    write(d, "test-labs-late.jsonl", [rec("fail", t, run_id="late", sig="real", case="b"),
                                      cancel(t - 60, "late")])                      # marker 60 s later: counted
    write(d, "test-labs-other.jsonl", [rec("fail", t, run_id="other", sig="teardown", case="a")])   # another run
    _, g = collect(tmp_path)
    assert series(g, "ci_failrec_signature_seen") == {("real", "test-labs: n: real"): 1,
                                                      ("teardown", "test-labs: n: teardown"): 1}
    assert series(g, "ci_failrec_records") == {("mac", "fail", "test-labs"): 2, ("mac", "skip", "test-labs"): 3}
    assert series(g, "ci_failrec_flaky_ratio") == {("test-labs",): 0.0}
    top = json.loads((tmp_path / "state" / "failrec-top.json").read_text())
    assert sorted((x["id"], x["count"]) for x in top["7d"]) == [("real", 1), ("teardown", 1)]


def test_a_cancel_marker_in_another_file_of_the_same_run_counts(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "ui-shard1.jsonl", [rec("error", HOUR, runner="ui", run_id="shared", sig="e")])
    write(d, "ui-shard2.jsonl", [cancel(HOUR - 5, "shared")])
    _, g = collect(tmp_path)
    assert series(g, "ci_failrec_signature_seen") == {}
    assert series(g, "ci_failrec_records") == {("mac", "skip", "ui"): 1, ("mac", "skip", "test-labs"): 1}
    assert fm.CANCEL_WINDOW_S == 30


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


# ---- records from Loki (#3011) --------------------------------------------------------------------------------------

class FakeLoki:
    """Stands in for LokiRecords.get(): answers from a list of (labels, ns, line, metadata) by the query's window."""

    def __init__(self, entries=()):
        self.entries, self.calls, self.fail = list(entries), [], False

    def __call__(self, url):
        from urllib.parse import parse_qs, urlparse
        q = {k: v[0] for k, v in parse_qs(urlparse(url).query).items()}
        self.calls.append(q)
        if self.fail: raise TimeoutError("timed out")
        start, end, limit = int(q["start"]), int(q["end"]), int(q["limit"])
        hits = sorted((e for e in self.entries if start <= e[1] <= end), key=lambda e: -e[1])[:limit]
        streams = {}
        for labels, ns, line, meta in hits:
            streams.setdefault(tuple(sorted(labels.items())), []).append([str(ns), line, {"structuredMetadata": meta}])
        return {"status": "success", "data": {"resultType": "streams",
                                              "result": [{"stream": dict(k), "values": v} for k, v in streams.items()]}}


def loki_line(r):
    """What fluent-bit ships: labels and metadata out of the line (the signature dict stays in it)."""
    labels = {"source": "failrec", **{k: r[k] for k in ("project", "runner", "node", "outcome")}}
    meta = {"case": r["case"], "signature_id": r["signature"]["id"], "signature_text": r["signature"]["text"]}
    line = {k: v for k, v in r.items() if k not in ("project", "runner", "node", "outcome", "case")}
    return labels, int(fm.ts(r["ts"]) * 1e9), json.dumps(line), meta


def loki_collect(tmp_path, fake, now=NOW):
    (tmp_path / "failrec").mkdir(exist_ok=True)
    m = fm.FailrecMetrics({"CI_DIR": str(tmp_path), "FAILREC_LOKI": "http://loki.invalid:3100/"}, tmp_path / "state")
    m.loki.get = fake
    return m, m.collect(now=now)


def test_loki_lines_are_rebuilt_into_records():
    r = rec("fail", HOUR, runner="test-labs", node="yoga", case="bgp-basics", sig="s9", text="test-labs: n: s9")
    labels, ns, line, meta = loki_line(r)
    back = fm.from_loki(labels, [str(ns), line, {"structuredMetadata": meta}])
    assert {k: back[k] for k in ("project", "runner", "node", "outcome", "case", "signature")} == {
        "project": "pyite", "runner": "test-labs", "node": "yoga", "outcome": "fail", "case": "bgp-basics",
        "signature": {"id": "s9", "text": "test-labs: n: s9"}}
    stripped = json.loads(line); del stripped["signature"]                      # no signature in the line: metadata
    back = fm.from_loki(labels, [str(ns), json.dumps(stripped), {"structuredMetadata": meta}])
    assert back["signature"] == {"id": "s9", "text": "test-labs: n: s9"}
    lifted = json.loads(line); lifted["signature"] = {}                          # the VM fluent-bit lifts both (#3025)
    back = fm.from_loki(labels, [str(ns), json.dumps(lifted), {"structuredMetadata": meta}])
    assert back["signature"] == {"id": "s9", "text": "test-labs: n: s9"}
    own = json.loads(line); own["signature"] = {"id": "mine", "text": "t"}       # the line's own signature wins
    assert fm.from_loki(labels, [str(ns), json.dumps(own), {"structuredMetadata": meta}])["signature"]["id"] == "mine"
    assert fm.from_loki({**labels, **meta}, [str(ns), line])["case"] == "bgp-basics"   # metadata folded into labels
    assert fm.from_loki(labels, [str(ns), "{cut"]) is None


def test_loki_records_merge_with_local_files_without_doubles(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    local = rec("fail", HOUR, run_id="mac1", sig="both", node="mac")
    write(d, "test-labs-mac1.jsonl", [local])
    vm = rec("fail", 2 * HOUR, run_id="vm1", sig="vm", node="yoga", case="vm-lab")
    fake = FakeLoki([loki_line(local), loki_line(vm), loki_line(vm)])              # the Mac's record is in Loki too
    m, g = loki_collect(tmp_path, fake)
    assert series(g, "ci_failrec_records") == {("mac", "fail", "test-labs"): 1, ("yoga", "fail", "test-labs"): 1}
    assert series(g, "ci_failrec_signature_seen") == {("both", "test-labs: n: both"): 1, ("vm", "test-labs: n: vm"): 1}
    top = json.loads((tmp_path / "state" / "failrec-top.json").read_text())
    assert sorted((x["id"], x["count"]) for x in top["7d"]) == [("both", 1), ("vm", 1)]
    q = fake.calls[0]
    assert q["query"] == '{source="failrec"}' and q["direction"] == "backward" and q["limit"] == "5000"
    assert int(q["start"]) == int((NOW - 7 * DAY) * 1e9)


def test_loki_is_asked_again_after_5_minutes_for_the_window_since_the_newest_line(tmp_path):
    first = rec("fail", HOUR, run_id="vm1", sig="a", node="yoga")
    fake = FakeLoki([loki_line(first)])
    m, _ = loki_collect(tmp_path, fake)
    g = m.collect(now=NOW + 120)
    assert len(fake.calls) == 1                                                   # < 5 min: the cache
    later = rec("fail", 0, run_id="vm2", sig="b", node="win")
    later["ts"] = iso(NOW + 200)
    fake.entries.append(loki_line(later))
    g = m.collect(now=NOW + 301)
    assert len(fake.calls) == 2 and int(fake.calls[1]["start"]) == loki_line(first)[1]
    assert series(g, "ci_failrec_signature_seen") == {("a", "test-labs: n: a"): 1, ("b", "test-labs: n: b"): 1}


def test_a_full_page_pages_back(tmp_path, monkeypatch):
    monkeypatch.setattr(fm, "LOKI_LIMIT", 2)
    fake = FakeLoki([loki_line(rec("fail", HOUR + i, run_id=f"v{i}", sig=f"s{i}", node="yoga")) for i in range(5)])
    _, g = loki_collect(tmp_path, fake)
    assert len(series(g, "ci_failrec_signature_seen")) == 5
    assert 3 <= len(fake.calls) <= fm.LOKI_PAGES          # each page ends where the last stopped (an end line repeats)
    assert [int(c["end"]) for c in fake.calls] == sorted((int(c["end"]) for c in fake.calls), reverse=True)


def test_a_loki_failure_keeps_the_last_good_cache(tmp_path, capsys):
    fake = FakeLoki([loki_line(rec("fail", HOUR, run_id="vm1", sig="a", node="yoga"))])
    m, g = loki_collect(tmp_path, fake)
    fake.fail = True
    g = m.collect(now=NOW + 301)
    assert len(fake.calls) == 2
    assert series(g, "ci_failrec_signature_seen") == {("a", "test-labs: n: a"): 1}
    assert capsys.readouterr().err.count("failrec: loki") == 1


def test_a_loki_failure_on_the_first_pass_gives_local_records_only(tmp_path):
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [rec("fail", HOUR, sig="local")])
    fake = FakeLoki(); fake.fail = True
    _, g = loki_collect(tmp_path, fake)
    assert series(g, "ci_failrec_signature_seen") == {("local", "test-labs: n: local"): 1}


def test_the_cancel_window_applies_to_loki_records(tmp_path):
    t = 2 * HOUR
    fake = FakeLoki([loki_line(rec("fail", t, run_id="vmcut", sig="td", node="yoga")),
                     loki_line(cancel(t - 10, "vmcut")),
                     loki_line(rec("fail", t, run_id="vmok", sig="td", node="yoga"))])
    _, g = loki_collect(tmp_path, fake)
    assert series(g, "ci_failrec_signature_seen") == {("td", "test-labs: n: td"): 1}


def test_without_failrec_loki_there_is_no_loki_source(tmp_path):
    m, _ = collect(tmp_path)
    assert m.loki is None


def test_top_entries_say_where_a_signature_was_seen(tmp_path):
    """#3036: the lab, branch and machine, so a signature can be traced; the last 3, newest first."""
    d = tmp_path / "failrec"; d.mkdir()
    write(d, "a.jsonl", [rec("fail", 5 * HOUR, case="gitops-repo-push", node="yoga", branch="trial-frr-10.7.1"),
                         rec("fail", 4 * HOUR, case="gitops-repo-push", node="yoga", branch="trial-frr-10.7.1"),
                         rec("fail", 3 * HOUR, case="gitops-repo-review", node="yoga", branch="trial-frr-10.7.1"),
                         rec("fail", 2 * HOUR, case="ospf-basics", node="win", branch="main-sweep"),
                         rec("fail", 1 * HOUR, case="bgp-basics", node="mac2", branch="b2")])
    collect(tmp_path)
    top = json.loads((tmp_path / "state" / "failrec-top.json").read_text())
    assert top["24h"][0]["where"] == [{"case": "bgp-basics", "branch": "b2", "node": "mac2"},
                                      {"case": "ospf-basics", "branch": "main-sweep", "node": "win"},
                                      {"case": "gitops-repo-review", "branch": "trial-frr-10.7.1", "node": "yoga"}]
