"""ICD §6.5 play actions added for the narrated videos: zoom, capture, highlight, until."""
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core

LAB = SimpleNamespace(nodes={"r1": {}, "r2": {}}, path=Path("/nonexistent"), data={})
ENDS = {"r1:eth1", "r2:eth1"}


def errs(body, rest=""):
    return core._play_errors(LAB, body, rest, ENDS)


@pytest.mark.parametrize("body, rest", [
    ("zoom: next\n", "```figure\ntype: header\n```\n"),
    ("zoom: next\n", "```mermaid\nflowchart LR\n```\n"),
    ("zoom: next\n", "| a | b |\n|---|---|\n| 1 | 2 |\n"),
    ("zoom: next\n", "```on:r1\nshow ip ospf neighbor\n```\n"),
    ("run: next\nhighlight: Full/DR\n", "```on:r1\nshow ip ospf neighbor\n```\n"),
    ("run: next\nhighlight: [Full/DR, 2-Way]\n", "```on:r1\nshow ip ospf neighbor\n```\n"),
    ("capture: {link: r2:eth1, filter: proto 89}\n", ""),
    ("until: {node: r1, cmd: show ip ospf neighbor, match: 'Full/', timeout: 60}\n", ""),
])
def test_valid(body, rest):
    assert errs(body, rest) == []


@pytest.mark.parametrize("body, rest, want", [
    ("zoom: next\n", "Just prose.\n", "no figure, diagram, table or code block follows"),
    ("zoom: next\n", "```show\ntitle: x\n```\n", "no figure, diagram, table or code block follows"),
    ("zoom: next\n", "text\n```play\nsay: x\n```\n```figure\nx\n```\n", "no figure"),   # past the next step
    ("zoom: figure\n", "```figure\nx\n```\n", "zoom is 'next'"),
    ("highlight: Full\n", "", "needs run: next"),
    ("run: next\nhighlight: []\n", "```on:r1\nx\n```\n", "a text, or a list of texts"),
    ("capture: {link: r3:eth9}\n", "", "capture must be"),
    ("capture: r2:eth1\n", "", "capture must be"),
    ("until: {node: r9, cmd: x, match: y}\n", "", "until node 'r9'"),
    ("until: {node: r1, cmd: x, match: '('}\n", "", "not a regular expression"),
    ("until: {node: r1, match: y}\n", "", "until must be"),
    ("until: {node: r1, cmd: x, match: y, timeout: 0}\n", "", "1 to 600"),
])
def test_invalid(body, rest, want):
    assert any(want in e for e in errs(body, rest)), errs(body, rest)


def errs_before(body, before, rest=""):
    return core._play_errors(LAB, body, rest, ENDS, before)


def test_zoom_prev_looks_at_its_own_stretch():
    own = "```play\nsay: a\n```\nText.\n```mermaid\nstateDiagram-v2\n```\nMore.\n"
    assert errs_before("zoom: prev\n", own) == []
    old = "```mermaid\nstateDiagram-v2\n```\n```play\nsay: a\n```\nOnly text.\n"
    assert any("zoom: prev, but no" in e for e in errs_before("zoom: prev\n", old))


def test_zoom_same_needs_a_zooming_step_before():
    fig = "```mermaid\nstateDiagram-v2\n```\n"
    assert errs_before("zoom: same\n", fig + "```play\nsay: a\nzoom: prev\n```\nText.\n") == []
    assert any("zoom: same, but" in e for e in errs_before("zoom: same\n", fig + "```play\nsay: a\n```\nText.\n"))
    assert any("zoom: same, but" in e for e in errs_before("zoom: same\n", "Text.\n"))


@pytest.mark.parametrize("body, ok", [
    ("view: topology\n", True), ("view: checks\n", True), ("view: workbook\n", False),
    ("zoom: prev\nmark: TwoWay\n", True), ("zoom: prev\nmark: [~, Down, Init]\n", True), ("zoom: prev\nmark: [~, [DR, Backup]]\n", True), ("zoom: prev\nmark: [[]]\n", False),
    ("mark: Down\n", True), ("zoom: prev\nmark: []\n", False), ("zoom: prev\nmark: {a: 1}\n", False),
])
def test_view_and_mark(body, ok):
    e = errs_before(body, "```figure\nx\n```\n")
    assert (e == []) == ok, e


CARD = "```show\ntitle: t\nsimulate:\n  - caption: one\n  - caption: two\n  - caption: three\n```\n"


@pytest.mark.parametrize("body, rest, ok", [
    ("show: next\ncard: [0, 1, ~, 3]\n", CARD, True),
    ("show: next\ncard: 2\n", CARD, True),
    ("show: next\nview: card\ncard: [~, 1]\n", CARD, True),
    ("show: next\ncard: [1, 4]\n", CARD, False),                       # past the last step
    ("show: next\ncard: [-1]\n", CARD, False),
    ("show: next\ncard: [one]\n", CARD, False),
    ("show: next\ncard: []\n", CARD, False),
    ("card: [1]\n", CARD, False),                                     # needs show:
    ("show: t\ncard: [0, 2]\n", CARD, True),                         # a card by its title
    ("show: nope\n", CARD, False),
    ("show: next\ncard: [1]\n", "```show\ntitle: t\nsimulate:\n  - {from: r1, to: r2}\n```\n", False),   # no captioned steps
])
def test_card(body, rest, ok):
    e = errs(body, rest)
    assert (e == []) == ok, e
