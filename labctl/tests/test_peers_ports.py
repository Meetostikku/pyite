"""peers.ports' parsers: the IP addresses and OSPF areas / IS-IS levels that Layers writes by each port."""
from conftest import fixture_text
from pyite import peers, validation


def test_area_reads_dotted_areas_as_numbers_when_small():
    assert [peers._area(a) for a in ("0.0.0.0", "0.0.0.10", "10.1.1.1", "0")] == ["area 0", "area 10", "area 10.1.1.1", "area 0"]


def test_ip_addrs_keep_prefix_lengths_and_skip_link_local():
    ips = peers._ip_addrs(fixture_text("peers", "frr_ip_addr.json"))
    assert ips["eth1"] == ["10.0.10.2/24"] and ips["eth2"] == ["10.0.1.1/31"]
    assert not any(a.startswith(("fe80", "127.")) for v in ips.values() for a in v)


def test_frr_ospf_interface_areas():
    assert peers._ospf_areas(fixture_text("peers", "frr_ospf_interface.json")) == {"eth1": "area 0", "lo": "area 0"}


def test_srl_ports_addresses_and_areas_by_lab_port_name():
    p = peers._parse_srl_ports(fixture_text("peers", "srl_ports.txt"))
    assert p["e1-1"] == {"ips": ["10.0.10.1/24"], "area": "area 0"}
    assert p["e1-2"] == {"ips": ["10.0.1.0/31"]}   # no OSPF on it
    assert not any(a.lower().startswith("fe80") for v in p.values() for a in v.get("ips", []))


def test_isis_levels_from_adjacency_ends():
    ends = peers._frr("r1", {"ISIS": fixture_text("peers", "frr_isis_neighbor.json")})
    assert peers._isis_levels(ends) == {"eth1": "L2", "eth2": "L2"}
    assert peers._isis_levels([{"proto": "isis", "if": "e1-1", "state": "L1 Up"},
                               {"proto": "isis", "if": "e1-1", "state": "L2 Up"}]) == {"e1-1": "L1·L2"}


def test_lab_yaml_layers_key():
    assert validation.layers_errors(None) == []
    assert validation.layers_errors({"links": "load", "peering": ["ospf", "bfd"], "areas": True}) == []
    errs = validation.layers_errors({"links": "pkts", "peering": ["opsf"], "ips": "yes", "colour": 1})
    assert len(errs) == 4 and "did you mean 'ospf'" in " ".join(errs)
    assert validation.layers_errors([]) and validation.layers_errors({})
