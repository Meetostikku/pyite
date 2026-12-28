"""The decoders added with the protocol descriptors (#1457 #1459 #1465 #1467 #1482): SNMP, Kerberos and
LDAP ladders, syslog and IPFIX/NetFlow streams, and each one's show-card summary, on real captures from
lab containers (labctl/tests/fixtures/decoders/: the pcaps, and what tshark prints for them)."""
import json
from pathlib import Path

import pytest

from pyite import decoders, exchanges as ex, history, pdu, streams

F = Path(__file__).parent / "fixtures" / "decoders"
NAMES = ex.Names({"10.99.77.20": "nms", "10.99.77.10": "r1", "10.99.77.60": "ws1", "10.99.77.50": "kdc1",
                  "10.99.77.40": "ldap1", "10.99.77.30": "logs"})
# the lab's own test passwords in the captures: never in anything the platform shows
PASSWORDS = ["alicelabpass", "labauthpass1", "labprivpass1", "labauthpass2", "labadminpass", "wrongpass"]


def ek(name):
    return [json.loads(line)["layers"] for line in (F / f"{name}.ek.jsonl").read_text().splitlines() if line.strip()]


def cards(name, proto=None):
    out = [pdu.compact(L).get("pdu") for L in ek(name)]
    return [p for p in out if p and (proto is None or p["proto"] == proto)]


def ladder(proto, *files):
    return ex.build(proto, {f: ex.rows_of((F / f"{f}.rows.txt").read_text(), proto) for f in files}, NAMES)


def stream(proto, *files):
    per = {f: streams.rows_of((F / f"{f}.rows.txt").read_text(), proto) for f in files}
    now = max(float(r["frame.time_epoch"][0]) for rs in per.values() for r in rs) + 1
    return streams.build(proto, per, now, 300, {"10.99.77.60": "ws1", "10.99.77.10": "r1"})


def fields(card):
    return dict(card["fields"])


# ---------------------------------------------------------------- capture filters and rings

def test_capture_filters_cover_the_new_ports():
    cp, bulk = history.CP_FILTER.split(" or "), history.BULK_FILTER.split(" or ")
    for c in ["port 88", "port 161", "port 162", "port 389"]:
        assert c in cp, c
    for c in ["port 514", "udp port 2055", "port 4739"]:
        assert c in bulk and c not in cp, c
    assert history.BULK_RING != history.CP_RING


def test_ladders_and_streams_are_apart():
    assert {"snmp", "kerberos", "ldap"} <= set(ex.PROTOS)
    assert set(streams.protos()) == {"syslog", "ipfix"}
    assert not {"syslog", "ipfix"} & set(ex.PROTOS), "one-way streams get no ladder"


# ---------------------------------------------------------------- SNMP

def test_snmp_cards():
    get = cards("snmp", "SNMPv1 GetRequest")[0]
    assert fields(get) == {"Community": "public", "Request ID": "122319565", "Varbinds": "1: sysName.0"}
    bulk = fields(cards("snmp", "SNMPv2c GetBulkRequest")[0])
    assert bulk["Non-repeaters"] == "0" and bulk["Max-repetitions"] == "5" and bulk["Varbinds"] == "1: ifDescr"
    enc = fields(cards("snmp", "SNMPv3 encrypted PDU")[0])
    assert enc["User"] == "opsv3" and enc["Security"] == "authPriv"
    rep = fields(cards("snmp", "SNMPv3 Report")[0])
    assert rep["Varbinds"] == "1: usmStatsUnknownEngineIDs.0"
    assert fields(cards("snmp", "SNMPv3 Response")[0])["Security"] == "authNoPriv"
    v1 = fields(cards("snmp-traps", "SNMPv1 Trap (v1)")[0])
    assert v1["Trap"] == "linkDown" and v1["Enterprise"] == "1.3.6.1.4.1.8072.2.3"
    assert cards("snmp-traps", "SNMPv2c InformRequest")


def test_snmp_ladder_polls():
    poll = next(x for x in ladder("snmp", "snmp", "snmp-traps") if x["title"] == "nms → r1 · SNMP")
    labels = [m["label"] for m in poll["messages"]]
    assert labels[:2] == ["GetRequest sysName.0", "Response sysName.0"]
    assert "Response noSuchName at varbind 1" in labels                       # SNMPv1: the whole request fails
    assert "Response 1.3.6.1.2.1.1.99.0 · noSuchObject" in labels             # v2c: a value in the varbind
    assert "GetBulkRequest ifDescr · up to 5 each" in labels and "Response ifDescr.1 +4" in labels
    assert "Report usmStatsUnknownEngineIDs.0" in labels and "Report usmStatsUnknownUserNames.0" in labels
    assert "SNMPv3 · encrypted (opsv3, authPriv)" in labels
    assert [p["text"] for p in poll["pills"]][:1] == ["17 requests, 16 answered"]   # the wrong community: no answer
    wrong = next(m for m in poll["messages"] if ("Community", "wrongcommunity") in map(tuple, m["fields"]))
    assert any("No answer was recorded" in w for w in wrong["what"])
    assert all(m["src"] in ("nms", "r1") and m["dst"] in ("nms", "r1") for m in poll["messages"])


def test_snmp_ladder_notifications():
    n = next(x for x in ladder("snmp", "snmp-traps") if "notifications" in x["title"])
    assert [m["label"] for m in n["messages"]] == ["SNMPv2-Trap linkDown", "Trap (v1) linkDown", "InformRequest linkUp",
                                                   "Response sysUpTime.0 +2"]
    assert [p["text"] for p in n["pills"]] == ["2 traps", "1 inform, 1 acknowledged"]
    assert n["messages"][0]["src"] == "r1" and n["messages"][0]["dst"] == "nms"


# ---------------------------------------------------------------- Kerberos

def test_kerberos_cards():
    asreq = fields(cards("kerberos", "Kerberos AS-REQ")[0])
    assert asreq == {"Client": "alice@HARBOR.TEST", "Service": "krbtgt/HARBOR.TEST@HARBOR.TEST", "Pre-auth": "none"}
    assert fields(cards("kerberos", "Kerberos KRB-ERROR")[0])["Error"] == "KDC_ERR_PREAUTH_REQUIRED (25)"
    assert fields(cards("kerberos", "Kerberos TGS-REQ")[0])["Service"] == "host/srv1.harbor.test@HARBOR.TEST"
    assert cards("kerberos-tcp", "Kerberos TGS-REP")


def test_kerberos_ladder_udp_and_tcp():
    udp, tcp = ladder("kerberos", "kerberos", "kerberos-tcp")
    labels = [m["label"] for m in udp["messages"]]
    assert labels[:6] == ["AS-REQ alice@HARBOR.TEST", "KRB-ERROR KDC_ERR_PREAUTH_REQUIRED",
                          "AS-REQ alice@HARBOR.TEST · with pre-authentication",
                          "AS-REP · ticket-granting ticket for krbtgt/HARBOR.TEST@HARBOR.TEST",
                          "TGS-REQ for host/srv1.harbor.test@HARBOR.TEST",
                          "TGS-REP · service ticket for host/srv1.harbor.test@HARBOR.TEST"]
    for err in ["KDC_ERR_PREAUTH_FAILED", "KDC_ERR_C_PRINCIPAL_UNKNOWN", "KDC_ERR_S_PRINCIPAL_UNKNOWN"]:
        assert f"KRB-ERROR {err}" in labels
    assert udp["title"] == "ws1 ↔ kdc1 · alice@HARBOR.TEST"
    assert [m["kind"] for m in udp["messages"]][1] == "ctl", "PREAUTH_REQUIRED is the normal first answer, not a failure"
    assert [p["text"] for p in tcp["pills"]][:2] == ["TGT issued", "1 service ticket"]
    assert any("Over TCP" in w for w in tcp["messages"][0]["what"])
    fail = next(m for m in udp["messages"] if m["label"] == "KRB-ERROR KDC_ERR_PREAUTH_FAILED")
    assert any("password is wrong" in w for w in fail["what"])


# ---------------------------------------------------------------- LDAP

def test_ldap_cards():
    bind = [fields(c) for c in cards("ldap", "LDAP bindRequest")]
    assert bind[0] == {"Message ID": "1", "Bind DN": "(anonymous)", "Method": "simple"}
    assert bind[1]["Bind DN"] == "uid=alice,ou=people,dc=harbor,dc=test" and bind[1]["Password"] == "sent (not shown)"
    s = fields(cards("ldap", "LDAP searchRequest")[0])
    assert s["Base"] == "dc=harbor,dc=test" and s["Scope"] == "wholeSubtree"
    assert fields(cards("ldap", "LDAP extendedReq")[0])["Operation"] == "StartTLS"
    assert {fields(c)["Result"] for c in cards("ldap", "LDAP bindResponse")} == {"success (0)", "invalidCredentials (49)"}


def test_ldap_ladder():
    xs = ladder("ldap", "ldap")
    assert len(xs) == 5, "one exchange per connection"
    anon, alice, wrong, nosuch, starttls = xs
    assert [m["label"] for m in anon["messages"]] == ["bindRequest anonymous · simple", "bindResponse success",
                                                      "searchRequest dc=harbor,dc=test · wholeSubtree · (uid=alice)",
                                                      "searchResEntry uid=alice,ou=people,dc=harbor,dc=test",
                                                      "searchResDone success", "unbindRequest"]
    assert [p["text"] for p in alice["pills"]] == ["bind success", "password in the clear", "1 search, 2 entries"]
    assert alice["messages"][2]["label"].endswith("singleLevel · (objectClass=posixAccount)")
    assert [p["text"] for p in wrong["pills"]][0] == "bind invalidCredentials"
    assert "searchResDone noSuchObject" in [m["label"] for m in nosuch["messages"]]
    assert [m["label"] for m in starttls["messages"]][:2] == ["extendedReq StartTLS", "extendedResp protocolError"]
    assert ("Password", "sent in the clear (not shown)") in map(tuple, alice["messages"][0]["fields"])


# ---------------------------------------------------------------- syslog and IPFIX: streams, no ladder

def test_syslog_cards_both_formats():
    c = {}
    for p in cards("syslog"):
        c.setdefault(p["proto"], fields(p))          # the first message of each kind
    assert c["Syslog local7.notice"] == {"Severity": "notice (5)", "Facility": "local7 (23)", "Format": "RFC 3164",
                                         "Host": "ws", "App": "bgpd",
                                         "Message": "%ADJCHANGE: neighbor 10.0.12.2 Down BGP Notification send"}
    assert c["Syslog local7.info"]["Format"] == "RFC 5424" and c["Syslog local7.info"]["MSGID"] == "ADJ"
    assert c["Syslog daemon.crit"]["Message"] == "bgpd state -> down : unexpected read error"   # structured data left out
    assert c["Syslog user.debug"]["Message"] == "a debug line over TCP"      # TCP 514, decoded as syslog


def test_syslog_stream():
    b = stream("syslog", "syslog")
    t = {x["label"]: x["value"] for x in b["tiles"]}
    assert t["messages"] == 13 and t["senders"] == 2 and t["err or worse"] == 3 and t["over TCP"] == 2
    assert t["by severity"] == "emerg 1, crit 1, err 1, warning 1, notice 2, info 6, debug 1"
    assert {k: sum(v) for k, v in b["series"]["lines"].items()} == {"ws1": 12, "10.99.77.61": 1}
    assert b["recent"][0]["msg"] == "a second sender" and b["senders"][0]["node"] == "ws1"


def test_ipfix_cards_v5_v9_v10():
    v5 = fields(cards("flow-v5", "NetFlow v5 export")[0])
    assert v5["Data records"] == "6" and v5["First flow"] == "10.99.77.10 → 10.99.77.20 ICMP type 8 code 0"
    v9 = fields(cards("flow-v9", "NetFlow v9 message")[0])
    assert v9["Templates"] == "1024, 1025, 2048, 2049" and v9["Data records"] == "4"
    ipfix = fields(cards("flow-v10", "IPFIX message")[0])
    assert ipfix["Observation domain"] == "0" and ipfix["Templates"] == "1024, 1025, 2048, 2049"


def test_ipfix_stream_and_lost_records():
    b = stream("ipfix", "flow-v5", "flow-v9", "flow-v10")
    t = {x["label"]: x["value"] for x in b["tiles"]}
    assert t["export packets"] == 11 and t["flow records"] == 30 and t["exporters"] == 1 and t["lost"] == 0
    assert t["templates"] == "1024, 1025, 2048, 2049"
    from pyite.decoders import ipfix
    recs = [{"sender": "r1", "v": 10, "domain": "0", "sequence": s, "records": n} for s, n in ((0, 3), (3, 3), (9, 2))]
    assert ipfix.lost(recs) == 3, "IPFIX counts data records: 6 expected, 9 came"
    v9 = [{"sender": "r1", "v": 9, "domain": "0", "sequence": s, "records": 5} for s in (1, 2, 4)]
    assert ipfix.lost(v9) == 1, "NetFlow v9 counts export packets"


# ---------------------------------------------------------------- no secrets

@pytest.mark.parametrize("name", ["ldap", "snmp", "kerberos", "kerberos-tcp"])
def test_no_password_in_anything_shown(name):
    shown = json.dumps([pdu.compact(L) for L in ek(name)])
    proto = {"ldap": "ldap", "snmp": "snmp"}.get(name, "kerberos")
    shown += json.dumps(ladder(proto, name))
    shown += (F / f"{name}.rows.txt").read_text() + (F / f"{name}.ek.jsonl").read_text()
    for pw in PASSWORDS:
        assert pw not in shown, (name, pw)


def test_full_decode_redacts_secrets():
    text = ("Lightweight Directory Access Protocol\n    bindRequest(1) \"uid=alice\" simple\n        version: 3\n"
            "        name: uid=alice,ou=people,dc=harbor,dc=test\n        authentication: simple (0)\n"
            "            simple: alicelabpass\n"
            "Kerberos\n            cipher: d34dcf00a54a848e\n            padata-value: 301b3019\n")
    out = history.redact(text)
    assert "alicelabpass" not in out and "d34dcf00" not in out and "301b3019" not in out
    assert "            simple: (not shown)" in out and "name: uid=alice" in out


def test_every_descriptor_secret_is_never_asked_of_tshark():
    assert "ldap.simple" in decoders.get("ldap").secrets and "kerberos.cipher" in decoders.get("kerberos").secrets


# ---------------------------------------------------------------- the Streams pane: `views: [streams: …]`

def _views_errs(views):
    import copy
    from pyite import core
    lab = copy.deepcopy(core.find_lab("basics-ethernet-arp"))   # find_lab may cache: change a copy
    lab.data["views"] = views
    return [e for e in core.validate(lab) if "views" in e]


def test_streams_view_validates():
    assert _views_errs([{"timeline": "arp"}, {"streams": ["syslog", "ipfix"]}]) == []
    assert _views_errs([{"streams": "syslog"}]) == []
    assert "not 'snmp'" in _views_errs([{"streams": ["snmp"]}])[0], "SNMP is a ladder, not a stream"
    assert "not with timeline: tcp or runs" in _views_errs([{"timeline": "tcp"}, {"streams": "syslog"}])[0]


def test_streams_answer_carries_the_pane_layout():
    b = stream("syslog", "syslog")
    assert [c[0] for c in b["columns"]] == ["node", "severity", "facility", "app", "msg"] and "logger" in b["how"]
    f = stream("ipfix", "flow-v9")
    assert [c[1] for c in f["columns"]][-1] == "First flow" and f["recent"][0]["first"]
