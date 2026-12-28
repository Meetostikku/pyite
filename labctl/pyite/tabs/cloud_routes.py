"""Route table (ADR-0020; area plan V2): one route table in cloud terms, matched to the kernel table or VRF under it.

The learner picks a VPC route table or a transit gateway route table (cloudsync's export: `route_tables`,
`tgw_route_tables`) and, if they like, a destination address. The tab lists the table's routes as the cloud's API
holds them (destination, target, origin, state) and, beside each, what the lab's node really holds for it:

  VPC route table      kernel table <n> on the VPC router            `ip -j route show table <n>`
  transit gateway      VRF <name> (table <n>) on the hub             `vtysh -c 'show ip route vrf <name> json'`
  route table                                                        (FRR's view: kernel routes cloudsync put in
                                                                     and BGP routes, each with selected or not;
                                                                     `ip -j route show vrf <name>` if no vtysh)

A VPN attachment propagates what its BGP peers announce: moto doesn't list those routes, so the hub's BGP routes in
the VRF stand in for them, each a row of its own. A BGP route whose next hops all leave by the hub's links to other
lab nodes didn't come over the VPN's IPsec tunnels (those are no lab links): its target is those nodes, a Direct
Connect gateway when they are Direct Connect locations (moto has no Direct Connect API, so such a lab builds the
gateway's routers itself: cloud-hybrid-dc's dx1 and dx2). With a destination address the one route that matches it is
marked: the most specific route; for the same destination the AWS route priority (static over propagated; on a
transit gateway static, then VPC-propagated, then VPN-propagated). AWS sources: VPC route priority
(docs.aws.amazon.com/vpc/latest/userguide/route-tables-priority.html), transit gateway route evaluation order
(docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html).

Pure parts (command output to answer: parse_kernel, parse_frr, vpc_answer, tgw_answer) are tested on real captures
(labctl/tests/test_tab_cloud_routes.py, fixtures in labctl/tests/fixtures/tabs/cloud_routes/).
"""
from __future__ import annotations

import ipaddress
import json

from .. import core
from . import Provider, TabError
from ._cloud import api_node, cached, cloud_map, sh

COLUMNS = [{"id": "dst", "label": "Destination"}, {"id": "target", "label": "Target"},
           {"id": "origin", "label": "Origin"}, {"id": "state", "label": "State"},
           {"id": "node", "label": "On the node"}]

TARGET_WORDS = {"local": "the VPC itself", "internet-gateway": "internet gateway", "nat-gateway": "NAT gateway",
                "peering": "VPC peering connection", "transit-gateway": "transit gateway",
                "network-interface": "network interface", "instance": "instance",
                "egress-only-internet-gateway": "egress-only internet gateway", "vpc-endpoint": "VPC endpoint",
                "virtual-private-gateway": "virtual private gateway", "local-gateway": "local gateway",
                "carrier-gateway": "carrier gateway", "core-network": "core network"}
ATTACH_WORDS = {"vpc": "VPC", "vpn": "Site-to-Site VPN", "peering": "peering", "direct-connect-gateway":
                "Direct Connect gateway", "connect": "Connect", "tgw-peering": "peering"}

# AWS route priority for routes with the same destination, lower first (most specific comes before all of these)
VPC_RANK = {"local": 0, "static": 1, "propagated": 2}
TGW_RANK = {"static": 0, "vpc": 1, "direct-connect-gateway": 2, "connect": 3, "vpn": 4, "peering": 5}


def vpc_cmd(n) -> str:
    return f"ip -j route show table {n}"


def frr_cmd(vrf: str) -> str:
    return f"vtysh -c 'show ip route vrf {vrf} json'"


def vrf_cmd(vrf: str) -> str:
    return f"ip -j route show vrf {vrf}"


# ---------------------------------------------------------------- parsing (pure)

def _net(s: str):
    try:
        return ipaddress.ip_network("0.0.0.0/0" if s == "default" else s, strict=False)
    except ValueError:
        return None


def parse_kernel(out: str) -> list[dict]:
    """`ip -j route show table <n>` / `... vrf <name>` -> [{dst, proto, words, used, metric}] (one per route)."""
    try:
        rows = json.loads(out or "[]")
    except ValueError:
        return []
    res = []
    for r in rows if isinstance(rows, list) else []:
        n = _net(r.get("dst", ""))
        if not n:
            continue
        if r.get("type") in ("blackhole", "unreachable", "prohibit"):
            words = r["type"]
        else:
            hop = lambda h: " ".join(x for x in (f"via {h['gateway']}" if h.get("gateway") else "",
                                                 f"dev {h['dev']}" if h.get("dev") else "") if x)
            words = ", ".join(hop(h) for h in r["nexthops"]) if r.get("nexthops") else hop(r)
        proto = r.get("protocol", "boot")
        if proto in ("kernel",) and r.get("scope") == "link" and not r.get("gateway"):
            proto = "connected"
        res.append({"dst": str(n), "proto": proto, "words": words or "?", "metric": r.get("metric", 0),
                    "devs": [h["dev"] for h in (r.get("nexthops") or [r]) if h.get("dev")], "used": True})
    # the kernel uses the lowest metric of several routes for one prefix
    best = {}
    for r in res:
        if r["dst"] not in best or r["metric"] < best[r["dst"]]["metric"]:
            best[r["dst"]] = r
    for r in res:
        r["used"] = best[r["dst"]] is r
    return res


def parse_frr(out: str) -> list[dict]:
    """`show ip route vrf <name> json` -> [{dst, proto, words, used, metric, distance, aspath}] (one per route)."""
    try:
        doc = json.loads(out or "{}")
    except ValueError:
        return []
    res = []
    for prefix, routes in (doc.items() if isinstance(doc, dict) else []):
        n = _net(prefix)
        if not n or not isinstance(routes, list):
            continue
        for r in routes:
            hops = []
            for h in r.get("nexthops", []):
                if h.get("blackhole") or h.get("unreachable"):
                    hops.append("blackhole")
                else:
                    w = " ".join(x for x in (f"via {h['ip']}" if h.get("ip") else "",
                                             f"dev {h['interfaceName']}" if h.get("interfaceName") else "",
                                             f"(vrf {h['vrf']})" if h.get("vrf") and h.get("vrf") != r.get("vrfName")
                                             else "") if x)
                    hops.append(w or "?")
            proto = r.get("protocol", "?")
            nh = r.get("nexthops", [])
            if proto == "kernel" and nh and all(h.get("directlyConnected") and not h.get("ip") for h in nh):
                proto = "connected"     # the kernel's own copy of an interface's subnet: a link, not a route
            res.append({"dst": str(n), "proto": proto, "words": ", ".join(hops) or "?",
                        "devs": [h["interfaceName"] for h in nh if h.get("interfaceName")],
                        "used": bool(r.get("selected")) and bool(r.get("installed", True)),
                        "metric": r.get("metric", 0), "distance": r.get("distance", 0)})
    return res


PROTO_WORDS = {"boot": "kernel route", "static": "kernel route", "kernel": "kernel route", "bgp": "BGP"}


def _shown(k: dict) -> str:
    return f"{k['words']} ({PROTO_WORDS.get(k['proto'], k['proto'])}{'' if k['used'] else ', not used'})"


def _label(name: str, id_: str) -> str:
    return f"{name} ({id_})" if name and name != id_ else id_


def _same(words: str, want: str) -> bool:
    """A kernel route's words against the `ip route` words cloudsync builds (via … dev … [onlink], or blackhole)."""
    norm = lambda s: " ".join(t for t in s.replace("onlink", "").split())
    return norm(words) == norm(want) or (want == "blackhole" and words.startswith("blackhole"))


def _winner(rows: list[dict], rank) -> None:
    """Per destination, mark which of several routes the cloud uses (AWS route priority)."""
    by: dict[str, list[dict]] = {}
    for r in rows:
        if r.get("net"):
            by.setdefault(str(r["net"]), []).append(r)
    for rs in by.values():
        rs.sort(key=rank)
        for i, r in enumerate(rs):
            r["wins"] = i == 0
            r["over"] = rs[0] if i else None


def _match(rows: list[dict], addr: str, rank):
    """The route a packet to addr uses: the most specific route that matches, then the route priority."""
    try:
        a = ipaddress.ip_address(addr)
    except ValueError:
        raise TabError(f"{addr!r} is not an IP address")
    cands = [r for r in rows if r.get("net") is not None and r["net"].version == a.version and a in r["net"]
             and r.get("state") != "disabled" and r.get("origin")]     # not a route only the node holds
    if not cands:
        return None
    return min(cands, key=lambda r: (-r["net"].prefixlen, rank(r)))


def _finish(rows: list[dict], addr: str, rank, priority_words: str) -> tuple[list[dict], list[str]]:
    notes = []
    hit = _match(rows, addr, rank) if addr else None
    out = []
    for r in rows:
        tone, mark = r.get("tone", ""), ""
        if r.get("over") is not None and r.get("tone") != "warn":
            tone = "muted"
        if addr:
            if r is hit:
                mark = f"← {addr}"
                tone = "bad" if r.get("state") == "blackhole" else "ok"
            elif r.get("tone") != "warn":
                tone = "muted"
        out.append({"cells": {k: r.get(k, "") for k in ("dst", "target", "origin", "state", "node")},
                    "tone": tone, "mark": mark, "detail": r.get("detail", "")})
    if addr and hit is None:
        notes.append(f"No route in this table matches {addr}.")
    elif hit is not None:
        notes.append(f"{addr}: the most specific route that matches is {hit['dst']}"
                     + (f", and of the routes for {hit['dst']} {priority_words}" if hit.get("ties") else "")
                     + (f": {hit['state']}." if hit.get("state") == "blackhole" else
                        ": the local route." if hit.get("origin") == "local" else f", to {hit['target']}."))
    return out, notes


def vpc_answer(rt: dict, kernel_out: str | None, addr: str = "") -> dict:
    """One VPC route table (an export `route_tables` entry) against its kernel table's `ip -j route` output
    (None: not built, cloudsync hasn't numbered it or the VPC has no router in the lab)."""
    kern = parse_kernel(kernel_out) if kernel_out is not None else []
    by = {}
    for k in kern:
        by.setdefault(k["dst"], []).append(k)
    rows, seen = [], set()
    for r in rt.get("routes", []):
        net = _net(r["dst"]) if "/" in r["dst"] else None
        tw = TARGET_WORDS.get(r["target_type"], r["target_type"])
        row = {"dst": r["dst"], "net": net, "origin": r["origin"], "state": r["state"],
               "target": r["target"] if r["target_type"] == "local" else f"{r['target']} ({tw})" if r["target"]
               else tw, "rank": VPC_RANK.get(r["origin"], 3)}
        if not rt.get("router"):
            row["node"], row["tone"] = "not built", "warn"
            row["detail"] = "This VPC has no router in the lab: nothing is built for its route tables."
        elif r["target_type"] == "local":
            row["node"] = "the router's main table"
            row["detail"] = (f"The local route: traffic within the VPC. cloudsync puts no route for it in table "
                             f"{rt.get('table')}: a rule on {rt.get('router')} sends {r['dst']} to the router's own "
                             "main table, where its subnets are connected.")
        elif kernel_out is None:
            row["node"], row["tone"] = "not built", "warn"
            row["detail"] = "This route table has no kernel table yet." if rt.get("router") else \
                "This VPC has no router in the lab."
        else:
            here = by.get(str(net), []) if net else []
            seen.add(str(net))
            if here:
                k = next((x for x in here if x["used"]), here[0])
                row["node"] = _shown(k)
                if r.get("kernel") and not _same(k["words"], r["kernel"]):
                    row["tone"] = "warn"
                    row["node"] = f"differs: {k['words']}"
                    row["detail"] = f"cloudsync builds this route as `{r['kernel']}`; table {rt['table']} holds " \
                                    f"`{k['words']}`."
                else:
                    row["detail"] = f"Table {rt['table']} on {rt['router']}: {r['dst']} {k['words']}."
            else:
                row["node"], row["tone"] = "not built", "warn"
                row["detail"] = f"Table {rt['table']} on {rt['router']} has no route for {r['dst']}" + \
                    (f": {r['problem']}." if r.get("problem") else
                     f" (cloudsync would build `{r['kernel']}`)." if r.get("kernel") else ".")
        rows.append(row)
    for k in kern:
        if k["dst"] not in seen:
            rows.append({"dst": k["dst"], "net": _net(k["dst"]), "target": "", "origin": "", "state": "",
                         "node": f"only on the node: {_shown(k)}", "tone": "warn", "rank": 9,
                         "detail": f"Table {rt['table']} on {rt['router']} holds {k['dst']} {k['words']}, "
                                   "and the route table has no such route."})
            seen.add(k["dst"])
    rank = lambda r: r["rank"]
    _winner(rows, rank)
    for r in rows:
        r["ties"] = sum(1 for x in rows if x.get("net") == r.get("net")) > 1
    shown, notes = _finish([r for r in rows], addr, rank, "a static route takes priority over a propagated one")
    if any(r["state"] == "blackhole" for r in rows):
        notes.append("A route in state blackhole has a target that isn't available (for example, a gateway that "
                     "isn't attached to the VPC).")
    where = f"kernel table {rt['table']} ({rt.get('kernel_name')}) on {rt['router']}" if kernel_out is not None \
        else "not built in the lab yet" if rt.get("router") else "no router in the lab"
    assoc = "the VPC's main route table" if rt.get("main") else \
        f"{len(rt.get('subnets', []))} subnet{'s' if len(rt.get('subnets', [])) != 1 else ''}"
    return {"columns": COLUMNS, "rows": shown,
            "caption": f"{_label(rt.get('name'), rt['id'])} in {rt['vpc']}, {assoc}: {where}",
            "empty": "This route table has no routes.", "notes": notes}


def bgp_source(h: dict, ports: dict | None) -> dict | None:
    """Where a BGP route in the hub's VRF came from when not over the VPN: every next hop leaves by a hub port that
    is a lab link (`ports`: port -> (node, label)), so the route came from the nodes on those links. None when any
    next hop leaves by something else (the VPN's IPsec tunnel interfaces) or the next hops are unknown."""
    devs = h.get("devs") or []
    if not ports or not devs or not all(d in ports for d in devs):
        return None
    peers = list(dict.fromkeys(ports[d] for d in devs))
    names = ", ".join(f"{n} ({lbl})" if lbl else n for n, lbl in peers)
    if all("direct connect" in (lbl or "").lower() for _, lbl in peers):
        return {"kind": "direct-connect-gateway", "target": f"{ATTACH_WORDS['direct-connect-gateway']}: {names}",
                "nodes": [n for n, _ in peers]}
    return {"kind": "", "target": names, "nodes": [n for n, _ in peers]}


def tgw_answer(rt: dict, atts: dict[str, dict], frr_out: str | None, addr: str = "", kernel: bool = False,
               ports: dict | None = None) -> dict:
    """One transit gateway route table (an export `tgw_route_tables` entry), the attachments by id, against the
    hub's view of its VRF: FRR's `show ip route vrf <name> json` (kernel=False) or `ip -j route show vrf <name>`.
    `ports`: the hub's ports that are lab links, port -> (node on the other end, its label)."""
    hub_routes = ([] if frr_out is None else parse_kernel(frr_out) if kernel else parse_frr(frr_out))
    hub_routes = [h for h in hub_routes if h["proto"] not in ("connected", "local")]
    by = {}
    for h in hub_routes:
        by.setdefault(h["dst"], []).append(h)
    used_hub: set[int] = set()
    rows, seen = [], set()

    def att_words(aid, resource):
        a = atts.get(aid, {})
        kind = ATTACH_WORDS.get(a.get("type", ""), a.get("type", ""))
        return f"{aid} ({kind}{', ' + resource if resource else ''})" if aid else ""

    bgp_props = []
    for r in rt.get("routes", []):
        a = atts.get(r.get("attachment", ""), {})
        if r["origin"] == "propagated" and not r["dst"]:
            bgp_props.append(r)                 # a VPN (or peering) propagation: its routes are the hub's BGP routes
            continue
        key = (r["dst"], r.get("attachment", ""), r["origin"])
        if key in seen:
            continue
        seen.add(key)
        net = _net(r["dst"])
        kind = a.get("type", "")
        row = {"dst": r["dst"], "net": net, "origin": r["origin"], "state": r["state"],
               "target": att_words(r.get("attachment", ""), r.get("resource", "")) or
               ("blackhole" if r["state"] == "blackhole" else "?"),
               "rank": TGW_RANK["static"] if r["origin"] == "static" else TGW_RANK.get(kind, 6)}
        here = [h for h in by.get(str(net), []) if h["proto"] != "bgp"] if net else []
        if frr_out is None:
            row["node"], row["tone"] = "not built", "warn"
            row["detail"] = "This transit gateway route table has no VRF on the hub yet."
        elif here:
            h = next((x for x in here if x["used"]), here[0])
            used_hub.add(id(h))
            row["node"] = _shown(h)
            row["detail"] = f"VRF {rt['vrf']} on {rt['hub']}: {r['dst']} {h['words']}" + \
                ("" if h["used"] else f"; the hub uses {_shown(next(x for x in by[str(net)] if x['used']))}"
                 if any(x["used"] for x in by[str(net)]) else "") + "."
        else:
            row["node"], row["tone"] = "not built", "warn"
            row["detail"] = f"VRF {rt['vrf']} on {rt['hub']} holds no route of cloudsync's for {r['dst']}."
        rows.append(row)
    # the routes a VPN attachment propagates: BGP routes in the VRF (moto doesn't list them)
    for h in hub_routes:
        if h["proto"] != "bgp":
            continue
        used_hub.add(id(h))
        other = bgp_source(h, ports)
        if other:
            dx = other["kind"] == "direct-connect-gateway"
            rows.append({"dst": h["dst"], "net": _net(h["dst"]), "origin": "propagated", "state": "active",
                         "target": other["target"], "rank": TGW_RANK.get(other["kind"], 6), "node": _shown(h),
                         "detail": f"A BGP route the hub learned in VRF {rt['vrf']} ({h['words']}) from "
                                   f"{', '.join(other['nodes'])}, by its links to them, not over the VPN's tunnels"
                                   + (": the Direct Connect gateway's propagated route, which the cloud's API in "
                                      "this lab doesn't list (moto has no Direct Connect)." if dx else
                                      ": the cloud's API in this lab doesn't list it.")})
            continue
        src = bgp_props[0] if len(bgp_props) == 1 else None
        kind = atts.get(src["attachment"], {}).get("type", "vpn") if src else "vpn"
        rows.append({"dst": h["dst"], "net": _net(h["dst"]), "origin": "propagated", "state": "active",
                     "target": att_words(src["attachment"], src.get("resource", "")) if src else
                     "a Site-to-Site VPN attachment", "rank": TGW_RANK.get(kind, 6), "node": _shown(h),
                     "detail": f"A BGP route the hub learned in VRF {rt['vrf']} ({h['words']}): a propagated VPN "
                               "route, which the cloud's API in this lab doesn't list."})
    for h in hub_routes:
        if id(h) not in used_hub and h["dst"] not in {str(r.get("net")) for r in rows}:
            rows.append({"dst": h["dst"], "net": _net(h["dst"]), "target": "", "origin": "", "state": "",
                         "node": f"only on the hub: {_shown(h)}", "tone": "warn", "rank": 9,
                         "detail": f"VRF {rt['vrf']} on {rt['hub']} holds {h['dst']} {h['words']}, and the route "
                                   "table has no such route."})
    rank = lambda r: r["rank"]
    _winner(rows, rank)
    for r in rows:
        r["ties"] = sum(1 for x in rows if x.get("net") == r.get("net")) > 1
        o = r.get("over")
        if o is not None and r.get("tone") != "warn":
            r["detail"] = (r.get("detail", "") + f" Not used: the route for {o['dst']} to {o['target']} "
                           "comes first in the route priority.").strip()
    shown, notes = _finish(rows, addr, rank, "static routes come first, then VPC-propagated routes, then "
                                             "VPN-propagated ones")
    if any(r["state"] == "blackhole" for r in rows):
        notes.append("A blackhole route drops the traffic it matches.")
    if bgp_props and not any(h["proto"] == "bgp" for h in hub_routes):
        notes.append(f"{', '.join(sorted({p['attachment'] for p in bgp_props}))} propagates into this table, and "
                     "the hub has learned no BGP routes from it yet.")
    where = f"VRF {rt['vrf']} (table {rt['table']}) on {rt['hub']}" if frr_out is not None else \
        "not built in the lab yet"
    return {"columns": COLUMNS, "rows": shown,
            "caption": f"{_label(rt.get('name'), rt['id'])} on {rt['tgw']}: {where}",
            "empty": "This route table has no routes.", "notes": notes}


# ---------------------------------------------------------------- the provider

def choices(m: dict) -> list[dict]:
    """The route table picker: transit gateway route tables first, then each VPC's (the VPCs the lab has a router
    for before the others, such as moto's default VPC), grouped, each labeled by its Name tag and id."""
    vpcs = {v["id"]: v for v in m.get("vpcs", [])}
    tgws = {t["id"]: t.get("name", "") for t in m.get("transit_gateways", [])}
    out = []
    for rt in m.get("tgw_route_tables", []):
        out.append({"value": rt["id"], "label": _label(rt.get("name"), rt["id"]),
                    "group": f"Transit gateway {_label(tgws.get(rt['tgw'], ''), rt['tgw'])}"})
    for rt in sorted(m.get("route_tables", []), key=lambda r: not r.get("router")):
        v = vpcs.get(rt["vpc"], {})
        out.append({"value": rt["id"], "label": _label(rt.get("name") or ("main" if rt.get("main") else ""), rt["id"]),
                    "group": f"VPC {_label(v.get('name', ''), rt['vpc'])}" + ("" if rt.get("router") else
                                                                            ", not in the lab")})
    return out


def default(m: dict) -> str:
    """The table the tab opens on: a transit gateway route table that routes some attachment's traffic, else the
    first in the picker."""
    busy = next((r["id"] for r in m.get("tgw_route_tables", []) if r.get("attachments")), "")
    return busy or next((c["value"] for c in choices(m)), "")


def form(lab, opts: dict) -> list[dict]:
    m = cloud_map(lab, opts)
    cs = choices(m) if m else []
    first = default(m) if m else ""
    return [{"id": "table", "label": "Route table", "kind": "select", "choices": cs, "default": first},
            {"id": "dst", "label": "Destination address", "kind": "text", "placeholder": "optional",
             "size": 14}]


def read_table(lab, node: str, cmd: str) -> str:
    """`ip -j route show table <n>`: a table that holds no route doesn't exist in the kernel (`FIB table does not
    exist`, exit 2): that is an empty table, not an error."""
    r = core.run(lab, node, cmd, via="sh", timeout=20)
    if r.returncode != 0:
        if "does not exist" in (r.stderr or "") + (r.stdout or ""):
            return "[]"
        raise TabError(f"{node}: `{cmd}` failed ({r.returncode}): {(r.stderr or r.stdout).strip()[:300]}")
    return r.stdout


def query(lab, opts: dict, params: dict) -> dict:
    m = cloud_map(lab, opts)
    if m is None:
        return {"columns": COLUMNS, "rows": [], "empty": "No cloud API in this lab.",
                "notes": ["This lab runs no cloudsync, so there are no route tables in cloud terms to read. A "
                          "network built by hand keeps its routes in the nodes' own kernel tables."]}
    node = api_node(lab, opts)
    src = [f"{node}: cloudsync export"]
    want, addr = params.get("table", ""), params.get("dst", "").strip()
    vrt = {r["id"]: r for r in m.get("route_tables", [])}
    trt = {r["id"]: r for r in m.get("tgw_route_tables", [])}
    if not want:
        want = default(m)
    if not want:
        return {"columns": COLUMNS, "rows": [], "source": src,
                "empty": "The cloud's API holds no route tables yet."}
    if want in vrt:
        rt = vrt[want]
        out = None
        if rt.get("router") and rt.get("table") is not None and rt["router"] in lab.nodes:
            cmd = vpc_cmd(rt["table"])
            out = cached(("routes", lab.id, rt["router"], cmd), lambda: read_table(lab, rt["router"], cmd))
            src.append(f"{rt['router']}: {cmd}")
        ans = vpc_answer(rt, out, addr)
    elif want in trt:
        rt = trt[want]
        out, kernel = None, False
        if rt.get("hub") and rt.get("table") is not None and rt["hub"] in lab.nodes:
            try:
                cmd = frr_cmd(rt["vrf"])
                out = cached(("routes", lab.id, rt["hub"], cmd), lambda: sh(lab, rt["hub"], cmd))
            except TabError:
                cmd, kernel = vrf_cmd(rt["vrf"]), True
                out = cached(("routes", lab.id, rt["hub"], cmd), lambda: sh(lab, rt["hub"], cmd))
            src.append(f"{rt['hub']}: {cmd}")
        ports = {l.a_if if l.a == rt.get("hub") else l.b_if:
                 (l.b, (lab.nodes.get(l.b) or {}).get("label", "")) if l.a == rt.get("hub") else
                 (l.a, (lab.nodes.get(l.a) or {}).get("label", ""))
                 for l in getattr(lab, "links", []) or [] if rt.get("hub") in (l.a, l.b)}
        ans = tgw_answer(rt, {a["id"]: a for a in m.get("tgw_attachments", [])}, out, addr, kernel, ports)
    else:
        raise TabError(f"no route table {want} in the cloud's API (it may have been deleted): pick another")
    ans["source"] = src
    return ans


PROVIDER = Provider(
    id="cloud-routes", title="Route table", render="table", query=query, form=form, poll=5, button="",
    troubleshooting=True, options={"api": "the node running cloudsync (default: api)"},
    about="Each route as the cloud's API lists it, beside the route the lab's node holds for it (kernel table or "
          "VRF). Only what the API holds is listed: routes built by hand on a node are not.")
