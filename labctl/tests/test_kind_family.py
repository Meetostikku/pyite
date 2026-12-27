"""A kind with `like:` in images.yaml is a variant of another kind (#1456): frr-snmp is an FRR node."""
from pyite import core


def test_like_merges_the_base_kind():
    k = core.kinds()
    assert k["frr-snmp"]["image"] == "pyite/frr-snmp:latest"
    assert k["frr-snmp"]["run"] == k["frr"]["run"] and k["frr-snmp"]["apply"] == k["frr"]["apply"]
    assert k["frr-snmp"]["views"] == k["frr"]["views"]


def test_family_and_is_frr():
    assert core.family("frr-snmp") == "frr" and core.family("srl") == "srl" and core.family(None) is None
    assert core.is_frr("frr") and core.is_frr("frr-snmp")
    assert not core.is_frr("host") and not core.is_frr("srl") and not core.is_frr("unknown-kind")
