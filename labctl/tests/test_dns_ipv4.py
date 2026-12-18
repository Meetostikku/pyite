"""scripts/dns-ipv4.py: AAAA queries get 'no address' locally; the rest are forwarded (Gitea #666)."""
import importlib.util
import struct
from pathlib import Path

spec = importlib.util.spec_from_file_location("dns_ipv4", Path(__file__).parents[2] / "scripts" / "dns-ipv4.py")
dns = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dns)


def query(name, qtype, qid=0x1234):
    q = b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\0"
    return struct.pack("!HHHHHH", qid, 0x0100, 1, 0, 0, 0) + q + struct.pack("!HH", qtype, 1)


def test_qtype_reads_the_question_type():
    assert dns.qtype(query("dl-cdn.alpinelinux.org", 28)) == 28
    assert dns.qtype(query("example.com", 1)) == 1


def test_aaaa_answer_is_noerror_with_no_records_and_echoes_the_question():
    q = query("dl-cdn.alpinelinux.org", 28)
    r = dns.nodata(q)
    qid, flags, qd, an, ns, ar = struct.unpack("!HHHHHH", r[:12])
    assert qid == 0x1234 and flags & 0x8000 and flags & 0x000F == 0   # a response, RCODE 0 (NOERROR)
    assert flags & 0x0100                                            # recursion desired kept
    assert (qd, an, ns, ar) == (1, 0, 0, 0)
    assert r[12:] == q[12:]
