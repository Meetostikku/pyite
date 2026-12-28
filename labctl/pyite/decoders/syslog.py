"""Syslog: BSD messages (RFC 3164) and the structured format (RFC 5424), over UDP 514 (RFC 5426) or TCP
(RFC 6587, 514 by convention) (#1457).

A one-way bulk stream: no ladder. The recorder keeps it in a ring of its own (ring="bulk",
history.BULK_FILTER, #1482), and streams.py turns it into counters and per-sender charts.
"""
from __future__ import annotations

import re

from ._base import Descriptor, Stream
from ._ladder import _1, _int
from ._pdu import _int as _pint, _one, _Pdu

# RFC 5424 §6.2.1, tables 1 and 2
FACILITIES = {0: "kern", 1: "user", 2: "mail", 3: "daemon", 4: "auth", 5: "syslog", 6: "lpr", 7: "news", 8: "uucp",
              9: "cron", 10: "authpriv", 11: "ftp", 12: "ntp", 13: "security", 14: "console", 15: "clock",
              **{16 + i: f"local{i}" for i in range(8)}}
SEVERITIES = {0: "emerg", 1: "alert", 2: "crit", 3: "err", 4: "warning", 5: "notice", 6: "info", 7: "debug"}
# tshark names TCP 514 "rsh" (its IANA assignment, RFC 6587 §3.3): decode it as syslog
DECODE_AS = ["tcp.port==514,syslog"]


# tshark 4.2 splits only some of a message's parts (its "message id" holds the rest of the line), so the
# message is read here, by the formats' grammars: RFC 5424 §6 (VERSION TIMESTAMP HOSTNAME APP-NAME PROCID MSGID
# STRUCTURED-DATA [MSG]) and RFC 3164 §4.1.2-4.1.3 (TIMESTAMP HOSTNAME TAG[pid]: CONTENT).
RFC5424 = re.compile(r"^(\d{1,2}) (\S+) (\S+) (\S+) (\S+) (\S+) (-|(?:\[(?:[^\]\\]|\\.)*\])+)(?: (.*))?$", re.S)
RFC3164 = re.compile(r"^([A-Z][a-z]{2} [ \d]\d \d\d:\d\d:\d\d) (\S+) ([^:\[\s]+)(?:\[(\d+)\])?: ?(.*)$", re.S)


def parts(msg: str) -> dict:
    """{format, time, host, app, procid, msgid, sd, text} of one message as tshark gives it (syslog.msg)."""
    msg = (msg or "").rstrip("\n")
    m = RFC5424.match(msg)
    if m:
        nil = lambda v: None if v == "-" else v
        return {"format": "RFC 5424", "time": nil(m[2]), "host": nil(m[3]), "app": nil(m[4]), "procid": nil(m[5]),
                "msgid": nil(m[6]), "sd": nil(m[7]), "text": (m[8] or "").lstrip("\ufeff")}
    m = RFC3164.match(msg)
    if m:
        return {"format": "RFC 3164", "time": m[1], "host": m[2], "app": m[3], "procid": m[4], "msgid": None, "sd": None,
                "text": m[5]}
    return {"format": "unknown", "time": None, "host": None, "app": None, "procid": None, "msgid": None, "sd": None, "text": msg}


# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ["syslog.facility", "syslog.level", "syslog.msg"]


def pdu_syslog(L: dict) -> dict | None:
    fac, lev = _pint(_one(L, "syslog.facility")), _pint(_one(L, "syslog.level"))
    m = parts(_one(L, "syslog.msg"))
    p = _Pdu(f"Syslog {FACILITIES.get(fac, fac)}.{SEVERITIES.get(lev, lev)}")
    p.add("Severity", f"{SEVERITIES.get(lev, lev)} ({lev})" if lev is not None else "", tag=True)
    p.add("Facility", f"{FACILITIES.get(fac, fac)} ({fac})" if fac is not None else "")
    p.add("Format", m["format"])
    p.add("Host", m["host"], tag=True)
    p.add("App", m["app"], tag=True)
    p.add("MSGID", m["msgid"])
    t = m["text"]
    p.add("Message", t[:80] + ("…" if len(t) > 80 else ""), tag=True)
    return p.out()


# ---------------------------------------------------------------- stream (streams.py)
STREAM_FIELDS = ["frame.len", "ip.src", "ipv6.src", "udp.srcport", "tcp.srcport", *PDU_FIELDS]


def record(r) -> list[dict]:
    """One message per row (a TCP segment may carry several: each gets its own record)."""
    levels = r.get("syslog.level") or []
    if not levels:
        return []
    src = _1(r, "ip.src") or _1(r, "ipv6.src")
    out = []
    facs, msgs = r.get("syslog.facility") or [], r.get("syslog.msg") or []
    for i, lev in enumerate(levels):
        n = _int(lev)
        m = parts(msgs[i] if i < len(msgs) else "")
        out.append({"sender": src, "severity": SEVERITIES.get(n, str(n)), "sev": n,
                    "facility": FACILITIES.get(_int(facs[i]) if i < len(facs) else None, ""),
                    "host": m["host"], "app": m["app"], "msgid": m["msgid"], "msg": m["text"][:200],
                    "format": m["format"], "tcp": bool(_1(r, "tcp.srcport")),
                    "size": (_int(_1(r, "frame.len")) or 0) // max(1, len(levels))})
    return out


def tiles(recs: list[dict], window: float) -> list[dict]:
    senders = {r["sender"] for r in recs}
    bad = [r for r in recs if r["sev"] is not None and r["sev"] <= 3]
    by = {}
    for r in recs:
        by[r["severity"]] = by.get(r["severity"], 0) + 1
    order = [s for s in SEVERITIES.values() if s in by]
    return [{"label": "messages", "value": len(recs)},
            {"label": "senders", "value": len(senders)},
            {"label": "per second", "value": round(len(recs) / window, 2) if window else 0,
             "tip": "Since the first message shown, at most the last 5 minutes"},
            {"label": "err or worse", "value": len(bad), "tip": "Severity 0–3: emerg, alert, crit, err (RFC 5424)"},
            {"label": "by severity", "value": ", ".join(f"{s} {by[s]}" for s in order) or "none"},
            {"label": "over TCP", "value": sum(1 for r in recs if r["tcp"])}]


DESCRIPTOR = Descriptor(
    name="syslog",
    title="Syslog",
    udp={514: ("syslog", "Syslog")},   # TCP 514 is tshark's "rsh" unless decoded as syslog (decode_as)
    capture=["port 514"],
    ring="bulk",
    control_ports=["514"],
    pdu_fields=PDU_FIELDS,
    pdu=[("syslog", pdu_syslog, 86)],
    stream=Stream(name="Syslog", fields=STREAM_FIELDS, filter="syslog", record=record, tiles=tiles, decode_as=DECODE_AS,
                  columns=[("node", "From"), ("severity", "Severity"), ("facility", "Facility"), ("app", "App"),
                           ("msg", "Message")],
                  how="Send a message from a node (<code>logger -n &lt;collector&gt; -p local7.err \"test\"</code>) "
                      "or make one happen, such as a BGP session reset"),
    presets=["Syslog", "Syslog TCP"],
    decode_as=DECODE_AS,
)
