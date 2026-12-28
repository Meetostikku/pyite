"""cloudsync's Route 53 part (sync2:dns: images/auto/cloudsync/cloudsync/dns.py, endpoints.py): private hosted zones
served by a resolver per VPC (base + 2, 169.254.169.253), Resolver endpoints and rules, VPC endpoints. The snapshot
is a recording from moto 5.2.7 with the build's patches (fixtures/cloudsync/dns): the cloud-dns-resolve topology,
vpc-app (10.20.0.0/16, hostnames on) on vra and vpc-data (10.30.0.0/16, hostnames off) on vrb."""
import copy
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
FIX = Path(__file__).parent / "fixtures/cloudsync"
sys.path.insert(0, str(REPO / "images/auto/cloudsync"))

from cloudsync import dns, lab, reconcile  # noqa: E402
from cloudsync.world import Numbers, World  # noqa: E402


@pytest.fixture
def snap():
    return json.loads((FIX / "dns/snapshot.json").read_text())


@pytest.fixture
def labmap():
    return lab.load(str(FIX / "dns/map.yaml"))


def plan(snap, labmap):
    return reconcile.plan(snap, labmap, Numbers())


def items(snap, labmap, node):
    return plan(snap, labmap)[0].nodes.get(node, {})


def cmds(its):
    return "\n".join(c for i in its.values() for c in i.apply)


def vpc_id(snap, n):
    return next(v["VpcId"] for v in snap["vpcs"] if any(t["Value"] == n for t in v.get("Tags", [])))


def conf(its, tag):
    """The Unbound configuration file an item writes."""
    c = cmds({tag: its[f"unbound {tag}"]})
    return c.split("<<'CONF'\n", 1)[1].split("\nCONF", 1)[0]


def test_resolver_addresses(snap, labmap):
    c = cmds(items(snap, labmap, "vra"))
    assert "ip link add rslv0 type dummy" in c
    assert "ip addr replace 10.20.0.2/32 dev rslv0" in c                # base + 2
    assert "ip addr replace 169.254.169.253/32 dev rslv0" in c
    assert "ip addr replace 10.30.0.2/32 dev rslv0" in cmds(items(snap, labmap, "vrb"))


def test_resolver_listens_on_its_addresses_and_inbound_endpoints_only(snap, labmap):
    c = conf(items(snap, labmap, "vra"), "vpc-app")
    listen = re.findall(r"interface: (\S+)", c)
    assert listen == ["10.20.0.2", "169.254.169.253", "10.20.2.10", "10.20.3.4"]   # 10.20.3.4: moto picked it
    assert "10.20.2.20" not in listen                                   # an outbound endpoint doesn't answer


def test_private_zone_only_where_associated_and_hostnames_on(snap, labmap):
    a = conf(items(snap, labmap, "vra"), "vpc-app")
    assert 'name: "cloud.corp.example."\n  forward-addr: 127.0.0.1@5300' in a
    assert 'name: "example.com."\n  forward-addr: 127.0.0.1@5300' in a       # split horizon: the private side
    b = conf(items(snap, labmap, "vrb"), "vpc-data")
    assert "5300" not in b and "unbound vpc-data-auth" not in items(snap, labmap, "vrb")   # hostnames off
    s2 = copy.deepcopy(snap)
    for a_ in s2["vpc_dns_attributes"]:
        if a_["VpcId"] == vpc_id(snap, "vpc-data"):
            a_["EnableDnsHostnames"] = True
    s2["resolver_rule_associations"] = [x for x in s2["resolver_rule_associations"]       # the corp.example rule
                                        if x["VPCId"] != vpc_id(snap, "vpc-data")]      # would take the zone's names
    its = items(s2, labmap, "vrb")
    b = conf(its, "vpc-data")
    assert 'name: "cloud.corp.example."\n  forward-addr: 127.0.0.1@5300' in b   # associated with vpc-data too
    assert '"example.com."' not in b                                        # not associated: the public answer
    assert "api.cloud.corp.example. 300 IN A 10.20.1.10" in cmds(its)


def test_no_resolver_without_dns_support(snap, labmap):
    for a in snap["vpc_dns_attributes"]:
        if a["VpcId"] == vpc_id(snap, "vpc-app"):
            a["EnableDnsSupport"] = False
    its = items(snap, labmap, "vra")
    assert not [i for i in its if i.startswith("unbound") or i.startswith("dns address 10.20.0.2")]


def test_rules_public_and_system_override(snap, labmap):
    w = World(snap, labmap, Numbers())
    v = vpc_id(snap, "vpc-app")
    zones, rules = dns.zones_for(w, v), dns.rules_for(w, v)
    d = dns.decide(w, "vpc-app", zones, rules, ["10.250.0.53"], "127.0.0.1@5300", {
        r["ResolverEndpointId"]: "127.0.0.1@5301" for r in rules if r.get("ResolverEndpointId")})
    assert d["."][0] == ["10.250.0.53"]
    assert d["corp.example."][0] == ["127.0.0.1@5301"] and "FORWARD" in d["corp.example."][1]
    assert d["cloud.corp.example."][0] == ["127.0.0.1@5300"] and "SYSTEM" in d["cloud.corp.example."][1]
    # without the system rule, the forwarding rule for corp.example also takes the private zone's names
    no_sys = [r for r in rules if r["RuleType"] == "FORWARD"]
    d = dns.decide(w, "vpc-app", zones, no_sys, [], "127.0.0.1@5300", {no_sys[0]["ResolverEndpointId"]: "X"})
    assert d["cloud.corp.example."][0] == ["X"]
    # a rule for the same name as a private zone wins over the zone
    same = [dict(no_sys[0], DomainName="example.com.")]
    d = dns.decide(w, "vpc-app", zones, same, [], "127.0.0.1@5300", {same[0]["ResolverEndpointId"]: "X"})
    assert d["example.com."][0] == ["X"]


def test_outbound_endpoint_sends_from_its_addresses_through_its_subnets_table(snap, labmap):
    its = items(snap, labmap, "vra")
    out = next(k for k in its if k.startswith("unbound vpc-app-out-"))
    c = conf(its, out[len("unbound "):])
    assert "outgoing-interface: 10.20.2.20\n  outgoing-interface: 10.20.3.20" in c
    assert 'name: "corp.example."\n  forward-addr: 192.168.20.53@53' in c
    rt_app = next(i for i in its if i.startswith("table ") and i.endswith(" rt-app")).split()[1]
    rule = cmds({k: its[k] for k in ("rule from 10.20.2.20", "rule from 10.20.2.10")})
    assert f"from 10.20.2.20 lookup {rt_app}" in rule and f"from 10.20.2.10 lookup {rt_app}" in rule


def test_rule_with_another_vpcs_endpoint_warns(snap, labmap):
    _, warnings = plan(snap, labmap)
    assert any(w.startswith("vpc-data: rule") and "isn't in this VPC" in w for w in warnings)


def test_zone_file_names_are_absolute_and_soa_is_the_labs(snap, labmap):
    c = cmds(items(snap, labmap, "vra"))
    assert "www.cloud.corp.example. 300 IN CNAME api.cloud.corp.example.\n" in c      # moto stores it without the dot
    assert "awsdns" not in c and "{'Value'" not in c                                   # moto's SOA and NS left out
    assert dns.rdata("MX", "10 mail.example.com") == "10 mail.example.com."
    assert dns.rdata("TXT", '"v=spf1 -all"') == '"v=spf1 -all"'


def test_a_zone_change_restarts_the_resolver(snap, labmap):
    before = conf(items(snap, labmap, "vra"), "vpc-app")
    z = next(z for z in snap["hosted_zones"] if z["Name"] == "cloud.corp.example.")
    z["Records"].append({"Name": "db.cloud.corp.example.", "Type": "A", "TTL": 60, "ResourceRecords": [{"Value": "10.20.1.20"}]})
    assert conf(items(snap, labmap, "vra"), "vpc-app") != before


def test_instances_wait_for_the_old_one(snap, labmap):
    i = items(snap, labmap, "vra")["unbound vpc-app"]
    assert "kill -0 $p" in i.apply[-1] and i.apply[-1].endswith("unbound -c /etc/pyite/r53/vpc-app/vpc-app.conf")
    assert "unbound-checkconf /etc/pyite/r53/vpc-app/vpc-app.conf" in i.apply[-2]
    assert "kill $p" in i.undo[0]


def test_interface_endpoint_router_side_and_private_dns(snap, labmap):
    c = cmds(items(snap, labmap, "vra"))
    assert "ip addr replace 10.20.4.1/32 dev eth4" in c and "net.ipv4.conf.eth4.proxy_arp=1" in c
    assert "ip route replace 10.20.4.10/32 dev eth4" in c                # the map's addr, not moto's random one
    assert "monitoring.us-east-1.amazonaws.com. 60 IN A 10.20.4.10" in c
    assert dns.service_dns_name("com.amazonaws.us-east-1.monitoring") == "monitoring.us-east-1.amazonaws.com."
    assert dns.service_dns_name("com.example.vpce.svc") == ""


def test_gateway_endpoint_routes(snap, labmap):
    its = items(snap, labmap, "vra")
    rt_app = next(i for i in its if i.startswith("table ") and i.endswith(" rt-app")).split()[1]
    c = cmds(its)
    assert f"ip route replace 198.18.10.0/24 via 10.255.9.1 dev eth5 table {rt_app}" in c
    assert "ip addr replace 10.255.9.0/31 dev eth5" in c
    # the AWS-managed prefix list's own entries go the same way (prefixlists.py, through routes.target)
    assert f"52.216.0.0/15 via 10.255.9.1 dev eth5 table {rt_app}" in c


def test_vms_use_the_resolver(snap, labmap):
    assert "printf 'nameserver 10.20.0.2\\n' > /etc/resolv.conf" in cmds(items(snap, labmap, "app1"))
    labmap["dns"]["resolv_conf"] = False
    assert "resolv.conf" not in cmds(items(snap, labmap, "app1"))


def test_summary_file(snap, labmap):
    t = plan(snap, labmap)[0].files["dns.txt"]
    assert "zone cloud.corp.example." in t and "outbound endpoint" in t and "public zone example.com." in t


def test_nothing_built_for_a_lab_without_dns():
    s = json.loads((FIX / "snapshot.json").read_text())
    p, _ = reconcile.plan(s, lab.load(str(FIX / "map.yaml")), Numbers())
    assert not [i for n in p.nodes.values() for i in n if i.startswith(("unbound", "dns ", "resolv.conf"))]


def test_plan_is_stable(snap, labmap):
    a = {n: [i.as_dict() for i in its.values()] for n, its in plan(snap, labmap)[0].nodes.items()}
    b = {n: [i.as_dict() for i in its.values()] for n, its in plan(snap, labmap)[0].nodes.items()}
    assert a == b


@pytest.mark.skipif(not shutil.which("unbound-checkconf"), reason="Unbound not installed here")
def test_configs_pass_unbound_checkconf(snap, labmap, tmp_path):
    """Every generated configuration, with its paths moved to tmp_path, passes unbound-checkconf."""
    its = items(snap, labmap, "vra")
    for k, item in its.items():
        if not k.startswith("unbound"):
            continue
        for c in item.apply[:-2]:
            c = c.replace("/etc/pyite/r53", str(tmp_path)).replace("/run/", f"{tmp_path}/").replace("/var/log/", f"{tmp_path}/")
            c = re.sub(r"(  outgoing-interface: \S+\n)+", "  outgoing-interface: 127.0.0.1\n", c)
            subprocess.run(c, shell=True, check=True)
        path = item.apply[-2].split()[1].replace("/etc/pyite/r53", str(tmp_path))
        r = subprocess.run(["unbound-checkconf", path], capture_output=True, text=True)
        assert r.returncode == 0, (k, r.stdout, r.stderr)


def test_map_doc_example_loads(tmp_path):
    f = tmp_path / "m.yaml"
    f.write_text("dns: {upstream: [10.250.0.53]}\nresolver_endpoints: {in-app: {node: vra}}\n"
                 "vpc_endpoints: {s3: {prefixes: [198.18.10.0/24], router_port: eth5, via: 10.255.9.1}}\n")
    m = lab.load(str(f))
    assert m["dns"]["upstream"] == ["10.250.0.53"] and "s3" in m["vpc_endpoints"]


@pytest.fixture
def nodemap():
    return lab.load(str(FIX / "dns/map-nodes.yaml"))


def test_resolver_on_its_own_node(snap, nodemap):
    rsa, vra = items(snap, nodemap, "rsa"), items(snap, nodemap, "vra")
    assert "unbound vpc-app" in rsa and not [i for i in vra if i.startswith("unbound")]
    c = cmds(rsa)
    assert "ip addr replace 10.20.0.2/32 dev rslv0" in c and "ip route replace 10.20.0.0/16 dev eth1" in c
    assert "ip route replace default dev eth1 table 200" in c and "from 10.20.2.20 lookup 200" in c
    assert 'name: "."\n  forward-addr: 10.250.0.53' in conf(rsa, "vpc-app")        # resolvers: public
    r = cmds(vra)
    assert "ip route replace 10.20.0.2/32 dev eth6" in r and "ip route replace 169.254.169.253/32 dev eth6" in r
    assert "ip route replace 10.20.2.10/32 dev eth6" in r and "net.ipv4.conf.eth6.proxy_arp=1" in r
    assert "ip rule add pref 9 to 169.254.169.253 lookup main" in r
    rt_app = next(i for i in vra if i.startswith("table ") and i.endswith(" rt-app")).split()[1]
    assert f"ip rule add pref 106 iif eth6 lookup {rt_app}" in r                    # the endpoints' subnet table
    assert "unbound vpc-data" in items(snap, nodemap, "rsb")


def test_interface_endpoint_node_with_nat(snap, nodemap):
    ip = "10.20.4.4"                                     # from the API (moto patch 08: an address of the subnet)
    c = cmds(items(snap, nodemap, "svc"))
    assert f"ip addr replace {ip}/24 dev eth1" in c and "ip route replace 10.20.0.0/16 via 10.20.4.1 dev eth1 onlink" in c
    assert f'ip daddr {{ {ip} }} counter dnat to 198.18.20.10' in c and 'oifname "eth2" counter masquerade' in c
    assert f"ip route replace {ip}/32 dev eth4" in cmds(items(snap, nodemap, "vra"))
    assert f"monitoring.us-east-1.amazonaws.com. 60 IN A {ip}" in cmds(items(snap, nodemap, "rsa"))


def test_gateway_endpoint_by_name_with_addr(snap, nodemap):
    vra = items(snap, nodemap, "vra")
    rt_app = next(i for i in vra if i.startswith("table ") and i.endswith(" rt-app")).split()[1]
    c = cmds(vra)
    assert f"ip route replace 198.18.10.0/24 via 10.255.9.1 dev eth5 table {rt_app}" in c
    assert "ip addr replace 10.255.9.0/31 dev eth5" in c                             # the other end of addr's /31


def test_every_instance_re_probes_a_timed_out_target():
    # #1701: no 900 s hold-down of a forward target that once timed out
    for part in ("resolver", "out-rslvr-out-1"):
        conf = dns.server("vpc-1", part, ["10.0.0.2"], [], "10.0.0.0/8")
        assert "  infra-keep-probing: yes" in conf and "  infra-host-ttl: 60" in conf


def test_a_mapped_resolver_answers_with_no_zone_rule_or_endpoint(snap, nodemap):
    # #1751: a VPC in resolvers: with nothing private still has a resolver at base + 2 (the public answer), even
    # in a map without a dns: key
    for k in ("hosted_zones", "resolver_rules", "resolver_rule_associations", "resolver_endpoints", "vpc_endpoints"):
        snap[k] = []
    m = copy.deepcopy(nodemap)
    m.pop("dns", None)
    rsb = items(snap, m, "rsb")
    assert "unbound vpc-data" in rsb and "ip addr replace 10.30.0.2/32 dev rslv0" in cmds(rsb)
    assert 'name: "."\n  forward-addr: 10.250.0.53' in conf(rsb, "vpc-data")


def test_inbound_endpoint_security_group_filters_its_addresses(snap, nodemap):
    # #1758: dns-in lets in DNS from the data center's server only; anything else to the endpoint is dropped
    ep = next(e for e in snap["resolver_endpoints"] if e["Direction"] == "INBOUND")
    sg = next(g for g in snap["security_groups"] if g["GroupId"] == ep["SecurityGroupIds"][0])
    sg["IpPermissions"] = [{"IpProtocol": p, "FromPort": 53, "ToPort": 53, "IpRanges": [{"CidrIp": "192.168.20.53/32"}]}
                           for p in ("udp", "tcp")]
    rsa = items(snap, nodemap, "rsa")
    c = cmds({"f": rsa["nft table ip r53in"]})
    ips = ", ".join(sorted(a["Ip"] for a in ep["IpAddresses"]))
    assert "type filter hook input" in c and "ct state established,related accept" in c
    assert f"ip daddr {{ {ips} }} ip saddr 192.168.20.53/32 udp dport 53 accept" in c
    assert f"ip daddr {{ {ips} }} ip saddr 192.168.20.53/32 tcp dport 53 accept" in c
    assert c.index("udp dport 53 accept") < c.index(f"ip daddr {{ {ips} }} counter drop")
    assert "unbound vpc-app" in rsa                      # the resolver still serves the endpoint's addresses


def _out_sg(snap):
    ep = next(e for e in snap["resolver_endpoints"] if e["Direction"] == "OUTBOUND")
    sg = next(g for g in snap["security_groups"] if g["GroupId"] == ep["SecurityGroupIds"][0])
    return ep, sg


def test_outbound_endpoint_security_group_filters_forwarded_queries_on_the_router(snap, nodemap):
    # #1897: dns-out's egress rules decide which forwarded queries leave; on the VPC router, so a refused query
    # times out at the resolver as in AWS; stateful (answers come back)
    ep, sg = _out_sg(snap)
    sg["IpPermissionsEgress"] = [{"IpProtocol": p, "FromPort": 53, "ToPort": 53,
                                  "IpRanges": [{"CidrIp": "192.168.20.53/32"}]} for p in ("udp", "tcp")]
    vra = items(snap, nodemap, "vra")
    c = cmds({"f": vra["nft table ip r53out"]})
    ips = ", ".join(sorted(a["Ip"] for a in ep["IpAddresses"]))
    port = nodemap["resolvers"]["vpc-app"]["router_port"]
    assert "type filter hook forward" in c and f'iifname "{port}" ct state established,related accept' in c
    assert f'iifname "{port}" ip saddr {{ {ips} }} ip daddr 192.168.20.53/32 udp dport 53 accept' in c
    assert f'iifname "{port}" ip saddr {{ {ips} }} ip daddr 192.168.20.53/32 tcp dport 53 accept' in c
    assert c.index("tcp dport 53 accept") < c.index(f"ip saddr {{ {ips} }} counter drop")
    assert "nft table ip r53out" not in items(snap, nodemap, "rsa")


def test_outbound_endpoint_without_a_dns_rule_drops_everything_it_forwards(snap, nodemap):
    # #1897: a group with only an HTTPS egress rule: nothing to port 53 is allowed, so the drop catches it
    ep, sg = _out_sg(snap)
    sg["IpPermissionsEgress"] = [{"IpProtocol": "tcp", "FromPort": 443, "ToPort": 443,
                                  "IpRanges": [{"CidrIp": "192.168.20.53/32"}]}]
    c = cmds({"f": items(snap, nodemap, "vra")["nft table ip r53out"]})
    assert "dport 53" not in c and "tcp dport 443 accept" in c and "no security group rule allows it" in c


def test_outbound_endpoint_default_group_allows_all(snap, nodemap):
    # the default egress rule (all traffic to 0.0.0.0/0) lets every forwarded query out, before the drop
    ep, _ = _out_sg(snap)
    ips = ", ".join(sorted(a["Ip"] for a in ep["IpAddresses"]))
    c = cmds({"f": items(snap, nodemap, "vra")["nft table ip r53out"]})
    assert f"ip saddr {{ {ips} }} ip daddr 0.0.0.0/0 accept" in c


def test_outbound_filter_on_a_resolver_that_is_the_router(snap, labmap):
    # without a resolvers: node the router is the resolver: the rules go in its output chain
    c = cmds({"f": items(snap, labmap, "vra")["nft table ip r53out"]})
    assert "type filter hook output" in c and "iifname" not in c


# #1908: the query log reader's cache time for negative answers ------------------------------------------------------
def _nxdomain(soa: bool) -> bytes:
    import struct
    name = b"".join(bytes([len(p)]) + p for p in b"api.billing.corp.example".split(b".")) + b"\0"
    m = struct.pack(">HHHHHH", 1, 0x8183, 1, 0, 1 if soa else 0, 0) + name + struct.pack(">HH", 1, 1)
    if soa:
        rd = b"\xc0\x0c" + b"\xc0\x0c" + struct.pack(">IIIII", 1, 3600, 600, 86400, 300)
        m += b"\xc0\x0c" + struct.pack(">HHIH", 6, 1, 120, len(rd)) + rd
    return m


def test_qlogd_negative_keep():
    from cloudsync import qlogd
    assert qlogd.parse_dns(_nxdomain(True))["keep"] == 120      # RFC 2308: min(SOA TTL, MINIMUM)
    d = qlogd.parse_dns(_nxdomain(False))
    assert d["rcode"] == "NXDOMAIN" and d["keep"] == qlogd.NEG_KEEP == 60
