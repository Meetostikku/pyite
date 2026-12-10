"""Network conditions for the viewer's Performance view (user, 2026-12-06): delay, jitter, loss and rate on a
lab's WAN link, changed from sliders, so a learner can watch what each does to a TCP connection.

Only labs that declare it get the panel (labs whose task is to set netem by hand keep the CLI work):

  views:
    - conditions:
        links: [r1:eth2, r2:eth1]          # node:interface, each with a netem root qdisc in the topology
        run: {node: client, cmd: "iperf3 -c 192.168.2.10 -t 5", label: "Run upload 5 s"}

Every change is a netem line built from checked numbers, and the command is returned so the panel can
show it. Reset re-runs the topology's own netem line for each interface.
"""
from __future__ import annotations

import re

LIMITS = {"delay_ms": (0, 1000), "jitter_ms": (0, 500), "loss_pct": (0, 50), "rate_mbit": (0.1, 10000)}
NETEM = re.compile(r"\bnetem\b(.*)")


def spec(lab) -> dict | None:
    for v in lab.data.get("views") or []:
        if isinstance(v, dict) and "conditions" in v:
            return v["conditions"] or {}
    return None


def validate(lab) -> list[str]:
    s = spec(lab)
    if s is None:
        return []
    errs = []
    links = s.get("links") or []
    if not links:
        errs.append("views: conditions needs links: [node:interface, ...]")
    for l in links:
        node, _, ifc = str(l).partition(":")
        if node not in lab.nodes or not ifc:
            errs.append(f"views: conditions link {l!r} is not node:interface of a node in the topology")
        elif not original(lab, node, ifc):
            errs.append(f"views: conditions link {l!r} has no 'tc qdisc ... dev {ifc} root netem' line in {node}'s exec")
    run = s.get("run")
    if run is not None and (not isinstance(run, dict) or run.get("node") not in lab.nodes or not run.get("cmd")):
        errs.append("views: conditions run needs node (in the topology) and cmd")
    return errs


def original(lab, node: str, ifc: str) -> str | None:
    """The topology's own netem line for this interface (what Reset restores)."""
    for line in (lab.nodes.get(node) or {}).get("exec") or []:
        if f"dev {ifc} root netem" in line:
            return line
    return None


def parse(text: str) -> dict:
    """netem's settings from `tc qdisc show` (or a tc command line): delay, jitter, loss, rate, limit."""
    m = NETEM.search(text or "")
    out = {"delay_ms": 0.0, "jitter_ms": 0.0, "loss_pct": 0.0, "rate_mbit": None, "limit": None}
    if not m:
        return out
    t = m.group(1)

    def ms(v, unit):
        return float(v) * {"us": 0.001, "ms": 1, "s": 1000}.get(unit or "ms", 1)

    d = re.search(r"\bdelay\s+([\d.]+)(us|ms|s)?(?:\s+([\d.]+)(us|ms|s)?)?", t)
    if d:
        out["delay_ms"] = ms(d.group(1), d.group(2))
        if d.group(3):
            out["jitter_ms"] = ms(d.group(3), d.group(4))
    lo = re.search(r"\bloss\s+(?:random\s+)?([\d.]+)%", t)
    if lo:
        out["loss_pct"] = float(lo.group(1))
    r = re.search(r"\brate\s+([\d.]+)\s*([KMG]?)bit", t, re.I)
    if r:
        out["rate_mbit"] = float(r.group(1)) * {"": 1e-6, "K": 1e-3, "M": 1, "G": 1000}[r.group(2).upper()]
    li = re.search(r"\blimit\s+(\d+)", t)
    if li:
        out["limit"] = int(li.group(1))
    return out


def command(ifc: str, want: dict, limit: int | None) -> str:
    """The netem line for these settings, from checked numbers only."""
    v = {}
    for k, (lo, hi) in LIMITS.items():
        x = want.get(k)
        if x is None:
            continue
        x = float(x)
        if not lo <= x <= hi:
            raise ValueError(f"{k} must be between {lo} and {hi}")
        v[k] = round(x, 3)
    if not re.fullmatch(r"[A-Za-z0-9._-]+", ifc):
        raise ValueError("bad interface name")
    parts = [f"tc qdisc replace dev {ifc} root netem", f"delay {v.get('delay_ms', 0):g}ms"]
    if v.get("jitter_ms"):
        parts[-1] += f" {v['jitter_ms']:g}ms"
    if v.get("loss_pct"):
        parts.append(f"loss {v['loss_pct']:g}%")
    # netem's replace keeps an option it isn't sent (reorder, corrupt, rate: measured on Linux 6.8), so a
    # reorder a learner set by hand, or a rate cleared in the panel, would stay on (#550): send them as 0
    parts.append(f"rate {v['rate_mbit']:g}mbit" if v.get("rate_mbit") else "rate 0mbit")
    parts.append("reorder 0% corrupt 0% duplicate 0%")
    parts.append(f"limit {int(limit or 1000)}")
    return " ".join(parts)


def _links(lab):
    return [tuple(str(l).split(":", 1)) for l in (spec(lab) or {}).get("links") or []]


def current(lab) -> dict:
    from . import core
    out = []
    for node, ifc in _links(lab):
        r = core.run(lab, node, f"tc qdisc show dev {ifc} root", via="sh")
        out.append({"link": f"{node}:{ifc}", **parse(r.stdout), "original": parse(original(lab, node, ifc) or "")})
    return {"links": out, "run": (spec(lab) or {}).get("run")}


def apply(lab, want: dict) -> dict:
    """Set the same conditions on every declared interface (both directions of the WAN)."""
    from . import core
    if spec(lab) is None:
        raise core.LabError("this lab has no network conditions panel")
    cmds = []
    for node, ifc in _links(lab):
        limit = parse(original(lab, node, ifc) or "").get("limit")
        cmd = command(ifc, want, limit)
        r = core.run(lab, node, cmd, via="sh")
        if r.returncode:
            raise core.LabError(f"{node}: {cmd}: {(r.stderr or r.stdout).strip()}")
        cmds.append(f"{node}# {cmd}")
    return {"commands": cmds, **current(lab)}


def reset(lab) -> dict:
    from . import core
    cmds = []
    for node, ifc in _links(lab):
        line = original(lab, node, ifc)
        if line:
            core.run(lab, node, line, via="sh")
            cmds.append(f"{node}# {line}")
    return {"commands": cmds, **current(lab)}
