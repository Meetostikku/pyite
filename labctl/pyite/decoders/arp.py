"""ARP (RFC 826): who has an IPv4 address, and the MAC that answers.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import BCAST_MAC, Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['arp.opcode', 'arp.src.hw_mac', 'arp.src.proto_ipv4', 'arp.dst.proto_ipv4']


def pdu_arp(L: dict) -> dict | None:
    op = _pint(_one(L, "arp.opcode"))
    p = _Pdu(f"ARP {'request' if op == 1 else 'reply' if op == 2 else f'op {op}'}")
    p.add("Sender IP", _one(L, "arp.src.proto_ipv4"), tag=True)
    p.add("Sender MAC", _one(L, "arp.src.hw_mac"), tag=op == 2)
    p.add("Target IP", _one(L, "arp.dst.proto_ipv4"), tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 5.0            # a pause this long starts a new exchange
FIELDS = ['arp.opcode', 'arp.src.hw_mac', 'arp.src.proto_ipv4', 'arp.dst.hw_mac', 'arp.dst.proto_ipv4']
FILTER = 'arp'


def parse(r):
    op = _int(_1(r, "arp.opcode"))
    sha, spa, tha, tpa = (_1(r, k) for k in ("arp.src.hw_mac", "arp.src.proto_ipv4", "arp.dst.hw_mac", "arp.dst.proto_ipv4"))
    dst_mac = (_1(r, "eth.dst") or "").lower()
    if op not in (1, 2) or not spa:
        return []
    grat = spa == tpa
    probe = op == 1 and spa == "0.0.0.0"
    if probe:
        label, xkey = f"ARP probe · is anyone using {tpa}?", ("probe", tpa)
    elif op == 1:
        label = f"Gratuitous ARP · {spa} is at {sha}" if grat else f"ARP request · who has {tpa}? tell {spa}"
        xkey = ("grat", spa) if grat else (spa, tpa)
    else:
        label = f"ARP reply · {spa} is at {sha}"
        xkey = ("grat", spa) if grat else (tpa, spa)
    fields = [("Operation", "request (1)" if op == 1 else "reply (2)"), ("Sender MAC", sha), ("Sender IP", spa),
              ("Target MAC", tha), ("Target IP", tpa), ("Ethernet destination", dst_mac + (" (broadcast)" if dst_mac == BCAST_MAC else ""))]
    return [dict(dkey=(op, sha, spa, tpa, dst_mac), xkey=xkey, label=label, kind="req" if op == 1 else "rep",
                 fields=fields, data={"op": op, "sha": (sha or "").lower(), "spa": spa, "tha": (tha or "").lower(), "tpa": tpa,
                                      "bcast": dst_mac == BCAST_MAC, "grat": grat, "probe": probe, "src_mac": (sha or "").lower(),
                                      "dst_mac": dst_mac})]


def group(msgs, names: Names):
    xs, open_ = [], {}
    for m in msgs:
        x = open_.get(m.xkey)
        answered = x is not None and any(o.data["op"] == 2 for o in x.msgs) and m.data["op"] == 1 and not m.data["grat"]
        if x is None or m.t - x.end > GAP or answered:
            x = open_[m.xkey] = _X("arp", m.xkey, m.t)
            xs.append(x)
        x.add(m)
    for x in xs:
        answer = next((m for m in x.msgs if m.data["op"] == 2), None)
        for m in x.msgs:
            d = m.data
            m.src = _lane(x, _node(names, None if d["probe"] else d["spa"], d["sha"], True) or d["sha"], None if d["probe"] else d["spa"])
            if d["op"] == 1 and d["bcast"]:
                to = answer and (_node(names, answer.data["spa"], answer.data["sha"], True) or answer.data["spa"])
                m.dst = _lane(x, to, answer.data["spa"] if answer else None) if to else _lane(x, "(every host on the LAN)")
            else:
                to = _node(names, d["tpa"], d["dst_mac"] if d["op"] == 1 else d["tha"], True) or d["tpa"]
                m.dst = _lane(x, to, d["tpa"])
        req = next((m for m in x.msgs if m.data["op"] == 1), None)
        if req and names.kinds.get(req.src) == "host" and not req.data["grat"] and not req.data["probe"]:
            x.states.append((x.msgs.index(req), req.src, "INCOMPLETE" if req.data["bcast"] else "PROBE"))
            if answer:
                x.states.append((x.msgs.index(answer), req.src, "REACHABLE"))
    return xs


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    if d["probe"]:
        out.append(f"An ARP probe (RFC 5227): {m.src} is about to use {d['tpa']} and first asks whether anyone else already does. "
                   "The sender IP is 0.0.0.0, so no host's cache learns anything from it. If an answer came back, the address "
                   "would be in use: a conflict.")
    elif d["grat"]:
        out.append(f"A gratuitous ARP: {m.src} announces its own address. Sender and target IP are both {d['spa']}, so nobody "
                   "needs to answer. Hosts that already have this address in their ARP cache update it with the sender MAC; "
                   "a host that uses the same address itself now knows there is a conflict.")
    elif d["op"] == 1 and d["bcast"]:
        out.append(f"{m.src} has a packet for {d['tpa']} but no MAC address for it, so it asks. The frame's destination is the "
                   "broadcast MAC ff:ff:ff:ff:ff:ff: a switch floods it out of every port, and every host on the LAN receives it.")
        out.append(f"Only the host that owns {d['tpa']} answers; the others drop it. While it waits, the asker's ARP cache "
                   "entry for the address is INCOMPLETE.")
    elif d["op"] == 1:
        out.append(f"A unicast request: the destination is the MAC {d['dst_mac']} already in the asker's cache, not the "
                   f"broadcast address. Linux re-checks an entry that has gone stale this way (state PROBE) before it asks "
                   "the whole LAN again: only that one host receives it.")
    else:
        out.append(f"{m.src} owns {d['spa']} and answers: its MAC is {d['sha']}. The reply's destination is the asker's "
                   "MAC, so it is a unicast frame: the switch sends it out of one port only, toward the asker.")
        out.append(f"The asker stores {d['spa']} → {d['sha']} in its ARP cache (state REACHABLE) and sends the waiting packets.")
        macs = {mm.data["sha"] for mm in x.msgs if mm.data["op"] == 2}
        if len(macs) > 1:
            out.append(f"<b>More than one MAC answered for {d['spa']}</b> ({', '.join(sorted(macs))}): two hosts use the same "
                       "address. The asker keeps whichever answer it processed last.")
    n = len(m.seen)
    out.append(f"Recorded on {n} link{'s' if n != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    req = next((m for m in x.msgs if m.data["op"] == 1), None)
    reps = [m for m in x.msgs if m.data["op"] == 2]
    p = []
    if req and reps:
        p.append({"text": f"answered in {_ms((reps[0].last - req.t) * 1000)}", "tip": "Request to reply, on the asker's link"})
    elif req and req.data["probe"]:
        p.append({"text": "no answer: the address is free", "tone": "ok"})
    elif req and not req.data["grat"]:
        p.append({"text": "no reply", "tone": "warn"})
    if req:
        p.append({"text": f"request on {len(req.seen)} link{'s' if len(req.seen) != 1 else ''}", "tip": ", ".join(req.seen)})
    if reps:
        p.append({"text": f"reply on {len(reps[0].seen)} link{'s' if len(reps[0].seen) != 1 else ''}", "tip": ", ".join(reps[0].seen)})
    if len({m.data["sha"] for m in reps}) > 1:
        p.append({"text": f"{len({m.data['sha'] for m in reps})} different MACs answered", "tone": "bad"})
    return p


def title(x) -> str:
    m = x.msgs[0]
    d = m.data
    if d["probe"]:
        return f"{m.src}: is anyone using {d['tpa']}?"
    return f"{m.src}: who has {d['tpa']}?" if d["op"] == 1 and not d["grat"] else f"{m.src}: {d['spa']} is at {d['sha']}"


DESCRIPTOR = Descriptor(
    name="arp",
    title="ARP",
    capture=['arp'],
    control=['arp'],
    pdu_fields=PDU_FIELDS,
    pdu=[("arp", pdu_arp, 100)],
    ladder=Ladder(name="ARP", how='On a host, empty its ARP cache (<code>ip neigh flush dev eth1</code>) and ping a neighbor',
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words,
                  pills=pills, title=title),
    presets=['ARP'],
)
