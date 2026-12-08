"""peers.py helpers: state levels, SR Linux interface names, the SR Linux `info` walker.

Example tests for the local-model test writer: one behaviour per test, named for what it checks,
real recorded output where the code reads router output.
"""
import pytest

from conftest import fixture_text
from pyite import peers


@pytest.mark.parametrize("state, want", [
    ("Full", "up"), ("Established", "up"),
    ("2-Way", "steady"),
    ("Down", "down"), ("Idle", "down"), ("Attempt", "down"), ("", "down"),
    ("Init", "progress"), ("ExStart", "progress"), ("Exchange", "progress"), ("Loading", "progress"),
    ("Connect", "progress"), ("Active", "progress"), ("OpenSent", "progress"), ("OpenConfirm", "progress"),
])
def test_level_maps_each_protocol_state(state, want):
    assert peers.level(state) == want


def test_level_ignores_case():
    assert peers.level("FULL") == peers.level("full") == "up"


@pytest.mark.parametrize("srl, lab", [
    ("ethernet-1/1.0", "e1-1"), ("ethernet-1/12.0", "e1-12"), ("ethernet-2/3", "e2-3"),
    ("system0.0", "system0"), ("lo0", "lo0"),
])
def test_srl_if_uses_the_lab_port_name(srl, lab):
    assert peers._srl_if(srl) == lab


def test_blocks_paths_follow_nesting_from_the_first_indent():
    # sr_cli indents its first block too; depth must count from there, or sibling neighbors merge
    leaves = list(peers._blocks(fixture_text("peers", "srl_ospf_neighbors.txt")))
    addr = [(p[-1], v) for p, k, v in leaves if k == "address"]
    assert ("neighbor 10.255.0.2", "10.0.10.2") in addr
    assert ("neighbor 10.255.0.3", "10.0.10.3") in addr
    assert len(addr) == 3   # r1 sees r2, r3 and r4 on the LAN


def test_blocks_strips_quotes_from_values():
    leaves = {k: v for _, k, v in peers._blocks('a {\n    b "x y"\n}\n')}
    assert leaves == {"b": "x y"}


def test_blocks_nested_statistics_stay_under_their_neighbor():
    leaves = list(peers._blocks(fixture_text("peers", "srl_ospf_neighbors.txt")))
    events = [p for p, k, _ in leaves if k == "events"]
    assert events and all(p[-1] == "statistics" and p[-2].startswith("neighbor ") for p in events)
