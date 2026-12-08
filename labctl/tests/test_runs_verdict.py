"""The Runs tab's QoS verdict (labctl/ui/viewer-runs.js, RUNS.qosVerdict): small plain-words rules on a
measured run's numbers, run under node (skipped where node isn't installed). The runs below are shaped
like real ones from qos-queuing-aqm and qos-policing-shaping (Dec 6)."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

RUNS_JS = Path(__file__).resolve().parents[1] / "ui" / "viewer-runs.js"

STUBS = """
const vm = require("vm"), fs = require("fs");
const ctx = vm.createContext({EXT: {boot: [], map: [], side: {}}, V: {lab: {views: []}}, LAB_ID: "x",
  store: {get: (k, d) => d, set() {}}, addEventListener() {}, $: () => null, $$: () => [], esc: s => String(s),
  api: async () => ({}), post: async () => ({}), fit() {}, console});
vm.runInContext(fs.readFileSync(process.argv[1], "utf8"), ctx);
const out = vm.runInContext(`JSON.stringify(${process.argv[2]})`, ctx);
console.log(out);
"""


def verdict(run, pinned=None):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    expr = f"RUNS.qosVerdict({json.dumps(run)}, {json.dumps(pinned)})"
    r = subprocess.run([node, "-e", STUBS, str(RUNS_JS), expr], capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


def cls(id, label, off, got, avg, **kw):
    c = {"id": id, "label": label, "offered_mbit": off, "delivered_mbit": got, "delay": {"avg_ms": avg, "max_ms": avg * 1.2},
         "drops": {"queue": kw.pop("q", 0), "police": kw.pop("p", 0)}, "marks": kw.pop("marks", 0), "probes": {"sent": 60, "lost": kw.pop("lost", 0)}}
    c.update(kw)
    return c


VOICE = cls("voice", "Voice", 0.1, 0.1, 1.6)


def test_strict_priority_starving_a_class():
    run = {"classes": [VOICE, cls("video", "Video", 5, 3.7, 286, q=994), cls("be", "Best effort", 10, 0.0, 8240, q=60, lost=43, proto="tcp")]}
    v = verdict(run)
    assert v["head"].startswith("Best effort was starved: Video was served first")
    assert any("strict priority" in w for w in v["why"])


def test_a_priority_class_keeps_its_delay_short_and_the_pinned_run_is_compared():
    run = {"classes": [VOICE, cls("video", "Video", 2, 1.99, 7.2), cls("be", "Best effort", 10, 1.67, 33, q=47, proto="tcp")],
           "levers": [{"id": "q", "label": "Best-effort queue", "text": "RED with ECN"}]}
    pinned = {"classes": [VOICE, cls("video", "Video", 2, 1.94, 6.4), cls("be", "Best effort", 10, 1.63, 415, q=35, proto="tcp")],
              "levers": [{"id": "q", "label": "Best-effort queue", "text": "Tail drop"}]}
    v = verdict(run, pinned)
    assert v["head"] == "Voice kept 1.6 ms of queue delay while Best effort waited 33 ms."
    assert any("Best-effort queue: Tail drop → RED with ECN" in w and "from 415 ms to 33 ms" in w for w in v["why"])


def test_a_deep_queue_and_ecn_marks():
    run = {"classes": [cls("be", "Best effort", 10, 3.9, 270, q=2, marks=78, proto="tcp", backlog_max=150000)]}
    v = verdict(run)
    assert "a deep queue" in v["head"]
    assert any("bufferbloat" in w for w in v["why"]) and any("78 packets were marked with ECN" in w for w in v["why"])


def test_a_policer_cutting_tcp_short_and_a_shaper_avoiding_it():
    cut = verdict({"classes": [cls("office", "pc", 10, 1.05, 0.3, p=149, proto="tcp", resent=147, contract_mbit=4)]})
    assert cut["head"] == "The policer's drops cut the upload short: 1.05 Mbit/s of a 4.00 Mbit/s contract."
    ok = verdict({"classes": [cls("office", "pc", 10, 3.66, 1.5, p=112, proto="tcp", contract_mbit=4)]})
    assert ok["head"].startswith("The policer dropped 112 packets, and TCP still got 3.66 Mbit/s")
    udp = verdict({"classes": [cls("office", "pc", 6, 3.97, 0, p=1393, proto="udp", lost_pct=33.6, contract_mbit=4)]})
    assert udp["head"].startswith("The policer dropped everything over the contract")
    shaped = verdict({"classes": [cls("office", "pc", 10, 3.53, 258, q=31, proto="tcp", contract_mbit=4, backlog_max=274230)]})
    assert shaped["head"] == "pc used 3.53 Mbit/s of its 4.00 Mbit/s contract, and the policer dropped nothing."
    assert any("The price is delay" in w for w in shaped["why"])


def test_nothing_to_say():
    v = verdict({"classes": [VOICE, cls("video", "Video", 2, 2.0, 3)]})
    assert v["head"] == "Every class got what it offered, with little queueing."
