#!/usr/bin/env python3
"""pyite-qlogd: Route 53 Resolver query log records from a VPC's resolver node (sync2:dns; querylog.py starts it).

    pyite-qlogd [--config /etc/pyite/qlog.json] [--server http://api:5001]

cloudsync's nftables table ip r53qlog copies every DNS answer the resolver sends to a client over UDP (source port
53, from the VPC resolver's addresses or an inbound endpoint's) to NFLOG group 4. This reader decodes each answer
and writes one record in AWS's query log format (JSON, version 1.100000: the fields of the Route 53 Developer Guide's
*Values that appear in VPC Resolver query logs* and its example) for every query logging configuration associated
with the VPC, to /var/log/route53resolver/<config id>.log, and sends them to cloudsync on the api node, which puts
them in the configuration's CloudWatch Logs group.

What a record says and how the lab knows it:
  vpc_id, account_id, region  the VPC the resolver address belongs to (an inbound endpoint's: the endpoint's VPC)
  query_*, rcode, answers     decoded from the answer itself (its question and answer sections)
  srcaddr, srcport, transport the client's address and port (the answer's destination), UDP
  srcids.instance             the instance the client's network interface is attached to, when it has one
  srcids.resolver_endpoint    the inbound endpoint the query came in by, or the outbound endpoint the winning
                              forwarding rule sent it through
Like AWS, it logs unique queries only: a repeat of the same name and type from the same address within the first
answer's TTL (the negative TTL of an SOA for NXDOMAIN and NODATA, 60 s when the answer carries no SOA: the lab's
choice) is answered from the cache and not logged. When
cloudsync changes the VPC's resolver (a restart: its cache is empty), that memory starts again.
Not modeled: queries over TCP, the resolver_network_interface id, delivery to S3 or Firehose (written on the node
only). Standard-library Python only: it runs on pyite/host."""
import json
import os
import socket
import struct
import sys
import time
import urllib.request

GROUP = 4
NETLINK_NETFILTER = 12
MSG_PACKET, MSG_CONFIG = (4 << 8) | 0, (4 << 8) | 1          # NFNL_SUBSYS_ULOG
A_CFG_CMD, A_CFG_MODE = 1, 2
A_PAYLOAD = 9
CMD_BIND = 1
COPY_PACKET = 2
LOGDIR = "/var/log/route53resolver"
TYPES = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 12: "PTR", 15: "MX", 16: "TXT", 28: "AAAA", 33: "SRV", 65: "HTTPS",
         255: "ANY"}
CLASSES = {1: "IN", 3: "CH", 255: "ANY"}
NEG_KEEP = 60
RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}


def nlmsg(typ: int, flags: int, seq: int, payload: bytes) -> bytes:
    return struct.pack("=IHHII", 16 + len(payload), typ, flags, seq, 0) + payload


def nlattr(typ: int, data: bytes) -> bytes:
    a = struct.pack("=HH", 4 + len(data), typ) + data
    return a + b"\0" * (-len(a) % 4)


def nfgen(group: int, family: int = 0) -> bytes:
    return struct.pack("=BBH", family, 0, socket.htons(group))


def attrs(b: bytes) -> dict:
    out, i = {}, 0
    while i + 4 <= len(b):
        ln, typ = struct.unpack_from("=HH", b, i)
        if ln < 4:
            break
        out[typ & 0x3FFF] = b[i + 4:i + ln]
        i += (ln + 3) & ~3
    return out


def open_nflog(group: int = GROUP) -> socket.socket:
    s = socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, NETLINK_NETFILTER)
    s.bind((0, 0))
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1 << 20)
    s.send(nlmsg(MSG_CONFIG, 1 | 4, 1, nfgen(group) + nlattr(A_CFG_CMD, struct.pack("B", CMD_BIND) + b"\0" * 3)))
    s.send(nlmsg(MSG_CONFIG, 1 | 4, 2, nfgen(group) + nlattr(A_CFG_MODE, struct.pack(">IBB", 4096, COPY_PACKET, 0))))
    for _ in range(2):
        b = s.recv(65536)
        typ = struct.unpack_from("=H", b, 4)[0]
        if typ == 2 and struct.unpack_from("=i", b, 16)[0] != 0:
            raise OSError(f"NFLOG group {group}: bind failed ({struct.unpack_from('=i', b, 16)[0]})")
    return s


# DNS -----------------------------------------------------------------------------------------------------------------
def name_at(m: bytes, i: int) -> tuple:
    """(name with its final dot, index after it), following compression pointers."""
    labels, end, hops = [], None, 0
    while i < len(m):
        n = m[i]
        if n == 0:
            i += 1
            break
        if n & 0xC0 == 0xC0:
            if i + 1 >= len(m) or hops > 20:
                raise ValueError("bad pointer")
            end = i + 2 if end is None else end
            i, hops = ((n & 0x3F) << 8) | m[i + 1], hops + 1
            continue
        labels.append(m[i + 1:i + 1 + n].decode("ascii", "replace"))
        i += 1 + n
    return (".".join(labels) + "." if labels else "."), (end if end is not None else i)


def rdata_text(m: bytes, typ: int, start: int, ln: int) -> str:
    d = m[start:start + ln]
    if typ == 1 and ln == 4:
        return socket.inet_ntop(socket.AF_INET, d)
    if typ == 28 and ln == 16:
        return socket.inet_ntop(socket.AF_INET6, d)
    if typ in (2, 5, 12):
        return name_at(m, start)[0]
    if typ == 15 and ln > 2:
        return f"{struct.unpack_from('>H', d)[0]} {name_at(m, start + 2)[0]}"
    if typ == 16:
        out, i = [], 0
        while i < len(d):
            out.append('"' + d[i + 1:i + 1 + d[i]].decode("utf-8", "replace") + '"')
            i += 1 + d[i]
        return " ".join(out)
    if typ == 6:
        mname, i = name_at(m, start)
        rname, i = name_at(m, i)
        return f"{mname} {rname} " + " ".join(str(x) for x in struct.unpack_from(">IIIII", m, i))
    return d.hex()


def parse_dns(m: bytes) -> dict:
    """The answer's question, response code, answers and the TTL a cache would keep it for."""
    _, flags, qd, an, ns, _ = struct.unpack_from(">HHHHHH", m)
    if not flags & 0x8000 or qd != 1:
        raise ValueError("not an answer to one question")
    qname, i = name_at(m, 12)
    qtype, qclass = struct.unpack_from(">HH", m, i)
    i += 4
    answers, ttls, neg = [], [], None
    for k in range(an + ns):
        _, i = name_at(m, i)
        typ, cls, ttl, ln = struct.unpack_from(">HHIH", m, i)
        i += 10
        if k < an:
            answers.append({"Rdata": rdata_text(m, typ, i, ln), "Type": TYPES.get(typ, str(typ)),
                            "Class": CLASSES.get(cls, str(cls))})
            ttls.append(ttl)
        elif typ == 6:                                  # negative caching: RFC 2308, the SOA's TTL and MINIMUM
            soa_min = struct.unpack_from(">I", m, i + ln - 4)[0]
            neg = min(ttl, soa_min)
        i += ln
    rcode = flags & 0xF
    # NXDOMAIN or NODATA without an SOA (the resolver may leave it out): the lab's own choice, NEG_KEEP seconds
    keep = min(ttls) if ttls and rcode == 0 else (neg if neg is not None else NEG_KEEP) if rcode in (0, 3) else 0
    return {"query_name": qname, "query_type": TYPES.get(qtype, str(qtype)), "query_class": CLASSES.get(qclass, str(qclass)),
            "rcode": RCODES.get(rcode, str(rcode)), "answers": answers, "keep": keep}


def udp_answer(p: bytes):
    """(resolver address, client address, client port, DNS message) of an IPv4 UDP packet from port 53."""
    if len(p) < 28 or p[0] >> 4 != 4 or p[9] != 17:
        return None
    ihl = (p[0] & 15) * 4
    sport, dport = struct.unpack_from(">HH", p, ihl)
    if sport != 53:
        return None
    return socket.inet_ntoa(p[12:16]), socket.inet_ntoa(p[16:20]), dport, p[ihl + 8:]


# records -------------------------------------------------------------------------------------------------------------
def longest(qname: str, names: dict):
    best = None
    for n in names:
        if (n == "." or qname == n or qname.endswith("." + n)) and (best is None or len(n) > len(best)):
            best = n
    return names[best] if best is not None else ""


class Log:
    def __init__(self, conf: dict) -> None:
        self.conf, self.seen = conf, {}

    def record(self, pkt, now: float) -> list:
        a = udp_answer(pkt)
        if not a:
            return []
        res, client, cport, msg = a
        where = self.conf.get("addrs", {}).get(res)
        if not where:
            return []
        vpc = self.conf["vpcs"].get(where["vpc"])
        if not vpc or not vpc.get("configs"):
            return []
        try:
            d = parse_dns(msg)
        except (ValueError, struct.error, IndexError):
            return []
        key = (where["vpc"], client, d["query_name"], d["query_type"])
        if self.seen.get(key, 0) > now:                # answered from the cache: AWS logs unique queries only
            return []
        self.seen[key] = now + d["keep"]
        if len(self.seen) > 20000:
            self.seen = {k: v for k, v in self.seen.items() if v > now}
        srcids = {}
        inst = self.conf.get("instances", {}).get(client)
        if inst:
            srcids["instance"] = inst
        ep = where.get("endpoint") or longest(d["query_name"], vpc.get("forward", {}))
        if ep:
            srcids["resolver_endpoint"] = ep
        rec = {"version": "1.100000", "account_id": vpc["account"], "region": vpc["region"], "vpc_id": where["vpc"],
               "query_timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now)),
               "query_name": d["query_name"], "query_type": d["query_type"], "query_class": d["query_class"],
               "rcode": d["rcode"], "answers": d["answers"], "srcaddr": client, "srcport": str(cport),
               "transport": "UDP", "srcids": srcids}
        line = json.dumps(rec, separators=(",", ":"))
        return [{"config": c["id"], "name": c.get("name", ""), "dest": c.get("dest", {}), "vpc": where["vpc"],
                 "ts": int(now * 1000), "line": line} for c in vpc["configs"]]


def server_url(argv: list) -> str:
    if "--server" in argv:
        return argv[argv.index("--server") + 1]
    return os.environ.get("CLOUDSYNC_SERVER", "http://api:5001")


def main(argv: list) -> int:
    path = argv[argv.index("--config") + 1] if "--config" in argv else "/etc/pyite/qlog.json"
    server, node = server_url(argv).rstrip("/"), socket.gethostname()
    os.makedirs(LOGDIR, exist_ok=True)
    s = open_nflog()
    s.settimeout(1.0)
    mtime, log, pending, sent = 0.0, None, [], 0.0
    while True:
        now = time.time()
        try:
            m = os.stat(path).st_mtime
            if m != mtime:
                with open(path) as f:
                    conf = json.load(f)
                mtime = m
                # a changed resolver (cloudsync restarts it, its cache empty) forgets what was answered before
                same = log is not None and {k: v.get("resolver") for k, v in log.conf.get("vpcs", {}).items()} == \
                    {k: v.get("resolver") for k, v in conf.get("vpcs", {}).items()}
                log = log if same else Log(conf)
                log.conf = conf
        except (OSError, ValueError):
            pass
        if pending and now - sent >= 2:
            try:
                req = urllib.request.Request(f"{server}/querylogs", data=json.dumps(
                    {"node": node, "records": pending}).encode(), headers={"Content-Type": "application/json"})
                urllib.request.urlopen(req, timeout=5).read()
                pending = []
            except OSError:
                pending = pending[-5000:]               # kept, and in /var/log/route53resolver; sent next time
            sent = now
        try:
            b = s.recv(1 << 16)
        except socket.timeout:
            continue
        i = 0
        while i + 16 <= len(b):
            ln, typ = struct.unpack_from("=IH", b, i)
            if ln < 16:
                break
            if typ == MSG_PACKET and log:
                a = attrs(b[i + 20:i + ln])
                for r in log.record(a.get(A_PAYLOAD, b""), time.time()):
                    with open(f"{LOGDIR}/{r['config']}.log", "a") as f:
                        f.write(r["line"] + "\n")
                    pending.append(r)
            i += (ln + 3) & ~3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
