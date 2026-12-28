"""Network ACLs: stateless, ordered by rule number, inbound and outbound, at the edge of a subnet.

A subnet's ports on the VPC router are its VMs' and NAT gateways' ports. A packet that leaves a subnet runs the
outbound rules of that subnet's network ACL; a packet that enters a subnet runs the inbound rules of its ACL; traffic
between two ports of the same subnet runs neither (it never crosses the subnet's edge). Links that are not in a
subnet (internet gateway, transit gateway, peering) see only the subnet side's ACL.

Rules are tried lowest number first and the first match decides: allow returns to the base chain (so the other
subnet's ACL still runs), deny drops. What no numbered rule matches meets the `*` rule: deny. Stateless: there is no
`ct state` here, so a reply needs a rule of its own (the ephemeral ports), unlike a security group.

Every NACL drop is logged to nflog group 2 with the prefix nacl:<acl id>:<in|out>:<rule number or *>, so flow logs
can tell a NACL drop from a security group drop (agreed with the flow log module in cloud-sync2-status.md). The base
chain `nacl` runs before the security groups' `forward` chain (priority filter - 5)."""
from __future__ import annotations

from .items import Plan
from .routes import ports
from .world import World

HOOK = "type filter hook forward priority filter - 5; policy accept;"
LOG_GROUP = 2
STAR = 32767                    # the `*` rule's number as the API lists it


def cname(acl_id: str) -> str:
    return acl_id.replace("-", "_")


def subnet_acls(w: World) -> dict[str, dict]:
    """subnet id -> its network ACL (an explicit association over the VPC's default one)."""
    out: dict[str, dict] = {}
    for acl in sorted(w.s.get("network_acls", []), key=lambda a: not a.get("IsDefault")):
        for a in acl.get("Associations", []):
            if a.get("SubnetId"):
                out[a["SubnetId"]] = acl
    return out


def entries(w: World, acl: dict, egress: bool) -> list[dict]:
    """The numbered entries of one direction, lowest first. A default ACL of a VPC with an IPv6 range also allows all
    IPv6 (rule 101): AWS adds those entries when a VPC gets an IPv6 block, moto 5.2.7 does not."""
    es = [e for e in acl.get("Entries", []) if bool(e.get("Egress")) == egress and e.get("RuleNumber") != STAR]
    vpc = w.vpcs.get(acl.get("VpcId", ""), {})
    has6 = any(a.get("Ipv6CidrBlockState", {}).get("State", "associated") == "associated"
               for a in vpc.get("Ipv6CidrBlockAssociationSet", []))
    if acl.get("IsDefault") and has6 and not any(e.get("Ipv6CidrBlock") for e in es):
        es.append({"RuleNumber": 101, "Protocol": "-1", "RuleAction": "allow", "Egress": egress,
                   "Ipv6CidrBlock": "::/0"})
    return sorted(es, key=lambda e: e["RuleNumber"])


def match(e: dict, inbound: bool) -> str:
    """One entry as nft words: the peer range (source inbound, destination outbound), protocol and ports.
    A port range is the destination port in both directions, as AWS reads it."""
    side = "saddr" if inbound else "daddr"
    if e.get("Ipv6CidrBlock"):
        fam, peer = "ip6", f"ip6 {side} {e['Ipv6CidrBlock']}"
    else:
        fam, peer = "ip", f"ip {side} {e.get('CidrBlock', '0.0.0.0/0')}"
    proto = str(e.get("Protocol", "-1"))
    words = [peer]
    pr = e.get("PortRange") or {}
    if proto in ("6", "17"):
        p = "tcp" if proto == "6" else "udp"
        lo, hi = pr.get("From"), pr.get("To")
        if lo is None or (lo, hi) == (0, 65535):
            words.append(f"meta l4proto {p}")
        else:
            words.append(f"{p} dport {lo}" if lo == hi else f"{p} dport {lo}-{hi}")
    elif proto in ("1", "58"):
        it = e.get("IcmpTypeCode") or {}
        t, c = it.get("Type", -1), it.get("Code", -1)
        if proto == "1" and fam == "ip":
            words.append("ip protocol icmp" if t in (None, -1) else f"icmp type {t}")
        else:
            words.append("meta l4proto ipv6-icmp" if t in (None, -1) else f"icmpv6 type {t}")
        if t not in (None, -1) and c not in (None, -1):
            words.append(f"{'icmp' if proto == '1' else 'icmpv6'} code {c}")
    elif proto != "-1":
        words.append(f"meta l4proto {proto}")
    return " ".join(words)


def label(e: dict) -> str:
    proto = {"-1": "all", "6": "TCP", "17": "UDP", "1": "ICMP", "58": "ICMPv6"}.get(str(e.get("Protocol")),
                                                                                  f"protocol {e.get('Protocol')}")
    pr = e.get("PortRange") or {}
    ports = "" if not pr or proto not in ("TCP", "UDP") else (
        f" {pr['From']}" + ("" if pr["From"] == pr["To"] else f"-{pr['To']}"))
    return f"{proto}{ports} {e.get('CidrBlock') or e.get('Ipv6CidrBlock')}"


def chain_lines(w: World, acl: dict, egress: bool) -> list[str]:
    aid, way = acl["NetworkAclId"], "out" if egress else "in"
    lines = []
    for e in entries(w, acl, egress):
        n, allow = e["RuleNumber"], e.get("RuleAction") == "allow"
        what = f"rule {n} {'allow' if allow else 'deny'}: {label(e)}"
        lines.append(f"{match(e, not egress)} " + (
            f'return comment "{what}"' if allow else
            f'counter log prefix "nacl:{aid}:{way}:{n}" group {LOG_GROUP} drop comment "{what}"'))
    lines.append(f'counter log prefix "nacl:{aid}:{way}:*" group {LOG_GROUP} drop comment "rule *: deny"')
    return lines


def build(w: World, plan: Plan) -> None:
    acls = subnet_acls(w)
    if not acls:
        return
    by: dict[str, dict[str, list[str]]] = {}         # router -> subnet id -> its router ports
    for r, port, subnet_id, _ in ports(w):
        by.setdefault(r, {}).setdefault(subnet_id, []).append(port)
    for r, subnets in sorted(by.items()):
        t = w.nft(r)
        used = {}
        for subnet_id, ps in sorted(subnets.items()):
            acl = acls.get(subnet_id)
            if not acl:
                continue
            used[acl["NetworkAclId"]] = acl
            s = "{ " + ", ".join(f'"{p}"' for p in sorted(set(ps))) + " }"
            c = cname(acl["NetworkAclId"])
            net = w.subnets[subnet_id].get("CidrBlock", subnet_id)
            t.hook("nacl", HOOK)
            t.chain("nacl",
                    f'iifname {s} oifname != {s} jump {c}_out comment "leaves {subnet_id} ({net}): '
                    f'{acl["NetworkAclId"]} outbound"',
                    f'oifname {s} iifname != {s} jump {c}_in comment "enters {subnet_id} ({net}): '
                    f'{acl["NetworkAclId"]} inbound"')
        for aid, acl in sorted(used.items()):
            t.chain(f"{cname(aid)}_out", *chain_lines(w, acl, True))
            t.chain(f"{cname(aid)}_in", *chain_lines(w, acl, False))

