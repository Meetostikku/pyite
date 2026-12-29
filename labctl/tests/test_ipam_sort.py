"""core.ipam sorts a plan that mixes IPv4 and IPv6 prefixes (#2773)."""
from types import SimpleNamespace

from pyite import core


def test_ipam_mixed_versions_sort_v4_then_v6():
    lab = SimpleNamespace(data={"ipam": [
        {"prefix": "2001:db8:1::/64", "use": "lan"},
        {"prefix": "192.168.2.0/24", "use": "lan"},
        {"prefix": "10.0.0.0/31"},
        {"prefix": "2001:db8::1/128"},
    ]}, nodes={})
    out = core.ipam(lab, live=False)
    assert [e["prefix"] for e in out] == ["10.0.0.0/31", "192.168.2.0/24", "2001:db8::1/128", "2001:db8:1::/64"]
    assert [e["use"] for e in out] == ["p2p", "lan", "loopback", "lan"]
