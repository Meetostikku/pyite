"""Levers for the viewer's Runs tab: the
settings a learner changes from a strip on top of the Runs tab, then runs a measured workload (measure.py).

A lab declares them in `views:`. Two forms:

  views:
    - conditions:                        # the TCP form (conditions.py): four netem sliders on WAN links
        links: [r1:eth2, r2:eth1]
        run: {node: client, cmd: "iperf3 -c 192.168.2.10 -t 8", label: "Run the upload (8 s)"}

    - runs:                              # the general form
        note: "Use these after Task 4: they rebuild r1's WAN queue."
        levers:
          - {id: delay, kind: netem, param: delay_ms, links: [r1:eth2], range: [0, 200], default: 20}
          - id: rate                     # a knob with a range: a number, checked against it
            label: Shaper rate
            node: r1
            range: [1, 10]
            step: 0.5
            unit: Mbit/s
            default: 3.8
            cmd: "tc qdisc replace dev eth2 root handle 1: tbf rate {v}mbit burst 3000 limit {limit}"
          - id: aqm                      # a knob with choices: one of the lab's own values
            label: Best-effort queue
            node: r1
            default: red
            choices:
              - {value: fifo, label: "Tail drop", cmd: "tc qdisc replace dev eth2 parent 10:3 handle 13: pfifo limit 100"}
              - {value: red, label: "RED + ECN", cmd: "tc qdisc replace dev eth2 parent 10:3 handle 13: red ..."}
          - {id: video, label: Video, range: [0, 6], unit: Mbit/s, default: 2}   # no cmd: a workload setting
        classes: [...]                   # what a run measures (measure.py)
        run: {...}                       # or one command, as conditions' run

Convergence runs (06-ospf, 07-isis; convergence.py) add two things:

          - id: fault                    # kind fault: what a run breaks, at a fixed offset; nothing on Apply
            kind: fault
            label: Failure
            default: silent
            choices:
              - {value: silent, label: "r1–r2 goes silent", fault: silent, link: "r2:eth1"}   # carrier stays up
              - {value: cut, label: "Pull r1–r2", fault: cut, link: "r2:eth1"}                # both ends lose carrier
              - {value: hang, label: "Freeze r2", fault: hang, node: r2}                       # docker pause
          - id: bfd                      # a knob whose commands are typed into each node's own CLI
            label: BFD
            role: bfd                    # optional, for the verdict: bfd, hello, spf, drain (its "on" choice drains), restart,
                                         # frr (fast reroute) or ldpsync (LDP-IGP synchronization, RFC 5443)
            default: "on"
            choices:
              - value: "on"
                cmd: {r2: ["configure terminal", "interface eth1", " ip ospf bfd", "end"], r1: [...]}

  A `cmd` that is a mapping of node to lines is typed into that node's CLI, as the workbook's `on:` blocks
  are (vtysh, sr_cli: `enter candidate … commit now`), one session per node for all levers together.

  A lever with `role: ldpsync` (#316) may leave its commands to the engine: it lists the routers in `nodes:`
  and has choices "on" and "off" with no `cmd`. Each choice then types FRR's own command on each of them
  (isisd and ospfd, FRR 10.4): `mpls ldp-sync` (or `no mpls ldp-sync`) under `router isis <instance>` for
  `protocol: isis` (the instance from the node's config file, or the lever's `instance:`), or under
  `router ospf` for `protocol: ospf`. FRR routers only: PYITE's SR Linux (7220 IXR-D2L) has no LDP, so no
  `ldp-synchronization` either (its CLI refuses both; checked on 25.10.1, Dec 8).

          - id: sync
            label: LDP–IGP sync on the core
            role: ldpsync
            nodes: [pe1, p1, p2, pe2]
            default: "on"
            choices: [{value: "on", label: "On"}, {value: "off", label: "Off"}]

  A knob's choice in a convergence run may add `before_fault: {seconds: N, cmd: {node: [lines]}}` (0.1–30 s): the
  run types those lines into each node's CLI N seconds before the fault, after the network has settled, and its
  event strip marks when they were sent. The choice's own `cmd` is the state before them: applied with the levers
  and typed again right after the repair, so the next run starts from it. For work that begins just before a
  change has taken effect (a drain started 2 s before the router freezes):

            choices:
              - value: late
                label: "Drained 2 s before the freeze"
                cmd: {core2: ["configure terminal", "router ospf", " no max-metric router-lsa administrative", "end"]}
                before_fault:
                  seconds: 2
                  cmd: {core2: ["configure terminal", "router ospf", " max-metric router-lsa administrative", "end"]}

Commands are the lab's own text with `{id}` placeholders (`{v}` is the lever's own value, `{seconds}` a
run's length). A value goes into a command only after it is checked: a number inside the lever's range
(written as plain digits), or one of the lever's declared choices (an identifier). So nothing a browser
sends ends up in a shell except digits and the lab's own words. Every apply runs every lever's commands
in the declared order (a later lever can build on what an earlier one rebuilt: a scheduler, then the
queue under one of its classes), and returns them so the strip can show them.

Reset applies each lever's `default` (the lab's own configuration: for QoS, the finished design) and puts
the topology's own netem line back on each netem link. Values set are kept in .run/levers/<lab>.json.
"""
from __future__ import annotations

import json
import math
import re

from . import conditions

FAULTS = ("cut", "silent", "hang")
ROLES = ("bfd", "hello", "spf", "drain", "restart", "frr", "ldpsync")   # what a lever means to a convergence run's verdict
# frr: fast reroute (TI-LFA) on or off; ldpsync: LDP-IGP synchronization (RFC 5443) on or off
ISIS_ROUTER = re.compile(r"^router isis (\S+)\s*$", re.M)
CLI_ERROR = re.compile(r"^% |Parsing error|^Error:|Error: ", re.M)   # vtysh and sr_cli say so in their output
ID = re.compile(r"[a-z][a-z0-9_]{0,31}")
VALUE = re.compile(r"[a-z0-9][a-z0-9_.-]{0,31}")          # a choice's value
IFACE = re.compile(r"[A-Za-z0-9._-]{1,15}")
PLACE = re.compile(r"\{([a-z][a-z0-9_]*)\}")
RESERVED = {"v", "seconds"}
# the TCP form's four sliders: (param, label, lo, hi, step, unit, tip)
NETEM = [("delay_ms", "Delay", 0, 200, 1, "ms", "Added one way on each WAN interface: the round trip grows by twice this"),
         ("jitter_ms", "Jitter", 0, 50, 1, "ms", "Each packet's delay varies by up to this much, so packets can arrive out of order"),
         ("loss_pct", "Loss", 0, 10, 0.5, "%", "The share of packets dropped at random on each interface"),
         ("rate_mbit", "Rate", 1, 100, 1, "Mbit/s", "The link's speed: the bottleneck")]


def _views(lab) -> list:
    return lab.data.get("views") or []


def raw(lab) -> dict | None:
    for v in _views(lab):
        if isinstance(v, dict) and "runs" in v:
            return v["runs"] or {}
    return None


def spec(lab) -> dict | None:
    """The lab's levers in one shape, from `runs:` or (the TCP form) `conditions:`; None if it has none."""
    r = raw(lab)
    if r is not None:
        levers = [dict(x) for x in r.get("levers") or [] if isinstance(x, dict)]
        for l in levers:
            l.setdefault("kind", "netem" if l.get("param") else "knob")
            l.setdefault("label", l.get("id", "?"))
            if l["kind"] == "netem" and "range" not in l and l.get("param") in conditions.LIMITS:
                l["range"] = list(conditions.LIMITS[l["param"]])
        out = {"form": "runs", "note": r.get("note"), "levers": levers, "classes": r.get("classes") or [],
               "run": r.get("run"), "seconds": r.get("seconds", 10), "measured_on": r.get("measured_on"),
               "workload": r.get("workload")}
        if r.get("workload") == "probes":   # probes.py: steps, probes, tiles, chart and verdict declared in data
            out.update({k: r.get(k) for k in ("steps", "probes", "tiles", "chart", "verdict", "setup", "restore", "captures")},
                       settle=r.get("settle", 0))
        if r.get("workload") == "shift":   # shift.py: the lab's shift played, the pager's log counted (steps..chart: refused)
            out.update({k: r.get(k) for k in ("play", "pager", "outage", "acted", "record", "verdict", "steps", "probes", "tiles", "chart")},
                       seconds=r.get("seconds", 900))
        if r.get("workload") == "method":   # method.py: logs, customers and drained state, read from records
            out.update({k: r.get(k) for k in ("logs", "customers", "drained", "tiles", "chart", "verdict", "prompt",
                                                 "steps", "probes")},
                       seconds=r.get("seconds", 900), settle=r.get("settle", 10))
        if r.get("workload") == "convergence":   # convergence.py: the Faults probe while a fault is in
            out.update(workload="convergence", protocol=r.get("protocol"), probe=r.get("probe"),
                       seconds=r.get("seconds", 45), settle=r.get("settle", 5), after_repair=r.get("after_repair", 0),
                       watch_routes=r.get("watch_routes") or [])
            for l in levers:
                if l.get("role") == "ldpsync" and l.get("nodes") is not None:
                    _ldpsync_fill(lab, l, r.get("protocol"))
        return out
    c = conditions.spec(lab)
    if c is None:
        return None
    links = [str(x) for x in c.get("links") or []]
    base = {}
    if links:
        node, _, ifc = links[0].partition(":")
        base = conditions.parse(conditions.original(lab, node, ifc) or "")
    levers = [{"id": p.removesuffix("_ms").removesuffix("_pct").removesuffix("_mbit"), "kind": "netem", "param": p,
               "label": lbl, "range": [lo, hi], "step": st, "unit": unit, "tip": tip, "links": links,
               "default": base.get(p) if base.get(p) is not None else (lo if p != "rate_mbit" else hi)}
              for p, lbl, lo, hi, st, unit, tip in NETEM]
    return {"form": "conditions", "note": None, "levers": levers, "classes": [], "run": c.get("run"), "seconds": None}


# ---------------------------------------------------------------- LDP-IGP synchronization (#316)
def isis_instance(lab, node: str) -> str | None:
    """The IS-IS instance name in an FRR node's config file (`router isis core`), or None."""
    try:
        text = (lab.cfg_dir / f"{node}.conf").read_text()
    except (AttributeError, OSError):
        return None
    m = ISIS_ROUTER.search(text)
    return m.group(1) if m else None


def ldpsync_lines(protocol: str, on: bool, instance: str | None = None) -> list[str]:
    """FRR's lines (isisd, ospfd 10.4) that turn LDP-IGP synchronization on or off for the whole IGP instance:
    every interface of it then waits for LDP (an interface's own `isis mpls ldp-sync` / `ip ospf mpls
    ldp-sync` can opt out). Pure."""
    router = f"router isis {instance}" if protocol == "isis" else "router ospf"
    return ["configure terminal", router, f" {'' if on else 'no '}mpls ldp-sync", "end"]


def _ldpsync_errors(lab, l: dict, protocol) -> list[str]:
    where = f"views: runs lever {l.get('id')!r}"
    nodes = l.get("nodes")
    errs = []
    if not isinstance(nodes, list) or not nodes or not all(isinstance(n, str) for n in nodes):
        return [f"{where}: nodes must be a list of the routers to set"]
    if protocol not in ("isis", "ospf"):
        errs.append(f"{where}: role ldpsync types FRR's commands for protocol isis or ospf only")
    for n in nodes:
        from . import core
        kind = core.family((lab.nodes.get(n) or {}).get("kind"))
        if kind == "srl":
            errs.append(f"{where}: {n} is SR Linux: PYITE's SR Linux (7220 IXR-D2L) has no LDP, so role ldpsync "
                        "cannot set it (FRR routers only)")
        elif kind != "frr":
            errs.append(f"{where}: nodes names {n!r}, which is no FRR router in the topology")
        elif protocol == "isis" and not (l.get("instance") or isis_instance(lab, n)):
            errs.append(f"{where}: no `router isis <name>` in {n}'s config file: give the lever instance: <name>")
    ch = l.get("choices")
    vals = sorted(c.get("value") for c in ch if isinstance(c, dict)) if isinstance(ch, list) else []
    if vals != ["off", "on"]:
        errs.append(f"{where}: role ldpsync with nodes needs exactly the choices \"on\" and \"off\"")
    if not l.get("_auto") and (l.get("cmd") is not None or any(isinstance(c, dict) and c.get("cmd") is not None for c in ch or [])):
        errs.append(f"{where}: role ldpsync with nodes types its own commands: leave cmd out")
    if l.get("instance") is not None and not (isinstance(l["instance"], str) and re.fullmatch(r"[A-Za-z0-9_.-]{1,32}", l["instance"])):
        errs.append(f"{where}: instance must be an IS-IS instance name")
    return errs


def _ldpsync_fill(lab, l: dict, protocol):
    """The engine's own commands on a role-ldpsync lever with nodes (each choice's cmd: node -> lines). A lever
    that validate refuses is left as it is."""
    if _ldpsync_errors(lab, l, protocol):
        return
    l["choices"] = [dict(c) for c in l["choices"]]
    l["_auto"] = True
    for c in l["choices"]:
        on = c["value"] == "on"
        c["cmd"] = {n: ldpsync_lines(protocol, on, l.get("instance") or isis_instance(lab, n)) for n in l["nodes"]}


# ---------------------------------------------------------------- checking a declaration (labctl validate)
def _num(x) -> bool:
    return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)


def _lines(cmd) -> list[str]:
    if cmd is None:
        return []
    return [cmd] if isinstance(cmd, str) else [str(x) for x in cmd]


def _all_lines(cmd) -> list[str]:
    """Every line of a command: a line, a list of lines, or a mapping of node to either."""
    if isinstance(cmd, dict):
        return [str(t) for v in cmd.values() for t in ([v] if isinstance(v, str) else v or [])]
    return _lines(cmd)


def validate(lab) -> list[str]:
    r = raw(lab)
    if r is None and conditions.spec(lab) is None:
        return []
    from . import core
    if hasattr(lab, "data") and core.is_troubleshooting(lab):
        return ["views: troubleshooting labs get no levers or runs (the verdict would name the fault)"]
    if r is None:
        return []   # conditions.validate checks the TCP form
    errs, ids = [], []
    s = spec(lab)
    for l in s["levers"]:
        lid = l.get("id")
        where = f"views: runs lever {lid!r}"
        if not isinstance(lid, str) or not ID.fullmatch(lid) or lid in RESERVED:
            errs.append(f"{where}: id must be lowercase letters, digits and _ (not v or seconds)")
            continue
        if lid in ids:
            errs.append(f"{where}: id used twice")
        ids.append(lid)
        if l["kind"] == "netem":
            if l.get("param") not in conditions.LIMITS:
                errs.append(f"{where}: param must be one of {', '.join(conditions.LIMITS)}")
                continue
            lo, hi = conditions.LIMITS[l["param"]]
            rg = l.get("range")
            if not (isinstance(rg, list) and len(rg) == 2 and all(map(_num, rg)) and lo <= rg[0] < rg[1] <= hi):
                errs.append(f"{where}: range must be [low, high] inside {lo}..{hi}")
            for ln in l.get("links") or []:
                node, _, ifc = str(ln).partition(":")
                if node not in lab.nodes or not IFACE.fullmatch(ifc or "-!"):
                    errs.append(f"{where}: link {ln!r} is not node:interface of a node in the topology")
                elif not conditions.original(lab, node, ifc):
                    errs.append(f"{where}: link {ln!r} has no 'tc qdisc ... dev {ifc} root netem' line in {node}'s exec")
            if not l.get("links"):
                errs.append(f"{where}: netem needs links: [node:interface, ...]")
        elif l["kind"] == "knob":
            if "choices" in l:
                ch = l["choices"]
                vals = [c.get("value") for c in ch] if isinstance(ch, list) and all(isinstance(c, dict) for c in ch) else None
                if not vals or any(not isinstance(v, str) or not VALUE.fullmatch(v) for v in vals) or len(set(vals)) != len(vals):
                    errs.append(f"{where}: choices need distinct values (lowercase letters, digits, _ . -)")
                elif l.get("default") not in vals:
                    errs.append(f"{where}: default must be one of {', '.join(vals)}")
                if "range" in l:
                    errs.append(f"{where}: a lever has a range or choices, not both")
            else:
                rg = l.get("range")
                if not (isinstance(rg, list) and len(rg) == 2 and all(map(_num, rg)) and rg[0] < rg[1]):
                    errs.append(f"{where}: needs range: [low, high] or choices")
                elif not _num(l.get("default")) or not rg[0] <= l["default"] <= rg[1]:
                    errs.append(f"{where}: default must be a number inside its range")
                if "step" in l and (not _num(l["step"]) or l["step"] <= 0):
                    errs.append(f"{where}: step must be a positive number")
            for c in l.get("choices") or []:
                if isinstance(c, dict) and "before_fault" in c:
                    errs += _before_fault_errors(lab, s, c, f"{where}: choice {c.get('value')!r}")
            cmds = [l.get("cmd")] + [c.get("cmd") for c in l.get("choices") or [] if isinstance(c, dict)]
            has_sh = any(_lines(c) for c in cmds if not isinstance(c, dict))
            if has_sh and l.get("node") not in lab.nodes:
                errs.append(f"{where}: commands need node (a node in the topology)")
            for c in cmds:
                if isinstance(c, dict):
                    for n, lines in c.items():
                        if n not in lab.nodes or lab.nodes[n].get("kind") == "host":
                            errs.append(f"{where}: CLI commands name {n!r}, which is no router or switch in the topology")
                        if not (isinstance(lines, str) or isinstance(lines, list) and all(isinstance(x, str) for x in lines)):
                            errs.append(f"{where}: CLI commands for {n!r} must be a line or a list of lines")
        elif l["kind"] == "fault":
            ch = l.get("choices")
            if not isinstance(ch, list) or not ch or not all(isinstance(c, dict) for c in ch):
                errs.append(f"{where}: a fault lever needs choices")
                continue
            vals = [c.get("value") for c in ch]
            if any(not isinstance(v, str) or not VALUE.fullmatch(v) for v in vals) or len(set(vals)) != len(vals):
                errs.append(f"{where}: choices need distinct values (lowercase letters, digits, _ . -)")
            elif l.get("default") not in vals:
                errs.append(f"{where}: default must be one of {', '.join(vals)}")
            links = {f"{x.a}:{x.a_if}" for x in getattr(lab, "links", [])} | {f"{x.b}:{x.b_if}" for x in getattr(lab, "links", [])}
            for c in ch:
                kind = c.get("fault")
                if kind not in FAULTS:
                    errs.append(f"{where}: choice {c.get('value')!r}: fault must be one of {', '.join(FAULTS)}")
                elif kind == "hang":
                    if c.get("node") not in lab.nodes:
                        errs.append(f"{where}: choice {c.get('value')!r}: hang needs node (a node in the topology)")
                elif c.get("link") not in links:
                    errs.append(f"{where}: choice {c.get('value')!r}: {kind} needs link: node:interface of a link in the topology")
                if "cmd" in c:
                    errs.append(f"{where}: a fault lever runs no commands")
        else:
            errs.append(f"{where}: kind must be netem, knob or fault")
        if "role" in l and l["role"] not in ROLES:
            errs.append(f"{where}: role must be one of {', '.join(ROLES)}")
        if l.get("role") == "ldpsync" and l.get("nodes") is not None:
            errs += _ldpsync_errors(lab, l, s.get("protocol"))
        elif l.get("nodes") is not None:
            errs.append(f"{where}: nodes is for role ldpsync (the engine types its commands)")
        w = l.get("when")
        if w is not None and not (isinstance(w, dict) and all(isinstance(v, list) for v in w.values())):
            errs.append(f"{where}: when must map a lever id to a list of its values")
    known = set(ids) | RESERVED
    for l in s["levers"]:
        for c in [l] + [c for c in l.get("choices") or [] if isinstance(c, dict)]:
            cmd = c.get("cmd")
            if cmd is not None and not (isinstance(cmd, (str, dict)) or isinstance(cmd, list) and all(isinstance(x, str) for x in cmd)):
                errs.append(f"views: runs lever {l.get('id')!r}: cmd must be a line or a list of lines (quote lines with ': ' in YAML)")
        texts = _all_lines(l.get("cmd")) + [t for c in l.get("choices") or [] if isinstance(c, dict) for t in _all_lines(c.get("cmd"))]
        for t in texts:
            for name in PLACE.findall(t):
                if name not in known:
                    errs.append(f"views: runs lever {l.get('id')!r}: command uses {{{name}}}, which is no lever")
        for k in (l.get("when") or {}) if isinstance(l.get("when"), dict) else {}:
            if k not in ids:
                errs.append(f"views: runs lever {l.get('id')!r}: when names {k!r}, which is no lever")
    from . import measure
    errs += measure.validate(lab, s, known)
    return errs


def _before_fault_errors(lab, s: dict, c: dict, where: str) -> list[str]:
    bf = c["before_fault"]
    if s.get("workload") != "convergence":
        return [f"{where}: before_fault is for convergence runs (workload: convergence)"]
    if not isinstance(bf, dict) or set(bf) - {"seconds", "cmd"}:
        return [f"{where}: before_fault must be {{seconds: N, cmd: {{node: [lines]}}}}"]
    errs = []
    n = bf.get("seconds")
    if not (_num(n) and 0.1 <= n <= BEFORE_FAULT_MAX):
        errs.append(f"{where}: before_fault seconds must be a number from 0.1 to {BEFORE_FAULT_MAX}")
    cmd = bf.get("cmd")
    if not isinstance(cmd, dict) or not cmd:
        return errs + [f"{where}: before_fault cmd must map a router to the lines typed into its CLI"]
    for node, lines in cmd.items():
        if node not in lab.nodes or lab.nodes[node].get("kind") == "host":
            errs.append(f"{where}: before_fault names {node!r}, which is no router or switch in the topology")
        if not (isinstance(lines, str) or isinstance(lines, list) and lines and all(isinstance(x, str) for x in lines)):
            errs.append(f"{where}: before_fault lines for {node!r} must be a line or a list of lines")
    return errs


BEFORE_FAULT_MAX = 30


def before_fault(s: dict, values: dict) -> list[dict]:
    """The chosen choices' `before_fault` blocks, longest lead first: {seconds, label, blocks: [(node, lines)]},
    and `restore`: (node, lines) of the same choices' own cmd, typed after the repair."""
    out = []
    for l in s["levers"]:
        if l["kind"] != "knob" or not l.get("choices"):
            continue
        c = next((c for c in l["choices"] if c["value"] == values.get(l["id"])), None)
        bf = (c or {}).get("before_fault")
        if not bf:
            continue
        own = c.get("cmd") if isinstance(c.get("cmd"), dict) else {}
        lines = lambda m: [(n, [render(t, values, values[l["id"]]) for t in ([v] if isinstance(v, str) else v)]) for n, v in m.items()]
        out.append({"seconds": float(bf["seconds"]), "label": c.get("label", c["value"]), "lever": l.get("label", l["id"]),
                    "blocks": lines(bf["cmd"]), "restore": lines(own)})
    return sorted(out, key=lambda b: -b["seconds"])


# ---------------------------------------------------------------- checking a value (each request)
def check(lever: dict, value):
    """The value, if this lever allows it; ValueError otherwise. Numbers come back as floats, rounded."""
    if lever.get("choices"):
        allowed = [c["value"] for c in lever["choices"]]
        if not isinstance(value, str) or value not in allowed:
            raise ValueError(f"{lever['id']} must be one of {', '.join(allowed)}")
        return value
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{lever['id']} must be a number")
    x = float(value)
    lo, hi = lever["range"]
    if not math.isfinite(x) or not lo <= x <= hi:
        raise ValueError(f"{lever['id']} must be between {lo:g} and {hi:g}")
    return round(x, 4)


def text(v) -> str:
    """How a checked value is written into a command: digits (no exponent) or a declared choice."""
    if isinstance(v, str):
        return v
    s = f"{v:.4f}".rstrip("0").rstrip(".")
    return s or "0"


def render(template: str, values: dict, own=None) -> str:
    """The lab's command with `{id}` filled from checked values. Unknown names are left alone."""
    def sub(m):
        k = m.group(1)
        if k == "v" and own is not None:
            return text(own)
        return text(values[k]) if k in values else m.group(0)
    return PLACE.sub(sub, template)


def defaults(s: dict) -> dict:
    return {l["id"]: l.get("default") for l in s["levers"]}


def _state_file(lab):
    from . import core
    return core.RUN_DIR / "levers" / f"{lab.id}.json"


def saved(lab) -> dict:
    try:
        return json.loads(_state_file(lab).read_text())
    except (OSError, ValueError):
        return {}


def _save(lab, values: dict):
    try:
        f = _state_file(lab)
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps(values))
    except OSError:
        pass


def resolve(s: dict, want: dict, base: dict) -> dict:
    """Every lever's value: the request's (checked), else `base`'s (checked), else the default."""
    by = {l["id"]: l for l in s["levers"]}
    for k in want:
        if k not in by:
            raise ValueError(f"no lever {k!r} in this lab")
    out = {}
    for lid, l in by.items():
        if lid in want:
            out[lid] = check(l, want[lid])
        else:
            try:
                out[lid] = check(l, base[lid]) if lid in base else check(l, l.get("default"))
            except ValueError:
                out[lid] = l.get("default")
    return out


def commands(lab, s: dict, values: dict) -> list[tuple[str, str]]:
    """(node, command) for every lever, in order: the netem line per link, then each knob's lines."""
    out, netem = [], {}
    for l in s["levers"]:
        if l["kind"] == "netem":
            for ln in l.get("links") or []:
                netem.setdefault(str(ln), {})[l["param"]] = values[l["id"]]
    for ln, want in netem.items():
        node, _, ifc = ln.partition(":")
        base = conditions.parse(conditions.original(lab, node, ifc) or "")
        merged = {k: base.get(k) for k in conditions.LIMITS}
        merged.update(want)
        out.append((node, conditions.command(ifc, {k: v for k, v in merged.items() if v is not None}, base.get("limit"))))
    for l in s["levers"]:
        if l["kind"] != "knob":
            continue
        lines = _lines(l.get("cmd")) if not isinstance(l.get("cmd"), dict) else []
        if l.get("choices"):
            ch = next(c for c in l["choices"] if c["value"] == values[l["id"]])
            lines = (_lines(ch.get("cmd")) if not isinstance(ch.get("cmd"), dict) else []) + lines
        for t in lines:
            out.append((l["node"], render(t, values, values[l["id"]])))
    return out


def cli_blocks(lab, s: dict, values: dict) -> list[tuple[str, list[str]]]:
    """(node, lines) to type into each node's own CLI: every knob's mapping commands for its value, in the
    levers' order, one block per node (one vtysh or sr_cli session for all of them)."""
    blocks: dict[str, list[str]] = {}
    for l in s["levers"]:
        if l["kind"] != "knob":
            continue
        maps = []
        if l.get("choices"):
            ch = next(c for c in l["choices"] if c["value"] == values[l["id"]])
            if isinstance(ch.get("cmd"), dict):
                maps.append(ch["cmd"])
        if isinstance(l.get("cmd"), dict):
            maps.append(l["cmd"])
        for m in maps:
            for node, lines in m.items():
                blocks.setdefault(node, []).extend(render(t, values, values[l["id"]]) for t in ([lines] if isinstance(lines, str) else lines))
    return list(blocks.items())


def fault_of(s: dict, values: dict) -> dict | None:
    """The fault a convergence run puts in: the chosen choice of the (first) fault lever."""
    for l in s["levers"]:
        if l["kind"] == "fault":
            c = next((c for c in l["choices"] if c["value"] == values.get(l["id"])), None)
            if c:
                return {"value": c["value"], "label": c.get("label", c["value"]), "fault": c["fault"],
                        "link": c.get("link"), "node": c.get("node")}
    return None


def public(lab, s: dict, values: dict) -> list[dict]:
    keep = ("id", "kind", "label", "unit", "tip", "range", "step", "default", "when", "node", "links", "param", "role")
    out = []
    for l in s["levers"]:
        d = {k: l[k] for k in keep if k in l}
        if l.get("choices"):
            d["choices"] = [{"value": c["value"], "label": c.get("label", c["value"])} for c in l["choices"]]
        d["value"] = values.get(l["id"])
        out.append(d)
    return out


def current(lab) -> dict:
    """The levers with their values now: netem read live from tc, the rest as last set (or defaults)."""
    from . import core
    s = spec(lab)
    if s is None:
        raise core.LabError("this lab has no levers")
    values = resolve(s, {}, saved(lab))
    live = {}
    if core.topo_up(lab):
        for l in s["levers"]:
            if l["kind"] == "netem" and l.get("links"):
                ln = str(l["links"][0])
                if ln not in live:
                    node, _, ifc = ln.partition(":")
                    live[ln] = conditions.parse(core.run(lab, node, f"tc qdisc show dev {ifc} root", via="sh").stdout)
                v = live[ln].get(l["param"])
                if v is not None:
                    try:
                        values[l["id"]] = check(l, v)
                    except ValueError:
                        pass
    return {"levers": public(lab, s, values), "note": s.get("note"), "form": s["form"],
            "run": s.get("run"), "measures": bool(s.get("classes")) or s.get("workload") in ("convergence", "probes", "shift", "method"),
            "live": bool(s.get("workload") == "probes" and _live(s)),
            "workload": s.get("workload"), "seconds": s.get("seconds") if s.get("workload") != "method" else None,
            **({"prompt": s.get("prompt")} if s.get("workload") == "method" else {})}


def _live(s: dict) -> bool:
    from . import probes
    return bool(probes.live_probes(s))


def apply(lab, want: dict, reset: bool = False) -> dict:
    """Check every value, then run every lever's commands; the commands run are returned to be shown."""
    from . import core
    s = spec(lab)
    if s is None:
        raise core.LabError("this lab has no levers")
    if core.is_troubleshooting(lab):
        raise core.LabError("troubleshooting labs have no levers")
    if not isinstance(want, dict):
        raise ValueError("values must be an object")
    values = resolve(s, {} if reset else want, {} if reset else saved(lab))
    cmds = commands(lab, s, values)
    if reset:   # the topology's own netem line, exactly
        orig = {}
        for l in s["levers"]:
            for ln in l.get("links") or [] if l["kind"] == "netem" else []:
                node, _, ifc = str(ln).partition(":")
                orig[(node, ifc)] = conditions.original(lab, node, ifc)
        cmds = [(n, c) for n, c in cmds if not c.startswith("tc qdisc replace dev ") or " root netem " not in c] + \
               [(n, line) for (n, _), line in orig.items() if line]
    shown = []
    if reset and any(l["kind"] == "fault" for l in s["levers"]):   # a run's fault left in: repair it first
        from . import faults
        for fid in faults.restore_all(lab):
            shown.append(f"# repaired {fid}")
    for node, cmd in cmds:
        r = core.run(lab, node, cmd, via="sh")
        shown.append(f"{node}# {cmd}")
        if r.returncode:
            raise core.LabError(f"{node}: {cmd}: {(r.stderr or r.stdout).strip()[:300]}")
    for node, lines in cli_blocks(lab, s, values):
        r = core.run_lines(lab, node, lines)
        shown += [f"{node}# {t}" for t in lines]
        out = (r.stdout or "") + (r.stderr or "")
        m = CLI_ERROR.search(out)
        if r.returncode or m:
            bad = next((ln for ln in out.splitlines() if CLI_ERROR.search(ln)), out.strip()[-300:])
            raise core.LabError(f"{node}: {bad.strip()[:300]}")
    _save(lab, values)
    return {"commands": shown, "values": values, **current(lab)}
