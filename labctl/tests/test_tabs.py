"""Provider tabs (labctl/pyite/tabs/, ADR-0020): the registry, `views: - tabs:` and its validation."""
from types import SimpleNamespace

import pytest

from pyite import tabs


def lab(views, lid="cloud-x-y"):
    return SimpleNamespace(id=lid, data={"views": views}, nodes={"api": {}, "vrouter": {}})


def test_every_provider_is_registered():
    ps = tabs.providers()
    assert {"cloud-path", "cloud-routes", "cloud-flowlogs", "cloud-api"} <= set(ps)
    assert all(p.render in tabs.RENDERERS for p in ps.values())


def test_declared_names_and_options():
    L = lab([{"timeline": "tcp"}, {"tabs": ["cloud-path", {"cloud-routes": {"api": "api"}}]}])
    assert tabs.declared(L) == [("cloud-path", {}), ("cloud-routes", {"api": "api"})]
    assert tabs.declared(lab([{"tabs": "cloud-api"}])) == [("cloud-api", {})]


@pytest.mark.parametrize("views, err", [
    ([{"tabs": ["cloud-nope"]}], "unknown tab cloud-nope"),
    ([{"tabs": ["cloud-path", "cloud-path"]}], "listed twice"),
    ([{"tabs": [{"cloud-path": {"colour": 1}}]}], "has no option colour"),
])
def test_validate_errors(views, err):
    assert any(err in e for e in tabs.validate(lab(views)))


def test_troubleshooting_takes_only_evidence_tabs():
    off = [p for p in tabs.providers().values() if not p.troubleshooting]
    if off:
        errs = tabs.validate(lab([{"tabs": [off[0].id]}], lid="cloud-x-troubleshooting"))
        assert any("off in troubleshooting labs" in e for e in errs)
    ok = [p for p in tabs.providers().values() if p.troubleshooting]
    assert ok and not [e for e in tabs.validate(lab([{"tabs": [ok[0].id]}], lid="cloud-x-troubleshooting"))
                       if "off in troubleshooting" in e]


def test_unknown_tab_query_is_a_tab_error():
    with pytest.raises(tabs.TabError):
        tabs.answer(lab([{"tabs": ["cloud-path"]}]), "cloud-api", {})


def test_listing_survives_a_failing_form(monkeypatch):
    p = tabs.providers()["cloud-routes"]

    def boom(lab, opts):
        raise RuntimeError("the lab is still starting")
    monkeypatch.setattr(p, "form", boom)
    (t,) = tabs.listing(lab([{"tabs": ["cloud-routes"]}]))
    assert t["id"] == "cloud-routes" and t["form"] == [] and "still starting" in t["error"]


def test_a_step_with_views_of_its_own_keeps_the_series_tabs():
    from pyite import core
    lab = core.find_lab("cloud-design-zones-availability-zones")   # its own views: a Runs tab
    assert any("runs" in v for v in lab.data["views"] if isinstance(v, dict))
    assert [p for p, _ in tabs.declared(lab)] == ["cloud-path", "cloud-api"]
