"""The BGP best-path engine card (WORKBOOK_ICD §6.1 "Engine cards", VISUALIZATION_PLAN A3): the pure
engine in labctl/ui/bestpath.js, run under node (skipped where node isn't installed), and the validator
in labctl/pyite/engines.py. The order of the rules is FRR's (FRR 10.4 docs "Route Selection",
bgpd/bgp_route.c); the 08-bgp lesson's card is run through the engine so its text stays true."""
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


def ebgp(name, asp, addr, **kw):
    return {"name": name, "peer": "ebgp", "as_path": asp, "router_id": addr, "peer_address": addr, **kw}


def ibgp(name, asp, addr, **kw):
    return {"name": name, "peer": "ibgp", "as_path": asp, "router_id": addr, "peer_address": addr, **kw}


def card(paths, **opt):
    return {"title": "Best path", "engine": "bestpath", "simplifies": "Two paths.",
            "bestpath": {"router": "edge2", "prefix": "198.51.100.0/24", "paths": paths, **opt}}


def js(expr: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    prog = f"const B = require({json.dumps(str(UI / 'bestpath.js'))}); console.log(JSON.stringify({expr}))"
    return json.loads(subprocess.run([node, "-e", prog], capture_output=True, text=True, timeout=20, check=True).stdout)


def run(paths, **opts):
    return js(f"(() => {{ const r = B.run({json.dumps(paths)}, {json.dumps(opts)});"
              f" return {{winner: r.winner, by: r.decidedBy, rows: r.rows, captions: r.rows.map((_, k) => B.caption(r, k))}}; }})()")


# (paths, options, winning index, deciding rule): one case per rule, in FRR's order
CASES = [
    ([ebgp("A", "65200", "192.0.2.1", weight=100), ebgp("B", "65300", "192.0.2.2", local_pref=300)], {}, 0, "weight"),
    ([ebgp("A", "65200", "192.0.2.1"), ibgp("B", "65100 65300", "10.0.0.1", local_pref=200)], {}, 1, "local_pref"),
    ([{"name": "L", "peer": "local", "weight": 0}, ebgp("A", "65200", "192.0.2.1")], {}, 0, "local"),
    ([ebgp("A", "65200 65200 65300", "192.0.2.1"), ebgp("B", "65200 {65301 65302}", "192.0.2.2")], {}, 1, "as_path"),
    ([ebgp("A", "65200", "192.0.2.1", origin="incomplete"), ebgp("B", "65300", "192.0.2.2", origin="egp")], {}, 1, "origin"),
    ([ebgp("A", "65100 65300", "192.0.2.1", med=200), ebgp("B", "65100 65400", "192.0.2.2", med=10)], {}, 1, "med"),
    ([ebgp("A", "65200 65300", "192.0.2.1"), ibgp("B", "65100 65300", "10.0.0.1")], {}, 0, "peer"),
    ([ibgp("A", "65200", "10.0.0.1", igp_cost=20), ibgp("B", "65200", "10.0.0.2", igp_cost=10)], {}, 1, "igp_cost"),
    ([ebgp("A", "65200", "192.0.2.9", igp_cost=0), ebgp("B", "65300", "192.0.2.2", igp_cost=0, oldest=True)], {}, 1, "oldest"),
    ([ebgp("A", "65200", "192.0.2.9", igp_cost=0), ebgp("B", "65300", "192.0.2.2", igp_cost=0, oldest=True)], {"compare_routerid": True}, 1, "router_id"),
    ([ibgp("A", "65200", "10.0.0.9", igp_cost=5, originator_id="10.0.0.1"), ibgp("B", "65200", "10.0.0.2", igp_cost=5)], {}, 0, "router_id"),
    ([ibgp("A", "65200", "10.0.0.5", igp_cost=5, originator_id="10.0.0.1", cluster_list=2),
      ibgp("B", "65200", "10.0.0.6", igp_cost=5, originator_id="10.0.0.1", cluster_list=1)], {}, 1, "cluster_list"),
    ([ibgp("A", "65200", "10.0.0.9", igp_cost=5, originator_id="10.0.0.1"), ibgp("B", "65200", "10.0.0.2", igp_cost=5, originator_id="10.0.0.1")], {}, 1, "peer_address"),
]


@pytest.mark.parametrize("paths, opts, win, rule", CASES)
def test_each_rule_decides_in_frrs_order(paths, opts, win, rule):
    r = run(paths, **opts)
    assert (r["winner"], r["by"]) == (win, rule)
    assert engines.bestpath_winner(paths, **opts) == (win, rule)        # the validator agrees


def test_med_is_compared_only_within_one_neighbor_as():
    a1, a2, a3 = ebgp("a1", "65100", "192.0.2.1", med=200), ebgp("a2", "65200", "192.0.2.2", med=50), ebgp("a3", "65100", "192.0.2.3", med=10)
    r = run([a1, a2])                                                   # different ASes: not compared
    med = next(x for x in r["rows"] if x["key"] == "med")
    assert med["applied"] is False and med["out"] == [] and "not compared" in r["captions"][5]
    r = run([a1, a2, a3])                                               # a1 and a3 share AS 65100
    med = next(x for x in r["rows"] if x["key"] == "med")
    assert med["out"] == [0] and sorted(med["kept"]) == [1, 2] and med["groups"] == [{"as": "65100", "paths": [0, 2]}]
    r = run([a1, a2], always_compare_med=True)
    assert r["by"] == "med" and r["winner"] == 1


def test_defaults_are_frrs():
    n = js("[B.norm({name: 'L', peer: 'local'}), B.norm({name: 'A'})]")
    assert n[0]["weight"] == 32768 and n[1]["weight"] == 0              # BGP_ATTR_DEFAULT_WEIGHT on local routes
    assert n[1]["local_pref"] == 100 and n[1]["origin"] == "igp" and n[1]["med"] is None
    assert js("B.value('med', B.norm({name: 'A'}))") == {"show": "none (0)", "cmp": 0}   # a missing MED is 0
    assert js("B.asPath('65200 {65301 65302} 65400')")["length"] == 3   # a set counts as one


def test_the_waterfall_stops_where_the_card_gives_no_value():
    paths = [ibgp("A", "65200", "10.0.0.1"), ibgp("B", "65200", "10.0.0.2")]   # no IGP cost given
    r = run(paths)
    assert r["winner"] is None and r["by"] is None
    stop = next(x for x in r["rows"] if x["key"] == "igp_cost")
    assert stop["note"] == "not given on this card"
    assert all(not x["reached"] for x in r["rows"][8:])
    assert any("tie down to rule 7" in e for e in engines.bestpath_card_errors(card(paths)))
    assert any("tie down to rule 7" in e for e in js(f"B.cardErrors({json.dumps(card(paths))})"))
    both_ebgp = [ebgp("A", "65200", "192.0.2.1", igp_cost=0), ebgp("B", "65300", "192.0.2.2", igp_cost=0)]   # who came first?
    assert any("oldest: true" in e for e in engines.bestpath_card_errors(card(both_ebgp)))
    assert any("oldest: true" in e for e in js(f"B.cardErrors({json.dumps(card(both_ebgp))})"))


GOOD = [ebgp("A", "65200 65300", "192.0.2.1"), ibgp("B", "65100 65300", "10.0.0.1", local_pref=200)]
BAD = [
    (lambda c: c.update(simulate=[]), "computes its steps: no simulate"),
    (lambda c: c.update(simplifies=""), "says what it simplifies"),
    (lambda c: c["bestpath"].pop("prefix"), "needs prefix"),
    (lambda c: c["bestpath"].update(what_if=["colour"]), "what_if lists"),
    (lambda c: c["bestpath"].update(paths=GOOD[:1]), "2-4 paths"),
    (lambda c: c["bestpath"]["paths"][0].update(peer="confed"), "peer 'confed'"),
    (lambda c: c["bestpath"]["paths"][0].update(origin="i"), "origin 'i'"),
    (lambda c: c["bestpath"]["paths"][0].update(as_path="65200 AS1"), "not an AS number"),
    (lambda c: c["bestpath"]["paths"][0].update(as_path=""), "starts with the neighbor's AS"),
    (lambda c: c["bestpath"]["paths"][0].update(local_pref=-1), "local_pref is a whole number"),
    (lambda c: c["bestpath"]["paths"][0].update(weight=70000), "weight is 0-65535"),
    (lambda c: c["bestpath"]["paths"][0].update(router_id="10.0.0.300"), "router_id is an IPv4 address"),
    (lambda c: c["bestpath"]["paths"][1].update(name="A"), "used twice"),
    (lambda c: c["bestpath"]["paths"][1].update(colour="red"), "unknown key(s) colour"),
]


@pytest.mark.parametrize("change, want", BAD)
def test_python_and_js_reject_the_same_cards(change, want):
    spec = card(json.loads(json.dumps(GOOD)))
    change(spec)
    py = engines.bestpath_card_errors(spec)
    assert any(want in e for e in py), py
    assert any(want in e for e in js(f"B.cardErrors({json.dumps(spec)})"))


def test_a_good_card_passes_both_and_only_in_reading_lessons():
    assert engines.bestpath_card_errors(card(GOOD)) == []
    assert js(f"B.cardErrors({json.dumps(card(GOOD))})") == []
    assert core.show_lint("```show\n" + json.dumps(card(GOOD)) + "\n```\n", set(), {}, set(), reading=True) == []
    assert any("reading lessons only" in e for e in core.show_block_errors(card(GOOD), {"r1"}, {"r1": set()}, set()))


def test_bgp_lesson_card_says_what_the_engine_computes():
    text = (LABS / "08-bgp/03-reading-ibgp-and-best-path/README.md").read_text()
    spec, = [s for s in (yaml.safe_load(m.group(1)) for m in re.finditer(r"^```show\n(.*?)^```", text, re.M | re.S))
             if isinstance(s, dict) and s.get("engine") == "bestpath"]
    paths = spec["bestpath"]["paths"]
    r = run(paths)
    assert (paths[r["winner"]]["name"], r["by"]) == ("B", "local_pref")     # "Path B wins immediately" at step 1
    assert 'FRR shows the reason as "Local Pref"' in r["captions"][1]
    b100 = json.loads(json.dumps(paths))
    b100[1]["local_pref"] = 100
    r = run(b100)
    assert (b100[r["winner"]]["name"], r["by"]) == ("A", "peer")             # "Path A would win at Step 6"
    assert next(x for x in r["rows"] if x["key"] == "med")["applied"] is False   # 65200 vs 65100: MED not compared
    b100[0]["as_path"] = "65200 65200 65300"
    r = run(b100)
    assert (b100[r["winner"]]["name"], r["by"]) == ("B", "as_path")          # the prepend: rule 3 decides
