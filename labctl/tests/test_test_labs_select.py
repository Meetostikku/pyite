"""scripts/test-labs.py picks labs by exact id unless --prefix is given (Gitea #253)."""
import importlib.util
from types import SimpleNamespace

import pytest

from pyite import core

spec = importlib.util.spec_from_file_location("test_labs_script", core.REPO / "scripts" / "test-labs.py")
tl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tl)


def lab(id, module="08-bgp", series=None, aliases=()):
    return SimpleNamespace(id=id, reading=False, series={"id": series} if series else None,
                           data={"module": module, "aliases": list(aliases)})


@pytest.fixture
def labs(monkeypatch):
    all_ = [lab("bgp-ebgp"), lab("bgp-ebgp-frr", "08-bgp-frr"),
            lab("ospf-adj-hellos", "06-ospf", "ospf-adj"), lab("ospf-adj-dr", "06-ospf", "ospf-adj"),
            lab("ospf-adj-hellos-frr", "06-ospf-frr", "ospf-adj-frr"), lab("inet-x", "09-edge", aliases=["old-x"])]
    monkeypatch.setattr(tl.core, "all_labs", lambda: all_)


def ids(groups):
    return sorted(l.id for _, ls in groups for l in ls)


def test_an_id_selects_only_that_lab(labs):
    assert ids(tl.selected(["bgp-ebgp"])) == ["bgp-ebgp"]


def test_a_series_id_selects_its_steps_not_its_frr_twin(labs):
    assert ids(tl.selected(["ospf-adj"])) == ["ospf-adj-dr", "ospf-adj-hellos"]


def test_a_module_and_an_alias_match_exactly(labs):
    assert ids(tl.selected(["06-ospf"])) == ["ospf-adj-dr", "ospf-adj-hellos"]
    assert ids(tl.selected(["old-x"])) == ["inet-x"]
    assert tl.selected(["bgp-eb"]) == []


def test_prefix_is_the_old_behaviour(labs):
    assert ids(tl.selected(["bgp-ebgp"], prefix=True)) == ["bgp-ebgp", "bgp-ebgp-frr"]
    assert ids(tl.selected(["06-ospf"], prefix=True)) == ["ospf-adj-dr", "ospf-adj-hellos", "ospf-adj-hellos-frr"]


def test_no_argument_selects_every_lab(labs):
    assert len(ids(tl.selected([]))) == 6
