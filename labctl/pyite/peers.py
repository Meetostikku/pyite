"""Live peering state for the topology's state chips (ROADMAP: live peering state).

Each router's own view of its OSPF neighbors and BGP sessions, read from the router (FRR JSON,
SR Linux state tree) and placed on the link end it uses. Also, per interface: PIM neighbors and
VRRP roles (FRR), and PTP port states with the clock offset (linuxptp's pmc); and NTP
client-to-server associations with their stratum (chrony), drawn as a session line. v1 polls; the UI asks about once a second.
Later: router adjacency-change logs, so no step between Down and Full is missed.
"""
from __future__ import annotations

import json
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor

from . import core

_CACHE: dict[str, tuple[float, dict]] = {}
_ADDRS: dict[str, tuple[float, dict]] = {}
_LOCK = threading.Lock()
POOL = ThreadPoolExecutor(max_workers=8)

UP = {"full", "established"}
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
        r = core.sh(["docker", "exec", lab.container(node), *argv], timeout=timeout)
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
def _frr(lab, node):
    ends = []
    try:
        d = json.loads(_sh(lab, node, ["vtysh", "-c", "show ip ospf neighbor json"]) or "{}")
        for rid, lst in (d.get("neighbors") or {}).items():
            for n in lst:
                st, _, role = (n.get("nbrState") or "").partition("/"); role = {"Backup": "BDR"}.get(role, role)
                ends.append({"node": node, "if": (n.get("ifaceName") or "").split(":")[0], "proto": "ospf",
                             "peer": rid, "addr": n.get("ifaceAddress"), "state": st, "role": role})
    except ValueError:
        pass
    try:
        d = json.loads(_sh(lab, node, ["vtysh", "-c", "show bgp summary json"]) or "{}")
        for afi in d.values():
            for addr, p in ((afi or {}).get("peers") or {}).items():
                ends.append({"node": node, "proto": "bgp", "addr": addr, "peer": addr, "state": p.get("state", ""),
                             "role": "eBGP" if p.get("remoteAs") != afi.get("as") else "iBGP"})
    except (ValueError, AttributeError):
        pass
    return ends


def _srl(lab, node):
    ends = []
    txt = _sh(lab, node, ["sr_cli", "-d", "info from state network-instance * protocols ospf instance * area * interface * neighbor *"])
    nb = {}
    for path, k, v in _blocks(txt):
        ifn = next((p.split()[1] for p in path if p.startswith("interface ")), None)
        rid = next((p.split()[1] for p in path if p.startswith("neighbor ")), None)
        if ifn and rid and len(path) and path[-1].startswith("neighbor "):
            nb.setdefault((ifn, rid), {})[k] = v
    for (ifn, rid), f in nb.items():
        addr = f.get("address")
        role = "DR" if f.get("designated-router") == addr else "BDR" if f.get("backup-designated-router") == addr else \
            ("DROther" if f.get("designated-router") not in (None, "0.0.0.0") else "")
        st = {"full": "Full", "two-way": "2-Way", "exstart": "ExStart"}.get(f.get("adjacency-state", ""), f.get("adjacency-state", "").capitalize())
        ends.append({"node": node, "if": _srl_if(ifn), "proto": "ospf", "peer": rid, "addr": addr, "state": st, "role": role})
    txt = _sh(lab, node, ["sr_cli", "-d", "info from state network-instance * protocols bgp neighbor * session-state"])
    for raw in txt.splitlines():
        s = raw.strip()
        if s.startswith("neighbor "):
            cur = s.split()[1]
        elif s.startswith("session-state"):
            ends.append({"node": node, "proto": "bgp", "addr": cur, "peer": cur, "state": s.split()[1].capitalize(), "role": ""})
    return ends


# ---------------------------------------------------------------- PIM, VRRP, PTP, NTP (any non-SR Linux node)
# One shell per node and poll. PIM and VRRP are read only in labs whose files configure them (every FRR
# node runs pimd and vrrpd, and two more vtysh calls a second per router add up); PTP and NTP only where
# their daemon runs.
_PROBE = r"""
[ -n "$PIM" ] && pidof pimd >/dev/null 2>&1 && { echo @@PIM; vtysh -c 'show ip pim neighbor json'; }
[ -n "$VRRP" ] && pidof vrrpd >/dev/null 2>&1 && { echo @@VRRP; vtysh -c 'show vrrp json'; }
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
    hit = _FEATURES.get(lab.id)
    if not hit or time.time() - hit[0] > 60:
        hit = _FEATURES[lab.id] = (time.time(), core.lab_features(lab))
    return hit[1]


def _services(lab, node):
    """(ends, ntp) for one node: PIM/VRRP/PTP chips on its interfaces, and its chrony state."""
    f = _features(lab)
    env = f"PIM={'1' if f['pim'] else ''} VRRP={'1' if f['vrrp'] else ''}; "
    p = _parts(_sh(lab, node, ["sh", "-c", env + _PROBE]))
    ends, ntp = [], None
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


def snapshot(lab) -> dict:
    """{ends: [...], sessions: [...]} for the running lab; cached for 0.8 s so several panels share one poll."""
    with _LOCK:
        hit = _CACHE.get(lab.id)
        if hit and time.time() - hit[0] < 0.8:
            return hit[1]
    if not core.topo_up(lab):
        return {"ends": [], "sessions": []}
    routers = [n for n, v in lab.nodes.items() if v["kind"] in ("frr", "srl")]
    ends = [e for lst in POOL.map(lambda n: (_srl if lab.nodes[n]["kind"] == "srl" else _frr)(lab, n), routers) for e in lst]
    others = [n for n, v in lab.nodes.items() if v["kind"] != "srl"]
    ntp = {}
    for n, (svc, st) in zip(others, POOL.map(lambda n: _services(lab, n), others)):
        ends += svc
        if st:
            ntp[n] = st
    addrs = _addresses(lab) if ends or ntp else {}
    # each router's own DR/BDR role on a segment, as its neighbors see it (what a learner wants on the chip)
    own = {}
    for e in ends:
        if e["proto"] == "ospf" and e.get("role") and e.get("addr") in addrs:
            own[addrs[e["addr"]]] = e["role"]
    for e in ends:
        if e["proto"] == "ospf":
            e["self_role"] = own.get((e["node"], e["if"]), "")
    linked = {frozenset((l.a, l.b)): l for l in lab.links}
    sessions = []
    for e in ends:
        e["level"] = e.get("level") or level(e["state"])
        if e["proto"] != "bgp":
            continue
        far = addrs.get(e["addr"], (None, None))[0]
        e["peer_node"] = far
        # a session to a directly connected address sits on that link end; otherwise it gets its own session line
        l = linked.get(frozenset((e["node"], far))) if far else None
        local = None
        if far and l:
            local = l.a_if if l.a == e["node"] else l.b_if
            try:  # same subnet as the far address -> that link
                far_if = addrs[e["addr"]][1]
                if (l.a == far and l.a_if != far_if) or (l.b == far and l.b_if != far_if):
                    local = None
            except KeyError:
                pass
        if local:
            e["if"] = local
        elif far:
            sessions.append({"a": e["node"], "b": far, "proto": "bgp", "state": e["state"], "level": e["level"], "addr": e["addr"]})
    sessions += _ntp_sessions(ntp, addrs)
    snap = {"ends": ends, "sessions": sessions, "t": time.time()}
    with _LOCK:
        _CACHE[lab.id] = (time.time(), snap)
    return snap
