"""Kerberos V5 (RFC 4120): the AS exchange (a ticket-granting ticket for a password) and the TGS exchange
(a service ticket for the TGT), and the KDC's errors by name, on UDP or TCP port 88 (#1467).

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live show
cards summarize a message (pdu.py) and its ladder (exchanges.py).

No secret is ever read: the fields asked of tshark are the message type, names, realms, times, nonce,
encryption type numbers and pre-authentication type numbers. Never the encrypted parts, keys, checksums
or pre-authentication values (`secrets`, checked by labctl/tests/test_decoders.py).
"""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _int as _pint, _one, _Pdu

# RFC 4120 §5.10 (application tags)
MSG_TYPES = {10: "AS-REQ", 11: "AS-REP", 12: "TGS-REQ", 13: "TGS-REP", 14: "AP-REQ", 15: "AP-REP", 30: "KRB-ERROR"}
# RFC 4120 §7.5.9 error codes (the ones a lab meets; others print their number)
ERRORS = {
    6: "KDC_ERR_C_PRINCIPAL_UNKNOWN", 7: "KDC_ERR_S_PRINCIPAL_UNKNOWN", 12: "KDC_ERR_POLICY",
    14: "KDC_ERR_ETYPE_NOSUPP", 18: "KDC_ERR_CLIENT_REVOKED", 23: "KDC_ERR_KEY_EXPIRED", 24: "KDC_ERR_PREAUTH_FAILED",
    25: "KDC_ERR_PREAUTH_REQUIRED", 31: "KRB_AP_ERR_BAD_INTEGRITY", 32: "KRB_AP_ERR_TKT_EXPIRED",
    34: "KRB_AP_ERR_REPEAT", 37: "KRB_AP_ERR_SKEW", 41: "KRB_AP_ERR_MODIFIED", 52: "KRB_ERR_RESPONSE_TOO_BIG",
    60: "KRB_ERR_GENERIC", 68: "KDC_ERR_WRONG_REALM",
}
ERROR_WORDS = {
    6: "the KDC has no such client principal: the user name or realm is wrong",
    7: "the KDC has no such service principal: the service's name (often its host name) is not in the database",
    18: "the client's principal is disabled or locked",
    23: "the client's password has expired",
    24: "pre-authentication failed: the client's encrypted timestamp did not decrypt with the key the KDC holds, so the password is wrong",
    25: "pre-authentication is required: the KDC will not issue a ticket until the client proves it knows the key. "
        "This is the normal first answer to an AS-REQ without pre-authentication; the client asks again with it",
    32: "the ticket has expired",
    37: "the clocks differ by more than the allowed skew (300 seconds by default in MIT Kerberos)",
    68: "the request was for another realm",
}
# IANA Kerberos encryption type numbers (RFC 3961, RFC 3962, RFC 8009, RFC 4757)
ETYPES = {17: "aes128-cts-hmac-sha1-96", 18: "aes256-cts-hmac-sha1-96", 19: "aes128-cts-hmac-sha256-128",
          20: "aes256-cts-hmac-sha384-192", 23: "rc4-hmac", 16: "des3-cbc-sha1"}
# IANA Kerberos pre-authentication and typed data numbers (RFC 4120 §7.5.2, RFC 6113, RFC 6806, RFC 8070)
PADATA = {1: "PA-TGS-REQ", 2: "PA-ENC-TIMESTAMP", 19: "PA-ETYPE-INFO2", 133: "PA-FX-COOKIE", 136: "PA-FX-FAST",
          138: "PA-ENCRYPTED-CHALLENGE", 149: "PA-REQ-ENC-PA-REP", 150: "PA-AS-FRESHNESS"}

SECRETS = ["kerberos.cipher", "kerberos.keyvalue", "kerberos.padata_value", "kerberos.checksum", "kerberos.e_data",
           "kerberos.encryptedTicketData_cipher", "kerberos.encryptedAuthenticator_cipher"]


def _principal(names: list[str], realm: str | None) -> str | None:
    if not names:
        return None
    return "/".join(names) + (f"@{realm}" if realm else "")


def _sname(r) -> list[str]:
    """The service name a message is about. In a TGS-REQ the TGT inside the AP-REQ (krbtgt/REALM) comes first
    and the requested service last: keep the requested one."""
    s = r.get("kerberos.SNameString") or []
    t = _int(_1(r, "kerberos.msg_type"))
    if t == 12 and len(s) > 2 and s[0] == "krbtgt":
        return s[2:]
    return s


# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ["kerberos.msg_type", "kerberos.error_code", "kerberos.CNameString", "kerberos.SNameString", "kerberos.realm",
              "kerberos.crealm", "kerberos.etype", "kerberos.padata_type", "kerberos.till"]


def pdu_kerberos(L: dict) -> dict | None:
    t = _pint(_one(L, "kerberos.msg_type"))
    p = _Pdu(f"Kerberos {MSG_TYPES.get(t, f'type {t}')}")
    realm = _one(L, "kerberos.crealm") or _one(L, "kerberos.realm")
    s = _all(L, "kerberos.SNameString")
    if t == 12 and len(s) > 2 and s[0] == "krbtgt":
        s = s[2:]
    p.add("Client", _principal(_all(L, "kerberos.CNameString"), realm), tag=True)
    p.add("Service", _principal(s, _one(L, "kerberos.realm")), tag=True)
    if t == 30:
        e = _pint(_one(L, "kerberos.error_code"))
        p.add("Error", f"{ERRORS.get(e, e)} ({e})", tag=True)
    pa = [PADATA.get(_pint(x), x) for x in _all(L, "kerberos.padata_type")]
    if t == 10:
        p.add("Pre-auth", "encrypted timestamp" if "PA-ENC-TIMESTAMP" in pa else "none", tag=True)
    et = [ETYPES.get(_pint(x), x) for x in _all(L, "kerberos.etype")]
    if et:
        p.add("Enc types", ", ".join(dict.fromkeys(et)))
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 5.0             # a pause this long starts a new exchange: kinit then kvno is one sign-in
FIELDS = ["tcp.srcport", "tcp.dstport", *PDU_FIELDS, "kerberos.nonce", "kerberos.e_text", "kerberos.stime", "kerberos.kdc_options",
          "kerberos.kvno"]
FILTER = "kerberos"


def parse(r):
    types = [_int(x) for x in r.get("kerberos.msg_type") or []]
    t = types[0] if types else None
    if t not in MSG_TYPES:
        return []
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sport = _1(r, "udp.srcport") or _1(r, "tcp.srcport")
    dport = _1(r, "udp.dstport") or _1(r, "tcp.dstport")
    tcp = bool(_1(r, "tcp.srcport"))
    realm = _1(r, "kerberos.crealm") or _1(r, "kerberos.realm")
    client = _principal(r.get("kerberos.CNameString") or [], realm)
    service = _principal(_sname(r), _1(r, "kerberos.realm"))
    err = _int(_1(r, "kerberos.error_code")) if t == 30 else None
    pa = [_int(x) for x in r.get("kerberos.padata_type") or []]
    preauth = 2 in pa and t == 10
    etypes = list(dict.fromkeys(ETYPES.get(_int(e), str(e)) for e in r.get("kerberos.etype") or []))
    name = MSG_TYPES[t]
    if t == 30:
        label = f"KRB-ERROR {ERRORS.get(err, err)}"
        kind = "ctl" if err == 25 else "err"
    elif t == 10:
        label = f"AS-REQ {client or ''}{' · with pre-authentication' if preauth else ''}".strip()
        kind = "req"
    elif t == 12:
        label = f"TGS-REQ for {service}"
        kind = "req"
    elif t in (11, 13):
        label = f"{name} · {'ticket-granting ticket' if t == 11 else 'service ticket'} for {service or client}"
        kind = "rep"
    else:
        label, kind = name, "ctl"
    fields = [("Message", f"{name} ({t})"), ("Client principal", client), ("Service principal", service),
              ("Realm", _1(r, "kerberos.realm")),
              ("Error", f"{ERRORS.get(err, err)} ({err})" if t == 30 else None),
              ("KDC's text", _1(r, "kerberos.e_text") if t == 30 else None),
              ("Pre-authentication", ", ".join(PADATA.get(x, str(x)) for x in pa) if pa else None),
              ("Encryption types", ", ".join(etypes) or None),
              ("Ticket valid until", _1(r, "kerberos.till")),
              ("Nonce", _1(r, "kerberos.nonce")),
              ("Transport", f"{'TCP' if tcp else 'UDP'}, ports {sport} → {dport}" if sport else None)]
    return [dict(dkey=(src, dst, sport, dport, t, _1(r, "kerberos.nonce"), err), xkey=None, label=label, kind=kind, fields=fields,
                 data={"t": t, "err": err, "client": client, "service": service, "preauth": preauth, "src_ip": src, "dst_ip": dst,
                       "sport": sport, "dport": dport, "tcp": tcp, "etypes": etypes, "kdc": str(dport) == "88",
                       "e_text": _1(r, "kerberos.e_text")})]


def _pair(d) -> tuple:
    """(client address, KDC address): requests go to port 88."""
    return (d["src_ip"], d["dst_ip"]) if d["kdc"] else (d["dst_ip"], d["src_ip"])


def group(msgs, names: Names):
    xs = _group(msgs, "kerberos", lambda m: _pair(m.data))
    for x in xs:
        cli, kdc = x.key
        _lane(x, _node(names, cli) or cli, cli)
        _lane(x, _node(names, kdc) or kdc, kdc)
        for m in x.msgs:
            d = m.data
            m.src = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"])
            m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
        x.user = next((m.data["client"] for m in x.msgs if m.data["t"] == 10 and m.data["client"]), None)
    return xs


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    t = d["t"]
    if t == 10:
        out.append(f"{m.src} asks the KDC's authentication service for a ticket-granting ticket (TGT) for {d['client']}. "
                   "The password itself is never sent (RFC 4120 §3.1).")
        if d["preauth"]:
            out.append("This time it adds pre-authentication: the current time, encrypted with the key made from the user's password "
                       "(PA-ENC-TIMESTAMP). The KDC decrypts it with the key it holds; only someone who knows the password could "
                       "have made it. Its value is not shown here.")
        else:
            out.append("It sends no pre-authentication yet: MIT's kinit asks without it first, and learns from the KDC's answer "
                       "which encryption types and salt to use (PA-ETYPE-INFO2).")
    elif t == 11:
        out.append(f"The AS-REP: a TGT for {d['client'] or 'the client'}, encrypted with the KDC's own key so only the KDC can read it, "
                   "and a session key encrypted with the user's key. The client decrypts the session key with the key made from the "
                   "password the user typed; klist now shows krbtgt/REALM.")
    elif t == 12:
        out.append(f"A TGS-REQ: the client shows its TGT (inside an AP-REQ, with an authenticator made with the session key) "
                   f"and asks for a ticket to {d['service']}. No password is needed any more: this is single sign-on.")
    elif t == 13:
        out.append(f"The TGS-REP: a service ticket for {d['service']}, encrypted with that service's key (in its keytab). The "
                   "client presents it to the service, which reads it without asking the KDC.")
    elif t == 30:
        out.append(f"The KDC refuses with {ERRORS.get(d['err'], d['err'])}: {ERROR_WORDS.get(d['err'], 'see RFC 4120 §7.5.9')}.")
    if d["etypes"] and t in (10, 11, 13):
        out.append(f"Encryption types: {', '.join(d['etypes'])}.")
    if t in (10, 12):
        rep = next((o for o in x.msgs if o.t >= m.t and o.data["t"] in (11, 13, 30) and o.data["dst_ip"] == d["src_ip"]
                    and o.data["dport"] == d["sport"]), None)
        out.append(f"The KDC answered {_ms((rep.t - m.t) * 1000)} later." if rep else "No answer was recorded.")
    if d["tcp"]:
        out.append("Over TCP: each message is preceded by its 4-byte length (RFC 4120 §7.2.2). Clients switch to TCP for messages "
                   "too big for one UDP datagram, or when told to (udp_preference_limit).")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    p = []
    tgt = any(m.data["t"] == 11 for m in x.msgs)
    st = [m.data["service"] for m in x.msgs if m.data["t"] == 13]
    p.append({"text": "TGT issued" if tgt else "no TGT", "tone": "ok" if tgt else None})
    if st:
        p.append({"text": f"{len(st)} service ticket{'s' if len(st) != 1 else ''}"})
    errs = [m for m in x.msgs if m.data["t"] == 30 and m.data["err"] != 25]
    if errs:
        p.append({"text": ERRORS.get(errs[-1].data["err"], str(errs[-1].data["err"])), "tone": "bad"})
    if x.msgs:
        p.append({"text": f"took {_ms((x.end - x.msgs[0].t) * 1000)}", "tip": "First request to last answer"})
    return p


def title(x) -> str:
    who = getattr(x, "user", None)
    return f"{x.lanes[0]} ↔ {x.lanes[1] if len(x.lanes) > 1 else '?'}" + (f" · {who}" if who else "")


DESCRIPTOR = Descriptor(
    name="kerberos",
    title="Kerberos",
    udp={88: ("kerberos", "KRB5")},
    tcp={88: ("kerberos", "KRB5")},
    capture=["port 88"],
    control_ports=["88"],
    pdu_fields=PDU_FIELDS,
    pdu=[("kerberos", pdu_kerberos, 87)],
    ladder=Ladder(name="Kerberos", how="Get a ticket on a client (<code>kinit</code>), then one for a service "
                                       "(<code>kvno</code> or an SSH login)",
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words, pills=pills, title=title,
                  aggregator="\x1e"),
    presets=["Kerberos"],
    secrets=SECRETS,
    redact=[r"^(\s*(?:cipher|keyvalue|padata-value|e-data|checksum): ).*$"],
)
