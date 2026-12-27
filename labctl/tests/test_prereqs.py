"""Prerequisites as data (Gitea #1478): requires: in module.yaml and lab.yaml, resolved for the UI and
checked by validate (targets exist, no cycles). Fixture trees only, never labs/."""
import pytest

from pyite import checkins, core, prereqs
from test_uid_layout import lab, module, reload, series


@pytest.fixture
def tree(tmp_path, monkeypatch):
    labs, packsd = tmp_path / "labs", tmp_path / "packs"
    labs.mkdir(); packsd.mkdir()
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", packsd)
    monkeypatch.setattr(checkins, "DIR", labs / "_checkins")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    (labs / "areas.yaml").write_text("areas:\n  - id: networking\n    title: Networking\n    modules: [ip, bgp, dhcp]\n"
                                     "  - id: identity\n    title: Identity\n    modules: [ldap]\n")
    module(labs / "ip", "ip", ["dhcp", "dns"], extra="aliases: [03-ip]\n")
    lab(labs / "ip" / "dhcp")
    lab(labs / "ip" / "dns")
    module(labs / "bgp", "bgp", ["ebgp"], extra="after: ip\n")
    orig = lab(labs / "bgp" / "ebgp")
    module(labs / "bgp-frr", "bgp", ["ebgp"], extra="id_suffix: frr\n")
    lab(labs / "bgp-frr" / "ebgp", extra=f"variant_of: {orig}\n")
    module(labs / "dhcp", "dhcp", ["relay"])
    series(labs / "dhcp" / "relay", ["one", "two"])
    module(labs / "ldap", "ldap", ["primer", "bind"], extra="requires: [03-ip, bgp-ebgp-frr]\n")
    lab(labs / "ldap" / "primer")
    lab(labs / "ldap" / "bind", extra="requires: ip-dns\n")
    reload()
    return labs


def by_id(i):
    return next(x for x in core.all_labs(include_off=True) if x.id == i)


def test_resolved_for_the_ui(tree):
    s = by_id("ldap-bind").summary()
    # an alias resolves to the module key, an FRR version to its original; after: is a prerequisite too
    assert s["module_requires"] == [{"kind": "module", "ref": "ip"}, {"kind": "lab", "ref": "bgp-ebgp"}]
    assert s["requires"] == [{"kind": "lab", "ref": "ip-dns"}]
    assert by_id("bgp-ebgp").summary()["module_requires"] == [{"kind": "module", "ref": "ip"}]
    assert by_id("ip-dhcp").summary()["requires"] == [] and by_id("ip-dhcp").summary()["module_requires"] == []
    assert not core.LAYOUT and not [e for e in core.validate(by_id("ldap-bind")) if "requires" in e]


def test_unknown_target(tree):
    (tree / "ldap" / "module.yaml").write_text((tree / "ldap" / "module.yaml").read_text()
                                               .replace("requires: [03-ip, bgp-ebgp-frr]", "requires: [nope]"))
    (tree / "ldap" / "bind" / "lab.yaml").write_text((tree / "ldap" / "bind" / "lab.yaml").read_text()
                                                     .replace("requires: ip-dns", "requires: [ip-dnz]"))
    reload()
    assert core.LAYOUT["ldap"] == ["module.yaml: requires 'nope' is not a module or lesson"]
    assert "requires 'ip-dnz' is not a module or lesson" in core.validate(by_id("ldap-bind"))


def test_self_and_bad_shape(tree):
    (tree / "ldap" / "module.yaml").write_text((tree / "ldap" / "module.yaml").read_text()
                                               .replace("requires: [03-ip, bgp-ebgp-frr]", "requires: [ldap, ldap-primer]"))
    (tree / "ip" / "dns" / "lab.yaml").write_text((tree / "ip" / "dns" / "lab.yaml").read_text() + "requires: {a: 1}\n")
    reload()
    assert core.LAYOUT["ldap"] == ["module.yaml: requires 'ldap' is this module itself",
                                   "module.yaml: requires 'ldap-primer', a lesson of this module (its labs: order sets that)"]
    assert any("requires must be" in e for e in core.validate(by_id("ip-dns")))


def test_cycle_between_modules(tree):
    (tree / "ip" / "module.yaml").write_text((tree / "ip" / "module.yaml").read_text() + "requires: ldap\n")
    reload()
    assert core.LAYOUT["ip"] == ["requires: a cycle, ip → ldap → ip"]


def test_cycle_through_a_lesson(tree):
    # ldap needs the lesson ip-dns; ip-dhcp (so module ip) needs ldap: ip-dns inherits ip's prerequisites
    (tree / "ip" / "dhcp" / "lab.yaml").write_text((tree / "ip" / "dhcp" / "lab.yaml").read_text() + "requires: ldap-primer\n")
    reload()
    errs = [e for v in core.LAYOUT.values() for e in v] + [e for l in core.all_labs(include_off=True)
                                                            for e in core.validate(l)]
    assert any(e.startswith("requires: a cycle") for e in errs), errs


def test_cycles_finds_the_short_loop():
    e = {"m:a": {"m:b"}, "m:b": {"m:c", "m:a"}, "m:c": {"m:a"}, "m:d": {"m:a"}}
    assert prereqs._cycles(e) == [["m:a", "m:b"]]
    assert prereqs._cycles({"m:a": {"m:a"}}) == [["m:a"]]
    assert prereqs._cycles({"m:a": {"m:b"}, "m:b": set()}) == []


def test_a_series_is_a_target(tree):
    (tree / "ldap" / "primer" / "lab.yaml").write_text((tree / "ldap" / "primer" / "lab.yaml").read_text() + "requires: dhcp-relay\n")
    reload()
    assert by_id("ldap-primer").summary()["requires"] == [{"kind": "series", "ref": "dhcp-relay"}]
    assert not [e for e in core.validate(by_id("ldap-primer")) if "requires" in e]
    # a step can't need its own series
    (tree / "dhcp" / "relay" / "two" / "lab.yaml").write_text((tree / "dhcp" / "relay" / "two" / "lab.yaml").read_text() + "requires: dhcp-relay\n")
    reload()
    assert "requires 'dhcp-relay', this lesson's own series" in core.validate(by_id("dhcp-relay-two"))
