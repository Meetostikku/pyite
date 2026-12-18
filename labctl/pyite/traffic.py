"""Crafted traffic in a running lab (docs/adr/0015-crafted-traffic.md).

A flow in lab.yaml with `traffic.generator` is sent by `pyite-traffic` (tgen.py, copied into the
host) on its `from` node and counted by a sink on its `to` node. Started with the lab; managed with
`labctl traffic <lab> start|stop|status`.
"""
from __future__ import annotations

import ipaddress
import json
from pathlib import Path

from . import core, tgen

BIN = "/usr/local/bin/pyite-traffic"


def generated(lab: core.Lab) -> list[dict]:
    """The lab's crafted flows, each as the sender's config entry plus its from/to nodes."""
    out = []
    for i, f in enumerate(lab.data.get("flows") or []):
        t = f.get("traffic") or {}
        g = t.get("generator")
        if not isinstance(g, dict):
            continue
        e = {"id": f["id"], "tag": tgen.tag(f["id"]), "src": f["from"]["ip"], "dst": f["to"]["ip"],
             "proto": t.get("proto", "udp"), "port": int(t.get("port") or 0),
             "sport": int(g.get("sport") or 40000 + i), "size": int(g.get("size") or 64)}
        if g.get("schedule"):
            e["schedule"], e["period"] = g["schedule"], g.get("period") or 0
        else:
            e["pps"] = g.get("pps", 1)
        out.append({"cfg": e, "from": f["from"].get("node"), "to": (f.get("to") or {}).get("node")})
    return out


def validate(lab: core.Lab) -> list[str]:
    errs = []
    per_host: dict = {}
    for i, f in enumerate(lab.data.get("flows") or []):
        t = f.get("traffic") or {}
        g = t.get("generator")
        if g is None:
            continue
        where = f"flow {f.get('id', i)}: traffic.generator"
        if not isinstance(g, dict):
            errs.append(f"{where} must be a mapping")
            continue
        proto = t.get("proto", "udp")
        if proto not in tgen.PROTOS:
            errs.append(f"{where}: proto must be one of {', '.join(tgen.PROTOS)}")
        if proto != "icmp" and not (0 < int(t.get("port") or 0) < 65536):
            errs.append(f"{where}: traffic.port is needed for {proto}")
        node = (f.get("from") or {}).get("node")
        if node not in lab.nodes or lab.nodes[node]["kind"] != "host":
            errs.append(f"{where}: from.node must be a host of this lab")
        try:
            a = ipaddress.ip_address((f.get("from") or {}).get("ip", ""))
            b = ipaddress.ip_address((f.get("to") or {}).get("ip", ""))
            if a.version != b.version:
                errs.append(f"{where}: from.ip and to.ip are different address families")
        except ValueError:
            errs.append(f"{where}: from.ip and to.ip must be IP addresses")
        size = int(g.get("size") or 64)
        if not tgen.MIN_SIZE <= size <= tgen.MAX_SIZE:
            errs.append(f"{where}: size must be {tgen.MIN_SIZE} to {tgen.MAX_SIZE} bytes")
        rates = [v for _, v in g["schedule"]] if g.get("schedule") else [g.get("pps", 1)]
        peak = max(float(r) for r in rates)
        if peak > tgen.MAX_FLOW_PPS or peak < 0:
            errs.append(f"{where}: at most {tgen.MAX_FLOW_PPS} packets per second per flow")
        per_host[node] = per_host.get(node, 0) + peak
    for node, pps in per_host.items():
        if pps > tgen.MAX_HOST_PPS:
            errs.append(f"crafted flows from {node} add up to {pps:g} pps; at most {tgen.MAX_HOST_PPS} per host")
    return errs


def _exec(lab: core.Lab, node: str, cmd: str, input: str | None = None):
    return core.sh(["docker", "exec", "-i", lab.container(node), "sh", "-c", cmd], timeout=30, input=input)


def _install(lab: core.Lab, node: str):
    src = Path(tgen.__file__).read_text()
    _exec(lab, node, f"mkdir -p {tgen.STATE} && cat > {BIN} && chmod +x {BIN}", input=src)


def stop(lab: core.Lab, nodes: set | None = None):
    for node in nodes or {n for n, s in lab.nodes.items() if s["kind"] == "host"}:
        _exec(lab, node, f"pkill -f '{BIN} (send|sink)'; nft delete table inet pyite_tgen 2>/dev/null; true")


def start(lab: core.Lab) -> dict:
    """(Re)start every crafted flow's sender and sink. Returns {node: "send n, sink m"}."""
    flows = generated(lab)
    if not flows:
        return {}
    senders: dict = {}
    sinks: dict = {}
    for f in flows:
        senders.setdefault(f["from"], []).append(f["cfg"])
        if f["to"] in lab.nodes and lab.nodes[f["to"]]["kind"] == "host":
            sinks.setdefault(f["to"], []).append(f["cfg"])
    nodes = set(senders) | set(sinks)
    stop(lab, nodes)
    out = {}
    for node in sorted(nodes):
        _install(lab, node)
        cmds = []
        for role, cfgs in (("send", senders.get(node)), ("sink", sinks.get(node))):
            if not cfgs:
                continue
            path = f"{tgen.STATE}/{role}-config.json"
            _exec(lab, node, f"cat > {path}", input=json.dumps({"flows": cfgs}))
            cmds.append(f"setsid nohup python3 {BIN} {role} {path} > {tgen.STATE}/{role}.log 2>&1 < /dev/null &")
        tcp = [c for c in sinks.get(node, []) if c["proto"] == "tcp"]
        if tcp:   # the receiver's kernel would answer crafted TCP with resets: drop those, only those
            rules = "; ".join(f"add rule inet pyite_tgen out tcp sport {c['port']} tcp dport {c['sport']} "
                              f"tcp flags rst drop" for c in tcp)
            cmds.insert(0, "nft -f - <<'EOF'\nadd table inet pyite_tgen\n"
                        "add chain inet pyite_tgen out { type filter hook output priority 0; }\n"
                        + rules.replace("; ", "\n") + "\nEOF")
        r = _exec(lab, node, "\n".join(cmds))
        out[node] = ", ".join(f"{role} {len(c)}" for role, c in (("send", senders.get(node)), ("sink", sinks.get(node))) if c) \
            + (f" (error: {r.stderr.strip()})" if r.returncode else "")
    return out


def status(lab: core.Lab) -> dict:
    """{flow id: {from, to, sent..., received...}} from the hosts' state files."""
    out = {}
    for f in generated(lab):
        st = {"from": f["from"], "to": f["to"], "pps": f["cfg"].get("pps"), "send": None, "recv": None}
        for role, node in (("send", f["from"]), ("recv", f["to"])):
            if node not in lab.nodes:
                continue
            r = _exec(lab, node, f"cat {tgen.STATE}/{role}.json 2>/dev/null")
            try:
                st[role] = json.loads(r.stdout)["flows"].get(f["cfg"]["id"])
            except (ValueError, KeyError, AttributeError):
                pass
        out[f["cfg"]["id"]] = st
    return out
