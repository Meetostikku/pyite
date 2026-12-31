"""Live peering state for the topology's state chips.

Each router's own view of its neighbors, read from the router (FRR JSON, SR Linux state tree) and placed
on the link end it uses: OSPFv2 and OSPFv3 neighbors, IS-IS adjacencies (with their level), BGP, LDP and
MSDP sessions, BFD sessions. Also, per interface: PIM neighbors and VRRP roles (FRR), LACP on Linux bond
members, PTP port states with the clock offset (linuxptp's pmc), IGMP and MLD (querier or not, groups
joined) and LLDP neighbors (lldpd, SR Linux); RPKI-RTR sessions to a validator cache and BMP sessions to a
monitoring station (FRR); and NTP client-to-server associations with their stratum (chrony). A session to an address that isn't on a shared link (iBGP or
LDP between loopbacks, MSDP, multihop BFD) is drawn as a session line. v1 polls; the UI asks about once
a second, so each node gets one `docker exec` per poll however many protocols it runs.
Later: router adjacency-change logs, so no step between Down and Full is missed.
"""
from __future__ import annotations

import json
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor

from . import core, priv

_CACHE: dict[str, tuple[float, dict]] = {}
_ADDRS: dict[str, tuple[float, dict]] = {}
_LOCK = threading.Lock()
POOL = ThreadPoolExecutor(max_workers=8)

UP = {"full", "established", "up", "operational"}
STEADY = {"2-way"}          # DROther to DROther on a LAN stays here: that's normal, not stuck
DOWN = {"down", "idle", "attempt", ""}


def level(state: str) -> str:
    s = state.lower()
    return "up" if s in UP else "steady" if s in STEADY else "down" if s in DOWN else "progress"


def _srl_if(name: str) -> str:
    """ethernet-1/1.0 -> e1-1 (the lab's name for the port)."""
    m = re.match(r"ethernet-(\d+)/(\d+)", name)
    return f"e{m.group(1)}-{m.group(2)}" if m else name.split(".")[0]


def _sh(lab, node, argv, timeout=8):
    try:
        r = priv.node_exec(lab, node, argv, timeout=timeout)
        return r.stdout if r.returncode == 0 else ""
    except Exception:
        return ""


def _blocks(text: str):
    """Walk SR Linux `info` output: yields (path of block names, key, value) for leaf lines."""
    path, base = [], None
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        indent = (len(raw) - len(raw.lstrip())) // 4
        base = indent if base is None else base   # sr_cli indents the first block too
        depth = indent - base
        del path[depth:]
        if line.endswith("{"):
            path.append(line[:-1].strip())
        elif line != "}":
            k, _, v = line.partition(" ")
            yield list(path), k, v.strip('"')


# ---------------------------------------------------------------- addresses (who owns which IP)
def _addresses(lab) -> dict:
    """ip -> (node, interface), cached for a minute: used to find the node at the far end of a session."""
    hit = _ADDRS.get(lab.id)
    if hit and time.time() - hit[0] < 60:
        return hit[1]
    out = {}

    def one(node):
        kind = lab.nodes[node]["kind"]
        res = {}
        if kind == "srl":
            txt = _sh(lab, node, ["sr_cli", "-d", "info from state interface * subinterface * ipv4 address *"])
            cur_if = None
            for raw in txt.splitlines():
                s = raw.strip()
                if s.startswith("interface "):
                    cur_if = s.split()[1]
                elif s.startswith("address ") and cur_if:
                    res[s.split()[1].split("/")[0]] = (node, _srl_if(cur_if))
        else:
            try:
                for i in json.loads(_sh(lab, node, ["ip", "-j", "-4", "addr"]) or "[]"):
                    for a in i.get("addr_info", []):
                        res[a["local"]] = (node, i["ifname"])
            except ValueError:
                pass
        return res

    for r in POOL.map(one, list(lab.nodes)):
        out.update(r)
    _ADDRS[lab.id] = (time.time(), out)
    return out


# ---------------------------------------------------------------- per platform
ISIS_LEVEL = {"up": "up", "initializing": "progress"}
LDP_LEVEL = {"operational": "up", "initialized": "progress", "opensent": "progress", "openrec": "progress"}
BFD_LEVEL = {"up": "up", "init": "progress"}
MSDP_LEVEL = {"established": "up", "connecting": "progress", "listen": "progress"}


def _json(text, default):
    try:
        return json.loads(text) if text and text.strip() else default
    except ValueError:   # "bfdd is not running", "% OSPFv3 instance not found"
        return default


def _frr(node, p: dict) -> list:
    """Ends from one FRR node's probe output (`_parts` of _PROBE): one parser per protocol, each
    skipping what it can't read so one odd answer never hides the others."""
    ends = []
    try:
        for rid, lst in (_json(p.get("OSPF"), {}).get("neighbors") or {}).items():
            for n in lst:
                st, _, role = (n.get("nbrState") or "").partition("/")
                role = {"Backup": "BDR", "-": ""}.get(role, role)   # "Full/-": point-to-point, no DR/BDR (#342)
                ends.append({"node": node, "if": (n.get("ifaceName") or "").split(":")[0], "proto": "ospf",
                             "peer": rid, "addr": n.get("ifaceAddress"), "state": st, "role": role})
    except (AttributeError, TypeError):
        pass
    try:
        for n in _json(p.get("OSPF6"), {}).get("neighbors") or []:
            role = n.get("ifState") if n.get("ifState") in ("DR", "BDR", "DROther") else ""
            ends.append({"node": node, "if": n.get("interfaceName", ""), "proto": "ospf6", "peer": n.get("neighborId", ""),
                         "state": n.get("state", ""), "role": role})
    except (AttributeError, TypeError):
        pass
    try:
        for area in _json(p.get("ISIS"), {}).get("areas") or []:
            for c in area.get("circuits") or []:
                if not c.get("adj"):   # a circuit with no neighbor on it (passive, loopback)
                    continue
                st = c.get("state", "")
                ends.append({"node": node, "if": c.get("interface", ""), "proto": "isis", "peer": c["adj"],
                             "state": f"L{c['level']} {st}" if c.get("level") else st, "role": "",
                             "level": ISIS_LEVEL.get(st.lower(), "down")})
    except (AttributeError, TypeError, KeyError):
        pass
    try:
        for afi in _json(p.get("BGP"), {}).values():
            for addr, n in ((afi or {}).get("peers") or {}).items():
                e = {"node": node, "proto": "bgp", "addr": addr, "peer": addr, "state": n.get("state", ""),
                     "role": "eBGP" if n.get("remoteAs") != afi.get("as") else "iBGP"}
                if n.get("idType") == "interface":   # BGP unnumbered: the peer is named by the interface it uses
                    e.update({"if": addr, "peer": n.get("hostname") or addr, "addr": ""})
                ends.append(e)
    except (AttributeError, TypeError):
        pass
    try:
        for n in _json(p.get("LDP"), {}).get("neighbors") or []:
            st = n.get("state", "")
            ends.append({"node": node, "proto": "ldp", "peer": n.get("neighborId", ""),
                         "addr": n.get("neighborId") or n.get("transportAddress", ""), "state": st.capitalize(), "role": "",
                         "level": LDP_LEVEL.get(st.lower(), "down")})
    except (AttributeError, TypeError):
        pass
    try:
        for n in _json(p.get("BFD"), []):
            st = n.get("status", "")
            e = {"node": node, "proto": "bfd", "peer": n.get("peer", ""), "addr": n.get("peer", ""),
                 "state": {"adminDown": "AdminDown"}.get(st, st.capitalize()), "role": "multihop" if n.get("multihop") else "",
                 "level": BFD_LEVEL.get(st.lower(), "down")}
            if n.get("interface"):
                e["if"] = n["interface"]
            ends.append(e)
    except (AttributeError, TypeError):
        pass
    try:
        for addr, n in _json(p.get("MSDP"), {}).items():
            st = n.get("state", "")
            ends.append({"node": node, "proto": "msdp", "peer": addr, "addr": addr, "state": st.capitalize(), "role": "",
                         "level": MSDP_LEVEL.get(st.lower(), "down")})
    except (AttributeError, TypeError):
        pass
    return ends


def _srl_cmds(f: dict) -> str:
    """One sr_cli run per node per poll: every query on its own line, read from stdin. A token SR Linux
    doesn't know stops the whole run, so only paths every SR Linux release has go here."""
    cmds = ["info from state network-instance * protocols ospf instance * area * interface * neighbor *",
            "info from state network-instance * protocols bgp neighbor * session-state"]
    if f.get("isis"):
        cmds.append("info from state network-instance * protocols isis instance * interface * adjacency * adjacency-level *")
    if f.get("bfd"):
        cmds.append("info from state bfd network-instance * peer *")
    if f.get("lacp"):
        cmds.append("info from state interface * lag member * lacp")
    if f.get("lldp"):
        cmds.append("info from state system lldp interface * neighbor *")
    return "\n".join(cmds) + "\n"


def _parse_srl(node, txt: str) -> list:
    """Ends from the output of _srl_cmds: each query prints its own tree, told apart by its path."""
    ends, ospf, isis, bfd, lacp, lldp = [], {}, {}, {}, {}, {}
    for path, k, v in _blocks(txt):
        if not path:
            continue
        last = path[-1]
        if "ospf" in path and last.startswith("neighbor "):
            ifn = next((x.split()[1] for x in path if x.startswith("interface ")), None)
            if ifn:
                ospf.setdefault((ifn, last.split()[1]), {})[k] = v
        elif "bgp" in path and last.startswith("neighbor ") and k == "session-state":
            addr = last.split()[1]
            ends.append({"node": node, "proto": "bgp", "addr": addr, "peer": addr, "state": v.capitalize(), "role": ""})
        elif "isis" in path and last.startswith("adjacency "):
            ifn = next((x.split()[1] for x in path if x.startswith("interface ")), None)
            if ifn:
                isis.setdefault((ifn, last), {})[k] = v
        elif last == "lacp" and len(path) >= 2 and path[-2].startswith("member "):
            lacp.setdefault((path[0].split()[-1], path[-2].split()[1]), {})[k] = v
        elif len(path) == 2 and path[0].startswith("interface ") and last.startswith("neighbor ") and k in ("system-name", "port-id"):
            lldp.setdefault((path[0].split()[1], last), {})[k] = v   # `info from state system lldp ...` prints from interface down
        elif len(path) == 2 and path[0].startswith("network-instance ") and last.startswith("peer "):
            bfd.setdefault(last, {})[k] = v   # `info from state bfd ...` prints from network-instance down
    for (ifn, rid), f in ospf.items():
        addr = f.get("address")
        role = "DR" if f.get("designated-router") == addr else "BDR" if f.get("backup-designated-router") == addr else \
            ("DROther" if f.get("designated-router") not in (None, "0.0.0.0") else "")
        st = {"full": "Full", "two-way": "2-Way", "exstart": "ExStart"}.get(f.get("adjacency-state", ""), f.get("adjacency-state", "").capitalize())
        ends.append({"node": node, "if": _srl_if(ifn), "proto": "ospf", "peer": rid, "addr": addr, "state": st, "role": role})
    for (ifn, adj), f in isis.items():
        parts = adj.split()   # adjacency <system-id> adjacency-level L2
        lvl, st = parts[-1] if len(parts) >= 4 else "", f.get("state", "")
        ends.append({"node": node, "if": _srl_if(ifn), "proto": "isis", "peer": f.get("neighbor-hostname") or parts[1],
                     "addr": f.get("neighbor-ipv4", ""), "state": f"{lvl} {st.capitalize()}".strip(), "role": "",
                     "level": ISIS_LEVEL.get(st.lower(), "down")})
    for f in bfd.values():
        st = f.get("session-state", "")
        ends.append({"node": node, "proto": "bfd", "peer": f.get("remote-address", ""), "addr": f.get("remote-address", ""),
                     "local": f.get("local-address", ""), "state": {"ADMIN_DOWN": "AdminDown"}.get(st, st.capitalize()),
                     "role": f.get("subscribed-protocols", ""), "level": BFD_LEVEL.get(st.lower(), "down")})
    for (lag, member), f in lacp.items():
        if f.get("synchronization") == "IN_SYNC" and f.get("collecting") == f.get("distributing") == "true":
            st, lvl = "Bundled", "up"
        elif f.get("partner-id", "00:00:00:00:00:00").strip("0:") == "":
            st, lvl = "No partner", "down"
        else:
            st, lvl = "Joining", "progress"
        ends.append({"node": node, "if": _srl_if(member), "proto": "lacp", "peer": lag, "state": st, "role": "", "level": lvl})
    for (ifn, _), f in lldp.items():
        name, port = f.get("system-name", ""), _srl_if(f.get("port-id", ""))
        ends.append({"node": node, "if": _srl_if(ifn), "proto": "lldp", "peer": name, "state": f"{name} {port}".strip() or "seen",
                     "role": "", "level": "up"})
    return ends


def _srl(lab, node):
    try:
        r = priv.node_exec(lab, node, ["sr_cli", "-d"], timeout=8, input=_srl_cmds(_features(lab)))
        return _parse_srl(node, r.stdout)
    except Exception:
        return []


# ---------------------------------------------------------------- one probe per non-SR Linux node
# One shell per node and poll, each query run only where its daemon runs (pidof). Where a lab runs every
# FRR daemon (packs, your own labs: see core.frr_daemons), the routing protocols beyond OSPF and BGP, PIM,
# VRRP and MSDP are also read only when the lab's files configure them: each vtysh call costs a little,
# once a second, on every router. LACP is read only where a bond exists.
_PROBE = r"""
[ -n "$FRR" ] && pidof ospfd >/dev/null 2>&1 && { echo @@OSPF; vtysh -c 'show ip ospf neighbor json'; }
[ -n "$FRR" ] && pidof bgpd >/dev/null 2>&1 && { echo @@BGP; vtysh -c 'show bgp summary json'; }
[ -n "$OSPF6" ] && pidof ospf6d >/dev/null 2>&1 && { echo @@OSPF6; vtysh -c 'show ipv6 ospf6 neighbor json'; }
[ -n "$ISIS" ] && pidof isisd >/dev/null 2>&1 && { echo @@ISIS; vtysh -c 'show isis neighbor json'; }
[ -n "$LDP" ] && pidof ldpd >/dev/null 2>&1 && { echo @@LDP; vtysh -c 'show mpls ldp neighbor json'; }
[ -n "$BFD" ] && pidof bfdd >/dev/null 2>&1 && { echo @@BFD; vtysh -c 'show bfd peers json'; }
[ -n "$MSDP" ] && pidof pimd >/dev/null 2>&1 && { echo @@MSDP; vtysh -c 'show ip msdp peer json'; }
[ -n "$PIM" ] && pidof pimd >/dev/null 2>&1 && { echo @@PIM; vtysh -c 'show ip pim neighbor json'; }
[ -n "$VRRP" ] && pidof vrrpd >/dev/null 2>&1 && { echo @@VRRP; vtysh -c 'show vrrp json'; }
[ -n "$IGMP" ] && pidof pimd >/dev/null 2>&1 && { echo @@IGMP; vtysh -c 'show ip igmp interface json'; echo @@IGMPG; vtysh -c 'show ip igmp groups json'; }
[ -n "$MLD" ] && pidof pim6d >/dev/null 2>&1 && { echo @@MLD; vtysh -c 'show ipv6 mld interface json'; echo @@MLDG; vtysh -c 'show ipv6 mld groups json'; }
[ -n "$RPKI" ] && pidof bgpd >/dev/null 2>&1 && { echo @@RPKI; vtysh -c 'show rpki cache-connection json'; echo @@RPKIN; vtysh -c 'show rpki prefix-count json'; }
[ -n "$BMP" ] && pidof bgpd >/dev/null 2>&1 && { echo @@BMP; vtysh -c 'show bmp'; }
[ -n "$LLDP" ] && pidof lldpd >/dev/null 2>&1 && { echo @@LLDP; lldpcli -f json show neighbors; }
ls /proc/net/bonding/* >/dev/null 2>&1 && { echo @@LACP; ip -d -j link show type bond_slave; }
pidof ptp4l >/dev/null 2>&1 && { echo @@PTP; pmc -u -b 0 'GET PORT_PROPERTIES_NP' 'GET TIME_STATUS_NP' 2>/dev/null; }
pidof chronyd >/dev/null 2>&1 && { echo @@NTP; chronyc -n -c tracking; echo @@SRC; chronyc -n -c sources; }
true
"""
PTP_LEVEL = {"MASTER": "up", "SLAVE": "up", "GRAND_MASTER": "up", "PASSIVE": "steady",
             "LISTENING": "progress", "UNCALIBRATED": "progress", "PRE_MASTER": "progress", "INITIALIZING": "progress"}
VRRP_LEVEL = {"master": "up", "backup": "steady"}


def _offset(ns: int) -> str:
    a = abs(ns)
    return f"{ns} ns" if a < 1000 else f"{ns / 1000:.1f} µs" if a < 1_000_000 else f"{ns / 1_000_000:.1f} ms"


def _parts(text: str) -> dict:
    out, cur = {}, None
    for line in text.splitlines():
        if line.startswith("@@"):
            cur = line[2:].strip(); out[cur] = []
        elif cur:
            out[cur].append(line)
    return {k: "\n".join(v) for k, v in out.items()}


_FEATURES: dict[str, tuple[float, dict]] = {}


def _features(lab) -> dict:
    """lab_features, plus `_daemons` (core.frr_daemons: None for a node that runs every daemon)."""
    hit = _FEATURES.get(lab.id)
    if not hit or time.time() - hit[0] > 60:
        f = dict(core.lab_features(lab))
        try:
            f["_daemons"] = core.frr_daemons(lab)
        except Exception:
            f["_daemons"] = {}
        hit = _FEATURES[lab.id] = (time.time(), f)
    return hit[1]


def _probe_env(lab, node) -> str:
    f = _features(lab)
    frr = core.is_frr(lab.nodes[node]["kind"])
    # a node with its own daemon list runs only what its lab uses, so pidof alone decides there
    auto = frr and f.get("_daemons", {}).get(node) is not None
    on = lambda k: "1" if f.get(k) or auto else ""
    return (f"FRR={'1' if frr else ''} OSPF6={on('ospf6')} ISIS={on('isis')} LDP={on('ldp')} BFD={on('bfd')} "
            f"MSDP={'1' if f.get('msdp') else ''} PIM={'1' if f.get('pim') else ''} VRRP={'1' if f.get('vrrp') else ''} "
            + " ".join(f"{k.upper()}={'1' if f.get(k) else ''}" for k in ("igmp", "mld", "rpki", "bmp", "lldp")) + "; ")


# 802.3ad port state bits (Linux reports the actor's and the partner's as numbers)
_LACP_SYNC, _LACP_COLLECTING, _LACP_DISTRIBUTING, _LACP_DEFAULTED = 0x08, 0x10, 0x20, 0x40


def _lacp(node, text: str) -> list:
    """LACP on each member of a Linux 802.3ad bond, from `ip -d -j link show type bond_slave`."""
    ends = []
    for i in _json(text, []):
        d = ((i.get("linkinfo") or {}).get("info_slave_data") or {})
        if "ad_partner_oper_port_state" not in d:   # a bond in another mode: no LACP
            continue
        me, them = d.get("ad_actor_oper_port_state", 0), d["ad_partner_oper_port_state"]
        both = _LACP_SYNC | _LACP_COLLECTING | _LACP_DISTRIBUTING
        if me & both == both and them & both == both:
            st, lvl = "Bundled", "up"
        elif me & _LACP_DEFAULTED or not them & _LACP_SYNC:
            st, lvl = "No partner", "down"
        else:
            st, lvl = "Joining", "progress"
        ends.append({"node": node, "if": i.get("ifname", ""), "proto": "lacp", "peer": i.get("master", ""),
                     "state": st, "role": "", "level": lvl})
    return ends


def _per_if(d: dict) -> dict:
    """{ifname: {...}} from FRR's IGMP/MLD JSON, which nests interfaces under a VRF name for MLD ("default")."""
    out = {}
    for k, v in (d or {}).items():
        if not isinstance(v, dict):
            continue   # "totalGroups", "watermarkLimit"
        if "name" in v or "state" in v or "groups" in v:
            out[k] = v
        else:
            out.update(_per_if(v))
    return out


def _mcast_scope(group: str) -> int:
    """ff0e::1 -> 14: an IPv6 multicast group's scope nibble (2 = link-local); -1 when it isn't ffXY::."""
    g = group.lower()
    return int(g[3], 16) if len(g) > 4 and g.startswith("ff") and g[4] == ":" else -1


def _membership(node, proto: str, ifaces: str, groups: str) -> list:
    """IGMP or MLD on each router interface it runs on: querier or not, and how many groups hosts joined there.
    MLD counts only groups wider than link-local: the router's own ff02:: groups (all-routers, solicited-node)
    would bury the ones a host joined."""
    joined = {}
    for ifn, g in _per_if(_json(groups, {})).items():
        lst = [x.get("group", "") for x in g.get("groups") or []]
        joined[ifn] = len([x for x in lst if proto == "igmp" or _mcast_scope(x) > 2])
    ends = []
    for ifn, i in _per_if(_json(ifaces, {})).items():
        if i.get("mtraceOnly") or ifn in ("lo", "pimreg", "pim6reg"):   # PIM only, no IGMP/MLD on it
            continue
        q, n = bool(i.get("querier")), joined.get(ifn, 0)
        ends.append({"node": node, "if": ifn, "proto": proto, "peer": i.get("querierIp", ""),
                     "state": f"{'Querier' if q else 'Non-querier'} · {n} group{'' if n == 1 else 's'}", "role": "",
                     "level": "up" if q else "steady"})
    return ends


def _lldp(node, text: str) -> list:
    """LLDP neighbors on each interface, from `lldpcli -f json show neighbors`: who is at the far end, and its port.
    lldpcli prints a single interface or chassis as an object and several as a list."""
    one = lambda x: x if isinstance(x, list) else [x] if x else []
    ends = []
    for item in one((_json(text, {}).get("lldp") or {}).get("interface")):
        for ifn, d in (item or {}).items():
            if not isinstance(d, dict):
                continue
            name = next(iter(d.get("chassis") or {}), "")
            pid = (d.get("port") or {}).get("id") or {}
            # lldpd's default port id is the MAC: its description is then the interface name
            port = _srl_if(pid.get("value", "") if pid.get("type") != "mac" else (d.get("port") or {}).get("descr", ""))
            ends.append({"node": node, "if": ifn, "proto": "lldp", "peer": name,
                         "state": f"{name} {port}".strip() or "seen", "role": "", "level": "up"})
    return ends


def _rpki(node, conns: str, counts: str) -> list:
    """The router's RPKI-RTR sessions to its validator caches (`show rpki cache-connection json`), with how many
    validated prefixes (VRPs) the router holds from them."""
    c = _json(counts, {})
    n = (c.get("ipv4PrefixCount") or 0) + (c.get("ipv6PrefixCount") or 0) if isinstance(c, dict) else 0
    ends = []
    for x in (_json(conns, {}).get("connections") or []) if isinstance(_json(conns, {}), dict) else []:
        up = x.get("state") == "connected"
        ends.append({"node": node, "proto": "rpki", "peer": x.get("host", ""), "addr": x.get("host", ""),
                     "state": f"up · {n} VRPs" if up else "down", "role": "", "level": "up" if up else "down"})
    return ends


BMP_LEVEL = {"up": "up", "connecting": "progress", "resolving": "progress"}
_BMP_ROW = re.compile(r"^\s*(\S+):(\d+)\s+(Up|RetryWait|Connecting|Resolving|\?)\b", re.M)


def _bmp(node, text: str) -> list:
    """BMP sessions to monitoring stations, from FRR's `show bmp` (it has no JSON): each outbound target's state,
    and for a connected one the route-monitoring messages sent so far."""
    sent = {}
    for m in re.finditer(r"^\s*(\S+:\d+)\s+\d\S*\s+(\d+)\s+\d+\s+\d+\s+\d+", text.split("connected clients:", 1)[-1], re.M):
        sent[m.group(1)] = int(m.group(2))
    ends = []
    out = text.split("Outbound connections:", 1)[-1].split("connected clients:", 1)[0] if "Outbound connections:" in text else ""
    for m in _BMP_ROW.finditer(out):
        host, port, st = m.groups()
        label = f"up · {sent[f'{host}:{port}']} sent" if st == "Up" and f"{host}:{port}" in sent else st
        ends.append({"node": node, "proto": "bmp", "peer": host, "addr": host, "state": label, "role": "",
                     "level": BMP_LEVEL.get(st.lower(), "down")})
    return ends


def _services(lab, node):
    """(ends, ntp) for one node: its routing peers (FRR), PIM/VRRP/LACP/PTP chips on its interfaces,
    and its chrony state."""
    p = _parts(_sh(lab, node, ["sh", "-c", _probe_env(lab, node) + _PROBE]))
    ends, ntp = _frr(node, p), None
    if p.get("LACP"):
        ends += _lacp(node, p["LACP"])
    for proto, key in (("igmp", "IGMP"), ("mld", "MLD")):
        if p.get(key):
            ends += _membership(node, proto, p[key], p.get(key + "G", ""))
    if p.get("LLDP"):
        ends += _lldp(node, p["LLDP"])
    if p.get("RPKI"):
        ends += _rpki(node, p["RPKI"], p.get("RPKIN", ""))
    if p.get("BMP"):
        ends += _bmp(node, p["BMP"])
    try:
        for ifn, nbrs in (json.loads(p["PIM"]) if p.get("PIM") else {}).items():
            for addr in nbrs or {}:
                ends.append({"node": node, "if": ifn, "proto": "pim", "peer": addr, "addr": addr, "state": "Up",
                             "role": "", "level": "up"})
    except (ValueError, AttributeError):
        pass
    try:
        for v in (json.loads(p["VRRP"]) if p.get("VRRP") else []):
            st = next((v.get(f, {}).get("status") for f in ("v4", "v6") if (v.get(f) or {}).get("status") not in (None, "Initialize")),
                      None) or (v.get("v4") or {}).get("status") or "Initialize"
            ends.append({"node": node, "if": v.get("interface", ""), "proto": "vrrp", "peer": f"VRID {v.get('vrid')}",
                         "state": f"{st} {v.get('vrid')}", "role": "", "level": VRRP_LEVEL.get(st.lower(), "down")})
    except (ValueError, AttributeError, TypeError):
        pass
    if p.get("PTP"):
        offset = re.search(r"master_offset\s+(-?\d+)", p["PTP"])
        for blk in p["PTP"].split("PORT_PROPERTIES_NP")[1:]:
            st, ifn = re.search(r"portState\s+(\S+)", blk), re.search(r"interface\s+(\S+)", blk)
            if not (st and ifn):
                continue
            st = st.group(1)
            label = f"{st} {_offset(int(offset.group(1)))}" if st == "SLAVE" and offset else st
            ends.append({"node": node, "if": ifn.group(1), "proto": "ptp", "peer": "", "state": label, "role": "",
                         "level": PTP_LEVEL.get(st, "down")})
    if "NTP" in p:
        try:
            stratum = int(p["NTP"].strip().split(",")[2])
        except (IndexError, ValueError):
            stratum = None
        srcs = []
        for line in p.get("SRC", "").splitlines():
            f = line.split(",")
            if len(f) > 3 and f[0] in ("^", "="):
                srcs.append({"state": f[1], "addr": f[2], "stratum": f[3]})
        ntp = {"stratum": stratum, "sources": srcs}
    return ends, ntp


def _ntp_sessions(ntp: dict, addrs: dict) -> list:
    """Client -> server lines: the client's end shows its own stratum (or why it isn't synced),
    the server's end the server's stratum when it runs chrony too."""
    out = []
    for node, st in ntp.items():
        for s in st["sources"]:
            far = addrs.get(s["addr"], (None, None))[0]
            if not far or far == node:
                continue
            if s["state"] == "*":
                txt, lvl = f"NTP s{st['stratum']}", "up"
            elif s["state"] in "+-":
                txt, lvl = "NTP candidate", "steady"
            else:
                txt, lvl = "NTP unreachable" if s["state"] in "?x" else "NTP unstable", "progress" if s["state"] == "~" else "down"
            out.append({"a": node, "b": far, "proto": "ntp", "state": txt, "level": lvl, "addr": s["addr"]})
            if far in ntp and ntp[far]["stratum"] is not None:
                out.append({"a": far, "b": node, "proto": "ntp", "state": f"s{ntp[far]['stratum']}", "level": lvl, "addr": s["addr"]})
    return out


# protocols whose sessions are named by the peer's address: placed on a link end when that address is on
# a link to this router, else drawn as a session line between the two routers
SESSION_PROTOS = {"bgp", "ldp", "msdp", "bfd", "rpki", "bmp"}


def _place(ends: list, addrs: dict, links: list) -> list:
    """Give each addressed session its link end ("if"), or return it as a session line. Mutates ends.

    BGP, MSDP and BFD go on a link when the peer's address is on that link (the far end's own interface);
    LDP's peer is its LSR-ID (a loopback), so an LDP session to a directly linked router goes on every
    link to it, and to anyone else (targeted LDP, as remote LFA uses) it is a session line.
    """
    by_pair = {}
    for l in links:
        by_pair.setdefault(frozenset((l.a, l.b)), []).append(l)
    extra, sessions = [], []
    for e in ends:
        if e.get("local") and not e.get("if"):   # SR Linux BFD: its own address names the interface
            own = addrs.get(e["local"])
            if own and own[0] == e["node"]:
                e["if"] = own[1]
        if e["proto"] not in SESSION_PROTOS or e.get("if"):
            continue
        far, far_if = addrs.get(e.get("addr") or "", (None, None))
        e["peer_node"] = far
        if not far or far == e["node"]:
            continue
        mine = lambda l: l.a_if if l.a == e["node"] else l.b_if
        theirs = lambda l: l.a_if if l.a == far else l.b_if
        pair = [l for l in by_pair.get(frozenset((e["node"], far)), [])]
        if e["proto"] == "ldp":
            on = pair
        else:  # the far address is on this link's far end -> that link
            on = [l for l in pair if theirs(l) == far_if][:1]
        if on:
            e["if"] = mine(on[0])
            extra += [{**e, "if": mine(l)} for l in on[1:]]
        else:
            sessions.append({"a": e["node"], "b": far, "proto": e["proto"], "state": e["state"], "level": e["level"],
                             "addr": e["addr"]})
    ends += extra
    return sessions


def snapshot(lab) -> dict:
    """{ends: [...], sessions: [...]} for the running lab; cached for 0.8 s so several panels share one poll."""
    with _LOCK:
        hit = _CACHE.get(lab.id)
        if hit and time.time() - hit[0] < 0.8:
            return hit[1]
    if not core.topo_up(lab):
        return {"ends": [], "sessions": []}
    srl = [n for n, v in lab.nodes.items() if v["kind"] == "srl"]
    others = [n for n, v in lab.nodes.items() if v["kind"] != "srl"]
    srl_ends = POOL.map(lambda n: _srl(lab, n), srl)
    ends, ntp = [], {}
    for n, (svc, st) in zip(others, POOL.map(lambda n: _services(lab, n), others)):
        ends += svc
        if st:
            ntp[n] = st
    ends += [e for lst in srl_ends for e in lst]
    addrs = _addresses(lab) if ends or ntp else {}
    # each router's own DR/BDR role on a segment, as its neighbors see it (what a learner wants on the chip)
    own = {}
    for e in ends:
        if e["proto"] == "ospf" and e.get("role") and e.get("addr") in addrs:
            own[addrs[e["addr"]]] = e["role"]
    for e in ends:
        if e["proto"] == "ospf":
            e["self_role"] = own.get((e["node"], e["if"]), "")
    for e in ends:
        e["level"] = e.get("level") or level(e["state"])
    sessions = _place(ends, addrs, lab.links) + _ntp_sessions(ntp, addrs)
    snap = {"ends": ends, "sessions": sessions, "t": time.time()}
    with _LOCK:
        _CACHE[lab.id] = (time.time(), snap)
    return snap


# ---------------------------------------------------------------- port labels (Layers ▸ IP addresses, areas)
_PORTS: dict[str, tuple[float, dict]] = {}
PORTS_TTL = 10   # seconds: addresses and areas change only when someone configures them


def _area(a: str) -> str:
    """0.0.0.0 -> "area 0", 0.0.0.10 -> "area 10", 10.1.1.1 -> "area 10.1.1.1" (as it was written, most likely)."""
    p = (a or "").split()[0].split(".")
    if len(p) == 4 and all(x.isdigit() for x in p):
        n = (int(p[0]) << 24) | (int(p[1]) << 16) | (int(p[2]) << 8) | int(p[3])
        return f"area {n}" if n < 65536 else f"area {a.split()[0]}"
    return f"area {a}" if a else ""


def _ip_addrs(text: str) -> dict:
    """`ip -j addr` -> {ifname: ["10.0.0.1/31", "2001:db8::1/64"]}: global addresses only (no link-local)."""
    out = {}
    for i in _json(text, []):
        for a in i.get("addr_info") or []:
            if a.get("scope") == "global" and a.get("local"):
                out.setdefault(i.get("ifname", ""), []).append(f"{a['local']}/{a.get('prefixlen')}")
    return out


def _ospf_areas(text: str) -> dict:
    """FRR `show ip ospf interface json` -> {ifname: "area 0"}."""
    out = {}
    for ifn, d in ((_json(text, {}) or {}).get("interfaces") or {}).items():
        if isinstance(d, dict) and d.get("area") and d.get("ospfEnabled", True):
            out[ifn] = _area(str(d["area"]))
    return out


_PORT_PROBE = r"""
ip -j addr 2>/dev/null; echo @@OSPFIF
[ -n "$FRR" ] && pidof ospfd >/dev/null 2>&1 && vtysh -c 'show ip ospf interface json'
echo @@ISIS
[ -n "$FRR" ] && pidof isisd >/dev/null 2>&1 && vtysh -c 'show isis neighbor json'
true
"""
_SRL_PORTS = ("info from state interface * subinterface * ipv4 address *\n"
              "info from state interface * subinterface * ipv6 address *\n"
              "info from state network-instance * protocols ospf instance * area * interface * oper-state\n")


def _parse_srl_ports(txt: str) -> dict:
    """{if: {"ips": [...], "area": "area 0"}} from _SRL_PORTS's output."""
    out = {}
    for path, k, v in _blocks(txt):
        if not path:
            continue
        last = path[-1]
        if path[0].startswith("interface ") and last.startswith("address ") and ("ipv4" in path or "ipv6" in path):
            ip = last.split()[1]
            if not ip.lower().startswith("fe80") and k == "status":   # one leaf per address is enough
                ips = out.setdefault(_srl_if(path[0].split()[1]), {}).setdefault("ips", [])
                if ip not in ips:
                    ips.append(ip)
        elif "ospf" in path and last.startswith("interface ") and k == "oper-state":
            area = next((x.split()[1] for x in path if x.startswith("area ")), "")
            out.setdefault(_srl_if(last.split()[1]), {})["area"] = _area(area)
    return out


def _isis_levels(ends: list) -> dict:
    """{if: "L2"} from IS-IS ends ("L2 Up", "L1 Up" ...): the levels of the adjacencies on each interface."""
    lv = {}
    for e in ends:
        if e.get("proto") == "isis" and e.get("if"):
            m = re.match(r"(L[12])\b", e.get("state", ""))
            if m:
                lv.setdefault(e["if"], set()).add(m.group(1))
    return {i: "·".join(sorted(x)) for i, x in lv.items()}


def _ports_one(lab, node) -> dict:
    kind = lab.nodes[node]["kind"]
    if kind == "srl":
        try:
            r = priv.node_exec(lab, node, ["sr_cli", "-d"], timeout=8, input=_SRL_PORTS
                               + ("info from state network-instance * protocols isis instance * interface * adjacency * adjacency-level *\n"
                                  if _features(lab).get("isis") else ""))
            txt = r.stdout
        except Exception:
            return {}
        out = _parse_srl_ports(txt)
        for ifn, lvl in _isis_levels(_parse_srl(node, txt)).items():
            out.setdefault(ifn, {})["isis"] = lvl
        return out
    p = _parts("@@IP\n" + _sh(lab, node, ["sh", "-c", f"FRR={'1' if core.is_frr(kind) else ''}; " + _PORT_PROBE]))
    out = {i: {"ips": ips} for i, ips in _ip_addrs(p.get("IP", "")).items()}
    for ifn, area in _ospf_areas(p.get("OSPFIF", "")).items():
        out.setdefault(ifn, {})["area"] = area
    for ifn, lvl in _isis_levels(_frr(node, {"ISIS": p.get("ISIS", "")})).items():
        out.setdefault(ifn, {})["isis"] = lvl
    return out


def ports(lab) -> dict:
    """{node: {interface: {ips: [...], area: "area 0", isis: "L2"}}} for the running lab's routers and hosts,
    cached PORTS_TTL seconds: what Layers ▸ IP addresses and OSPF areas / IS-IS levels write by each port."""
    hit = _PORTS.get(lab.id)
    if hit and time.time() - hit[0] < PORTS_TTL:
        return hit[1]
    if not core.topo_up(lab):
        return {}
    nodes = list(lab.nodes)
    out = {n: r for n, r in zip(nodes, POOL.map(lambda n: _ports_one(lab, n), nodes)) if r}
    _PORTS[lab.id] = (time.time(), out)
    return out


# ---------------------------------------------------------------- "BGP still converging" (Q82)
# `labctl start` returns once every node answers, but BGP sessions take longer to come up (SR Linux:
# 30-60 s), and until then routes are missing and pings fail. So while a lab that runs BGP from its
# start-up files has a configured session that isn't Established, the CLI and the web UI say so.
CONVERGE_S = 180   # "BGP still converging" for at most this long after the start
SOFT_S = 600       # then a plainer "BGP: x/y sessions up" until this long after it (a lab may keep one down)
_BGP_RX = re.compile(r"\brouter bgp\b|\bprotocols bgp\b")
STARTED = "started"   # in the lab's run dir: when core.deploy brought it up (epoch seconds)
_BGP_FILES: dict[str, tuple[float, bool]] = {}


def bgp_at_start(lab) -> bool:
    """The lab's start-up files configure BGP: its nodes' configs and, for a step of a series, the
    solutions of the steps before it (applied on the way). The lab's own solution doesn't count: BGP
    the learner is yet to configure isn't "converging". Cached for a minute."""
    hit = _BGP_FILES.get(lab.id)
    if hit and time.time() - hit[0] < 60:
        return hit[1]
    files = {f for f in lab.cfg_dir.glob("*") if f.stem in lab.nodes}
    files |= {lab.cfg_dir / s["config"] for s in lab.nodes.values() if s.get("config")}
    if lab.series:
        files |= {f for d in core.series_steps(lab, before=True)   # the steps before it, in series order
                  for f in (d / "solution").rglob("*") if f.stem in lab.nodes}
    found = False
    for f in files:
        try:
            if f.is_file() and _BGP_RX.search(f.read_text(errors="ignore")):
                found = True
                break
        except OSError:
            pass
    _BGP_FILES[lab.id] = (time.time(), found)
    return found


def started_at(lab) -> float | None:
    try:
        return float((lab.run_dir / STARTED).read_text())
    except (OSError, ValueError):
        return None


def bgp_sessions(ends: list) -> tuple[int, int]:
    """(established, configured) BGP sessions in a snapshot's ends: one per router and peer (FRR lists a
    peer once per address family)."""
    seen: dict = {}
    for e in ends:
        if e.get("proto") == "bgp":
            k = (e.get("node"), e.get("addr") or e.get("if") or e.get("peer"))
            seen[k] = seen.get(k, True) and (e.get("level") or level(e.get("state", ""))) == "up"
    return sum(seen.values()), len(seen)


def bgp_wait(lab, now: float | None = None, snap: dict | None = None) -> dict | None:
    """None when there's nothing to say; else {"state": "converging" | "partial", "up", "total", "since"}.

    "converging": within CONVERGE_S of the start, some configured session isn't Established yet (or no
    router reports its sessions yet). "partial": after that and up to SOFT_S, some still aren't. Only for
    a running lab whose start-up files run BGP, and only once its start time is known."""
    t0 = started_at(lab)
    now = time.time() if now is None else now
    if t0 is None or now - t0 >= SOFT_S or not bgp_at_start(lab):
        return None
    try:
        up, total = bgp_sessions((snap if snap is not None else snapshot(lab))["ends"])
    except Exception:
        up, total = 0, 0
    if total and up == total:
        return None
    since = round(now - t0)
    if now - t0 < CONVERGE_S:
        return {"state": "converging", "up": up, "total": total, "since": since}
    return {"state": "partial", "up": up, "total": total, "since": since} if total else None


def bgp_text(w: dict | None) -> str:
    """The hint's words, the same in the CLI and the web UI."""
    if not w:
        return ""
    n = f"{w['up']}/{w['total']} sessions up" if w["total"] else "sessions starting"
    return f"BGP still converging ({n})" if w["state"] == "converging" else f"BGP: {n}"
