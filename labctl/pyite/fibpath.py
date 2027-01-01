"""Route path to a destination (ROADMAP §3, next layers): the path one packet takes, as each router's own
forwarding table decides it, with the MPLS / SR label stack on each hop.

From a source node, hop by hop: on a host, `ip -j route get <dst>` (its gateway and port); on an FRR router,
zebra's route (`show ip route <dst> json`: the protocol, each active next hop, the labels it pushes) while the
packet is plain IP, and the label table (`show mpls table json`: in-label to out-label stack and next hop) while
it carries a label, since a label switch router forwards on the label, not the address (RFC 3031 §3.10). On an SR
Linux router, the default network-instance's route table (`info from state network-instance default route-table |
as json`, one read per node): the longest active prefix that holds the destination, its next-hop-group, and that
group's next hops, a `direct` one (an address and a subinterface) or an `indirect` one (a BGP next hop, resolved
through the route its `resolving-route` names). A `local` route's direct next hop is the router's own address on
that subinterface: the destination is on that link (Nokia SR Linux 25.10 Configuration Basics, "Network
instances", `info from state route-table`; the JSON as SR Linux 25.10.1 answers it in
tests/fixtures/fibpath/srl-leaf-spine-ecmp.json). IP only: the MPLS labs run on FRR. Label 3
(implicit null, RFC 3032 §2.1) means pop: the next router gets the packet with one label less (PHP). The next node
is the one that holds the next hop's address (the lab's address map), reached over the lab's links; plain
switches between them are crossed. Equal-cost next hops branch (at most BRANCHES paths).

The walk itself is pure (`walk`): it asks a function for each node's output, so the tests run on recorded output.
Off in troubleshooting labs, as the Routing tab is: a path could give a ticket away.

  walk(src, dst, ask, addrs, kinds, links) -> {paths: [[hop, ...], ...], end: [why each path ended]}
  hop: {node, next, out_if, via, proto, op: push|swap|pop|ip, stack: [labels after this hop], link}
"""
from __future__ import annotations

import ipaddress
import json

BRANCHES = 4
MAX_HOPS = 24
IMPLICIT_NULL = 3


def _js(text, default=None):
    try:
        return json.loads(text) if text and text.strip() else default
    except ValueError:
        return default


def route_entry(route_json: dict) -> dict | None:
    """The selected route of `show ip route <dst> json` (FRR lists the local and the connected one for an own
    address; the selected one decides)."""
    for _, lst in (route_json or {}).items():
        for r in lst or []:
            if r.get("selected"):
                return r
    return None


def fib_nexthops(r: dict) -> list[dict]:
    """The next hops that forward: active and in the FIB (a recursive BGP next hop is listed with the next hop it
    resolves through; that one has fib: true)."""
    return [n for n in r.get("nexthops") or [] if n.get("active") and (n.get("fib") or n.get("directlyConnected"))]


def mpls_entry(mpls_json: dict, label: int) -> list[dict]:
    e = (mpls_json or {}).get(str(label)) or {}
    return [n for n in e.get("nexthops") or [] if n.get("installed", True)]


def _srl_if(name: str) -> str:
    """ethernet-1/1.0 -> e1-1, the lab's name for the port (as peers.py)."""
    import re
    m = re.match(r"ethernet-(\d+)/(\d+)", name or "")
    return f"e{m.group(1)}-{m.group(2)}" if m else (name or "").split(".")[0]


def srl_route(rt: dict, dst: str) -> dict | None:
    """The active IPv4 route of an SR Linux route table (as json) with the longest prefix holding dst."""
    ip, best = ipaddress.ip_address(dst), None
    for r in ((rt or {}).get("ipv4-unicast") or {}).get("route") or []:
        try:
            net = ipaddress.ip_network(r.get("ipv4-prefix", ""), strict=False)
        except ValueError:
            continue
        if r.get("active") and ip in net and (best is None or net.prefixlen > best[0].prefixlen):
            best = (net, r)
    return best[1] if best else None


def srl_nexthops(rt: dict, group: str, local: bool = False, depth: int = 0) -> list[tuple[str, str]]:
    """(out port, via) for each next hop of an SR Linux next-hop-group; via "" when the destination is on the link
    (a local route). An indirect next hop leaves where the route resolving it leaves, toward its own address."""
    groups = {g.get("index"): g for g in (rt or {}).get("next-hop-group") or []}
    hops = {h.get("index"): h for h in (rt or {}).get("next-hop") or []}
    out = []
    for ref in (groups.get(group) or {}).get("next-hop") or []:
        h = hops.get(ref.get("next-hop")) or {}
        if h.get("type") == "direct" and h.get("subinterface"):
            out.append((_srl_if(h["subinterface"]), "" if local else h.get("ip-address", "")))
        elif h.get("type") == "indirect" and depth < 4:
            res = (h.get("indirect") or {}).get("resolving-route") or {}
            under = srl_nexthops(rt, res.get("next-hop-group", ""), res.get("route-type") == "local", depth + 1)
            out += [(port, via or h.get("ip-address", "")) for port, via in under]
    return out


def host_route(route_get_json) -> dict | None:
    """`ip -j route get <dst>`: {gateway, dev} (no gateway: the destination is on that port's subnet)."""
    if isinstance(route_get_json, list) and route_get_json:
        r = route_get_json[0]
        return {"via": r.get("gateway") or "", "dev": r.get("dev") or ""}
    return None


def _link_from(links, node: str, ifname: str):
    for l in links:
        if (l["a"], l["a_if"]) == (node, ifname):
            return l, l["b"]
        if (l["b"], l["b_if"]) == (node, ifname):
            return l, l["a"]
    return None, None


def _reach(links, kinds, node: str, ifname: str, target: str) -> list[str]:
    """The links from node's port to target, crossing plain switches (nodes that route nothing); [] if none."""
    l, far = _link_from(links, node, ifname)
    if not l:
        return []
    if far == target:
        return [l["id"]]
    seen, todo = {node, far}, [(far, [l["id"]])]
    while todo:
        cur, path = todo.pop(0)
        if kinds.get(cur) != "switch":
            continue
        for x in links:
            for me, other in ((x["a"], x["b"]), (x["b"], x["a"])):
                if me == cur and other not in seen:
                    if other == target:
                        return path + [x["id"]]
                    seen.add(other)
                    todo.append((other, path + [x["id"]]))
    return []


def walk(src: str, dst: str, ask, addrs: dict, kinds: dict, links: list, stack=()) -> dict:
    """ask(node, "route"|"mpls"|"host"|"srl", dst) -> that node's output text. addrs: ip -> node. kinds: node ->
    frr|host|switch|srl. links: [{id, a, a_if, b, b_if}]. stack: the labels the packet arrives at src with."""
    ipaddress.ip_address(dst)   # an address only: nothing else reaches a command
    owner = addrs.get(dst)
    paths, ends = [], []
    todo = [(src, [], [int(x) for x in stack])]      # (node, hops so far, label stack on arrival)
    while todo and len(paths) < BRANCHES:
        node, hops, stack = todo.pop(0)
        if node == owner:
            paths.append(hops); ends.append("reached"); continue
        if len(hops) >= MAX_HOPS or any(h["node"] == node and h["stack_in"] == stack for h in hops):
            paths.append(hops); ends.append("loop"); continue
        kind = kinds.get(node)
        nexts = []          # (out_if, via, proto, op, stack after)
        if kind == "host":
            r = host_route(_js(ask(node, "host", dst), []))
            if not r:
                paths.append(hops); ends.append(f"{node} has no route to {dst}"); continue
            nexts.append((r["dev"], r["via"], "kernel", "ip", []))
        elif kind == "frr" and stack:
            for n in mpls_entry(_js(ask(node, "mpls", str(stack[0])), {}), stack[0]):
                out = [x for x in (n.get("outLabelStack") or [n.get("outLabel")]) if x is not None]
                rest = stack[1:]
                if out == [IMPLICIT_NULL]:
                    nexts.append((n.get("interface", ""), n.get("nexthop", ""), n.get("type", "mpls"), "pop", rest))
                else:
                    nexts.append((n.get("interface", ""), n.get("nexthop", ""), n.get("type", "mpls"), "swap", out + rest))
            if not nexts:
                paths.append(hops); ends.append(f"{node} has no label {stack[0]}"); continue
        elif kind == "frr":
            r = route_entry(_js(ask(node, "route", dst), {}))
            if not r:
                paths.append(hops); ends.append(f"{node} has no route to {dst}"); continue
            for n in fib_nexthops(r):
                labels = [x for x in n.get("labels") or [] if x != IMPLICIT_NULL]
                via = n.get("ip", "") if not n.get("directlyConnected") else ""
                nexts.append((n.get("interfaceName", ""), via, r.get("protocol", ""), "push" if labels else "ip", labels))
        elif kind == "srl" and not stack:
            rt = _js(ask(node, "srl", dst), {})
            r = srl_route(rt, dst)
            if not r:
                paths.append(hops); ends.append(f"{node} has no route to {dst}"); continue
            local = r.get("route-type") == "local"
            proto = "connected" if local else r.get("route-type", "")
            for port, via in srl_nexthops(rt, r.get("next-hop-group", ""), local):
                nexts.append((port, via, proto, "ip", []))
            if not nexts:
                paths.append(hops); ends.append(f"{node}: {r.get('ipv4-prefix')} has no next hop it forwards on"); continue
        else:
            paths.append(hops); ends.append(f"{node}: not followed ({kind or 'unknown'} node)"); continue
        for out_if, via, proto, op, after in nexts[:BRANCHES]:
            target = addrs.get(via) if via else owner
            link_ids = _reach(links, kinds, node, out_if, target) if target else []
            h = {"node": node, "next": target or "", "out_if": out_if, "via": via, "proto": proto, "op": op,
                 "stack_in": stack, "stack": after, "links": link_ids}
            if not target or not link_ids:
                paths.append(hops + [h]); ends.append(f"{node}: next hop {via or dst} on {out_if} is not on the map"); continue
            todo.append((target, hops + [h], after))
    return {"paths": paths, "end": ends}


# ---------------------------------------------------------------- the lab side
class PathError(Exception):
    pass


def _kinds(lab, addrs_by_node: dict) -> dict:
    from . import core
    out = {}
    for n, v in lab.nodes.items():
        k = v["kind"]
        out[n] = "frr" if core.is_frr(k) else "srl" if k == "srl" else "host" if addrs_by_node.get(n) else "switch"
    return out


def path(lab, src: str, dst: str) -> dict:
    """GET /api/labs/<id>/route-path?from=<node>&dst=<address or node>."""
    from . import core, peers
    if core.is_troubleshooting(lab):
        raise PathError("the route path is off in troubleshooting labs: the CLI is the evidence there")
    if src not in lab.nodes:
        raise PathError(f"no node {src!r} in this lab")
    if not core.topo_up(lab):
        raise PathError("the lab is not running")
    amap = peers._addresses(lab)                     # ip -> (node, interface)
    by_node: dict[str, list[str]] = {}
    for ip, (n, ifn) in amap.items():
        if not ip.startswith("127.") and ifn != "eth0":   # eth0: containerlab's management network
            by_node.setdefault(n, []).append(ip)
    if dst in lab.nodes:
        mine = sorted(by_node.get(dst, []), key=lambda ip: (amap[ip][1] != "lo", ip))
        if not mine:
            raise PathError(f"{dst} has no address to reach")
        dst = mine[0]
    try:
        ipaddress.ip_address(dst)
    except ValueError:
        raise PathError(f"{dst!r} is not an address or a node of this lab") from None
    addrs = {ip: n for ip, (n, _) in amap.items()}
    links = [{"id": l.id, "a": l.a, "a_if": l.a_if,
              "b": l.b, "b_if": l.b_if} for l in lab.links]

    def ask(node, what, arg):
        if what == "host":
            return core.run(lab, node, f"ip -j route get {dst}", via="sh", timeout=10).stdout
        if what == "srl":
            return core.run(lab, node, "info from state network-instance default route-table | as json", timeout=15).stdout
        if what == "mpls":
            return core.run(lab, node, "show mpls table json", timeout=15).stdout
        return core.run(lab, node, f"show ip route {dst} json", timeout=15).stdout

    out = walk(src, dst, ask, addrs, _kinds(lab, by_node), links)
    return {"from": src, "dst": dst, "dst_node": addrs.get(dst, ""), **out}
