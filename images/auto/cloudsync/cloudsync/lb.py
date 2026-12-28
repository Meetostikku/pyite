"""Elastic Load Balancing (sync2:inspect): application and network load balancers as HAProxy on a lab node per
subnet, gateway load balancers as Geneve (UDP 6081) tunnels to their appliances, and gateway load balancer endpoints.

The lab's map says where each load balancer and endpoint lives (moto gives a load balancer no address):

    load_balancers:             # the load balancer's name (aws_lb `name`) -> one node per subnet (zone) it uses
      web-alb:
        nodes:
          lb-a: {router_port: eth5, addr: 10.20.1.50}        # its subnet = the load balancer's subnet holding addr
          lb-b: {router_port: eth6, addr: 10.20.2.50, port: eth1}
      app-nlb: {node: lb, router_port: eth7, addr: 10.20.1.60}           # one node, shorthand
      web-lb:                   # one node with a port in each zone's subnet; `public`: internet-facing, mapped on the IGW
        node: lb
        ports:
          us-east-1a: {router_port: eth3, port: eth1, addr: 10.32.240.10, public: 198.51.100.80}
          us-east-1b: {router_port: eth4, port: eth2, addr: 10.32.241.10}
      insp-gwlb: {node: gwlb, router_port: eth2, addr: 10.40.1.10}       # a gateway load balancer
    gwlb_endpoints:             # Name tag of a GatewayLoadBalancer VPC endpoint -> its node and port in the consumer VPC
      gwlbe-a: {node: gwlb, router_port: eth5, addr: 10.20.9.10, port: eth2}   # `gwlb: insp-gwlb` if several GWLBs
                                # (a GatewayLoadBalancer endpoint listed under vpc_endpoints works the same)

Each load balancer node and endpoint is a VM in its subnet to the rest of cloudsync (vms() below, called from
World.vms()): it gets its address, the router's /32 and proxy ARP, its subnet's route table and network ACL, and the
load balancer's security groups, so a target's rule "source sg-alb" matches the load balancer's address. A node with
no security group (a network load balancer without one, a gateway load balancer, an endpoint) is not filtered.

Application load balancer: HAProxy in HTTP mode, X-Forwarded-For/-Proto/-Port added, always cross-zone. Network load
balancer: HAProxy in TCP mode; cross-zone only with load_balancing.cross_zone.enabled = true; this model does NOT keep
the client's address (targets see the load balancer node's). Health checks follow the target group (protocol, port,
path, interval, timeout, healthy and unhealthy thresholds, matcher). HTTPS, TLS and UDP listeners are not built.

Gateway load balancer: on its node one Geneve device per appliance (a target of its GENEVE target group); a flow is
hashed to one healthy appliance (the target group's health check, run from the node; with none healthy, to one at
random whose packets are dropped until it is healthy, as AWS does) when it starts and stays there both ways (the connection's mark), the appliance gets the
original packet inside Geneve and hands it back the same way, and the load balancer sends it on through the
endpoint it came from. On each appliance cloudsync adds the Geneve device and the route that sends the packet back."""
from __future__ import annotations

import ipaddress
import json
import re

from .aws import name
from .items import Item, Plan
from .world import Vm, World

GENEVE_PORT = 6081
JUMBO = 9001                       # the VPC's jumbo frame MTU: room for Geneve's 50 bytes around a 1500-byte packet
SOCK = "/run/haproxy-cs-{}.sock"


def _nodes(m: dict) -> list[tuple[str, dict]]:
    """A load balancer's map entry as (node, {router_port, addr, port, public}), one per port it has in a subnet."""
    if m.get("nodes"):
        return [(n, dict(v or {})) for n, v in m["nodes"].items()]
    if m.get("node") and m.get("ports"):           # one node with a port in each zone's subnet
        return [(m["node"], dict(v or {})) for _, v in sorted(m["ports"].items())]
    if m.get("node"):
        return [(m["node"], {k: v for k, v in m.items() if k != "node"})]
    return []


def _endpoint_map(w: World) -> dict:
    """GWLB endpoints by Name tag: `gwlb_endpoints`, or a GatewayLoadBalancer endpoint listed in `vpc_endpoints`."""
    return {**(w.lab.get("vpc_endpoints") or {}), **(w.lab.get("gwlb_endpoints") or {})}


def _subnet_for(w: World, addr: str, subnet_ids: list[str]) -> dict | None:
    ip = ipaddress.ip_address(addr)
    for sid in subnet_ids:
        s = w.subnets.get(sid)
        if s and ip in ipaddress.ip_network(s["CidrBlock"]):
            return s
    return None


def _lb_subnets(lb: dict) -> list[str]:
    return [z.get("SubnetId", "") for z in lb.get("AvailabilityZones", [])]


def vms(w: World) -> list[Vm]:
    """Load balancer nodes and gateway load balancer endpoints, as VMs in their subnets."""
    out: list[Vm] = []
    lbmap = w.lab.get("load_balancers") or {}
    for lb in w.s.get("load_balancers", []):
        m = lbmap.get(lb.get("LoadBalancerName", ""))
        if not m:
            continue
        for node, nm in _nodes(m):
            if not nm.get("addr") or not nm.get("router_port"):
                continue
            sub = _subnet_for(w, nm["addr"], _lb_subnets(lb))
            if not sub:
                w.warn(f"load balancer {lb['LoadBalancerName']}: {node}'s address {nm['addr']} is in none of its "
                       "subnets, so that node isn't built")
                continue
            r = w.router(sub["VpcId"])
            if not r:
                continue
            eni = {"NetworkInterfaceId": f"eni-elb-{lb['LoadBalancerName']}-{node}", "PrivateIpAddress": nm["addr"],
                   "PrivateIpAddresses": [{"PrivateIpAddress": nm["addr"]}], "SubnetId": sub["SubnetId"],
                   "Groups": [{"GroupId": g} for g in lb.get("SecurityGroups") or []], "SourceDestCheck": True,
                   "Description": f"ELB {lb.get('Type', 'application')} {lb['LoadBalancerName']}",
                   "pyite:kind": "lb", "pyite:lb": lb["LoadBalancerArn"], "pyite:public": str(nm.get("public") or "")}
            out.append(Vm(node, nm.get("port", "eth1"), r, nm["router_port"], eni, sub, w.vpcs[sub["VpcId"]]))
    epmap = _endpoint_map(w)
    for e in w.s.get("vpc_endpoints", []):
        m = epmap.get(name(e))
        if e.get("VpcEndpointType") != "GatewayLoadBalancer" or not m or not m.get("addr"):
            continue
        sub = _subnet_for(w, m["addr"], e.get("SubnetIds", []))
        if not sub or not w.router(sub["VpcId"]):
            w.warn(f"gateway load balancer endpoint {e['VpcEndpointId']} ({name(e)}): address {m['addr']} is in "
                   "none of its subnets, so it isn't built")
            continue
        eni = {"NetworkInterfaceId": f"eni-{e['VpcEndpointId']}", "PrivateIpAddress": m["addr"],
               "PrivateIpAddresses": [{"PrivateIpAddress": m["addr"]}], "SubnetId": sub["SubnetId"], "Groups": [],
               "SourceDestCheck": False, "Description": f"VPC Endpoint Interface {e['VpcEndpointId']}",
               "pyite:kind": "gwlbe", "pyite:endpoint": e["VpcEndpointId"]}
        out.append(Vm(m["node"], m.get("port", "eth1"), w.router(sub["VpcId"]), m["router_port"], eni, sub,
                      w.vpcs[sub["VpcId"]]))
    return out


def endpoint_vm(w: World, vpce_id: str) -> Vm | None:
    """The endpoint a route's GatewayId vpce-… names, if it is a mapped gateway load balancer endpoint."""
    return next((v for v in w.vms() if v.eni.get("pyite:endpoint") == vpce_id), None)


# targets ------------------------------------------------------------------------------------------------------------
def _target_groups(w: World, lb: dict) -> list[tuple[dict, dict]]:
    """(listener, target group) for every listener's forward action."""
    tgs = {t["TargetGroupArn"]: t for t in w.s.get("target_groups", [])}
    out = []
    for ln in lb.get("Listeners", []):
        for a in ln.get("DefaultActions", []):
            if a.get("Type") != "forward":
                continue
            arns = [a["TargetGroupArn"]] if a.get("TargetGroupArn") else [
                t["TargetGroupArn"] for t in (a.get("ForwardConfig") or {}).get("TargetGroups", [])]
            for arn in arns[:1]:
                if arn in tgs:
                    out.append((ln, tgs[arn]))
    return out


def _targets(w: World, tg: dict) -> list[tuple[str, int, str, str]]:
    """(address, port, zone, what) of each registered target."""
    vms = [v for v in w.vms() if v.eni.get("pyite:kind") is None]
    out = []
    for t in tg.get("Targets", []):
        tid, port = t.get("Id", ""), int(t.get("Port") or tg.get("Port") or 0)
        vm = None
        if tid.startswith("i-"):
            vm = next((v for v in vms if (v.eni.get("Attachment") or {}).get("InstanceId") == tid
                       and (v.eni.get("Attachment") or {}).get("DeviceIndex", 0) == 0), None) or next(
                (v for v in vms if (v.eni.get("Attachment") or {}).get("InstanceId") == tid), None)
            if not vm:
                w.warn(f"target group {tg.get('TargetGroupName')}: target {tid} isn't on a lab node")
                continue
            out.append((vm.ip, port, vm.subnet.get("AvailabilityZone", ""), f"{tid} ({vm.node})"))
        else:
            try:
                ip = ipaddress.ip_address(tid)
            except ValueError:
                w.warn(f"target group {tg.get('TargetGroupName')}: target {tid} isn't modeled")
                continue
            vm = next((v for v in vms if tid in v.ips), None)
            zone = vm.subnet.get("AvailabilityZone", "") if vm else t.get("AvailabilityZone", "")
            if not zone:
                sub = next((s for s in w.s["subnets"] if ip in ipaddress.ip_network(s["CidrBlock"])), {})
                zone = sub.get("AvailabilityZone", "")
            out.append((tid, port, zone, f"{tid}" + (f" ({vm.node})" if vm else "")))
    return out


def _matcher(tg: dict) -> str:
    """The target group's success codes ("200", "200-299", "200,302") as an HAProxy http-check line."""
    codes = str((tg.get("Matcher") or {}).get("HttpCode") or "200")
    if re.fullmatch(r"\d{3}", codes):
        return f"http-check expect status {codes}"
    alts = []
    for part in codes.split(","):
        lo, _, hi = part.strip().partition("-")
        lo, hi = int(lo), int(hi or lo)
        while lo <= hi:                         # whole hundreds as 2[0-9][0-9], the rest one by one
            if lo % 100 == 0 and lo + 99 <= hi:
                alts.append(f"{lo // 100}[0-9][0-9]")
                lo += 100
            else:
                alts.append(str(lo))
                lo += 1
    return f"http-check expect rstatus ^({'|'.join(alts)})$"


def _haproxy(w: World, lb: dict, vms: list[Vm]) -> tuple[str, list[str]]:
    """One HAProxy configuration for one load balancer node (all its ports: one per zone), and what it is made of."""
    http = lb.get("Type", "application") == "application"
    cross = http or str(lb.get("Attributes", {}).get("load_balancing.cross_zone.enabled", "false")).lower() == "true"
    lbn = lb["LoadBalancerName"]
    cfg = ["global", f"  stats socket {SOCK.format(lbn)} mode 600 level admin",
           "defaults", "  timeout connect 5s",
           # idle timeouts: an application load balancer's default 60 s, a network load balancer's TCP 350 s
           f"  timeout client {60 if http else 350}s", f"  timeout server {60 if http else 350}s"]
    why, done = [], set()
    for vm in vms:
        my_zone = vm.subnet.get("AvailabilityZone", "")
        sfx = f"-{my_zone}" if len(vms) > 1 else ""
        for ln, tg in _target_groups(w, lb):
            proto, port = ln.get("Protocol", ""), ln.get("Port")
            if proto not in ("HTTP", "TCP"):
                if vm is vms[0]:
                    w.warn(f"load balancer {lbn}: a {proto} listener on {port} isn't modeled (HTTP and TCP only)")
                continue
            be = re.sub(r"[^A-Za-z0-9_.-]", "-", tg.get("TargetGroupName", "tg")) + ("" if cross else sfx)
            mode = "http" if proto == "HTTP" else "tcp"
            cfg += [f"frontend {lbn}-{port}{sfx}", f"  bind {vm.ip}:{port}", f"  mode {mode}", f"  default_backend {be}"]
            if mode == "http":
                cfg += ["  option forwardfor", "  http-request set-header X-Forwarded-Proto http",
                        f"  http-request set-header X-Forwarded-Port {port}"]
            if be in done:
                continue
            done.add(be)
            cfg += [f"backend {be}", f"  mode {mode}", "  balance roundrobin"]
            if len(vms) > 1:            # the targets see the address of the load balancer's node in their zone
                cfg.append(f"  source {vm.ip}")
            hc = tg.get("HealthCheckProtocol") or ("HTTP" if mode == "http" else "TCP")
            if tg.get("HealthCheckEnabled", True) is not False and hc in ("HTTP", "HTTPS"):
                cfg += [f"  option httpchk GET {tg.get('HealthCheckPath') or '/'}", f"  {_matcher(tg)}"]
            inter = int(tg.get("HealthCheckIntervalSeconds") or 30)
            cfg += [f"  timeout check {int(tg.get('HealthCheckTimeoutSeconds') or 5)}s",
                    f"  default-server inter {inter}s fall {int(tg.get('UnhealthyThresholdCount') or 2)} "
                    f"rise {int(tg.get('HealthyThresholdCount') or 5)}"]
            hp = str(tg.get("HealthCheckPort") or "traffic-port")
            used = 0
            for ip, tport, zone, what in _targets(w, tg):
                if not cross and zone and my_zone and zone != my_zone:
                    continue
                check = "" if tg.get("HealthCheckEnabled", True) is False else " check" + (
                    f" port {hp}" if hp.isdigit() else "")
                cfg.append(f"  server {re.sub(r'[^A-Za-z0-9_.-]', '-', what.split()[0])} {ip}:{tport}{check}")
                used += 1
            why.append(f"{proto} {port} -> {tg.get('TargetGroupName')} ({used} targets"
                       + ("" if cross else f" in {my_zone}, cross-zone off") + ")")
    return "\n".join(cfg) + "\n", why


def _haproxy_item(lbn: str, cfg: str, why: str) -> Item:
    f, pid = f"/etc/haproxy/cs-{lbn}.cfg", f"/run/haproxy-cs-{lbn}.pid"
    start = (f"if [ -s {pid} ] && kill -0 $(cat {pid}) 2>/dev/null; then haproxy -D -f {f} -p {pid} -sf $(cat {pid}); "
             f"else haproxy -D -f {f} -p {pid}; fi >/dev/null 2>&1 </dev/null")
    return Item(f"haproxy {lbn}", [f"mkdir -p /etc/haproxy && cat > {f} <<'CFG'\n{cfg}CFG", f"haproxy -c -q -f {f}",
                                   start],
                [f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; rm -f {pid} {f} {SOCK.format(lbn)}; true"], why=why)


# gateway load balancers ---------------------------------------------------------------------------------------------
def _mac(k: int, side: int) -> str:
    """The Geneve link's inner MAC addresses: the same on every appliance (side 2) and on each of the load balancer's
    devices (side 1), so an appliance that doesn't run the cloudsync agent can set up gnv0 from fixed text:
        ip link add gnv0 type geneve id 1 remote <GWLB address> dstport 6081
        ip link set gnv0 address 02:00:a9:fe:00:02 mtu 1500 up
        ip addr replace 169.254.61.2/30 dev gnv0
        ip neigh replace 169.254.61.1 lladdr 02:00:a9:fe:00:01 dev gnv0 nud permanent
        ip route replace default via 169.254.61.1 dev gnv0 onlink table 61; ip rule add pref 61 iif gnv0 lookup 61
    (k is kept for the callers; each device is its own Ethernet link, so the same address on several is fine)."""
    return f"02:00:a9:fe:00:{side:02x}"


def _gwlb(w: World, plan: Plan, lb: dict, lbvms: list[Vm]) -> None:
    lbn, arn = lb["LoadBalancerName"], lb["LoadBalancerArn"]
    if not lbvms:
        return
    g = lbvms[0]
    apps: list[tuple[str, str]] = []                          # (address, what)
    hc: dict = {}
    for _, tg in _target_groups(w, lb):
        if tg.get("Protocol") != "GENEVE":
            w.warn(f"gateway load balancer {lbn}: target group {tg.get('TargetGroupName')} isn't GENEVE")
            continue
        apps += [(ip, what) for ip, _, _, what in _targets(w, tg)]
        hc = hc or tg
    apps = sorted(set(apps))[:15]
    eps = [v for v in w.vms() if v.eni.get("pyite:kind") == "gwlbe" and _endpoint_lb(w, v) == arn][:15]
    node = g.node
    plan.add(node, Item("gwlb base", [
        "sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0 "
        "net.ipv4.conf.all.send_redirects=0", f"ip link set {g.port} mtu {JUMBO}"],
        why=f"gateway load balancer {lbn}"))
    plan.add(g.router, Item(f"jumbo {g.router_port}", [f"ip link set {g.router_port} mtu {JUMBO}"],
                            why=f"{lbn}: Geneve needs room for 50 more bytes"))
    by_ip = {v.ip: v for v in w.vms()}
    for k, (ip, what) in enumerate(apps, 1):
        dev = f"gnv{k}"
        plan.add(node, Item(f"geneve {dev} {ip}", [
            f"ip link del {dev} 2>/dev/null; ip link add {dev} type geneve id 1 remote {ip} dstport {GENEVE_PORT}",
            f"ip link set {dev} address {_mac(k, 1)} mtu 1500 up",
            f"sysctl -qw net.ipv4.conf.{dev}.rp_filter=0 net.ipv4.conf.{dev}.send_redirects=0",
            f"ip neigh replace 169.254.61.2 lladdr {_mac(k, 2)} dev {dev} nud permanent",
            f"ip route replace default via 169.254.61.2 dev {dev} onlink table {6100 + k}",
            f"ip rule del pref {6100 + k} 2>/dev/null; ip rule add pref {6100 + k} fwmark {k}/0xff lookup {6100 + k}",
            # #1676: the kernel routes the Geneve outer packet with the inner packet's mark, so without this rule
            # it would match the one above and loop back into the tunnel (dropped): the appliance's own address
            # always takes the main table (eth1)
            f"ip rule del pref {6000 + k} 2>/dev/null; ip rule add pref {6000 + k} to {ip} lookup main"],
            [f"ip rule del pref {6000 + k}", f"ip rule del pref {6100 + k}", f"ip route flush table {6100 + k}",
             f"ip link del {dev}"],
            why=f"{lbn} -> appliance {what} over Geneve (UDP {GENEVE_PORT})"))
        a = by_ip.get(ip)
        if not a:
            continue
        plan.add(a.node, Item("gwlb appliance gnv0", [
            "sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0",
            f"ip link set {a.port} mtu {JUMBO}",
            f"ip link del gnv0 2>/dev/null; ip link add gnv0 type geneve id 1 remote {g.ip} dstport {GENEVE_PORT}",
            f"ip link set gnv0 address {_mac(k, 2)} mtu 1500 up",
            "sysctl -qw net.ipv4.conf.gnv0.rp_filter=0 net.ipv4.conf.gnv0.send_redirects=0",
            "ip addr replace 169.254.61.2/30 dev gnv0",
            f"ip neigh replace 169.254.61.1 lladdr {_mac(k, 1)} dev gnv0 nud permanent",
            "ip route replace default via 169.254.61.1 dev gnv0 onlink table 61",
            "ip rule del pref 61 2>/dev/null; ip rule add pref 61 iif gnv0 lookup 61"],
            ["ip rule del pref 61", "ip route flush table 61", "ip link del gnv0"],
            why=f"target of gateway load balancer {lbn}: Geneve from {g.ip}, the packet goes back the way it came"))
        plan.add(a.router, Item(f"jumbo {a.router_port}", [f"ip link set {a.router_port} mtu {JUMBO}"],
                                why=f"{lbn} appliance {a.node}: Geneve needs room for 50 more bytes"))
    n = len(apps)
    pick, gate = flow_rules(list(range(1, n + 1)), n)
    nft = ["table ip gwlb", "delete table ip gwlb", "table ip gwlb {", "  chain pick {",
           f"    {pick}" if n else "    counter drop", "  }", "  chain gate {", *[f"    {r}" for r in gate], "  }",
           "  chain prerouting {", "    type filter hook prerouting priority mangle; policy accept;"]
    for j, e in enumerate(eps):
        nft += [f'    iifname "{e.port}" ct state new jump pick comment "a new flow from endpoint '
                f'{e.eni["pyite:endpoint"]}: pick a healthy appliance"' if n else
                f'    iifname "{e.port}" counter drop comment "no appliance registered"',
                f'    iifname "{e.port}" ct state new ct mark set ct mark or {(j + 1) << 4:#x}',
                f'    iifname "{e.port}" meta mark set ct mark and 0x0f comment "the flow\'s appliance, both ways"']
        plan.add(node, Item(f"gwlb back {e.port}", [
            f"ip route replace default via {e.gateway} dev {e.port} onlink table {6200 + j + 1}",
            f"ip rule del pref {6300 + j + 1} 2>/dev/null; "
            f"ip rule add pref {6300 + j + 1} fwmark {(j + 1) << 4:#x}/0xff lookup {6200 + j + 1}"],
            [f"ip rule del pref {6300 + j + 1}", f"ip route flush table {6200 + j + 1}"],
            why=f"{lbn}: what the appliance hands back leaves by endpoint {e.eni['pyite:endpoint']}"))
    nft += ['    ct mark and 0x100 == 0x100 jump gate comment "a flow picked while every appliance was unhealthy"',
            '    iifname "gnv*" meta mark set ct mark and 0xf0 comment "handed back: leave by the flow\'s endpoint"',
            "  }", "}"]
    plan.add(node, Item("nft table ip gwlb", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                        ["nft delete table ip gwlb"],
                        why=f"{lbn}: flow stickiness (5-tuple via the connection), {n} appliances, {len(eps)} endpoints"))
    if n and hc.get("HealthCheckEnabled", True) is not False:
        plan.add(node, _health_item(lbn, apps, hc))


# What AWS does when every target is unhealthy (Health checks for Gateway Load Balancer target groups, "Gateway Load
# Balancer target failure scenarios", https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/health-checks.html):
# "When all targets are unhealthy, the Gateway Load Balancer picks a target at random and forwards traffic to it for
# the life of the flow, until it is either reset or has timed out. Because traffic is being forwarded to an unhealthy
# target, traffic is dropped until that target becomes healthy again." (#1849: this model used to fail open.)
# So: with none healthy, a new flow is still hashed to one appliance (its 5-tuple, sticky as always) and its connection
# mark gets bit 0x100; chain gate drops that flow's packets while its appliance is unhealthy, and once the appliance is
# healthy again clears the bit, so the flow is an ordinary existing flow from then on. Flows that started while some
# appliance was healthy never get the bit: they stay with their appliance whatever its health (the default).
# One source for lb.py and the health script on the node (HEALTH below starts with it).
RULES = r"""
ALL_DOWN = 0x100
def flow_rules(up, n):
    hash_ = "ct mark set jhash ip saddr . ip daddr . meta l4proto . th sport . th dport mod %d map { %s }"
    if up:
        pick = hash_ % (n, ", ".join("%d : %d" % (i, up[i % len(up)]) for i in range(n)))
    else:
        pick = hash_ % (n, ", ".join("%d : %#x" % (i, ALL_DOWN | (i + 1)) for i in range(n)))
    gate = []
    for k in range(1, n + 1):
        m = "ct mark and %#x == %#x" % (ALL_DOWN | 0x0f, ALL_DOWN | k)
        gate.append(m + " ct mark set ct mark and 0xff comment \"appliance %d healthy again\"" % k if k in up else
                    m + " counter drop comment \"appliance %d unhealthy: dropped until it is healthy\"" % k)
    return pick, gate
"""
_ns: dict = {}
exec(RULES, _ns)


def flow_rules(up: list[int], n: int) -> tuple[str, list[str]]:
    """Chain pick's rule, which hashes a new flow's 5-tuple to one of the healthy appliances (1..n; with none healthy,
    to any of them, marked 0x100), and chain gate's rules for flows picked while none was healthy (see RULES)."""
    return _ns["flow_rules"](up, n)


def pick_rule(up: list[int], n: int) -> str:
    """Chain pick's rule alone (flow_rules)."""
    return flow_rules(up, n)[0]


HEALTH = RULES + r'''
import json, socket, subprocess, sys, time, urllib.request
c = json.load(open(sys.argv[1]))
n, ok, bad, state = len(c["apps"]), {}, {}, {}
def check(ip):
    try:
        if c["proto"] == "TCP":
            socket.create_connection((ip, c["port"]), c["timeout"]).close()
            return True
        r = urllib.request.urlopen(f"http://{ip}:{c['port']}{c['path']}", timeout=c["timeout"])
        return str(r.status) in c["codes"]
    except Exception as e:
        return str(getattr(e, "code", "")) in c["codes"]
last = None
while True:
    for k, ip in c["apps"]:
        if check(ip):
            ok[k], bad[k] = ok.get(k, 0) + 1, 0
            if ok[k] >= c["healthy"]:
                state[k] = True
        else:
            ok[k], bad[k] = 0, bad.get(k, 0) + 1
            if bad[k] >= c["unhealthy"]:
                state[k] = False
    up = [k for k, _ in c["apps"] if state.get(k, True)]
    if up != last:
        pick, gate = flow_rules(up, n)
        script = "flush chain ip gwlb pick\nadd rule ip gwlb pick " + pick + "\nflush chain ip gwlb gate\n" + "".join(
            "add rule ip gwlb gate " + r + "\n" for r in gate)
        if subprocess.run(["nft", "-f", "-"], input=script, text=True).returncode == 0:
            last = up
            print(time.strftime("%H:%M:%S"), "healthy:", " ".join(ip for k, ip in c["apps"] if k in up) or
                  "none (each new flow goes to one appliance at random and is dropped until it is healthy)",
                  flush=True)
    time.sleep(c["interval"])
'''


def _health_item(lbn: str, apps: list[tuple[str, str]], tg: dict) -> Item:
    """The target group's health checks from the load balancer's node: an unhealthy appliance gets no new flows
    (flows it has keep going to it); with none healthy, a new flow goes to one at random and is dropped until that
    appliance is healthy again, as AWS does (RULES above)."""
    proto = str(tg.get("HealthCheckProtocol") or "TCP").upper()
    port = str(tg.get("HealthCheckPort") or "80")
    conf = {"apps": [[k, ip] for k, (ip, _) in enumerate(apps, 1)], "proto": "TCP" if proto == "TCP" else "HTTP",
            "port": int(port) if port.isdigit() else 80, "path": tg.get("HealthCheckPath") or "/",
            "interval": int(tg.get("HealthCheckIntervalSeconds") or 10),
            "timeout": int(tg.get("HealthCheckTimeoutSeconds") or 5),
            "healthy": int(tg.get("HealthyThresholdCount") or 5), "unhealthy": int(tg.get("UnhealthyThresholdCount") or 2),
            "codes": _codes(tg)}
    # in /etc/pyite, not /usr/local/sbin: a node image may have no /usr/local/sbin
    f, pid, cf = "/etc/pyite/pyite-gwlb-health", f"/run/pyite-gwlb-health-{lbn}.pid", f"/etc/pyite/gwlb-{lbn}.json"
    return Item(f"gwlb health {lbn}", [
        f"mkdir -p /etc/pyite && cat > {f} <<'PY'\n{HEALTH.strip()}\nPY",
        f"cat > {cf} <<'JSON'\n{json.dumps(conf, sort_keys=True)}\nJSON",
        f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; nohup python3 {f} {cf} >>/var/log/pyite-gwlb-health.log 2>&1 "
        f"</dev/null & echo $! > {pid}"],
        [f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; rm -f {pid} {cf}; true"],
        why=f"{lbn}: health checks {conf['proto']} {conf['port']}{conf['path'] if conf['proto'] == 'HTTP' else ''} "
            f"every {conf['interval']} s ({conf['healthy']} up / {conf['unhealthy']} down)")


def _codes(tg: dict) -> list[str]:
    """The matcher's HTTP codes as a list ("200", "200-299", "200,302")."""
    out = []
    for part in str((tg.get("Matcher") or {}).get("HttpCode") or "200-399").split(","):
        a, _, b = part.strip().partition("-")
        if a.isdigit():
            out += [str(c) for c in range(int(a), int(b or a) + 1)]
    return out


def _endpoint_lb(w: World, v: Vm) -> str:
    """The gateway load balancer ARN an endpoint reaches: the map's `gwlb`, the endpoint service, or the only one."""
    m = _endpoint_map(w)
    e = next((x for x in w.s.get("vpc_endpoints", []) if x["VpcEndpointId"] == v.eni.get("pyite:endpoint")), {})
    gw = [lb for lb in w.s.get("load_balancers", []) if lb.get("Type") == "gateway"]
    want = (m.get(name(e)) or {}).get("gwlb")
    if want:
        return next((lb["LoadBalancerArn"] for lb in gw if lb["LoadBalancerName"] == want), "")
    svc = next((s for s in w.s.get("endpoint_services", []) if s.get("ServiceName") == e.get("ServiceName")), {})
    if svc.get("GatewayLoadBalancerArns"):
        return svc["GatewayLoadBalancerArns"][0]
    return gw[0]["LoadBalancerArn"] if len(gw) == 1 else ""


# the pass -----------------------------------------------------------------------------------------------------------
def _unfiltered(w: World, v: Vm) -> None:
    """No security group on this port (a load balancer without one, an endpoint): sg.py's chains would drop all."""
    t = w.tables.get(v.router)
    if not t:
        return
    p = v.router_port
    t.chains.pop(f"{p}_out", None)
    t.chains.pop(f"{p}_in", None)
    if "forward" in t.chains:
        t.chains["forward"] = [x for x in t.chains["forward"]
                               if x not in (f'iifname "{p}" jump {p}_out', f'oifname "{p}" jump {p}_in')]


def build(w: World, plan: Plan) -> None:
    mine = [v for v in w.vms() if v.eni.get("pyite:kind")]
    for v in mine:
        if not v.eni.get("Groups"):
            _unfiltered(w, v)
        if v.eni.get("pyite:kind") == "gwlbe":
            # an endpoint answers for no one: it hands packets on, so it has no default route of its own
            plan.nodes.get(v.node, {}).pop(f"default via {v.gateway}", None)
    # a node with a network interface in a second VPC (map `vpcs:`): its first one keeps the default route
    for node in sorted({v.node for v in w.vms() if not v.eni.get("pyite:kind")}):
        on = [v for v in w.vms() if v.node == node and not v.eni.get("pyite:kind")]
        if len({v.vpc["VpcId"] for v in on}) > 1:
            more = (w.lab["nodes"].get(node) or {}).get("vpcs") or {}
            on.sort(key=lambda v: (name(v.vpc) in more, v.router, v.router_port))
            _source_routes(plan, {"LoadBalancerName": node}, on)
    lbs = {lb["LoadBalancerArn"]: lb for lb in w.s.get("load_balancers", [])}
    for arn, lb in lbs.items():
        lbvms = [v for v in mine if v.eni.get("pyite:lb") == arn]
        if lb.get("Type") == "gateway":
            for v in lbvms[1:]:
                w.warn(f"gateway load balancer {lb['LoadBalancerName']}: one node only, {v.node} isn't used")
            _gwlb(w, plan, lb, lbvms)
            continue
        for node in sorted({v.node for v in lbvms}):
            on = [v for v in lbvms if v.node == node]
            cfg, why = _haproxy(w, lb, on)
            plan.add(node, _haproxy_item(lb["LoadBalancerName"], cfg,
                                         f"{lb.get('Type', 'application')} load balancer {lb['LoadBalancerName']} "
                                         f"on {', '.join(v.ip for v in on)}: " + ("; ".join(why) or "no listeners")))
            if len(on) > 1:
                _source_routes(plan, lb, on)
    plan.files.update({f"lb-{lb['LoadBalancerName']}.txt": _summary(w, lb, mine) for lb in lbs.values()})


def _source_routes(plan: Plan, lb: dict, on: list[Vm]) -> None:
    """A node with a port in each zone answers from each address through that address's own port (its router port
    lets only that address in): a rule per source address; the first port keeps the main default route."""
    for v in on[1:]:
        plan.nodes.get(v.node, {}).pop(f"default via {v.gateway}", None)
    for k, v in enumerate(on):
        t = 7100 + k
        plan.add(v.node, Item(f"source route {v.ip}", [
            f"ip route replace default via {v.gateway} dev {v.port} onlink table {t}",
            f"ip rule del pref {100 + k} 2>/dev/null; ip rule add pref {100 + k} from {v.ip} lookup {t}"],
            [f"ip rule del pref {100 + k}", f"ip route flush table {t}"],
            why=f"{lb['LoadBalancerName']}: what {v.ip} sends leaves by {v.port} ({v.subnet['SubnetId']})"))


def public_pairs(w: World, vpc_ids: list[str]) -> list[tuple[str, str, str]]:
    """(public, private, what) for an internet-facing load balancer's node with a `public` address in the map:
    edge.py maps it on the internet gateway like an Elastic IP."""
    return [(v.eni["pyite:public"], v.ip, v.eni["NetworkInterfaceId"]) for v in w.vms()
            if v.eni.get("pyite:public") and v.subnet.get("VpcId") in vpc_ids]


def _summary(w: World, lb: dict, mine: list[Vm]) -> str:
    """/files/lb-<name>.txt: the load balancer's DNS name, its nodes' addresses, listeners and targets."""
    lines = [f"{lb['LoadBalancerName']}  {lb.get('Type')}  {lb.get('Scheme', '')}  DNS name {lb.get('DNSName', '')}"]
    for v in mine:
        if v.eni.get("pyite:lb") == lb["LoadBalancerArn"]:
            lines.append(f"  node {v.node}  {v.ip}  {v.subnet['SubnetId']} ({v.subnet.get('AvailabilityZone', '')})"
                         + (f"  public {v.eni['pyite:public']}" if v.eni.get("pyite:public") else ""))
    for ln, tg in _target_groups(w, lb):
        lines.append(f"  listener {ln.get('Protocol') or '-'} {ln.get('Port') or '-'} -> {tg.get('TargetGroupName')} "
                     f"({tg.get('Protocol')} {tg.get('Port')})")
        lines += [f"    target {what}  {ip}:{port}  {zone}" for ip, port, zone, what in _targets(w, tg)]
    return "\n".join(lines) + "\n"

