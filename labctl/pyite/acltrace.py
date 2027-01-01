"""ACL hits on the route path (ROADMAP §3, next layers): one probe, and the nftables rule each node on its way
matched. On demand only, and nothing stays in the ruleset (the user's choice, Dec 31: no `counter` added to a
lab's rules).

The probe follows the route path (fibpath.py) between the two nodes the learner picked. Every Linux node on it
gets the Cloud path tab's own trace table for a moment (tabs/cloud_path.py: a prerouting chain at priority -350
that sets `meta nftrace set 1` on this flow's first packet and on its reply's, and `nft monitor trace` in the
background); the source sends ONE probe (a ping, one TCP SYN, or one UDP datagram); each node's trace is read and
its trace table deleted at once, on errors too. A node without nftables, or with no ruleset, is simply not
traced. What a node's trace shows: each rule the packet met that decided something (accept, drop, reject, jump),
and a chain's policy when no rule did, for the request and for the reply.

  hits(text, dst)  -> [{dir: request|reply, table, chain, rule, comment, verdict}]   from one node's trace
  probe(lab, src, dst, proto, port) -> {from, dst, proto, port, sent, nodes: {node: {hits, dropped}}, skipped}
"""
from __future__ import annotations

import secrets
import threading

from . import fibpath
from .tabs import cloud_path as cp

PROTOS = ("icmp", "tcp", "udp")
_locks: dict[str, threading.Lock] = {}


class AclError(Exception):
    pass


def hits(text: str, dst: str) -> list[dict]:
    """The decisions in one node's `nft monitor trace`: each rule with a verdict other than continue, and each
    chain policy, outside PYITE's own trace table. dir: request when the pass's packet went to dst."""
    out = []
    for evs in cp.passes(cp.parse_trace(text)):
        pre = cp.entry(evs)["pre"]
        d = "request" if pre.get("daddr") == cp.norm(dst) else "reply"
        for e in evs:
            if e["table"].startswith(cp.TRACE) or e["ev"] not in ("rule", "policy"):
                continue
            v = e.get("verdict", "")
            if e["ev"] == "rule" and (not v or v == "continue"):
                continue
            out.append({"dir": d, "table": e["table"], "chain": e["chain"], "rule": e.get("rule", "") if e["ev"] == "rule" else "policy",
                        "comment": e.get("comment", ""), "verdict": v.split()[0] if v else ""})
    return out


def probe(lab, src: str, dst: str, proto: str = "icmp", port: str = "") -> dict:
    """POST /api/labs/<id>/acl-probe {from, to, proto, port}."""
    from . import core
    if core.is_troubleshooting(lab):   # the drop rule is often the ticket
        raise AclError("the ACL probe is off in troubleshooting labs: the CLI is the evidence there")
    proto = (proto or "icmp").lower()
    if proto not in PROTOS:
        raise AclError(f"protocol {proto!r}: icmp, tcp or udp")
    if proto != "icmp" and not (str(port).isdigit() and 0 < int(port) < 65536):
        raise AclError("a TCP or UDP probe needs a port (1-65535)")
    try:
        rp = fibpath.path(lab, src, dst)
    except fibpath.PathError as e:
        raise AclError(str(e)) from None
    addr = rp["dst"]
    nodes = [src] + [h.get("next") or "" for p in rp["paths"] for h in p]
    if rp.get("dst_node"):
        nodes.append(rp["dst_node"])
    linux = [n for n in dict.fromkeys(nodes) if n and lab.nodes.get(n, {}).get("kind") != "srl"]
    lock = _locks.setdefault(lab.id, threading.Lock())
    if not lock.acquire(blocking=False):
        raise AclError("a probe is already running in this lab")
    tok = secrets.token_hex(4)
    sh = lambda n, c, t=15: core.run(lab, n, c, via="sh", timeout=t).stdout or ""
    traced, skipped = [], []
    try:
        srcaddr = (fibpath._js(sh(src, f"ip -j route get {addr}"), [{}]) or [{}])[0].get("prefsrc", "")
        match = [cp.match_words(proto, [addr], port)] + (cp.reply_words(proto, [addr], [srcaddr], port) if srcaddr else [])
        for n in linux:
            out = sh(n, "command -v nft >/dev/null && nft list ruleset 2>/dev/null | grep -q . && " + cp.trace_start_cmd(match, tok))
            (traced if "trace-on" in out else skipped).append(n)
        sent = cp.probe_result(proto, sh(src, cp.probe_cmd(proto, addr, port), 10))
        nodes_out = {}
        for n in traced:
            hs = hits(sh(n, cp.collect_cmd(tok)), addr)
            nodes_out[n] = {"hits": hs, "dropped": any(h["verdict"] in ("drop", "reject") for h in hs)}
    finally:
        for n in traced:
            try:
                sh(n, cp.cleanup_cmd(tok), 10)
            except Exception:   # noqa: BLE001 -- the monitor deletes its own table after MONITOR_S anyway
                pass
        lock.release()
    return {"from": src, "dst": addr, "dst_node": rp.get("dst_node", ""), "proto": proto, "port": str(port or ""),
            "sent": sent, "nodes": nodes_out, "skipped": skipped}
