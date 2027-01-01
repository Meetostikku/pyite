"""Route-map hits on the topology (ROADMAP §3, next layers): how often each rule of a BGP neighbor's route-map
matched, as a chip at the router's end of the link to that neighbor. Nothing is added to the router's config:
FRR counts every route-map rule by itself (the user's choice, Dec 31).

Per FRR router:
  `show bgp neighbors json`  each neighbor's route-map in and out, per address family
                             (routeMapForIncomingAdvertisements / routeMapForOutgoingAdvertisements)
  `show route-map json`      under "bgpd": each route-map's `invoked` (how many routes it was applied to) and each
                             rule's `invoked` (how many it matched). A route that matched no rule fell to the
                             route-map's implicit deny at the end: the map's count minus its rules' counts
                             (never below 0: a rule with `continue` or `on-match` can count a route twice).
The counts are the route-map's own, so a route-map used on two neighbors counts both. A neighbor reached over a
loopback (iBGP) has no link of its own and gets no chip.

  parse_maps(json)      -> {name: {invoked, rules: [{seq, type, invoked, match, set}], nomatch}}
  parse_neighbors(json) -> [{peer, afi, dir: in|out, map}]
  hits(maps, neighbors, node, addrs) -> [{node, peer, peer_node, peer_if, afi, dir, map, rules, invoked, nomatch}]
  layer(lab)            -> {hits: [...]}   GET /api/labs/<id>/route-maps
"""
from __future__ import annotations

import json

AFI = {"ipv4Unicast": "IPv4", "ipv6Unicast": "IPv6", "ipv4Multicast": "IPv4 mcast", "ipv4Vpn": "VPNv4", "ipv6Vpn": "VPNv6",
       "l2VpnEvpn": "EVPN"}


class RmapError(Exception):
    pass


def _js(text, default):
    try:
        return json.loads(text) if text and text.strip() else default
    except ValueError:
        return default


def parse_maps(data) -> dict:
    out = {}
    for name, m in ((data or {}).get("bgpd") or {}).items():
        rules = [{"seq": r.get("sequenceNumber"), "type": r.get("type", ""), "invoked": r.get("invoked", 0),
                  "match": r.get("matchClauses") or [], "set": r.get("setClauses") or []} for r in m.get("rules") or []]
        n = m.get("invoked", 0)
        out[name] = {"invoked": n, "rules": rules, "nomatch": max(0, n - sum(r["invoked"] for r in rules))}
    return out


def parse_neighbors(data) -> list[dict]:
    out = []
    for peer, v in (data or {}).items():
        if not isinstance(v, dict):
            continue
        for afi, a in (v.get("addressFamilyInfo") or {}).items():
            for key, d in (("routeMapForIncomingAdvertisements", "in"), ("routeMapForOutgoingAdvertisements", "out")):
                if a.get(key):
                    out.append({"peer": peer, "afi": AFI.get(afi, afi), "dir": d, "map": a[key]})
    return out


def hits(maps: dict, neighbors: list[dict], node: str, addrs: dict) -> list[dict]:
    """addrs: ip -> (node, interface). Only neighbors on another node of the lab, by an interface address."""
    out = []
    for n in neighbors:
        far = addrs.get(n["peer"])
        m = maps.get(n["map"])
        if not far or far[0] == node or far[1] == "lo" or not m:
            continue
        out.append({"node": node, "peer": n["peer"], "peer_node": far[0], "peer_if": far[1], "afi": n["afi"], "dir": n["dir"],
                    "map": n["map"], "rules": m["rules"], "invoked": m["invoked"], "nomatch": m["nomatch"]})
    return out


def layer(lab) -> dict:
    from . import core, peers
    if core.is_troubleshooting(lab):   # a route-map that drops everything is a likely ticket
        raise RmapError("route-map hits are off in troubleshooting labs: the CLI is the evidence there")
    if not core.topo_up(lab):
        return {"hits": []}
    frr = [n for n, v in lab.nodes.items() if core.is_frr(v["kind"])]
    if not frr:
        return {"hits": []}
    addrs = peers._addresses(lab)

    def one(n):
        nb = parse_neighbors(_js(core.run(lab, n, "show bgp neighbors json", timeout=15).stdout, {}))
        if not nb:
            return []
        return hits(parse_maps(_js(core.run(lab, n, "show route-map json", timeout=15).stdout, {})), nb, n, addrs)

    return {"hits": [h for lst in peers.POOL.map(one, frr) for h in lst]}
