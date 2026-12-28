"""infra/ci-obs/exporter/claude_backfill.py: Claude Code usage before telemetry, from the local transcripts."""
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("claude_backfill", ROOT / "infra/ci-obs/exporter/claude_backfill.py")
bf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bf)

SECRET = "TOP-SECRET-CONTENT"
T0 = 1797400000                                   # 2026-12-16 ~05:46Z


def ts(t):
    from datetime import datetime, timezone
    return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def asst(mid, t, model="claude-opus-5-5", out=10, side=False, inp=5, read=1000, c5=100, c1=0, think=4):
    return {"type": "assistant", "timestamp": ts(t), "isSidechain": side, "cwd": "/Users/x/" + SECRET,
            "sessionId": "sess-" + SECRET, "uuid": "u-" + mid,
            "message": {"id": mid, "model": model, "role": "assistant",
                        "content": [{"type": "text", "text": SECRET}, {"type": "tool_use", "input": {"cmd": SECRET}}],
                        "usage": {"input_tokens": inp, "output_tokens": out, "cache_read_input_tokens": read,
                                  "cache_creation_input_tokens": c5 + c1,
                                  "cache_creation": {"ephemeral_5m_input_tokens": c5, "ephemeral_1h_input_tokens": c1},
                                  "output_tokens_details": {"thinking_tokens": think}}}}


def write(path, recs):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(r) + "\n" for r in recs))


def make(tmp):
    p = tmp / "projects"
    write(p / "-proj" / "s1.jsonl", [
        {"type": "user", "timestamp": ts(T0), "message": {"content": SECRET}},
        asst("m1", T0, out=3), asst("m1", T0 + 1, out=10),            # streamed twice: keep the final copy
        asst("m2", T0 + 60, model="claude-sonnet-5-5", out=20),
        {"type": "assistant", "timestamp": ts(T0 + 70), "message": {"id": "m3", "model": "<synthetic>", "content": SECRET,
                                                                    "usage": {"input_tokens": 0, "output_tokens": 0}}},
        {"type": "assistant", "timestamp": ts(T0 + 80), "message": {"id": "m4", "model": "claude-opus-5-5", "content": SECRET}},
        asst("m5", T0 + 3600 * 30, out=99),                             # after --until: left for the live series
    ])
    write(p / "-proj" / "s1" / "subagents" / "a1.jsonl", [asst("m6", T0 + 120, side=True, out=7, c5=0, c1=50)])
    write(p / "-proj2" / "s2.jsonl", [asst("m1", T0 + 2, out=10)])     # a resumed session repeats m1
    return p


def test_dedupe_sidechain_and_skips(tmp_path):
    hours, rep = bf.collect(str(make(tmp_path)), T0 - 3600, T0 + 3600 * 24)
    assert rep["messages"] == 3                   # m1 once, m2, m6; m3 synthetic, m4 no usage, m5 too late
    end = T0 // 3600 * 3600 + 3600
    assert hours[(end, "claude-opus-5-5", "main")]["output"] == 10
    assert hours[(end, "claude-sonnet-5-5", "main")]["output"] == 20
    sub = hours[(end, "claude-opus-5-5", "subagent")]
    assert (sub["output"], sub["cache_creation_1h"], sub["cache_creation_5m"]) == (7, 50, 0)
    assert all(k[0] < T0 + 3600 * 30 for k in hours)


def test_cost_at_api_rates():
    u = {"input": 1_000_000, "output": 1_000_000, "cache_read": 1_000_000, "cache_creation_5m": 1_000_000,
         "cache_creation_1h": 1_000_000, "thinking": 0}
    assert round(bf.cost("claude-opus-5-5", u), 2) == round(4 + 20 + 0.20 + 5 + 8, 2)
    assert round(bf.cost("claude-opus-5-5", u, fast=True), 2) == round(2 * 37.2, 2)
    assert bf.cost("claude-opus-5-5[1m]", u) == bf.cost("claude-opus-5-5", u)
    assert bf.cost("claude-unknown-9", u) is None


def test_outputs_carry_no_content_or_ids(tmp_path):
    hours, _ = bf.collect(str(make(tmp_path)), T0 - 3600, T0 + 3600 * 24)
    bf.write_csv(hours, str(tmp_path / "h.csv"))
    om = bf.openmetrics(hours)
    for text in (om, (tmp_path / "h.csv").read_text()):
        assert SECRET not in text and "m1" not in text and "sess" not in text and "/Users" not in text
    assert om.endswith("# EOF\n")
    assert 'pyite:claude_code_backfill_tokens{model="claude-opus-5-5",kind="cacheRead",source="main"} 1000 ' in om
    assert 'kind="cacheCreation",source="subagent"} 50 ' in om
    assert 'pyite:claude_code_backfill_cost_usd{model="claude-opus-5-5",source="subagent"} ' in om


def test_rerun_keeps_the_hours_the_exporter_appended(tmp_path):
    hours, _ = bf.collect(str(make(tmp_path)), T0 - 3600, T0 + 3600 * 24)
    p = tmp_path / "h.csv"
    p.write_text("hour_utc,model,source,input,output,cache_read,cache_creation_5m,cache_creation_1h,thinking,cost_usd,origin\n"
                 "2026-12-28T10:00Z,claude-opus-5-5,main,0,500,0,0,0,0,1.000000,transcripts\n"
                 "2026-12-28T11:00Z,claude-opus-5-5,main,0,7,0,0,0,0,0.100000,telemetry\n")
    bf.write_csv(hours, str(p))
    lines = p.read_text().splitlines()
    assert lines[0].endswith(",origin") and lines[-1].startswith("2026-12-28T10:00Z") and "500" in lines[-1]
    assert not any(l.endswith(",telemetry") for l in lines)
    assert len(lines) == 1 + len(hours) + 1


def test_counter_history_meets_the_live_counter(tmp_path):
    msgs, _ = bf.messages(str(make(tmp_path)), T0 - 3600, T0 + 3600 * 24)
    first = T0 + 3600 * 2
    lab = (("instance", "mac"), ("job", "node"), ("kind", "output"), ("model", "claude-opus-5-5"), ("project", "pyite"),
           ("source", "main"))
    hist = bf.counter_history(msgs, first, {("usage_tokens_total", lab): 1000.0}, start=T0 - 3600)
    pts = hist[("usage_tokens_total", lab)]
    vals = [v for _, v in pts]
    assert vals == sorted(vals) and pts[-1][0] < first                 # never drops, stops before the live sample
    assert vals[-1] == 1000.0 and vals[0] == 1000.0 - 10                # m1 (10 output, main, opus) came between
    p = tmp_path / "c.om"
    bf.write_counter_history(hist, str(p))
    text = p.read_text()
    assert text.endswith("# EOF\n") and 'instance="mac"' in text and SECRET not in text
