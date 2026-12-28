"""ICMP and ICMPv6 (RFC 792, RFC 4443): ping, traceroute and the errors routers send back.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import BCAST_MAC, Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['icmp.type', 'icmp.code', 'icmp.ident', 'icmp.seq', 'icmpv6.type', 'icmpv6.nd.ns.target_address', 'icmpv6.nd.na.target_address']

ICMP_TYPE = {0: "Echo reply", 3: "Destination unreachable", 5: "Redirect", 8: "Echo request", 11: "Time exceeded"}

ICMP6_TYPE = {1: "Destination unreachable", 2: "Packet too big", 3: "Time exceeded", 128: "Echo request",
              129: "Echo reply", 133: "Router Solicitation", 134: "Router Advertisement",
              135: "Neighbor Solicitation", 136: "Neighbor Advertisement", 137: "Redirect"}


def pdu_icmp6(L: dict) -> dict | None:
    t = _pint(_one(L, "icmpv6.type"))
    p = _Pdu(f"ICMPv6 {ICMP6_TYPE.get(t, f'type {t}')}")
    p.add("Target", _one(L, "icmpv6.nd.ns.target_address") or _one(L, "icmpv6.nd.na.target_address"), tag=True)
    return p.out()


def pdu_icmp(L: dict) -> dict | None:
    t, c = _pint(_one(L, "icmp.type")), _one(L, "icmp.code")
    p = _Pdu(f"ICMP {ICMP_TYPE.get(t, f'type {t}')}")
    if t in (0, 8):
        i = _pint(_one(L, "icmp.ident"))
        p.add("ID", f"0x{i:04x}" if i is not None else "", tag=True)
        p.add("Seq", _one(L, "icmp.seq"), tag=True)
    else:
        p.add("Code", c, tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 5.0            # a pause this long starts a new exchange
FIELDS = ['icmp.type', 'icmp.code', 'icmp.ident', 'icmp.seq', 'icmpv6.type', 'icmpv6.code', 'icmpv6.echo.identifier', 'icmpv6.echo.sequence_number', 'icmp.mtu']
FILTER = 'icmp or icmpv6.type in {1, 3, 128, 129} or (udp.dstport >= 33434 and udp.dstport <= 33534 and not icmp)'
UNREACH = {0: "network unreachable", 1: "host unreachable", 2: "protocol unreachable", 3: "port unreachable",
           4: "fragmentation needed and DF set", 9: "network administratively prohibited",
           10: "host administratively prohibited", 13: "communication administratively prohibited"}


def parse(r):
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    v6 = not _1(r, "ip.src")
    ttl = _int(_1(r, "ipv6.hlim" if v6 else "ip.ttl"))
    types = [_int(x) for x in r.get("icmpv6.type" if v6 else "icmp.type") or []]
    codes = [_int(x) for x in r.get("icmpv6.code" if v6 else "icmp.code") or []]
    ident = _1(r, "icmpv6.echo.identifier" if v6 else "icmp.ident")
    seq = _int(_1(r, "icmpv6.echo.sequence_number" if v6 else "icmp.seq"))
    if not types:                                          # a traceroute probe (UDP)
        dport = _int(_1(r, "udp.dstport"))
        if dport is None:
            return []
        return [dict(dkey=("probe", src, dst, _1(r, "udp.srcport"), dport), xkey=("trace", src, dst),
                     label=f"Probe · TTL {ttl} · UDP port {dport}", kind="req",
                     fields=[("Protocol", "UDP (traceroute's probe)"),
                             ("TTL" if not v6 else "Hop limit", ttl), ("UDP ports", f"source {_1(r, 'udp.srcport')}, destination {dport}")],
                     data={"t": "probe", "src_ip": src, "dst_ip": dst, "ttl": ttl, "dport": dport, "sport": _1(r, "udp.srcport")})]
    ty, code = types[0], codes[0] if codes else 0
    echo_req, echo_rep = (128, 129) if v6 else (8, 0)
    exceeded, unreach = (3, 1) if v6 else (11, 3)
    if ty in (echo_req, echo_rep):
        req = ty == echo_req
        return [dict(dkey=("echo", ty, src, dst, ident, seq), xkey=("ping", src, dst, ident) if req else ("ping", dst, src, ident),
                     label=f"Echo {'request' if req else 'reply'} · seq {seq} · TTL {ttl}", kind="req" if req else "rep",
                     fields=[("Type", f"Echo {'request' if req else 'reply'} ({ty})"),
                             ("Identifier", ident), ("Sequence number", seq), ("TTL" if not v6 else "Hop limit", f"{ttl} (as seen on this link)")],
                     data={"t": "echo", "req": req, "src_ip": src, "dst_ip": dst, "seq": seq, "ident": ident, "ttl": ttl})]
    if ty not in (exceeded, unreach):
        return []
    # an error quotes the packet that caused it: its addresses are the second ip.src/ip.dst
    isrc, idst = _1(r, "ipv6.src" if v6 else "ip.src", 1), _1(r, "ipv6.dst" if v6 else "ip.dst", 1)
    ittl = _int(_1(r, "ipv6.hlim" if v6 else "ip.ttl", 1))
    idport = _int(_1(r, "udp.dstport"))
    inner_echo = len(types) > 1 and types[1] == echo_req
    inner_reply = len(types) > 1 and types[1] == echo_rep     # a router could not deliver a ping's answer
    what = (f"TTL exceeded in transit" if ty == exceeded and code == 0 else f"Time exceeded (code {code})") if ty == exceeded \
        else (UNREACH.get(code, f"unreachable (code {code})") if not v6 else {4: "port unreachable", 0: "no route", 1: "administratively prohibited", 3: "address unreachable"}.get(code, f"unreachable (code {code})"))
    xkey = ("ping", isrc, idst, ident) if inner_echo else ("ping", idst, isrc, ident) if inner_reply else ("trace", isrc, idst)
    mtu = _1(r, "icmp.mtu")
    return [dict(dkey=("err", ty, code, src, isrc, idst, ident, seq, idport), xkey=xkey,
                 label=f"{'Time exceeded' if ty == exceeded else 'Destination unreachable'} · {what}{f' · for port {idport}' if idport else f' · for seq {seq}' if seq is not None else ''}",
                 kind="err" if ty == unreach and code != (4 if v6 else 3) else "rep",
                 fields=[("Type", f"{'Time exceeded' if ty == exceeded else 'Destination unreachable'} ({ty}), code {code}: {what}"),
                         ("Next-hop MTU", mtu),
                         ("Quoted packet", f"source {isrc}, destination {idst}, TTL {ittl}" + (f", UDP destination port {idport}" if idport else f", echo seq {seq}" if seq is not None else ""))],
                 data={"t": "error", "exceeded": ty == exceeded, "code": code, "src_ip": src, "dst_ip": dst, "isrc": isrc,
                       "idst": idst, "dport": idport, "seq": seq, "ident": ident, "v6": v6, "mtu": mtu, "of_reply": inner_reply})]


def group(msgs, names: Names):
    xs = _group(msgs, "icmp", lambda m: m.xkey)
    for x in xs:
        trace = x.key[0] == "trace" or any(m.data["t"] == "error" and m.data["exceeded"] for m in x.msgs)
        x.kind = "traceroute" if trace else "ping"
        src_ip, dst_ip = x.key[1], x.key[2]
        src = _lane(x, _node(names, src_ip) or src_ip, src_ip)
        hops = {}
        for m in x.msgs:
            d = m.data
            if d["t"] == "error":
                m.src = _node(names, d["src_ip"]) or d["src_ip"]
                hops.setdefault(m.src, d["src_ip"])
        # routers in the order of the TTL they answered for; the destination last
        for m in x.msgs:
            d = m.data
            if d["t"] == "error":
                q = next((p for p in x.msgs if p.data["t"] in ("probe", "echo") and p.data.get("dport", "x") == d["dport"]
                          and (d["dport"] is not None or p.data.get("seq") == d["seq"]) and p.t <= m.t), None)
                m.ttl = q.data["ttl"] if q else None
        dst = x.dst = _node(names, dst_ip) or dst_ip
        # routers in the order of the TTL they answered for, then any other router that sent an error; the destination last
        order = sorted({m.src for m in x.msgs if m.data["t"] == "error" and m.src != dst},
                       key=lambda n: (not any(m.data["exceeded"] for m in x.msgs if m.src == n and m.data["t"] == "error"),
                                      min((m.ttl or 99) for m in x.msgs if m.src == n and m.data["t"] == "error")))
        for n in order:
            _lane(x, n, hops.get(n))
        _lane(x, dst, dst_ip)
        for m in x.msgs:
            d = m.data
            if d["t"] == "error":
                m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
            elif d["t"] == "echo" and not d["req"]:
                m.src, m.dst = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"]), src
        arrived = [m.ttl for m in x.msgs if m.data["t"] == "error" and m.src == dst and m.ttl]
        arrived += [p.data["ttl"] for p in x.msgs if p.data["t"] == "echo" and p.data["req"] and p.data["ttl"]
                    and any(e.data["t"] == "echo" and not e.data["req"] and e.data["seq"] == p.data["seq"] for e in x.msgs)]
        x.reach = min(arrived) if arrived else None      # the smallest TTL that reached the destination
        for m in x.msgs:
            d = m.data
            if d["t"] in ("probe", "echo") and d.get("req", True):
                err = next((e for e in x.msgs if e.data["t"] == "error" and e.t >= m.t and not e.data["of_reply"]
                            and ((d["t"] == "probe" and e.data["dport"] == d["dport"]) or (d["t"] == "echo" and e.data["seq"] == d["seq"]))), None)
                rep = d["t"] == "echo" and next((e for e in x.msgs if e.data["t"] == "echo" and not e.data["req"] and e.data["seq"] == d["seq"]), None)
                m.src = src
                d["beyond"] = False
                if err:
                    m.dst = err.src
                elif rep or (d["t"] == "echo" and x.kind == "ping"):
                    m.dst = dst
                elif x.reach is not None and d["ttl"] is not None and d["ttl"] >= x.reach:
                    m.dst, d["beyond"] = dst, True     # it got there; its answer was not sent (rate limit)
                else:
                    m.dst = None        # no answer recorded: drawn as lost
    return xs


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    if d["t"] == "probe":
        out.append(f"traceroute's probe with TTL {d['ttl']}: a UDP datagram to an unlikely port ({d['dport']}). Every router "
                   "subtracts one from the TTL before forwarding; the router where it reaches 0 drops the packet and sends an "
                   "ICMP Time exceeded back to the source (RFC 791, RFC 1812 §5.3.1). So TTL 1 makes the first router answer, "
                   "TTL 2 the second, and so on.")
        if d.get("beyond"):
            out.append(f"Its TTL is at least the destination's distance ({x.reach} hops), so it reached {m.dst}, but no answer was "
                       "recorded. traceroute sends many probes at once, so some go out before the first answer from the destination "
                       "comes back. Linux sends only a burst of ICMP errors to one destination, then about one a second "
                       "(sysctl icmp_ratelimit, 1000 ms by default): the later probes get none. traceroute has stopped by then.")
        elif m.dst:
            out.append("traceroute sends three probes per TTL, and many at once without waiting for the answers: where the "
                       "answers are slower than that, probes and answers cross on the ladder.")
        else:
            out.append("No answer was recorded for this probe: the router at that distance sent nothing back, so traceroute prints * for it.")
    elif d["t"] == "echo":
        out.append(f"An ICMP Echo {'request: ping asks the destination to answer' if d['req'] else 'reply: the destination answers the request with the same identifier and sequence number'} (RFC 792).")
        if d["req"]:
            rep = next((e for e in x.msgs if e.data["t"] == "echo" and not e.data["req"] and e.data["seq"] == d["seq"]), None)
            if rep and m.link in rep.seen:
                out.append(f"Its reply came back {_ms((rep.last - m.t) * 1000)} later, as recorded on {m.link}: that is the round trip ping prints.")
            elif rep:
                out.append(f"Its reply was recorded on {', '.join(rep.seen)} but never on {m.link}: it did not get back to the source, "
                           "so ping counts this request as lost.")
            elif m.dst:
                out.append("No reply was recorded for it.")
        else:
            out.append(f"Its TTL was {d['ttl']} where it was recorded first: it started at the sender's default (64 on Linux) and "
                       "lost one at each router it crossed.")
    else:
        if d["exceeded"]:
            out.append(f"{m.src} received a packet whose TTL reached 0 there, so it dropped it and sent this Time exceeded "
                       f"back to the source, {d['dst_ip']}. Its source address, {d['src_ip']}, is what traceroute prints for this hop. "
                       "Which of its addresses a router uses is its own choice: Linux takes the address of the interface the error "
                       "leaves by (sysctl icmp_errors_use_inbound_ifaddr, off by default).")
        elif d["dport"] is not None and d["code"] == (4 if d["v6"] else 3):
            out.append(f"Port unreachable from the destination {m.src} itself: no program listens on UDP port {d['dport']}. "
                       "This is how traceroute knows it has arrived, and it stops.")
        else:
            if d.get("of_reply"):
                out.append(f"The packet it quotes is the echo reply (seq {d['seq']}) from {d['isrc']} to {d['idst']}: the answer "
                           f"to the ping was dropped on its way back, and this error goes to the replier, {d['dst_ip']}.")
            out.append(f"{m.src} could not deliver the packet: {UNREACH.get(d['code'], 'code ' + str(d['code']))}." +
                       (f" Its next-hop MTU is {d['mtu']} bytes: the source must send smaller packets (path MTU discovery, RFC 1191)." if d["mtu"] else ""))
        out.append("An ICMP error carries the IP header and the first bytes of the packet that caused it, so the source can tell which of its packets it answers.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    p = []
    if x.kind == "ping":
        reqs = [m for m in x.msgs if m.data["t"] == "echo" and m.data["req"]]
        reps = {m.data["seq"]: m for m in x.msgs if m.data["t"] == "echo" and not m.data["req"]}
        # answered: the reply was recorded on the request's first link, the source's own (a reply dropped on the way back is not)
        rtts = [(reps[q.data["seq"]].last - q.t) * 1000 for q in reqs if q.data["seq"] in reps and q.link in reps[q.data["seq"]].seen]
        p.append({"text": f"{len(reqs)} sent, {len(rtts)} answered", "tone": None if len(rtts) == len(reqs) else "warn"})
        if rtts:
            p.append({"text": f"round trip {_ms(min(rtts))}–{_ms(max(rtts))}" if max(rtts) - min(rtts) >= 1 else f"round trip {_ms(sum(rtts) / len(rtts))}",
                      "tip": "Request to reply, as recorded on the link nearest the source"})
        errs = [m for m in x.msgs if m.data["t"] == "error"]
        if errs:
            p.append({"text": f"{len(errs)} ICMP error{'s' if len(errs) != 1 else ''}", "tone": "bad"})
    else:
        hops = len(x.lanes) - 2
        done = any(m.data["t"] == "error" and not m.data["exceeded"] and m.src == x.dst for m in x.msgs) or any(m.data["t"] == "echo" and not m.data["req"] for m in x.msgs)
        p.append({"text": f"{max(0, hops)} router{'s' if hops != 1 else ''} answered"})
        p.append({"text": "destination reached" if done else "destination not reached", "tone": "ok" if done else "warn"})
        lost = sum(1 for m in x.msgs if m.data["t"] in ("probe", "echo") and m.data.get("req", True) and m.dst is None)
        if lost:
            p.append({"text": f"{lost} probe{'s' if lost != 1 else ''} without an answer (*)", "tone": "warn"})
        past = sum(1 for m in x.msgs if m.data.get("beyond"))
        if past:
            p.append({"text": f"{past} probe{'s' if past != 1 else ''} past the destination", "tip": "Sent before traceroute knew it had arrived; the destination's ICMP rate limit left them unanswered"})
    return p


def title(x) -> str:
    return f"{x.kind} {x.lanes[0]} → {x.lanes[-1]}"


DESCRIPTOR = Descriptor(
    name="icmp",
    title="ICMP",
    capture=['icmp', 'icmp6', 'udp dst portrange 33434-33534'],
    pdu_fields=PDU_FIELDS,
    pdu=[("icmpv6", pdu_icmp6, 110), ("icmp", pdu_icmp, 120)],
    ladder=Ladder(name="Ping and traceroute", how='Run <code>ping</code> or <code>traceroute</code> on a host',
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words,
                  pills=pills, title=title),
    presets=['ICMP'],
)
