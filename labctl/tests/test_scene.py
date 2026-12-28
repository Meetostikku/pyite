"""Scene cards (WORKBOOK_ICD §6.1 "Scenes"): the validator in labctl/pyite/scene.py and the same checks in
labctl/ui/scene.js (SCENE.cardErrors), run under node (skipped where node isn't installed). Both read the
same YAML the same way, so every case here is run through both and must give the same errors. The good
cards are the UI tests' fixture (scripts/ui-tests/tests/scene-fixture.md): one of every type and a pair."""
import copy
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from pyite import core, scene

ROOT = Path(__file__).resolve().parents[2]
UI = ROOT / "labctl" / "ui"
FIXTURE = ROOT / "scripts" / "ui-tests" / "tests" / "scene-fixture.md"


def fixture_cards() -> dict:
    out = {}
    for fm in core.FENCE_RE.finditer(FIXTURE.read_text()):
        if fm.group(1).strip() == "show":
            sb = core.load_block(fm.group(2))
            out[sb["title"]] = sb
    return out


CARDS = fixture_cards()


def card(title: str) -> dict:
    return copy.deepcopy(CARDS[title])


def js_errors(specs: list) -> list:
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    js = (f"global.SIMSTEPS = require({json.dumps(str(UI / 'sim.js'))}); const S = require({json.dumps(str(UI / 'scene.js'))});"
          f"console.log(JSON.stringify({json.dumps(specs)}.map(s => S.cardErrors(s))))")
    out = subprocess.run([node, "-e", js], capture_output=True, text=True, timeout=30, check=True)
    return json.loads(out.stdout)


def test_the_fixture_has_every_type_and_a_pair():
    types = {t["type"] if isinstance(t, dict) else None
             for sb in CARDS.values() for t in (sb["scene"] if isinstance(sb["scene"], list) else [sb["scene"]])}
    assert types == set(scene.TYPES)
    assert any(isinstance(sb["scene"], list) for sb in CARDS.values())


@pytest.mark.parametrize("title", list(CARDS))
def test_every_fixture_card_passes(title):
    assert core.show_block_errors(CARDS[title], set(), {}, set(), reading=True) == []


def test_js_passes_the_fixture_cards_too():
    assert js_errors(list(CARDS.values())) == [[] for _ in CARDS]


def broken():
    """(card, an error both checkers must give)."""
    lanes, graph, outline = card("One run of site.yml, task by task"), card("Pull request #1 is merged"), card("A role's files")
    table, ladder, term = card("Interfaces and the devices they belong to"), card("Two REST calls to NetBox"), card("A branch and a commit")
    two = card("The same route on two routers")
    pair, pipe = card("ansible-playbook site.yml, and the grid"), card("A pipeline with a long job")
    cases = []

    def case(spec, want, f):
        s = copy.deepcopy(spec)
        f(s)
        cases.append((s, want))

    case(lanes, "scene type 'swimlane' is not one of", lambda s: s["scene"].update(type="swimlane"))
    case(lanes, "'srv3.facts' is not an item in the scene", lambda s: s["simulate"][0]["mark"].update({"srv3.facts": "ok"}))
    case(lanes, "tone 'green' is not one of", lambda s: s["simulate"][0]["mark"].update({"srv1.facts": {"text": "ok", "tone": "green"}}))
    case(lanes, "'later' is not a pin here (now)", lambda s: s["simulate"][0].update(pins={"later": "facts"}))
    case(lanes, "pin 'now' points at 'deploy'", lambda s: s["simulate"][0].update(pins={"now": "deploy"}))
    case(lanes, "a scene card says what it simplifies", lambda s: s.pop("simplifies"))
    case(lanes, "a scene card has no live:", lambda s: s.update(live={"link": "r1:eth1"}))
    case(lanes, "unknown key(s) ports", lambda s: s["simulate"][0].update(ports={"r1:eth1": "x"}))
    case(lanes, "1 steps (2-12)", lambda s: s.update(simulate=s["simulate"][:1]))
    case(lanes, "slot 'recap': label is over 24 characters", lambda s: s["scene"]["slots"].__setitem__(4, {"recap": "PLAY RECAP and every host's counters"}))
    case(pipe, "item 3: overlaps unit in lane deploy", lambda s: s["scene"]["items"].__setitem__(1, {"id": "unit", "lane": "deploy", "at": "three", "span": 2}))
    case(pipe, "span 4 doesn't fit the slots", lambda s: s["scene"]["items"][1].update(span=4))
    case(pipe, "'lint' is not an item declared hidden: true", lambda s: s["simulate"][0].update(add=["lint"]))
    case(pipe, "from and to are the same", lambda s: s["simulate"][1]["send"][0].update(to="lint"))
    case(graph, "parent 'zzz' must come earlier in nodes", lambda s: s["scene"]["nodes"][1].update(parents=["zzz"]))
    case(graph, "row 'feature' is not one of the rows", lambda s: s["scene"]["nodes"][2].update(row="feature"))
    case(graph, "at most two parents", lambda s: s["scene"]["nodes"][4].update(parents=["3f2a1c0", "8b41d7e", "a77e5b3"]))
    case(graph, "pin 'main' points at 'beef'", lambda s: s["simulate"][3]["pins"].update(main="beef"))
    case(graph, "send: needs a ladder or lanes scene", lambda s: s["simulate"][0].update(send=[{"from": "3f2a1c0", "to": "8b41d7e"}]))
    case(outline, "list it right after its parent 'tasks'", lambda s: s["scene"]["nodes"].append({"id": "late", "parent": "tasks"}))
    case(outline, "rows: only a graph has rows", lambda s: s["scene"].update(rows=["main"]))
    case(outline, "pins: {name: tone}, on a graph only", lambda s: s["scene"].update(pins={"x": "ok"}))
    case(table, "refs 'dcim.interfaces': 'dev' is not one of its columns", lambda s: s["scene"]["refs"]["dcim.interfaces"].update(dev="dcim.devices"))
    case(table, "'nowhere' is not one of the tables", lambda s: s["scene"]["refs"]["dcim.interfaces"].update(device="nowhere"))
    case(table, "'name' is the row key", lambda s: s["scene"]["refs"]["dcim.interfaces"].update(name="dcim.devices"))
    long = "every interface of every device in the inventory, with its device"   # 66 characters (#1589)
    case(table, "title is over 60 characters", lambda s: (s["tables"].__setitem__(long, s["tables"].pop("dcim.devices")),
                                                           s["scene"].pop("refs"), s["simulate"][2].pop("mark"), s["simulate"][2].pop("tables")))
    case(table, "row 'r2': 'speed' is not one of its columns", lambda s: s["simulate"][2]["mark"]["dcim.devices"].update(r2={"speed": "ok"}))
    case(table, "rows after step 2 (at most 12)", lambda s: s["simulate"][1]["tables"]["dcim.interfaces"]["set"].extend([[f"x{i}", "r1", "1500"] for i in range(12)]))
    case(table, "a table scene draws the card's tables", lambda s: s.pop("tables") and [st.pop("tables", None) or st.pop("mark", None) for st in s["simulate"]])
    case(ladder, "from and to must be in the scene (dns)", lambda s: s["simulate"][0]["send"][0].update(to="dns"))
    case(ladder, "1 parties (2-6)", lambda s: s["scene"].update(parties=["script"]) or [st.pop("send", None) or st.pop("mark", None) for st in s["simulate"]])
    case(ladder, "17 messages (at most 16)", lambda s: s["simulate"][1].update(send=[{"from": "netbox", "to": "db", "label": "x"}] * 14))
    case(term, "run hl: 'zzz' is not in this step's command or output", lambda s: s["simulate"][0]["run"]["hl"].update(zzz="ok"))
    case(term, "the first run needs a cmd", lambda s: s["simulate"][0]["run"].pop("cmd"))
    case(term, "step 3 run hl: 'zzz' is not in the output above", lambda s: s["simulate"][2]["run"]["hl"].update(zzz="ok"))
    case(term, "step 1 run: the first run needs a cmd", lambda s: s["simulate"][0].update(run={"hl": {"x": "ok"}}))
    case(two, "step 2 run frr hl: 'zzz' is not in the output above", lambda s: s["simulate"][1]["run"].update(frr={"hl": {"zzz": "ok"}}))
    case(term, "14 output lines (at most 12)", lambda s: s["simulate"][1]["run"].update(out="\n".join(["x"] * 14)))
    case(term, "run: needs a terminal scene", lambda s: s.update(scene={"type": "ladder", "parties": ["a", "b"]}))
    case(pair, "a paired scene is two different types", lambda s: s["scene"].__setitem__(0, copy.deepcopy(s["scene"][1])))
    merge = card("A merge and the file it changed")
    case(merge, "pin 'main' points at 'mtu', which is not in the tree scene", lambda s: s["simulate"][1]["pins"].update(main="mtu"))
    case(pair, "pin 'now' points at 'srv1.key', which is not in the lanes scene", lambda s: s["simulate"][1]["pins"].update(now="srv1.key"))
    case(term, "from: one line (at most 100 characters)", lambda s: s["scene"].update(**{"from": "x" * 101}))
    case(term, "step 1 run from: one line", lambda s: s["simulate"][0]["run"].update(**{"from": ""}))
    case(pair, "a paired scene is a list of two scenes", lambda s: s["scene"].append({"type": "terminal"}))
    late = card("A CANCEL crosses the 200 OK")
    case(two, "the two terminals need different ids", lambda s: s["scene"][1].update(id="srl"))
    case(two, "a terminal in a pair of two terminals needs an id", lambda s: s["scene"][0].pop("id"))
    case(two, "step 1 run: 'ios' is not one of the terminals (srl, frr)", lambda s: s["simulate"][0]["run"].update(ios={"cmd": "x"}))
    case(two, "step 2 run: {<terminal id>: {cmd, out, hl}}", lambda s: s["simulate"][1].update(run="x"))
    case(two, "step 2 run: 'cmd' is not one of the terminals", lambda s: s["simulate"][1].update(run={"cmd": "x"}))
    case(two, "step 2 run frr: the first run needs a cmd", lambda s: s["simulate"][0]["run"].pop("frr"))
    case(two, "step 1 run srl hl: 'zzz' is not in this step's command or output", lambda s: s["simulate"][0]["run"]["srl"]["hl"].update(zzz="ok"))
    case(two, "terminal 'srl' needs run: on at least one step", lambda s: s["simulate"][0]["run"].pop("srl"))
    case(two, "a paired scene is two different types, or two terminals", lambda s: s.update(scene=[{"type": "ladder", "parties": ["a", "b"]}, {"type": "ladder", "parties": ["c", "d"]}]))
    case(late, "late: 1-3 (how many rows later the message lands)", lambda s: s["simulate"][1]["send"][0].update(late=4))
    case(late, "late: 1-3", lambda s: s["simulate"][1]["send"][0].update(late=True))
    case(late, "time: a label of 1-16 characters", lambda s: s["simulate"][0]["send"][0].update(time="at nine hundred ms"))
    case(late, "a dropped message never lands; leave out late:", lambda s: s["simulate"][1]["send"][0].update(drop="lost"))
    case(pipe, "time: and late: are for ladder messages", lambda s: s["simulate"][1]["send"][0].update(time="+1 s"))
    return cases


CASES = broken()


@pytest.mark.parametrize("spec, want", CASES, ids=[w for _, w in CASES])
def test_python_catches(spec, want):
    errs = scene.scene_card_errors(spec)
    assert any(want in e for e in errs), errs


def test_js_gives_the_same_errors_as_python():
    js = js_errors([s for s, _ in CASES])
    for (spec, want), j in zip(CASES, js):
        assert j == scene.scene_card_errors(spec), want


def test_validate_names_the_card_and_reading_lessons_accept_a_scene():
    spec = card("A branch and a commit")
    spec["simulate"][0]["run"]["hl"]["zzz"] = "ok"
    errs = core.show_block_errors(spec, set(), {}, set(), reading=True)
    assert errs and all(e.startswith("show 'A branch and a commit': ") for e in errs)
    text = "```show\n" + json.dumps(card("A branch and a commit")) + "\n```\n"
    assert core.show_lint(text, set(), {}, set(), reading=True) == []


def test_sim_state_keeps_marks_pins_hidden_items_messages_and_runs():
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    spec = card("Pull request #1 is merged")
    js = (f"const S = require({json.dumps(str(UI / 'sim.js'))}); const spec = {json.dumps(spec)};"
          "console.log(JSON.stringify([0, 2, 4].map(k => S.stateAt(spec, k))))")
    r = json.loads(subprocess.run([node, "-e", js], capture_output=True, text=True, timeout=20, check=True).stdout)
    assert r[0]["state"]["hidden"] == ["c9d0e12", "a77e5b3", "51ce9aa"] and r[0]["state"]["pins"] == {"main": "8b41d7e", "HEAD": "8b41d7e"}
    assert r[1]["state"]["hidden"] == ["51ce9aa"] and r[1]["changed"]["add"] == ["a77e5b3"]
    assert r[2]["state"]["pins"]["main"] == "51ce9aa" and r[2]["changed"]["pins"] == ["main", "HEAD"]


def test_a_pair_may_be_any_two_types_and_messages_stay_in_one_scene():
    spec = card("A merge and the file it changed")
    assert scene.scene_card_errors(spec) == []
    lad = {"title": "t", "simplifies": "s", "scene": [{"type": "ladder", "parties": ["a", "b"]},
                                                       {"type": "lanes", "lanes": ["x"], "slots": ["s1", "s2"]}],
           "simulate": [{"caption": "c", "send": [{"from": "a", "to": "x.s1"}]}, {"caption": "d"}]}
    errs = scene.scene_card_errors(lad)
    assert any("from and to are in different scenes of the pair" in e for e in errs)
    assert js_errors([lad]) == [errs]


def test_a_terminal_scene_without_from_warns():
    spec = card("A branch and a commit")
    assert scene.warnings(spec) == []
    del spec["scene"]["from"]
    assert scene.warnings(spec) == ["a terminal scene with no from: (say which real run its output comes from)"]
    for st in spec["simulate"]:
        st["run"]["from"] = "auto-gitops-repo-push, git 2.47"
    assert scene.warnings(spec) == []
    assert scene.warnings(card("Two REST calls to NetBox")) == []   # only terminals are warned about
    two = card("The same route on two routers")
    assert scene.warnings(two) == []
    del two["scene"][1]["from"]
    assert scene.warnings(two) == ["a terminal scene with no from: (say which real run its output comes from)"]
    for st in two["simulate"]:
        st["run"]["frr"]["from"] = "ospf-basics, FRR 10.4"
    assert scene.warnings(two) == []


def test_a_run_with_only_hl_moves_the_highlight_and_prints_nothing():
    """#1363: reading one output field by field doesn't print it again at each step."""
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    spec = card("A branch and a commit")
    assert scene.scene_card_errors(spec) == []
    two = card("The same route on two routers")
    two["simulate"].append({"caption": "frr's route again", "run": {"frr": {"hl": {"10.1.2.2": "info"}}}})
    assert scene.scene_card_errors(two) == [] and js_errors([two]) == [[]]
    js = (f"const S = require({json.dumps(str(UI / 'sim.js'))});"
          f"const a = {json.dumps(spec)}, b = {json.dumps(two)};"
          "console.log(JSON.stringify([S.stateAt(a, 3), S.stateAt(b, b.simulate.length)]))")
    r = json.loads(subprocess.run([node, "-e", js], capture_output=True, text=True, timeout=20, check=True).stdout)
    one, pair = r
    assert len(one["state"]["runs"]) == 2 and one["changed"]["runs"] == [1]
    assert one["state"]["runs"][1]["hl"] == {"3 insertions(+)": "info"} and one["state"]["runs"][1]["cmd"].startswith("git commit")
    runs = pair["state"]["runs"]
    i = max(k for k, x in enumerate(runs) if "frr" in x)
    assert pair["changed"]["runs"] == [f"{i}:frr"] and runs[i]["frr"]["hl"] == {"10.1.2.2": "info"} and "cmd" in runs[i]["frr"]
