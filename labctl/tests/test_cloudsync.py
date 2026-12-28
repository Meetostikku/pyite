"""cloudsync (images/auto/cloudsync), the reconciler of the Cloud networking labs: given what moto holds and the
lab's map, each node gets the same items the by-hand labs of cloud-foundations configure. The snapshot is a
recording from moto 5.2.7 (fixtures/cloudsync), so these tests need neither moto nor boto3."""
import importlib.util
import json
import re
import subprocess
import sys
from pathlib import Path

import pytest
import yaml

REPO = Path(__file__).resolve().parents[2]
CS = REPO / "images/auto/cloudsync"
FIX = Path(__file__).parent / "fixtures/cloudsync"
sys.path.insert(0, str(CS))

from cloudsync import items, lab, reconcile, routes, sg  # noqa: E402
from cloudsync.world import Numbers  # noqa: E402


@pytest.fixture
def snap():
    return json.loads((FIX / "snapshot.json").read_text())


@pytest.fixture
def labmap():
    return lab.load(str(FIX / "map.yaml"))


def node_items(snap, labmap, node):
    p, warnings = reconcile.plan(snap, labmap, Numbers())
    return p.nodes.get(node, {}), warnings


def cmds(its):
    return "\n".join(c for i in its.values() for c in i.apply)


def test_vm_gets_its_address_and_the_subnet_router(snap, labmap):
    its, _ = node_items(snap, labmap, "app1")
    assert "ip addr replace 10.20.2.10/24 dev eth1" in cmds(its)
    assert "ip route replace default via 10.20.2.1 dev eth1" in cmds(its)


def test_router_has_no_layer2_subnets(snap, labmap):
    c = cmds(node_items(snap, labmap, "vrouter")[0])
    assert "ip addr replace 10.20.2.1/32 dev eth3" in c          # .1 on every port, as a /32
    assert "ip route replace 10.20.2.11/32 dev eth4" in c        # a host route per VM
    assert "net.ipv4.conf.eth4.proxy_arp=1" in c
    assert "ip rule add pref 10 to 10.20.0.0/16 lookup main" in c   # the local route first


def test_association_explicit_and_main(snap, labmap):
    its, _ = node_items(snap, labmap, "vrouter")
    by = {i.id: i for i in its.values()}
    assert "explicit association" in by["rule iif eth3"].why and "rt-private" in by["rule iif eth3"].why
    assert "the main route table" in by["rule iif eth5"].why
    assert any("ip rule add pref 905 iif eth5 blackhole" in c for c in by["rule iif eth5"].apply)


def test_route_targets(snap, labmap):
    c = cmds(node_items(snap, labmap, "vrouter")[0])
    assert "0.0.0.0/0 via 10.20.255.1 dev eth6 table" in c                 # internet gateway
    assert "0.0.0.0/0 via 10.20.1.20 dev eth2 onlink table" in c           # NAT gateway (map addr: moto's is random)
    assert "10.30.0.0/16 via 10.255.12.1 dev eth7 table" in c              # peering


def test_security_group_referenced_by_group(snap, labmap):
    c = cmds(node_items(snap, labmap, "vrouter")[0])
    assert "elements = { 10.20.2.10, 10.20.2.11, 10.20.3.10 }" in c        # app's members
    assert "ip saddr @m_" in c and "tcp dport 8080 meta mark set meta mark | 0x00000002" in c
    assert 'source sg-' in c and "app inbound: TCP 8080" in c
    assert c.index("peering is not transitive") < c.index("jump eth1_in")   # the guard first


def test_security_groups_check_both_ends(snap, labmap):
    """#1528: an allowed packet is marked, not accepted, so the destination's inbound rules still run after the
    source's outbound rules allowed it, and only the hook's own policy accepts it."""
    its, _ = node_items(snap, labmap, "vrouter")
    nft = next(i for i in its.values() if i.id == "nft table inet vpc").apply[0]
    sg_chains = nft.split("chain sg_")[1:]
    assert sg_chains and not any(" accept" in ch.split("\n  }")[0] for ch in sg_chains)
    assert 'meta mark & 0x00000001 == 0 counter drop' in nft and 'meta mark & 0x00000002 == 0 counter drop' in nft
    fwd = nft.split("chain forward {")[1].split("\n  }")[0]
    assert fwd.index('iifname "eth1" jump eth1_out') < fwd.index('oifname "eth3" jump eth3_in')


def test_links_come_before_routes(snap, labmap):
    """#1528: the attachment and gateway links are built before the route tables whose next hops sit on them."""
    ids = list(node_items(snap, labmap, "vrouter")[0])
    first_route = next(i for i, x in enumerate(ids) if x.startswith("route table"))
    assert all(i < first_route for i, x in enumerate(ids) if x.startswith("link "))


def test_elastic_ips_on_the_internet_gateway(snap, labmap):
    c = cmds(node_items(snap, labmap, "igw")[0])
    assert "198.51.100.10 : 10.20.1.10" in c and "198.51.100.20 : 10.20.1.20" in c


def test_transit_gateway_vrfs_and_routes(snap, labmap):
    its, warnings = node_items(snap, labmap, "hub")
    c = cmds(its)
    assert "type vrf table" in c
    assert "10.30.0.0/16 via 10.255.1.0 dev eth1 onlink table" in c       # propagated
    assert "ip route replace blackhole 10.99.0.0/16 table" in c           # static blackhole
    link = next(i for i in its.values() if i.id.startswith("link eth1"))
    assert "master tgw-rt-a" in " ".join(link.apply)                     # the explicit association wins
    assert "10.98.0.0/16 via 10.255.1.0 dev eth1 onlink table" in c       # static, to an attachment (#1518)
    assert not warnings


def test_vpn_two_tunnels_with_bgp(snap, labmap):
    p, _ = reconcile.plan(snap, labmap, Numbers())
    c = cmds(p.nodes["hub"])
    assert "type xfrm dev eth9 if_id 101" in c and "type xfrm dev eth9 if_id 102" in c
    assert "ip addr replace 169.254.10.1/30 dev vpn0t1" in c          # derived inside range, cloud side .1
    assert "ip addr replace 169.254.20.5/30 dev vpn0t2" in c          # the map's inside range
    assert 'secret = "lab-key-two"' in c and "remote_addrs = 203.0.113.50" in c
    assert "neighbor 169.254.10.2 remote-as 65010" in c and "router bgp 64512 vrf" in c
    (cfg,) = p.files.values()
    assert "neighbor 169.254.20.5 remote-as 64512" in cfg and "customer 169.254.20.6" in cfg


def test_plan_is_stable(snap, labmap):
    a = reconcile.plan(snap, labmap, Numbers())[0]
    b = reconcile.plan(snap, labmap, Numbers())[0]
    assert {n: [i.as_dict() for i in v.values()] for n, v in a.nodes.items()} == \
           {n: [i.as_dict() for i in v.values()] for n, v in b.nodes.items()}


def test_numbers_survive_a_restart(tmp_path):
    n = Numbers(str(tmp_path / "st" / "tables.json"))
    assert (n.get("rtb-a", 100), n.get("rtb-b", 100)) == (100, 101)
    assert Numbers(str(tmp_path / "st" / "tables.json")).get("rtb-b", 100) == 101


def test_unmapped_objects_warn(snap, labmap):
    labmap["vpcs"].pop("vpc-b")
    _, warnings = reconcile.plan(snap, labmap, Numbers())
    assert any("vpc-b" in w and "no router" in w for w in warnings)


def test_unknown_map_section_is_an_error(tmp_path):
    f = tmp_path / "m.yaml"
    f.write_text("vpc: {}\n")
    with pytest.raises(ValueError, match="unknown sections"):
        lab.load(str(f))


@pytest.mark.parametrize("perm,label", [
    ({"IpProtocol": "-1"}, "all traffic"),
    ({"IpProtocol": "tcp", "FromPort": 443, "ToPort": 443}, "TCP 443"),
    ({"IpProtocol": "udp", "FromPort": 1024, "ToPort": 65535}, "UDP 1024-65535"),
    ({"IpProtocol": "icmp", "FromPort": -1, "ToPort": -1}, "all ICMP"),
])
def test_rule_labels(perm, label):
    assert sg.label_of(perm) == label


def test_port_pref():
    assert routes.port_pref("eth12") == 12


def test_nft_table_replaces_itself_whole():
    t = items.Nft("inet", "vpc")
    t.hook("forward", "type filter hook forward priority filter; policy accept;")
    t.chain("forward", "accept")
    t.hook("forward", "never twice")
    txt = t.text()
    assert txt.startswith("table inet vpc\ndelete table inet vpc\ntable inet vpc {")
    assert txt.count("type filter hook") == 1 and "never twice" not in txt


# --- the node agent -------------------------------------------------------------------------------------------

def test_agent_copies_are_identical():
    original = (CS / "pyite-cloudsync-agent").read_bytes()
    for img in ("frr", "host"):
        assert (REPO / "images" / img / "pyite-cloudsync-agent").read_bytes() == original, img


def load_agent(tmp_path):
    spec = importlib.util.spec_from_loader("agent", loader=None)
    mod = importlib.util.module_from_spec(spec)
    exec((CS / "pyite-cloudsync-agent").read_text(), mod.__dict__)
    mod.STATE_DIR, mod.APPLIED, mod.LOG = str(tmp_path), str(tmp_path / "applied.json"), str(tmp_path / "log")
    return mod


def test_agent_applies_differences_only(tmp_path, monkeypatch):
    a = load_agent(tmp_path)
    out = tmp_path / "ran"

    def doc(gen, *its):
        return {"node": "n", "generation": gen, "items": [
            {"id": i, "apply": [f"echo +{i}{v} >> {out}"], "undo": [f"echo -{i} >> {out}"], "why": "t"}
            for i, v in its]}
    docs = iter([doc(1, ("a", ""), ("b", "")), doc(2, ("a", ""), ("b", "2"), ("c", "")), doc(3, ("c", ""))])

    class R:
        def __init__(self, d):
            self.d = d

        def __enter__(self):
            return self

        def __exit__(self, *x):
            pass

        def read(self):
            return json.dumps(self.d).encode()
    monkeypatch.setattr(a.urllib.request, "urlopen", lambda *x, **k: R(next(docs)))
    s = a.load_applied()
    for _ in range(3):
        s = a.step("http://x", "n", s)
    assert out.read_text().split() == ["+a", "+b", "-b", "+b2", "+c", "-b", "-a"]
    assert "apply b" in (tmp_path / "log").read_text()


def test_agent_retries_a_failed_item(tmp_path, monkeypatch):
    a = load_agent(tmp_path)
    flag = tmp_path / "ok"
    d = {"node": "n", "generation": 1, "items": [{"id": "x", "apply": [f"test -f {flag}"], "undo": [], "why": ""}]}

    class R:
        def __enter__(self):
            return self

        def __exit__(self, *x):
            pass

        def read(self):
            return json.dumps(d).encode()
    monkeypatch.setattr(a.urllib.request, "urlopen", lambda *x, **k: R())
    s = a.step("http://x", "n", a.load_applied())
    assert s["failed"] == ["x"]
    flag.write_text("")
    assert a.step("http://x", "n", s)["failed"] == []


def test_agent_is_stdlib_only():
    src = (CS / "pyite-cloudsync-agent").read_text()
    r = subprocess.run([sys.executable, "-I", "-c", "import ast,sys; t=ast.parse(sys.stdin.read()); "
                        "print(' '.join(sorted({a.name.split('.')[0] for n in ast.walk(t) if isinstance(n, ast.Import) "
                        "for a in n.names})))"], input=src, capture_output=True, text=True)
    assert set(r.stdout.split()) <= set(sys.stdlib_module_names)


def test_map_doc_example_loads(tmp_path):
    doc = lab.__doc__.split("\n\n", 1)[1]
    f = tmp_path / "m.yaml"
    f.write_text(doc)
    assert set(yaml.safe_load(doc)) <= set(lab.SECTIONS)
    assert lab.load(str(f))["vpcs"]["vpc-a"]["router"] == "vrouter"


def test_moto_patches_are_applied_and_named():
    """Gitea #1518: the moto patches are applied by the build, each says why, and the offline check tests each."""
    patches = sorted((REPO / "images/auto/moto-patches").glob("*.patch"))
    # sync2:net: patches 03 and up (one Gitea issue each; numbers claimed per agent, so gaps are fine) each tested
    # by the offline check
    nums = [p.name[:2] for p in patches]
    assert nums[:2] == ["01", "02"] and all(n.isdigit() for n in nums) and len(set(nums)) == len(nums)
    check = (REPO / "images/auto/offline-check.sh").read_text()
    for p in patches:
        head = p.read_text().split("\n--- a/", 1)[0]
        issue = re.search(r"#(\d{4})", head)
        assert issue and "moto 5.2.7" in head, p.name
        assert f"patch {p.name[:2]} (#{issue.group(1)})" in check, p.name
    assert "git apply --verbose" in (REPO / "images/auto/Dockerfile").read_text()
    assert "patch 01 (#1518)" in check and "patch 02 (#1518)" in check
    req = (REPO / "images/auto/requirements.txt").read_text()
    assert "moto==5.2.7 " in req, "moto was bumped: recheck images/auto/moto-patches (#1518), then this test"


def test_charon_started_only_if_none_answers(snap, labmap):
    """#1550: the VPN item asks charon over vici before it starts one, so a re-apply never starts a second."""
    its, _ = node_items(snap, labmap, "hub")
    ipsec = next(i for k, i in its.items() if k.startswith("vpn ipsec"))
    start = next(c for c in ipsec.apply if "/usr/lib/strongswan/charon" in c)
    assert start.startswith("swanctl --stats >/dev/null 2>&1 ||") and "pgrep" not in " ".join(ipsec.apply)



def test_static_route_to_a_vpn_attachment_goes_into_tunnel_1(snap, labmap):
    """#1553: a transit gateway static route to a VPN's attachment becomes a kernel route into the VPN's first tunnel,
    in the route table's VRF, with no "not in the map" warning."""
    import copy
    s = copy.deepcopy(snap)
    att = next(a for a in s["tgw_attachments"] if a.get("ResourceType") == "vpn")
    rt = next(r for r in s["tgw_route_tables"] if r["TransitGatewayId"] == att["TransitGatewayId"])
    rt.setdefault("Routes", []).append({"DestinationCidrBlock": "192.168.77.0/24", "Type": "static", "State": "active",
                                        "TransitGatewayAttachments": [
                                            {"TransitGatewayAttachmentId": att["TransitGatewayAttachmentId"],
                                             "ResourceType": "vpn"}]})
    p, warnings = reconcile.plan(s, labmap, Numbers())
    hub = p.nodes["hub"]
    route = next(i for k, i in hub.items() if k.endswith(" 192.168.77.0/24"))
    assert "dev vpn0t1 onlink table" in route.apply[0] and "via 169.254." in route.apply[0]
    assert not any("192.168.77.0/24" in w for w in warnings)
