"""Stages in show cards (WORKBOOK_ICD §6.1 "Stages"): the validator in core (stage_graph,
stage_card_errors, show_lint) and the pure stage logic in labctl/ui/stage.js, run under node
(skipped where node isn't installed). Both read the same YAML the same way."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from pyite import core

STAGE_JS = Path(__file__).resolve().parents[1] / "ui" / "stage.js"

DIAMOND = {
    "nodes": {"r1": [40, 100], "r2": [160, 30], "r3": {"at": [160, 170], "label": "south"}, "r4": [280, 100]},
    "links": ["r1-r2", {"r1-r3": 10}, {"a": "r2", "b": "r4", "a_if": "eth2", "b_if": "eth1", "label": 10}, "r3-r4"],
}


def card(**kw):
    spec = {
        "title": "Flooding",
        "simplifies": "Point-to-point links only.",
        "stage": json.loads(json.dumps(DIAMOND)),
        "start": {"ports": {"r4:eth1": "rxmt"}},
        "tables": {"lsdb": {"columns": ["router", "seq"], "rows": [["r1", "9"], ["r4", "9"]]}},
        "simulate": [
            {"caption": "r4 floods.", "send": [{"from": "r4", "to": "r2", "label": "LSU"}, {"path": ["r4", "r3", "r1"]}]},
            {"caption": "r2 acks.", "send": [{"from": "r2", "to": "r4", "label": "LSAck"}], "ports": {"r4:eth1": None, "r2:eth2": "ok"},
             "links": {"r1:r3": "blocked"}, "tables": {"lsdb": {"set": [["r1", "10"]]}}},
        ],
    }
    spec.update(kw)
    return spec


def test_a_good_stage_parses_into_nodes_adjacency_and_ends():
    errs, nodes, adj, ends = core.stage_graph(DIAMOND)
    assert errs == []
    assert nodes == {"r1", "r2", "r3", "r4"}
    assert adj["r1"] == {"r2", "r3"} and adj["r4"] == {"r2", "r3"}
    assert ends == {"r1:r2", "r2:r1", "r1:r3", "r3:r1", "r2:eth2", "r4:eth1", "r3:r4", "r4:r3"}   # one name per end


def test_hyphenated_names_split_where_both_sides_are_nodes():
    errs, _, adj, _ = core.stage_graph({"nodes": {"leaf-1": [0, 0], "spine-1": [100, 0]}, "links": ["leaf-1-spine-1"]})
    assert errs == [] and adj["leaf-1"] == {"spine-1"}


@pytest.mark.parametrize("stage, want", [
    ({"nodes": {"r1": [0, 0]}, "links": [], "width": 3}, "unknown key(s) width"),
    ({"nodes": []}, "nodes must map"),
    ({"nodes": {"r1": [0]}}, "needs a position"),
    ({"nodes": {"r1": [0, 2000]}}, "outside 0-1000"),
    ({"nodes": {"r1": [0, 0], "r2": [10, 10]}}, "closer than 36"),
    ({"nodes": {"r1": {"at": [0, 0], "kind": "toaster"}}}, "kind 'toaster'"),
    ({"nodes": {"r1": {"at": [0, 0], "label": "x" * 30}}}, "label is over 24"),
    ({"nodes": {"r1": [0, 0], "r2": [100, 0]}, "links": ["r1-r9"]}, "is not \"a-b\""),
    ({"nodes": {"r1": [0, 0], "r2": [100, 0]}, "links": ["r1-r2", "r2-r1"]}, "already linked"),
    ({"nodes": {"r1": [0, 0], "r2": [100, 0]}, "links": [{"r1-r2": "a very long label"}]}, "over 12 characters"),
    ({"nodes": {f"n{i}": [i * 50, 0] for i in range(17)}}, "17 nodes"),
])
def test_bad_stages_fail(stage, want):
    errs = core.stage_graph(stage)[0]
    assert any(want in e for e in errs), errs


def test_a_good_stage_card_passes_and_checks_against_its_own_stage():
    assert core.stage_card_errors(card()) == []
    spec = card()
    spec["simulate"][0]["send"] = [{"from": "r1", "to": "r4"}, {"from": "r1", "to": "r9"}]
    spec["simulate"][1]["ports"] = {"r1:r4": "x"}
    out = core.stage_card_errors(spec)
    assert any("r1 and r4 are not linked" in e for e in out)        # single-hop frames need a link
    assert any("unknown node(s) ['r9']" in e for e in out)
    assert any("port 'r1:r4' is not a link endpoint" in e for e in out)


def test_stage_cards_need_steps_a_simplifies_line_and_no_live():
    out = core.stage_card_errors(card(simplifies="", live={"link": "r1:r2"},
                                      simulate=[{"from": "r1", "to": "r2"}]))
    assert any("says what it simplifies" in e for e in out)
    assert any("has no live" in e for e in out)
    assert any("plays captioned steps" in e for e in out)


def test_reading_lessons_need_a_stage_on_every_show_card():
    good = "```show\n" + json.dumps(card()) + "\n```\n"
    bare = "```show\ntitle: t\nsimulate: [{from: a, to: b}]\n```\n"
    assert core.show_lint(good, set(), {}, set()) == []
    assert any("needs a stage" in e for e in core.show_lint(bare, set(), {}, set()))


def test_lab_workbooks_check_stage_cards_against_the_stage_not_the_lab():
    # the lab has sw1/sw2; the stage card's r1..r4 are fine because the stage declares them
    assert core.show_block_errors(card(), {"sw1", "sw2"}, {"sw1": {"sw2"}}, {"sw1:eth1"}) == []


def run_stage(js: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    out = subprocess.run([node, "-e", f"const S = require({json.dumps(str(STAGE_JS))}); console.log(JSON.stringify({js}))"],
                         capture_output=True, text=True, timeout=20, check=True)
    return json.loads(out.stdout)


def test_js_parse_matches_python():
    r = run_stage(f"S.parse({json.dumps(DIAMOND)})")
    assert r["errors"] == []
    assert [n["id"] for n in r["nodes"]] == ["r1", "r2", "r3", "r4"]
    assert r["nodes"][2] == {"id": "r3", "x": 160, "y": 170, "label": "south", "kind": "router"}
    assert [(l["a"], l["b"], l["label"]) for l in r["links"]] == [("r1", "r2", ""), ("r1", "r3", "10"), ("r2", "r4", "10"), ("r3", "r4", "")]
    assert set(r["ends"]) == core.stage_graph(DIAMOND)[3]
    assert r["ends"]["r4:eth1"] == {"link": 2, "node": "r4", "other": "r2"}


@pytest.mark.parametrize("stage", [
    {"nodes": {"r1": [0, 0], "r2": [10, 10]}},
    {"nodes": {"r1": [0, 0], "r2": [100, 0]}, "links": ["r1-r2", "r2-r1"]},
    {"nodes": {"r1": {"at": [0, 0], "kind": "toaster"}}},
    {"nodes": {"r1": [0, 0], "r2": [100, 0]}, "links": ["r1-r9"]},
])
def test_js_and_python_reject_the_same_stages(stage):
    assert run_stage(f"S.parse({json.dumps(stage)}).errors.length > 0") is True
    assert core.stage_graph(stage)[0]


def test_js_card_errors():
    r = run_stage(f"[S.cardErrors({json.dumps(card())}), S.cardErrors({json.dumps(card(simplifies=None, live={'link': 'x'}))}),"
                  f" S.cardErrors({json.dumps(card(simulate=[{'caption': 'c', 'send': [{'from': 'r1', 'to': 'r4'}], 'ports': {'r9:r1': 'x'}}]))})]")
    ok, rules, graph = r
    assert ok == []
    assert any("simplifies" in e for e in rules) and any("no live" in e for e in rules)
    assert any("r1 and r4 are not linked" in e for e in graph) and any("'r9:r1' is not a link end" in e for e in graph)


def test_view_box_chips_drops_and_frames():
    st = f"S.parse({json.dumps(DIAMOND)})"
    r = run_stage(f"(() => {{ const st = {st}; return [S.viewBox(st), S.chipAt(st, 'r1:r2'), S.chipAt(st, 'r9:r1'), S.dropAt(st, 'r1', 'r2'), S.chipAt(st, 'r2:r1'),"
                  f" S.frameAt(st, {{path: ['r4', 'r2', 'r1'], speed: 500}}, 0), S.frameAt(st, {{path: ['r4', 'r2', 'r1'], speed: 500}}, 750),"
                  f" S.frameAt(st, {{path: ['r4', 'r2', 'r1'], speed: 500}}, 1000), S.frameAt(st, {{path: ['r1', 'r2'], speed: 500, drop: 'x'}}, 500)] }})()")
    vb, chip, nochip, drop, chip2, f0, fmid, fend, fdrop = r
    assert vb == {"x": -8, "y": -4, "w": 336, "h": 218}           # nodes 40..280 x 30..170, plus margins
    # r1 -> r2 is 138.9 long; a 72x17 chip clears r1 (radius 17, +3) by its reach along the link
    reach = 120 / 138.92 * 36 + 70 / 138.92 * 8.5
    t = (20 + reach) / 138.92
    assert chip["x"] == pytest.approx(40 + 120 * t, abs=0.05) and chip["y"] == pytest.approx(100 - 70 * t, abs=0.05)
    assert nochip is None
    assert 40 < drop["x"] < chip2["x"] < 160                         # a frame dropped at r2 stops beyond r2's chip
    assert (f0["x"], f0["y"], f0["hop"], f0["done"]) == (280, 100, 0, False)
    assert fmid["hop"] == 1 and fmid["x"] == pytest.approx(100) and fmid["y"] == pytest.approx(65)   # half-way on hop 2 (eased 0.5 = 0.5)
    assert (fend["x"], fend["y"], fend["done"]) == (40, 100, True)
    assert fdrop["done"] and fdrop["x"] == pytest.approx(drop["x"]) and fdrop["y"] == pytest.approx(drop["y"])


def test_labels_go_below_unless_a_link_leaves_that_way():
    stage = {"nodes": {"top": [100, 20], "mid": [100, 120], "low": [20, 220], "pc": [180, 220], "east": [300, 120]},
             "links": ["top-mid", "mid-low", "mid-pc", "low-pc"]}
    r = run_stage(f"(() => {{ const st = S.parse({json.dumps(stage)}); return ['top', 'mid', 'low', 'pc', 'east'].map(n => S.labelSide(st, n)); }})()")
    # top's only link goes straight down: above; mid has links up and down-left/down-right: right or left;
    # low and pc have links up and sideways: below is blocked only within 75 degrees; east has no links
    assert r[0] == "above"
    assert r[1] in ("right", "left")
    assert r[4] == "below"


def test_chips_clear_wide_boxes():
    stage = {"nodes": {"dhcp1": {"at": [300, 50], "kind": "host"}, "r1": [40, 50]}, "links": ["r1-dhcp1"]}
    r = run_stage(f"(() => {{ const st = S.parse({json.dumps(stage)}); return [S.boxW(st.nodes[0]), S.chipAt(st, 'dhcp1:r1'), S.chipAt(st, 'r1:dhcp1')]; }})()")
    w, at_box, at_circle = r
    assert w == pytest.approx(5 * 7.6 + 10)
    assert 300 - at_box["x"] == pytest.approx(w / 2 + 3 + 36)     # half the box, a gap, half the chip
    assert at_circle["x"] - 40 == pytest.approx(17 + 3 + 36)      # radius, a gap, half the chip


# ---- the shared placement pass (place.js) on stages (#118, #123)
SUBNETS = {"nodes": {"r1": [300, 170], "sales": {"at": [100, 50], "kind": "host", "label": "sales .10"},
                     "guest": {"at": [500, 50], "kind": "host", "label": "guest .200"}, "home": [300, 290]},
           "links": [{"r1-sales": ".0/26"}, {"r1-guest": ".192/26"}, "r1-home"]}


def test_a_drop_mark_keeps_clear_of_link_labels_and_captions():
    r = run_stage(f"""(() => {{ const st = S.parse({json.dumps(SUBNETS)}), fixed = S.nodeBoxes(st), spots = S.linkLabelSpots(st, fixed);
      st.links.forEach((l, i) => {{ const c = spots[i]; if (c) {{ const w = S.textW(l.label, 10); fixed.push({{x: c.x - w / 2, y: c.y - 8, w, h: 16}}); }} }});
      const c = S.dropSpot(st, 'r1', 'sales', 'stays in sales', fixed), b = S.dropBox(c, 'stays in sales');
      return {{plain: S.dropAt(st, 'r1', 'sales'), c, hits: fixed.filter(t => S.hit(b, t)).length}}; }})()""")
    assert r["hits"] == 0
    assert r["c"] != r["plain"]                                      # the plain spot covered the ".0/26" label


def test_four_letter_ids_fit_their_circle_and_side_captions_keep_a_gap():
    r = run_stage(f"""(() => {{ const st = S.parse({json.dumps(SUBNETS)}), n = id => st.nodes.find(x => x.id === id);
      return [S.idFont(n('home')), S.idFont(n('r1')), S.labelAt(n('sales'), 'left'), S.boxW(n('sales')), S.labelAt(n('r1'), 'right')]; }})()""")
    home, r1, left, w, right = r
    assert home < 12 and r1 == 12
    assert -left[0] >= w / 2 + 6                                    # "sales .10" ends clear of the sales box
    assert right[0] == 24                                           # a router's caption stays where it was


def test_a_frame_label_moves_off_a_caption_and_fades_only_when_nothing_is_clear():
    r = run_stage(f"""(() => {{ const st = S.parse({json.dumps(SUBNETS)}), fixed = S.nodeBoxes(st), home = st.nodes.find(x => x.id === 'home');
      const parts = [{{w: 40, h: 13, by: -14.5}}, {{w: 120, h: 14, by: 16}}];
      return [S.aroundDot({{x: 300, y: 230}}, parts, fixed), S.aroundDot(home, parts, fixed), S.aroundDot(home, parts, [{{x: 0, y: 0, w: 900, h: 900}}])]; }})()""")
    free, at_home, crowded = r
    assert all(p["clear"] and p["dx"] == 0 and p["dy"] == 0 for p in free)      # mid-link: usual places
    assert all(p["clear"] for p in at_home) and at_home[1] != {"dx": 0, "dy": 0, "clear": True}   # the tag leaves home's circle
    assert not any(p["clear"] for p in crowded)


def test_a_frame_label_is_planned_once_for_a_hop_past_a_host():
    # pc1 -> r1 on the DHCP relay card (#308): the label used to step up twice as the dot left pc1 and
    # reached r1; planned for the whole hop it takes the spot that is clear at both ends and stays there
    stage = {"nodes": {"pc1": {"at": [40, 60], "kind": "host", "label": "client"}, "r1": {"at": [300, 60], "label": "relay agent"}},
             "links": [{"pc1-r1": "LAN A"}]}
    r = run_stage(f"""(() => {{ const st = S.parse({json.dumps(stage)}), fixed = S.nodeBoxes(st), P = require({json.dumps(str(STAGE_JS.parent / "place.js"))});
      const [a, b] = st.nodes, pl = S.hopPlan(a, b, [{{w: 130, h: 13, by: -14.5}}], fixed)[0];
      return {{spots: pl.spots, clear: pl.clear, mid: P.planAt(pl, 0.5)}}; }})()""")
    assert len(r["spots"]) == 1 and r["spots"][0]["dy"] < 0          # one spot, above the dot, for the whole hop
    assert all(r["clear"]) and r["mid"]["o"] == r["spots"][0]


# ---- icon kinds and custom icons (user, Dec 10: telephony readings model whatever conveys the point)
ICON_STAGES_OK = [
    {"nodes": {"a": {"at": [0, 0], "kind": "phone"}, "b": {"at": [200, 0], "kind": "exchange"}}, "links": ["a-b"]},
    {"nodes": {"a": {"at": [0, 0], "icon": "switchboard"}, "b": {"at": [200, 0], "icon": "☎"}}, "links": ["a-b"]},
    {"nodes": {"coil": {"at": [0, 0], "icon": "M4 12c2-6 4 6 6 0s4 6 6 0 4 6 4 0"}, "b": [200, 0]}, "links": ["coil-b"]},
]
ICON_STAGES_BAD = [
    ({"nodes": {"a": {"at": [0, 0], "icon": "toaster"}}}, "icon must be"),
    ({"nodes": {"a": {"at": [0, 0], "icon": "M0 0<script>"}}}, "icon must be"),
    ({"nodes": {"a": {"at": [0, 0], "icon": "M" + "1 " * 1200}}}, "icon must be"),
    ({"nodes": {"a": {"at": [0, 0], "icon": "x1"}}}, "icon must be"),
]


@pytest.mark.parametrize("stage", ICON_STAGES_OK)
def test_icon_stages_pass_in_python_and_js(stage):
    assert core.stage_graph(stage)[0] == []
    assert run_stage(f"S.parse({json.dumps(stage)}).errors") == []


@pytest.mark.parametrize("stage, want", ICON_STAGES_BAD)
def test_bad_icons_fail_in_python_and_js(stage, want):
    assert any(want in e for e in core.stage_graph(stage)[0])
    assert any(want in e for e in run_stage(f"S.parse({json.dumps(stage)}).errors"))


def test_icon_kind_lists_match():
    assert run_stage("S.KINDS") == list(core.STAGE_KINDS)


def test_icon_nodes_are_tiles_with_the_name_outside():
    r = run_stage('(() => { const n = {id: "co", kind: "exchange", label: "", x: 0, y: 0};'
                  ' const g = {id: "x", kind: "router", icon: "☎", label: "", x: 0, y: 0};'
                  ' return [S.idInside(n), S.boxW(n), S.isIcon(g), S.iconFor(g), S.iconFor(n).path.length > 0] })()')
    assert r == [False, 36, True, {"glyph": "☎"}, True]
