"""The private Agents board's exporter (infra/ci-obs/exporter/agents_metrics.py): agy queue logs, fact-check sections,
session turns from transcripts, and the rule that no message content reaches a series."""
import importlib.util
import json
import os
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXP = ROOT / "infra" / "ci-obs" / "exporter"
sys.path.insert(0, str(EXP))
spec = importlib.util.spec_from_file_location("ci_obs_agents", EXP / "agents_metrics.py")
am = importlib.util.module_from_spec(spec)
spec.loader.exec_module(am)


def iso(t): return datetime.fromtimestamp(t).strftime("%Y-%m-%dT%H:%M:%S")


def series(o, name):
    return {tuple(sorted(dict(k).items())): v for k, v in o.series.get(name, {}).items()}


def make(tmp_path, now):
    agents, repo, proj = tmp_path / "agents", tmp_path / "repo", tmp_path / "projects"
    sweep = agents / "depth" / "2026-12-sweep"; sweep.mkdir(parents=True); (repo / "labs").mkdir(parents=True)
    (repo / "labs/areas.yaml").write_text("areas:\n  - id: identity\n    title: Identity\n    modules: [id-ldap, id-ad]\n")
    (sweep / "queue.log").write_text("\n".join([
        f"{iso(now - 3000)} queued identity",
        f"{iso(now - 3000)} start w-id-ldap",
        f"{iso(now - 2400)} exit w-id-ldap rc=0",
        f"{iso(now - 2400)} start v-id-ldap",
        f"{iso(now - 2397)} exit v-id-ldap rc=3",
        f"{iso(now - 2397)} NOCOMMIT id-ldap (left uncommitted for main)",
        f"{iso(now - 2397)} start w-id-ad",
        f"{iso(now - 2000)} quota w-id-ad: 9h0m, switching writer to Claude",
        f"{iso(now - 600)} start v-id-ldap",
        f"{iso(now - 600)} wait v-id-ldap 8690s (all engines resting)",
    ]) + "\n")
    # the old queue: times only, across midnight (23:50 -> 00:10 is the next day)
    old = agents / "queue.log"
    old.write_text("23:50:00 start ai\n23:55:00 quota ai: waiting 300s (try 1)\n00:10:00 exit ai rc=0\n")
    os.utime(old, (now, now))
    (sweep / "id-ldap.md").write_text("# Depth sweep report: `id-ldap`\n\n## H1 issues filed\n\n- #2101 wrong port\n- #2102 RFC section\n\n"
                                      "## Fact-check\n\nClaims checked: 14\n- verified: 10\n- corrected: 3\n- removed: 1\n- open: 0\n")
    (sweep / "id-ad.md").write_text("# Depth sweep report: `id-ad`\n\n## H1 issues filed\n\nNone.\n")
    (sweep / "brief.md").write_text("# brief\n")
    p = proj / "-Users-x-Workspace"; p.mkdir(parents=True)
    def line(t, typ, content=None, side=False):
        d = {"type": typ, "timestamp": datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
             "cwd": "/Users/x/Workspace/pyite", "isSidechain": side}
        if content is not None: d["message"] = {"content": content}
        return json.dumps(d)
    (p / "aaaaaaaa-1111.jsonl").write_text("\n".join([
        line(now - 4000, "user", "SECRET PROMPT TEXT one"),
        line(now - 3900, "assistant", [{"type": "text", "text": "SECRET ANSWER"}]),
        line(now - 3400, "user", [{"type": "tool_result", "content": "x"}]),
        line(now - 3000, "assistant", [{"type": "text", "text": "done"}]),          # turn 1: 1000 s
        line(now - 2000, "user", [{"type": "text", "text": "second prompt"}]),
        line(now - 1500, "user", "sub prompt", side=True),                          # a subagent: not a turn start
        line(now - 30, "assistant", [{"type": "text", "text": "still going"}]),      # turn 2 running
    ]) + "\n")
    env = {"CI_DIR": str(agents / "ci"), "REPO_DIR": str(repo), "AGENTS_DIR": str(agents), "CLAUDE_PROJECTS": str(proj)}
    return env


def test_undated_log_rolls_over_midnight(tmp_path):
    now = time.time()
    env = make(tmp_path, now)
    ev = am.parse_queue_log(Path(env["AGENTS_DIR"]) / "queue.log", dated=False)
    assert ev[-1][0] > ev[0][0] and 0 < ev[-1][0] - ev[0][0] == 20 * 60


def test_agy_runs_engines_waits_and_modules(tmp_path):
    now = time.time()
    o = am.collect(make(tmp_path, now), {}, now=now)
    runs = series(o, "pyite_agents_runs")
    assert runs[(("engine", "gemini"), ("rc", "0"), ("role", "writer"), ("source", "sweep"))] == 1
    assert runs[(("engine", "claude"), ("rc", "3"), ("role", "checker"), ("source", "sweep"))] == 1
    assert runs[(("engine", "unknown"), ("rc", "0"), ("role", "run"), ("source", "queue"))] == 1
    assert o.series["pyite_agents_writer_switches"][()] == 1
    assert series(o, "pyite_agents_running")[(("engine", "claude"), ("role", "writer"))] == 1      # w-id-ad, switched
    assert series(o, "pyite_agents_quota_waiting")[(("role", "checker"),)] == 1                    # the "wait" verb
    mrc = series(o, "pyite_agents_module_rc")
    assert mrc[(("area", "identity"), ("engine", "gemini"), ("module", "id-ldap"), ("role", "writer"))] == 0
    assert series(o, "pyite_agents_module_nocommit") == {(("area", "identity"), ("module", "id-ldap")): 1}


def test_fact_check_and_h1_sections(tmp_path):
    now = time.time()
    o = am.collect(make(tmp_path, now), {}, now=now)
    fc = series(o, "pyite_agents_factcheck_claims")
    lab = (("area", "identity"), ("module", "id-ldap"))
    assert {k[2][1]: v for k, v in fc.items() if k[:2] == lab} == {"checked": 14, "verified": 10, "corrected": 3, "removed": 1, "open": 0}
    assert series(o, "pyite_agents_factcheck_done") == {lab: 1, (("area", "identity"), ("module", "id-ad")): 0}
    assert series(o, "pyite_agents_h1_issues") == {lab: 2, (("area", "identity"), ("module", "id-ad")): 0}


def test_session_turns_and_no_content_in_series(tmp_path):
    now = time.time()
    state = {}
    o = am.collect(make(tmp_path, now), state, now=now)
    lab = (("folder", "pyite"), ("session", "aaaaaaaa"))
    assert series(o, "pyite_agents_session_working")[lab] == 1
    assert series(o, "pyite_agents_session_turns")[lab] == 1                     # turn 2 is still running
    assert 1990 <= series(o, "pyite_agents_session_turn_age_seconds")[lab] <= 2010
    assert o.series["pyite_agents_turn_seconds"][(("quantile", "0.5"),)] == 1000
    text = o.text()
    assert "SECRET" not in text and "prompt" not in text and "SECRET" not in json.dumps(state)
    o2 = am.collect(make(tmp_path / "again", now), state, now=now)               # offsets kept: nothing read twice
    assert o2.series["pyite_agents_part_up"][(("part", "sessions"),)] == 1


def test_engine_lines_from_the_fixed_sweep(tmp_path):
    now = time.time()
    env = make(tmp_path, now)
    log = Path(env["AGENTS_DIR"]) / "depth" / "2026-12-sweep" / "queue.log"
    log.write_text(log.read_text() + "\n".join([
        f"{iso(now - 300)} limit claude: resets in 9000s",
        f"{iso(now - 290)} start v-id-ad",
        f"{iso(now - 290)} run v-id-ad on gemini-high",
        f"{iso(now - 100)} exit v-id-ad rc=0 engine=gemini-high",
        f"{iso(now - 90)} WRITER-FAIL id-ad",
    ]) + "\n")
    o = am.collect(env, {}, now=now)
    assert series(o, "pyite_agents_runs")[(("engine", "gemini"), ("rc", "0"), ("role", "checker"), ("source", "sweep"))] == 1
    assert series(o, "pyite_agents_engine_resting") == {(("engine", "claude"),): 1, (("engine", "gemini"),): 0}
    assert series(o, "pyite_agents_engine_limits")[(("engine", "claude"),)] == 1
    assert series(o, "pyite_agents_failures")[(("kind", "writer-fail"),)] == 1


# ------------------------------------------------------------------ all-time usage: transcripts, the hourly CSV, counters
H0 = 1798344000                       # 2026-12-27 04:00Z, an hour boundary


def _asst(mid, t, out, side=False):
    return {"type": "assistant", "isSidechain": side, "timestamp": datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
            "message": {"id": mid, "model": "claude-opus-5-5", "content": "SECRET",
                        "usage": {"input_tokens": 0, "output_tokens": out, "cache_read_input_tokens": 0}}}


def _usage_base(tmp_path, csv_text):
    (tmp_path / "usage_baseline.yaml").write_text(
        'project: pyite\n# a comment: with a colon\ntokens: 10000000000\nusd_per_million_tokens: 0.5\nrate_date: 2026-12-27\n')
    (tmp_path / am.USAGE_CSV).write_text(csv_text)
    proj = tmp_path / "projects" / "-p"
    proj.mkdir(parents=True)
    return tmp_path, proj


def _say(proj, name, recs, mtime):
    f = proj / name
    with open(f, "a") as fh:
        for r in recs: fh.write(json.dumps(r) + "\n")
    os.utime(f, (mtime, mtime))


def _vals(o, name):
    return list(series(o, name).values())[0]


OLD_CSV = ("hour_utc,model,source,input,output,cache_read,cache_creation_5m,cache_creation_1h,thinking,cost_usd,origin\n"
           "2026-12-16T05:00Z,claude-opus-5-5,main,1,2,3,4,0,1,0.500000,transcripts\n"
           "2026-12-27T04:00Z,claude-opus-5-5,main,0,10,0,0,0,0,1.000000,transcripts\n"     # partial: until 04:13
           "2026-12-27T04:00Z,claude-opus-5-5,main,0,3,0,0,0,0,0.300000,telemetry\n"
           "2026-12-27T05:00Z,claude-opus-5-5,main,0,4,0,0,0,0,0.400000,telemetry\n")


def test_usage_from_transcripts_replaces_telemetry_hours_and_never_goes_down(tmp_path):
    base, proj = _usage_base(tmp_path, OLD_CSV)
    _say(proj, "s.jsonl", [_asst("a", H0 + 60, 10), _asst("b", H0 + 1800, 1000)], H0 + 1800)
    _say(proj, "s.jsonl", [_asst("c", H0 + 3600 + 60, 2000)], H0 + 3660)
    state = {}
    o = am.Out()
    am.usage(o, str(base), state, H0 + 7200 + 600, str(proj.parent))       # 06:10Z: 04 and 05 are finished
    rows = am.read_usage_csv(base / am.USAGE_CSV)
    assert {r["origin"] for r in rows} == {"transcripts"}                # the telemetry rows are gone
    hours = sorted({r["hour_utc"] for r in rows})
    assert hours == ["2026-12-16T05:00Z", "2026-12-27T04:00Z", "2026-12-27T05:00Z"]
    assert sum(int(r["output"]) for r in rows if r["hour_utc"] == "2026-12-27T04:00Z") == 1010     # recounted whole
    assert _vals(o, "usage_measured_tokens") == 10 + 1010 + 2000
    out = series(o, "usage_tokens_total")
    assert out[(("kind", "output"), ("model", "claude-opus-5-5"), ("project", "pyite"), ("source", "main"))] == 2 + 1010 + 2000
    # the current hour (06Z) counts before it is written; the CSV gets it after the hour ends
    _say(proj, "s.jsonl", [_asst("d", H0 + 7200 + 700, 500)], H0 + 7200 + 700)
    o = am.Out(); am.usage(o, str(base), state, H0 + 7200 + 800, str(proj.parent))
    assert _vals(o, "usage_measured_tokens") == 3020 + 500
    o = am.Out(); am.usage(o, str(base), state, H0 + 3 * 3600 + 300, str(proj.parent))
    assert _vals(o, "usage_measured_tokens") == 3520
    assert "2026-12-27T06:00Z" in {r["hour_utc"] for r in am.read_usage_csv(base / am.USAGE_CSV)}
    # the transcripts go away (deleted, or past their own cleanup): the CSV and the held counters keep the total
    for f in proj.iterdir(): f.unlink()
    o = am.Out(); am.usage(o, str(base), state, H0 + 30 * 86400, str(proj.parent))
    assert _vals(o, "usage_measured_tokens") == 3520
    text = o.text()
    assert "SECRET" not in text and "s.jsonl" not in text and '"a"' not in text
    assert _vals(o, "usage_baseline_tokens") == 10_000_000_000 and _vals(o, "usage_baseline_cost_usd") == 5000.0


def test_usage_counter_is_held_if_the_csv_shrinks(tmp_path):
    base, proj = _usage_base(tmp_path, OLD_CSV)
    state = {}
    o = am.Out(); am.usage(o, str(base), state, H0 + 7200, str(proj.parent))
    before = _vals(o, "usage_measured_tokens")
    (base / am.USAGE_CSV).write_text(OLD_CSV.splitlines()[0] + "\n")
    o = am.Out(); am.usage(o, str(base), state, H0 + 7300, str(proj.parent))
    assert _vals(o, "usage_measured_tokens") == before > 0


def test_per_hour_graphs_reach_now():
    """#2031: a 1-hour step is aligned to the hour by Grafana, so the newest point was the last full hour."""
    for board in ("hud.json", "agents.json"):
        d = json.loads((ROOT / "infra/ci-obs/dashboards" / board).read_text())
        for p in d["panels"]:
            for t in p.get("targets", []):
                if "[1h]" in t.get("expr", "") and p["type"] == "timeseries":
                    assert t.get("interval") != "1h", (board, p["title"])
