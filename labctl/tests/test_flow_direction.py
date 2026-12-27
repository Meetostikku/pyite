"""Which way a frame crossed a link (#46): routed frames leave with an SVI or gateway MAC, and encapsulated
frames carry two source MACs."""
from types import SimpleNamespace as NS

from pyite import flows

A_ETH, B_ETH = "aa:00:00:00:00:01", "bb:00:00:00:00:01"
A_SVI, B_SVI = "aa:00:00:00:00:99", "bb:00:00:00:00:99"
ANYCAST = "00:00:5e:00:01:01"


def direction():
    lab = NS(nodes={"leaf": {}, "host": {}, "leaf2": {}},
             links=[NS(a="leaf", b="host", a_if="eth3", b_if="eth1"), NS(a="leaf2", b="host", a_if="eth3", b_if="eth2")])
    macs = {("leaf", "eth3"): {A_ETH}, ("host", "eth1"): {B_ETH}, ("leaf2", "eth3"): {"cc:00:00:00:00:01"},
            ("host", "eth2"): {"bb:00:00:00:00:02"},
            ("leaf", "*"): {A_ETH, A_SVI, ANYCAST}, ("host", "*"): {B_ETH, B_SVI}, ("leaf2", "*"): {ANYCAST}}
    return flows.Direction(lab, macs), lab.links[0]


def test_link_macs_still_decide_first():
    d, link = direction()
    assert d(link, A_ETH, {A_ETH}, {B_ETH}) == "ab"
    assert d(link, B_ETH, {A_ETH}, {B_ETH}) == "ba"


def test_routed_frame_from_an_svi_mac():
    d, link = direction()
    assert d(link, A_SVI, {A_ETH}, {B_ETH}, B_ETH) == "ab"    # leaf routes into the host's subnet
    assert d(link, B_SVI, {A_ETH}, {B_ETH}, A_SVI) == "ba"


def test_anycast_gateway_mac_is_ambiguous_so_the_destination_decides():
    d, link = direction()
    assert d(link, ANYCAST, {A_ETH}, {B_ETH}, B_ETH) == "ab"  # gateway MAC on both leaves: who it's addressed to
    assert d(link, "de:ad:00:00:00:01", {A_ETH}, {B_ETH}, A_SVI) == "ba"


def test_encapsulated_frame_uses_the_outer_mac():
    assert flows._first(f"{B_ETH},de:ad:be:ef:00:01") == B_ETH
    d, link = direction()
    assert d(link, flows._first(f"{B_ETH},de:ad:be:ef:00:01"), {A_ETH}, {B_ETH}) == "ba"
