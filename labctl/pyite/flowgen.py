"""Flow skeletons from a running lab, for the viewer (docs/BIG_LABS.md, "Flows from the capture").

A hand-written flow in lab.yaml lists the hops a packet crosses (`at`, `in`, `out`), what each hop does
to it (`packet`: pop, rewrite, push) and the commands that show why it went that way (`why`). Most of
that can be read off a running lab:

  hops     the links the capture saw the flow on (flows.snapshot), walked as a path from the node that
           owns the source address to the node that owns the destination
  packet   the same packet (flows.same_packet) on the link it arrived by and the link it left by,
           compared layer by layer: a tunnel header with other addresses was popped and pushed, a TTL
           that dropped was rewritten, a header only on the way out was pushed
  why      a route lookup per node kind: FRR `show ip route [vrf V] <dst>`, a host `ip route get <dst>`
  out      every equal-cost interface FRR has for that lookup (ECMP), when the captured one is among them

What it can't know (the `story`, the `about`, each hop's `say`) is left to the author. Nothing here knows
about data centers or VXLAN: it compares headers by protocol and addresses, so imported topologies work too.
"""
from __future__ import annotations

import json
import re
from collections import deque
from datetime import date
from pathlib import Path

ROUTED = ("ipv4", "ipv6")
L4 = ("tcp", "udp", "icmp", "icmpv6")


# ---------------------------------------------------------------------------------------------------
# Hops: the flow's links walked as a path
# ---------------------------------------------------------------------------------------------------
def _ends(link: dict, node: str) -> tuple[str, str, str]:
    """(this node's interface, the far node, the far interface)"""
    return (link["a_if"], link["b"], link["b_if"]) if link["a"] == node else (link["b_if"], link["a"], link["a_if"])


def order(link_ids: list[str], links: dict, src_nodes: set, dst_nodes: set) -> list[tuple[str, str | None]]:
    """[(node, link it leaves by), ...] from the source to the destination, over the flow's links only.
    The shortest such path (several connections of one flow may light both ECMP branches); without a
    known destination, the longest walk from the source."""
    adj: dict = {}
    for lid in dict.fromkeys(link_ids):
        l = links.get(lid)
        if not l:
            continue
        adj.setdefault(l["a"], []).append(lid)
        adj.setdefault(l["b"], []).append(lid)
    if not adj:
        return []
    starts = [n for n in adj if n in src_nodes] or sorted(n for n in adj if len(adj[n]) == 1 and n not in dst_nodes) or sorted(adj)
    src = sorted(starts)[0]
    prev = {src: None}
    q = deque([src])
    while q:
        n = q.popleft()
        for lid in sorted(adj[n]):
            m = _ends(links[lid], n)[1]
            if m not in prev:
                prev[m] = (n, lid)
                q.append(m)
    ends = [n for n in prev if n in dst_nodes and n != src]
    if not ends:   # the destination is outside the lab (or unknown): the node farthest from the source
        depth = {}
        for n in prev:
            d, k = 0, n
            while prev[k]:
                k, d = prev[k][0], d + 1
            depth[n] = d
        ends = [max(sorted(prev), key=lambda n: depth[n])]
    path, n = [], ends[0]
    path.append((n, None))
    while prev[n]:
        p, lid = prev[n]
        path.append((p, lid))
        n = p
    return path[::-1]


# ---------------------------------------------------------------------------------------------------
# Packet: arrived vs left
# ---------------------------------------------------------------------------------------------------
def model(layers: list[dict]) -> list[dict]:
    """The layers as the viewer models them: the per-link outer Ethernet header of a tunnelled packet is
    left out (it changes on every link); the frame's own Ethernet header (the inner one) stays."""
    eths = [i for i, x in enumerate(layers) if x["proto"] == "eth"]
    if len(eths) > 1 and eths[0] == 0:
        return layers[1:]
    return list(layers)


def text(layer: dict) -> str:
    """'udp 52630 → 4789' from 'UDP 52630 → 4789'; TCP flags are left out (they change packet to packet)."""
    rest = layer["title"].split(" ", 1)[1] if " " in layer["title"] else ""
    rest = re.sub(r"\s*\[[^\]]*\]$", "", rest)
    return f"{layer['proto']} {rest}".strip()


def _f(layer: dict) -> dict:
    return dict(layer.get("fields") or [])


def units(layers: list[dict]) -> list[list[int]]:
    """Group a model's layers into headers that come and go together, outer first: a tunnel's IP header
    with the UDP/VXLAN/GRE/SRH after it is one unit; Ethernet, each MPLS label, the innermost IP header
    and its TCP/UDP are each one."""
    inner = max((i for i, x in enumerate(layers) if x["proto"] in ROUTED), default=-1)
    out: list[list[int]] = []
    for i, x in enumerate(layers):
        joins = out and x["proto"] not in ("eth", "mpls", *ROUTED) and i <= inner \
            and layers[out[-1][0]]["proto"] in ROUTED
        if joins:
            out[-1].append(i)
        else:
            out.append([i])
    return out


def _same_unit(a: list[dict], b: list[dict], innermost: bool) -> bool:
    if [x["proto"] for x in a] != [x["proto"] for x in b]:
        return False
    head = a[0]["proto"]
    if head in ROUTED and not innermost:   # a tunnel header to other addresses is a new tunnel
        fa, fb = _f(a[0]), _f(b[0])
        if (fa.get("Source"), fa.get("Destination")) != (fb.get("Source"), fb.get("Destination")):
            return False
        return all(text(x) == text(y) for x, y in zip(a[1:], b[1:]) if x["proto"] in ("vxlan", "gre", "srh"))
    return True


def _rewrites(a: dict, b: dict, innermost: bool) -> list[str]:
    fa, fb, p = _f(a), _f(b), a["proto"]
    out = []
    if p in ROUTED:
        pre = "" if innermost else "outer "
        key = "TTL" if p == "ipv4" else "Hop limit"
        try:
            d = int(fa.get(key, 0)) - int(fb.get(key, 0))
        except ValueError:
            d = 0
        if d:
            out.append(f"{pre}{p} {'ttl' if p == 'ipv4' else 'hop limit'} {'−' if d > 0 else '+'}{abs(d)}")
        for k, w in (("Source", "src"), ("Destination", "dst")):
            if fa.get(k) != fb.get(k):
                out.append(f"{pre}{p} {w} {fa.get(k)} → {fb.get(k)}")   # NAT
        for k in ("DSCP", "ECN"):
            if k in fa and fa.get(k) != fb.get(k):
                out.append(f"{pre}{p} {k.lower()} {fb.get(k)}")
    elif p == "eth":
        if (fa.get("Source"), fa.get("Destination")) != (fb.get("Source"), fb.get("Destination")):
            out.append(f"eth → {fb.get('Destination')}")
    elif p == "mpls":
        if fa.get("Label") != fb.get("Label"):
            out.append(f"mpls → label {fb.get('Label')} (swapped from {fa.get('Label')})")
    elif p in ("tcp", "udp"):
        for k, w in (("Source port", "src"), ("Destination port", "dst")):
            if fa.get(k) != fb.get(k):
                out.append(f"{p} {w} port {fa.get(k)} → {fb.get(k)}")   # PAT
    return out


def diff(arrived: list[dict], left: list[dict]) -> dict:
    """{pop, rewrite, push} that turn the arrived model into the left one (the viewer's packetsOf applies
    pop, then rewrite, then push, each push going on top: so push is listed inner first)."""
    lead: list[str] = []
    if arrived and left and arrived[0]["proto"] == left[0]["proto"] == "eth" and len(arrived) > 1 and len(left) > 1 \
            and "eth" not in (arrived[1]["proto"], left[1]["proto"]):
        # the frame's own Ethernet header, outermost on both sides: rewritten hop by hop, never popped
        lead = _rewrites(arrived[0], left[0], False)
        if arrived[1:] and left[1:] and units(arrived)[0] == [0] and units(left)[0] == [0]:
            arrived, left = arrived[1:], left[1:]
        else:
            lead = []
    ua, ub = units(arrived), units(left)
    inner_a = max((i for i, x in enumerate(arrived) if x["proto"] in ROUTED), default=-1)
    i, j = len(ua) - 1, len(ub) - 1
    rew: list[list[str]] = []
    while i >= 0 and j >= 0:
        A, B = [arrived[k] for k in ua[i]], [left[k] for k in ub[j]]
        innermost = ua[i][0] >= inner_a or A[0]["proto"] not in ROUTED
        if not _same_unit(A, B, innermost):
            break
        unit: list[str] = []
        for x, y in zip(A, B):
            unit += _rewrites(x, y, ua[i][0] >= inner_a)
        rew.append(unit)
        i, j = i - 1, j - 1
    pop = [text(arrived[k]) for u in ua[:i + 1] for k in u]
    push = [text(left[k]) for u in ub[:j + 1] for k in u][::-1]
    rewrite = lead + [r for unit in rew[::-1] for r in unit]   # outer first, as an author writes them
    out = {}
    if pop:
        out["pop"] = pop
    if rewrite:
        out["rewrite"] = rewrite
    if push:
        out["push"] = push
    return out


# ---------------------------------------------------------------------------------------------------
# The skeleton
# ---------------------------------------------------------------------------------------------------
def _outer_ip(layers: list[dict]):
    return next((x for x in layers if x["proto"] in ROUTED), None)


def build(snap: dict, packets: list[dict], links: list[dict], owners: dict, kinds: dict, live=None) -> dict:
    """A flow (lab.yaml's shape) from one flows.snapshot entry and flows.packets for it.
    owners: ip -> [nodes]; kinds: node -> kind; live: an object with vrf(node, iface) and
    nexthops(node, vrf, dst) for the why commands and ECMP (None: no live lookups)."""
    by_id = {l["id"]: l for l in links}
    src_ip, dst_ip, proto = snap["src"], snap["dst"], snap["proto"]
    path = order([h["link"] for h in snap["hops"]], by_id, set(owners.get(src_ip, [])), set(owners.get(dst_ip, [])))
    pk = {p["link"]: model(p["layers"]) for p in packets}
    same = {p["link"]: p.get("same") for p in packets}
    hops: list[dict] = []
    for k, (node, out_link) in enumerate(path):
        in_link = path[k - 1][1] if k else None
        h: dict = {"at": node}
        if in_link:
            h["in"] = _ends(by_id[in_link], node)[0]
        if out_link:
            h["out"] = _ends(by_id[out_link], node)[0]
        a, b = pk.get(in_link), pk.get(out_link)
        if k == 0 and b:
            h["packet"] = {"left": [text(x) for x in b]}
        elif a and b:
            ops = diff(a, b)
            if ops:
                h["packet"] = ops
        if out_link and not (a or b):
            h["note"] = "no packet of this flow kept on these links"
        if out_link:
            _why(h, node, kinds.get(node, ""), a, b, dst_ip, live)
        hops.append(h)
    port = proto.split("/", 1)[1] if "/" in proto else ""
    fn = lambda ip: (owners.get(ip) or [ip])[0]
    flow = {
        "id": "", "title": f"{fn(src_ip)} → {fn(dst_ip)} {proto}",
        "from": {"node": path[0][0] if path else fn(src_ip), "ip": src_ip},
        "to": {"node": path[-1][0] if path else fn(dst_ip), "ip": dst_ip},
        "traffic": {"proto": proto.split("/")[0].lower(), **({"port": int(port)} if port.isdigit() else {}), "running": True},
        "generated": {"capture": snap["id"], "on": date.today().isoformat(),
                      **({"other_packets": sorted(l for l, s in same.items() if s is False)} if any(s is False for s in same.values()) else {})},
        "hops": hops,
    }
    return flow


def _why(h: dict, node: str, kind: str, arrived, left, dst_ip: str, live) -> None:
    """Default `why` commands, and every ECMP interface of the route the packet left by."""
    ops = h.get("packet") or {}
    # the header this node routed on: the outermost IP once its tunnels are popped (before it pushes new ones)
    routed = None
    if arrived:
        popped = len(ops.get("pop") or [])
        routed = _outer_ip(arrived[popped:]) if popped else _outer_ip(arrived)
    dst = _f(routed).get("Destination") if routed else dst_ip
    out_ip = _outer_ip(left or [])
    pushed_ip = any(p.split()[0] in ROUTED for p in ops.get("push") or [])
    if kind == "host" or kind == "linux":
        if routed is None or not ops or all(r.startswith("eth") for r in ops.get("rewrite", [])) and not ops.get("pop") and not ops.get("push") and not any("ttl" in r or "hop limit" in r for r in ops.get("rewrite", [])):
            if h.get("in"):   # forwarded unchanged: a bridge
                h["why"] = [{"cmd": "bridge fdb show", "via": "sh", "shows": ""}]
                return
        h["why"] = [{"cmd": f"ip route get {dst}", "via": "sh", "shows": ""}]
        return
    if kind != "frr" or not dst:
        return
    vrf = None
    if live:
        vrf = live.vrf(node, h.get("in")) if h.get("in") else None
        # a VXLAN packet it unwrapped is routed in the VRF its VNI belongs to (an L3 VNI)
        for p in ops.get("pop") or []:
            m = re.match(r"vxlan vni (\d+)", p, re.I)
            vrf = vrf or (m and live.vni_vrf(node, int(m.group(1))))
        vrf = vrf or live.vrf(node, h.get("out"))
    fam = "ipv6" if ":" in str(dst) else "ip"
    why = [{"cmd": f"show {fam} route {'vrf ' + vrf + ' ' if vrf else ''}{dst}", "shows": ""}]
    # ECMP: the lookup that picked the interface: the new tunnel's destination if it pushed one
    look_vrf, look_dst = vrf, dst
    if pushed_ip and out_ip:
        look_dst = _f(out_ip).get("Destination")
        look_vrf = live.vrf(node, h.get("out")) if live else None
        why.append({"cmd": f"show {fam} route {'vrf ' + look_vrf + ' ' if look_vrf else ''}{look_dst}", "shows": ""})
    h["why"] = why
    if live and h.get("out") and look_dst:
        nh = live.nexthops(node, look_vrf, look_dst)
        if h["out"] in nh and len(set(nh)) > 1:
            h["out"] = sorted(set(nh), key=_ifkey)


def _ifkey(i: str):
    return [int(t) if t.isdigit() else t for t in re.split(r"(\d+)", i)]


# ---------------------------------------------------------------------------------------------------
# Live lookups (a running lab)
# ---------------------------------------------------------------------------------------------------
class Live:
    """VRF membership and FRR next hops, read once per node."""
    def __init__(self, lab):
        self.lab = lab
        self._links: dict = {}

    def _ip_links(self, node: str) -> dict:
        if node not in self._links:
            from . import core
            try:
                r = core.sh(["nsenter", "-t", str(core.pid(self.lab, node)), "-n", "ip", "-j", "-d", "link"], timeout=10)
                self._links[node] = {x["ifname"]: x for x in json.loads(r.stdout or "[]")}
            except (core.LabError, ValueError):
                self._links[node] = {}
        return self._links[node]

    def vrf(self, node: str, iface: str | None) -> str | None:
        ls = self._ip_links(node)
        cur = ls.get(iface or "")
        for _ in range(4):   # eth3 -> a bridge -> its VRF
            if not cur or not cur.get("master"):
                return None
            cur = ls.get(cur["master"])
            if cur and (cur.get("linkinfo") or {}).get("info_kind") == "vrf":
                return cur["ifname"]
        return None

    def vni_vrf(self, node: str, vni: int) -> str | None:
        """The VRF of the VXLAN device for this VNI (vxlan -> its bridge -> the VRF)."""
        ls = self._ip_links(node)
        dev = next((x for x in ls.values() if (x.get("linkinfo") or {}).get("info_kind") == "vxlan"
                    and (x["linkinfo"].get("info_data") or {}).get("id") == vni), None)
        if not dev:
            return None
        return self.vrf(node, dev["ifname"])

    def nexthops(self, node: str, vrf: str | None, dst: str) -> list[str]:
        from . import core
        fam = "ipv6" if ":" in dst else "ip"
        r = core.run(self.lab, node, f"show {fam} route {'vrf ' + vrf + ' ' if vrf else ''}{dst} json", timeout=15)
        try:
            d = json.loads(r.stdout or "{}")
        except ValueError:
            return []
        out = []
        for routes in d.values():
            for rt in routes if isinstance(routes, list) else []:
                if not rt.get("selected"):
                    continue
                out += [n["interfaceName"] for n in rt.get("nexthops", []) if n.get("interfaceName") and n.get("active", True)]
        return out


def skeleton(lab, flow_id: str, live: bool = True) -> dict:
    """The skeleton of one flow the capture sees now (flows.snapshot id), from a running lab."""
    from . import core, flows
    snap = next((f for f in flows.snapshot(lab) if f["id"] == flow_id), None)
    if snap is None:
        raise core.LabError(f"flow {flow_id} is not seen on any link now")
    owners: dict = {}
    for ip, n in core.address_map(lab).items():
        owners.setdefault(ip.split("/")[0], []).append(n["node"])
    links = [{"id": l.id, "a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab.links]
    kinds = {n: s["kind"] for n, s in lab.nodes.items()}
    return build(snap, flows.packets(lab, flow_id), links, owners, kinds, Live(lab) if live else None)


# ---------------------------------------------------------------------------------------------------
# YAML: written the way the hand-written flows are (one flow mapping per hop), inserted as text
# ---------------------------------------------------------------------------------------------------
def _y(v) -> str:
    if isinstance(v, dict):
        return "{" + ", ".join(f"{k}: {_y(x)}" for k, x in v.items()) + "}"
    if isinstance(v, list):
        return "[" + ", ".join(_y(x) for x in v) + "]"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    s = str(v)
    if re.fullmatch(r"[A-Za-z][\w.-]*", s) and s.lower() not in ("true", "false", "yes", "no", "on", "off", "null"):
        return s
    return json.dumps(s, ensure_ascii=False)


def to_yaml(flow: dict, indent: int = 2) -> str:
    """One `- id: ...` item of a flows: list."""
    p = " " * indent
    lines = [f"{p}- id: {_y(flow['id'])}"]
    for k in ("title", "summary", "from", "to", "traffic", "generated"):
        if k in flow:
            lines.append(f"{p}  {k}: {_y(flow[k])}")
    lines.append(f"{p}  hops:")
    for h in flow["hops"]:
        h = {k: v for k, v in h.items() if k != "note"}
        lines.append(f"{p}    - {_y(h)}")
    lines.append(f"{p}  # story: [{{hop: N, say: ...}}], about: {{watching, why, watch_for}} and each hop's say: yours to write")
    return "\n".join(lines) + "\n"


MARKER_RE = re.compile(r"^# ---- GENERATED by scripts/labgen")


def insert(text_: str, flow: dict, replace: bool = False) -> str:
    """lab.yaml's text with this flow added to its flows: list (comments and layout kept). A flow with the
    same id is an error, or replaced with replace=True."""
    lines = text_.splitlines(keepends=True)
    item = to_yaml(flow)
    start = next((i for i, l in enumerate(lines) if re.match(r"^flows:\s*(#.*)?$", l)), None)
    if start is None:
        # no flows yet: a new block above labgen's generated part, else above the topology, else at the end
        at = next((i for i, l in enumerate(lines) if MARKER_RE.match(l)), None)
        at = at if at is not None else next((i for i, l in enumerate(lines) if l.startswith("topology:")), len(lines))
        if at and lines[at - 1].strip() and not lines[at - 1].endswith("\n"):
            lines[at - 1] += "\n"
        return "".join(lines[:at] + ["flows:\n", item, "\n"] + lines[at:])
    if re.match(r"^flows:\s*\[\s*\]", lines[start]):
        lines[start] = "flows:\n"
    end = next((i for i in range(start + 1, len(lines)) if lines[i].strip() and not lines[i][0].isspace()), len(lines))
    while end > start + 1 and not lines[end - 1].strip():
        end -= 1
    # the flow items in the block: "  - id: x" lines (any indent, the list's own)
    items = [i for i in range(start + 1, end) if re.match(r"^\s*-\s+id:\s*", lines[i])]
    ind = len(lines[items[0]]) - len(lines[items[0]].lstrip()) if items else 2
    item = to_yaml(flow, ind)
    mine = [i for i in items if re.match(rf"^\s*-\s+id:\s*['\"]?{re.escape(flow['id'])}['\"]?\s*$", lines[i])]
    if mine:
        if not replace:
            raise ValueError(f"lab.yaml already has a flow '{flow['id']}' (replace it with --replace)")
        a = mine[0]
        b = next((i for i in items if i > a), end)
        while b > a + 1 and not lines[b - 1].strip():
            b -= 1
        return "".join(lines[:a] + [item] + lines[b:])
    sep = ["\n"] if items else []
    if end and not lines[end - 1].endswith("\n"):
        lines[end - 1] += "\n"
    return "".join(lines[:end] + sep + [item] + lines[end:])


def labgen_check(flows_: list[dict], nodes, links: list[dict]) -> list[str]:
    """scripts/labgen's check_flows on these flows (the same rules for every lab, generated or not)."""
    import importlib.util
    path = Path(__file__).resolve().parents[2] / "scripts" / "labgen" / "labgen.py"
    spec = importlib.util.spec_from_file_location("pyite_labgen", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.flow_problems(flows_, nodes, links)


# ---------------------------------------------------------------------------------------------------
# labctl flows list | capture
# ---------------------------------------------------------------------------------------------------
def _pick(seen: list[dict], owners: dict, a) -> dict | None:
    if a.flow:
        return next((f for f in seen if f["id"] == a.flow), None)
    ips = lambda node: {ip for ip, ns in owners.items() if node in ns}
    src, dst = ips(a.src) if a.src else None, ips(a.dst) if a.dst else None
    cand = [f for f in seen if not f["control"] and (src is None or f["src"] in src) and (dst is None or f["dst"] in dst)
            and (not a.port or f["proto"].endswith("/" + str(a.port)))]
    return max(cand, key=lambda f: (len(f["hops"]), f["pps"]), default=None)


def cmd(a) -> int:
    """`labctl flows list <lab>` and `labctl flows capture <lab> ...` (labctl/pyite/cli.py)."""
    import sys
    import time
    import yaml
    from . import core, flows
    lab = core.find_lab(a.lab)
    if not core.topo_up(lab):
        raise core.LabError(f"{lab.id} is not running: start it with `labctl start {lab.id} --keep`")
    owners: dict = {}
    for ip, n in core.address_map(lab).items():
        owners.setdefault(ip.split("/")[0], []).append(n["node"])
    name = lambda ip: (owners.get(ip) or [ip])[0]
    flows.snapshot(lab)                       # starts the lab's capture
    deadline = time.time() + a.wait
    snap = None
    while True:
        time.sleep(1.5)
        seen = flows.snapshot(lab)
        if a.action == "list":
            if time.time() >= deadline:
                break
            continue
        snap = _pick(seen, owners, a)
        # wait for the packet on every link (the ring fills at the flow's own rate)
        if snap and len(flows.packets(lab, snap["id"])) >= len({h["link"] for h in snap["hops"]}) or time.time() >= deadline:
            break
    if a.action == "list":
        for f in seen:
            if not f["control"]:
                print(f"{f['id']:<48} {name(f['src'])} → {name(f['dst']) if f['dst'] else '?'}  {f['pps']} pkt/s, {len(f['hops'])} links")
        return 0
    if snap is None:
        print(f"labctl: no such flow seen in {a.wait:.0f} s (labctl flows list {lab.id} shows what is)", file=sys.stderr)
        return 1
    flow = skeleton(lab, snap["id"])
    flow["id"] = a.id or re.sub(r"[^a-z0-9]+", "-", f"{flow['from']['node']}-to-{flow['to']['node']}-{flow['traffic'].get('port', '')}".lower()).strip("-")
    if a.title:
        flow["title"] = a.title
    for h in flow["hops"]:
        if h.get("note"):
            print(f"labctl: {h['at']}: {h['note']}", file=sys.stderr)
    item = to_yaml(flow)
    probs = labgen_check([yaml.safe_load(item)[0]], lab.nodes, [{"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab.links])
    if a.print:
        print(item, end="")
    else:
        path = lab.path / "lab.yaml"
        new = insert(path.read_text(), flow, replace=a.replace)
        yaml.safe_load(new)                   # never write a lab.yaml that doesn't parse
        path.write_text(new)
        print(f"wrote flow {flow['id']} ({len(flow['hops'])} hops) to {path}")
    for p in probs:
        print(f"check_flows: {p}", file=sys.stderr)
    print("check_flows: ok" if not probs else f"check_flows: {len(probs)} problem(s)")
    return 1 if probs else 0


def add_parser(sub) -> None:
    s = sub.add_parser("flows", help="flows the capture sees in a running lab; write one into lab.yaml as a viewer flow")
    s.add_argument("action", choices=["list", "capture"])
    s.add_argument("lab")
    s.add_argument("--flow", help="the capture's flow id (from `labctl flows list`)")
    s.add_argument("--from", dest="src", metavar="NODE", help="the node that sends it")
    s.add_argument("--to", dest="dst", metavar="NODE", help="the node it goes to")
    s.add_argument("--port", help="the service port (tcp/udp), when the nodes have several flows")
    s.add_argument("--id", help="the flow's id in lab.yaml (default: <from>-to-<to>-<port>)")
    s.add_argument("--title")
    s.add_argument("--print", action="store_true", help="print the YAML instead of writing lab.yaml")
    s.add_argument("--replace", action="store_true", help="replace a flow with the same id")
    s.add_argument("--wait", type=float, default=8.0, help="seconds to watch the links (default 8)")
    s.set_defaults(fn=lambda a: cmd(a))
