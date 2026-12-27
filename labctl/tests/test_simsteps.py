"""Step animations in show cards (WORKBOOK_ICD §6.1 "Steps"): the validator in core.show_errors, and
the step-state logic in labctl/ui/sim.js, run under node (skipped where node isn't installed)."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from pyite import core

SIM_JS = Path(__file__).resolve().parents[1] / "ui" / "sim.js"

# sw1 -- sw2 -- pc, as a lab's nodes, adjacency and link ends
NODES = {"sw1", "sw2", "pc"}
ADJ = {"sw1": {"sw2"}, "sw2": {"sw1", "pc"}, "pc": {"sw2"}}
ENDS = {"sw1:eth1", "sw2:eth1", "sw2:eth2", "pc:eth1"}


def card(**kw):
    spec = {
        "title": "t",
        "start": {"ports": {"sw2:eth2": {"text": "alt", "tone": "warn"}}, "links": {"sw2:eth2": "blocked"}},
        "tables": {"roles": {"columns": ["port", "role"], "rows": [["eth1", "root"], ["eth2", "alternate"]]}},
        "simulate": [
            {"caption": "sw1 sends a BPDU.", "send": [{"from": "sw1", "to": "sw2", "label": "BPDU"}]},
            {"caption": "eth2 forwards.", "links": {"sw2:eth2": "up"}, "ports": {"sw2:eth2": "root"},
             "tables": {"roles": {"set": [["eth2", "root"]], "del": ["eth1"]}}},
        ],
    }
    spec.update(kw)
    return spec


def errs(spec):
    return core.show_errors(spec, NODES, ADJ, ENDS)


def test_a_good_step_card_and_a_timed_card_pass():
    assert errs(card()) == []
    assert errs({"title": "t", "simulate": [{"path": ["sw1", "sw2", "pc"], "label": "x", "every": 1, "count": 2}]}) == []


def test_every_step_needs_a_caption_once_one_has_one():
    spec = card()
    del spec["simulate"][1]["caption"]
    assert any("every step needs a caption" in e for e in errs(spec))


def test_frames_go_under_send_and_follow_links():
    spec = card()
    spec["simulate"][0] = {"caption": "c", "from": "sw1", "to": "sw2"}
    assert any("frames go under send" in e for e in errs(spec))
    spec = card()
    spec["simulate"][0]["send"] = [{"path": ["sw1", "pc"]}, {"from": "sw1", "to": "nope"}]
    out = errs(spec)
    assert any("sw1 and pc are not linked" in e for e in out)
    assert any("unknown node(s) ['nope']" in e for e in out)


def test_ports_links_and_tones_are_checked():
    spec = card()
    spec["simulate"][1]["ports"] = {"sw9:eth1": "x", "sw1:eth1": {"text": "x", "tone": False}}
    spec["simulate"][1]["links"] = {"sw1:eth1": "melted"}
    out = errs(spec)
    assert any("port 'sw9:eth1' is not a link endpoint" in e for e in out)
    assert any("needs text and a tone" in e for e in out)      # YAML 1.1 reads `tone: off` as False
    assert any("'melted', not one of up, down, blocked" in e for e in out)


def test_table_rows_must_fit_their_columns_and_tables_must_exist():
    spec = card()
    spec["tables"]["roles"]["rows"].append(["eth3"])
    spec["simulate"][1]["tables"] = {"roles": {"set": [["eth2", "root", "extra"]]}, "macs": {"set": []}}
    out = errs(spec)
    assert any("row ['eth3'] needs 2 cells" in e for e in out)
    assert any("row ['eth2', 'root', 'extra'] needs 2 cells" in e for e in out)
    assert any("table 'macs' is not in tables" in e for e in out)


def test_step_count_and_start_only_with_steps():
    assert any("1 steps" in e for e in errs(card(simulate=[{"caption": "only one"}])))
    timed = {"title": "t", "tables": {}, "simulate": [{"from": "sw1", "to": "sw2"}]}
    assert any("'tables' needs captioned steps" in e for e in errs(timed))


def run_sim(js: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    out = subprocess.run([node, "-e", f"const S = require({json.dumps(str(SIM_JS))}); console.log(JSON.stringify({js}))"],
                         capture_output=True, text=True, timeout=20, check=True)
    return json.loads(out.stdout)


def test_state_folds_step_by_step_and_marks_what_changed():
    spec = json.dumps(card())
    r = run_sim(f"[0, 1, 2].map(k => S.stateAt({spec}, k))")
    s0, s1, s2 = r
    assert s0["state"]["ports"] == {"sw2:eth2": {"text": "alt", "tone": "warn"}}
    assert s0["state"]["links"] == {"sw2:eth2": "blocked"}
    assert s1["state"] == s0["state"] and s1["changed"]["ports"] == []          # step 1 only sends a frame
    assert s2["state"]["links"] == {}                                           # "up" clears the mark
    assert s2["state"]["ports"]["sw2:eth2"] == {"text": "root", "tone": "info"}  # plain text: tone info
    assert s2["state"]["tables"]["roles"]["rows"] == [["eth2", "root"]]
    assert s2["changed"] == {"ports": ["sw2:eth2"], "links": ["sw2:eth2"], "rows": {"roles": ["eth2"]}, "gone": {"roles": [["eth1", "root"]]},
                             "mark": [], "pins": [], "add": [], "sent": [], "runs": []}   # the last five: scene cards (scene.js)


def test_going_back_rebuilds_from_the_start_and_null_removes_a_chip():
    spec = card()
    spec["simulate"].append({"caption": "gone", "ports": {"sw2:eth2": None}})
    r = run_sim(f"[S.stateAt({json.dumps(spec)}, 3).state.ports, S.stateAt({json.dumps(spec)}, 1).state.ports]")
    assert r == [{}, {"sw2:eth2": {"text": "alt", "tone": "warn"}}]


def test_step_mode_frames_and_duration():
    spec = card()
    spec["simulate"][0]["send"].append({"path": ["sw1", "sw2", "pc"], "at": 1, "speed": 500, "drop": "untrusted port"})
    r = run_sim(f"[S.isSteps({json.dumps(spec)}), S.isSteps({{simulate: [{{from: 'a', to: 'b'}}]}}), "
                f"S.frames({json.dumps(spec['simulate'][0])}), S.duration({json.dumps(spec['simulate'][0])})]")
    steps, timed, frames, dur = r
    assert steps is True and timed is False
    assert frames[0] == {"path": ["sw1", "sw2"], "label": "BPDU", "at": 0, "speed": 700, "drop": None, "pdu": None, "bad": []}
    assert frames[1]["drop"] == "untrusted port"
    assert dur == 2000      # 1 s start + 2 hops x 500 ms
