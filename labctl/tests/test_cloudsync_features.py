"""cloudsync features for the 0.3.0 Cloud area: a public NAT gateway in a VRF on a node that does other work (a zone
host, reached by a VLAN through its bridge), and transit gateway flow logs in AWS's transit gateway format.
The snapshots are the recordings of test_cloudsync_net.py and test_cloudsync_inspect.py (moto 5.2.7 with
images/auto/moto-patches); a test changes its own copy, so these tests need neither moto nor boto3."""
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
FIX = Path(__file__).parent / "fixtures/cloudsync"
sys.path.insert(0, str(CS))

from cloudsync import edge, flowlogs, lab, reconcile  # noqa: E402
from cloudsync.world import Numbers  # noqa: E402


def plan(snap, labmap):
    return reconcile.plan(snap, labmap, Numbers())


def cmds(p, node):
    return "\n".join(c for i in p.nodes.get(node, {}).values() for c in i.apply)


# a NAT gateway in a zone host's VRF ----------------------------------------------------------------------------
@pytest.fixture
def net():
    snap = json.loads((FIX / "net/snapshot.json").read_text())
    m = lab.load(str(FIX / "net/map.yaml"))
    # natgw-p moves onto a zone host: a VLAN on the router's port, a VLAN on the zone host's bridge, its own VRF
    m["nat_gateways"]["natgw-p"] = {"node": "za", "router_port": "eth5.240", "port": "br0.240", "vrf": "natgw",
                                    "addr": "10.20.4.20"}
    return snap, m


def test_vlan_only_for_a_dotted_port():
    assert edge.vlan("eth1.240") == ("ip link show eth1.240 >/dev/null 2>&1 || "
                                     "ip link add link eth1 name eth1.240 type vlan id 240")
    assert edge.vlan("eth1") == "" and edge.vlan("br0.x") == ""


def test_nat_gateway_in_a_vrf_on_the_zone_host(net):
    p, _ = plan(*net)
    c = cmds(p, "za")
    order = [c.index(x) for x in ("ip link add link br0 name br0.240 type vlan id 240",
                                  "ip link add natgw type vrf table", "ip link set br0.240 master natgw",
                                  "ip addr replace 10.20.4.20/24 dev br0.240")]
    assert order == sorted(order)                         # the VLAN, the VRF, the port in it, then its address
    t = p.nodes["za"]["address 10.20.4.20/24"].apply
    assert any(x.startswith("ip route replace default via 10.20.4.1 dev br0.240 table ") for x in t)
    assert "net.ipv4.conf.br0/240.send_redirects=0" in c       # sysctl writes a VLAN's dot as a slash
    nft = p.nodes["za"]["nft table ip natgw_natgw"].apply[0]
    assert 'iifname "br0.240" ct zone set' in nft and "priority raw" in nft
    assert 'oifname "br0.240" ip saddr != 10.20.4.20 counter masquerade' in nft
    assert "ip link del natgw" in p.nodes["za"]["address 10.20.4.20/24"].undo


def test_nat_gateway_vlan_port_on_the_vpc_router(net):
    p, _ = plan(*net)
    c = cmds(p, "vrouter")
    assert "ip link add link eth5 name eth5.240 type vlan id 240" in c
    assert "ip addr replace 10.20.4.1/32 dev eth5.240" in c and "net.ipv4.conf.eth5/240.proxy_arp=1" in c
    assert "ip route replace 10.20.4.20/32 dev eth5.240" in c
    # the NAT gateway's subnet's route table answers for the VLAN port, like any other port in the subnet
    assert "iif eth5.240 lookup" in c
    # a private subnet's route to the NAT gateway goes out by the VLAN
    assert "via 10.20.4.20 dev eth5.240 onlink table" in c


def test_nat_gateway_without_vrf_is_unchanged(net):
    snap, m = net
    m["nat_gateways"]["natgw-p"] = {"node": "natgw", "router_port": "eth5", "addr": "10.20.4.20"}
    p, _ = plan(snap, m)
    c = cmds(p, "natgw")
    assert "type vrf" not in c and "vlan" not in c and "ct zone" not in c
    assert "ip route replace default via 10.20.4.1 dev eth1" in c


def test_two_nat_gateways_two_zone_hosts_get_their_own_vrf_tables(net):
    snap, m = net
    s = copy.deepcopy(snap)
    n2 = copy.deepcopy(s["nat_gateways"][0])
    n2["NatGatewayId"] = "nat-0b"
    n2["Tags"] = [{"Key": "Name", "Value": "natgw-q"}]
    s["nat_gateways"].append(n2)
    m["nat_gateways"]["natgw-q"] = {"node": "zb", "router_port": "eth5.241", "port": "br0.241", "vrf": "natgw",
                                    "addr": "10.20.4.21"}
    p, _ = plan(s, m)
    ta = next(x for x in cmds(p, "za").splitlines() if "type vrf table" in x)
    tb = next(x for x in cmds(p, "zb").splitlines() if "type vrf table" in x)
    assert ta != tb
    assert "ip addr replace 10.20.4.21/24 dev br0.241" in cmds(p, "zb")


# transit gateway flow logs -------------------------------------------------------------------------------------
@pytest.fixture
def insp():
    snap = json.loads((FIX / "inspect/snapshot.json").read_text())
    return snap, lab.load(str(FIX / "inspect/map.yaml"))


def tgw_flow_log(snap, resource, fmt=None):
    s = copy.deepcopy(snap)
    s["flow_logs"] = [{"FlowLogId": "fl-tgw", "FlowLogStatus": "ACTIVE", "ResourceId": resource,
                       "LogDestinationType": "cloud-watch-logs", "LogGroupName": "tgw-flows",
                       "LogFormat": fmt or flowlogs.MOTO_V2, "MaxAggregationInterval": 60,
                       "Tags": [{"Key": "Name", "Value": "fl-tgw"}]}]
    return s


def test_tgw_flow_log_on_the_hub(insp):
    snap, m = insp
    tid = snap["tgws"][0]["TransitGatewayId"]
    p, _ = plan(tgw_flow_log(snap, tid), m)
    hub = p.nodes["hub"]
    conf = json.loads(hub["flow log ports"].apply[0].split("<<'JSON'\n")[1].split("\nJSON")[0])
    t = conf["tgw"]
    assert t["id"] == tid and set(t["ports"]) == {"eth1", "eth3", "eth5", "eth6"}
    assert t["flowlogs"][0]["fields"] == flowlogs.TGW_DEFAULT          # moto's VPC default means: none given
    # the inspection VPC's two zone links: the same attachment, a subnet and an AZ ID each
    a5, a6 = t["ports"]["eth5"], t["ports"]["eth6"]
    assert a5["attachment"] == a6["attachment"] and a5["subnet"] != a6["subnet"]
    nft = hub["nft table inet flowlog"].apply[0]
    assert 'prefix "tgw-in"' in nft and 'prefix "tgw-out"' in nft and "hook prerouting" in nft
    assert "pyite-flowlogd" in hub["flow log reader"].apply[-1]
    assert "flow log ports" not in p.nodes.get("vra", {})                # no VPC flow log: the routers get none


def test_tgw_default_format_is_versions_2_to_6_in_aws_order():
    f = flowlogs.TGW_DEFAULT
    assert len(f) == 36 and f[:5] == ["version", "resource-type", "account-id", "tgw-id", "tgw-attachment-id"]
    assert f[15:18] == ["tgw-pair-attachment-id", "srcaddr", "dstaddr"] and f[-1] == "pkt-dst-aws-service"
    assert flowlogs.tgw_fields({"LogFormat": "${tgw-attachment-id} ${packets}"}) == ["tgw-attachment-id", "packets"]


def flowlogd():
    spec = importlib.util.spec_from_file_location("flowlogd", CS / "cloudsync/flowlogd.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def tcp(src, dst, sport, dport, flags=0x02, size=60):
    ip = struct.pack(">BBHHHBBH4s4s", 0x45, 0, size, 0, 0, 64, 6, 0, socket.inet_aton(src), socket.inet_aton(dst))
    return ip + struct.pack(">HHIIBBHHH", sport, dport, 0, 0, 0x50, flags, 0, 0, 0)


TGW = {"window": 10, "tgw": {"id": "tgw-1", "account": "111111111111", "region": "us-east-1", "ports": {
    "eth1": {"attachment": "tgw-attach-web", "vpc": "vpc-web", "vpc_account": "111111111111", "subnet": "subnet-wa",
             "az_id": "use1-az1"},
    "eth2": {"attachment": "tgw-attach-app", "vpc": "vpc-app", "vpc_account": "111111111111", "subnet": "subnet-pb",
             "az_id": "use1-az2"},
    "eth3": {"attachment": "tgw-attach-insp", "vpc": "vpc-insp", "vpc_account": "111111111111",
             "subnet": "subnet-ia", "az_id": "use1-az1"},
    "eth4": {"attachment": "tgw-attach-insp", "vpc": "vpc-insp", "vpc_account": "111111111111",
             "subnet": "subnet-ib", "az_id": "use1-az2"}},
    "flowlogs": [{"id": "fl-tgw", "resource": "tgw-1", "fields": flowlogs.TGW_DEFAULT},
                 {"id": "fl-insp", "resource": "tgw-attach-insp",
                  "fields": ["tgw-attachment-id", "flow-direction", "tgw-src-az-id", "tgw-dst-az-id"]}]}}


def rec(line):
    return dict(zip(flowlogs.TGW_DEFAULT, line.split()))


def test_tgw_records_through_an_inspection_vpc_both_ways():
    d = flowlogd()
    fl = d.Flows(TGW)
    syn = d.parse_packet(tcp("10.30.1.10", "10.40.2.10", 40000, 80))
    ack = d.parse_packet(tcp("10.40.2.10", "10.30.1.10", 80, 40000, flags=0x12))
    # the request: web -> hub -> inspection VPC zone a -> hub -> app
    fl.seen("tgw-in", "eth1", "", syn, 100)
    fl.seen("tgw-out", "", "eth3", syn, 100)
    fl.seen("tgw-in", "eth3", "", syn, 100)
    fl.seen("tgw-out", "", "eth2", syn, 100)
    # the reply: app (zone b) -> hub -> inspection VPC zone b
    fl.seen("tgw-in", "eth2", "", ack, 101)
    fl.seen("tgw-out", "", "eth4", ack, 101)
    out = fl.records()
    tgw = [rec(r["line"]) for r in out if r["flowlog"] == "fl-tgw"]
    assert len(tgw) == 6 and all(r["version"] == "6" and r["resource-type"] == "TransitGateway" for r in tgw)
    first = next(r for r in tgw if r["tgw-attachment-id"] == "tgw-attach-web")
    assert first["flow-direction"] == "ingress" and first["tgw-pair-attachment-id"] == "tgw-attach-insp"
    assert (first["tgw-src-vpc-id"], first["tgw-dst-vpc-id"]) == ("vpc-web", "vpc-insp")
    assert first["tgw-dst-subnet-id"] == "subnet-ia" and first["tgw-src-eni"] == "-"
    assert first["packets"] == "1" and first["tcp-flags"] == "2" and first["log-status"] == "OK"
    to_insp = [r for r in tgw if r["tgw-attachment-id"] == "tgw-attach-insp" and r["flow-direction"] == "egress"]
    assert sorted((r["srcaddr"], r["tgw-dst-az-id"]) for r in to_insp) == [("10.30.1.10", "use1-az1"),
                                                                       ("10.40.2.10", "use1-az2")]
    # the attachment's own flow log has only the inspection attachment's records, in its own format
    insp = [r["line"] for r in out if r["flowlog"] == "fl-insp"]
    assert sorted(insp) == ["tgw-attach-insp egress use1-az1 use1-az1", "tgw-attach-insp egress use1-az2 use1-az2",
                            "tgw-attach-insp ingress use1-az1 use1-az2"]
    assert all(r["eni"].startswith("tgw-attach-") for r in out)


def test_tgw_record_without_its_pair():
    d = flowlogd()
    fl = d.Flows(TGW)
    fl.seen("tgw-in", "eth1", "", d.parse_packet(tcp("10.30.1.10", "10.99.0.1", 40001, 80)), 100)
    (r,) = [rec(x["line"]) for x in fl.records() if x["flowlog"] == "fl-tgw"]
    assert r["tgw-pair-attachment-id"] == "-" and r["tgw-dst-vpc-id"] == "-" and r["flow-direction"] == "ingress"


def test_tgw_records_sort_by_end_on_the_api():
    line = " ".join(["6", "TransitGateway"] + ["x"] * 22 + ["1234"] + ["y"] * 11)
    assert flowlogs._end(line) == 1234
