"""cloudsync's inspection features (platform agent "inspect", build-cloud-sync2): application and network load
balancers (HAProxy), a gateway load balancer with Geneve to two appliances and its endpoint, ingress routing (an edge
route table), VPC flow logs, traffic mirroring, and transit gateway appliance mode with per-zone links.
The snapshot is a recording from moto 5.2.7 with images/auto/moto-patches applied (fixtures/cloudsync/inspect), so
these tests need neither moto nor boto3."""
import copy
import importlib.util
import json
import socket
import struct
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
CS = REPO / "images/auto/cloudsync"
FIX = Path(__file__).parent / "fixtures/cloudsync/inspect"
sys.path.insert(0, str(CS))

from cloudsync import aws, flowlogs, lab, lb, mirror, reconcile  # noqa: E402
from cloudsync.world import Numbers  # noqa: E402


@pytest.fixture
def snap():
    return json.loads((FIX / "snapshot.json").read_text())


@pytest.fixture
def labmap():
    return lab.load(str(FIX / "map.yaml"))


def plan(snap, labmap):
    return reconcile.plan(snap, labmap, Numbers())


def items(p, node):
    return p.nodes.get(node, {})


def cmds(p, node):
    return "\n".join(c for i in items(p, node).values() for c in i.apply)


def named(snap, key, tag):
    return next(x for x in snap[key] if aws.name(x) == tag)


# load balancers -------------------------------------------------------------------------------------------------
def test_alb_node_per_zone_is_a_vm_in_its_subnet(snap, labmap):
    p, _ = plan(snap, labmap)
    a, b = cmds(p, "lb-a"), cmds(p, "lb-b")
    assert "ip addr replace 10.20.1.50/24 dev eth1" in a and "default via 10.20.1.1" in a
    assert "ip addr replace 10.20.2.50/24 dev eth1" in b
    r = cmds(p, "vra")
    assert "ip route replace 10.20.1.50/32 dev eth6" in r and "ip route replace 10.20.2.50/32 dev eth7" in r


def test_alb_haproxy_http_with_health_checks_and_cross_zone(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "lb-a")
    assert "bind 10.20.1.50:80" in c and "mode http" in c and "option forwardfor" in c
    assert "option httpchk GET /health" in c and "http-check expect rstatus ^(2[0-9][0-9])$" in c
    assert "default-server inter 5s fall 2 rise 2" in c
    # an application load balancer is always cross-zone: both zones' targets on each node
    assert "server 10.20.11.10 10.20.11.10:80 check" in c and "server 10.20.12.10 10.20.12.10:80 check" in c
    assert "haproxy -c -q -f /etc/haproxy/cs-web-alb.cfg" in c


def test_nlb_tcp_and_cross_zone_off_by_default(snap, labmap):
    p, _ = plan(snap, labmap)
    c = cmds(p, "nlb")
    assert "mode tcp" in c and "bind 10.20.2.60:8080" in c and "timeout client 350s" in c
    assert "10.20.12.10:8080" in c and "10.20.11.10:8080" not in c         # nlb's node is in us-east-1b only
    s = copy.deepcopy(snap)
    named_lb = next(x for x in s["load_balancers"] if x["LoadBalancerName"] == "app-nlb")
    named_lb["Attributes"]["load_balancing.cross_zone.enabled"] = "true"
    p, _ = plan(s, labmap)
    assert "10.20.11.10:8080" in cmds(p, "nlb")


def test_lb_security_group_members_include_the_lb_address(snap, labmap):
    """A target's rule "source sg-alb" must match the load balancer node, so the node is a member of sg-alb."""
    p, _ = plan(snap, labmap)
    t = cmds(p, "vra")
    alb = next(g["GroupId"] for g in snap["security_groups"] if g["GroupName"] == "alb")
    assert f"m_{alb.replace('-', '_')} {{ type ipv4_addr; elements = {{ 10.20.1.50, 10.20.2.50 }} }}" in t


def test_lb_without_security_group_is_not_filtered(snap, labmap):
    p, _ = plan(snap, labmap)
    t = cmds(p, "vra")
    assert 'iifname "eth8" jump eth8_out' not in t and "chain eth8_in" not in t       # app-nlb: no SG
    assert 'iifname "eth6" jump eth6_out' in t                                          # web-alb: sg-alb


def test_lb_summary_file(snap, labmap):
    p, _ = plan(snap, labmap)
    f = p.files["lb-web-alb.txt"]
    assert "DNS name web-alb-1.us-east-1.elb.amazonaws.com" in f and "node lb-b  10.20.2.50" in f
    assert "listener HTTP 80 -> tg-web" in f


def test_https_listener_warns(snap, labmap):
    s = copy.deepcopy(snap)
    alb = next(x for x in s["load_balancers"] if x["LoadBalancerName"] == "web-alb")
    alb["Listeners"][0]["Protocol"] = "HTTPS"
    _, warnings = plan(s, labmap)
    assert any("HTTPS listener on 80 isn't modeled" in w for w in warnings)


# gateway load balancer -------------------------------------------------------------------------------------------
def test_gwlb_geneve_to_each_appliance(snap, labmap):
    p, _ = plan(snap, labmap)
    g = cmds(p, "gwlb")
    assert "type geneve id 1 remote 10.40.1.20 dstport 6081" in g
    assert "type geneve id 1 remote 10.40.1.21 dstport 6081" in g
    assert "ip rule add pref 6101 fwmark 1/0xff lookup 6101" in g
    for node, k in (("fwa", 1), ("fwb", 2)):
        a = cmds(p, node)
        assert "ip link add gnv0 type geneve id 1 remote 10.40.1.10 dstport 6081" in a
        assert "lladdr 02:00:a9:fe:00:01 dev gnv0" in a and "iif gnv0 lookup 61" in a


def test_gwlb_outer_packets_to_the_appliances_skip_the_mark_rules(snap, labmap):
    # #1676: the outer Geneve packet carries the inner packet's mark; a rule before the fwmark ones sends each
    # appliance's own address by the main table, so it can't loop back into its tunnel
    p, _ = plan(snap, labmap)
    g = cmds(p, "gwlb")
    for k, ip in ((1, "10.40.1.20"), (2, "10.40.1.21")):
        rule = f"ip rule add pref {6000 + k} to {ip} lookup main"
        assert rule in g
        assert 6000 + k < 6100 + k and f"ip rule add pref {6100 + k} fwmark {k}/0xff" in g
    undo = items(p, "gwlb")["geneve gnv1 10.40.1.20"].undo
    assert "ip rule del pref 6001" in undo


def test_gwlb_flow_sticks_to_one_appliance_both_ways(snap, labmap):
    p, _ = plan(snap, labmap)
    nft = items(p, "gwlb")["nft table ip gwlb"].apply[0]
    assert "ct mark set jhash ip saddr . ip daddr . meta l4proto . th sport . th dport mod 2 map { 0 : 1, 1 : 2 }" in nft
    assert 'iifname "eth2" ct state new jump pick' in nft
    assert 'iifname "eth2" meta mark set ct mark and 0x0f' in nft          # to the flow's appliance, either way
    assert 'iifname "gnv*" meta mark set ct mark and 0xf0' in nft          # back out by the flow's endpoint
    assert "fwmark 0x10/0xff lookup 6201" in cmds(p, "gwlb")
    assert "default via 10.20.9.1 dev eth2 onlink table 6201" in cmds(p, "gwlb")


def test_gwlb_endpoint_has_no_default_route_and_no_source_check(snap, labmap):
    p, _ = plan(snap, labmap)
    assert "ip route replace default via 10.20.9.1 dev eth2" not in [c for i in items(p, "gwlb").values()
                                                                     for c in i.apply]
    assert "ip route replace default via 10.40.1.1 dev eth1" in cmds(p, "gwlb")
    t = cmds(p, "vra")
    assert 'set srcdst_check_off { type ifname; elements = { "eth10", "eth4" } }' in t


# ingress routing ---------------------------------------------------------------------------------------------------
def test_edge_route_table_comes_before_the_local_rule(snap, labmap):
    p, _ = plan(snap, labmap)
    it = items(p, "vra")["rule iif eth9"]
    assert "edge association" in it.why and "ip rule add pref 5 iif eth9 lookup" in it.apply[0]
    t = cmds(p, "vra")
    assert "10.20.11.0/24 via 10.20.21.10 dev eth4 onlink table" in t        # to the appliance's ENI
    assert "10.20.12.0/24 via 10.20.9.10 dev eth10 onlink table" in t        # to the GWLB endpoint (GatewayId vpce-)


# flow logs ---------------------------------------------------------------------------------------------------------
def test_flow_log_ports_and_reader(snap, labmap):
    p, _ = plan(snap, labmap)
    its = items(p, "vra")
    conf = its["flow log ports"].apply[0]
    doc = json.loads(conf.split("<<'JSON'\n", 1)[1].rsplit("\nJSON", 1)[0])
    web1 = next(e for e in snap["enis"] if e["PrivateIpAddress"] == "10.20.11.10")["NetworkInterfaceId"]
    assert doc["ports"]["eth1"]["eni"] == web1
    fl = {f["traffic"]: f for f in doc["ports"]["eth1"]["flowlogs"]}
    assert set(fl) == {"ALL", "REJECT"}                                      # the VPC's and web1's own
    assert fl["ALL"]["dest"] == {"type": "cloud-watch-logs", "group": "vpc-a-flows"}
    assert fl["REJECT"]["fields"][-1] == "flow-direction" and fl["REJECT"]["dest"]["bucket"] == "flowlogs-a"
    assert "eth3" in doc["ports"] and "eth5" in doc["ports"]                 # every ENI in the VPC
    assert 'iifname @fl_ports log group 2 snaplen 128 prefix "acc"' in its["nft table inet flowlog"].apply[0]
    assert "priority filter + 10" in its["nft table inet flowlog"].apply[0]
    assert "pyite-flowlogd" in its["flow log reader"].apply[-1]


def test_security_group_drops_are_logged_with_port_and_way(snap, labmap):
    p, _ = plan(snap, labmap)
    t = cmds(p, "vra")
    assert 'log group 2 prefix "sg:eth1:in" counter drop comment "web1: no security group rule allows it inbound"' in t
    assert 'log group 2 prefix "sg:eth1:out" counter drop' in t
    s = copy.deepcopy(snap)
    s["flow_logs"] = []
    p, _ = plan(s, labmap)
    assert 'prefix "sg:' not in cmds(p, "vra") and "flow log reader" not in items(p, "vra")


def flowlogd():
    spec = importlib.util.spec_from_file_location("flowlogd", CS / "cloudsync/flowlogd.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def tcp(src, dst, sport, dport, flags=0x02, size=60):
    ip = struct.pack(">BBHHHBBH4s4s", 0x45, 0, size, 0, 0, 64, 6, 0, socket.inet_aton(src), socket.inet_aton(dst))
    return ip + struct.pack(">HHIIBBHHH", sport, dport, 0, 0, 0x50, flags, 0, 0, 0)


CONF = {"window": 10, "ports": {
    "eth3": {"eni": "eni-client", "account": "123456789012", "vpc": "vpc-1", "subnet": "subnet-1",
             "flowlogs": [{"id": "fl-1", "traffic": "ALL", "fields": []}]},
    "eth1": {"eni": "eni-web", "account": "123456789012", "vpc": "vpc-1", "subnet": "subnet-2",
             "flowlogs": [{"id": "fl-1", "traffic": "ALL", "fields": []},
                          {"id": "fl-2", "traffic": "REJECT", "fields": ["version", "interface-id", "action",
                                                                         "flow-direction", "tcp-flags"]}]}}}


def test_flow_records_v2_accept_and_reject():
    d = flowlogd()
    f = d.Flows(CONF)
    syn = d.parse_packet(tcp("10.20.1.10", "10.20.11.10", 40000, 80))
    assert syn == ("IPv4", 6, "10.20.1.10", "10.20.11.10", 40000, 80, 60, 2)
    f.seen("acc", "eth3", "eth1", syn, 1000.0)
    f.seen("acc", "eth3", "eth1", syn, 1003.0)
    synack = d.parse_packet(tcp("10.20.11.10", "10.20.1.10", 80, 40000, flags=0x12))
    f.seen("nacl:acl-1:out:100", "eth1", "eth3", synack, 1004.0)            # the reply leaves web1's subnet: dropped
    recs = f.records()
    lines = {(r["flowlog"], r["eni"], r["line"].split()[-2]): r["line"] for r in recs}
    assert lines[("fl-1", "eni-client", "ACCEPT")] == \
        "2 123456789012 eni-client 10.20.1.10 10.20.11.10 40000 80 6 2 120 1000 1003 ACCEPT OK"
    assert lines[("fl-1", "eni-web", "REJECT")] == \
        "2 123456789012 eni-web 10.20.11.10 10.20.1.10 80 40000 6 1 60 1004 1004 REJECT OK"
    assert ("fl-2", "eni-web", "egress") in {(r["flowlog"], r["eni"], r["line"].split()[3]) for r in recs}
    assert not [r for r in recs if r["flowlog"] == "fl-2" and "ACCEPT" in r["line"]]   # a REJECT-only flow log
    assert f.records() == []                                                           # the window starts again


def test_flow_records_attribute_drops_to_the_right_interface():
    d = flowlogd()
    f = d.Flows(CONF)
    syn = d.parse_packet(tcp("10.20.1.10", "10.20.11.10", 40001, 22))
    f.seen("sg:eth1:in", "eth3", "eth1", syn, 50.0)          # web1's security group drops it inbound
    recs = f.records()
    got = sorted((r["flowlog"], r["eni"], r["line"].split()[-2] if r["flowlog"] == "fl-1" else r["line"])
                 for r in recs)
    assert got == [("fl-1", "eni-client", "ACCEPT"), ("fl-1", "eni-web", "REJECT"),
                   ("fl-2", "eni-web", "5 eni-web REJECT ingress 2")]
    f.seen("sg:eth3:out", "eth3", "eth1", syn, 60.0)         # the client's own group drops it outbound
    assert [(r["eni"], r["line"].split()[-2]) for r in f.records() if r["flowlog"] == "fl-1"] == \
        [("eni-client", "REJECT")]


def test_flow_records_custom_format_on_an_appliance():
    """srcaddr/dstaddr are the interface's own address where the packet's aren't; pkt-* keep the packet's (AWS)."""
    d = flowlogd()
    fields = "version interface-id srcaddr pkt-srcaddr dstaddr pkt-dstaddr flow-direction traffic-path tcp-flags".split()
    conf = {"window": 10, "paths": {"eth4": "8"}, "ports": {
        "eth2": {"eni": "eni-fw", "ip": "10.50.1.10", "ips": ["10.50.1.10"],
                 "flowlogs": [{"id": "fl-fw", "traffic": "ALL", "fields": fields}]}}}
    f = d.Flows(conf)
    syn = d.parse_packet(tcp("10.30.1.10", "10.40.2.10", 40000, 80))
    f.seen("acc", "eth3", "eth2", syn, 10.0)      # from the transit gateway to the appliance
    f.seen("acc", "eth2", "eth3", syn, 10.0)      # the appliance sends it on
    f.seen("acc", "eth2", "eth4", syn, 11.0)      # (a packet to the internet gateway's port)
    got = sorted(r["line"] for r in f.records())
    assert got == ["5 eni-fw 10.30.1.10 10.30.1.10 10.50.1.10 10.40.2.10 ingress - 2",
                   "5 eni-fw 10.50.1.10 10.30.1.10 10.40.2.10 10.40.2.10 egress 1 2",
                   "5 eni-fw 10.50.1.10 10.30.1.10 10.40.2.10 10.40.2.10 egress 8 2"]


def test_flow_log_traffic_path_of_gateway_ports(snap, labmap):
    w = flowlogs.World(snap, labmap)
    r = next(iter(labmap["vpcs"].values()))["router"]
    igw = next(iter(labmap["internet_gateways"].values()))
    assert flowlogs.paths(w, r).get(igw["router_port"]) == "8"


def test_flow_records_icmp_ports_are_zero():
    d = flowlogd()
    ip = struct.pack(">BBHHHBBH4s4s", 0x45, 0, 84, 0, 0, 64, 1, 0, socket.inet_aton("10.0.0.1"),
                     socket.inet_aton("10.0.0.2")) + b"\x08\x00\x12\x34" + b"\0" * 60
    assert d.parse_packet(ip)[4:6] == (0, 0)


def test_flowlogs_served_by_id_and_name():
    flowlogs._logs.clear()
    n = flowlogs.receive(json.dumps({"records": [
        {"flowlog": "fl-9", "name": "fl-vpc", "eni": "eni-1", "end": 1, "dest": {}, "line": "2 x eni-1 a b"}]}).encode())
    assert n == 1
    assert flowlogs.get("/flowlogs/fl-vpc") == (200, "2 x eni-1 a b\n")
    assert flowlogs.get("/flowlogs/fl-9")[1] == "2 x eni-1 a b\n"
    assert flowlogs.get("/flowlogs")[1]["fl-9"]["records"] == 1
    assert flowlogs.get("/flowlogs/fl-none")[0] == 404


# traffic mirroring -------------------------------------------------------------------------------------------------
def test_mirror_session_vxlan_and_filters(snap, labmap):
    p, _ = plan(snap, labmap)
    t = cmds(p, "vra")
    assert "type vxlan id 4242 remote 10.20.2.20 local 10.20.11.1 dstport 4789" in t
    # what web1 receives (its tc egress) is the filter's ingress rules, lowest rule number first
    assert "tc filter add dev eth1 egress chain 1 prio 50 protocol ip flower src_ip 10.20.1.10/32 action pass" in t
    assert ("tc filter add dev eth1 egress chain 1 prio 100 protocol ip flower ip_proto tcp dst_port 80 action "
            "mirred egress mirror dev tm1eth1 pipe action pass") in t
    assert "tc filter add dev eth1 ingress chain 1 prio 100 protocol ip flower ip_proto tcp src_port 80" in t
    s = cmds(p, "sensor1")
    assert "ip link add mirror0 type vxlan id 4242 local 10.20.2.20 dstport 4789" in s


def test_mirror_target_not_on_a_node_warns(snap, labmap):
    s = copy.deepcopy(snap)
    s["mirror_targets"][0]["NetworkInterfaceId"] = None
    s["mirror_targets"][0]["Type"] = "network-load-balancer"
    _, warnings = plan(s, labmap)
    assert any("network-load-balancer" in w and "isn't modeled" in w for w in warnings)


def test_mirror_flower_words():
    assert mirror.flower({"Protocol": 17, "DestinationPortRange": {"FromPort": 53, "ToPort": 53},
                          "SourceCidrBlock": "0.0.0.0/0", "DestinationCidrBlock": "10.0.0.0/8"}) == \
        "protocol ip flower ip_proto udp dst_ip 10.0.0.0/8 dst_port 53"
    assert mirror.flower({"DestinationCidrBlock": "0.0.0.0/0", "SourceCidrBlock": "0.0.0.0/0"}) == "protocol ip flower"


# transit gateway appliance mode --------------------------------------------------------------------------------
def test_zone_links_and_their_subnet_tables(snap, labmap):
    p, _ = plan(snap, labmap)
    h, r = cmds(p, "hub"), items(p, "vrh")
    assert "ip link set eth6 master insp" in h and "ip addr replace 10.255.6.1/31 dev eth6" in h
    assert "(rt-tgw-a)" in r["rule iif eth3"].why and "(rt-tgw-b)" in r["rule iif eth4"].why


def test_appliance_mode_on_hashes_each_flow_both_ways(snap, labmap):
    p, _ = plan(snap, labmap)
    h = items(p, "hub")
    nft = h["nft table ip appliance"].apply[-1]
    assert "ct state new ct mark set jhash" in nft
    assert 'iifname "eth1" ct mark 2 meta mark set' in nft and 'iifname "eth3" ct mark 1 meta mark set' in nft
    zone = [i for k, i in h.items() if k.startswith("zone table")]
    assert len(zone) == 2 and any("via 10.255.6.0 dev eth6 onlink table" in c for i in zone for c in i.apply)


def test_appliance_mode_off_keeps_the_source_zone(snap, labmap):
    s = copy.deepcopy(snap)
    for a in s["tgw_vpc_attachments"]:
        a["Options"]["ApplianceModeSupport"] = "disable"
    p, _ = plan(s, labmap)
    nft = items(p, "hub")["nft table ip appliance"].apply[-1]
    assert "jhash" not in nft
    zt = {i.why.split(" zone ")[-1].split("'")[0]: k.split()[-1] for k, i in items(p, "hub").items()
          if k.startswith("zone table")}
    assert f'iifname "eth1" meta mark set {zt["a"]}' in nft          # vpc-a is in zone a
    assert f'iifname "eth3" meta mark set {zt["b"]}' in nft          # vpc-c is in zone b


def test_lb_module_doc_example_matches_the_map_keys():
    assert "load_balancers" in lab.SECTIONS and "gwlb_endpoints" in lab.SECTIONS
    assert "gwlb_endpoints:" in lb.__doc__ and "load_balancers:" in lb.__doc__


def test_gwlb_health_checks_pick_only_healthy_appliances(snap, labmap):
    p, _ = plan(snap, labmap)
    it = items(p, "gwlb")["gwlb health insp-gwlb"]
    conf = json.loads(it.apply[1].split("<<'JSON'\n", 1)[1].rsplit("\nJSON", 1)[0])
    assert conf["apps"] == [[1, "10.40.1.20"], [2, "10.40.1.21"]] and conf["proto"] in ("TCP", "HTTP")
    assert lb.pick_rule([2], 2).endswith("mod 2 map { 0 : 2, 1 : 2 }")
    compile(lb.HEALTH, "health", "exec")


def test_gwlb_all_unhealthy_picks_one_and_drops_until_it_is_healthy(snap, labmap):
    # #1849, AWS (Health checks for Gateway Load Balancer target groups): with every target unhealthy it "picks a
    # target at random and forwards traffic to it for the life of the flow", and the traffic "is dropped until that
    # target becomes healthy again". No fail open.
    pick, gate = lb.flow_rules([], 2)
    assert pick.endswith("mod 2 map { 0 : 0x101, 1 : 0x102 }")               # one appliance per flow, marked
    assert gate == ['ct mark and 0x10f == 0x101 counter drop comment "appliance 1 unhealthy: dropped until it is healthy"',
                    'ct mark and 0x10f == 0x102 counter drop comment "appliance 2 unhealthy: dropped until it is healthy"']
    # appliance 2 healthy again: new flows go to it, and its marked flows are ordinary flows from then on
    pick, gate = lb.flow_rules([2], 2)
    assert pick.endswith("map { 0 : 2, 1 : 2 }")
    assert gate[0].endswith("counter drop comment \"appliance 1 unhealthy: dropped until it is healthy\"")
    assert gate[1].startswith("ct mark and 0x10f == 0x102 ct mark set ct mark and 0xff")
    # the table jumps to gate only for marked flows, before a packet is sent to an appliance; the mark's low bits
    # still pick the appliance (0x101 and 0x0f = 1) and the endpoint bits survive the clear (and 0xff)
    p, _ = plan(snap, labmap)
    nft = items(p, "gwlb")["nft table ip gwlb"].apply[0]
    assert "  chain gate {" in nft and "ct mark and 0x100 == 0x100 jump gate" in nft
    assert nft.index("meta mark set ct mark and 0x0f") < nft.index("jump gate") < nft.index('iifname "gnv*"')
    # the node's health script writes both chains from the same source and logs no fail open
    assert lb.HEALTH.startswith(lb.RULES) and "flush chain ip gwlb gate" in lb.HEALTH and "fail open" not in lb.HEALTH
    ns = {}
    exec(lb.RULES, ns)
    assert ns["flow_rules"]([], 3) == lb.flow_rules([], 3)


def test_one_lb_node_with_a_port_per_zone(snap, labmap):
    m = copy.deepcopy(labmap)
    m["load_balancers"]["web-alb"] = {"node": "lb", "ports": {
        "us-east-1a": {"router_port": "eth6", "port": "eth1", "addr": "10.20.1.50", "public": "198.51.100.80"},
        "us-east-1b": {"router_port": "eth7", "port": "eth2", "addr": "10.20.2.50"}}}
    m["nodes"].pop("lb-a", None), m["nodes"].pop("lb-b", None)
    p, _ = plan(snap, m)
    c, its = cmds(p, "lb"), items(p, "lb")
    assert "bind 10.20.1.50:80" in c and "bind 10.20.2.50:80" in c and c.count("haproxy -c") == 1
    assert "ip rule add pref 101 from 10.20.2.50 lookup 7101" in c
    assert "default via 10.20.2.1 dev eth2 onlink table 7101" in c
    assert [k for k in its if k.startswith("default via")] == ["default via 10.20.1.1"]
    assert "198.51.100.80 : 10.20.1.50" in cmds(p, "igw")                    # internet-facing: mapped on the IGW


def test_gwlb_endpoint_listed_under_vpc_endpoints(snap, labmap):
    m = copy.deepcopy(labmap)
    m["vpc_endpoints"] = {"gwlbe-a": m.pop("gwlb_endpoints")["gwlbe-a"]}
    p, _ = plan(snap, m)
    assert "10.20.12.0/24 via 10.20.9.10 dev eth10 onlink table" in cmds(p, "vra")
    assert "fwmark 0x10/0xff lookup 6201" in cmds(p, "gwlb")


def test_flowlogs_served_by_log_group():
    flowlogs._logs.clear()
    d = {"type": "cloud-watch-logs", "group": "web-flows"}
    flowlogs.receive(json.dumps({"records": [
        {"flowlog": "fl-1", "eni": "e", "end": 9, "dest": d, "line": "2 a e s d 1 2 6 1 60 5 9 ACCEPT OK"},
        {"flowlog": "fl-2", "eni": "e", "end": 7, "dest": d, "line": "2 a e s d 1 2 6 1 60 5 7 REJECT OK"}]}).encode())
    assert flowlogs.get("/flowlogs/web-flows")[1].splitlines() == ["2 a e s d 1 2 6 1 60 5 7 REJECT OK",
                                                                  "2 a e s d 1 2 6 1 60 5 9 ACCEPT OK"]


def test_node_with_an_eni_in_a_second_vpc(snap, labmap):
    """An appliance with a network interface in each of two VPCs: `vpcs: {<VPC Name>: {router_port, port}}`."""
    s, m = copy.deepcopy(snap), copy.deepcopy(labmap)
    vpc_c = next(v for v in s["vpcs"] if aws.name(v) == "vpc-c")
    sub_c = {x["SubnetId"] for x in s["subnets"] if x["VpcId"] == vpc_c["VpcId"]}
    e = next(x for x in s["enis"] if x["SubnetId"] in sub_c and aws.tag(x, "pyite:node"))
    for t in e["TagSet"]:
        if t["Key"] == "pyite:node":
            t["Value"] = "fw1"
    m["nodes"]["fw1"]["vpcs"] = {"vpc-c": {"router_port": "eth7", "port": "eth2"}}
    p, _ = plan(s, m)
    assert f"ip addr replace {e['PrivateIpAddress']}/" in cmds(p, "fw1") and "dev eth2" in cmds(p, "fw1")
    assert f"ip route replace {e['PrivateIpAddress']}/32 dev eth7" in cmds(p, "vrc")
    defaults = [k for k in items(p, "fw1") if k.startswith("default via")]
    assert defaults == ["default via 10.20.21.1"]                            # its first network interface's
    assert f"ip rule add pref 101 from {e['PrivateIpAddress']} lookup 7101" in cmds(p, "fw1")


def test_spoke_zone_defaults_to_its_attachment_subnet(snap, labmap):
    s, m = copy.deepcopy(snap), copy.deepcopy(labmap)
    for a in s["tgw_vpc_attachments"]:
        a["Options"]["ApplianceModeSupport"] = "disable"
    want = items(plan(s, m)[0], "hub")["nft table ip appliance"].apply[-1]
    for k in ("vpc-a", "vpc-c"):
        m["attachments"][k].pop("zone", None)
    assert items(plan(s, m)[0], "hub")["nft table ip appliance"].apply[-1].replace("zone us-east-1", "zone ") == \
        want.replace("zone us-east-1", "zone ")


def test_attachment_given_only_as_zones(snap, labmap):
    """cloud-inspection's map gives the inspection VPC's attachment only `zones:` (no main link): the first zone's
    link is the main one, and the plan is the same as with the main link written out."""
    want = plan(snap, labmap)[0]
    m = copy.deepcopy(labmap)
    a = m["attachments"]["vpc-hub"]
    zb = a["zones"]["b"]
    m["attachments"]["vpc-hub"] = {"zones": {
        "a": {k: a[k] for k in ("router_port", "router_addr", "hub_port", "hub_addr", "subnet")}, "b": zb}}
    got, warnings = plan(snap, m)
    assert not [x for x in warnings if "Traceback" in x or "KeyError" in x]
    for node in ("hub", "vrh"):
        assert cmds(got, node) == cmds(want, node)


def test_appliance_geneve_macs_are_the_same_for_every_appliance(snap, labmap):
    """An appliance that doesn't run the agent sets up gnv0 from fixed text (lb._mac's docstring)."""
    p, _ = plan(snap, labmap)
    for node in ("fwa", "fwb"):
        c = cmds(p, node)
        assert "ip link set gnv0 address 02:00:a9:fe:00:02" in c and "lladdr 02:00:a9:fe:00:01 dev gnv0" in c
    assert cmds(p, "gwlb").count("address 02:00:a9:fe:00:01 mtu 1500 up") == 2
    assert "/usr/local/sbin" not in cmds(p, "gwlb")


def test_items_no_agent_fetched_are_warned():
    from cloudsync.__main__ import Store
    from cloudsync.items import Item, Plan
    s, p = Store(), Plan()
    p.add("fw1", Item("gwlb appliance gnv0", ["true"]))
    p.add("wrouter", Item("router base", ["true"]))
    s.update(p, [])
    assert s.unfetched(now=1000.0) == []                      # within the grace period
    s.get("/state/wrouter.json")
    got = s.unfetched(now=1000.0 + 61)
    assert len(got) == 1 and got[0].startswith("fw1: 1 items that no agent has fetched") and "gnv0" in got[0]


def test_agent_logs_a_failing_command_with_its_code_and_stderr(tmp_path):
    import importlib.machinery
    import importlib.util
    path = str(REPO / "images/host/pyite-cloudsync-agent")
    spec = importlib.util.spec_from_loader("agent", importlib.machinery.SourceFileLoader("agent", path))
    agent = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(agent)
    agent.LOG = str(tmp_path / "cloudsync.log")
    assert not agent.run_all(["echo boom >&2; exit 3", "true"], "apply", {"id": "x", "why": "test"})
    log = open(agent.LOG).read()
    assert "FAILED (3) echo boom >&2; exit 3: boom" in log and "apply x  (test)  [failed, will retry]" in log
