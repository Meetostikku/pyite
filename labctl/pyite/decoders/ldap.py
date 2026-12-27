"""LDAP (RFC 4511): binds, searches and their results on TCP 389, StartTLS, and LDAPS on 636 seen only as TLS (#1465).

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live show
cards summarize a message (pdu.py) and its ladder (exchanges.py).

The password of a simple bind is never read: `ldap.simple` is in `secrets` and in no field list
(labctl/tests/test_decoders.py checks it). What the ladder says instead is that it was sent, and
whether the connection was encrypted. After StartTLS, or on 636, it sees only TLS records.
"""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _int as _pint, _one, _Pdu

# RFC 4511 §4.2-4.14 protocolOp (the application tags)
OPS = {0: "bindRequest", 1: "bindResponse", 2: "unbindRequest", 3: "searchRequest", 4: "searchResEntry", 5: "searchResDone",
       6: "modifyRequest", 7: "modifyResponse", 8: "addRequest", 9: "addResponse", 10: "delRequest", 11: "delResponse",
       12: "modDNRequest", 13: "modDNResponse", 14: "compareRequest", 15: "compareResponse", 16: "abandonRequest",
       19: "searchResRef", 23: "extendedReq", 24: "extendedResp", 25: "intermediateResponse"}
REQUESTS = {0, 2, 3, 6, 8, 10, 12, 14, 16, 23}
RESULTS = {1, 5, 7, 9, 11, 13, 15, 24}
# RFC 4511 §4.1.9 and Appendix A
CODES = {0: "success", 1: "operationsError", 2: "protocolError", 3: "timeLimitExceeded", 4: "sizeLimitExceeded",
         5: "compareFalse", 6: "compareTrue", 7: "authMethodNotSupported", 8: "strongerAuthRequired", 10: "referral",
         11: "adminLimitExceeded", 13: "confidentialityRequired", 14: "saslBindInProgress", 16: "noSuchAttribute",
         20: "attributeOrValueExists", 32: "noSuchObject", 34: "invalidDNSyntax", 48: "inappropriateAuthentication",
         49: "invalidCredentials", 50: "insufficientAccessRights", 51: "busy", 52: "unavailable", 53: "unwillingToPerform",
         65: "objectClassViolation", 68: "entryAlreadyExists"}
CODE_WORDS = {
    13: "the server requires an encrypted connection first (StartTLS or LDAPS)",
    32: "the base DN does not exist; matchedDN says how much of it does",
    48: "the server refuses this kind of bind, for example a simple bind without TLS",
    49: "wrong DN or password",
    50: "the bound identity may not do this",
    53: "the server will not do it, for example an anonymous or unauthenticated bind it does not allow",
}
SCOPES = {0: "baseObject", 1: "singleLevel", 2: "wholeSubtree"}   # RFC 4511 §4.5.1.2
START_TLS = "1.3.6.1.4.1.1466.20037"                           # RFC 4511 §4.14.1
SECRETS = ["ldap.simple", "ldap.credentials"]


def _filter(r) -> str | None:
    """The search filter, rebuilt from what tshark gives for the simple forms: (a=v), (a=*), and an AND/OR
    of those. Anything else shows the attributes it tests."""
    kinds = [_int(x) for x in r.get("ldap.filter") or []]
    eq = list(zip(r.get("ldap.attributeDesc") or [], r.get("ldap.assertionValue") or []))
    present = r.get("ldap.present") or []
    parts = [f"({a}={v})" for a, v in eq] + [f"({a}=*)" for a in present]
    if not kinds:
        return None
    if kinds[0] in (0, 1) and parts:
        return f"({'&' if kinds[0] == 0 else '|'}{''.join(parts)})"
    if len(parts) == 1:
        return parts[0]
    return " ".join(parts) or None


# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ["ldap.messageID", "ldap.protocolOp", "ldap.name", "ldap.authentication", "ldap.mechanism", "ldap.baseObject",
              "ldap.scope", "ldap.resultCode", "ldap.objectName", "ldap.requestName"]


def pdu_ldap(L: dict) -> dict | None:
    ops = [_pint(x) for x in _all(L, "ldap.protocolOp")]
    op = ops[0] if ops else None
    p = _Pdu(f"LDAP {OPS.get(op, f'op {op}')}")
    p.add("Message ID", _one(L, "ldap.messageID"))
    if op == 0:
        dn = _one(L, "ldap.name")
        auth = _pint(_one(L, "ldap.authentication"))
        p.add("Bind DN", dn or "(anonymous)", tag=True)
        p.add("Method", f"SASL {_one(L, 'ldap.mechanism')}" if auth == 3 else "simple" if auth == 0 else auth, tag=True)
        if auth == 0 and dn:
            p.add("Password", "sent (not shown)", tag=True)
    elif op == 3:
        p.add("Base", _one(L, "ldap.baseObject"), tag=True)
        sc = _pint(_one(L, "ldap.scope"))
        p.add("Scope", SCOPES.get(sc, sc) if sc is not None else "", tag=True)
    elif op == 4:
        p.add("Entry", _one(L, "ldap.objectName"), tag=True)
        if len(ops) > 1:
            p.add("Messages", f"{len(ops)} in this segment")
    elif op == 23:
        n = _one(L, "ldap.requestName")
        p.add("Operation", "StartTLS" if n == START_TLS else n, tag=True)
    if op in RESULTS:
        rc = _pint(_one(L, "ldap.resultCode"))
        p.add("Result", f"{CODES.get(rc, rc)} ({rc})", tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 30.0            # a pause this long on one connection starts a new exchange
FIELDS = ["tcp.srcport", "tcp.dstport", "tcp.seq_raw", *PDU_FIELDS, "ldap.derefAliases", "ldap.sizeLimit", "ldap.filter",
          "ldap.attributeDesc", "ldap.assertionValue", "ldap.present", "ldap.type", "ldap.matchedDN", "ldap.errorMessage",
          "ldap.responseName", "tls.record.content_type", "tls.handshake.type"]
FILTER = "ldap or (tls and (tcp.port == 389 or tcp.port == 636))"
TLS_HS = {1: "ClientHello", 2: "ServerHello", 11: "Certificate", 16: "ClientKeyExchange", 20: "Finished"}


def parse(r):
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sport, dport = _1(r, "tcp.srcport"), _1(r, "tcp.dstport")
    server_port = "636" if "636" in (sport, dport) else "389"
    to_server = dport == server_port
    base = {"src_ip": src, "dst_ip": dst, "sport": sport, "dport": dport, "to_server": to_server,
            "client": (src, sport) if to_server else (dst, dport), "server": dst if to_server else src}
    ops = [_int(x) for x in r.get("ldap.protocolOp") or []]
    if not ops:
        ct = [_int(x) for x in r.get("tls.record.content_type") or []]
        if not ct:
            return []
        hs = [TLS_HS.get(_int(x), f"handshake {x}") for x in r.get("tls.handshake.type") or []]
        label = f"TLS {' + '.join(hs)}" if hs else "TLS application data · encrypted"
        fields = [("Record", "handshake" if 22 in ct else "application data" if 23 in ct else ", ".join(map(str, ct))),
                  ("Handshake", ", ".join(hs) or None), ("Ports", f"{sport} → {dport}")]
        return [dict(dkey=(src, dst, sport, dport, _1(r, "tcp.seq_raw"), tuple(ct)), xkey=None, label=label, kind="ctl",
                     fields=fields, data={**base, "op": None, "tls": True, "hs": hs})]
    out = []
    mids = r.get("ldap.messageID") or []
    codes = [_int(x) for x in r.get("ldap.resultCode") or []]
    entries = r.get("ldap.objectName") or []
    ci = ei = 0
    for i, op in enumerate(ops):
        mid = mids[i] if i < len(mids) else None
        rc = None
        if op in RESULTS and ci < len(codes):
            rc, ci = codes[ci], ci + 1
        entry = None
        if op == 4 and ei < len(entries):
            entry, ei = entries[ei], ei + 1
        d = {**base, "op": op, "mid": mid, "rc": rc, "tls": False, "entry": entry}
        name = OPS.get(op, f"op {op}")
        fields = [("Message ID", mid), ("Operation", f"{name} ({op})")]
        if op == 0:
            dn, auth = _1(r, "ldap.name"), _int(_1(r, "ldap.authentication"))
            d.update(dn=dn, auth=auth, mech=_1(r, "ldap.mechanism"))
            how = f"SASL {d['mech']}" if auth == 3 else "simple"
            label = f"bindRequest {'anonymous' if not dn else dn} · {how}"
            fields += [("Bind DN", dn or "(empty: anonymous)"), ("Method", how),
                       ("Password", "sent in the clear (not shown)" if auth == 0 and dn else None),
                       ("LDAP version", _1(r, "ldap.version"))]
            kind = "req"
        elif op == 3:
            sc = _int(_1(r, "ldap.scope"))
            flt = _filter(r)
            attrs = r.get("ldap.type") or []
            d.update(base_dn=_1(r, "ldap.baseObject"), scope=SCOPES.get(sc, sc), filter=flt, attrs=attrs)
            label = f"searchRequest {d['base_dn'] or '<root>'} · {d['scope']}{' · ' + flt if flt else ''}"
            fields += [("Base DN", d["base_dn"] or "(empty: the root DSE)"), ("Scope", f"{d['scope']} ({sc})"), ("Filter", flt),
                       ("Attributes asked for", ", ".join(attrs) or "all"), ("Size limit", _1(r, "ldap.sizeLimit"))]
            kind = "req"
        elif op == 4:
            label = f"searchResEntry {entry}"
            fields += [("Entry DN", entry), ("Attributes", ", ".join(r.get("ldap.type") or []) or None)]
            kind = "rep"
        elif op == 23:
            n = _1(r, "ldap.requestName")
            d["starttls"] = n == START_TLS
            label = "extendedReq StartTLS" if d["starttls"] else f"extendedReq {n}"
            fields += [("Request name", f"{n} (StartTLS, RFC 4511 §4.14)" if d["starttls"] else n)]
            kind = "req"
        elif op == 2:
            label, kind = "unbindRequest", "ctl"
        elif op in RESULTS:
            label = f"{name} {CODES.get(rc, rc)}"
            fields += [("Result code", f"{CODES.get(rc, rc)} ({rc})"), ("Matched DN", _1(r, "ldap.matchedDN")),
                       ("Diagnostic message", _1(r, "ldap.errorMessage"))]
            kind = "rep" if rc in (0, None) else "err"
        else:
            label, kind = name, "req" if op in REQUESTS else "rep"
        fields.append(("Ports", f"{sport} → {dport}"))
        out.append(dict(dkey=(src, dst, sport, dport, mid, op, entry), xkey=None, label=label, kind=kind, fields=fields, data=d))
    return out


def group(msgs, names: Names):
    # one exchange per TCP connection (client address and port): bind, searches, unbind
    xs = _group(msgs, "ldap", lambda m: m.data["client"])
    for x in xs:
        cli = x.key[0]
        srv = next((m.data["server"] for m in x.msgs), None)
        _lane(x, _node(names, cli) or cli, cli)
        _lane(x, _node(names, srv) or srv, srv)
        for m in x.msgs:
            d = m.data
            m.src = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"])
            m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
        x.ldaps = any(m.data["sport"] == "636" or m.data["dport"] == "636" for m in x.msgs)
    return xs


def _result_of(x, m):
    d = m.data
    want = {0: 1, 3: 5, 23: 24, 6: 7, 8: 9, 10: 11, 12: 13, 14: 15}.get(d["op"])
    return next((o for o in x.msgs if o.t >= m.t and o.data.get("op") == want and o.data.get("mid") == d.get("mid")), None)


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    op = d.get("op")
    if d["tls"]:
        if d["hs"]:
            out.append(f"TLS handshake ({', '.join(d['hs'])}): the client and the directory agree on keys, and the server shows its "
                       "certificate. From here on the ladder sees only encrypted records.")
        else:
            out.append("Encrypted LDAP: binds, searches and passwords inside it can't be read on the wire, which is the point.")
    elif op == 0:
        if not d.get("dn"):
            out.append(f"An anonymous bind: {m.src} identifies as nobody. What it may then read is up to the server's access rules.")
        elif d.get("auth") == 3:
            out.append(f"A SASL bind ({d.get('mech')}) as {d['dn']}: the mechanism decides what crosses the wire.")
        else:
            out.append(f"A simple bind as {d['dn']}: the DN and the password are sent as they are. Without TLS, anyone on the path "
                       "can read the password (RFC 4513 §5.1.2 says to protect it). PYITE never shows the password itself.")
    elif op == 3:
        out.append(f"A search from {d['base_dn'] or 'the root DSE'} with scope {d['scope']}: baseObject reads that one entry, "
                   "singleLevel its children, wholeSubtree everything below it." + (f" The filter {d['filter']} selects entries." if d.get("filter") else ""))
    elif op == 4:
        out.append(f"One entry that matched: {d['entry']}. A search returns each entry as its own message, then searchResDone.")
    elif op == 23 and d.get("starttls"):
        out.append("StartTLS: the client asks to turn this connection into a TLS connection on the same port 389. If the server "
                   "agrees (success), a TLS handshake follows.")
    elif op == 2:
        out.append("Unbind: the client is done and closes the connection. There is no answer.")
    elif op in RESULTS:
        rc = d.get("rc")
        out.append(f"Result {CODES.get(rc, rc)} ({rc})" + (f": {CODE_WORDS[rc]}." if rc in CODE_WORDS else "."))
        if op == 5:
            n = sum(1 for o in x.msgs if o.data.get("op") == 4 and o.data.get("mid") == d.get("mid"))
            out.append(f"{n} entr{'y' if n == 1 else 'ies'} returned for this search.")
    if op in REQUESTS - {2, 16}:
        res = _result_of(x, m)
        out.append(f"Answered {_ms((res.t - m.t) * 1000)} later." if res else "No result was recorded for it.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    p = []
    binds = [m for m in x.msgs if m.data.get("op") == 1]
    if binds:
        rc = binds[-1].data.get("rc")
        p.append({"text": f"bind {CODES.get(rc, rc)}", "tone": "ok" if rc == 0 else "bad"})
    if any(m.data.get("op") == 0 and m.data.get("auth") == 0 and m.data.get("dn") for m in x.msgs):
        p.append({"text": "password in the clear", "tone": "warn", "tip": "A simple bind outside TLS"})
    n = sum(1 for m in x.msgs if m.data.get("op") == 3)
    if n:
        e = sum(1 for m in x.msgs if m.data.get("op") == 4)
        p.append({"text": f"{n} search{'es' if n != 1 else ''}, {e} entr{'y' if e == 1 else 'ies'}"})
    if any(m.data["tls"] for m in x.msgs):
        p.append({"text": "LDAPS" if getattr(x, "ldaps", False) else "StartTLS: encrypted after", "tone": "ok"})
    bad = [m for m in x.msgs if m.data.get("op") in RESULTS and m.data.get("rc") not in (0, None) and m.data.get("op") != 1]
    if bad:
        p.append({"text": CODES.get(bad[-1].data["rc"], str(bad[-1].data["rc"])), "tone": "bad"})
    return p


def title(x) -> str:
    who = next((m.data.get("dn") for m in x.msgs if m.data.get("op") == 0), None)
    return f"{x.lanes[0]} → {x.lanes[1] if len(x.lanes) > 1 else '?'} · {'anonymous' if who == '' else who or 'LDAP'}"


DESCRIPTOR = Descriptor(
    name="ldap",
    title="LDAP",
    tcp={389: ("ldap", "LDAP")},
    capture=["port 389", "tcp port 636"],
    control_ports=["389"],
    pdu_fields=PDU_FIELDS,
    pdu=[("ldap", pdu_ldap, 88)],
    ladder=Ladder(name="LDAP", how="Search the directory from a client (<code>ldapsearch -x</code>) or log in as a directory user",
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words, pills=pills, title=title,
                  aggregator="\x1e"),
    presets=["LDAP"],
    secrets=SECRETS,
    redact=[r"^(\s*simple: ).*$"],
)
