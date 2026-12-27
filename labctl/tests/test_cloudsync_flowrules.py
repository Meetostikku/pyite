"""The rule that decided each flow log record (V4 Flow logs tab): pyite-flowlogd keeps each record's NFLOG prefixes
beside it ("rules"), cloudsync serves them at /flowlogs-rules/<id>; the record line stays the flow log's fields."""
import importlib.util
import json
import socket
import struct
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CS = REPO / "images/auto/cloudsync"
sys.path.insert(0, str(CS))

from cloudsync import flowlogs  # noqa: E402


def flowlogd():
    spec = importlib.util.spec_from_file_location("flowlogd", CS / "cloudsync/flowlogd.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def tcp(src, dst, sport, dport, flags=0x02, size=60):
    ip = struct.pack(">BBHHHBBH4s4s", 0x45, 0, size, 0, 0, 64, 6, 0, socket.inet_aton(src), socket.inet_aton(dst))
    return ip + struct.pack(">HHIIBBHHH", sport, dport, 0, 0, 0x50, flags, 0, 0, 0)


CONF = {"window": 10, "ports": {
    "eth3": {"eni": "eni-client", "account": "123456789012", "flowlogs": [{"id": "fl-1", "traffic": "ALL"}]},
    "eth1": {"eni": "eni-web", "account": "123456789012", "flowlogs": [{"id": "fl-1", "traffic": "ALL"}]}}}


def by(recs):
    return {(r["eni"], r["line"].split()[12]): r for r in recs}


def test_each_record_keeps_its_deciding_prefix_and_the_line_is_unchanged():
    d = flowlogd()
    f = d.Flows(CONF)
    syn = d.parse_packet(tcp("10.20.1.10", "10.20.11.10", 40001, 22))
    f.seen("sg:eth1:in", "eth3", "eth1", syn, 50.0)          # web1's security group drops it inbound
    f.seen("nacl:acl-1:in:*", "eth3", "eth1", syn, 51.0)     # then (new rules) web1's subnet's network ACL
    r = by(f.records())
    assert r[("eni-web", "REJECT")]["rules"] == {"sg:eth1:in": 1, "nacl:acl-1:in:*": 1}
    assert r[("eni-client", "ACCEPT")]["rules"] == {"acc": 2}      # it left the client: its checks let it through
    assert r[("eni-web", "REJECT")]["line"] == \
        "2 123456789012 eni-web 10.20.1.10 10.20.11.10 40001 22 6 2 120 50 51 REJECT OK"
    assert f.records() == []
    f.seen("nacl:acl-2:out:100", "eth3", "eth1", syn, 60.0)  # dropped on the way out: the source's record only
    (only,) = f.records()
    assert (only["eni"], only["rules"]) == ("eni-client", {"nacl:acl-2:out:100": 1})


def test_rules_served_beside_the_records_and_old_records_still_work():
    flowlogs._logs.clear()
    flowlogs._rules.clear()
    d = {"type": "cloud-watch-logs", "group": "web-flows"}
    flowlogs.receive(json.dumps({"records": [
        {"flowlog": "fl-1", "name": "web", "eni": "e", "end": 9, "dest": d,
         "line": "2 a e s d 1 22 6 1 60 5 9 REJECT OK", "rules": {"sg:eth1:in": 1}},
        {"flowlog": "fl-2", "eni": "e", "end": 7, "dest": d,                       # an older reader: no rules
         "line": "2 a e s d 1 2 6 1 60 5 7 ACCEPT OK"}]}).encode())
    assert flowlogs.get("/flowlogs/web") == (200, "2 a e s d 1 22 6 1 60 5 9 REJECT OK\n")   # unchanged
    code, body = flowlogs.get("/flowlogs-rules/web")
    assert code == 200 and [json.loads(x) for x in body.splitlines()] == [
        {"line": "2 a e s d 1 22 6 1 60 5 9 REJECT OK", "rules": {"sg:eth1:in": 1}}]
    group = [json.loads(x) for x in flowlogs.get("/flowlogs-rules/web-flows")[1].splitlines()]
    assert [(g["line"].split()[11], g["rules"]) for g in group] == [("7", {}), ("9", {"sg:eth1:in": 1})]
    assert flowlogs.get("/flowlogs-rules/fl-none")[0] == 404
    assert "fl-1" in flowlogs.get("/flowlogs")[1]
