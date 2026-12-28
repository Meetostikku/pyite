"""SNMP (RFC 3416 PDUs, RFC 3412/3414 SNMPv3 header): polls to the agent on 161, traps and informs to the
manager on 162, over UDP (RFC 3417) or TCP (RFC 3430).

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live show
cards summarize a packet (pdu.py, #1457) and its request/reply ladder (exchanges.py, #1459).

What is shown: the version, the community of v1 and v2c (it travels in the clear, which is the lesson
of snmp-v3), the v3 user, security level and engine ID, the PDU type, request ID, error status, GetBulk's
non-repeaters and max-repetitions, the trap's OID and the varbinds' names. An encrypted v3 PDU is shown
as encrypted: nothing inside it is read.
"""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._ladder import Names, _1, _Msg, _X, _group, _int, _lane, _ms, _node
from ._pdu import _all, _int as _pint, _list, _one, _Pdu

# RFC 3416 §3 PDUs (the context-specific tag tshark gives as snmp.data); v1's Trap-PDU is RFC 1157 §4.1.6
PDU_TYPES = {0: "GetRequest", 1: "GetNextRequest", 2: "Response", 3: "SetRequest", 4: "Trap (v1)", 5: "GetBulkRequest",
             6: "InformRequest", 7: "SNMPv2-Trap", 8: "Report"}
REQUESTS = {0, 1, 3, 5, 6}
VERSIONS = {0: "v1", 1: "v2c", 3: "v3"}            # msgVersion values, RFC 3584 §2 / RFC 3412 §6
# RFC 3416 §3 error-status
ERRORS = {0: "noError", 1: "tooBig", 2: "noSuchName", 3: "badValue", 4: "readOnly", 5: "genErr", 6: "noAccess",
          7: "wrongType", 8: "wrongLength", 9: "wrongEncoding", 10: "wrongValue", 11: "noCreation",
          12: "inconsistentValue", 13: "resourceUnavailable", 14: "commitFailed", 15: "undoFailed",
          16: "authorizationError", 17: "notWritable", 18: "inconsistentName"}
# RFC 1157 §4.1.6 generic-trap
GENERIC_TRAPS = {0: "coldStart", 1: "warmStart", 2: "linkDown", 3: "linkUp", 4: "authenticationFailure",
                 5: "egpNeighborLoss", 6: "enterpriseSpecific"}
# Names of the objects labs use most, longest prefix first when matched. SNMPv2-MIB (RFC 3418), IF-MIB
# (RFC 2863), SNMP-USER-BASED-SM-MIB usmStats (RFC 3414 §5), BGP4-MIB (RFC 4273), OSPF-TRAP-MIB (RFC 4750).
OIDS = {
    "1.3.6.1.2.1.1.1": "sysDescr", "1.3.6.1.2.1.1.2": "sysObjectID", "1.3.6.1.2.1.1.3": "sysUpTime",
    "1.3.6.1.2.1.1.4": "sysContact", "1.3.6.1.2.1.1.5": "sysName", "1.3.6.1.2.1.1.6": "sysLocation",
    "1.3.6.1.2.1.2.2.1.1": "ifIndex", "1.3.6.1.2.1.2.2.1.2": "ifDescr", "1.3.6.1.2.1.2.2.1.3": "ifType",
    "1.3.6.1.2.1.2.2.1.4": "ifMtu", "1.3.6.1.2.1.2.2.1.5": "ifSpeed", "1.3.6.1.2.1.2.2.1.6": "ifPhysAddress",
    "1.3.6.1.2.1.2.2.1.7": "ifAdminStatus", "1.3.6.1.2.1.2.2.1.8": "ifOperStatus", "1.3.6.1.2.1.2.2.1.10": "ifInOctets",
    "1.3.6.1.2.1.2.2.1.16": "ifOutOctets", "1.3.6.1.2.1.31.1.1.1.1": "ifName", "1.3.6.1.2.1.31.1.1.1.6": "ifHCInOctets",
    "1.3.6.1.2.1.31.1.1.1.10": "ifHCOutOctets", "1.3.6.1.2.1.31.1.1.1.15": "ifHighSpeed", "1.3.6.1.2.1.31.1.1.1.18": "ifAlias",
    "1.3.6.1.6.3.1.1.4.1": "snmpTrapOID", "1.3.6.1.6.3.1.1.5.1": "coldStart", "1.3.6.1.6.3.1.1.5.2": "warmStart",
    "1.3.6.1.6.3.1.1.5.3": "linkDown", "1.3.6.1.6.3.1.1.5.4": "linkUp", "1.3.6.1.6.3.1.1.5.5": "authenticationFailure",
    "1.3.6.1.6.3.15.1.1.1": "usmStatsUnsupportedSecLevels", "1.3.6.1.6.3.15.1.1.2": "usmStatsNotInTimeWindows",
    "1.3.6.1.6.3.15.1.1.3": "usmStatsUnknownUserNames", "1.3.6.1.6.3.15.1.1.4": "usmStatsUnknownEngineIDs",
    "1.3.6.1.6.3.15.1.1.5": "usmStatsWrongDigests", "1.3.6.1.6.3.15.1.1.6": "usmStatsDecryptionErrors",
    "1.3.6.1.2.1.15.3.1.2": "bgpPeerState", "1.3.6.1.2.1.15.0.1": "bgpEstablished",
    "1.3.6.1.2.1.15.0.2": "bgpBackwardTransition", "1.3.6.1.2.1.14.16.2.2": "ospfNbrStateChange",
    "1.3.6.1.2.1.14.16.2.16": "ospfIfStateChange",
}
_BY_LEN = sorted(OIDS, key=len, reverse=True)
# RFC 3414 §3.2 step 7 and §4: a Report carrying one of these usmStats counters says why a request was refused
USM_REPORT = {
    "usmStatsUnknownEngineIDs": "discovery: the manager did not know the agent's engine ID yet, so the agent tells it (RFC 3414 §4)",
    "usmStatsUnknownUserNames": "the agent has no such user",
    "usmStatsUnsupportedSecLevels": "the user is not allowed that security level",
    "usmStatsWrongDigests": "the authentication digest is wrong: a wrong auth password or protocol",
    "usmStatsNotInTimeWindows": "outside the 150-second time window (RFC 3414 §2.2.3): the clocks or boots counters differ",
    "usmStatsDecryptionErrors": "the agent could not decrypt it: a wrong privacy password or protocol",
}


def oid_name(oid: str) -> str:
    """1.3.6.1.2.1.2.2.1.2.3 -> ifDescr.3 (the object's name, then its index), else the OID as it is."""
    for p in _BY_LEN:
        if oid == p or oid.startswith(p + "."):
            return OIDS[p] + oid[len(p):]
    return oid


def _level(auth: str, crypt: str) -> str:
    a, c = auth in ("1", "True", "true"), crypt in ("1", "True", "true")
    return "authPriv" if a and c else "authNoPriv" if a else "noAuthNoPriv"


# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ["snmp.version", "snmp.msgVersion", "snmp.data", "snmp.community", "snmp.request_id", "snmp.error_status",
              "snmp.error_index", "snmp.non_repeaters", "snmp.max_repetitions", "snmp.name", "snmp.msgUserName",
              "snmp.v3.flags.auth", "snmp.v3.flags.crypt", "snmp.v3.flags.report", "snmp.encryptedPDU",
              "snmp.enterprise", "snmp.generic_trap", "snmp.specific_trap"]


def pdu_snmp(L: dict) -> dict | None:
    v = _pint(_one(L, "snmp.version") or _one(L, "snmp.msgVersion"))
    ver = VERSIONS.get(v, f"version {v}")
    enc = bool(_one(L, "snmp.encryptedPDU"))
    t = _pint(_one(L, "snmp.data"))
    p = _Pdu(f"SNMP{ver} " + ("encrypted PDU" if enc and t is None else PDU_TYPES.get(t, f"PDU {t}")))
    if v == 3:
        p.add("User", _one(L, "snmp.msgUserName") or "(none)", tag=True)
        p.add("Security", _level(_one(L, "snmp.v3.flags.auth"), _one(L, "snmp.v3.flags.crypt")), tag=True)
    else:
        p.add("Community", _one(L, "snmp.community"), tag=True)
    if enc and t is None:
        p.add("PDU", "encrypted (authPriv): its type and varbinds can't be read", tag=True)
        return p.out()
    p.add("Request ID", _one(L, "snmp.request_id"))
    names = [oid_name(o) for o in _all(L, "snmp.name")]
    if t == 4:
        g = _pint(_one(L, "snmp.generic_trap"))
        p.add("Trap", GENERIC_TRAPS.get(g, g) if g != 6 else f"enterpriseSpecific {_one(L, 'snmp.specific_trap')}", tag=True)
        p.add("Enterprise", _one(L, "snmp.enterprise"))
    elif t in (6, 7) and len(names) > 1:
        oids = _all(L, "snmp.name")
        i = next((k for k, o in enumerate(oids) if o.startswith("1.3.6.1.6.3.1.1.4.1")), None)
        p.add("Trap", "see varbinds" if i is None else "snmpTrapOID", tag=True)
    if t == 5:
        p.add("Non-repeaters", _one(L, "snmp.non_repeaters"), tag=True)
        p.add("Max-repetitions", _one(L, "snmp.max_repetitions"), tag=True)
    err = _pint(_one(L, "snmp.error_status"))
    if t == 2 or err:
        p.add("Error", f"{ERRORS.get(err, err)}" + (f" (varbind {_one(L, 'snmp.error_index')})" if err else ""), tag=bool(err))
    p.add("Varbinds", f"{len(names)}: {_list(names, 2)}" if names else "none", tag=True)
    return p.out()


# ---------------------------------------------------------------- ladder (exchanges.py)
GAP = 10.0            # a pause this long starts a new exchange: one walk is many requests close together
FIELDS = ["tcp.srcport", "tcp.dstport"] + PDU_FIELDS + ["snmp.msgAuthoritativeEngineID", "snmp.msgID", "snmp.agent_addr",
                                                        "snmp.value.int", "snmp.value.oid", "snmp.value.counter",
                                                        "snmp.value.timeticks", "snmp.noSuchObject", "snmp.noSuchInstance",
                                                        "snmp.endOfMibView"]
FILTER = "snmp"


def parse(r):
    v = _int(_1(r, "snmp.version") or _1(r, "snmp.msgVersion"))
    if v is None:
        return []
    t = _int(_1(r, "snmp.data"))
    enc = bool(_1(r, "snmp.encryptedPDU"))
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sport = _1(r, "udp.srcport") or _1(r, "tcp.srcport")
    dport = _1(r, "udp.dstport") or _1(r, "tcp.dstport")
    tcp = bool(_1(r, "tcp.srcport"))
    ver = VERSIONS.get(v, f"v{v}")
    rid = _1(r, "snmp.request_id") if not enc else _1(r, "snmp.msgID")
    oids = r.get("snmp.name") or []
    names = [oid_name(o) for o in oids]
    err, eidx = _int(_1(r, "snmp.error_status"), 0), _int(_1(r, "snmp.error_index"), 0)
    user = _1(r, "snmp.msgUserName")
    level = _level(_1(r, "snmp.v3.flags.auth") or "", _1(r, "snmp.v3.flags.crypt") or "") if v == 3 else None
    report_flag = (_1(r, "snmp.v3.flags.report") or "") in ("1", "True", "true")
    missing = len(r.get("snmp.noSuchObject") or []) + len(r.get("snmp.noSuchInstance") or [])
    end = len(r.get("snmp.endOfMibView") or [])
    if enc and t is None:
        kind = "ctl"
        label = f"SNMPv3 · encrypted ({user or 'user'}, authPriv)"
        pname = "encrypted"
    else:
        pname = PDU_TYPES.get(t, f"PDU {t}")
        kind = "req" if t in REQUESTS else "rep" if t == 2 else "err" if t == 8 else "ctl"
        if t == 2 and (err or missing):
            kind = "err"
        what = names[0] + (f" +{len(names) - 1}" if len(names) > 1 else "") if names else ""
        if t == 5:
            what = f"{what} · up to {_1(r, 'snmp.max_repetitions')} each"
        if t == 4:
            g = _int(_1(r, "snmp.generic_trap"))
            what = GENERIC_TRAPS.get(g, str(g)) if g != 6 else f"enterpriseSpecific {_1(r, 'snmp.specific_trap')}"
        if t in (6, 7):
            vals = r.get("snmp.value.oid") or []      # the first OID value is snmpTrapOID.0's: the event
            trap = oid_name(vals[0]) if vals else None
            what = trap or what
        if t == 2 and err:
            what = f"{ERRORS.get(err, err)} at varbind {eidx}"
        elif t == 2 and missing:
            what = f"{what} · noSuchObject" if len(r.get("snmp.noSuchObject") or []) else f"{what} · noSuchInstance"
        elif t == 2 and end:
            what = f"{what} · endOfMibView"
        elif t == 8:
            what = names[0] if names else "Report"
        label = f"{pname} {what}".strip()
    fields = [("Version", f"SNMP{ver}" + (" over TCP" if tcp else "")),
              ("Community", _1(r, "snmp.community") if v != 3 else None),
              ("User", user if v == 3 else None), ("Security level", level),
              ("Authoritative engine ID", _1(r, "snmp.msgAuthoritativeEngineID") if v == 3 else None),
              ("PDU", f"{pname} ({t})" if t is not None else "encrypted: its type and contents can't be read without the privacy key"),
              ("Request ID", None if enc else _1(r, "snmp.request_id")), ("Message ID (v3)", _1(r, "snmp.msgID") if v == 3 else None),
              ("Non-repeaters", _1(r, "snmp.non_repeaters") if t == 5 else None),
              ("Max-repetitions", _1(r, "snmp.max_repetitions") if t == 5 else None),
              ("Error status", f"{ERRORS.get(err, err)} ({err})" if t == 2 else None),
              ("Error index", str(eidx) if t == 2 and err else None),
              ("Agent address (v1 trap)", _1(r, "snmp.agent_addr") if t == 4 else None),
              ("Varbinds", f"{len(names)}: " + ", ".join(names[:6]) + (" …" if len(names) > 6 else "") if names else None),
              ("Ports", f"source {sport}, destination {dport}" if sport else None)]
    # a request and its response carry the same request ID (RFC 3416 §4.1); a v3 Report answers the msgID
    key_id = rid
    return [dict(dkey=(src, dst, sport, dport, t, key_id), xkey=None, label=label, kind=kind, fields=fields,
                 data={"v": v, "t": t, "enc": enc, "rid": key_id, "src_ip": src, "dst_ip": dst, "sport": sport, "dport": dport,
                       "names": names, "err": err, "eidx": eidx, "missing": missing, "end": end, "user": user, "level": level,
                       "report": report_flag, "tcp": tcp, "maxrep": _int(_1(r, "snmp.max_repetitions")),
                       "trap": label.split(" ", 1)[1] if t in (4, 6, 7) and " " in label else None})]


def _manager_side(d) -> tuple:
    """(manager address, agent address) of a message, by its ports: polls go to the agent's 161, notifications
    to the manager's 162 (RFC 3417 §3). An encrypted v3 PDU has no readable type, so ports are all there is."""
    sp, dp = str(d["sport"]), str(d["dport"])
    if dp == "161" or sp == "162":
        return d["src_ip"], d["dst_ip"]
    if sp == "161" or dp == "162":
        return d["dst_ip"], d["src_ip"]
    if d["t"] in REQUESTS:
        return d["src_ip"], d["dst_ip"]
    return d["dst_ip"], d["src_ip"]


def group(msgs, names: Names):
    # one exchange per manager-agent pair: a walk of a hundred GetNexts is one ladder, and the next walk
    # after a pause is the next exchange
    xs = _group(msgs, "snmp", lambda m: _manager_side(m.data))
    for x in xs:
        mgr, agent = x.key
        _lane(x, _node(names, mgr) or mgr, mgr)
        _lane(x, _node(names, agent) or agent, agent)
        for m in x.msgs:
            d = m.data
            m.src = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"])
            m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
        x.notify = all("162" in (str(m.data["sport"]), str(m.data["dport"])) for m in x.msgs)
    return xs


def _answer(x, m):
    d = m.data
    return next((o for o in x.msgs if o.t >= m.t and o is not m and o.data["rid"] == d["rid"]
                 and o.data["src_ip"] == d["dst_ip"] and o.data["t"] in (2, 8, None)), None)


def words(x, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    t = d["t"]
    if d["enc"] and t is None:
        out.append(f"An SNMPv3 message at authPriv: the user ({d['user']}) and the engine ID are readable in the header, but the "
                   "PDU itself is encrypted with the user's privacy key (AES, RFC 3826), so neither the request nor the values "
                   "can be read on the wire. It is also signed with the authentication key (RFC 3414 §6, RFC 7860).")
    elif t == 0:
        out.append(f"A GetRequest: {m.src} asks {m.dst} for the current value of each object it names ({', '.join(d['names'][:3])}). "
                   "Each object is named by its OID and an index, the instance (sysName.0: the one sysName).")
    elif t == 1:
        out.append(f"A GetNextRequest: \"the object that comes after {d['names'][0] if d['names'] else 'this OID'}\" in the agent's tree. "
                   "snmpwalk sends one per row, each starting from the last answer, so a table of N rows takes N round trips.")
    elif t == 5:
        out.append(f"A GetBulkRequest (SNMPv2c and later, RFC 3416 §4.2.3): up to {d['maxrep']} next objects for each OID in one "
                   "reply. Max-repetitions trades fewer round trips for bigger replies: snmpbulkwalk asks 10 at a time by default.")
    elif t == 3:
        out.append("A SetRequest: the manager writes a value. Only a community or user with write access may do this.")
    elif t == 2 and str(d["sport"]) == "162":
        out.append(f"The manager acknowledges the inform. Without this Response the agent would send the inform again (RFC 3416 §4.2.7).")
    elif t == 2:
        if d["err"]:
            out.append(f"The agent answers with error-status {ERRORS.get(d['err'], d['err'])} for varbind {d['eidx']}. "
                       + ("In SNMPv1 a missing object is an error that fails the whole request (RFC 1157 §4.1.2)." if d["err"] == 2 and d["v"] == 0 else ""))
        elif d["missing"]:
            out.append("The agent answers noError but marks the object noSuchObject or noSuchInstance: since SNMPv2 a missing "
                       "object is a value in the varbind, so the others in the same request still get their answers (RFC 3416 §4.2.1).")
        elif d["end"]:
            out.append("endOfMibView: there is nothing after this OID in the agent's view. A walk stops here.")
        else:
            out.append(f"The agent's Response: the same request ID, with a value for each of the {len(d['names'])} object"
                       f"{'s' if len(d['names']) != 1 else ''} ({', '.join(d['names'][:3])}{' …' if len(d['names']) > 3 else ''}).")
    elif t == 8:
        why = next((v for k, v in USM_REPORT.items() if d["names"] and d["names"][0].startswith(k)), None)
        out.append(f"A Report from the agent's security module: {why or 'it refused the request'}.")
    elif t == 4:
        out.append(f"An SNMPv1 Trap from {m.src} to the manager on port 162: {d['trap']}. Nothing acknowledges a trap: if it "
                   "is lost, the manager never knows (RFC 3416 §4.2.6 says the same of SNMPv2 traps).")
    elif t == 7:
        out.append(f"An SNMPv2 trap: {d['trap'] or 'a notification'}. Its first varbinds are sysUpTime.0 and snmpTrapOID.0, which "
                   "names the event; the rest describe it (for linkDown, the interface's ifIndex, ifAdminStatus, ifOperStatus). "
                   "No acknowledgment comes back.")
    elif t == 6:
        out.append(f"An InformRequest: a notification ({d['trap'] or 'an event'}) that the manager must acknowledge with a Response. "
                   "If none comes back the agent sends it again: informs survive a lost packet, traps don't.")
    if t in REQUESTS and t != 6:
        a = _answer(x, m)
        if a:
            out.append(f"Answered {_ms((a.t - m.t) * 1000)} later.")
        else:
            out.append("No answer was recorded: a wrong community, an unknown user or an unreachable agent all look like this; "
                       "an SNMPv1 or v2c agent stays silent rather than say the community is wrong.")
    if d["v"] != 3 and not d["enc"]:
        out.append("The community string travels in the clear in SNMPv1 and v2c: anyone on the path can read it. SNMPv3 with "
                   "authPriv signs and encrypts instead (RFC 3414).")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def pills(x):
    p = []
    reqs = [m for m in x.msgs if m.data["t"] in REQUESTS - {6}]
    if getattr(x, "notify", False):
        traps = [m for m in x.msgs if m.data["t"] in (4, 7)]
        informs = [m for m in x.msgs if m.data["t"] == 6]
        acks = [m for m in x.msgs if m.data["t"] == 2]
        if traps:
            p.append({"text": f"{len(traps)} trap{'s' if len(traps) != 1 else ''}", "tip": "Not acknowledged"})
        if informs:
            p.append({"text": f"{len(informs)} inform{'s' if len(informs) != 1 else ''}, {len(acks)} acknowledged",
                      "tone": None if len(acks) >= len(informs) else "warn"})
        return p
    answered = [m for m in reqs if _answer(x, m)]
    p.append({"text": f"{len(reqs)} request{'s' if len(reqs) != 1 else ''}, {len(answered)} answered",
              "tone": None if len(answered) == len(reqs) else "warn"})
    if reqs and answered:
        p.append({"text": f"took {_ms((x.end - x.msgs[0].t) * 1000)}", "tip": "First request to last answer"})
    vb = sum(len(m.data["names"]) for m in x.msgs if m.data["t"] == 2)
    if vb:
        p.append({"text": f"{vb} varbind{'s' if vb != 1 else ''} returned"})
    errs = [m for m in x.msgs if m.data["t"] == 8 or (m.data["t"] == 2 and (m.data["err"] or m.data["missing"]))]
    if errs:
        p.append({"text": f"{len(errs)} error{'s' if len(errs) != 1 else ''} or report{'s' if len(errs) != 1 else ''}", "tone": "bad"})
    lv = next((m.data["level"] for m in x.msgs if m.data["level"]), None)
    if lv:
        p.append({"text": lv})
    return p


def title(x) -> str:
    mgr, agent = x.lanes[0], x.lanes[1] if len(x.lanes) > 1 else "?"
    return f"{agent} → {mgr} · notifications" if getattr(x, "notify", False) else f"{mgr} → {agent} · SNMP"


DESCRIPTOR = Descriptor(
    name="snmp",
    title="SNMP",
    udp={161: ("snmp", "SNMP"), 162: ("snmp", "SNMP")},
    tcp={161: ("snmp", "SNMP"), 162: ("snmp", "SNMP")},
    capture=["port 161", "port 162"],
    control_ports=["161", "162"],
    pdu_fields=PDU_FIELDS,
    pdu=[("snmp", pdu_snmp, 85)],
    ladder=Ladder(name="SNMP", how="Poll an agent from the manager (<code>snmpget</code>, <code>snmpwalk</code>, "
                                   "<code>snmpbulkwalk</code>) or make it send a trap",
                  fields=FIELDS, filter=FILTER, gap=GAP, parse=parse, group=group, words=words, pills=pills, title=title,
                  aggregator="\x1e"),
    presets=["SNMP"],
)
