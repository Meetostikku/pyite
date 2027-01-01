"""VXLAN VNIs on the topology (ROADMAP §3, next layers): which VTEPs carry which VNIs to which others.

Per node (any Linux node: an FRR leaf or a host that builds its own tunnels), from the kernel and, on FRR, from
EVPN (RFC 7432 / RFC 8365):
  `ip -d -j link show type vxlan`  each VXLAN interface: its VNI (`id`), local VTEP address, UDP port, the bridge
                                   it is in, and a static remote or multicast group if it has one (RFC 7348 §4)
  `bridge -j fdb show`             head-end replication entries (MAC 00:00:00:00:00:00 with a `dst`): remote VTEPs
                                   set by hand
  `show evpn vni detail json`      (FRR) the remote VTEPs EVPN learned from Route Type 3 (IMET), and how BUM
                                   traffic floods to them (HER: head-end replication)
A tunnel is one pair of VTEPs and the VNIs they share; a remote VTEP address no node of the lab holds stays a
loose end (an address outside the map). Drawn as the BGP-session style: a dashed line between the two nodes.
Off in troubleshooting labs, as the route path is.

  parse_links(json) -> [{vni, if, local, port, bridge, remote, group}]
  parse_fdb(json)   -> {ifname: [remote VTEP addresses]}
  parse_evpn(json)  -> {vni: {remotes: [..], flood, type, vrf}}
  tunnels(vteps, addrs) -> [{a, b, vnis, flood, from}], loose: [{node, vni, remote}]   from: the ends that send
                                (one end only: the other has no way back, so BUM traffic goes one way)
  layer(lab)        -> {vteps: {node: [...]}, tunnels: [...], loose: [...]}   GET /api/labs/<id>/vxlan
"""
from __future__ import annotations

import json

ZERO_MAC = "00:00:00:00:00:00"


def _js(text, default):
    try:
        return json.loads(text) if text and text.strip() else default
    except ValueError:
        return default


def parse_links(data) -> list[dict]:
    out = []
    for i in data or []:
        d = ((i.get("linkinfo") or {}).get("info_data")) or {}
        if (i.get("linkinfo") or {}).get("info_kind") != "vxlan" or "id" not in d:
            continue
        out.append({"vni": d["id"], "if": i.get("ifname", ""), "local": d.get("local") or d.get("local6") or "",
                    "port": d.get("port", 4789), "bridge": i.get("master", ""), "remote": d.get("remote") or d.get("remote6") or "",
                    "group": d.get("group") or d.get("group6") or "", "up": "UP" in (i.get("flags") or [])})
    return out


def parse_fdb(data) -> dict:
    out: dict[str, list[str]] = {}
    for e in data or []:
        if e.get("mac") == ZERO_MAC and e.get("dst"):
            lst = out.setdefault(e.get("ifname", ""), [])
            if e["dst"] not in lst:
                lst.append(e["dst"])
    return out


def parse_evpn(data) -> dict:
    out = {}
    for v in data if isinstance(data, list) else []:
        rem = [r["ip"] if isinstance(r, dict) else r for r in v.get("remoteVteps") or []]
        flood = sorted({r.get("flood", "") for r in v.get("remoteVteps") or [] if isinstance(r, dict)} - {""})
        out[v.get("vni")] = {"remotes": rem, "flood": "/".join(flood), "type": v.get("type", ""), "vrf": v.get("tenantVrf", "")}
    return out


def vteps_of(links_json, fdb_json=None, evpn_json=None) -> list[dict]:
    """One node's VTEPs: its VXLAN interfaces, each with every remote VTEP it sends to (static, by hand, EVPN)."""
    fdb, evpn = parse_fdb(fdb_json), parse_evpn(evpn_json)
    out = []
    for v in parse_links(links_json):
        e = evpn.get(v["vni"]) or {}
        rem = [r for r in [v["remote"], *fdb.get(v["if"], []), *e.get("remotes", [])] if r]
        out.append({**v, "remotes": list(dict.fromkeys(rem)), "flood": e.get("flood", ""), "type": e.get("type", "L2"),
                    "evpn": bool(e)})
    return out


def tunnels(vteps: dict, addrs: dict) -> tuple[list[dict], list[dict]]:
    """vteps: {node: [vtep]}; addrs: ip -> node. One tunnel per pair of nodes, with the VNIs either side sends."""
    pairs: dict[tuple, dict] = {}
    loose = []
    for node, lst in vteps.items():
        for v in lst:
            for r in v["remotes"]:
                far = addrs.get(r)
                if not far or far == node:
                    loose.append({"node": node, "vni": v["vni"], "remote": r})
                    continue
                a, b = sorted((node, far))
                t = pairs.setdefault((a, b), {"a": a, "b": b, "vnis": [], "flood": set(), "from": set()})
                if v["vni"] not in t["vnis"]:
                    t["vnis"].append(v["vni"])
                t["from"].add(node)
                if v["flood"]:
                    t["flood"].add(v["flood"])
    out = [{**t, "vnis": sorted(t["vnis"]), "flood": "/".join(sorted(t["flood"])), "from": sorted(t["from"])} for t in pairs.values()]
    return sorted(out, key=lambda t: (t["a"], t["b"])), loose


class VxlanError(Exception):
    pass


def layer(lab) -> dict:
    from . import core, peers
    if core.is_troubleshooting(lab):   # a VNI mismatch is a likely ticket: the loose ends would give it away
        raise VxlanError("the VXLAN layer is off in troubleshooting labs: the CLI is the evidence there")
    if not core.topo_up(lab):
        return {"vteps": {}, "tunnels": [], "loose": []}
    nodes = [n for n, v in lab.nodes.items() if v["kind"] != "srl"]

    def one(n):
        sh = lambda c: core.run(lab, n, c, via="sh", timeout=10).stdout
        links = _js(sh("ip -d -j link show type vxlan 2>/dev/null"), [])
        if not links:
            return n, []
        evpn = _js(core.run(lab, n, "show evpn vni detail json", timeout=10).stdout, []) if core.is_frr(lab.nodes[n]["kind"]) else []
        return n, vteps_of(links, _js(sh("bridge -j fdb show 2>/dev/null"), []), evpn)

    vt = {n: lst for n, lst in peers.POOL.map(one, nodes) if lst}
    addrs = {ip: n for ip, (n, _) in peers._addresses(lab).items()} if vt else {}
    tl, loose = tunnels(vt, addrs)
    return {"vteps": vt, "tunnels": tl, "loose": loose}
