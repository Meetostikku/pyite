"""The shared label placement pass (labctl/ui/place.js), run under node (skipped where node isn't
installed). Every renderer hands its movable labels to it: chips, port names, drop marks, frame tags."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

PLACE_JS = Path(__file__).resolve().parents[1] / "ui" / "place.js"


def run(js: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    out = subprocess.run([node, "-e", f"const P = require({json.dumps(str(PLACE_JS))}); console.log(JSON.stringify({js}))"],
                         capture_output=True, text=True, timeout=20, check=True)
    return json.loads(out.stdout)


def test_along_starts_at_the_preferred_spot_and_stays_on_the_link_side_it_may_use():
    r = run("P.along({x: 0, y: 0}, {x: 200, y: 0}, {t0: 0.2, tMax: 0.5, step: 10, off0: 0, out: 10, outs: 2, flip: false})")
    assert (r[0]["x"], r[0]["y"]) == (40, 0)
    assert all(40 - 1e-9 <= s["x"] <= 100 + 1e-9 for s in r)
    assert len({s["off"] for s in r}) == 3 and all(s["off"] >= 0 for s in r)
    assert [s["cost"] for s in r] == sorted(s["cost"] for s in r)                   # nearest first


def test_choose_takes_the_first_clear_spot_else_the_least_covered():
    r = run("""[P.choose([{x: 0, y: 0}, {x: 30, y: 0}, {x: 60, y: 0}], 20, 10, [P.box(0, 0, 20, 10)]),
               P.choose([{x: 0, y: 0}, {x: 8, y: 0}], 20, 10, [P.box(0, 0, 20, 10)])]""")
    clear, least = r
    assert clear["x"] == 30 and clear["clear"] is True
    assert least["x"] == 8 and least["clear"] is False


def test_settle_places_in_order_and_later_labels_avoid_earlier_ones():
    r = run("""(() => { const got = [];
      const item = () => ({w: 20, h: 10, spots: P.along({x: 0, y: 0}, {x: 200, y: 0}, {t0: 0.1, step: 5, outs: 0, flip: false}), set: s => got.push(s.x)});
      P.settle([item(), item(), item()], [P.box(10, 0, 4, 4)]); return got; })()""")
    a, b, c = r
    assert a >= 22 and b >= a + 20 and c >= b + 20                                   # clear of the fixed box and of each other


def test_around_offers_the_usual_place_first_then_the_other_side_then_beside():
    r = run("P.around({by: 16, w: 100, h: 14, r: 6, step: 6, steps: 2})")
    assert r[0] == {"dx": 0, "dy": 0}
    assert any(o["dy"] + 16 < 0 for o in r)                                          # above the dot
    assert any(o["dx"] > 50 for o in r) and any(o["dx"] < -50 for o in r)           # beside it


def test_soft_boxes_are_avoided_when_possible_and_covered_before_hard_ones():
    r = run("""[P.choose([{x: 0, y: 0}, {x: 30, y: 0}, {x: 60, y: 0}], 20, 10, [P.box(0, 0, 20, 10)], {soft: [P.box(30, 0, 20, 10)]}),
               P.choose([{x: 0, y: 0}, {x: 30, y: 0}], 20, 10, [P.box(0, 0, 20, 10)], {soft: [P.box(30, 0, 20, 10)]}),
               P.choose([{x: 0, y: 0, parts: [{cx: 0, cy: 0, w: 4, h: 4}, {cx: 0, cy: -20, w: 40, h: 10}]}], 4, 4, [P.box(15, 0, 4, 4)])]""")
    free, soft, parts = r
    assert free["x"] == 60                                   # clear of both
    assert soft["x"] == 30 and soft["clear"] is True        # only a soft box covered: better than a hard one
    assert parts["clear"] is True and len(parts["boxes"]) == 2   # a dot and its reason, not their union


# A moving frame's label is planned once per hop (#308): re-choosing it every animation frame made it jump
# from side to side of the dot as it passed chips and captions.
HOP = "P.samplesOf({x: 0, y: 0}, {x: 300, y: 0}, 4)"
OFFS = "P.around({by: -14, w: 60, h: 12, r: 6, step: 6, steps: 2})"


def sides(js_plan: str):
    """The spots a plan uses, in order along the hop, and how many times the spot in use changes."""
    return run(f"""(() => {{ const pl = {js_plan}, n = pl.clear.length, seq = [];
      for (let k = 0; k < n; k++) {{ const o = P.planAt(pl, k / (n - 1)).o; if (seq[seq.length - 1] !== o) seq.push(o); }}
      return {{seq, changes: seq.length - 1, clear: pl.clear}}; }})()""")


def test_plan_keeps_the_usual_spot_for_a_hop_when_nothing_is_in_the_way():
    r = sides(f"P.plan({HOP}, {OFFS}, 60, 12, [], {{cy: -14}})")
    assert r["seq"] == [{"dx": 0, "dy": 0}] and all(r["clear"])


def test_plan_does_not_flip_for_a_chip_it_brushes_past():
    # a small box just above the link at x=150: the usual spot covers it for a few samples only. Before,
    # the label jumped off its spot there; now it holds one spot that stays clear
    r = sides(f"P.plan({HOP}, {OFFS}, 60, 12, [P.box(150, -14, 20, 10)], {{cy: -14}})")
    assert r["changes"] == 0
    # and that one spot is the best over the hop: clear for (nearly) all of it
    assert sum(r["clear"]) >= len(r["clear"]) - 1


def test_plan_moves_once_for_a_sustained_stretch_and_never_back():
    # a long caption over the second half of the hop above the link, another over the first half below it:
    # no single spot is clear all the way, so the label moves once, mid-hop, and stays
    r = sides(f"P.plan({HOP}, {OFFS}, 60, 12, [P.box(225, -20, 150, 30), P.box(75, 20, 150, 30)], {{cy: -14}})")
    assert r["changes"] == 1
    assert sum(r["clear"]) > 0.8 * len(r["clear"])


def test_plan_tag_keeps_off_the_label_and_fades_where_nothing_is_clear():
    r = run(f"""(() => {{ const s = {HOP}, lab = {{dx: 0, dy: 0}};
      const also = s.map(p => ({{...p, also: [P.box(p.x, p.y - 14, 60, 12)]}}));
      const tag = P.plan(also, P.around({{by: 16, w: 60, h: 12, r: 6, step: 6, steps: 2}}), 60, 12, [], {{cy: 16}});
      const none = P.plan(s, {OFFS}, 60, 12, [P.box(150, 0, 900, 900)], {{cy: -14}});
      return [tag.spots, none.clear.every(c => !c)]; }})()""")
    tag_spots, faded = r
    assert tag_spots == [{"dx": 0, "dy": 0}]          # below the dot: clear of the label above it
    assert faded is True                               # nothing clear anywhere: the label fades the whole hop


def test_glide_moves_a_label_smoothly_and_ends_on_its_spot():
    r = run("[P.glide(null, {dx: 10, dy: 0}, 0), P.glide({dx: 0, dy: 0}, {dx: 10, dy: 0}, 110, 220),"
            " P.glide({dx: 0, dy: 0}, {dx: 10, dy: 0}, 500, 220), P.progress({x: 0, y: 0}, {x: 100, y: 0}, {x: 25, y: 7})]")
    start, mid, end, f = r
    assert start == {"dx": 10, "dy": 0}                # nothing to glide from: straight there
    assert mid["dx"] == pytest.approx(5)               # half-way in time, half-way there (eased)
    assert end == {"dx": 10, "dy": 0}
    assert f == 0.25


def test_steady_fading_ignores_brief_covers_and_brief_gaps():
    t, f = True, False
    r = run(f"[P.steady({json.dumps([t, t, f, t, t, t, t])}, 3), P.steady({json.dumps([f, f, f, t, f, f, f, t, t, t])}, 3),"
            f" P.steady({json.dumps([f, f, f, f, t, t, t, t])}, 3)]")
    brief_cover, brief_gap, long_runs = r
    assert all(brief_cover)                                      # a chip's corner: no blink
    assert brief_gap[:7] == [False] * 7 and brief_gap[7:] == [True] * 3   # one fade, not two
    assert long_runs == [False] * 4 + [True] * 4                 # sustained runs are kept
