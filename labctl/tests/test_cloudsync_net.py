"""cloudsync's network features (platform agent "net", build-cloud-sync2): network ACLs, managed prefix lists, a
private NAT gateway, transit gateway peering across two regions, IPv6 and the egress-only internet gateway.
The snapshot is a recording from moto 5.2.7 with images/auto/moto-patches applied, two regions joined
(fixtures/cloudsync/net), so these tests need neither moto nor boto3."""
import copy
import json
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
CS = REPO / "images/auto/cloudsync"
FIX = Path(__file__).parent / "fixtures/cloudsync/net"
sys.path.insert(0, str(CS))

from cloudsync import aws, lab, nacl, reconcile  # noqa: E402
from cloudsync.world import Numbers  # noqa: E402


@pytest.fixture
def snap():
    return json.loads((FIX / "snapshot.json").read_text())


@pytest.fixture
def labmap():
    return lab.load(str(FIX / "map.yaml"))


def plan(snap, labmap):
    return reconcile.plan(snap, labmap, Numbers())


def cmds(p, node):
    return "\n".join(c for i in p.nodes.get(node, {}).values() for c in i.apply)


def acl_named(snap, tag):
    return next(a for a in snap["network_acls"] if aws.name(a) == tag)


def subnet_named(snap, tag):
    return next(s for s in snap["subnets"] if aws.name(s) == tag)


# network ACLs ---------------------------------------------------------------------------------------------------

def test_nacl_rules_in_rule_number_order_then_star(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    aid = acl_named(snap, "acl-app")["NetworkAclId"]
    chain = c[c.index(f"chain {nacl.cname(aid)}_in {{"):]
    chain = chain[:chain.index("}")]
    order = [chain.index(f"rule {n} ") for n in (90, 100, 110, 120, 130)] + [chain.index("rule *: deny")]
    assert order == sorted(order)
    assert f'ip saddr 10.20.1.66/32 tcp dport 8080 counter log prefix "nacl:{aid}:in:90" group 2 drop' in chain
    assert "ip saddr 10.20.1.0/24 tcp dport 8080 return" in chain        # allow returns: the other side still runs
    assert "ip saddr 0.0.0.0/0 tcp dport 1024-65535 return" in chain      # stateless: ephemeral ports by rule
    assert "ip6 saddr ::/0 meta l4proto ipv6-icmp return" in chain
    assert "ct state" not in chain


def test_nacl_only_at_the_subnet_edge(snap, labmap):
    """app1 and app2 share a subnet: traffic between them runs no ACL; traffic leaving or entering does."""
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    assert 'iifname { "eth2", "eth3" } oifname != { "eth2", "eth3" } jump' in c
    assert 'oifname { "eth2", "eth3" } iifname != { "eth2", "eth3" } jump' in c
    assert "type filter hook forward priority filter - 5; policy accept;" in c


def test_nacl_default_acl_and_nat_subnet(snap, labmap):
    """Subnets with no explicit association use the VPC's default ACL, a NAT gateway's port is in its subnet, and a
    default ACL of a VPC with IPv6 allows all IPv6 (rule 101), which moto 5.2.7 doesn't list."""
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    default = next(a for a in snap["network_acls"] if a["IsDefault"] and a["VpcId"] == acl_named(snap, "acl-app")[
        "VpcId"])
    assert not any(e.get("Ipv6CidrBlock") for e in default["Entries"])
    assert f'iifname {{ "eth5" }} oifname != {{ "eth5" }} jump {nacl.cname(default["NetworkAclId"])}_out' in c
    assert 'ip6 saddr ::/0 return comment "rule 101 allow: all ::/0"' in c


def test_nacl_custom_acl_with_no_rules_denies(snap, labmap):
    s = copy.deepcopy(snap)
    a = acl_named(s, "acl-app")
    a["Entries"] = [e for e in a["Entries"] if e["Egress"]]
    p, _ = plan(s, labmap)
    c = cmds(p, "vrouter")
    chain = c[c.index(f"chain {nacl.cname(a['NetworkAclId'])}_in {{"):]
    assert chain.split("\n")[1].strip().startswith('counter log prefix "nacl:')


def test_nacl_icmp_type_and_protocol_number():
    m = nacl.match({"CidrBlock": "10.0.0.0/8", "Protocol": "1", "IcmpTypeCode": {"Type": 8, "Code": 0}}, True)
    assert m == "ip saddr 10.0.0.0/8 icmp type 8 icmp code 0"
    assert nacl.match({"CidrBlock": "10.0.0.0/8", "Protocol": "47"}, False) == "ip daddr 10.0.0.0/8 meta l4proto 47"
    assert nacl.match({"CidrBlock": "0.0.0.0/0", "Protocol": "17", "PortRange": {"From": 53, "To": 53}},
                      False) == "ip daddr 0.0.0.0/0 udp dport 53"


def test_nacl_drop_before_security_groups(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    hooks = [x for x in c.split("\n") if "hook forward" in x]
    assert any("priority filter - 5" in h for h in hooks) and any("priority filter;" in h for h in hooks)


# prefix lists ---------------------------------------------------------------------------------------------------

def test_prefix_list_in_a_vpc_route(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    for dst in ("192.168.10.0/24", "172.16.0.0/16"):
        assert f"ip route replace {dst} via 10.255.1.1 dev eth8 table" in c


def test_prefix_list_plain_cidr_wins(snap, labmap):
    s = copy.deepcopy(snap)
    rt = next(r for r in s["route_tables"] if aws.name(r) == "rt-nat")
    rt["Routes"].append({"DestinationCidrBlock": "172.16.0.0/16", "State": "blackhole", "Origin": "CreateRoute"})
    p, _ = plan(s, labmap)
    route = next(i for k, i in p.nodes["vrouter"].items() if k.endswith(" 172.16.0.0/16"))
    assert "blackhole 172.16.0.0/16" in route.apply[0]


def test_prefix_list_in_a_security_group(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    pl = next(x for x in snap["prefix_lists"] if x["PrefixListName"] == "corp")
    sname = pl["PrefixListId"].replace("-", "_")
    assert f"set {sname} {{ type ipv4_addr; flags interval; elements = {{ 172.16.0.0/16, 192.168.10.0/24 }} }}" in c
    assert f"ip saddr @{sname} tcp dport 22 meta mark set" in c


# private NAT gateway --------------------------------------------------------------------------------------------

def test_private_nat_gateway_snat_and_no_public_address(snap, labmap):
    nat = snap["nat_gateways"][0]
    assert nat["ConnectivityType"] == "private" and not any(a.get("PublicIp") for a in nat["NatGatewayAddresses"])
    p, _ = plan(snap, labmap)
    assert "ip addr replace 10.20.4.20/24 dev eth1" in cmds(p, "natgw")
    assert "masquerade" in cmds(p, "natgw")
    assert "elastic IP addresses: none" in p.nodes["igw"]["nft table ip igw"].why
    assert "ip route replace 100.64.0.0/16 via 10.20.4.20 dev eth5 onlink table" in cmds(p, "vrouter")


# transit gateway peering ----------------------------------------------------------------------------------------

def test_tgw_peering_link_and_static_routes_both_sides(snap, labmap):
    p, warnings = plan(snap, labmap)
    aid = snap["tgw_peerings"][0]["TransitGatewayAttachmentId"]
    east, west = p.nodes["hub"], p.nodes["hub2"]
    assert any("ip link set eth5 master rt-east" in c for c in east[f"link eth5 {aid}"].apply)
    assert any("ip link set eth5 master rt-west" in c for c in west[f"link eth5 {aid}"].apply)
    assert "10.40.0.0/16 via 10.255.200.1 dev eth5 onlink table" in cmds(p, "hub")
    assert "10.20.0.0/16 via 10.255.200.0 dev eth5 onlink table" in cmds(p, "hub2")
    assert not any(aid in w for w in warnings), warnings


def test_tgw_peering_pending_carries_nothing(snap, labmap):
    s = copy.deepcopy(snap)
    s["tgw_peerings"][0]["State"] = "pendingAcceptance"
    p, _ = plan(s, labmap)
    assert "10.255.200" not in cmds(p, "hub") and "10.40.0.0/16 via" not in cmds(p, "hub")


def test_tgw_peering_found_by_its_two_gateways(snap, labmap):
    s = copy.deepcopy(snap)
    s["tgw_peerings"][0]["Tags"] = []           # moto drops some attachment tags: fall back to the TGW names
    p, warnings = plan(s, labmap)
    assert "10.40.0.0/16 via 10.255.200.1 dev eth5" in cmds(p, "hub")


def test_snapshot_regions_joins_and_dedupes(monkeypatch):
    calls = []

    def fake(region=None):
        calls.append(region)
        shared = {"TransitGatewayAttachmentId": "tgw-attach-1", "State": "available"}
        return {"tgws": [{"TransitGatewayId": f"tgw-{region}"}], "tgw_peerings": [dict(shared)]}
    monkeypatch.setattr(aws, "snapshot", fake)
    s = aws.snapshot_regions(["us-east-1", "us-west-2"])
    assert calls == ["us-east-1", "us-west-2"]
    assert len(s["tgws"]) == 2 and len(s["tgw_peerings"]) == 1
    monkeypatch.setattr(aws, "snapshot", lambda region=None: {"x": [region]})
    assert aws.snapshot_regions([]) == {"x": [None]}


# IPv6 and the egress-only internet gateway ----------------------------------------------------------------------

def test_ipv6_vm_address_without_layer2(snap, labmap):
    p, _ = plan(snap, labmap)
    eni = next(e for e in snap["enis"] if aws.tag(e, "pyite:node") == "app1")
    a = eni["Ipv6Addresses"][0]["Ipv6Address"]
    assert f"ip addr replace {a}/64 dev eth1 nodad noprefixroute" in cmds(p, "app1")
    assert "ip -6 route replace default via fe80::1 dev eth1" in cmds(p, "app1")
    c = cmds(p, "vrouter")
    assert "ip addr replace fe80::1/64 dev eth2 nodad" in c and f"ip -6 route replace {a}/128 dev eth2" in c
    assert "net.ipv6.conf.all.forwarding=1" in c
    assert 'source/destination check (IPv6)' in c and f'"eth2" . {a}' in c
    assert "default via fe80::1" not in p.nodes["app2"]          # no IPv6 address: no IPv6 route


def test_ipv6_routes_per_route_table(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    assert "ip -6 route replace ::/0 via fe80::2 dev eth7 table" in c       # rt-app -> egress-only gateway
    assert "ip -6 route replace ::/0 via fe80::2 dev eth6 table" in c       # rt-public -> internet gateway
    assert "ip -6 rule add pref 102 iif eth2 lookup" in c and "ip -6 rule add pref 902 iif eth2 blackhole" in c
    v6 = next(v for v in snap["vpcs"] if aws.name(v) == "vpc-a")["Ipv6CidrBlockAssociationSet"][0]["Ipv6CidrBlock"]
    assert f"ip -6 rule add pref 10 to {v6} lookup main" in c


def test_egress_only_gateway_is_stateful_outbound_only(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "eigw")
    v6 = next(v for v in snap["vpcs"] if aws.name(v) == "vpc-a")["Ipv6CidrBlockAssociationSet"][0]["Ipv6CidrBlock"]
    assert f"ip -6 route replace {v6} via fe80::1 dev eth1" in c
    assert 'iifname "eth2" oifname "eth1" ct state established,related accept' in c
    assert 'iifname "eth2" oifname "eth1" counter drop' in c
    assert "ip addr replace fe80::2/64 dev eth1 nodad" in c


def test_internet_gateway_forwards_ipv6_both_ways(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "igw")
    assert "net.ipv6.conf.all.forwarding=1" in c and "via fe80::1 dev eth1" in c
    assert "table ip6" not in c


def test_security_group_ipv6_ranges(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "vrouter")
    assert "ip6 saddr ::/0 tcp dport 80 meta mark set meta mark | 0x00000002" in c
    assert "ip6 saddr ::/0 meta l4proto ipv6-icmp meta mark set" in c


def test_ipv6_off_changes_nothing(snap, labmap):
    """A VPC with no IPv6 block gets no IPv6 items (the IPv4-only labs stay as they were)."""
    s = copy.deepcopy(snap)
    for v in s["vpcs"]:
        v["Ipv6CidrBlockAssociationSet"] = []
    p, _ = plan(s, labmap)
    assert "ip -6" not in cmds(p, "vrouter") and "eni_addrs6" not in cmds(p, "vrouter")
    assert "eigw" not in p.nodes


# the shared plumbing --------------------------------------------------------------------------------------------

def test_map_sections_and_plan_is_stable(snap, labmap):
    assert labmap["regions"] == ["us-east-1", "us-west-2"]
    a = {n: [i.as_dict() for i in its.values()] for n, its in plan(snap, labmap)[0].nodes.items()}
    b = {n: [i.as_dict() for i in its.values()] for n, its in plan(snap, labmap)[0].nodes.items()}
    assert a == b


def test_old_snapshot_without_net_keys_still_plans():
    """A snapshot from before sync2 (no network_acls, prefix_lists, eigws, tgw_peerings keys) plans as before."""
    old = json.loads((FIX.parent / "snapshot.json").read_text())
    for k in ("network_acls", "prefix_lists", "eigws", "tgw_peerings"):
        old.pop(k, None)
    p, _ = reconcile.plan(old, lab.load(str(FIX.parent / "map.yaml")), Numbers())
    assert "chain nacl" not in cmds(p, "vrouter")


def test_moto_patch_03_subnet_ipv6():
    patch = (REPO / "images/auto/moto-patches/03-subnet-ipv6-association-filters.patch").read_text()
    head = patch.split("\n--- a/", 1)[0]
    assert "#1576" in head and "moto 5.2.7" in head
    for f in ("ipv6-cidr-block-association.association-id", "ipv6-cidr-block-association.ipv6-cidr-block",
              "ipv6-cidr-block-association.state"):
        assert f in patch
    assert "patch 03 (#1576)" in (REPO / "images/auto/offline-check.sh").read_text()
    # the recording was made with it: the subnet association state reads back as a plain string
    s = json.loads((FIX / "snapshot.json").read_text())
    st = [a["Ipv6CidrBlockState"]["State"] for x in s["subnets"] for a in x.get("Ipv6CidrBlockAssociationSet", [])]
    assert st and set(st) == {"associated"}


def test_moto_patch_04_ipv6_blocks_in_order(snap):
    patch = (REPO / "images/auto/moto-patches/04-ipv6-blocks-in-order.patch").read_text()
    assert "#1581" in patch.split("\n--- a/", 1)[0] and "patch 04 (#1581)" in (
        REPO / "images/auto/offline-check.sh").read_text()
    # the recording was made with it: the first VPC that asked got the first block
    v6 = [a["Ipv6CidrBlock"] for v in snap["vpcs"] for a in v.get("Ipv6CidrBlockAssociationSet", [])]
    assert v6 == ["2400:6500:1::/56"]


# #1586: traffic entering a VPC from its transit gateway attachment --------------------------------------------

def test_attachment_port_follows_the_attachment_subnet_table(snap, labmap):
    """The recording's own attachment (moto lists its SubnetIds) and an explicit one give the same rule."""
    assert any(a.get("SubnetIds") for a in snap["tgw_vpc_attachments"])
    s = copy.deepcopy(snap)
    att = next(a for a in s["tgw_attachments"] if a["ResourceType"] == "vpc" and a["ResourceId"] == next(
        v["VpcId"] for v in s["vpcs"] if aws.name(v) == "vpc-a"))
    nat_subnet = subnet_named(s, "nat")["SubnetId"]
    s["tgw_vpc_attachments"] = [{"TransitGatewayAttachmentId": att["TransitGatewayAttachmentId"],
                                 "SubnetIds": [nat_subnet], "State": "available"}]
    p, _ = plan(s, labmap)
    item = p.nodes["vrouter"]["rule iif eth8"]
    rt = next(r for r in s["route_tables"] if aws.name(r) == "rt-nat")
    n = Numbers()
    reconcile.plan(s, labmap, n)
    assert f"ip rule add pref 108 iif eth8 lookup {n.get(rt['RouteTableId'], 100)}" in item.apply[0]
    assert "ip rule add pref 908 iif eth8 blackhole" in item.apply[1]
    assert "rt-nat" in item.why and "explicit association" in item.why
    # the local rule still comes first
    assert "ip rule add pref 10 to 10.20.0.0/16 lookup main" in cmds(p, "vrouter")


def test_attachment_without_subnet_data_is_unchanged(snap, labmap):
    s = copy.deepcopy(snap)
    s.pop("tgw_vpc_attachments", None)
    p, _ = plan(s, labmap)
    assert "rule iif eth8" not in p.nodes["vrouter"]


# #1587: a VPN's propagation imports only what its BGP peers sent ------------------------------------------------

def test_vpn_propagation_imports_peer_routes_only():
    old = json.loads((FIX.parent / "snapshot.json").read_text())
    m = lab.load(str(FIX.parent / "map.yaml"))
    att = next(a for a in old["tgw_attachments"] if a.get("ResourceType") == "vpn")
    for rt in old["tgw_route_tables"]:
        rt.setdefault("Propagations", []).append({"TransitGatewayAttachmentId": att["TransitGatewayAttachmentId"],
                                                  "State": "enabled", "ResourceType": "vpn"})
    p, _ = reconcile.plan(old, m, Numbers())
    props = [i for k, i in p.nodes["hub"].items() if k.startswith("vpn propagate")]
    assert props
    c = props[0].apply[0]
    assert "'bgp as-path access-list PYITE-FROM-PEERS deny ^$'" in c
    assert "'match as-path PYITE-FROM-PEERS'" in c
    assert c.index("import vrf route-map PYITE-TGW-PROPAGATION") < c.index("-c 'import vrf tgw")


# #1590: a second VPN connection never renumbers the first, and one BGP router id per VRF ----------------------

def _second_vpn(old, vid):
    a = next(v for v in old["vpn_connections"])
    att = next(x for x in old["tgw_attachments"] if x.get("ResourceType") == "vpn")
    b = dict(copy.deepcopy(a), VpnConnectionId=vid, CustomerGatewayId="cgw-second")
    old["vpn_connections"].append(b)
    old["customer_gateways"].append({"CustomerGatewayId": "cgw-second", "IpAddress": "203.0.113.60", "BgpAsn": "65020",
                                     "State": "available", "Tags": [{"Key": "Name", "Value": "dc2"}]})
    old["tgw_attachments"].append(dict(copy.deepcopy(att), TransitGatewayAttachmentId="tgw-attach-second",
                                       ResourceId=vid))
    return a["VpnConnectionId"]


@pytest.mark.parametrize("second", ["vpn-00000000000000000", "vpn-fffffffffffffffff"])
def test_second_vpn_keeps_the_first_vpns_tunnels(second):
    old = json.loads((FIX.parent / "snapshot.json").read_text())
    m = lab.load(str(FIX.parent / "map.yaml"))
    m["vpn_connections"]["dc2"] = {"port": "eth10", "tunnels": [{"addr": "203.0.113.21"}, {"addr": "203.0.113.22"}]}
    n = Numbers()
    before = reconcile.plan(old, m, n)[0].nodes["hub"]
    first_tunnel = {k: i.as_dict() for k, i in before.items() if k.startswith("vpn tunnel")}
    assert set(first_tunnel) == {"vpn tunnel vpn0t1", "vpn tunnel vpn0t2"}     # the first VPN: index 0, as before
    s = copy.deepcopy(old)
    first = _second_vpn(s, second)
    after = reconcile.plan(s, m, n)[0].nodes["hub"]
    for k, d in first_tunnel.items():
        assert after[k].as_dict() == d, k                                    # unchanged: no undo, no new if_id
    assert "vpn tunnel vpn1t1" in after and "if_id 111" in " ".join(after["vpn tunnel vpn1t1"].apply)
    assert first in after["vpn tunnel vpn0t1"].why
    # one router id for the VRF, the first VPN's; the per-VPN BGP items set none
    rid = [k for k in after if k.startswith("bgp router-id")]
    assert len(rid) == 1 and after[rid[0]].as_dict() == before[rid[0]].as_dict()
    assert not any("bgp router-id" in c for k, i in after.items() if k.startswith("vpn bgp") for c in i.apply)


# #1607: moving a device to another VRF re-applies every route through it ---------------------------------------

def _hub_items(s, m):
    return {k: i.as_dict() for k, i in reconcile.plan(s, m, Numbers())[0].nodes["hub"].items()}


def _order_ok(items):
    ids = list(items)
    for k, d in items.items():
        for c in d["apply"]:
            if c.startswith(": after "):
                owner = " ".join(c.split()[2:-1])          # ": after <owner item id> <digest>"
                assert ids.index(owner) < ids.index(k), (owner, k)


def test_reassociating_an_attachment_reapplies_routes_through_its_link():
    """cloud-transit segmentation: the VPC attachment moves to another route table; the hub enslaves eth1 to the
    new VRF, which deletes every route through eth1, so the route items through eth1 must change too."""
    old = json.loads((FIX.parent / "snapshot.json").read_text())
    m = lab.load(str(FIX.parent / "map.yaml"))
    before = _hub_items(old, m)
    s = copy.deepcopy(old)
    att = next(a for a in s["tgw_attachments"] if a["ResourceType"] == "vpc")["TransitGatewayAttachmentId"]
    rt_a = next(r for r in s["tgw_route_tables"] if aws.name(r) == "tgw-rt-a")
    rt_a["Associations"] = [a for a in rt_a["Associations"] if a["TransitGatewayAttachmentId"] != att]
    after = _hub_items(s, m)
    link = f"link eth1 {att}"
    assert before[link] != after[link]                               # eth1 moves VRF
    route = next(k for k in after if k.endswith(" 10.30.0.0/16"))   # rt-a's propagated route through eth1
    assert before[route] != after[route]                             # so the agent undoes and re-applies it
    assert [c for c in before[route]["apply"] if not c.startswith(":")] == \
           [c for c in after[route]["apply"] if not c.startswith(":")]
    blackhole = next(k for k in after if k.endswith(" 10.99.0.0/16"))
    assert before[blackhole] == after[blackhole]                     # not through eth1: untouched
    _order_ok(after)


def test_moving_a_vpn_tunnel_reapplies_its_static_routes():
    old = json.loads((FIX.parent / "snapshot.json").read_text())
    m = lab.load(str(FIX.parent / "map.yaml"))
    att = next(a for a in old["tgw_attachments"] if a.get("ResourceType") == "vpn")
    rt_a = next(r for r in old["tgw_route_tables"] if aws.name(r) == "tgw-rt-a")
    rt_a["Routes"].append({"DestinationCidrBlock": "192.168.77.0/24", "Type": "static", "State": "active",
                           "TransitGatewayAttachments": [{"TransitGatewayAttachmentId": att["TransitGatewayAttachmentId"],
                                                          "ResourceType": "vpn"}]})
    before = _hub_items(old, m)
    s = copy.deepcopy(old)
    next(a for a in s["tgw_attachments"] if a.get("ResourceType") == "vpn")["Association"] = {
        "TransitGatewayRouteTableId": rt_a["TransitGatewayRouteTableId"], "State": "associated"}
    after = _hub_items(s, m)
    assert before["vpn tunnel vpn0t1"] != after["vpn tunnel vpn0t1"]
    route = next(k for k in after if k.endswith(" 192.168.77.0/24"))
    assert before[route] != after[route] and any(c.startswith(": after vpn tunnel vpn0t1 ") for c in after[route]["apply"])
    _order_ok(after)


def test_moving_a_peering_link_reapplies_its_routes(snap, labmap):
    before = {k: i.as_dict() for k, i in plan(snap, labmap)[0].nodes["hub"].items()}
    s = copy.deepcopy(snap)
    aid = s["tgw_peerings"][0]["TransitGatewayAttachmentId"]
    rt = next(r for r in s["tgw_route_tables"] if aws.name(r) == "rt-east")
    rt["Associations"] = [a for a in rt["Associations"] if a["TransitGatewayAttachmentId"] != aid]
    after = {k: i.as_dict() for k, i in plan(s, labmap)[0].nodes["hub"].items()}
    assert before[f"link eth5 {aid}"] != after[f"link eth5 {aid}"]
    route = next(k for k in after if k.endswith(" 10.40.0.0/16"))
    assert before[route] != after[route]


def test_dependency_marker_is_stable_and_a_no_op(snap, labmap):
    a = {k: i.as_dict() for k, i in plan(snap, labmap)[0].nodes["hub"].items()}
    b = {k: i.as_dict() for k, i in plan(snap, labmap)[0].nodes["hub"].items()}
    assert a == b
    marks = [c for d in a.values() for c in d["apply"] if c.startswith(": after ")]
    assert marks and all(c.count(":") == 1 for c in marks)        # `: words` only: sh runs nothing
