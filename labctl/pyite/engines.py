"""Engine cards (docs/WORKBOOK_ICD.md §6.1 "Engine cards"): a ```show card with `engine:` whose steps
are computed in the browser by a tested engine (labctl/ui/spf.js, ...). These are the checks the cards
make themselves, so `labctl validate` reports what the Workbook would show as a card error.

Engine cards let the learner change inputs and run again ("what if"), so they belong in reading
lessons only (VISUALIZATION_PLAN Q4 option b): never on a lab topology, never in a troubleshooting lab.
"""
import re

from .core import stage_graph


# --------------------------------------------------------------------------------------------- spf
SPF_MAX = {"ospf": 65535, "isis": 16777214}   # RFC 2328 A.4.2 (16-bit metric); RFC 5305 §3 (2^24-1 reserved)
SPF_KEYS = ("title", "text", "engine", "simplifies", "stage", "spf")
SPF_OPT_KEYS = ("root", "protocol")
COST_RE = re.compile(r"^(\d+)(?:\s*/\s*(\d+))?$")


def _split(pair, nodes):
    parts = str(pair).split("-")
    for i in range(1, len(parts)):
        a, b = "-".join(parts[:i]), "-".join(parts[i:])
        if a in nodes and b in nodes:
            return a, b
    return None, None


def spf_link_costs(label, a_net: bool, b_net: bool, top: int):
    """(cost out of a, cost out of b, error) from a stage link label, as spf.js SPF.costs reads it."""
    s = "" if label is None else str(label).strip()
    if not s:
        return None, None, 'needs a cost: its label ("10", or "10/40" for out of a / out of b)'
    m = COST_RE.match(s)
    if not m:
        return None, None, f"cost '{s}' is not a number or \"a/b\""
    x = int(m.group(1))
    y = x if m.group(2) is None else int(m.group(2))
    if a_net and b_net:
        return None, None, "two networks can't be linked directly (a network's links go to routers)"
    if (a_net or b_net) and m.group(2) is not None:
        return None, None, "a link to a network takes one cost (the router's, into the network)"
    for c in ([x] if a_net or b_net else [x, y]):
        if c < 1 or c > top:
            return None, None, f"cost {c} is outside 1-{top}"
    return (0 if a_net else x), (0 if b_net else y), None


def spf_card_errors(sb: dict) -> list[str]:
    errs = []
    if not sb.get("title"):
        errs.append("show block needs a title")
    extra = [k for k in sb if k not in SPF_KEYS]
    if extra:
        errs.append(f"an spf card computes its steps: no {', '.join(map(str, extra))} (keys: {', '.join(SPF_KEYS)})")
    if not isinstance(sb.get("simplifies"), str) or not sb["simplifies"].strip():
        errs.append("an engine card says what it simplifies (simplifies: one sentence)")
    opt = sb.get("spf")
    if not isinstance(opt, dict):
        errs.append("spf: must be a mapping with root (and protocol: ospf or isis)")
        opt = {}
    else:
        bad = [k for k in opt if k not in SPF_OPT_KEYS]
        if bad:
            errs.append(f"spf: unknown key(s) {', '.join(map(str, bad))}")
    protocol = opt.get("protocol", "ospf")
    if protocol not in SPF_MAX:
        errs.append(f"spf: protocol '{protocol}' is not one of {', '.join(SPF_MAX)}")
    top = SPF_MAX.get(protocol, SPF_MAX["ospf"])
    serrs, nodes, _, _ = stage_graph(sb.get("stage"))
    errs += serrs
    if not nodes:
        return errs
    raw = sb["stage"]["nodes"]
    kinds = {str(n): (v.get("kind") or "router") if isinstance(v, dict) else "router" for n, v in raw.items()}
    errs += [f"stage node '{n}': an SPF stage has routers and networks (kind switch) only" for n, k in kinds.items() if k == "host"]
    for i, v in enumerate(sb["stage"].get("links") or []):
        if isinstance(v, str):
            (a, b), label = _split(v, nodes), None
        elif isinstance(v, dict) and "a" in v:
            a, b, label = v.get("a"), v.get("b"), v.get("label")
        elif isinstance(v, dict) and len(v) == 1:
            (k, label), = v.items()
            a, b = _split(k, nodes)
        else:
            continue
        if a not in nodes or b not in nodes:
            continue
        err = spf_link_costs(label, kinds.get(str(a)) == "switch", kinds.get(str(b)) == "switch", top)[2]
        if err:
            errs.append(f"stage link {i + 1} ({a}-{b}): {err}")
    root = opt.get("root")
    if root is None:
        errs.append("spf: needs root: the router that runs SPF")
    elif str(root) not in nodes:
        errs.append(f"spf: root '{root}' is not a stage node")
    elif kinds.get(str(root)) == "switch":
        errs.append(f"spf: root '{root}' is a network; SPF runs on a router")
    return errs


# ---------------------------------------------------------------------------------------- bestpath
# The decision process in FRR's order (labctl/ui/bestpath.js has the sources): enough of it to know
# whether the card's paths, as written, end with one winner.
BP_KEYS = ("title", "text", "engine", "simplifies", "bestpath")
BP_OPT_KEYS = ("router", "prefix", "paths", "what_if", "always_compare_med", "compare_routerid")
BP_PATH_KEYS = ("name", "via", "peer", "weight", "local_pref", "as_path", "origin", "med", "igp_cost",
                "oldest", "router_id", "originator_id", "cluster_list", "peer_address")
BP_WHAT_IF = ("weight", "local_pref", "as_path", "origin", "med", "igp_cost", "peer")
BP_ORIGINS = ("igp", "egp", "incomplete")
BP_PEERS = ("ebgp", "ibgp", "local")
BP_RULES = ("weight", "local_pref", "local", "as_path", "origin", "med", "peer", "igp_cost", "oldest",
            "router_id", "cluster_list", "peer_address")
IPV4_RE = re.compile(r"^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$")
AS_TOKEN_RE = re.compile(r"\{[^}]*\}|[^\s{}]+")


def _ip(v):
    m = IPV4_RE.match(str(v)) if v is not None else None
    if not m or any(int(x) > 255 for x in m.groups()):
        return None
    n = 0
    for x in m.groups():
        n = n * 256 + int(x)
    return n


def as_path(s) -> tuple[int, str | None, str | None]:
    """(length, first AS or None, error) of an AS_PATH like "65200 65300" or "65200 {65301 65302}"."""
    text = "" if s is None else str(s).strip()
    if not text:
        return 0, None, None
    toks = AS_TOKEN_RE.findall(text)
    for t in toks:
        nums = [n for n in re.split(r"[\s,]+", t[1:-1].strip() if t.startswith("{") else t) if n]
        if not nums or any(not n.isdigit() or not 1 <= int(n) <= 4294967295 for n in nums):
            return 0, None, f"AS_PATH '{text}' has '{t}', not an AS number (1-4294967295) or a {{set}}"
    return len(toks), (None if toks[0].startswith("{") else toks[0]), None


def _int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= 4294967295


def bestpath_winner(paths: list, always_compare_med=False, compare_routerid=False):
    """(index of the winner or None, the rule that decided or stopped)."""
    P = []
    for p in paths:
        peer = p.get("peer", "ebgp")
        P.append({**p, "peer": peer, "weight": p.get("weight", 32768 if peer == "local" else 0),
                  "local_pref": p.get("local_pref", 100), "origin": p.get("origin", "igp")})

    def val(rule, p):
        if rule == "weight":
            return -p["weight"]
        if rule == "local_pref":
            return -p["local_pref"]
        if rule == "local":
            return 0 if p["peer"] == "local" else 1
        if rule == "as_path":
            return as_path(p.get("as_path"))[0]
        if rule == "origin":
            return BP_ORIGINS.index(p["origin"])
        if rule == "med":
            return p.get("med") or 0
        if rule == "peer":
            return 0 if p["peer"] == "ebgp" else 1
        if rule == "igp_cost":
            return p.get("igp_cost")
        if rule == "router_id":
            rid = p.get("originator_id") or p.get("router_id") or ("0.0.0.0" if p["peer"] == "local" else None)
            return None if rid is None else _ip(rid)
        if rule == "cluster_list":
            return p.get("cluster_list", 0)
        if rule == "peer_address":
            a = p.get("peer_address")
            return _ip(a) if a else (float("inf") if p["peer"] == "local" else None)
        return 0

    alive = list(range(len(P)))
    for rule in BP_RULES:
        if rule == "med":
            groups = {}
            for i in alive:
                n, first, _ = as_path(P[i].get("as_path"))
                groups.setdefault("all" if always_compare_med else (first or ("?" if n else "internal")), []).append(i)
            keep = [i for g in groups.values() for i in g if val("med", P[i]) == min(val("med", P[j]) for j in g)]
            alive = [i for i in alive if i in keep]
        elif rule == "oldest":
            old = [i for i in alive if P[i].get("oldest")]
            if not compare_routerid and all(P[i]["peer"] == "ebgp" for i in alive):
                if len(old) != 1:
                    return None, rule
                alive = old
        else:
            vals = {i: val(rule, P[i]) for i in alive}
            if any(v is None for v in vals.values()):
                return None, rule
            best = min(vals.values())
            alive = [i for i in alive if vals[i] == best]
        if len(alive) == 1:
            return alive[0], rule
    return None, "peer_address"


def bestpath_card_errors(sb: dict) -> list[str]:
    errs = []
    if not sb.get("title"):
        errs.append("show block needs a title")
    extra = [k for k in sb if k not in BP_KEYS]
    if extra:
        errs.append(f"a bestpath card computes its steps: no {', '.join(map(str, extra))} (keys: {', '.join(BP_KEYS)})")
    if not isinstance(sb.get("simplifies"), str) or not sb["simplifies"].strip():
        errs.append("an engine card says what it simplifies (simplifies: one sentence)")
    o = sb.get("bestpath")
    if not isinstance(o, dict):
        return errs + ["bestpath: must be a mapping with router, prefix and paths"]
    bad = [k for k in o if k not in BP_OPT_KEYS]
    if bad:
        errs.append(f"bestpath: unknown key(s) {', '.join(map(str, bad))}")
    for k in ("router", "prefix"):
        if not isinstance(o.get(k), str) or not o[k]:
            errs.append(f"bestpath: needs {k}")
    for k in ("always_compare_med", "compare_routerid"):
        if o.get(k) is not None and not isinstance(o[k], bool):
            errs.append(f"bestpath: {k} is true or false")
    wi = o.get("what_if")
    if wi is not None and (not isinstance(wi, list) or any(w not in BP_WHAT_IF for w in wi)):
        errs.append(f"bestpath: what_if lists attributes from {', '.join(BP_WHAT_IF)}")
    paths = o.get("paths")
    if not isinstance(paths, list) or not 2 <= len(paths) <= 4:
        return errs + ["bestpath: paths is a list of 2-4 paths"]
    names, addrs = set(), set()
    for i, p in enumerate(paths):
        w = f"bestpath path {i + 1}"
        if not isinstance(p, dict):
            errs.append(f"{w}: must be a mapping")
            continue
        bad = [k for k in p if k not in BP_PATH_KEYS]
        if bad:
            errs.append(f"{w}: unknown key(s) {', '.join(map(str, bad))}")
        name = "" if p.get("name") is None else str(p["name"])
        if not name or len(name) > 12:
            errs.append(f"{w}: needs a name (12 characters at most)")
        elif name in names:
            errs.append(f"{w}: name '{name}' is used twice")
        names.add(name)
        if p.get("via") is not None and len(str(p["via"])) > 16:
            errs.append(f"{w}: via is over 16 characters")
        peer = p.get("peer", "ebgp")
        if peer not in BP_PEERS:
            errs.append(f"{w}: peer '{peer}' is not one of {', '.join(BP_PEERS)}")
        for k in ("weight", "local_pref", "med", "igp_cost", "cluster_list"):
            if p.get(k) is not None and not _int(p[k]):
                errs.append(f"{w}: {k} is a whole number 0-4294967295")
        if _int(p.get("weight")) and p["weight"] > 65535:
            errs.append(f"{w}: weight is 0-65535")
        if p.get("origin") is not None and p["origin"] not in BP_ORIGINS:
            errs.append(f"{w}: origin '{p['origin']}' is not one of {', '.join(BP_ORIGINS)}")
        if p.get("oldest") is not None and not isinstance(p["oldest"], bool):
            errs.append(f"{w}: oldest is true or false")
        n, _, aerr = as_path(p.get("as_path"))
        if aerr:
            errs.append(f"{w}: {aerr}")
        if peer == "ebgp" and not n and not aerr:
            errs.append(f"{w}: an eBGP path's AS_PATH starts with the neighbor's AS")
        for k in ("router_id", "peer_address"):
            if p.get(k) is not None and _ip(p[k]) is None:
                errs.append(f"{w}: {k} is an IPv4 address")
        if p.get("peer_address") is not None:
            if str(p["peer_address"]) in addrs:
                errs.append(f"{w}: peer_address {p['peer_address']} is used twice (one path per peer)")
            addrs.add(str(p["peer_address"]))
        if p.get("originator_id") is not None and _ip(p["originator_id"]) is None:
            errs.append(f"{w}: originator_id is an IPv4 address")
    if sum(1 for p in paths if isinstance(p, dict) and p.get("peer") == "local") > 1:
        errs.append("bestpath: at most one locally originated path")
    if sum(1 for p in paths if isinstance(p, dict) and p.get("oldest")) > 1:
        errs.append("bestpath: at most one path is the oldest")
    if not errs:
        win, rule = bestpath_winner(paths, bool(o.get("always_compare_med")), bool(o.get("compare_routerid")))
        if win is None:
            n = {"igp_cost": "7 (IGP cost)", "oldest": "9a (Oldest eBGP path)", "router_id": "9b (Router ID)", "peer_address": "9d (Peer address)"}.get(rule, rule)
            what = "mark the path selected first with oldest: true" if rule == "oldest" else f"give every path {rule}"
            errs.append(f"bestpath: the paths tie down to rule {n}; {what}")
    return errs


# ------------------------------------------------------------------------------------------ common
CHECKS = {"spf": spf_card_errors, "bestpath": bestpath_card_errors}


def engine_card_errors(sb: dict, reading: bool) -> list[str]:
    """One ```show card with `engine:`. `reading`: the card is in a reading lesson (the only place
    engine cards may go)."""
    title = sb.get("title") or "(untitled)"
    eng = sb.get("engine")
    if eng not in CHECKS:
        return [f"show '{title}': engine '{eng}' is not one of {', '.join(CHECKS)}"]
    errs = [] if reading else [f"show '{title}': engine cards (what-if) go in reading lessons only, not on a lab's workbook (ICD §6.1)"]
    return errs + [f"show '{title}': {e}" for e in CHECKS[eng](sb)]
