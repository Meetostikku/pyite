"""Live routing views for the viewer's Routing tab (docs/VISUALIZATION_PLAN.md C1 and C2).

C1, the live SPF tree: the area's (or level's) link-state database as one router holds it, turned into
the graph the SPF engine in labctl/ui/spf.js runs on (the same engine as the reading lessons' SPF
sandbox), plus that router's own routes to each router's loopback, so the tree it draws is checked
against what the router really installed.

  OSPFv2: `show ip ospf database router json` and `... network json`. A Router-LSA's point-to-point link
  names the neighbor's router ID and its own interface address; a transit link names the DR's interface
  address, which is the Network-LSA's Link State ID (RFC 2328 A.4.2, A.4.3). A link is used only when
  both ends list each other (RFC 2328 §16.1 step 2b). Networks' links out to their routers cost 0.
  IS-IS: `show isis database detail json` with `show isis hostname` (system ID -> dynamic hostname,
  RFC 5301). A pseudonode LSP (LAN ID with a non-zero pseudonode byte) lists the LAN's routers at metric
  0 (ISO/IEC 10589 §7.2.10); a router's IS reachability (TLV 22, RFC 5305) gives its outbound metric.
  Routes: `show ip route ospf json` / `show ip route isis json` (zebra's table: what forwards).

C2, BGP best path for one prefix: `show bgp ipv4|ipv6 unicast <prefix> json` turned into the paths the
best-path engine in labctl/ui/bestpath.js takes, with FRR's own winner and `bestpath.selectionReason`;
the options that change the order (`bgp bestpath compare-routerid`, `bgp always-compare-med`) are read
from the running config. "Everyone's choice": the same command on every router that runs bgpd.

FRR only (SR Linux routers in an FRR router's LSDB still appear, by router ID). Never in a
troubleshooting lab (VISUALIZATION_PLAN §7 Q5, decided 2026-12-13: off), since the tree or the winner
could give a ticket away.
"""
from __future__ import annotations

import ipaddress
import json
import re
import threading
import time

from . import core, peers

CACHE_S = 2.0
_CACHE: dict[tuple, tuple[float, object]] = {}
_LOCK = threading.Lock()
DAEMON = {"ospf": "ospfd", "isis": "isisd", "bgp": "bgpd"}
PROTO_RX = {"ospf": r"\brouter ospf\b|\bip ospf\b", "isis": r"\brouter isis\b|\bip router isis\b",
            "bgp": r"\brouter bgp\b"}
PREFIX_RX = re.compile(r"^[0-9a-fA-F:.]+/\d{1,3}$")


class RoutingError(ValueError):
    pass


def _cached(key, fn):
    with _LOCK:
        hit = _CACHE.get(key)
        if hit and time.time() - hit[0] < CACHE_S:
            return hit[1]
    val = fn()
    with _LOCK:
        _CACHE[key] = (time.time(), val)
    return val


def _vtysh(lab, node, cmd) -> str:
    r = core.run(lab, node, cmd, timeout=20)
    return r.stdout if r.returncode == 0 else ""


def _js(text, default=None):
    try:
        return json.loads(text) if text and text.strip() else default
    except ValueError:
        return default


def guard(lab):
    if core.is_troubleshooting(lab):
        raise RoutingError("the Routing tab is off in troubleshooting labs: the CLI is the evidence there")


# ---------------------------------------------------------------- which routers run what
def protocols(lab) -> dict:
    """{"ospf": [nodes], "isis": [...], "bgp": [...]}: the FRR routers that run each protocol's daemon
    (core.frr_daemons; a node that runs every daemon counts when the lab's files configure the protocol)."""
    try:
        daemons = core.frr_daemons(lab)
    except Exception:
        daemons = {n: None for n, s in lab.nodes.items() if s["kind"] == "frr"}
    feats = _lab_protocols(lab)
    out = {}
    for p, d in DAEMON.items():
        nodes = [n for n, on in daemons.items() if (d in on if on is not None else feats.get(p))]
        if nodes:
            out[p] = sorted(nodes, key=_natural)
    return out


def _lab_protocols(lab) -> dict:
    dirs = [lab.path]
    if (lab.path.parent / "series.yaml").exists():
        dirs = [lab.path.parent] + sorted(d for d in lab.path.parent.iterdir() if d.is_dir() and d.name <= lab.path.name)
    out = dict.fromkeys(PROTO_RX, False)
    for d in dirs:
        for f in [*(d / "configs").glob("*"), *(d / "solution").rglob("*")]:
            if f.is_file() and f.stem in lab.nodes:
                t = f.read_text(errors="ignore")
                for k, rx in PROTO_RX.items():
                    out[k] = out[k] or bool(re.search(rx, t))
    return out


def _natural(s: str):
    return [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", str(s))]


# ---------------------------------------------------------------- lab links and placement
def _link_of(links, node, ifname):
    for l in links:
        if (l.a, l.a_if) == (node, ifname) or (l.b, l.b_if) == (node, ifname):
            return l
    return None


def _other(l, node):
    return (l.b, l.b_if) if l.a == node else (l.a, l.a_if)


def _between(links, a, b, used=()):
    """Lab links joining routers a and b directly, unused ones first."""
    ls = [l for l in links if {l.a, l.b} == {a, b}]
    return sorted(ls, key=lambda l: l.id in used)


def _place_net(links, routers: set, lab_links: list, routers_all: set, used: set) -> dict:
    """Where a network (an OSPF transit network, an IS-IS pseudonode) sits on the map: at the switch its
    routers' links share, else on the one link between its two routers."""
    ends = [l for l in lab_links if l]
    if ends:
        far = {_other(l, n)[0] for l in ends for n in (l.a, l.b) if n in routers}
        far -= routers
        if len(far) == 1:
            return {"at": far.pop()}
        if len(ends) == 1 or len({l.id for l in ends}) == 1:
            return {"on_link": ends[0].id}
    # no interfaces known (IS-IS): a switch linked to every member, then a direct link between two members;
    # each spot is claimed once, so two networks of the same routers don't land on the same place
    members = sorted(routers)
    cands = None
    for m in members:
        nb = {_other(l, m)[0] for l in links if m in (l.a, l.b)} - routers_all
        cands = nb if cands is None else cands & nb
    for sw in sorted(cands or [], key=_natural):
        if f"node:{sw}" not in used:
            used.add(f"node:{sw}")
            return {"at": sw}
    if len(members) == 2:
        for l in _between(links, *members, used=used):
            if l.id not in used:
                used.add(l.id)
                return {"on_link": l.id}
    return {}


def _lab_links_for(links, a, b, net_place, used):
    """The lab links a graph edge a-b runs along (for drawing): a router to a network at a switch, a
    network on a link, or two routers' direct link."""
    if net_place.get("at"):
        return [l.id for l in links if {l.a, l.b} == {a, net_place["at"]}][:1]
    if net_place.get("on_link"):
        return [net_place["on_link"]]
    ls = _between(links, a, b, used=used)
    return [ls[0].id] if ls else []


# ---------------------------------------------------------------- OSPF
def ospf_graph(router_json: dict, network_json: dict, addrs: dict, links: list, area: str | None = None) -> dict:
    """The graph SPF runs on, from one router's OSPF database. `addrs` maps an IPv4 address to (node,
    interface) for every router in the lab (peers._addresses), so router IDs and interfaces become lab
    nodes and lab links."""
    rareas = ((router_json or {}).get("routerLinkStates") or {}).get("areas") or {}
    nareas = ((network_json or {}).get("networkLinkStates") or {}).get("areas") or {}
    choices = sorted(rareas, key=lambda a: (a != "0.0.0.0", _natural(a)))
    if not choices:
        return {"proto": "ospf", "choices": [], "sel": None, "nodes": [], "links": [], "notes": ["no Router-LSAs: OSPF isn't running here yet"]}
    sel = area if area in rareas else choices[0]
    lsas = [x for x in rareas[sel] if x.get("lsaType") == "router-LSA"]
    nets = [x for x in nareas.get(sel) or [] if x.get("lsaType") == "network-LSA"]
    notes = []

    def node_of(ip):
        hit = addrs.get(ip)
        return hit[0] if hit else None

    # router ID -> lab node: its own interface addresses, else the router ID itself (a loopback)
    rid_node = {}
    for x in lsas:
        rid = x["advertisingRouter"]
        for lk in (x.get("routerLinks") or {}).values():
            n = node_of(lk.get("routerInterfaceAddress")) if lk.get("linkType", "").startswith(("another", "a Transit")) else None
            if n:
                rid_node[rid] = n
                break
        rid_node.setdefault(rid, node_of(rid) or rid)
    vid = lambda rid: rid_node.get(rid, rid)

    nodes, edges, used = {}, [], set()
    p2p, transit, known = {}, {}, addrs_nodes(addrs)
    for x in lsas:
        rid = x["advertisingRouter"]
        v = vid(rid)
        nodes[v] = {"id": v, "kind": "router", "rid": rid, "node": v if v in known else None, "prefixes": []}
        for lk in (x.get("routerLinks") or {}).values():
            t, cost = lk.get("linkType", ""), int(lk.get("tos0Metric") or 0)
            if t.startswith("another Router"):
                p2p.setdefault(rid, []).append((lk["neighborRouterId"], lk.get("routerInterfaceAddress"), cost))
            elif t.startswith("a Transit"):
                transit.setdefault(lk["designatedRouterAddress"], []).append((rid, lk.get("routerInterfaceAddress"), cost))
            elif t.startswith("Stub"):
                try:
                    pfx = ipaddress.ip_network(f"{lk['networkAddress']}/{lk['networkMask']}", strict=False)
                    nodes[v]["prefixes"].append([str(pfx), cost])
                except (KeyError, ValueError):
                    pass
            elif t.startswith("a Virtual"):
                notes.append(f"{v} has a virtual link: this view leaves virtual links out")
    # point-to-point: pair each side with the other's entry (by the lab link their interfaces are on)
    done = set()
    for rid, lst in p2p.items():
        for i, (nbr, ifa, cost) in enumerate(lst):
            if (rid, i) in done:
                continue
            back = [(j, e) for j, e in enumerate(p2p.get(nbr, [])) if e[0] == rid and (nbr, j) not in done]
            mine = addrs.get(ifa)
            lab_l = _link_of(links, *mine) if mine else None
            pick = None
            for j, e in back:
                theirs = addrs.get(e[1])
                if lab_l and theirs and _link_of(links, *theirs) is lab_l:
                    pick = (j, e)
                    break
            pick = pick or (back[0] if back else None)
            if not pick:
                notes.append(f"{vid(rid)} lists {vid(nbr)} but {vid(nbr)} doesn't list it back: not two-way, so SPF skips that link")
                done.add((rid, i))
                continue
            j, e = pick
            done |= {(rid, i), (nbr, j)}
            ll = [lab_l.id] if lab_l else _lab_links_for(links, vid(rid), vid(nbr), {}, used)
            used.update(ll)
            edges.append({"a": vid(rid), "b": vid(nbr), "ab": cost, "ba": e[2], "lab": ll})
    # transit networks: one vertex per Network-LSA, linked to each router that lists it and that it lists
    by_id = {n["linkStateId"]: n for n in nets}
    routers_all = {v for v, n in nodes.items() if n["kind"] == "router"}
    for dr, members in transit.items():
        lsa = by_id.get(dr)
        if not lsa:
            for rid, _, _ in members:
                notes.append(f"{vid(rid)} lists a transit network (DR {dr}) with no Network-LSA yet: SPF skips it")
            continue
        listed = set((lsa.get("attchedRouters") or lsa.get("attachedRouters") or {}).keys())
        try:
            name = str(ipaddress.ip_network(f"{dr}/{lsa.get('networkMask')}", strict=False))
        except ValueError:
            name = dr
        nid = f"net {name}"
        rs = [m for m in members if m[0] in listed]
        lab_ls = [(_link_of(links, *addrs[m[1]]) if m[1] in addrs else None) for m in rs]
        place = _place_net(links, {vid(m[0]) for m in rs}, lab_ls, routers_all, used)
        nodes[nid] = {"id": nid, "kind": "switch", "dr": dr, "dr_node": vid(lsa.get("advertisingRouter")),
                      "members": sorted({vid(m[0]) for m in rs}, key=_natural), **place}
        for (rid, ifa, cost), ll in zip(rs, lab_ls):
            lab = [ll.id] if ll else _lab_links_for(links, vid(rid), None, place, used)
            used.update(lab)
            edges.append({"a": vid(rid), "b": nid, "ab": cost, "ba": 0, "lab": lab})
        for m in members:
            if m[0] not in listed:
                notes.append(f"{vid(m[0])} lists {nid} but its Network-LSA doesn't list {vid(m[0])}: not two-way")
    return {"proto": "ospf", "choices": [{"key": a, "label": f"area {a}"} for a in choices], "sel": sel,
            "nodes": sorted(nodes.values(), key=lambda n: (n["kind"] != "router", _natural(n["id"]))),
            "links": edges, "notes": notes}


def addrs_nodes(addrs: dict) -> set:
    return {v[0] for v in addrs.values()}


# ---------------------------------------------------------------- IS-IS
HOST_RX = re.compile(r"([0-9a-fA-F]{4}\.[0-9a-fA-F]{4}\.[0-9a-fA-F]{4})\s+(\S+)")


def isis_hostnames(text: str) -> dict:
    """`show isis hostname`: system ID -> dynamic hostname."""
    return {m.group(1).lower(): m.group(2) for m in HOST_RX.finditer(text or "")}


def isis_circuits(nb_json: dict, if_json: dict, hostnames: dict, links: list, root: str) -> dict:
    """The pseudonodes the root sits on, so the map puts them exactly where they are, even when a cut
    cable makes the topology guess wrong. Where the root is the DIS, its own interface gives the
    pseudonode, root.<circuit id> (`show isis interface detail json`); elsewhere its adjacency's LAN ID
    does ("r3-02" is r3.02, `show isis neighbor detail json`). FRR prints that LAN ID without the
    pseudonode byte when the LAN ID is the root's own, hence the interface first."""
    out = {}
    for a in (if_json or {}).get("areas") or []:
        for c in a.get("circuits") or []:
            i = c.get("interface") or {}
            dis = any(((lv.get("lan") or {}).get("is-dis") == "yes") for lv in i.get("levels") or [])
            l = _link_of(links, root, i.get("name") or "")
            if dis and l and i.get("type") == "lan":
                try:
                    out[f"{root}.{int(str(i.get('circuit-id')), 16):02x}"] = l
                except ValueError:
                    pass
    for a in (nb_json or {}).get("areas") or []:
        for c in a.get("circuits") or []:
            i = c.get("interface") or {}
            m = re.match(r"^(.+)-([0-9a-fA-F]{2})$", str(i.get("lan-id") or ""))
            l = _link_of(links, root, i.get("name") or "") if m else None
            if m and l:
                out.setdefault(f"{hostnames.get(m.group(1).lower(), m.group(1))}.{m.group(2)}", l)
    return out


def isis_graph(db_json: dict, hostnames: dict, links: list, lab_nodes: set, level: str | None = None,
               circuits: dict | None = None) -> dict:
    """The graph SPF runs on, from one router's IS-IS database, for one area tag and level. `circuits`
    (isis_circuits) places the root's own pseudonodes exactly."""
    choices = []
    for a in (db_json or {}).get("areas") or []:
        tag = (a.get("area") or {}).get("name") or ""
        for lv in a.get("levels") or []:
            choices.append({"key": f"{tag}/{lv.get('id')}", "label": f"level-{lv.get('id')}" + (f" (area tag {tag})" if tag else ""),
                            "lsps": lv.get("lsps") or []})
    if not choices:
        return {"proto": "isis", "choices": [], "sel": None, "nodes": [], "links": [], "notes": ["no LSPs: IS-IS isn't running here yet"]}
    ch = next((c for c in choices if c["key"] == level), None) or sorted(choices, key=lambda c: c["key"].endswith("/1"))[0]
    notes = []

    def name_of(sysid_or_host: str, pn: str) -> str:
        h = hostnames.get(sysid_or_host.lower(), sysid_or_host)
        return h if pn == "00" else f"{h}.{pn}"

    reach, ipreach, overload, purged = {}, {}, set(), set()
    for lsp in ch["lsps"]:
        lid = (lsp.get("lsp") or {}).get("id") or ""
        m = re.match(r"^(.*)\.([0-9a-fA-F]{2})-[0-9a-fA-F]{2}$", lid)
        if not m:
            continue
        v = name_of(m.group(1), m.group(2))
        hold = lsp.get("holdtime")
        if (isinstance(hold, str) and hold.startswith("(")) or hold == 0:
            # FRR prints a purged LSP's holdtime in brackets (the time until it is gone): a purged LSP
            # takes no part in SPF (ISO 10589 §7.3.16.4: it keeps only its header)
            purged.add(v)
            continue
        reach.setdefault(v, [])
        ipreach.setdefault(v, [])
        if m.group(2) == "00" and str(lsp.get("attPOl", "0/0/0")).split("/")[-1] == "1":
            overload.add(v)
        for r in (lsp.get("extReach") or []) + (lsp.get("isReach") or []):
            rm = re.match(r"^([0-9a-fA-F.]{14})\.([0-9a-fA-F]{2})$", str(r.get("id") or ""))
            if rm and r.get("mtId", "Extended") in ("Extended", "Standard", "ISO-MT", None, ""):
                reach[v].append((name_of(rm.group(1), rm.group(2)), int(r.get("metric") or 0)))
        for r in (lsp.get("extIpReach") or []) + (lsp.get("ipReach") or []):
            if r.get("ipReach") and not r.get("down") and r.get("mtId", "Extended") in ("Extended", "Standard", None, ""):
                ipreach[v].append([r["ipReach"], int(r.get("ipReachMetric") or 0)])
    for v in sorted(purged - set(reach)):   # only worth saying while a router still lists it
        if any(w == v for lst in reach.values() for w, _ in lst):
            notes.append(f"{v}'s LSP was purged (its DIS resigned), so SPF leaves it out; routers that still list it fail the two-way check until they update")
    for v in overload:
        notes.append(f"{v} has the Overload bit set: real IS-IS won't route through it, this view still does")
    is_pn = lambda v: "." in v and re.search(r"\.[0-9a-fA-F]{2}$", v) is not None and v.rsplit(".", 1)[1] != "00"
    nodes, edges, used = {}, [], set()
    routers_all = {v for v in reach if not is_pn(v)}
    for v in reach:
        if is_pn(v):
            continue
        nodes[v] = {"id": v, "kind": "router", "node": v if v in lab_nodes else None, "prefixes": ipreach.get(v, [])}
    known = {}
    for v, l in (circuits or {}).items():   # the root's own LANs first, so the guesses below avoid them
        if v in reach and is_pn(v):
            far = {l.a, l.b} - routers_all
            known[v] = {"at": far.pop()} if len(far) == 1 else {"on_link": l.id}
            used.add(f"node:{known[v]['at']}" if "at" in known[v] else l.id)
    for v, lst in reach.items():
        if not is_pn(v):
            continue
        members = sorted({w for w, _ in lst if w in reach and v in {x for x, _ in reach[w]}}, key=_natural)
        place = known.get(v) or _place_net(links, set(members), [], routers_all, used)
        nodes[v] = {"id": v, "kind": "switch", "dr_node": v.rsplit(".", 1)[0], "members": members, **place}
    seen = set()
    for v, lst in reach.items():
        for w, metric in lst:
            if w == v or w not in reach:
                continue
            key = tuple(sorted((v, w)))
            if key in seen:
                continue
            back = [m for x, m in reach[w] if x == v]
            if not back:
                notes.append(f"{v} lists {w} but {w} doesn't list it back: not two-way, so SPF skips that link")
                continue
            seen.add(key)
            a, b, ab, ba = v, w, metric, back[0]
            if is_pn(a):   # keep the router first: a router -> pseudonode edge, the pseudonode's side costs 0
                a, b, ab, ba = b, a, ba, ab
            if is_pn(b):
                lab = _lab_links_for(links, a, None, nodes[b], used)
                ba = 0
            else:
                lab = _lab_links_for(links, a, b, {}, used)
            used.update(lab)
            edges.append({"a": a, "b": b, "ab": ab, "ba": ba, "lab": lab})
    return {"proto": "isis", "choices": [{"key": c["key"], "label": c["label"]} for c in choices], "sel": ch["key"],
            "nodes": sorted(nodes.values(), key=lambda n: (n["kind"] != "router", _natural(n["id"]))),
            "links": edges, "notes": notes}


# ---------------------------------------------------------------- the root's routes
def route_checks(graph: dict, routes_json: dict, addrs: dict, proto: str, root: str) -> dict:
    """{vertex: {prefix, stub, metric, nh, missing?}}: for every router but the root, the root's own
    route to that router's loopback (a /32 it advertises; else its first prefix), as zebra installed it."""
    out = {}
    for n in graph["nodes"]:
        if n["kind"] != "router" or n["id"] == root or not n.get("prefixes"):
            continue
        host = [p for p in n["prefixes"] if p[0].endswith("/32") or p[0].endswith("/128")]
        pfx, stub = (host or n["prefixes"])[0]
        entries = (routes_json or {}).get(pfx) or []
        e = next((x for x in entries if x.get("protocol") == proto and (x.get("selected") or x.get("installed"))), None) \
            or next((x for x in entries if x.get("protocol") == proto), None)
        if not e:
            out[n["id"]] = {"prefix": pfx, "stub": stub, "missing": True}
            continue
        nh = []
        for h in e.get("nexthops") or []:
            if h.get("directlyConnected"):
                nh.append("direct")
            elif h.get("ip"):
                hit = addrs.get(h["ip"])
                nh.append(hit[0] if hit else h["ip"])
        out[n["id"]] = {"prefix": pfx, "stub": stub, "metric": e.get("metric"), "nh": sorted(set(nh), key=_natural),
                        "installed": bool(e.get("installed") or e.get("selected"))}
    return out


# ---------------------------------------------------------------- live: C1
def spf(lab, node: str, proto: str, sel: str | None = None) -> dict:
    guard(lab)
    if proto not in ("ospf", "isis"):
        raise RoutingError("proto is ospf or isis")
    if node not in (protocols(lab).get(proto) or []):
        raise RoutingError(f"{node} doesn't run {'OSPF' if proto == 'ospf' else 'IS-IS'} here (FRR routers only)")
    if not core.topo_up(lab):
        raise RoutingError("start the lab first")

    def work():
        addrs = peers._addresses(lab)
        if proto == "ospf":
            g = ospf_graph(_js(_vtysh(lab, node, "show ip ospf database router json"), {}),
                           _js(_vtysh(lab, node, "show ip ospf database network json"), {}), addrs, lab.links, sel)
            routes = _js(_vtysh(lab, node, "show ip route ospf json"), {})
        else:
            hosts = isis_hostnames(_vtysh(lab, node, "show isis hostname"))
            circuits = isis_circuits(_js(_vtysh(lab, node, "show isis neighbor detail json"), {}),
                                     _js(_vtysh(lab, node, "show isis interface detail json"), {}), hosts, lab.links, node)
            g = isis_graph(_js(_vtysh(lab, node, "show isis database detail json"), {}), hosts, lab.links,
                           set(lab.nodes), sel, circuits)
            routes = _js(_vtysh(lab, node, "show ip route isis json"), {})
        root = node
        if proto == "ospf":   # the root is its own lab name when its router ID mapped to it
            root = next((n["id"] for n in g["nodes"] if n.get("node") == node), node)
        g["root"] = root
        g["checks"] = route_checks(g, routes, addrs, proto, root)
        g["t"] = time.time()
        g["src"] = ([f"show ip ospf database router json", "show ip ospf database network json", "show ip route ospf json"]
                    if proto == "ospf" else ["show isis database detail json", "show isis hostname", "show isis neighbor detail json",
                       "show isis interface detail json", "show ip route isis json"])
        return g
    return _cached(("spf", lab.id, node, proto, sel), work)


# ---------------------------------------------------------------- BGP: C2
ORIGIN = {"igp": "igp", "egp": "egp", "incomplete": "incomplete", "?": "incomplete", "i": "igp", "e": "egp"}


def _as_path(p: dict) -> str:
    segs = (p.get("aspath") or {}).get("segments")
    if segs is None:
        s = (p.get("aspath") or {}).get("string") or ""
        return "" if s == "Local" else s
    out = []
    for s in segs:
        t, lst = s.get("type", ""), [str(x) for x in s.get("list") or []]
        if t == "as-sequence":
            out += lst
        elif t == "as-set" and lst:
            out.append("{" + " ".join(lst) + "}")
        # confederation segments don't count towards the length (RFC 5065 §5.3): left out
    return " ".join(out)


def bgp_options(config: str) -> dict:
    """The decision-process options in the `router bgp` section of the running config."""
    c = config or ""
    return {"compare_routerid": bool(re.search(r"^\s*bgp bestpath compare-routerid\s*$", c, re.M)),
            "always_compare_med": bool(re.search(r"^\s*bgp always-compare-med\s*$", c, re.M)),
            "unsupported": [x for x, rx in (("bgp bestpath as-path ignore", r"bestpath as-path ignore"),
                                            ("bgp bestpath med missing-as-worst", r"bestpath med .*missing-as-worst"),
                                            ("bgp bestpath med confed", r"bestpath med .*confed"),
                                            ("bgp bestpath aigp", r"bestpath aigp"))
                            if re.search(rx, c)]}


def bgp_paths(prefix_json: dict, opts: dict, default_lp: int, lab_nodes: set, addrs: dict | None = None) -> dict:
    """The paths of one prefix in the best-path engine's shape (bestpath.js norm()), each with where it
    came from and FRR's own verdict."""
    addrs = addrs or {}
    paths, names = [], set()
    for p in (prefix_json or {}).get("paths") or []:
        peer = p.get("peer") or {}
        local = peer.get("peerId") in ("0.0.0.0", "::") or bool(p.get("local"))
        kind = "local" if local else "ibgp" if peer.get("type") == "internal" else "ebgp"
        frm = peer.get("hostname") if peer.get("hostname") in lab_nodes else (addrs.get(peer.get("peerId")) or (None,))[0]
        base = "local" if local else (frm or peer.get("hostname") or peer.get("peerId") or "?")[:12]
        name, k = base, 2
        while name in names:
            name, k = f"{base[:10]}#{k}", k + 1
        names.add(name)
        nh = (p.get("nexthops") or [{}])[0]
        nh_node = nh.get("hostname") if nh.get("hostname") in lab_nodes else (addrs.get(nh.get("ip")) or (None,))[0]
        best = bool((p.get("bestpath") or {}).get("overall"))
        paths.append({
            "name": name, "via": frm or peer.get("peerId") or "", "peer": kind,
            "weight": int(p.get("weight") or (32768 if local else 0)),
            "local_pref": int(p["locPrf"]) if p.get("locPrf") is not None else default_lp,
            "as_path": _as_path(p), "origin": ORIGIN.get(str(p.get("origin", "IGP")).lower(), "igp"),
            "med": int(p["metric"]) if p.get("metric") is not None else None,
            "igp_cost": int(nh.get("metric") or 0),
            # rule 9a: FRR keeps the eBGP path it had already selected; its reason says when that decided
            "oldest": (best and (p.get("bestpath") or {}).get("selectionReason") == "Older Path") if kind == "ebgp" else None,
            "router_id": peer.get("routerId") or None, "originator_id": p.get("originatorId") or None,
            "cluster_list": len((p.get("clusterList") or {}).get("list") or []),
            "peer_address": None if local else peer.get("peerId"),
            # not engine inputs: where it came from, and what FRR itself says
            "from_node": frm, "nexthop": nh.get("ip"), "nexthop_node": nh_node,
            "valid": bool(p.get("valid", True)) and nh.get("accessible", True) is not False,
            "best": best, "multipath": bool(p.get("multipath")),
            "reason": (p.get("bestpath") or {}).get("selectionReason") if best else None,
        })
    best = next((p for p in paths if p["best"]), None)
    return {"prefix": (prefix_json or {}).get("prefix"), "paths": paths, "best": best and best["name"],
            "reason": best and best["reason"], "options": opts}


def _family(prefix: str) -> str:
    return "ipv6" if ":" in prefix else "ipv4"


def _check_prefix(prefix: str) -> str:
    if not PREFIX_RX.match(prefix or ""):
        raise RoutingError("prefix looks like 198.51.100.0/24")
    try:
        return str(ipaddress.ip_network(prefix, strict=False))
    except ValueError as e:
        raise RoutingError(f"prefix: {e}") from None


def bgp(lab, node: str, prefix: str | None = None) -> dict:
    """One router's paths for one prefix (with prefix), or the prefixes it holds (without)."""
    guard(lab)
    if node not in (protocols(lab).get("bgp") or []):
        raise RoutingError(f"{node} doesn't run BGP here (FRR routers only)")
    if not core.topo_up(lab):
        raise RoutingError("start the lab first")
    if not prefix:
        def listing():
            out = []
            for fam in ("ipv4", "ipv6"):
                t = _js(_vtysh(lab, node, f"show bgp {fam} unicast json"), {}) or {}
                out += sorted((t.get("routes") or {}).keys(), key=lambda s: (ipaddress.ip_network(s, strict=False).version, ipaddress.ip_network(s, strict=False)))[:500]
            return {"node": node, "prefixes": out}
        return _cached(("bgpls", lab.id, node), listing)
    pfx = _check_prefix(prefix)

    def work():
        fam = _family(pfx)
        j = _js(_vtysh(lab, node, f"show bgp {fam} unicast {pfx} json"), {}) or {}
        cfg = _vtysh(lab, node, "show running-config")
        sect = re.search(r"^router bgp\b.*?^exit", cfg, re.M | re.S)
        lp = _default_lp(sect.group(0) if sect else "")
        out = bgp_paths(j, bgp_options(sect.group(0) if sect else ""), lp, set(lab.nodes), peers._addresses(lab))
        out.update(node=node, prefix=pfx, t=time.time(), src=f"show bgp {fam} unicast {pfx} json")
        return out
    return _cached(("bgp", lab.id, node, pfx), work)


def _default_lp(section: str) -> int:
    m = re.search(r"^\s*bgp default local-preference (\d+)", section or "", re.M)
    return int(m.group(1)) if m else 100


def everyone(lab, prefix: str) -> dict:
    """Every BGP router's best path for one prefix: {node: {from_node, nexthop_node, peer, reason,
    multipath: [from_node]} | {none: True}}."""
    guard(lab)
    pfx = _check_prefix(prefix)
    nodes = protocols(lab).get("bgp") or []

    def one(n):
        fam = _family(pfx)
        r = bgp_paths(_js(_vtysh(lab, n, f"show bgp {fam} unicast {pfx} json"), {}) or {}, {}, 100, set(lab.nodes), peers._addresses(lab))
        b = next((p for p in r["paths"] if p["best"]), None)
        if not b:
            return n, {"none": True, "paths": len(r["paths"])}
        return n, {"from_node": b["from_node"], "via": b["via"], "peer": b["peer"], "nexthop": b["nexthop"],
                   "nexthop_node": b["nexthop_node"], "reason": b["reason"], "paths": len(r["paths"]),
                   "multipath": [p["from_node"] or p["via"] for p in r["paths"] if p["multipath"] and not p["best"]]}

    def work():
        return {"prefix": pfx, "routers": dict(peers.POOL.map(one, nodes)), "t": time.time()}
    return _cached(("bgpall", lab.id, pfx), work)
