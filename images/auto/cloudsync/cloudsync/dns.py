"""Route 53 in a VPC (sync2:dns): private hosted zones, the VPC's resolver, Resolver endpoints and rules.

The VPC's router node (a pyite/host node: Unbound) plays the VPC's resolver, the Route 53 Resolver as a VPC sees it:
  - it answers on the VPC's base + 2 address (10.20.0.2 in 10.20.0.0/16) and on 169.254.169.253, both on a dummy
    device rslv0, while the VPC's enableDnsSupport is true;
  - private hosted zones associated with the VPC (and the private DNS names of its interface endpoints) are served
    only while enableDnsHostnames is true as well, so another VPC's resolver gives the public answer: split horizon;
  - Resolver rules associated with the VPC come first: the most specific rule for a name wins; a FORWARD rule sends
    the name and all its subdomains through its outbound endpoint to its target addresses, a SYSTEM rule keeps a
    subdomain with the resolver (a private zone, else the public answer). Without a rule, the most specific private
    zone answers (a name missing in it is NXDOMAIN); without either, the public answer: the map's `dns: upstream`.
  - inbound endpoint addresses (in the VPC's subnets) answer as the VPC's resolver does; outbound endpoint addresses
    are the source of every forwarded query. Both follow their subnet's route table (an ip rule `from <address>`).

How Unbound does it, per VPC, on the router (files in /etc/pyite/r53/<vpc>/, logs in /var/log/unbound-<vpc>*.log):
  auth      an Unbound with the zones as auth-zones (authoritative, on 127.0.0.1, port 5300 + 20 k)
  out-<ep>  one Unbound per outbound endpoint (127.0.0.1, the next ports): outgoing-interface = the endpoint's
            addresses, a forward-zone per FORWARD rule that uses it, to the rule's targets
  resolver  the VPC's resolver (base + 2, 169.254.169.253, inbound endpoint addresses): one forward-zone per name
            that has a rule or a zone, pointing at what wins for that name (auth, out-<ep> or upstream), so the
            closest enclosing forward-zone Unbound picks is exactly the rule or zone AWS would pick.

The map:
    dns:
      upstream: [10.250.0.53]     # the lab's "Internet" DNS: names in no private zone and no rule (else root hints)
      resolv_conf: true           # VMs in a resolver's VPC get `nameserver <base + 2>` (default true)
    resolvers:                    # optional: a node of its own plays the VPC's resolver (else the VPC's router)
      vpc-app: {node: rsa, router_port: eth6, port: eth1, public: [10.250.0.53]}   # public: overrides upstream
    resolver_endpoints:           # optional, Name tag -> {node}: the endpoints always live on the VPC's resolver
`cloudsync` also serves a summary of zones, endpoints and rules at http://<api>:5001/files/dns.txt.
Resolver query logging configurations associated with a VPC make its resolver log the queries it answers:
querylog.py (#1848)."""
from __future__ import annotations

import hashlib
import ipaddress
import re

from .aws import name
from .items import Item, Plan
from .world import World

LINK_LOCAL = "169.254.169.253"
DIR = "/etc/pyite/r53"


# the snapshot's part ------------------------------------------------------------------------------------------------
def add(s: dict, ec2, r53, resolver) -> None:
    """Route 53 zones (with their VPCs and records), each VPC's DNS attributes, Resolver endpoints (with their
    addresses), rules and rule associations, VPC endpoints. Lists only, so snapshot_regions can join regions."""
    zones = []
    for z in r53.list_hosted_zones().get("HostedZones", []):
        g = r53.get_hosted_zone(Id=z["Id"])
        recs, start = [], {}
        while True:
            r = r53.list_resource_record_sets(HostedZoneId=z["Id"], **start)
            recs += r.get("ResourceRecordSets", [])
            if not r.get("IsTruncated"):
                break
            start = {"StartRecordName": r["NextRecordName"], "StartRecordType": r["NextRecordType"]}
        zones.append(dict(z, VPCs=g.get("VPCs", []), Records=recs))
    s["hosted_zones"] = zones
    attrs = []
    for v in s["vpcs"]:
        a = {"VpcId": v["VpcId"]}
        for attr, key in (("enableDnsSupport", "EnableDnsSupport"), ("enableDnsHostnames", "EnableDnsHostnames")):
            a[key] = ec2.describe_vpc_attribute(VpcId=v["VpcId"], Attribute=attr).get(key, {}).get("Value", False)
        attrs.append(a)
    s["vpc_dns_attributes"] = attrs
    eps = [e for e in resolver.list_resolver_endpoints().get("ResolverEndpoints", [])
           if e.get("Status") not in ("DELETING", "ACTION_NEEDED")]
    for e in eps:
        e["IpAddresses"] = resolver.list_resolver_endpoint_ip_addresses(
            ResolverEndpointId=e["Id"]).get("IpAddresses", [])
    s["resolver_endpoints"] = eps
    s["resolver_rules"] = [x for x in resolver.list_resolver_rules().get("ResolverRules", [])
                           if x.get("Status") != "DELETING"]
    # moto 5.2.7 answered HTTP 500 here while an association has no name: moto patch 07 (Gitea #1583)
    s["resolver_rule_associations"] = [
        x for x in resolver.list_resolver_rule_associations().get("ResolverRuleAssociations", [])
        if x.get("Status") not in ("DELETING", "FAILED")]
    if "vpc_endpoints" not in s:        # the inspect part reads them too
        out, token = [], None
        while True:
            r = ec2.describe_vpc_endpoints(**({"NextToken": token} if token else {}))
            out += r.get("VpcEndpoints", [])
            token = r.get("NextToken")
            if not token:
                break
        s["vpc_endpoints"] = [e for e in out if str(e.get("State", "")).lower() not in ("deleted", "deleting", "failed")]
    from . import querylog              # Resolver query logging: configurations and the VPCs they log (#1848)
    querylog.add(s, resolver)


# names ----------------------------------------------------------------------------------------------------------------
def fqdn(n: str) -> str:
    n = (n or "").strip().lower().rstrip(".")
    return n + "." if n else "."


def under(n: str, parent: str) -> bool:
    """n is parent or one of its subdomains (both fully qualified)."""
    return parent == "." or n == parent or n.endswith("." + parent)


def service_dns_name(service: str) -> str:
    """An AWS service's regional name, the one an interface endpoint's private DNS answers:
    com.amazonaws.us-east-1.monitoring -> monitoring.us-east-1.amazonaws.com."""
    m = re.match(r"^com\.amazonaws\.([a-z0-9-]+)\.(.+)$", service or "")
    return fqdn(f"{m.group(2)}.{m.group(1)}.amazonaws.com") if m else ""


def slug(s: str) -> str:
    return re.sub(r"[^A-Za-z0-9_.-]", "-", s)[:40]


# the VPC side ---------------------------------------------------------------------------------------------------------
def attributes(w: World, vpc_id: str) -> tuple[bool, bool]:
    """(enableDnsSupport, enableDnsHostnames); AWS's defaults for a VPC that isn't the default VPC: true, false."""
    a = next((x for x in w.s.get("vpc_dns_attributes", []) if x["VpcId"] == vpc_id), None)
    return (a.get("EnableDnsSupport", True), a.get("EnableDnsHostnames", False)) if a else (True, False)


def base2(w: World, vpc_id: str) -> str:
    """The resolver's address in the VPC: the primary IPv4 range's network address + 2."""
    return str(ipaddress.ip_network(w.vpcs[vpc_id]["CidrBlock"]).network_address + 2)


def subnet_of(w: World, vpc_id: str, ip: str) -> dict | None:
    a = ipaddress.ip_address(ip)
    return next((s for s in w.s["subnets"] if s["VpcId"] == vpc_id and a in ipaddress.ip_network(s["CidrBlock"])),
                None)


def subnet_table(w: World, subnet_id: str) -> tuple[int, str] | None:
    """The kernel table number of a subnet's route table (its explicit association, else the VPC's main table),
    numbered as routes.py numbers it."""
    sub = w.subnets.get(subnet_id)
    if not sub:
        return None
    main = None
    for rt in w.s["route_tables"]:
        for a in rt.get("Associations", []):
            if a.get("SubnetId") == subnet_id:
                return w.numbers.get(rt["RouteTableId"], 100), rt["RouteTableId"]
            if a.get("Main") and rt["VpcId"] == sub["VpcId"]:
                main = rt
    return (w.numbers.get(main["RouteTableId"], 100), main["RouteTableId"]) if main else None


def zones_for(w: World, vpc_id: str) -> list[dict]:
    """The zones the VPC's resolver serves: private hosted zones associated with the VPC, and the private DNS names
    of the VPC's interface endpoints (AWS keeps those in a zone it manages), as {name, records, why}."""
    out = []
    for z in w.s.get("hosted_zones", []):
        if not (z.get("Config") or {}).get("PrivateZone"):
            continue
        if any(v.get("VPCId") == vpc_id for v in z.get("VPCs", [])):
            out.append({"name": fqdn(z["Name"]), "records": z.get("Records", []),
                        "why": f"private hosted zone {z['Id'].split('/')[-1]}"})
    from .endpoints import private_dns
    for n, addrs, why in private_dns(w, vpc_id):
        out.append({"name": n, "why": why,
                    "records": [{"Name": n, "Type": "A", "TTL": 60, "ResourceRecords": [{"Value": a} for a in addrs]}]})
    return out


def rules_for(w: World, vpc_id: str) -> list[dict]:
    rules = {r["Id"]: r for r in w.s.get("resolver_rules", [])}
    out = []
    for a in w.s.get("resolver_rule_associations", []):
        r = rules.get(a.get("ResolverRuleId", ""))
        if a.get("VPCId") == vpc_id and r and r.get("RuleType") in ("FORWARD", "SYSTEM"):
            out.append(r)
    return out


def rdata(typ: str, value: str) -> str:
    """A record's value as zone-file text: names in it fully qualified, as Route 53 reads them."""
    f = value.split()
    if typ in ("CNAME", "NS", "PTR") and f:
        return fqdn(f[0])
    if typ == "MX" and len(f) == 2:
        return f"{f[0]} {fqdn(f[1])}"
    if typ == "SRV" and len(f) == 4:
        return " ".join(f[:3] + [fqdn(f[3])])
    return value


def zone_text(z: dict) -> str:
    """A zone file from the zone's record sets. SOA and NS are the lab's own (moto 5.2.7's SOA value is not zone-file
    text, and nothing asks the zone's name servers here)."""
    n0 = z["name"]
    lines = [f"$ORIGIN {n0}", f"{n0} 60 IN SOA localhost. hostmaster.{n0} 1 7200 900 1209600 60", f"{n0} 60 IN NS localhost."]
    for r in z["records"]:
        if r.get("AliasTarget") or r.get("Type") in ("SOA", "NS") and fqdn(r["Name"]) == n0:
            continue                          # aliases: warned by the caller
        n = fqdn(r["Name"].replace("\\052", "*"))
        for v in r.get("ResourceRecords", []):
            lines.append(f"{n} {r.get('TTL', 300)} IN {r['Type']} {rdata(r['Type'], v['Value'])}")
    return "\n".join(lines) + "\n"


def server(vpc: str, part: str, interfaces: list[str], extra: list[str], allow: str) -> list[str]:
    tag = vpc if part == "resolver" else f"{vpc}-{part}"
    return ["server:", '  username: ""', '  chroot: ""', f'  directory: "{DIR}/{vpc}"',
            f'  pidfile: "/run/unbound-{tag}.pid"', f'  logfile: "/var/log/unbound-{tag}.log"', "  use-syslog: no",
            "  verbosity: 1", "  log-queries: yes", "  log-replies: yes", "  do-ip6: no", "  ip-freebind: yes",
            '  module-config: "iterator"', "  do-not-query-localhost: no", "  qname-minimisation: no",
            "  unblock-lan-zones: yes", "  insecure-lan-zones: yes", f"  access-control: {allow} allow",
            # #1701: Route 53 Resolver has no 900 s hold-down of a forward target that once timed out
            "  infra-keep-probing: yes", "  infra-host-ttl: 60"] + \
        [f"  interface: {i}" for i in interfaces] + [f"  {x}" for x in extra]


def instance_item(node_dir: str, tag: str, conf: list[str], files: dict[str, str], why: str) -> Item:
    """Write an Unbound instance's files, check them and (re)start it; undo stops it."""
    path = f"{node_dir}/{tag}.conf"
    cmds = [f"mkdir -p {node_dir}/zones"]
    for fn, text in files.items():
        cmds.append(f"cat > {node_dir}/{fn} <<'ZONE'\n{text}ZONE")
    cmds += [f"cat > {path} <<'CONF'\n" + "\n".join(conf) + "\nCONF",
             f"unbound-checkconf {path} >/dev/null",
             stop(tag) + f"unbound -c {path}"]
    return Item(f"unbound {tag}", cmds,
                [stop(tag) + f"rm -f {path}"], why=why)


def stop(tag: str) -> str:
    """Stop an instance and wait until it has let go of its ports (at most 3 s)."""
    pf = f"/run/unbound-{tag}.pid"
    return (f"if [ -f {pf} ]; then p=$(cat {pf}); kill $p 2>/dev/null; for i in $(seq 30); do "
            f"kill -0 $p 2>/dev/null || break; sleep 0.1; done; rm -f {pf}; fi; ")


def endpoints_in(w: World, vpc_id: str, direction: str) -> list[dict]:
    return [e for e in w.s.get("resolver_endpoints", [])
            if e.get("HostVPCId") == vpc_id and e.get("Direction") == direction]


def ep_ips(e: dict) -> list[tuple[str, str]]:
    """(address, subnet id) of an endpoint, in a stable order."""
    return sorted((a["Ip"], a["SubnetId"]) for a in e.get("IpAddresses", [])
                  if a.get("Ip") and a.get("Status", "ATTACHED") not in ("DELETING", "FAILED_CREATION"))


def build(w: World, plan: Plan) -> None:
    dns = w.lab.get("dns") or {}
    upstream = [str(a) for a in (dns.get("upstream") or [])]
    summary: list[str] = []
    per_node: dict[str, int] = {}
    views: list[dict] = []                 # for querylog.py: each VPC resolver's addresses and forwarding decisions
    for e in w.s.get("resolver_endpoints", []):
        m = w.lab.get("resolver_endpoints", {}).get(e.get("Name") or "") or {}
        v = w.vpcs.get(e.get("HostVPCId", ""), {})
        rn = ((w.lab.get("resolvers") or {}).get(name(v)) or {}).get("node") or w.router(e.get("HostVPCId", ""))
        if m.get("node") and m["node"] != rn:
            w.warn(f"Resolver endpoint {e['Id']} ({e.get('Name')}): it lives on its VPC's resolver {rn} in this model")
    for vpc in w.mapped_vpcs():
        vid, vname, r = vpc["VpcId"], name(vpc) or vpc["VpcId"], w.router(vpc["VpcId"])
        support, hostnames = attributes(w, vid)
        zones = zones_for(w, vid) if support and hostnames else []
        rules = rules_for(w, vid) if support else []
        inbound, outbound = endpoints_in(w, vid, "INBOUND"), endpoints_in(w, vid, "OUTBOUND")
        res = (w.lab.get("resolvers") or {}).get(vname) or {}
        if not (dns or res or zones or rules or inbound or outbound):
            continue                          # this lab has no DNS: build nothing
        # (#1751: a VPC in the map's resolvers: gets its resolver with only the public answer, as every AWS VPC does)
        rn = res.get("node") or r                # the node that plays the VPC's resolver: the router by default
        up = [str(a) for a in res.get("public") or []] or upstream
        if rn != r and not res.get("router_port"):
            w.warn(f"{vname}: resolver node {rn} needs router_port (and port) in the lab's map")
            continue
        k = per_node.get(rn, 0)
        per_node[rn] = k + 1
        v, node_dir = slug(vname), f"{DIR}/{slug(vname)}"
        port0 = 5300 + 20 * k
        summary.append(f"== {vname} ({vid}) on {rn}: enableDnsSupport {str(support).lower()}, enableDnsHostnames "
                       f"{str(hostnames).lower()}")
        if not support:
            summary.append("   no resolver: enableDnsSupport is false")
        # addresses on rslv0, and the endpoints' source routing
        addrs: list[tuple[str, str]] = []           # (address, why)
        if support:
            addrs.append((base2(w, vid), f"{vid} resolver at base + 2"))
            if k == 0:
                addrs.append((LINK_LOCAL, f"{vid} resolver at {LINK_LOCAL}"))
            else:
                w.warn(f"{vname}: {rn} is the resolver of a second VPC, which gets no {LINK_LOCAL}")
        ep_addrs: list[tuple[str, str, dict]] = []
        for e in inbound + outbound:
            for ip, sub in ep_ips(e):
                ep_addrs.append((ip, sub, e))
                addrs.append((ip, f"{e['Id']} ({e.get('Name')}) {e['Direction'].lower()} endpoint in {sub}"))
        if addrs:
            plan.add(rn, Item("dummy rslv0", ["ip link add rslv0 type dummy 2>/dev/null; ip link set rslv0 up"],
                             ["ip link del rslv0"], why="the resolver's own addresses"))
        for ip, why in addrs:
            plan.add(rn, Item(f"dns address {ip}", [f"ip addr replace {ip}/32 dev rslv0"],
                              [f"ip addr del {ip}/32 dev rslv0"], why=why))
        if rn != r:
            resolver_link(w, plan, vid, r, rn, res, [a for a, _ in addrs], ep_addrs)
        for ip, sub, e in ep_addrs:
            t = subnet_table(w, sub)
            if not t:
                continue
            pref = w.numbers.get(f"rule from {ip}", 50)        # stable, and unique on the node
            table = t[0] if rn == r else 200                   # on a resolver node: its link to the router
            plan.add(rn, Item(f"rule from {ip}", [
                f"ip rule del pref {pref} 2>/dev/null; ip rule add pref {pref} from {ip} lookup {table}"],
                [f"ip rule del pref {pref} from {ip}"],
                why=f"{e['Id']} address {ip} follows {sub}'s route table {t[1]}"))
        inbound_filter(w, plan, rn, inbound)
        outbound_filter(w, plan, r, rn, res, outbound)
        if not support:
            continue
        # auth: the zones
        files, auth_conf = {}, []
        for z in zones:
            fn = f"zones/{slug(z['name'].rstrip('.') or 'root')}.zone"
            files[fn] = zone_text(z)
            auth_conf += ["auth-zone:", f'  name: "{z["name"]}"', f'  zonefile: "{node_dir}/{fn}"',
                          "  for-downstream: yes", "  for-upstream: no", "  fallback-enabled: no"]
            for rec in z["records"]:
                if rec.get("AliasTarget"):
                    w.warn(f"{z['name']} {rec['Name']}: alias records aren't modeled")
            summary.append(f"   zone {z['name']} ({z['why']}): " + ", ".join(
                f"{fqdn(x['Name'])} {x['Type']} " + " ".join(y["Value"] for y in x.get("ResourceRecords", []))
                for x in z["records"] if x.get("Type") not in ("SOA", "NS")))
        auth_addr = f"127.0.0.1@{port0}"
        if zones:
            plan.add(rn, instance_item(node_dir, f"{v}-auth", server(v, "auth", [auth_addr], [], "127.0.0.0/8")
                                      + auth_conf, files, f"{vid} private zones: " + ", ".join(z["name"] for z in zones)))
        # out-<ep>: forwarders that send from the outbound endpoint's addresses
        out_addr: dict[str, str] = {}
        rules_by_ep: dict[str, list[dict]] = {}
        for rule in rules:
            if rule["RuleType"] == "FORWARD":
                rules_by_ep.setdefault(rule.get("ResolverEndpointId", ""), []).append(rule)
        for j, e in enumerate(sorted(outbound, key=lambda x: x["Id"])):
            out_addr[e["Id"]] = f"127.0.0.1@{port0 + 1 + j}"
            ips = [ip for ip, _ in ep_ips(e)]
            conf = server(v, f"out-{e['Id']}", [out_addr[e["Id"]]], [f"outgoing-interface: {ip}" for ip in ips],
                          "127.0.0.0/8")
            for rule in sorted(rules_by_ep.get(e["Id"], []), key=lambda x: fqdn(x["DomainName"])):
                conf += ["forward-zone:", f'  name: "{fqdn(rule["DomainName"])}"'] + [
                    f"  forward-addr: {t['Ip']}@{t.get('Port') or 53}" for t in rule.get("TargetIps", []) if t.get("Ip")]
            summary.append(f"   outbound endpoint {e['Id']} ({e.get('Name')}): {', '.join(ips)}")
            plan.add(rn, instance_item(node_dir, f"{v}-out-{e['Id']}", conf, {},
                                      f"{e['Id']} ({e.get('Name')}) outbound endpoint, sending from {', '.join(ips)}"))
        for e in inbound:
            summary.append(f"   inbound endpoint {e['Id']} ({e.get('Name')}): "
                           + ", ".join(ip for ip, _ in ep_ips(e)))
        # resolver: what wins for each name with a rule or a zone
        decisions = decide(w, vname, zones, rules, up, auth_addr, out_addr)
        conf = server(v, "resolver", [a for a, _ in addrs if a not in [x for x, _, _ in ep_addrs]]
                      + [ip for ip, _, e in ep_addrs if e["Direction"] == "INBOUND"],
                      ["# zones " + hashlib.sha256("".join(files.values()).encode()).hexdigest()[:12]
                       + ": a zone change restarts the resolver too (an empty cache)"], "0.0.0.0/0")
        ep_of = {a: e for e, a in out_addr.items()}
        sub0 = next((s for s in w.s["subnets"] if s["VpcId"] == vid and s.get("AvailabilityZone")), {})
        views.append({"vpc": vid, "node": rn, "account": vpc.get("OwnerId") or "123456789012",
                      "region": (sub0.get("AvailabilityZone") or "us-east-1a")[:-1],
                      "addrs": {**{a: "" for a, _ in addrs if a not in [x for x, _, _ in ep_addrs]},
                                **{ip: e["Id"] for ip, _, e in ep_addrs if e["Direction"] == "INBOUND"}},
                      # every name with a decision: its outbound endpoint if a forwarding rule wins, else ""
                      "forward": {n: ep_of.get(fwd[0], "") if len(fwd) == 1 else ""
                                  for n, (fwd, _) in decisions.items()}})
        for n, (fwd, why) in decisions.items():
            summary.append(f"   {n:<32} -> {why}")
            if fwd:
                conf += ["forward-zone:", f'  name: "{n}"'] + [f"  forward-addr: {a}" for a in fwd]
        plan.add(rn, instance_item(node_dir, v, conf, {}, f"{vid} resolver: " + "; ".join(
            f"{n} {why}" for n, (_, why) in decisions.items())))
        # a new resolver configuration restarts it with an empty cache: the query log's cache starts again too
        views[-1]["resolver"] = hashlib.sha256("\n".join(conf).encode()).hexdigest()[:12]
        if dns.get("resolv_conf", True) and dns:
            ns = base2(w, vid)
            for vm in w.vms():
                if vm.vpc["VpcId"] == vid:
                    plan.add(vm.node, Item(f"resolv.conf {ns}", [
                        "[ -f /etc/resolv.conf.pyite ] || cp /etc/resolv.conf /etc/resolv.conf.pyite",
                        f"printf 'nameserver {ns}\\n' > /etc/resolv.conf"],
                        ["[ -f /etc/resolv.conf.pyite ] && cat /etc/resolv.conf.pyite > /etc/resolv.conf"],
                        why=f"{vid}: AmazonProvidedDNS, the resolver at base + 2"))
    for z in w.s.get("hosted_zones", []):
        if not (z.get("Config") or {}).get("PrivateZone"):
            summary.append(f"== public zone {fqdn(z['Name'])} ({z['Id'].split('/')[-1]}): served by no lab node "
                           "(the lab's own Internet DNS stands in)")
    if summary:
        plan.files["dns.txt"] = "\n".join(summary) + "\n"
    from . import querylog
    querylog.build(w, plan, views)


def inbound_filter(w: World, plan: Plan, rn: str, inbound: list[dict]) -> None:
    """#1758: an inbound endpoint's security groups filter what reaches its addresses on the resolver node, as AWS
    filters the endpoint's network interfaces: stateful (replies to what was let in go out), inbound rules only, and
    anything else to those addresses is dropped. Outbound endpoints' groups are not enforced."""
    from .sg import label_of, match
    groups = {g["GroupId"]: g for g in w.s.get("security_groups", [])}
    lines: list[str] = []
    for e in sorted(inbound, key=lambda x: x["Id"]):
        ips = [ip for ip, _ in ep_ips(e)]
        if not ips:
            continue
        dst = "ip daddr { " + ", ".join(ips) + " }"
        for gid in e.get("SecurityGroupIds") or []:
            g = groups.get(gid, {})
            for perm in g.get("IpPermissions", []):
                if perm.get("UserIdGroupPairs") or perm.get("PrefixListIds") or perm.get("Ipv6Ranges"):
                    w.warn(f"{e['Id']}: {g.get('GroupName', gid)}: only CIDR sources are modeled on an endpoint")
                for r in perm.get("IpRanges", []):
                    for m in match(perm):
                        lines.append(" ".join(x for x in (dst, f"ip saddr {r['CidrIp']}", m) if x)
                                     + f' accept comment "{e.get("Name") or e["Id"]}: {g.get("GroupName", gid)} '
                                     f'{label_of(perm)} from {r["CidrIp"]}"')
        lines.append(f'{dst} counter drop comment "{e.get("Name") or e["Id"]}: no security group rule allows it"')
    if not lines:
        return
    nft = ["table ip r53in", "delete table ip r53in", "table ip r53in {", "  chain input {",
           "    type filter hook input priority filter; policy accept;", "    ct state established,related accept"]
    nft += [f"    {x}" for x in lines] + ["  }", "}"]
    plan.add(rn, Item("nft table ip r53in", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                      ["nft delete table ip r53in"],
                      why="inbound endpoints' security groups: " + ", ".join(e["Id"] for e in inbound)))


def outbound_filter(w: World, plan: Plan, r: str, rn: str, res: dict, outbound: list[dict]) -> None:
    """Gitea #1897: an outbound endpoint's security groups filter the queries it forwards, as AWS filters the
    endpoint's network interfaces: their outbound rules must allow TCP and UDP to the target's DNS port (Route 53,
    *Values that you specify when you create or edit outbound endpoints*); stateful, so the answers come back.
    A query no rule allows is dropped on the VPC router, where the endpoint's interface meets the VPC, so the
    resolver hears nothing and times out as it would in AWS (a drop on the resolver node itself would fail at
    once). A resolver on the VPC router (no `resolvers:` node) gets the rules in its output chain instead."""
    from .sg import label_of, match
    groups = {g["GroupId"]: g for g in w.s.get("security_groups", [])}
    lines: list[str] = []
    for e in sorted(outbound, key=lambda x: x["Id"]):
        ips = [ip for ip, _ in ep_ips(e)]
        if not ips:
            continue
        src = "ip saddr { " + ", ".join(ips) + " }"
        for gid in e.get("SecurityGroupIds") or []:
            g = groups.get(gid, {})
            for perm in g.get("IpPermissionsEgress", []):
                if perm.get("UserIdGroupPairs") or perm.get("PrefixListIds") or perm.get("Ipv6Ranges"):
                    w.warn(f"{e['Id']}: {g.get('GroupName', gid)}: only CIDR destinations are modeled on an endpoint")
                for c in perm.get("IpRanges", []):
                    for m in match(perm):
                        lines.append(" ".join(x for x in (src, f"ip daddr {c['CidrIp']}", m) if x)
                                     + f' accept comment "{e.get("Name") or e["Id"]}: {g.get("GroupName", gid)} '
                                     f'{label_of(perm)} to {c["CidrIp"]}"')
        lines.append(f'{src} counter drop comment "{e.get("Name") or e["Id"]}: no security group rule allows it"')
    if not lines:
        return
    on_router = rn != r and res.get("router_port")
    node = r if on_router else rn
    hook = (f'    type filter hook forward priority filter - 5; policy accept;', f'iifname "{res["router_port"]}" ') \
        if on_router else ("    type filter hook output priority filter; policy accept;", "")
    nft = ["table ip r53out", "delete table ip r53out", "table ip r53out {",
           f"  chain {'forward' if on_router else 'output'} {{", hook[0],
           f"    {hook[1]}ct state established,related accept"]
    nft += [f"    {hook[1]}{x}" for x in lines] + ["  }", "}"]
    plan.add(node, Item("nft table ip r53out", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                        ["nft delete table ip r53out"],
                        why="outbound endpoints' security groups: " + ", ".join(e["Id"] for e in outbound)))


def resolver_link(w: World, plan: Plan, vid: str, r: str, rn: str, res: dict, addrs: list[str],
                  ep_addrs: list[tuple[str, str, dict]]) -> None:
    """A resolver on its own node (map `resolvers:`): the link between it and the VPC router, like a VM's port. The
    router routes the resolver's addresses to router_port and answers ARP for the VPC (proxy ARP); the resolver
    reaches the VPC's ranges on `port`, and what its endpoint addresses send goes to the router (table 200), which
    looks it up in the endpoint subnet's route table (a rule iif router_port)."""
    rp, port = res["router_port"], res.get("port", "eth1")
    gw = str(ipaddress.ip_network(w.vpcs[vid]["CidrBlock"]).network_address + 1)
    plan.add(r, Item(f"port {rp} gateway {gw}", [
        f"ip link set {rp} up", f"ip addr replace {gw}/32 dev {rp}",
        f"sysctl -qw net.ipv4.conf.{rp}.proxy_arp=1 net.ipv4.neigh.{rp}.proxy_delay=0 net.ipv4.conf.{rp}.send_redirects=0"],
        [f"ip addr del {gw}/32 dev {rp}", f"sysctl -qw net.ipv4.conf.{rp}.proxy_arp=0"],
        why=f"{vid} resolver on {rn}'s port"))
    for ip in addrs:
        plan.add(r, Item(f"host route {ip}", [f"ip route replace {ip}/32 dev {rp}"], [f"ip route del {ip}/32 dev {rp}"],
                         why=f"{vid} resolver address {ip} on {rn}"))
    plan.add(r, Item(f"rule to {LINK_LOCAL}", [
        f"ip rule del pref 9 2>/dev/null; ip rule add pref 9 to {LINK_LOCAL} lookup main"],
        ["ip rule del pref 9"], why=f"{LINK_LOCAL}: ahead of every subnet's route table, as the VPC's own address"))
    if ep_addrs:
        t = subnet_table(w, sorted(ep_addrs, key=lambda x: x[2]["Direction"] != "OUTBOUND")[0][1])
        if t and len({str(subnet_table(w, s)) for _, s, _ in ep_addrs}) > 1:
            w.warn(f"{vid}: the endpoints' subnets use different route tables; {rn}'s traffic follows {t[1]}")
        from .routes import port_pref
        i = port_pref(rp)
        if t:
            plan.add(r, Item(f"rule iif {rp}", [
                f"ip rule del pref {100 + i} 2>/dev/null; ip rule add pref {100 + i} iif {rp} lookup {t[0]}"],
                [f"ip rule del pref {100 + i}"], why=f"Resolver endpoints on {rn} -> {t[1]}"))
    plan.add(rn, Item(f"resolver link {port}", [f"ip link set {port} up", "sysctl -qw net.ipv4.conf.all.rp_filter=0 "
                                                f"net.ipv4.conf.{port}.rp_filter=0"], why=f"{vid} link to {r}"))
    for cidr in w.vpc_cidrs(vid):
        plan.add(rn, Item(f"route {cidr}", [f"ip route replace {cidr} dev {port}"], [f"ip route del {cidr} dev {port}"],
                          why=f"{vid} range, behind {r} (proxy ARP)"))
    if ep_addrs:
        plan.add(rn, Item("table 200 endpoints", [f"ip route replace default dev {port} table 200"],
                          ["ip route flush table 200"], why="what the endpoint addresses send goes to the VPC router"))


def decide(w: World, vname: str, zones: list[dict], rules: list[dict], upstream: list[str], auth_addr: str,
           out_addr: dict[str, str]) -> dict[str, tuple[list[str], str]]:
    """For every name that has a rule or a zone (and the root), where its queries go: (forward addresses, why).
    The most specific rule for a name wins; FORWARD -> its outbound endpoint, SYSTEM -> as if no rule: the most
    specific private zone, else public. A query's closest enclosing name here has the same best rule and zone as
    the query itself, so one forward-zone per name gives every query the AWS answer."""
    zone_names = {z["name"] for z in zones}
    by_name: dict[str, dict] = {}
    for rule in rules:                          # two rules for one name: the forwarding one (AWS allows one per VPC)
        n = fqdn(rule["DomainName"])
        if n not in by_name or rule["RuleType"] == "FORWARD":
            by_name[n] = rule
    public = (upstream, "public: " + ", ".join(upstream)) if upstream else ([], "public: root hints")
    out: dict[str, tuple[list[str], str]] = {}
    for n in sorted({"."} | zone_names | set(by_name), key=lambda x: (x.count("."), x)):
        best_rule = max((x for x in by_name if under(n, x)), key=len, default=None)
        best_zone = max((x for x in zone_names if under(n, x)), key=len, default=None)
        rule = by_name.get(best_rule) if best_rule else None
        if rule and rule["RuleType"] == "FORWARD":
            ep = rule.get("ResolverEndpointId", "")
            if ep in out_addr:
                tgts = ", ".join(t["Ip"] for t in rule.get("TargetIps", []) if t.get("Ip"))
                out[n] = ([out_addr[ep]], f"rule {rule['Id']} ({best_rule} FORWARD) via {ep} to {tgts}")
            else:
                w.warn(f"{vname}: rule {rule['Id']} ({best_rule}) uses outbound endpoint {ep}, which isn't in this "
                       "VPC: not modeled, queries go to the public answer")
                out[n] = public
            continue
        how = f"rule {rule['Id']} ({best_rule} SYSTEM): " if rule else ""
        if best_zone:
            out[n] = ([auth_addr], how + f"private zone {best_zone}")
        elif n == "." and not upstream:
            out[n] = ([], how + public[1])
        else:
            out[n] = (public[0], how + public[1])
    for n, (fwd, why) in out.items():
        if not fwd and n != ".":
            w.warn(f"{vname}: {n} ({why}) needs `dns: upstream` in the lab's map: without it the enclosing rule "
                   "still answers")
    return out
