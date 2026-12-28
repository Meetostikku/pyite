#!/usr/bin/env python3
"""pyite-flowlogd: VPC flow log records from a cloudsync VPC router (sync2:inspect; cloudsync's flowlogs.py starts it).

    pyite-flowlogd [--config /etc/pyite/flowlog.json] [--server http://api:5001]

The router's nftables rules copy the first bytes of each packet to NFLOG group 2: every packet that got through, from
cloudsync's table inet flowlog ("acc"), and every packet a security group or a network ACL dropped, from the rule that
dropped it ("sg:<port>:<in|out>", "nacl:<acl>:<in|out>:<rule>"). This reader counts them per network interface and
5-tuple, and at the end of each window (the config's `window`, this lab's value) writes one record per flow in the
flow log's format (AWS's default version 2 unless the flow log names its own fields) to /var/log/flowlogs/<id>.log
(and <log group>.log for a CloudWatch Logs destination)
and sends them to cloudsync on the api node, which serves them and hands them to the flow log's destination.

Which interface a packet counts for: an accepted packet counts as ACCEPT for the interface it left (the source VM's
port, iif) and for the one it reached (oif). A packet dropped on the way out ("out": the source's security group or
its subnet's network ACL outbound) is REJECT for the source's interface only; one dropped on the way in ("in": the
destination's network ACL inbound or security group inbound) left the source, so it is ACCEPT there and REJECT at
the destination.

On a transit gateway's hub (the config's `tgw`), the packets are "tgw-in" (arrived on an attachment's link) and
"tgw-out" (left by one). A tgw-out is paired with the last tgw-in of the same 5-tuple, the same packet a moment
earlier, so a packet that crosses the hub twice (spoke to inspection VPC, then inspection VPC to spoke) makes two
pairs. Each pair counts once for the attachment it came in by (flow-direction ingress) and once for the one it left
by (egress); tgw-pair-attachment-id is the other one, and the src/dst VPC, subnet and AZ fields are the ingress and
egress links'. Standard-library Python only: it runs on pyite/frr and pyite/host.

The rule that decided (not a field of any flow log record): each record the reader sends to cloudsync also carries
`rules`, {NFLOG prefix: packets} of the packets it counts, "acc" for a packet this interface's checks let through
and the drop rule's prefix for a REJECT's packets. cloudsync keeps it beside the record (flowlogs.py,
/flowlogs-rules/<id>); the record line and the files under /var/log/flowlogs stay the flow log's fields only."""
import json
import os
import re
import socket
import struct
import sys
import time
import urllib.request

GROUP = 2
NETLINK_NETFILTER = 12
MSG_PACKET, MSG_CONFIG = (4 << 8) | 0, (4 << 8) | 1          # NFNL_SUBSYS_ULOG
A_CFG_CMD, A_CFG_MODE = 1, 2
A_INDEV, A_OUTDEV, A_PAYLOAD, A_PREFIX = 4, 5, 9, 10
CMD_BIND = 1
COPY_PACKET = 2
V2 = ("version account-id interface-id srcaddr dstaddr srcport dstport protocol packets bytes start end action "
      "log-status").split()
VERSION = {**{f: 2 for f in V2},
           **{f: 3 for f in "vpc-id subnet-id instance-id tcp-flags type pkt-srcaddr pkt-dstaddr".split()},
           **{f: 4 for f in "region az-id sublocation-type sublocation-id".split()},
           **{f: 5 for f in "pkt-src-aws-service pkt-dst-aws-service flow-direction traffic-path".split()},
           **{f: 7 for f in ("ecs-cluster-arn ecs-cluster-name ecs-container-instance-arn ecs-container-instance-id "
                             "ecs-container-id ecs-second-container-id ecs-service-name ecs-task-definition-arn "
                             "ecs-task-arn ecs-task-id").split()},
           **{f: 6 for f in ("resource-type tgw-id tgw-attachment-id tgw-src-vpc-account-id tgw-dst-vpc-account-id "
                             "tgw-src-vpc-id tgw-dst-vpc-id tgw-src-subnet-id tgw-dst-subnet-id tgw-src-eni tgw-dst-eni "
                             "tgw-src-az-id tgw-dst-az-id tgw-pair-attachment-id packets-lost-no-route "
                             "packets-lost-blackhole packets-lost-mtu-exceeded packets-lost-ttl-expired").split()},
           "reject-reason": 8, "resource-id": 9, "encryption-status": 10,
           **{f: 11 for f in ("instance-tag instance-tag-2 interface-tag interface-tag-2 asg-tag asg-tag-2 "
                              "interface-type next-hop-interface-id next-hop-subnet-id next-hop-az-id next-hop-vpc-id "
                              "next-hop-interface-type").split()}}


def nlmsg(typ: int, flags: int, seq: int, payload: bytes) -> bytes:
    return struct.pack("=IHHII", 16 + len(payload), typ, flags, seq, 0) + payload


def nlattr(typ: int, data: bytes) -> bytes:
    a = struct.pack("=HH", 4 + len(data), typ) + data
    return a + b"\0" * (-len(a) % 4)


def nfgen(group: int, family: int = 0) -> bytes:
    return struct.pack("=BBH", family, 0, socket.htons(group))


def attrs(b: bytes) -> dict[int, bytes]:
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
    s.send(nlmsg(MSG_CONFIG, 1 | 4, 2, nfgen(group) + nlattr(A_CFG_MODE, struct.pack(">IBB", 128, COPY_PACKET, 0))))
    for _ in range(2):                       # the two acknowledgements: an error number other than 0 is fatal
        b = s.recv(65536)
        typ = struct.unpack_from("=H", b, 4)[0]
        if typ == 2 and struct.unpack_from("=i", b, 16)[0] != 0:
            raise OSError(f"NFLOG group {group}: bind failed ({struct.unpack_from('=i', b, 16)[0]})")
    return s


def parse_packet(payload: bytes):
    """(family, protocol, src, dst, sport, dport, length, tcp flags) of an IPv4 or IPv6 packet's first bytes."""
    if not payload:
        return None
    v = payload[0] >> 4
    if v == 4 and len(payload) >= 20:
        ihl = (payload[0] & 15) * 4
        proto, ln = payload[9], struct.unpack_from(">H", payload, 2)[0]
        src, dst, l4 = socket.inet_ntop(socket.AF_INET, payload[12:16]), socket.inet_ntop(socket.AF_INET,
                                                                                       payload[16:20]), ihl
    elif v == 6 and len(payload) >= 40:
        proto, ln = payload[6], 40 + struct.unpack_from(">H", payload, 4)[0]
        src, dst, l4 = socket.inet_ntop(socket.AF_INET6, payload[8:24]), socket.inet_ntop(socket.AF_INET6,
                                                                                        payload[24:40]), 40
    else:
        return None
    sport = dport = flags = 0
    if proto in (6, 17) and len(payload) >= l4 + 4:
        sport, dport = struct.unpack_from(">HH", payload, l4)
        if proto == 6 and len(payload) >= l4 + 14:
            f = payload[l4 + 13]
            flags = 18 if f & 0x12 == 0x12 else f & 0x07        # FIN 1, SYN 2, RST 4, SYN-ACK 18 (AWS tcp-flags)
    return ("IPv4" if v == 4 else "IPv6"), proto, src, dst, sport, dport, ln, flags


class Flows:
    def __init__(self, conf: dict) -> None:
        self.conf, self.flows = conf, {}
        self.rules: dict[tuple, dict[str, int]] = {}   # record key -> {NFLOG prefix: packets} (the side channel)
        self.tflows: dict[tuple, dict] = {}      # transit gateway: (port, direction, 5-tuple) -> counts and pair
        self.last_in: dict[tuple, str] = {}      # 5-tuple -> the hub port its last packet came in by

    def tgw(self, kind: str, iif: str, oif: str, pkt, now: float) -> None:
        ports = (self.conf.get("tgw") or {}).get("ports") or {}
        fam, proto, src, dst, sport, dport, ln, flags = pkt
        five = (fam, proto, src, dst, sport, dport)
        if kind == "tgw-in":
            if iif not in ports:
                return
            if len(self.last_in) > 20000:
                self.last_in = {}
            self.last_in[five] = iif
            self._tcount((iif, "ingress", five), ln, flags, now, "")
        elif oif in ports:
            came = self.last_in.get(five, "")
            self._tcount((oif, "egress", five), ln, flags, now, came)
            if came and (came, "ingress", five) in self.tflows:
                self.tflows[(came, "ingress", five)]["pair"] = oif

    def _tcount(self, k: tuple, ln: int, flags: int, now: float, pair: str) -> None:
        f = self.tflows.setdefault(k, {"packets": 0, "bytes": 0, "start": int(now), "end": int(now), "flags": 0,
                                       "pair": ""})
        f["packets"] += 1
        f["bytes"] += ln
        f["end"] = int(now)
        f["flags"] |= flags
        f["pair"] = pair or f["pair"]

    def tgw_records(self) -> list[dict]:
        t = self.conf.get("tgw") or {}
        ports, out = t.get("ports") or {}, []
        for (port, direction, five), f in sorted(self.tflows.items(), key=lambda x: x[1]["start"]):
            fam, proto, src, dst, sport, dport = five
            me, other = ports.get(port, {}), ports.get(f["pair"], {})
            s_, d_ = (me, other) if direction == "ingress" else (other, me)
            g = lambda side, k: side.get(k) or "-"          # noqa: E731
            val = {"resource-type": "TransitGateway", "account-id": t.get("account", "-"), "tgw-id": t.get("id", "-"),
                   "tgw-attachment-id": g(me, "attachment"), "tgw-pair-attachment-id": g(other, "attachment"),
                   "tgw-src-vpc-account-id": g(s_, "vpc_account"), "tgw-dst-vpc-account-id": g(d_, "vpc_account"),
                   "tgw-src-vpc-id": g(s_, "vpc"), "tgw-dst-vpc-id": g(d_, "vpc"),
                   "tgw-src-subnet-id": g(s_, "subnet"), "tgw-dst-subnet-id": g(d_, "subnet"),
                   "tgw-src-eni": "-", "tgw-dst-eni": "-", "tgw-src-az-id": g(s_, "az_id"),
                   "tgw-dst-az-id": g(d_, "az_id"), "srcaddr": src, "dstaddr": dst, "srcport": str(sport),
                   "dstport": str(dport), "protocol": str(proto), "packets": str(f["packets"]),
                   "bytes": str(f["bytes"]), "start": str(f["start"]), "end": str(f["end"]), "log-status": "OK",
                   "type": fam, "packets-lost-no-route": "0", "packets-lost-blackhole": "0",
                   "packets-lost-mtu-exceeded": "0", "packets-lost-ttl-expired": "0", "tcp-flags": str(f["flags"]),
                   "region": t.get("region", "-"), "flow-direction": direction, "pkt-src-aws-service": "-",
                   "pkt-dst-aws-service": "-"}
            for fl in t.get("flowlogs") or []:
                if fl.get("resource") not in (t.get("id"), me.get("attachment")):
                    continue
                fields = fl.get("fields") or []
                val["version"] = str(max(VERSION.get(x, 2) for x in fields)) if fields else "6"
                out.append({"flowlog": fl["id"], "name": fl.get("name", ""), "eni": me.get("attachment", "-"),
                            "end": f["end"], "account": t.get("account", ""), "region": t.get("region", ""),
                            "dest": fl.get("dest", {}), "line": " ".join(val.get(x, "-") for x in fields)})
        self.tflows = {}
        return out

    def count(self, port: str, action: str, pkt, now: float, direction: str, other: str = "", rule: str = "") -> None:
        p = (self.conf.get("ports") or {}).get(port)
        if not p:
            return
        fam, proto, src, dst, sport, dport, ln, flags = pkt
        # traffic-path (egress only): the kind of the router port the packet left by (flowlogs.py writes `paths`)
        path = (self.conf.get("paths") or {}).get(other, "1" if other else "-") if direction == "egress" else "-"
        k = (port, action, fam, proto, src, dst, sport, dport, direction, path)
        f = self.flows.setdefault(k, {"packets": 0, "bytes": 0, "start": int(now), "end": int(now), "flags": 0})
        f["packets"] += 1
        f["bytes"] += ln
        f["end"] = int(now)
        f["flags"] |= flags
        if rule:
            r = self.rules.setdefault(k, {})
            r[rule] = r.get(rule, 0) + 1

    def seen(self, prefix: str, iif: str, oif: str, pkt, now: float) -> None:
        parts = prefix.split(":")
        if parts[0] in ("tgw-in", "tgw-out"):
            self.tgw(parts[0], iif, oif, pkt, now)
        elif parts[0] == "acc":
            self.count(iif, "ACCEPT", pkt, now, "egress", oif, "acc")
            self.count(oif, "ACCEPT", pkt, now, "ingress", iif, "acc")
        elif parts[0] in ("sg", "nacl") and len(parts) >= 3:
            if parts[2] == "out":
                self.count(iif, "REJECT", pkt, now, "egress", oif, prefix)
            else:                            # the source's checks let it through: "acc" there
                self.count(iif, "ACCEPT", pkt, now, "egress", oif, "acc")
                self.count(oif, "REJECT", pkt, now, "ingress", iif, prefix)

    def records(self) -> list[dict]:
        out = []
        for k, f in sorted(self.flows.items(), key=lambda x: x[1]["start"]):
            port, action, fam, proto, src, dst, sport, dport, direction, path = k
            p = self.conf["ports"][port]
            for fl in p["flowlogs"]:
                if fl.get("traffic", "ALL") not in ("ALL", action):
                    continue
                fields = fl.get("fields") or V2
                # AWS: srcaddr of outgoing traffic is the interface's own address, dstaddr of incoming traffic too;
                # pkt-srcaddr and pkt-dstaddr are the packet's. They differ on an interface that forwards traffic
                # (an appliance, a NAT gateway), where the packet's addresses aren't the interface's.
                own = p.get("ips") or ([p["ip"]] if p.get("ip") else [])
                me = lambda a: a if (a in own or not own) else own[0]           # noqa: E731
                saddr, daddr = (me(src), dst) if direction == "egress" else (src, me(dst))
                val = {"version": str(max(VERSION.get(x, 2) for x in fields)), "account-id": p.get("account", "-"),
                       "interface-id": p["eni"], "srcaddr": saddr, "dstaddr": daddr, "srcport": str(sport),
                       "dstport": str(dport), "protocol": str(proto), "packets": str(f["packets"]),
                       "bytes": str(f["bytes"]), "start": str(f["start"]), "end": str(f["end"]), "action": action,
                       "log-status": "OK", "vpc-id": p.get("vpc", "-"), "subnet-id": p.get("subnet", "-"),
                       "instance-id": p.get("instance") or "-", "tcp-flags": str(f["flags"]), "type": fam,
                       "pkt-srcaddr": src, "pkt-dstaddr": dst, "region": p.get("region", "-"),
                       "az-id": p.get("az_id") or "-", "flow-direction": direction, "traffic-path": path,
                       "sublocation-type": "-", "sublocation-id": "-"}
                out.append({"flowlog": fl["id"], "name": fl.get("name", ""), "eni": p["eni"], "end": f["end"],
                            "account": p.get("account", ""), "region": p.get("region", ""),
                            "dest": fl.get("dest", {}), "line": " ".join(val.get(x, "-") for x in fields),
                            "rules": dict(self.rules.get(k, {}))})
        self.flows, self.rules = {}, {}
        return out + self.tgw_records()


def server_url(argv: list[str]) -> str:
    if "--server" in argv:
        return argv[argv.index("--server") + 1]
    return os.environ.get("CLOUDSYNC_SERVER", "http://api:5001")


def main(argv: list[str]) -> int:
    path = argv[argv.index("--config") + 1] if "--config" in argv else "/etc/pyite/flowlog.json"
    server, node = server_url(argv).rstrip("/"), socket.gethostname()
    os.makedirs("/var/log/flowlogs", exist_ok=True)
    s = open_nflog()
    s.settimeout(1.0)
    mtime, conf, flows, flush_at = 0.0, {}, None, 0.0
    names: dict[int, str] = {}
    while True:
        now = time.time()
        try:
            m = os.stat(path).st_mtime
            if m != mtime:
                with open(path) as f:
                    conf = json.load(f)
                mtime, flows = m, Flows(conf) if flows is None else flows
                flows.conf, names = conf, {}
                flush_at = flush_at or now + conf.get("window", 10)
        except (OSError, ValueError):
            pass
        if flows and now >= flush_at:
            recs = flows.records()
            flush_at = now + conf.get("window", 10)
            for r in recs:
                # by flow log id, and by the CloudWatch Logs group it goes to (what a lab's flow log names)
                group = re.sub(r"[^A-Za-z0-9_.#-]", "_", (r.get("dest") or {}).get("group", ""))
                for fn in {r["flowlog"], group} - {""}:
                    with open(f"/var/log/flowlogs/{fn}.log", "a") as f:
                        f.write(r["line"] + "\n")
            if recs:
                try:
                    req = urllib.request.Request(f"{server}/flowlogs", data=json.dumps(
                        {"router": node, "records": recs}).encode(), headers={"Content-Type": "application/json"})
                    urllib.request.urlopen(req, timeout=5).read()
                except OSError:
                    pass                    # kept in /var/log/flowlogs on the router; cloudsync gets the next window
        try:
            b = s.recv(1 << 16)
        except socket.timeout:
            continue
        i = 0
        while i + 16 <= len(b):
            ln, typ = struct.unpack_from("=IH", b, i)
            if ln < 16:
                break
            if typ == MSG_PACKET and flows:
                a = attrs(b[i + 20:i + ln])
                pkt = parse_packet(a.get(A_PAYLOAD, b""))
                if pkt:
                    def ifname(code):
                        if code not in a:
                            return ""
                        idx = struct.unpack(">I", a[code])[0]
                        if idx not in names:
                            try:
                                names[idx] = socket.if_indextoname(idx)
                            except OSError:
                                names[idx] = ""
                        return names[idx]
                    flows.seen(a.get(A_PREFIX, b"").rstrip(b"\0").decode(errors="replace"), ifname(A_INDEV),
                               ifname(A_OUTDEV), pkt, time.time())
            i += (ln + 3) & ~3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
