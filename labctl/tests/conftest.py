"""Shared test setup: labctl's package on the path, recorded router output, a fake lab.

Unit tests never touch a running lab. Router output is recorded once from a real lab into fixtures/
(see fixtures/README.md) and replayed by patching the one function that would run a command.
"""
import os
import shutil
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))   # labctl/, so `import pyite` works

FIXTURES = Path(__file__).parent / "fixtures"


def pytest_sessionstart(session):
    """CI sets PYITE_REQUIRE_NODE=1: the JS engine tests (sim.js, figure.js, viewer-runs.js) skip where
    node is missing, and a runner change must not turn them into silent skips."""
    if os.environ.get("PYITE_REQUIRE_NODE") == "1" and not shutil.which("node"):
        pytest.exit("PYITE_REQUIRE_NODE=1 but node is not on PATH", returncode=1)


def fixture_text(*parts: str) -> str:
    return (FIXTURES.joinpath(*parts)).read_text()


class FakeLink:
    def __init__(self, a, a_if, b, b_if):
        self.a, self.a_if, self.b, self.b_if = a, a_if, b, b_if
        self.id = f"{a}:{a_if}--{b}:{b_if}"


class FakeLab:
    """The parts of a lab object the code under test reads: id, nodes (with kind), links, container()."""

    def __init__(self, lab_id, nodes, links):
        self.id, self.nodes, self.links = lab_id, nodes, links

    def container(self, node):
        return f"nf-test-{node}"


@pytest.fixture(autouse=True)
def fresh_peers_caches():
    """peers.py caches snapshots and address maps per lab id; start every test without them."""
    from pyite import peers
    peers._CACHE.clear(); peers._ADDRS.clear()
    yield
    peers._CACHE.clear(); peers._ADDRS.clear()


@pytest.fixture
def dr_bdr_lab():
    """ospf-adjacencies-dr-bdr: r1, r3 SR Linux; r2, r4 FRR; all on sw1's LAN; r1-r2 direct /31."""
    return FakeLab(
        "ospf-adjacencies-dr-bdr",
        {"r1": {"kind": "srl"}, "r2": {"kind": "frr"}, "r3": {"kind": "srl"}, "r4": {"kind": "frr"},
         "sw1": {"kind": "bridge"}},
        [FakeLink("r1", "e1-1", "sw1", "eth1"), FakeLink("r2", "eth1", "sw1", "eth2"),
         FakeLink("r3", "e1-1", "sw1", "eth3"), FakeLink("r4", "eth1", "sw1", "eth4"),
         FakeLink("r1", "e1-2", "r2", "eth2")],
    )


def lab_yaml_form(lab):
    """The same lab as if its topology were in lab.yaml (packs and labs outside labs/ may still be): labctl
    renders it itself, so render() tests keep covering that path now that course labs have a .clab.yml."""
    from pyite import core
    data = {k: v for k, v in lab.data.items() if k != "_clab"}
    out = core.load_lab_data(lab.path, data)
    out.series = lab.series
    return out


def committed_nodes(lab):
    """A course lab's nodes as containerlab deploys its .clab.yml (defaults and groups merged in)."""
    import yaml

    from pyite import clabsrc
    return clabsrc.merged_nodes(yaml.safe_load(lab.clab_source.read_text()))
