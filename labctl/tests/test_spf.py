"""The SPF engine card (WORKBOOK_ICD §6.1 "Engine cards", VISUALIZATION_PLAN A2): the pure engine in
labctl/ui/spf.js, run under node (skipped where node isn't installed), and the validator in
labctl/pyite/engines.py, which must reject the same cards. The lessons' cards are run through the
engine too, so what their text says about the result stays true."""
import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest
import yaml

from pyite import core, engines

UI = Path(__file__).resolve().parents[1] / "ui"
LABS = Path(__file__).resolve().parents[2] / "labs"

# The diamond of 06-ospf 03 (its Dijkstra table): r3-r4 share a LAN ("net", a transit network)
DIAMOND = {
    "nodes": {"r1": [40, 130], "r2": [320, 30], "r3": [240, 230], "net": {"at": [460, 230], "kind": "switch"}, "r4": [640, 130]},
    "links": [{"r1-r2": 10}, {"r2-r4": 20}, {"r1-r3": 15}, {"r3-net": 15}, {"net-r4": 15}],
}


def card(stage=None, **kw):
    spec = {"title": "SPF", "engine": "spf", "simplifies": "Phase 1 only.", "spf": {"root": "r1"},
            "stage": json.loads(json.dumps(stage or DIAMOND))}
    spec.update(kw)
    return spec


def js(expr: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    prog = f"const SPF = require({json.dumps(str(UI / 'spf.js'))}); console.log(JSON.stringify({expr}))"
    out = subprocess.run([node, "-e", prog], capture_output=True, text=True, timeout=20, check=True)
    return json.loads(out.stdout)


def run(spec, edit=""):
    """The engine's run of a card; `edit` is JS that changes `g` (the graph) first."""
    return js(f"(() => {{ const g = SPF.fromSpec({json.dumps(spec)}); {edit}; const r = SPF.run(g);"
              f" return {{...r, captions: r.steps.map((s, i) => SPF.caption(s, g, SPF.WORDS[g.protocol], i === r.steps.length - 1, r.unreached))}}; }})()")


# ---------------------------------------------------------------------------------------- engine
def test_the_diamond_matches_the_lessons_table():
    r = run(card())
    assert [s["add"] for s in r["steps"]] == ["r1", "r2", "r3", "net", "r4"]       # the table's pop order
    res = r["result"]
    assert res["r2"] == {"cost": 10, "nh": ["r2"], "parents": ["r1"]}
    assert res["net"]["cost"] == 30 and res["net"]["nh"] == ["r3"]
    assert res["r4"]["cost"] == 30 and res["r4"]["nh"] == ["r2", "r3"]                 # ECMP
    assert res["r4"]["parents"] == ["r2", "net"]
    assert r["unreached"] == []
    assert "ECMP" in r["captions"][3] and "is empty: SPF is done" in r["captions"][-1]


def test_a_network_goes_before_a_router_at_the_same_cost():
    # net and r4 are both 30 after r3; RFC 2328 §16.1 step 3: the network first, so the tie is found.
    r = run(card())
    step = r["steps"][2]
    assert step["next"] == "net" and [c["v"] for c in step["cands"]] == ["net", "r4"]
    assert "goes before a router" in r["captions"][3]


def test_next_hops_through_a_lan_the_root_is_on():
    # r1 on a LAN with r2 and r3: the LAN is "direct", r2 and r3 are their own next hops (RFC 2328 §16.1.1)
    stage = {"nodes": {"r1": [40, 100], "lan": {"at": [200, 100], "kind": "switch"}, "r2": [360, 40], "r3": [360, 160], "r4": [520, 100]},
             "links": [{"r1-lan": 10}, {"r2-lan": 10}, {"r3-lan": 10}, {"r2-r4": 5}, {"r3-r4": 5}]}
    res = run(card(stage))["result"]
    assert res["lan"] == {"cost": 10, "nh": [], "parents": ["r1"]}
    assert res["r2"]["nh"] == ["r2"] and res["r3"]["nh"] == ["r3"] and res["r2"]["cost"] == 10
    assert res["r4"] == {"cost": 15, "nh": ["r2", "r3"], "parents": ["r2", "r3"]}


def test_cheaper_worse_and_tie_offers():
    stage = {"nodes": {"r1": [40, 100], "r2": [200, 20], "r3": [200, 180], "r4": [360, 100]},
             "links": [{"r1-r2": "50/10"}, {"r1-r3": 10}, {"r3-r4": 10}, {"r2-r4": 10}]}
    r = run(card(stage, spf={"root": "r1", "protocol": "isis"}))
    res = r["result"]
    assert res["r2"] == {"cost": 30, "nh": ["r3"], "parents": ["r4"]}                 # 50 replaced by 30
    relax = [x for s in r["steps"] for x in s["relax"]]
    assert {"v": "r2", "via": "r4", "cost": 30, "change": "cheaper", "old": 50, "oldNh": ["r2"], "nh": ["r3"]} in relax
    assert any("gets cheaper: 30 through r4, down from 50" in c for c in r["captions"])
    assert "PATHS" in r["captions"][0] and "TENT" in r["captions"][0]


def test_a_failed_link_and_an_unreached_router():
    stage = {"nodes": {"r1": [40, 100], "r2": [200, 100], "r3": [360, 100]}, "links": [{"r1-r2": 10}, {"r2-r3": 10}]}
    r = run(card(stage), "g.links[1].up = false")
    assert r["unreached"] == ["r3"] and "r3 was never reached" in r["captions"][-1]


def test_diff_lists_only_what_moved():
    d = js("SPF.diff({a: {cost: 0, nh: []}, b: {cost: 10, nh: ['b']}, c: {cost: 20, nh: ['b', 'x']}},"
           " {a: {cost: 0, nh: []}, b: {cost: 10, nh: ['b']}, c: {cost: 30, nh: ['x']}, d: {cost: 5, nh: ['d']}})")
    assert d == [{"v": "c", "before": {"cost": 20, "nh": ["b", "x"]}, "after": {"cost": 30, "nh": ["x"]}},
                 {"v": "d", "before": None, "after": {"cost": 5, "nh": ["d"]}}]


def test_draw_stage_puts_asymmetric_costs_on_the_link_ends():
    stage = {"nodes": {"r1": [40, 100], "r2": [300, 100]}, "links": [{"r1-r2": "50/10"}]}
    d = js(f"(() => {{ const s = {json.dumps(card(stage))}; return SPF.drawStage(s, SPF.fromSpec(s)); }})()")
    assert d["stage"]["links"] == [{"a": "r1", "b": "r2"}]
    assert d["ports"] == {"r1:r2": {"text": "out 50", "tone": "muted"}, "r2:r1": {"text": "out 10", "tone": "muted"}}


# ------------------------------------------------------------------------------------ validation
BAD = [
    (lambda c: c.update(simulate=[{"caption": "x"}]), "computes its steps: no simulate"),
    (lambda c: c.update(simplifies=""), "says what it simplifies"),
    (lambda c: c.update(spf={"root": "r9"}), "root 'r9' is not a stage node"),
    (lambda c: c.update(spf={"root": "net"}), "is a network"),
    (lambda c: c.update(spf={"root": "r1", "protocol": "rip"}), "protocol 'rip'"),
    (lambda c: c.update(spf={"root": "r1", "fast": True}), "unknown key(s) fast"),
    (lambda c: c.pop("spf"), "spf: must be a mapping"),
    (lambda c: c["stage"]["links"].__setitem__(0, "r1-r2"), "needs a cost"),
    (lambda c: c["stage"]["links"].__setitem__(0, {"r1-r2": 0}), "outside 1-65535"),
    (lambda c: c["stage"]["links"].__setitem__(0, {"r1-r2": 70000}), "outside 1-65535"),
    (lambda c: c["stage"]["links"].__setitem__(0, {"r1-r2": "ten"}), "is not a number"),
    (lambda c: c["stage"]["links"].__setitem__(3, {"r3-net": "10/20"}), "takes one cost"),
    (lambda c: c["stage"]["nodes"].__setitem__("r4", {"at": [640, 130], "kind": "host"}), "routers and networks"),
]


@pytest.mark.parametrize("change, want", BAD)
def test_python_and_js_reject_the_same_cards(change, want):
    spec = card()
    change(spec)
    py = engines.spf_card_errors(spec)
    assert any(want in e for e in py), py
    assert any(want in e for e in js(f"SPF.cardErrors({json.dumps(spec)})"))


def test_a_good_card_passes_both():
    assert engines.spf_card_errors(card()) == []
    assert js(f"SPF.cardErrors({json.dumps(card())})") == []
    # IS-IS wide metrics go higher than OSPF's 16 bits
    big = card(spf={"root": "r1", "protocol": "isis"})
    big["stage"]["links"][0] = {"r1-r2": 100000}
    assert engines.spf_card_errors(big) == [] and js(f"SPF.cardErrors({json.dumps(big)})") == []


def test_engine_cards_go_in_reading_lessons_only():
    text = "```show\n" + json.dumps(card()) + "\n```\n"
    assert core.show_lint(text, set(), {}, set(), reading=True) == []
    lab = core.show_block_errors(card(), {"r1"}, {"r1": set()}, set())
    assert any("reading lessons only" in e for e in lab)
    assert any("engine 'cwnd' is not one of" in e for e in core.show_block_errors(card(engine="cwnd"), set(), {}, set(), reading=True))


# ------------------------------------------------------------------------- the lessons' own cards
def lesson_cards(path: str):
    text = (LABS / path / "README.md").read_text()
    return [s for s in (yaml.safe_load(m.group(1)) for m in re.finditer(r"^```show\n(.*?)^```", text, re.M | re.S))
            if isinstance(s, dict) and s.get("engine") == "spf"]


def test_ospf_lesson_card_says_what_the_engine_computes():
    spec, = lesson_cards("06-ospf/03-reading-lsas-lsdb-and-spf")
    r = run(spec)
    res = r["result"]
    assert res["r6"]["cost"] == 20                                 # "r6 ends up at 10 + 10 + 0 = 20"
    assert res["r5"] == {"cost": 30, "nh": ["r2", "r3"], "parents": ["r4", "r6"]}
    assert any("goes before a router" in c for c in r["captions"])   # the network-first tie
    assert any("more than its" in c for c in r["captions"])          # a dearer offer is left alone
    links = [list(x)[0] for x in spec["stage"]["links"]]
    failed = run(spec, f"g.links[{links.index('r4-r5')}].up = false")["result"]
    assert failed["r5"]["nh"] == ["r3"]


def test_isis_lesson_card_says_what_the_engine_computes():
    spec, = lesson_cards("07-isis/01-reading-framing-adjacencies-lsps")
    assert run(spec)["result"]["r4"] == {"cost": 20, "nh": ["r2", "r3"], "parents": ["r2", "r3"]}
    r = run(spec, "g.links[0].ab = 50; g.links[0].asym = true")      # the cost out of r1 on r1-r2
    relax = [x for s in r["steps"] for x in s["relax"]]
    assert {"v": "r2", "via": "r1", "cost": 50, "change": "new", "nh": ["r2"]} in relax
    assert r["result"]["r2"] == {"cost": 30, "nh": ["r3"], "parents": ["r4"]}   # "cheaper at 30 through r4"
    same = run(spec, "g.links[0].ba = 50; g.links[0].asym = true")["result"]   # the cost out of r2: r1's tree unchanged
    assert same == run(spec)["result"]
