"""Route 53 Resolver query logging (sync2:dns): the VPC resolver's records of the queries it answers.

A query logging configuration (aws_route53_resolver_query_log_config) names a destination; each association
(aws_route53_resolver_query_log_config_association) names a VPC whose queries it logs. For every VPC with an
association, on the node that plays the VPC's resolver (dns.py) cloudsync adds:
  - /etc/pyite/qlog.json: the resolver's addresses and inbound endpoint addresses (which VPC, which endpoint), the
    configurations that log the VPC, each name's winning forwarding rule's outbound endpoint (dns.decide), and the
    instance behind each mapped network interface's address,
  - table ip r53qlog: an output chain that copies each DNS answer the resolver sends over UDP to NFLOG group 4,
  - pyite-qlogd (qlogd.py), the reader that turns those answers into records in AWS's JSON format.
Records go to /var/log/route53resolver/<config id>.log on the resolver node and to cloudsync on the api node, which
puts a configuration whose destination is a CloudWatch Logs group into that group in moto (one log stream per VPC,
named by its VPC id: the lab's choice) and serves GET /querylogs/<config id, Name or log group> (plain text, oldest
first). Destinations in S3 or Firehose are written on the node only."""
from __future__ import annotations

import collections
import json
import threading
from pathlib import Path

from .items import Item, Plan
from .world import World

DAEMON = "/usr/local/sbin/pyite-qlogd"
CONF = "/etc/pyite/qlog.json"


def add(s: dict, resolver) -> None:
    """The snapshot's part: query logging configurations and their VPC associations."""
    s["query_log_configs"] = [c for c in resolver.list_resolver_query_log_configs().get("ResolverQueryLogConfigs", [])
                              if c.get("Status") not in ("DELETING", "FAILED")]
    s["query_log_associations"] = [
        a for a in resolver.list_resolver_query_log_config_associations().get("ResolverQueryLogConfigAssociations", [])
        if a.get("Status") not in ("DELETING", "FAILED")]


def dest(arn: str) -> dict:
    """arn:aws:logs:<region>:<account>:log-group:<name>[:*] -> CloudWatch Logs; S3 and Firehose by their service."""
    parts = (arn or "").split(":")
    svc = parts[2] if len(parts) > 2 else ""
    if svc == "logs" and ":log-group:" in arn:
        return {"type": "cloud-watch-logs", "group": arn.split(":log-group:", 1)[1].split(":")[0]}
    return {"type": {"s3": "s3", "firehose": "firehose"}.get(svc, svc or "unknown"), "arn": arn}


def configs_for(w: World, vpc_id: str) -> list[dict]:
    cs = {c["Id"]: c for c in w.s.get("query_log_configs", [])}
    out = []
    for a in w.s.get("query_log_associations", []):
        c = cs.get(a.get("ResolverQueryLogConfigId", ""))
        if a.get("ResourceId") == vpc_id and c:
            d = dest(c.get("DestinationArn", ""))
            if d["type"] != "cloud-watch-logs":
                w.warn(f"query log config {c['Id']} ({c.get('Name')}): {d['type']} destinations are written on the "
                       "resolver node only (/var/log/route53resolver), not delivered")
            out.append({"id": c["Id"], "name": c.get("Name", ""), "dest": d})
    return sorted(out, key=lambda x: x["id"])


def build(w: World, plan: Plan, views: list[dict]) -> None:
    """views (from dns.build): one per VPC resolver: {vpc, node, addrs: {ip: endpoint id or ""}, forward: {name:
    outbound endpoint id}, account, region}."""
    by_node: dict[str, dict] = {}
    for v in views:
        cfgs = configs_for(w, v["vpc"])
        if not cfgs:
            continue
        n = by_node.setdefault(v["node"], {"addrs": {}, "vpcs": {}, "instances": {}})
        for ip, ep in v["addrs"].items():
            n["addrs"][ip] = {"vpc": v["vpc"], "endpoint": ep}
        n["vpcs"][v["vpc"]] = {"account": v["account"], "region": v["region"], "configs": cfgs,
                               "forward": v["forward"], "resolver": v.get("resolver", "")}
    if not by_node:
        return
    for vm in w.vms():
        inst = (vm.eni.get("Attachment") or {}).get("InstanceId")
        if inst:
            for n in by_node.values():
                for ip in vm.ips:
                    n["instances"][ip] = inst
    for node, conf in sorted(by_node.items()):
        text = json.dumps(conf, indent=1, sort_keys=True)
        addrs = ", ".join(sorted(conf["addrs"]))
        ids = sorted({c["id"] for v in conf["vpcs"].values() for c in v["configs"]})
        nft = ["table ip r53qlog", "delete table ip r53qlog", "table ip r53qlog {",
               "  chain output {", "    type filter hook output priority filter; policy accept;",
               f'    ip saddr {{ {addrs} }} udp sport 53 log group 4 snaplen 4096 prefix "qlog" '
               'comment "the resolver\'s answers, for query logging"', "  }", "}"]
        why = ", ".join(ids) + ": " + ", ".join(sorted(conf["vpcs"]))
        plan.add(node, Item("query log config", [f"mkdir -p /etc/pyite && cat > {CONF} <<'JSON'\n{text}\nJSON"],
                            [f"rm -f {CONF}"], why=why))
        plan.add(node, Item("nft table ip r53qlog", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                            ["nft delete table ip r53qlog"], why=f"{why}: answers from {addrs} to NFLOG 4"))
        plan.add(node, daemon_item())
        plan.files["querylogs.txt"] = plan.files.get("querylogs.txt", "") + "".join(
            f"{node}: {vid} -> " + ", ".join(f"{c['id']} ({c['name']}) to {c['dest'].get('group') or c['dest']['type']}"
                                             for c in v["configs"]) + "\n" for vid, v in sorted(conf["vpcs"].items()))


def daemon_item() -> Item:
    src = (Path(__file__).parent / "qlogd.py").read_text()
    pid = "/run/pyite-qlogd.pid"
    server = ("S=$(tr '\\0' '\\n' < /proc/$PPID/cmdline 2>/dev/null | sed -n '/^--server$/{n;p;}'); "
              'S=${S:-${CLOUDSYNC_SERVER:-http://api:5001}}')
    start = (f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; {server}; setsid nohup python3 {DAEMON} --config {CONF} "
             f'--server "$S" >>/var/log/pyite-qlogd.log 2>&1 </dev/null & echo $! > {pid}')
    return Item("query log reader", [f"mkdir -p /usr/local/sbin && cat > {DAEMON} <<'PY'\n{src}PY", f"chmod 755 {DAEMON}",
                                     start],
                [f"[ -s {pid} ] && kill $(cat {pid}) 2>/dev/null; rm -f {pid}; true"],
                why="pyite-qlogd: NFLOG group 4 -> Resolver query log records")


# the api node's side --------------------------------------------------------------------------------------------------
_lock = threading.Lock()
_logs: dict[str, collections.deque] = {}
_names: dict[str, str] = {}
_groups: dict[str, str] = {}


def receive(body: bytes) -> int:
    """POST /querylogs from a resolver node's reader: keep the records, put them in the CloudWatch Logs group."""
    recs = json.loads(body or b"{}").get("records", [])
    with _lock:
        for r in recs:
            _logs.setdefault(r["config"], collections.deque(maxlen=20000)).append(r["line"])
            if r.get("name"):
                _names[r["name"]] = r["config"]
            if (r.get("dest") or {}).get("group"):
                _groups[r["config"]] = r["dest"]["group"]
    threading.Thread(target=deliver, args=(recs,), daemon=True).start()
    return len(recs)


def deliver(recs: list[dict]) -> None:
    try:
        from . import aws
        logs = aws.client("logs")
        by: dict[tuple, list[dict]] = {}
        for r in recs:
            g = (r.get("dest") or {}).get("group")
            if g:
                by.setdefault((g, r["vpc"]), []).append(r)
        for (group, vpc), rs in by.items():
            try:
                logs.create_log_stream(logGroupName=group, logStreamName=vpc)
            except Exception:       # noqa: BLE001 (it exists already, or the group doesn't)
                pass
            logs.put_log_events(logGroupName=group, logStreamName=vpc, logEvents=[
                {"timestamp": r["ts"], "message": r["line"]} for r in sorted(rs, key=lambda x: x["ts"])])
    except Exception:               # noqa: BLE001 (moto down, no such group: GET /querylogs still has them)
        pass


def get(path: str) -> tuple[int, str | dict]:
    """GET /querylogs: the configurations seen and their record counts; /querylogs/<id, Name or group>: records."""
    rest = path[len("/querylogs"):].strip("/")
    with _lock:
        if not rest:
            return 200, {c: {"records": len(v), "name": next((n for n, i in _names.items() if i == c), ""),
                             "group": _groups.get(c, "")} for c, v in sorted(_logs.items())}
        ids = [_names[rest]] if rest in _names else [rest] if rest in _logs else \
            [c for c, g in _groups.items() if g == rest]
        lines = [x for c in ids for x in _logs.get(c, [])]
        if lines:
            return 200, "\n".join(lines) + "\n"
        return 404, {"error": f"no query log records for {rest} yet"}
