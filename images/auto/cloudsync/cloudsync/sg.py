"""Security groups, as platform-cloud-vpc-security-groups builds them by hand: stateful, allow-only, on each VM port.

On the VPC router each security group is a set of its members' addresses and two chains of its rules (inbound and
outbound) that mark what a rule allows and otherwise return. Each VM port gets a chain each way that accepts replies
(stateful), jumps to the chain of every group on its network interface, and drops what no rule marked. A rule whose
source is another group matches that group's member set, which is why adding a VM to a group changes what others
may send it without touching any rule."""
from __future__ import annotations

import re

from .items import Plan
from .world import World

FORWARD = "type filter hook forward priority filter; policy accept;"
# A rule that allows a packet marks it instead of accepting it: in nftables an accept in a jumped-to chain ends the
# whole hook, so the destination's inbound rules would never run after the source's outbound rules allowed it
# (Gitea #1528). The source port's chain drops what no outbound rule marked, the destination port's chain what no
# inbound rule marked, and what both allowed falls through to the hook's accept.
MARK = {False: "0x00000001", True: "0x00000002"}     # outbound, inbound


def cname(gid: str) -> str:
    return re.sub(r"[^A-Za-z0-9_]", "_", gid)


def match(perm: dict) -> list[str]:
    """The protocol and port part of one IpPermission, as nft words (one line each when it needs several)."""
    proto = str(perm.get("IpProtocol", "-1"))
    lo, hi = perm.get("FromPort"), perm.get("ToPort")
    proto = {"6": "tcp", "17": "udp", "1": "icmp"}.get(proto, proto)
    if proto in ("-1", "all"):
        return [""]
    if proto in ("tcp", "udp"):
        if lo is None or (lo, hi) in ((0, 65535), (-1, -1)):
            return [f"meta l4proto {proto}"]
        return [f"{proto} dport {lo}" if lo == hi else f"{proto} dport {lo}-{hi}"]
    if proto == "icmp":
        return ["ip protocol icmp" if lo in (None, -1) else f"icmp type {lo}"]
    if proto in ("58", "icmpv6"):                                        # sync2:net: ICMPv6
        return ["meta l4proto ipv6-icmp" if lo in (None, -1) else f"icmpv6 type {lo}"]
    return [f"ip protocol {proto}"]


def label_of(perm: dict) -> str:
    """'TCP 8080', 'TCP 1024-65535', 'all traffic': how the consoles write a rule's protocol and ports."""
    proto = {"6": "tcp", "17": "udp", "1": "icmp"}.get(str(perm.get("IpProtocol", "-1")), str(perm.get("IpProtocol")))
    lo, hi = perm.get("FromPort"), perm.get("ToPort")
    if proto in ("-1", "all"):
        return "all traffic"
    if lo in (None, -1) or (proto in ("tcp", "udp") and (lo, hi) == (0, 65535)):
        return f"all {proto.upper()}"
    return f"{proto.upper()} {lo}" + ("" if lo == hi or proto == "icmp" else f"-{hi}")


def peers(perm: dict, inbound: bool, w: World) -> list[tuple[str, str]]:
    side = "saddr" if inbound else "daddr"
    out = [(f"ip {side} {r['CidrIp']}", r["CidrIp"]) for r in perm.get("IpRanges", [])]
    out += [(f"ip {side} @m_{cname(g['GroupId'])}", g["GroupId"]) for g in perm.get("UserIdGroupPairs", [])]
    # sync2:net: IPv6 ranges and managed prefix lists (prefixlists.py writes the pl_ sets)
    from .prefixlists import sg_peer
    out += [(f"ip6 {side} {r['CidrIpv6']}", r["CidrIpv6"]) for r in perm.get("Ipv6Ranges", [])]
    out += [(sg_peer(w, p["PrefixListId"], side), p["PrefixListId"]) for p in perm.get("PrefixListIds", [])]
    return out


def build(w: World, plan: Plan) -> None:
    vms = w.vms()
    groups = {g["GroupId"]: g for g in w.s["security_groups"]}
    members: dict[str, list[str]] = {}
    for v in vms:
        for g in v.eni.get("Groups", []):
            members.setdefault(g["GroupId"], []).extend(v.ips)
    for r in sorted({v.router for v in vms}):
        mine = [v for v in vms if v.router == r]
        t = w.nft(r)
        used = sorted({g["GroupId"] for v in mine for g in v.eni.get("Groups", [])})
        # member sets of these groups and of every group their rules name
        named = set(used)
        for gid in used:
            for perm in groups.get(gid, {}).get("IpPermissions", []) + groups.get(gid, {}).get(
                    "IpPermissionsEgress", []):
                named |= {p["GroupId"] for p in perm.get("UserIdGroupPairs", [])}
        for gid in sorted(named):
            t.set(f"m_{cname(gid)}", "ipv4_addr", sorted(set(members.get(gid, []))))
        for gid in used:
            g = groups.get(gid, {})
            gname = g.get("GroupName", gid)
            for inbound, key, chain in ((True, "IpPermissions", f"{cname(gid)}_in"),
                                        (False, "IpPermissionsEgress", f"{cname(gid)}_out")):
                lines = []
                for perm in g.get(key, []):
                    for peer, label in peers(perm, inbound, w):
                        for m in match(perm):
                            what = f"{'inbound' if inbound else 'outbound'}: {label_of(perm)}, " \
                                   f"{'source' if inbound else 'destination'} {label}"
                            lines.append(" ".join(x for x in (peer, m) if x) +
                                         f' meta mark set meta mark | {MARK[inbound]} comment "{gname} {what}"')
                t.chain(chain, *(lines or [f'return comment "{gname}: no {"inbound" if inbound else "outbound"} '
                                           'rules"']))
        t.hook("forward", FORWARD)
        for v in mine:
            p = v.router_port
            gids = [g["GroupId"] for g in v.eni.get("Groups", [])]
            for way, cond in (("out", f'iifname "{p}"'), ("in", f'oifname "{p}"')):
                bit = MARK[way == "in"]
                t.chain(f"{p}_{way}", "ct state established,related accept",
                        *[f"jump {cname(gid)}_{way}" for gid in gids],
                        f'meta mark & {bit} == 0 counter drop comment "{v.node}: no security group rule allows it '
                        f'{"inbound" if way == "in" else "outbound"}"')
                t.chain("forward", f"{cond} jump {p}_{way}")
