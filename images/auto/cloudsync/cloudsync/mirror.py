"""Traffic mirroring (sync2:inspect): a session copies what a mapped VM's network interface sends and receives, as the
session's filter selects it, VXLAN-encapsulated (UDP 4789, the session's VNI) to the target's network interface.

On the source VM's VPC router: a VXLAN device per session toward the target (a mapped VM: the sensor), and tc filters
on the source's router port: what the VM sends is the port's tc ingress (the filter's egress rules), what it
receives the port's tc egress (the filter's ingress rules). Sessions are tried in session-number order, each in its
own tc chain; in a session the lowest-numbered matching rule decides: accept mirrors the packet (and no later
session sees it), reject or no match hands it to the next session. moto 5.2.7 has no filter rules without moto
patch 06 (Gitea #1585). The sensor needs nothing to see the VXLAN packets (tcpdump -i eth1 udp port 4789); with
`mirror_decap: mirror0` in its `nodes:` entry cloudsync adds a VXLAN device there per VNI (mirror0, mirror1, …) that
gives back the original frames (tcpdump -i mirror0, or Suricata on it). Not modeled: packet length (truncation),
network load balancer and gateway load balancer endpoint targets (a warning), the target's security group."""
from __future__ import annotations

import hashlib
import ipaddress
import re

from .items import Item, Plan
from .world import Vm, World

VXLAN_PORT = 4789
JUMBO = 9001
PROTO = {1: "icmp", 6: "tcp", 17: "udp"}


def vni(sess: dict) -> int:
    if sess.get("VirtualNetworkId") is not None:
        return int(sess["VirtualNetworkId"])
    return int(hashlib.sha256(sess["TrafficMirrorSessionId"].encode()).hexdigest(), 16) % 16777215 + 1


def flower(rule: dict) -> str:
    """One filter rule as tc flower match words."""
    words = ["protocol ip flower"]
    proto = rule.get("Protocol")
    if proto not in (None, 0, ""):
        words.append(f"ip_proto {PROTO.get(int(proto), int(proto))}")
    for key, w in (("SourceCidrBlock", "src_ip"), ("DestinationCidrBlock", "dst_ip")):
        c = rule.get(key) or "0.0.0.0/0"
        if ipaddress.ip_network(c, strict=False).prefixlen:
            words.append(f"{w} {c}")
    if proto in (6, 17):
        for key, w in (("SourcePortRange", "src_port"), ("DestinationPortRange", "dst_port")):
            pr = rule.get(key) or {}
            lo, hi = pr.get("FromPort"), pr.get("ToPort")
            if lo is not None and (lo, hi) not in ((0, 65535),):
                words.append(f"{w} {lo}" if hi in (None, lo) else f"{w} {lo}-{hi}")
    return " ".join(words)


def _decap_name(base: str, k: int) -> str:
    if k == 0:
        return base
    m = re.fullmatch(r"(.*?)(\d*)", base)
    return f"{m.group(1)}{int(m.group(2) or 0) + k}"


def build(w: World, plan: Plan) -> None:
    sessions = sorted(w.s.get("mirror_sessions", []), key=lambda s: (s.get("NetworkInterfaceId", ""),
                                                                    int(s.get("SessionNumber") or 0)))
    if not sessions:
        return
    filters = {f["TrafficMirrorFilterId"]: f for f in w.s.get("mirror_filters", [])}
    targets = {t["TrafficMirrorTargetId"]: t for t in w.s.get("mirror_targets", [])}
    vms = {v.eni["NetworkInterfaceId"]: v for v in w.vms()}
    by_src: dict[str, list[tuple[dict, Vm, int]]] = {}
    decaps: dict[str, list[int]] = {}
    for s in sessions:
        src = vms.get(s.get("NetworkInterfaceId", ""))
        t = targets.get(s.get("TrafficMirrorTargetId", ""), {})
        dst = vms.get(t.get("NetworkInterfaceId") or "")
        sid = s["TrafficMirrorSessionId"]
        if not src:
            w.warn(f"traffic mirror session {sid}: source {s.get('NetworkInterfaceId')} isn't on a lab node")
            continue
        if not dst:
            w.warn(f"traffic mirror session {sid}: target {t.get('TrafficMirrorTargetId', '?')} "
                   f"({t.get('Type', 'unknown type')}) isn't modeled; only a network interface on a lab node is")
            continue
        if dst.router != src.router:
            w.warn(f"traffic mirror session {sid}: target {dst.node} isn't behind the same VPC router as {src.node}")
            continue
        by_src.setdefault(src.eni["NetworkInterfaceId"], []).append((s, dst, vni(s)))
        decaps.setdefault(dst.node, [])
        if vni(s) not in decaps[dst.node]:
            decaps[dst.node].append(vni(s))
    for eni, ss in sorted(by_src.items()):
        src = vms[eni]
        r, p = src.router, src.router_port
        cmds = [f"tc qdisc replace dev {p} clsact", f"tc filter del dev {p} ingress 2>/dev/null; true",
                f"tc filter del dev {p} egress 2>/dev/null; true"]
        why = []
        for hook in ("ingress", "egress"):     # tc ingress = what the VM sends (the filter's egress rules)
            key = "EgressFilterRules" if hook == "ingress" else "IngressFilterRules"
            cmds.append(f"tc filter add dev {p} {hook} chain 0 prio 1 matchall action goto chain 1")
            for j, (s, dst, v) in enumerate(ss, 1):
                dev = f"tm{int(s.get('SessionNumber') or j)}{p}"[:15]
                nxt = f"goto chain {j + 1}" if j < len(ss) else "pass"
                rules = sorted((filters.get(s.get("TrafficMirrorFilterId", ""), {}).get(key) or []),
                               key=lambda x: int(x.get("RuleNumber") or 0))
                for rule in rules:
                    act = (f"action mirred egress mirror dev {dev} pipe action pass"
                           if rule.get("RuleAction") == "accept" else f"action {nxt}")
                    cmds.append(f"tc filter add dev {p} {hook} chain {j} prio {int(rule.get('RuleNumber') or 1)} "
                                f"{flower(rule)} {act}")
                cmds.append(f"tc filter add dev {p} {hook} chain {j} prio 32766 matchall action {nxt}")
        for j, (s, dst, v) in enumerate(ss, 1):
            dev = f"tm{int(s.get('SessionNumber') or j)}{p}"[:15]
            plan.add(r, Item(f"mirror vxlan {dev}", [
                f"ip link del {dev} 2>/dev/null; ip link add {dev} type vxlan id {v} remote {dst.ip} local "
                f"{src.gateway} dstport {VXLAN_PORT} nolearning", f"ip link set {dev} mtu 1500 up",
                f"ip link set {dst.router_port} mtu {JUMBO}"],
                [f"ip link del {dev}"],
                why=f"{s['TrafficMirrorSessionId']} (session {s.get('SessionNumber')}): {src.node} -> {dst.node} "
                    f"{dst.ip}, VXLAN {VXLAN_PORT} VNI {v}"))
            why.append(f"{s['TrafficMirrorSessionId']} -> {dst.node}")
        plan.add(r, Item(f"mirror filters {p}", cmds, [f"tc qdisc del dev {p} clsact 2>/dev/null; true"],
                         why=f"{eni} ({src.node}) mirrored: " + ", ".join(why)))
    for node, vnis in sorted(decaps.items()):
        v0 = next(v for v in vms.values() if v.node == node)
        plan.add(node, Item("mirror port mtu", [f"ip link set {v0.port} mtu {JUMBO}"],
                            why="mirrored frames arrive with 50 bytes of VXLAN around them"))
        base = (w.lab["nodes"].get(node) or {}).get("mirror_decap")
        if not base:
            continue
        for k, v in enumerate(sorted(vnis)):
            dev = _decap_name(base, k)
            plan.add(node, Item(f"mirror decap {dev}", [
                f"ip link del {dev} 2>/dev/null; ip link add {dev} type vxlan id {v} local {v0.ip} dstport "
                f"{VXLAN_PORT} nolearning", f"ip link set {dev} up"], [f"ip link del {dev}"],
                why=f"VNI {v}: the mirrored frames, unwrapped, for tcpdump or Suricata"))
