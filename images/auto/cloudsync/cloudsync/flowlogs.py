"""VPC flow logs (sync2:inspect): records in AWS's default (version 2) format from the VPC router's nftables rules.

A flow log names a VPC, a subnet or one network interface; every mapped VM's network interface it covers gets its
records. On the VPC router cloudsync adds:
  - `log group 2 prefix "sg:<port>:<in|out>"` before each security group drop of sg.py (net's nacl.py logs its own
    drops the same way, prefix "nacl:<acl>:<in|out>:<rule>"; agreed in cloud-sync2-status.md),
  - table inet flowlog: a forward chain after the security groups and network ACLs (priority filter + 10), so what
    reaches it was accepted, and it logs each packet of a covered port with prefix "acc",
  - /etc/pyite/flowlog.json: which router port is which network interface and which flow logs cover it,
  - pyite-flowlogd (flowlogd.py), the reader that turns those packets into records every window and sends them here.
Records are served on the api node as GET /flowlogs/<flow log id, Name tag or log group> (plain text, oldest first; GET
/flowlogs lists the flow logs) and `cloudsync flowlogs [ID]`; GET /flowlogs-rules/<the same> (`cloudsync flowlogs-rules
ID`) gives each record as a JSON line {"line": <the record>, "rules": {NFLOG prefix: packets}}, the rule that decided,
which no flow log field holds (empty for a record from an older reader or a transit gateway); a flow log whose destination is CloudWatch Logs also
gets them in moto's log group (one log stream per network interface, as AWS names them), one to S3 as a gzipped
object under AWSLogs/<account>/vpcflowlogs/<region>/<yyyy>/<mm>/<dd>/. A custom format (the flow log's
LogFormat, `${field} ...`) gets its fields in its order: the version 3 to 5 fields are filled (pkt-srcaddr and
pkt-dstaddr, tcp-flags, flow-direction, traffic-path, vpc-id, subnet-id, instance-id, az-id as moto gives it, type,
region); fields the lab can't know (AWS service names, ECS, EKS, tags) are '-'. Not modeled: AWS's aggregation interval and
delivery delay (records come every `WINDOW` seconds, this lab's value), NODATA and SKIPDATA records.

Transit gateway flow logs (aws_flow_log with transit_gateway_id or transit_gateway_attachment_id; moto stores the
ResourceId tgw-… or tgw-attach-…): records in AWS's transit gateway format, by default "all version 2 to version 6
fields" in AWS's order (TGW_DEFAULT), from the hub node. table inet flowlog on the hub logs each packet as it arrives
on an attachment's link ("tgw-in", prerouting, before the VRF takes it) and as it leaves by one ("tgw-out",
postrouting); pyite-flowlogd pairs the two by 5-tuple, so each record names its attachment and the pair attachment.
An attachment with per-zone links (appliance.py) has one subnet per zone: tgw-src-subnet-id / tgw-dst-subnet-id and
the AZ IDs say which zone's link carried the packet. The lab can't know the attachment's network interfaces (moto
creates none), so tgw-src-eni and tgw-dst-eni are '-'; packets-lost-* are 0 (a packet the hub drops isn't recorded)."""
from __future__ import annotations

import collections
import gzip
import hashlib
import json
import os
import re
import threading
import time
from pathlib import Path

from .aws import name
from .items import Item, Plan
from .world import Vm, World

WINDOW = int(os.environ.get("CLOUDSYNC_FLOWLOG_WINDOW", "10"))
DAEMON = "/usr/local/sbin/pyite-flowlogd"
CONF = "/etc/pyite/flowlog.json"
SG_DROP = re.compile(r'(counter drop comment "[^"]*no security group rule allows it (inbound|outbound)")')


def covered(w: World, fl: dict, v: Vm) -> bool:
    rid = fl.get("ResourceId", "")
    return rid in (v.eni["NetworkInterfaceId"], v.subnet["SubnetId"], v.vpc["VpcId"])


def fields(fl: dict) -> list[str]:
    """The record's fields: the flow log's own format (${a} ${b} …) or the default version 2 format."""
    f = re.findall(r"\$\{([a-z0-9-]+)\}", fl.get("LogFormat") or "")
    return f


def paths(w: World, router: str) -> dict[str, str]:
    """traffic-path codes of this router's gateway ports (AWS, Flow log records): 8 an internet gateway, 4 a VPC
    peering connection in the region. Every other port (a VM, a load balancer, a transit gateway attachment, a NAT
    gateway) is "another resource in the same VPC", 1, which flowlogd uses when a port isn't listed here."""
    out: dict[str, str] = {}
    for g in w.s.get("igws", []):
        for a in g.get("Attachments", []):
            m = w.lab["internet_gateways"].get(name(g)) or {}
            if m.get("router_port") and w.router(a.get("VpcId", "")) == router:
                out[m["router_port"]] = "8"
    for sides in w.lab["peerings"].values():
        for vname, side in (sides or {}).items():
            v = next((x for x in w.s["vpcs"] if name(x) == vname), None)
            if v and side.get("port") and w.router(v["VpcId"]) == router:
                out[side["port"]] = "4"
    return out


def dest(fl: dict) -> dict:
    t = fl.get("LogDestinationType", "cloud-watch-logs")
    d = {"type": t}
    if t == "cloud-watch-logs":
        d["group"] = fl.get("LogGroupName") or (fl.get("LogDestination") or "").split(":log-group:")[-1].split(":")[0]
    elif t == "s3":
        d["bucket"], _, d["prefix"] = (fl.get("LogDestination") or "").split(":::", 1)[-1].partition("/")
    return d


def active(w: World) -> list[dict]:
    return [f for f in w.s.get("flow_logs", []) if f.get("FlowLogStatus", "ACTIVE") == "ACTIVE"
            and f.get("ResourceId")]


# AWS, Logging network traffic using Transit Gateway Flow Logs: the default format, versions 2 to 6, in this order
TGW_DEFAULT = ("version resource-type account-id tgw-id tgw-attachment-id tgw-src-vpc-account-id tgw-dst-vpc-account-id "
               "tgw-src-vpc-id tgw-dst-vpc-id tgw-src-subnet-id tgw-dst-subnet-id tgw-src-eni tgw-dst-eni tgw-src-az-id "
               "tgw-dst-az-id tgw-pair-attachment-id srcaddr dstaddr srcport dstport protocol packets bytes start end "
               "log-status type packets-lost-no-route packets-lost-blackhole packets-lost-mtu-exceeded "
               "packets-lost-ttl-expired tcp-flags region flow-direction pkt-src-aws-service pkt-dst-aws-service").split()
MOTO_V2 = ("${version} ${account-id} ${interface-id} ${srcaddr} ${dstaddr} ${srcport} ${dstport} ${protocol} "
           "${packets} ${bytes} ${start} ${end} ${action} ${log-status}")


def tgw_fields(fl: dict) -> list[str]:
    """A transit gateway flow log's fields: its own format, or AWS's transit gateway default (moto writes the VPC
    default into every flow log that names none, so that string counts as none here)."""
    f = (fl.get("LogFormat") or "").strip()
    return TGW_DEFAULT if not f or f == MOTO_V2 else fields(fl)


def tgw_ports(w: World, tgw: dict) -> dict[str, dict]:
    """hub port -> the attachment and the zone it plays: its VPC, the attachment's subnet in that zone and its AZ ID."""
    from .appliance import _subnet, _zones
    vpcatt = {a["TransitGatewayAttachmentId"]: a for a in w.s.get("tgw_vpc_attachments", [])}
    out: dict[str, dict] = {}
    for a in w.s["tgw_attachments"]:
        if a["TransitGatewayId"] != tgw["TransitGatewayId"] or a.get("ResourceType") != "vpc":
            continue
        link = w.attachment_link(a)
        if not link:
            continue
        aid, vpc_id = a["TransitGatewayAttachmentId"], a["ResourceId"]
        subs = (vpcatt.get(aid) or {}).get("SubnetIds") or []
        for z, zl in _zones(link).items():
            if not zl.get("hub_port"):
                continue
            sub = _subnet(w, vpc_id, z, zl, subs) or (w.subnets.get(subs[0]) if len(subs) == 1 else None) or {}
            out[zl["hub_port"]] = {"attachment": aid, "vpc": vpc_id, "vpc_account": a.get("ResourceOwnerId", "-"),
                                   "subnet": sub.get("SubnetId", "-"), "az_id": sub.get("AvailabilityZoneId") or "-"}
    return out


def build_tgw(w: World, plan: Plan, fls: list[dict]) -> None:
    for tgw in w.s.get("tgws", []):
        tid, hub = tgw["TransitGatewayId"], w.hub(tgw["TransitGatewayId"])
        ports = tgw_ports(w, tgw) if hub else {}
        atts = {p["attachment"] for p in ports.values()}
        mine = [f for f in fls if f["ResourceId"] == tid or f["ResourceId"] in atts]
        if not mine or not ports:
            continue
        conf = {"window": WINDOW, "tgw": {
            "id": tid, "account": tgw.get("OwnerId", "123456789012"), "region": (w.s["subnets"] or [{}])[0].get(
                "AvailabilityZone", "us-east-1a")[:-1], "ports": ports,
            "flowlogs": [{"id": f["FlowLogId"], "name": name(f), "resource": f["ResourceId"], "fields": tgw_fields(f),
                          "dest": dest(f)} for f in mine]}}
        names = ", ".join(f'"{p}"' for p in sorted(ports))
        nft = ["table inet flowlog", "delete table inet flowlog", "table inet flowlog {",
               f"  set tgw_ports {{ type ifname; elements = {{ {names} }} }}",
               "  chain prerouting {", "    type filter hook prerouting priority mangle + 10; policy accept;",
               '    iifname @tgw_ports ip6 saddr fe80::/10 return', '    iifname @tgw_ports meta nfproto { ipv4, ipv6 } '
               'log group 2 snaplen 128 prefix "tgw-in" comment "into the transit gateway from an attachment"', "  }",
               "  chain postrouting {", "    type filter hook postrouting priority filter; policy accept;",
               '    oifname @tgw_ports ip6 saddr fe80::/10 return', '    oifname @tgw_ports meta nfproto { ipv4, ipv6 } '
               'log group 2 snaplen 128 prefix "tgw-out" comment "out of the transit gateway to an attachment"', "  }",
               "}"]
        ids = ", ".join(sorted(f["FlowLogId"] for f in mine))
        plan.add(hub, Item("flow log ports", [f"mkdir -p /etc/pyite && cat > {CONF} <<'JSON'\n"
                                              f"{json.dumps(conf, indent=1, sort_keys=True)}\nJSON"],
                           [f"rm -f {CONF}"], why=f"{ids}: {tid}, {len(ports)} attachment links"))
        plan.add(hub, Item("nft table inet flowlog", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                           ["nft delete table inet flowlog"], why=f"{ids}: packets in and out of {tid} to NFLOG 2"))
        plan.add(hub, daemon_item())


def build(w: World, plan: Plan) -> None:
    fls = active(w)
    tgwf = [f for f in fls if f["ResourceId"].startswith("tgw-")]
    if tgwf:
        build_tgw(w, plan, tgwf)
    fls = [f for f in fls if not f["ResourceId"].startswith("tgw-")]
    if not fls:
        return
    acct = next((v.get("OwnerId") for v in w.s["vpcs"] if v.get("OwnerId")), "123456789012")
    by_router: dict[str, dict] = {}
    for v in w.vms():
        mine = [f for f in fls if covered(w, f, v)]
        if not mine:
            continue
        att = v.eni.get("Attachment") or {}
        by_router.setdefault(v.router, {})[v.router_port] = {
            "eni": v.eni["NetworkInterfaceId"], "vpc": v.vpc["VpcId"], "subnet": v.subnet["SubnetId"],
            "ip": v.ip, "ips": v.ips, "az_id": v.subnet.get("AvailabilityZoneId", ""),
            "instance": att.get("InstanceId", ""), "account": v.vpc.get("OwnerId", acct),
            "region": (v.subnet.get("AvailabilityZone") or "us-east-1a")[:-1],
            "flowlogs": [{"id": f["FlowLogId"], "name": name(f), "traffic": f.get("TrafficType", "ALL"),
                          "fields": fields(f), "dest": dest(f)} for f in mine]}
    for r, ports in sorted(by_router.items()):
        t = w.tables.get(r)
        if t:                                       # security group drops: say which port and way, then drop
            for cname, lines in t.chains.items():
                m = re.fullmatch(r"(.+)_(in|out)", cname)
                if not m:
                    continue
                t.chains[cname] = [SG_DROP.sub(lambda x: f'log group 2 prefix "sg:{m.group(1)}:{m.group(2)}" '
                                               + x.group(1), ln) for ln in lines]
        conf = json.dumps({"window": WINDOW, "ports": ports, "paths": paths(w, r)}, indent=1, sort_keys=True)
        names = ", ".join(f'"{p}"' for p in sorted(ports))
        nft = ["table inet flowlog", "delete table inet flowlog", "table inet flowlog {",
               f"  set fl_ports {{ type ifname; elements = {{ {names} }} }}",
               "  chain forward {", "    type filter hook forward priority filter + 10; policy accept;",
               '    iifname @fl_ports log group 2 snaplen 128 prefix "acc" comment "accepted: from a flow-logged port"',
               '    iifname != @fl_ports oifname @fl_ports log group 2 snaplen 128 prefix "acc" '
               'comment "accepted: to a flow-logged port"', "  }", "}"]
        ids = sorted({f["id"] for p in ports.values() for f in p["flowlogs"]})
        plan.add(r, Item("flow log ports", [f"mkdir -p /etc/pyite && cat > {CONF} <<'JSON'\n{conf}\nJSON"],
                         [f"rm -f {CONF}"], why=f"{', '.join(ids)}: {len(ports)} network interfaces"))
        plan.add(r, Item("nft table inet flowlog", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                         ["nft delete table inet flowlog"], why=f"{', '.join(ids)}: accepted packets to NFLOG 2"))
        plan.add(r, daemon_item())


def daemon_item() -> Item:
    src = (Path(__file__).parent / "flowlogd.py").read_text()
    pid = "/run/pyite-flowlogd.pid"
    # the reader sends records to the same cloudsync this node's agent fetches from (its --server, else
    # CLOUDSYNC_SERVER, else http://api:5001): the agent runs this command, so it is this shell's parent
    server = ("S=$(tr '\\0' '\\n' < /proc/$PPID/cmdline 2>/dev/null | sed -n '/^--server$/{n;p;}'); "
              'S=${S:-${CLOUDSYNC_SERVER:-http://api:5001}}')
    start = (f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; {server}; setsid nohup python3 {DAEMON} --config {CONF} "
             f'--server "$S" >>/var/log/pyite-flowlogd.log 2>&1 </dev/null & echo $! > {pid}')
    return Item("flow log reader", [f"mkdir -p /usr/local/sbin && cat > {DAEMON} <<'PY'\n{src}PY", f"chmod 755 {DAEMON}",
                                    start],
                [f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; rm -f {pid}; true"],
                why="pyite-flowlogd: NFLOG group 2 -> flow log records")


# the api node's side: records in, records out -----------------------------------------------------------------------
_lock = threading.Lock()
_logs: dict[str, collections.deque] = {}
_names: dict[str, str] = {}
_dests: dict[str, dict] = {}
_rules: dict[str, collections.deque] = {}       # flow log id -> (record line, {NFLOG prefix: packets}), as _logs


def receive(body: bytes) -> int:
    """POST /flowlogs from a router's reader: keep the records, hand them to the flow log's destination."""
    doc = json.loads(body or b"{}")
    recs = doc.get("records", [])
    with _lock:
        for r in recs:
            _logs.setdefault(r["flowlog"], collections.deque(maxlen=20000)).append(r["line"])
            _rules.setdefault(r["flowlog"], collections.deque(maxlen=20000)).append((r["line"], r.get("rules") or {}))
            if r.get("name"):
                _names[r["name"]] = r["flowlog"]
            _dests[r["flowlog"]] = r.get("dest") or {}
    threading.Thread(target=deliver, args=(recs,), daemon=True).start()
    return len(recs)


def deliver(recs: list[dict]) -> None:
    """Into moto: CloudWatch Logs (a log stream per network interface) or an S3 object per batch. Best effort."""
    try:
        from . import aws
        by: dict[tuple, list[dict]] = {}
        for r in recs:
            d = r.get("dest") or {}
            by.setdefault((r["flowlog"], d.get("type"), d.get("group"), d.get("bucket"), d.get("prefix")),
                          []).append(r)
        for (fl, typ, group, bucket, prefix), rs in by.items():
            if typ == "cloud-watch-logs" and group:
                logs = aws.client("logs")
                for eni in sorted({r["eni"] for r in rs}):
                    stream = f"{eni}-all" if not eni.startswith("tgw-") else eni   # a TGW record: its attachment
                    try:
                        logs.create_log_stream(logGroupName=group, logStreamName=stream)
                    except Exception:       # noqa: BLE001 (it exists already, or the group doesn't)
                        pass
                    logs.put_log_events(logGroupName=group, logStreamName=stream, logEvents=[
                        {"timestamp": int(r["end"]) * 1000, "message": r["line"]} for r in rs if r["eni"] == eni])
            elif typ == "s3" and bucket:
                acct, region = rs[0].get("account") or "123456789012", rs[0].get("region") or aws.REGION
                t = time.gmtime(max(int(r["end"]) for r in rs))
                stamp = time.strftime("%Y%m%dT%H%MZ", t)
                body = "\n".join(r["line"] for r in rs) + "\n"
                h = hashlib.sha256(body.encode()).hexdigest()[:8]
                key = (f"{prefix.rstrip('/') + '/' if prefix else ''}AWSLogs/{acct}/vpcflowlogs/{region}/"
                       f"{time.strftime('%Y/%m/%d', t)}/{acct}_vpcflowlogs_{region}_{fl}_{stamp}_{h}.log.gz")
                aws.client("s3").put_object(Bucket=bucket, Key=key, Body=gzip.compress(body.encode()))
    except Exception:                       # noqa: BLE001 (moto down, no such group or bucket: GET /flowlogs still has it)
        pass


def get(path: str) -> tuple[int, str | dict]:
    """GET /flowlogs: the flow logs seen and their record counts; /flowlogs/<id or Name tag>: its records;
    /flowlogs-rules/<the same>: its records with the rule that decided, a JSON line each."""
    if path.startswith("/flowlogs-rules"):
        return get_rules(path[len("/flowlogs-rules"):].strip("/"))
    rest = path[len("/flowlogs"):].strip("/")
    with _lock:
        if not rest:
            return 200, {fl: {"records": len(v), "name": next((n for n, i in _names.items() if i == fl), ""),
                              "destination": _dests.get(fl, {})} for fl, v in sorted(_logs.items())}
        fl = _names.get(rest, rest)
        if fl in _logs:
            return 200, "\n".join(_logs[fl]) + "\n"
        # a CloudWatch Logs group's name: every flow log that goes to it, by record end time
        if any(d.get("group") == rest for d in _dests.values()):
            return 200, "\n".join(_by_end(rest)) + "\n"
        return 404, {"error": f"no records for {rest} yet (records come every {WINDOW} s while traffic flows)"}


def get_rules(rest: str) -> tuple[int, str | dict]:
    with _lock:
        fl = _names.get(rest, rest)
        if fl in _rules:
            pairs = list(_rules[fl])
        elif rest and any(d.get("group") == rest for d in _dests.values()):
            pairs = sorted((p for f, v in _rules.items() if _dests.get(f, {}).get("group") == rest for p in v),
                           key=lambda p: _end(p[0]))
        else:
            return 404, {"error": f"no records for {rest} yet (records come every {WINDOW} s while traffic flows)"}
    return 200, "".join(json.dumps({"line": ln, "rules": r}, sort_keys=True) + "\n" for ln, r in pairs)


def _by_end(group: str) -> list[str]:
    out = []
    for f, v in _logs.items():
        if _dests.get(f, {}).get("group") == group:
            out += [(_end(x), x) for x in v]
    return [x for _, x in sorted(out, key=lambda t: t[0])]


def _end(line: str) -> int:
    """A default-format record's end field (the 12th; a transit gateway record's 25th); 0 for a custom format."""
    w = line.split()
    if len(w) == len(TGW_DEFAULT) and w[0] == "6" and w[1] == "TransitGateway":
        return int(w[24]) if w[24].isdigit() else 0
    return int(w[11]) if len(w) >= 14 and w[0] == "2" and w[11].isdigit() else 0
