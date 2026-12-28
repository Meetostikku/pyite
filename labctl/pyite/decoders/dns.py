"""DNS (RFC 1035): names asked and answered.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import BCAST_MAC, Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['dns.id', 'dns.flags.response', 'dns.flags.rcode', 'dns.qry.name', 'dns.qry.type', 'dns.a', 'dns.aaaa']

DNS_TYPE = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 12: "PTR", 15: "MX", 16: "TXT", 28: "AAAA", 33: "SRV", 65: "HTTPS"}

DNS_RCODE = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 5: "REFUSED"}


def pdu_dns(L: dict) -> dict | None:
    resp = _bit(_one(L, "dns.flags.response"))
    p = _Pdu(f"DNS {'response' if resp else 'query'}")
    p.add("Name", _one(L, "dns.qry.name"), tag=True)
    t = _pint(_one(L, "dns.qry.type"))
    p.add("Type", DNS_TYPE.get(t, t) if t is not None else "", tag=True)
    i = _pint(_one(L, "dns.id"))
    p.add("ID", f"0x{i:04x}" if i is not None else "")
    if resp:
        rc = _pint(_one(L, "dns.flags.rcode"))
        p.add("Rcode", DNS_RCODE.get(rc, rc) if rc is not None else "")
        ans = _all(L, "dns.a") + _all(L, "dns.aaaa")
        p.add("Answers", _list(ans, 2), tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 10.0            # a pause this long starts a new exchange
FIELDS = ['dns.id', 'dns.flags.response', 'dns.qry.name', 'dns.qry.type', 'dns.flags.recdesired', 'dns.flags.recavail', 'dns.flags.authoritative', 'dns.flags.rcode', 'dns.count.answers', 'dns.count.auth_rr', 'dns.resp.name', 'dns.resp.type', 'dns.resp.ttl', 'dns.a', 'dns.aaaa', 'dns.cname', 'dns.ns', 'dns.mx.preference', 'dns.mx.mail_exchange', 'dns.ptr.domain_name']
FILTER = 'dns'
DNS_TYPES = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 12: "PTR", 15: "MX", 16: "TXT", 28: "AAAA", 33: "SRV",
             43: "DS", 46: "RRSIG", 48: "DNSKEY", 65: "HTTPS"}

DNS_RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}


def parse(r):
    qid = _1(r, "dns.id")
    if qid is None:
        return []
    resp = _1(r, "dns.flags.response") in ("1", "True", "true")
    qn, qt = _1(r, "dns.qry.name") or "<root>", _int(_1(r, "dns.qry.type"))
    tname = DNS_TYPES.get(qt, f"type {qt}")
    rd = _1(r, "dns.flags.recdesired") in ("1", "True", "true")
    aa = _1(r, "dns.flags.authoritative") in ("1", "True", "true")
    rcode = _int(_1(r, "dns.flags.rcode"), 0)
    nans, nauth = _int(_1(r, "dns.count.answers"), 0), _int(_1(r, "dns.count.auth_rr"), 0)
    names, types = r.get("dns.resp.name") or [], [_int(x) for x in r.get("dns.resp.type") or []]
    # dns.a, dns.ns ... list every section's records in order: the answer section's come first, and
    # how many of each type it holds is counted from its first nans types (the rest is authority/glue)
    inans = types[:nans]
    a_all, aaaa_all, cn_all, ns_all = (r.get(f) or [] for f in ("dns.a", "dns.aaaa", "dns.cname", "dns.ns"))
    n_ns = inans.count(2)
    mx = [f"{p} {x}" for p, x in zip(r.get("dns.mx.preference") or [], r.get("dns.mx.mail_exchange") or [])][:inans.count(15)]
    ptr = (r.get("dns.ptr.domain_name") or [])[:inans.count(12)]
    ans = a_all[:inans.count(1)] + aaaa_all[:inans.count(28)] + ns_all[:n_ns] + mx + ptr
    cname = cn_all[:inans.count(5)]
    ns = ns_all[n_ns:]
    zone = next((names[k] for k in range(nans, min(nans + nauth, len(names))) if k < len(types) and types[k] == 2), None)
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sport, dport = _1(r, "udp.srcport"), _1(r, "udp.dstport")
    if not resp:
        label = f"Query {tname} {qn}{'' if rd else ' · no recursion'}"
        kind = "req"
    elif rcode:
        label = f"Response {DNS_RCODES.get(rcode, rcode)} {qn}"
        kind = "err"
    elif nans:
        label = f"Response {tname} {qn} → {', '.join(cname[:1] + ans[:2])}{' …' if len(ans) > 2 else ''}{' · authoritative' if aa else ''}"
        kind = "rep"
    elif zone:
        label = f"Referral · ask the servers for {zone}"
        kind = "ctl"
    else:
        label = f"Response {tname} {qn} · no answer"
        kind = "rep"
    fields = [("ID", qid), ("Question", f"{qn} {tname}"), ("Recursion desired (RD)", "yes" if rd else "no")]
    if resp:
        fields += [("Recursion available (RA)", "yes" if _1(r, "dns.flags.recavail") in ("1", "True", "true") else "no"),
                   ("Authoritative answer (AA)", "yes" if aa else "no"), ("Response code", f"{DNS_RCODES.get(rcode, rcode)} ({rcode})"),
                   ("Answers", ", ".join(cname + ans) or str(nans)), ("Authority: name servers", f"{zone}: {', '.join(ns[:4])}" if zone else None),
                   ("TTL of the first answer", f"{_1(r, 'dns.resp.ttl')} s" if nans and _1(r, "dns.resp.ttl") else None)]
    fields.append(("UDP ports", f"source {sport}, destination {dport}" if sport else None))
    key = (qid, resp, src, dst, sport, dport)
    return [dict(dkey=key, xkey=None, label=label, kind=kind, fields=fields,
                 data={"id": qid, "resp": resp, "rd": rd, "aa": aa, "rcode": rcode, "nans": nans, "zone": zone, "ns": ns,
                       "qn": qn, "qt": tname, "src_ip": src, "dst_ip": dst, "sport": sport, "dport": dport,
                       "ans": cname + ans})]


def group(msgs, names: Names):
    xs, open_, byq = [], [], {}
    for m in msgs:
        d = m.data
        if not d["resp"]:
            x = next((x for x in reversed(open_) if x.res == d["src_ip"]), None)   # the resolver working for a client
            if x is None:
                x = _X("dns", (d["src_ip"], d["sport"], d["id"]), m.t)
                x.res = d["dst_ip"]
                x.client_q = m
                xs.append(x)
                open_.append(x)
            byq[(d["id"], d["src_ip"], d["sport"], d["dst_ip"])] = x
            x.add(m)
        else:
            x = byq.get((d["id"], d["dst_ip"], d["dport"], d["src_ip"]))
            if x is None:
                continue          # its query is older than the window
            x.add(m)
            if x.client_q.data["src_ip"] == d["dst_ip"] and x.client_q.data["sport"] == d["dport"] and x.client_q.data["id"] == d["id"]:
                x.answer = m
                if x in open_:
                    open_.remove(x)
        for o in list(open_):
            if m.t - o.end > GAP:
                open_.remove(o)
    for x in xs:
        for m in x.msgs:
            m.src = _lane(x, _node(names, m.data["src_ip"]) or m.data["src_ip"], m.data["src_ip"])
            m.dst = _lane(x, _node(names, m.data["dst_ip"]) or m.data["dst_ip"], m.data["dst_ip"])
    return xs


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    cq = x.client_q
    is_client = m is cq or (d["resp"] and d["dst_ip"] == cq.data["src_ip"] and d["id"] == cq.data["id"])
    if not d["resp"]:
        if m is cq and d["rd"]:
            out.append(f"{m.src} asks {m.dst if 'resolver' in m.dst else 'its resolver ' + m.dst} for the {d['qt']} record of {d['qn']}, with Recursion Desired set: "
                       "\"find the whole answer for me\". It is one UDP datagram to port 53.")
        elif m is cq:
            out.append(f"{m.src} asks {m.dst} directly, with Recursion Desired off: the server answers only from what it holds itself.")
        else:
            who = m.src if "resolver" in m.src else f"resolver {m.src}"
            if d["qn"] == "<root>" and d["qt"] == "NS":
                out.append(f"A priming query (RFC 8109): {who} knows the root servers only from its hints file, so before anything "
                           f"else it asks {m.dst} for the current list of root name servers.")
            else:
                out.append(f"The {who} doesn't have the answer cached, so it asks {m.dst} itself. Recursion Desired is "
                           f"{'on' if d['rd'] else 'off'}: {'it forwards the question to another resolver' if d['rd'] else 'an authoritative server answers only for its own zones, or says who to ask next'}.")
            if d["qn"].rstrip(".") != cq.data["qn"].rstrip(".") and cq.data["qn"].rstrip(".").endswith(d["qn"].rstrip(".")):
                out.append(f"It asks for {d['qn']}, not the whole name {cq.data['qn']}: QNAME minimization (RFC 9156) tells each "
                           "server only as much of the name as it needs.")
    else:
        if d["rcode"]:
            out.append(f"The answer is {DNS_RCODES.get(d['rcode'], d['rcode'])}" + {3: ": the name does not exist.", 2: ": the server could not get an answer.",
                                                                                   5: ": the server refuses to answer this source."}.get(d["rcode"], "."))
        elif d["nans"]:
            out.append(f"The answer: {d['qn']} → {', '.join(d['ans'][:4])}." + (" The Authoritative Answer bit is set: this server owns the zone." if d["aa"] else ""))
        elif d["zone"]:
            out.append(f"A referral: this server does not have the answer, but it names the servers for {d['zone']} "
                       f"({', '.join(d['ns'][:3])}{' …' if len(d['ns']) > 3 else ''}). The resolver asks one of them next.")
        else:
            out.append("No records of that type for the name (NOERROR with an empty answer).")
        if is_client:
            subs = [mm for mm in x.msgs if not mm.data["resp"] and mm is not cq]
            took = (m.last - cq.t) * 1000
            out.append(f"Back at the client {_ms(took)} after its query." + (f" The resolver asked {len(subs)} other server question{'s' if len(subs) != 1 else ''} to find it." if subs
                       else " The resolver asked nobody else: the answer came from its cache."))
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    ans = getattr(x, "answer", None)
    subs = [m for m in x.msgs if not m.data["resp"] and m is not x.client_q]
    p = []
    if ans:
        p.append({"text": f"answered in {_ms((ans.last - x.client_q.t) * 1000)}", "tip": "Query to answer, on the client's link"})
        p.append({"text": "from the resolver's cache" if not subs else f"{len(subs)} quer{'y' if len(subs) == 1 else 'ies'} by the resolver",
                  "tone": "ok" if not subs else None})
        if ans.data["rcode"]:
            p.append({"text": DNS_RCODES.get(ans.data["rcode"], str(ans.data["rcode"])), "tone": "bad"})
    else:
        p.append({"text": "no answer yet", "tone": "warn"})
    return p


def title(x) -> str:
    q = x.client_q.data
    return f"{x.client_q.src}: {q['qt']} {q['qn']}"


DESCRIPTOR = Descriptor(
    name="dns",
    title="DNS",
    udp={53: ('dns', 'DNS')},
    tcp={53: ('dns', 'DNS')},
    capture=['port 53'],
    pdu_fields=PDU_FIELDS,
    pdu=[("dns", pdu_dns, 90)],
    ladder=Ladder(name="DNS", how='Look a name up on a client (<code>dig</code> or <code>host</code>)',
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words,
                  pills=pills, title=title),
    presets=['DNS'],
)
