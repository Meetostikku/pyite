"""BGP (RFC 4271): sessions between routers and the routes they exchange.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import BCAST_MAC, Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['bgp.type', 'bgp.open.version', 'bgp.open.myas', 'bgp.cap.4as', 'bgp.open.holdtime', 'bgp.open.identifier', 'bgp.nlri_prefix', 'bgp.mp_reach_nlri_ipv4_prefix', 'bgp.prefix_length', 'bgp.withdrawn_prefix', 'bgp.update.path_attribute.as_path_segment.as4', 'bgp.update.path_attribute.as_path_segment.as2', 'bgp.update.path_attribute.next_hop', 'bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv4', 'bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv6', 'bgp.update.path_attribute.origin', 'bgp.notify.major_error', 'bgp.notify.minor_error_cease', 'bgp.notify.minor_error_open', 'bgp.notify.minor_error_update', 'bgp.notify.minor_error']

BGP_TYPE = {1: "OPEN", 2: "UPDATE", 3: "NOTIFICATION", 4: "KEEPALIVE", 5: "ROUTE-REFRESH"}

BGP_ERR = {1: "Message Header Error", 2: "OPEN Message Error", 3: "UPDATE Message Error", 4: "Hold Timer Expired",
           5: "FSM Error", 6: "Cease"}

BGP_ORIGIN = {0: "IGP", 1: "EGP", 2: "incomplete"}

BGP_CEASE = {1: "Max prefixes", 2: "Admin shutdown", 3: "Peer deconfigured", 4: "Admin reset", 5: "Connection rejected",
             6: "Config change", 7: "Collision", 8: "Out of resources", 9: "Hard reset", 10: "BFD down"}


def pdu_bgp(L: dict) -> dict | None:
    types = [_pint(x) for x in _all(L, "bgp.type")]
    t = types[0] if types else None
    p = _Pdu(f"BGP {BGP_TYPE.get(t, f'type {t}')}")
    if len(types) > 1:
        p.add("Messages", f"{len(types)} in this segment")
    if t == 1:
        asn = _one(L, "bgp.cap.4as") or _one(L, "bgp.open.myas")
        p.add("My AS", asn, tag=True)
        hold = _one(L, "bgp.open.holdtime")
        p.add("Hold time", f"{hold} s" if hold else "", tag=True)
        p.add("BGP ID", _one(L, "bgp.open.identifier"), tag=True)
        p.add("Version", _one(L, "bgp.open.version"))
    elif t == 2:
        pfx = _all(L, "bgp.nlri_prefix") + _all(L, "bgp.mp_reach_nlri_ipv4_prefix")
        lens = _all(L, "bgp.prefix_length")
        wd = _all(L, "bgp.withdrawn_prefix")
        # prefix lengths come in packet order: withdrawn first, then NLRI
        ok = len(lens) == len(wd) + len(pfx)
        shown = [f"{a}/{n}" for a, n in zip(pfx, lens[len(wd):])] if ok else pfx
        gone = [f"{a}/{n}" for a, n in zip(wd, lens)] if ok else wd
        if shown:
            p.add("NLRI", _list(shown, 2), tag=True)
        if gone:
            p.add("Withdrawn", _list(gone, 2), tag=True)
        path = _all(L, "bgp.update.path_attribute.as_path_segment.as4") or _all(L, "bgp.update.path_attribute.as_path_segment.as2")
        if shown or path:
            p.add("AS_PATH", " ".join(path) if path else "(empty)", tag=True)
        nh = (_one(L, "bgp.update.path_attribute.next_hop") or _one(L, "bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv4")
              or _one(L, "bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv6"))
        p.add("NEXT_HOP", nh, tag=True)
        o = _pint(_one(L, "bgp.update.path_attribute.origin"))
        p.add("ORIGIN", BGP_ORIGIN.get(o, o) if o is not None else "")
        if not shown and not wd and not path:
            p.add("NLRI", "none (End-of-RIB)", tag=True)
    elif t == 3:
        code = _pint(_one(L, "bgp.notify.major_error"))
        p.add("Error", f"{code} {BGP_ERR.get(code, '')}".strip() if code is not None else "", tag=True)
        cease = _pint(_one(L, "bgp.notify.minor_error_cease"))
        sub = (f"{cease} {BGP_CEASE.get(cease, '')}".strip() if cease is not None else _one(L, "bgp.notify.minor_error_open")
               or _one(L, "bgp.notify.minor_error_update") or _one(L, "bgp.notify.minor_error"))
        p.add("Subcode", sub, tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 1e9            # a pause this long starts a new exchange
FIELDS = ['tcp.srcport', 'tcp.dstport', 'tcp.seq_raw', 'tcp.flags.syn', 'tcp.flags.ack', 'tcp.flags.fin', 'tcp.flags.reset', 'tcp.len', 'bgp.type', 'bgp.open.myas', 'bgp.open.holdtime', 'bgp.open.identifier', 'bgp.nlri_prefix', 'bgp.prefix_length', 'bgp.withdrawn_prefix', 'bgp.mp_reach_nlri_ipv4_prefix', 'bgp.update.path_attribute.as_path_segment.as4', 'bgp.update.path_attribute.as_path_segment.as2', 'bgp.update.path_attribute.next_hop', 'bgp.notify.major_error', 'bgp.notify.minor_error_cease']
FILTER = 'tcp.port == 179'
BGP_TYPES = {1: "OPEN", 2: "UPDATE", 3: "NOTIFICATION", 4: "KEEPALIVE", 5: "ROUTE-REFRESH"}

BGP_ERRORS = {1: "Message header error", 2: "OPEN message error", 3: "UPDATE message error", 4: "Hold timer expired",
              5: "Finite state machine error", 6: "Cease"}

CEASE = {1: "maximum prefixes reached", 2: "administrative shutdown", 3: "peer de-configured", 4: "administrative reset",
         5: "connection rejected", 6: "other configuration change", 7: "connection collision resolution",
         8: "out of resources", 9: "hard reset"}


def parse(r):
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sp, dp = _1(r, "tcp.srcport"), _1(r, "tcp.dstport")
    tb = lambda k: _1(r, k) in ("1", "True", "true")
    conn = (src, sp, dst, dp) if (src, sp) < (dst, dp) else (dst, dp, src, sp)
    base = {"src_ip": src, "dst_ip": dst, "sport": sp, "dport": dp}
    seqr = _1(r, "tcp.seq_raw")
    out, ctl = [], None
    if tb("tcp.flags.syn") or tb("tcp.flags.fin") or tb("tcp.flags.reset"):
        name = "SYN-ACK" if tb("tcp.flags.syn") and tb("tcp.flags.ack") else "SYN" if tb("tcp.flags.syn") else "RST" if tb("tcp.flags.reset") else "FIN"
        ctl = dict(dkey=(conn, src, seqr, name), xkey=conn, label=f"TCP {name}", kind="ctl",
                   fields=[("TCP", name), ("Ports", f"source {sp}, destination {dp}")], data={**base, "tcp": name})
        if name.startswith("SYN"):
            out.append(ctl)
            ctl = None
    types = [_int(x) for x in r.get("bgp.type") or []]
    pref = r.get("bgp.nlri_prefix") or r.get("bgp.mp_reach_nlri_ipv4_prefix") or []
    plen = r.get("bgp.prefix_length") or []
    wd = r.get("bgp.withdrawn_prefix") or []
    asp = r.get("bgp.update.path_attribute.as_path_segment.as4") or r.get("bgp.update.path_attribute.as_path_segment.as2") or []
    nupd = types.count(2)
    for i, ty in enumerate(types):
        name = BGP_TYPES.get(ty, f"type {ty}")
        data, fields = {**base, "bgp": name}, [("Message", f"{name} ({ty})")]
        if ty == 1:
            k = sum(1 for x in types[:i] if x == 1)
            asn, hold, rid = _1(r, "bgp.open.myas", k), _int(_1(r, "bgp.open.holdtime", k)), _1(r, "bgp.open.identifier", k)
            label = f"OPEN · AS {asn} · hold {hold} s · ID {rid}"
            fields += [("My AS", asn), ("Hold time", f"{hold} s"), ("BGP identifier", rid)]
            data.update(asn=asn, hold=hold, rid=rid)
        elif ty == 2:
            # prefixes are listed for the whole segment: with one UPDATE in it they are this one's
            ps = [f"{p}/{plen[k]}" if k < len(plen) and "/" not in p else p for k, p in enumerate(pref)] if nupd == 1 else []
            ws = wd if nupd == 1 else []
            label = "UPDATE" + (f" · +{len(ps)} prefix{'es' if len(ps) != 1 else ''}" if ps else "") + (f" · −{len(ws)} withdrawn" if ws else "") \
                + (" · End-of-RIB" if nupd == 1 and not ps and not ws and not asp else "")
            fields += [("Announced", ", ".join(ps[:12]) + (" …" if len(ps) > 12 else "") if ps else None),
                       ("Withdrawn", ", ".join(ws[:12]) if ws else None),
                       ("AS_PATH", " ".join(asp) if nupd == 1 and asp else None),
                       ("NEXT_HOP", _1(r, "bgp.update.path_attribute.next_hop") if nupd == 1 else None)]
            data.update(announced=len(ps), withdrawn=len(ws), eor=nupd == 1 and not ps and not ws and not asp)
        elif ty == 3:
            maj, mnr = _int(_1(r, "bgp.notify.major_error")), _int(_1(r, "bgp.notify.minor_error_cease"))
            err = BGP_ERRORS.get(maj, f"error {maj}") + (f": {CEASE.get(mnr, mnr)}" if maj == 6 and mnr else "")
            label = f"NOTIFICATION · {err}"
            fields.append(("Error", err))
            data.update(error=err, major=maj)
        else:
            label = name
        out.append(dict(dkey=(conn, src, seqr, name, i), xkey=conn, label=label,
                        kind={1: "ctl", 2: "rep", 3: "err", 4: "ack"}.get(ty, "ctl"), fields=fields, data=data))
    if ctl:
        out.append(ctl)        # a FIN or RST in a segment that also carries messages comes after them
    return out


def group(msgs, names: Names):
    xs = _group(msgs, "bgp", lambda m: m.xkey)
    for x in xs:
        st, opened, kas = {}, {}, {}
        for i, m in enumerate(x.msgs):
            d = m.data
            m.src = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"])
            m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
            new = []   # RFC 4271 §8.2.2, as the wire shows it
            b = d.get("bgp")
            if d.get("tcp") == "SYN":
                new.append((m.src, "Connect"))
            elif d.get("tcp") in ("FIN", "RST") and st.get(m.src) not in (None, "Idle"):
                new += [(m.src, "Idle"), (m.dst, "Idle")]
            elif b == "OPEN":
                opened[m.src] = d
                new.append((m.src, "OpenSent") if st.get(m.src) not in ("OpenSent", "OpenConfirm") else (m.src, st[m.src]))
            elif b == "KEEPALIVE":
                if st.get(m.src) in (None, "Connect", "OpenSent") and m.dst in opened:
                    new.append((m.src, "OpenConfirm"))
                    if kas.get(m.dst):      # the peer's KEEPALIVE came first: this side read it right after
                        new.append((m.src, "Established"))
                if st.get(m.dst) == "OpenConfirm":
                    new.append((m.dst, "Established"))
                if m.src in opened:
                    kas[m.src] = True
            elif b == "NOTIFICATION":
                new += [(m.src, "Idle"), (m.dst, "Idle")]
            if b == "OPEN":
                kas.pop(m.src, None)
            for lane, s in new:
                if st.get(lane) != s:
                    st[lane] = s
                    x.states.append((i, lane, s))
        x.final = st
        x.opened = opened
    return xs


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    b, tcp = d.get("bgp"), d.get("tcp")
    if tcp == "SYN":
        out.append(f"{m.src} opens a TCP connection to port 179 on {m.dst}: BGP runs over TCP, which brings it ordered, "
                   "reliable delivery (RFC 4271 §2). Both peers may try at once; one connection is kept.")
    elif tcp == "SYN-ACK":
        out.append(f"{m.src} accepts the TCP connection.")
    elif tcp in ("FIN", "RST"):
        k = x.msgs.index(m)
        up = any(st == "Established" for i, _, st in x.states if i < k)
        if up:
            out.append(f"{m.src} closes the TCP connection ({tcp}). The BGP session over it is over: each side drops the routes it learned over it.")
        elif any(mm.data.get("bgp") == "OPEN" for mm in x.msgs if mm.t <= m.t):
            out.append(f"{m.src} closes the TCP connection ({tcp}) before a session was established on it. When both peers open a "
                       "connection at once, the one opened by the router with the higher BGP identifier is kept and the other is "
                       "closed (RFC 4271 §6.8); look for a connection opened at the same moment in the list above.")
        else:
            out.append(f"{m.src} closes the TCP connection ({tcp}) before any BGP message was sent on it.")
    elif b == "OPEN":
        out.append(f"The first BGP message on the connection. {m.src} says who it is: AS {d['asn']}, BGP identifier {d['rid']}, "
                   f"and the hold time it proposes, {d['hold']} s. The peer checks the AS number against its configuration; "
                   "both sides use the smaller hold time (RFC 4271 §4.2).")
        other = x.opened.get(m.dst) if hasattr(x, "opened") else None
        if other and other.get("hold") is not None and d["hold"] is not None:
            out.append(f"{m.dst} proposed {other['hold']} s, so the session's hold time is {min(other['hold'], d['hold'])} s.")
    elif b == "KEEPALIVE":
        prev = [mm for mm in x.msgs if mm.src == m.src and mm.data.get("bgp") in ("KEEPALIVE", "UPDATE") and mm.t < m.t]
        out.append("A KEEPALIVE: 19 bytes that say only \"I am still here\". The first one answers an OPEN and accepts it; "
                   "after that each side sends one every keepalive interval (a third of the hold time by default). If no "
                   "KEEPALIVE or UPDATE arrives within the hold time, the peer closes the session (RFC 4271 §4.4).")
        if prev:
            out.append(f"{_ms((m.t - prev[-1].t) * 1000)} since {m.src}'s previous KEEPALIVE or UPDATE.")
    elif b == "UPDATE":
        if d.get("eor"):
            out.append("An empty UPDATE: End-of-RIB. The sender has sent everything it has for this address family (RFC 4724).")
        else:
            out.append(f"An UPDATE: {m.src} announces {d.get('announced', 0)} prefix{'es' if d.get('announced') != 1 else ''} with one set of "
                       f"path attributes (AS_PATH, NEXT_HOP, …), and withdraws {d.get('withdrawn', 0)}. The peer runs best-path "
                       "selection for each prefix it changes.")
    elif b == "NOTIFICATION":
        out.append(f"A NOTIFICATION: {d.get('error')}. It is the last message on the connection: the sender closes it and both "
                   "sides drop the session's routes.")
    else:
        out.append(f"A BGP {b} message.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    p = []
    est = [s for s in x.final.values()]
    if est and all(s == "Established" for s in est) and len(est) == 2:
        p.append({"text": "Established", "tone": "ok"})
    elif any(m.data.get("bgp") == "NOTIFICATION" for m in x.msgs):
        p.append({"text": "closed by a NOTIFICATION", "tone": "bad"})
    elif any(m.data.get("tcp") in ("FIN", "RST") for m in x.msgs):
        p.append({"text": "closed", "tone": "warn"})
    holds = [o["hold"] for o in x.opened.values() if o.get("hold") is not None]
    if len(holds) == 2:
        p.append({"text": f"hold time {min(holds)} s", "tip": "The smaller of the two OPENs' hold times"})
    elif not x.opened:
        p.append({"text": "OPEN not recorded", "tone": "warn", "tip": "The session came up more than 5 minutes ago: reset it to see its OPENs"})
    n = lambda k: sum(1 for m in x.msgs if m.data.get("bgp") == k)
    p.append({"text": f"{n('KEEPALIVE')} KEEPALIVE · {n('UPDATE')} UPDATE"})
    return p


def title(x) -> str:
    d0 = x.msgs[0].data          # the first message's source is lanes[0]: its ports in that order
    return f"{x.lanes[0]} ↔ {x.lanes[1] if len(x.lanes) > 1 else '?'} · TCP {d0['sport']}/{d0['dport']}"


DESCRIPTOR = Descriptor(
    name="bgp",
    title="BGP",
    tcp={179: ('bgp', 'BGP')},
    capture=['tcp port 179'],
    control=['bgp'],
    control_ports=['179'],
    pdu_fields=PDU_FIELDS,
    pdu=[("bgp", pdu_bgp, 10)],
    ladder=Ladder(name="BGP", how='Reset a session on a router (<code>clear bgp *</code> or <code>clear ip bgp *</code>)',
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words,
                  pills=pills, title=title),
    presets=['BGP'],
)
