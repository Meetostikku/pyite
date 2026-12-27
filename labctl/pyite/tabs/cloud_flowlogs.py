"""Flow logs (ADR-0020; area plan V4): VPC flow log records in AWS's default (version 2) fields, newest first.

Where the records come from: cloudsync's flow log reader (images/auto/cloudsync/cloudsync/flowlogd.py) on each VPC
router counts the packets nftables copies to NFLOG group 2 and, every window, sends one record per flow to cloudsync
on the api node, which keeps them (flowlogs.py). This tab reads, on the api node,

    cloudsync flowlogs            the flow logs it has records for (JSON: id -> records, name, destination)
    cloudsync flowlogs-rules <id> one flow log's records, oldest first (the tab keeps the last TAIL), each with the
                                  rule that decided it (JSON lines; an older cloudsync: `cloudsync flowlogs <id>`)
    cloudsync export              the cloud's map: network interfaces, subnets, network ACLs, security groups

and, on the VPC router of the interfaces shown, `cat /etc/pyite/flowlog.json; nft list table inet vpc` (the
reader's window, and the counters of the drop rules).

The record has no field for the rule that decided. The reader keeps it beside the record (flowlogd.py's `rules`,
{NFLOG prefix: packets}): the drop rule of a REJECT ("sg:<port>:<in|out>": no rule of the interface's security
groups allows it, the router's chain <port>_<in|out> dropped it; "nacl:<acl>:<in|out>:<rule>": that network ACL
entry, or * when none matched), "acc" for packets this interface's checks let through. That is "recorded". An ACCEPT's
allowing rule isn't logged (nftables logs drops only), and a record without `rules` (an older reader) has none, so
there the rule is derived and labeled so: the record's 5-tuple is checked against the network ACL entries and
security group rules the API holds now (the export), in the order the router runs them (network ACLs first, then
security groups), and a REJECT's drop rule is looked up in the router's nftables counters. A derived rule may be
today's rather than the record's: a REJECT is flagged when newer records already hold more packets than its drop rule
has counted since cloudsync last built it (or the rules now allow it).
"""
from __future__ import annotations

import ipaddress
import json
import re
import shlex

from .. import core
from . import Provider, TabError
from ._cloud import api_node, cached, cloud_map

# AWS's default format: the version 2 fields, in this order (docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html)
V2 = ("version account-id interface-id srcaddr dstaddr srcport dstport protocol packets bytes start end action "
      "log-status").split()
LIST = "cloudsync flowlogs"
RULES = "cloudsync flowlogs-rules"
TAIL = 2000                 # records read per refresh (the newest of the flow log's)
LIMIT = 50                  # records shown
ROUTER = "cat /etc/pyite/flowlog.json 2>/dev/null; echo '=== nft'; nft list table inet vpc"
PROTO = {"all": None, "TCP": 6, "UDP": 17, "ICMP": 1, "ICMPv6": 58}
DECIDED = {"id": "decided", "label": "decided by (not in the record: recorded by the flow log reader, or derived)"}


# ---------------------------------------------------------------- pure parts: command output to data
def parse_listing(text: str) -> list[dict]:
    """`cloudsync flowlogs`: [{id, name, records, destination}] (none before a record has come)."""
    try:
        doc = json.loads(text or "{}")
    except ValueError:
        return []
    if not isinstance(doc, dict) or "error" in doc:
        return []
    return [{"id": k, "name": (v or {}).get("name", ""), "records": (v or {}).get("records", 0),
             "destination": (v or {}).get("destination") or {}} for k, v in sorted(doc.items())]


def parse_records(text: str) -> tuple[list[dict], str]:
    """`cloudsync flowlogs <id>`: (records oldest first, cloudsync's message when it has none). A version 2 record
    becomes {field: value}; a custom-format line {"raw": line}."""
    t = (text or "").strip()
    if t.startswith("{"):
        try:
            return [], json.loads(t).get("error", "")
        except ValueError:
            pass
    out = []
    for ln in t.splitlines():
        w = ln.split()
        if not w:
            continue
        out.append(dict(zip(V2, w)) if len(w) == len(V2) and w[0] == "2" else {"raw": ln.strip()})
    return out, ""


def parse_rule_records(text: str) -> list[dict] | None:
    """`cloudsync flowlogs-rules <id>`: records as parse_records gives them, each with "_rules" ({NFLOG prefix:
    packets}, maybe empty). None when the output isn't those JSON lines (an older cloudsync prints its usage; no records
    yet is cloudsync's JSON error): read the plain records then."""
    out = []
    for ln in (text or "").splitlines():
        if not ln.strip():
            continue
        try:
            doc = json.loads(ln)
        except ValueError:
            return None
        if not isinstance(doc, dict) or not str(doc.get("line", "")).strip():
            return None
        rec = parse_records(str(doc["line"]))[0][0]
        rec["_rules"] = {k: v for k, v in (doc.get("rules") or {}).items() if isinstance(v, int)}
        out.append(rec)
    return out or None


_CHAIN = re.compile(r"^\s*chain (\S+) \{")
_COUNT = re.compile(r"counter packets (\d+) bytes (\d+)")
_PREFIX = re.compile(r'prefix "([^"]+)"')


def parse_router(text: str) -> dict:
    """The router's command: {window, ports: {router port: eni}, drops: {key: packets}}. A drop's key is its NFLOG
    prefix ("nacl:acl-1:out:*") or, for a security group drop, its chain ("eth1_in")."""
    conf_txt, _, nft = (text or "").partition("=== nft")
    try:
        conf = json.loads(conf_txt) if conf_txt.strip() else {}
    except ValueError:
        conf = {}
    drops, chain = {}, ""
    for ln in nft.splitlines():
        m = _CHAIN.match(ln)
        if m:
            chain = m.group(1)
            continue
        c = _COUNT.search(ln)
        if not c or " drop" not in ln:
            continue
        p = _PREFIX.search(ln)
        if p and p.group(1).startswith("nacl:"):
            drops[p.group(1)] = int(c.group(1))
        elif "no security group rule allows it" in ln:
            drops[chain] = int(c.group(1))
    return {"window": conf.get("window"), "ports": {p: v.get("eni", "") for p, v in (conf.get("ports") or {}).items()},
            "drops": drops}


# ---------------------------------------------------------------- deriving the rule that decided
def _in(addr: str, cidr: str) -> bool:
    try:
        return ipaddress.ip_address(addr) in ipaddress.ip_network(cidr, strict=False)
    except ValueError:
        return False


_NACL = re.compile(r"^(all|TCP|UDP|ICMP|ICMPv6|protocol (\d+))(?: (\d+)(?:-(\d+))?)? (\S+)$")


def nacl_matches(label: str, peer: str, proto: int, dport: int) -> bool:
    """One network ACL entry, by the export's label ("TCP 1024-65535 0.0.0.0/0", "all 0.0.0.0/0", "ICMP ...")."""
    if label == "all":                       # the * rule
        return True
    m = _NACL.match(label)
    if not m or not _in(peer, m.group(5)):
        return False
    want = int(m.group(2)) if m.group(2) else PROTO.get(m.group(1))
    if want is not None and want != proto:
        return False
    if m.group(3) and proto in (6, 17):
        lo, hi = int(m.group(3)), int(m.group(4) or m.group(3))
        return lo <= dport <= hi
    return True


_SG = re.compile(r"^(?:all (\S+)|(\S+) (\d+)(?:-(\d+))?)$")


def sg_matches(rule: dict, peer: str, proto: int, dport: int, members: dict) -> bool | None:
    """One security group rule ({dir, label, peer}); None when its peer is a prefix list (not in the export)."""
    p = rule.get("peer", "")
    if p.startswith("sg-"):
        if peer not in members.get(p, []):
            return False
    elif p.startswith("pl-"):
        return None
    elif not _in(peer, p):
        return False
    label = rule.get("label", "")
    if label == "all traffic":
        return True
    m = _SG.match(label)
    if not m:
        return None
    name = m.group(1) or m.group(2)
    want = {"TCP": 6, "UDP": 17, "ICMP": 1}.get(name.upper(), int(name) if name.isdigit() else -1)
    if want != proto:
        return False
    if m.group(3) and proto in (6, 17):
        return int(m.group(3)) <= dport <= int(m.group(4) or m.group(3))
    return True                              # an ICMP rule's number is its type, which the record doesn't carry


def _num(v: str) -> int:
    return int(v) if str(v).isdigit() else -1


def decide(rec: dict, cmap: dict, drops: dict | None = None, seen: dict | None = None) -> tuple[str, str]:
    """(short, detail): the network ACL entry and security group rule this record's packets met at its interface,
    derived with the cloud's rules as the export holds them now, and for a REJECT the drop rule's router counter.
    `seen` (records taken newest first) adds up the packets each drop rule is credited with: once newer records hold
    more than its counter, an older record was decided by the rules as they were before cloudsync last built it."""
    enis = {e["id"]: e for e in cmap.get("enis", [])}
    e = enis.get(rec.get("interface-id", ""))
    if not e:
        return "-", "This network interface is not in cloudsync's map, so its rules can't be looked up."
    src, dst = rec.get("srcaddr", ""), rec.get("dstaddr", "")
    proto, dport = _num(rec.get("protocol", "")), _num(rec.get("dstport", ""))
    inbound = dst in e.get("ips", [])
    way, peer = ("in", src) if inbound else ("out", dst)
    words = "inbound" if inbound else "outbound"
    subnets = {s["id"]: s for s in cmap.get("subnets", [])}
    sub = subnets.get(e.get("subnet", ""), {})
    acls = {a["id"]: a for a in cmap.get("network_acls", [])}
    acl = acls.get(sub.get("acl", ""))
    drops = drops or {}
    parts, detail = [], []

    # 1. the subnet's network ACL (stateless; the router runs it before the security groups), when the packet
    #    crosses the subnet's edge
    if acl and not _in(peer, sub.get("cidr", "")):
        hit = next((x for x in acl.get("entries", []) if x.get("dir") == words
                    and nacl_matches(x.get("label", ""), peer, proto, dport)), None)
        if hit:
            n = hit["n"]
            what = f"{acl['id']} {words} rule {n} {hit.get('action', '')}"
            detail.append(f"Network ACL {acl['id']} (subnet {sub.get('name') or sub.get('id')}), {words}: rule {n} "
                          f"{hit.get('action', '')} ({hit.get('label', '')}) is the first entry that matches.")
            if hit.get("action") == "deny":
                key = f"nacl:{acl['id']}:{way}:{n}"
                c = drops.get(key)
                detail.append(_counter(c, e.get("router", "")))
                old = _older(seen, key, c, rec)
                if old:
                    detail.append(old)
                    what += " (now; see detail)"
                if rec.get("action") == "ACCEPT":
                    detail.append("This record says ACCEPT: the network ACL's rules changed after it.")
                return f"network ACL {what}", " ".join(x for x in detail if x)
            parts.append(f"network ACL {what}")
    elif acl:
        detail.append(f"Both addresses are in subnet {sub.get('name') or sub.get('id')}: its network ACL "
                      f"doesn't run.")

    # 2. the interface's security groups (stateful: an answer to an allowed connection needs no rule)
    groups = {g["id"]: g for g in cmap.get("security_groups", [])}
    members = {g["id"]: g.get("members", []) for g in groups.values()}
    hit, unsure = None, False
    for gid in e.get("groups", []):
        g = groups.get(gid, {})
        for r in g.get("rules", []):
            if r.get("dir") != words:
                continue
            ok = sg_matches(r, peer, proto, dport, members)
            if ok:
                hit = (g, r)
                break
            unsure |= ok is None
        if hit:
            break
    names = ", ".join(f"{groups.get(g, {}).get('name') or g} ({g})" for g in e.get("groups", [])) or "none"
    if hit:
        g, r = hit
        side = "source" if inbound else "destination"
        parts.append(f"security group {g.get('name') or g['id']} {words}: {r.get('label')}, {side} {r.get('peer')}")
        detail.append(f"Security group {g.get('name')} ({g['id']}), {words}: {r.get('label')}, {side} "
                      f"{r.get('peer')} allows it.")
        if rec.get("action") == "REJECT":
            detail.append("This record says REJECT, and the rules now allow it: they changed after this record.")
        return "; ".join(parts), " ".join(x for x in detail if x)
    if rec.get("action") == "REJECT":
        key = f"{e.get('router_port', '')}_{way}"
        c = drops.get(key)
        old = _older(seen, key, c, rec)
        detail.append(f"No {words} rule of its security groups ({names}) matches"
                      + (" (a rule with a prefix list can't be checked here)" if unsure else "")
                      + f": the router's chain {e.get('router_port', '')}_{way} drops it. {_counter(c, e.get('router', ''))}")
        if old:
            detail.append(old)
        return f"security group: no {words} rule ({names})" + (" (now; see detail)" if old else ""), \
            " ".join(x for x in detail if x)
    detail.append(f"No {words} rule of its security groups ({names}) matches it as a new connection: it is the "
                  "answer of a connection the other way, which security groups allow without a rule (stateful).")
    parts.append("security group: answer of an allowed connection (stateful)")
    return "; ".join(parts), " ".join(x for x in detail if x)


def _older(seen: dict | None, key: str, c: int | None, rec: dict) -> str:
    if seen is None or c is None:
        return ""
    seen[key] = seen.get(key, 0) + max(_num(rec.get("packets", "")), 0)
    if seen[key] <= c:
        return ""
    return (f"Newer records already hold more packets than this drop rule has counted ({c}): this record is older "
            "than the router's current rules, and the rule that decided it then may have been another one.")


def _counter(c: int | None, router: str) -> str:
    if c is None:
        return ""
    if c == 0:
        return (f"Its drop rule on {router} has counted no packets since cloudsync built it: the rules may have "
                "changed after this record.")
    return f"Its drop rule on {router} has counted {c} packets since cloudsync built it."


# ---------------------------------------------------------------- the rule the reader recorded
def _groups_text(cmap: dict, eni: dict) -> str:
    groups = {g["id"]: g for g in cmap.get("security_groups", [])}
    return ", ".join(f"{groups.get(g, {}).get('name') or g} ({g})" for g in eni.get("groups", [])) or "none"


def describe(prefix: str, rec: dict, cmap: dict) -> tuple[str, str]:
    """(short, detail) of one NFLOG prefix the reader recorded for this record."""
    parts = prefix.split(":")
    words = {"in": "inbound", "out": "outbound"}
    enis = cmap.get("enis", [])
    me = next((e for e in enis if e["id"] == rec.get("interface-id")), {})
    if parts[0] == "nacl" and len(parts) >= 4:
        aid, way, n = parts[1], words.get(parts[2], parts[2]), parts[3]
        acl = next((a for a in cmap.get("network_acls", []) if a["id"] == aid), {})
        if n == "*":
            return (f"network ACL {aid} {way} rule * deny",
                    f"Network ACL {aid}, {way}: no numbered entry matches, so its last rule (*) denies it.")
        e = next((x for x in acl.get("entries", []) if str(x.get("n")) == n and x.get("dir") == way), None)
        what = f" ({e['label']})" if e and e.get("label") else ""
        return (f"network ACL {aid} {way} rule {n} deny{what}",
                f"Network ACL {aid}, {way}: rule {n} deny{what} is the first entry that matches it."
                + ("" if e else " (That entry is no longer in the network ACL.)"))
    if parts[0] == "sg" and len(parts) >= 3:
        port, way = parts[1], words.get(parts[2], parts[2])
        e = me if me.get("router_port") == port else next(
            (x for x in enis if x.get("router_port") == port and x.get("router") == me.get("router")), me)
        names = _groups_text(cmap, e)
        return (f"security group: no {way} rule allows it (checked: {names})",
                f"No {way} rule of {e.get('id', 'the interface')}'s security groups ({names}) allows it, so the "
                f"router's chain {port}_{parts[2]} dropped it.")
    if prefix == "acc":
        return ("passed", "Every check on this interface's side let it through.")
    return (prefix, f"The reader recorded {prefix}.")


def recorded(rec: dict, cmap: dict, drops: dict) -> tuple[str, str] | None:
    """A REJECT's drop rule as the reader recorded it; None when it has none (an ACCEPT, an older record)."""
    got = {k: v for k, v in (rec.get("_rules") or {}).items() if k != "acc"}
    if rec.get("action") != "REJECT" or not got:
        return None
    order = sorted(got, key=lambda k: -got[k])
    short, detail = describe(order[0], rec, cmap)
    out = [detail]
    if len(order) > 1:
        out.append("Its packets met more than one drop rule in this window (the rules changed): "
                   + "; ".join(f"{describe(k, rec, cmap)[0]}, {got[k]} packets" for k in order) + ".")
    e = next((x for x in cmap.get("enis", []) if x["id"] == rec.get("interface-id")), {})
    p = order[0].split(":")
    key = order[0] if p[0] == "nacl" else f"{p[1]}_{p[2]}" if p[0] == "sg" and len(p) >= 3 else ""
    out.append(_counter(drops.get(key), e.get("router", "")))
    out.append("Recorded by the flow log reader: the drop rule's log prefix (" + ", ".join(order) + ").")
    return short, " ".join(x for x in out if x)


# ---------------------------------------------------------------- the answer
def rows(records: list[dict], cmap: dict | None, drops: dict, eni: str = "", action: str = "",
         limit: int = LIMIT) -> tuple[list[dict], int]:
    """Table rows, newest first, filtered by interface and action: (the first `limit`, how many matched)."""
    sel = [r for r in reversed(records) if (not eni or r.get("interface-id") == eni)
           and (not action or r.get("action") == action)]
    out, seen = [], {}
    for r in sel[:limit]:
        if "raw" in r:
            out.append({"cells": {"record": r["raw"]}, "tone": "muted"})
            continue
        got = recorded(r, cmap or {}, drops)
        if got:
            (short, detail), how = got, "recorded"
        else:
            short, detail = decide(r, cmap, drops, seen) if cmap else ("-", "")
            how = "derived"
            if r.get("_rules", {}).get("acc") and r["action"] == "ACCEPT":
                detail = ("Recorded: every check on this interface's side let its packets through (the reader logs "
                          "no allowing rule, only drops). Derived: " + detail)
        out.append({"cells": {**{f: r[f] for f in V2}, "decided": short, "how": how},
                    "tone": "ok" if r["action"] == "ACCEPT" else "bad" if r["action"] == "REJECT" else "",
                    "detail": detail})
    return out, len(sel)


def columns(records: list[dict]) -> list[dict]:
    if records and all("raw" in r for r in records):
        return [{"id": "record", "label": "record (the flow log's own format)"}]
    return [{"id": f, "label": f} for f in V2] + [DECIDED]


def _flowlogs(lab, node: str) -> list[dict]:
    def read():
        r = core.run(lab, node, LIST, via="sh", timeout=15)
        return parse_listing(r.stdout) if r.returncode == 0 else []
    return cached(("flowlogs", lab.id, node), read)


def _router(lab, node: str) -> dict:
    def read():
        r = core.run(lab, node, ROUTER, via="sh", timeout=15)
        return parse_router(r.stdout)
    return cached(("flowlog-router", lab.id, node), read)


def form(lab, opts: dict) -> list[dict]:
    node = api_node(lab, opts)
    if not node:
        return []
    fls = _flowlogs(lab, node)
    cmap = cloud_map(lab, opts) or {}
    enis = [("", "every network interface")] + [
        (e["id"], f"{e['id']} · {e.get('node', '')} · {', '.join(e.get('ips', []))}") for e in cmap.get("enis", [])]
    return [
        {"id": "flowlog", "label": "Flow log", "kind": "select",
         "choices": [(f["id"], f"{f['name'] or f['id']} ({f['id']}), {f['records']} records") for f in fls],
         "default": fls[0]["id"] if fls else ""},
        {"id": "eni", "label": "Network interface", "kind": "select", "choices": enis, "default": ""},
        {"id": "action", "label": "Action", "kind": "select",
         "choices": [("", "ACCEPT and REJECT"), ("ACCEPT", "ACCEPT"), ("REJECT", "REJECT")], "default": ""},
    ]


def query(lab, opts: dict, params: dict) -> dict:
    node = api_node(lab, opts)
    if not node:
        raise TabError("this lab has no api node: flow log records come from cloudsync there")
    cmap = cloud_map(lab, opts)
    if cmap is None:
        raise TabError(f"{node} runs no cloudsync: this lab's flow logs have no records to show")
    fls = _flowlogs(lab, node)
    source = [LIST]
    if not fls:
        return {"columns": columns([]), "rows": [], "source": source,
                "empty": "No flow log has records yet. Create one (aws_flow_log), send some traffic through the "
                         "interface it covers, and give it one window."}
    ids = {f["id"]: f for f in fls}
    fl = params.get("flowlog") or fls[0]["id"]
    if fl not in ids:
        raise TabError(f"no flow log {fl} with records (known: {', '.join(ids)})")
    cmd = f"{RULES} {shlex.quote(fl)} | tail -n {TAIL}"
    r = core.run(lab, node, cmd, via="sh", timeout=20)
    records, msg = (parse_rule_records(r.stdout) if r.returncode == 0 else None), ""
    if records is None:              # an older cloudsync: the records alone, every rule derived
        cmd = f"cloudsync flowlogs {shlex.quote(fl)} | tail -n {TAIL}"
        r = core.run(lab, node, cmd, via="sh", timeout=20)
        records, msg = parse_records(r.stdout)
    source.append(cmd)
    eni, action = params.get("eni", ""), params.get("action", "")
    if action not in ("", "ACCEPT", "REJECT"):
        raise TabError("action is ACCEPT, REJECT or empty (both)")
    enis = {e["id"]: e for e in cmap.get("enis", [])}
    if eni and eni not in enis:
        raise TabError(f"no network interface {eni} in this lab's cloud")
    shown = {x.get("interface-id") for x in records if not eni or x.get("interface-id") == eni} - {None}
    routers = sorted({enis[i]["router"] for i in shown if i in enis and enis[i].get("router")})
    drops, windows = {}, set()
    for rt in routers:
        if rt in lab.nodes:
            got = _router(lab, rt)
            drops.update(got["drops"])
            if got["window"]:
                windows.add(got["window"])
    if routers:
        source.append(f"{ROUTER}  (on {', '.join(routers)})")
    out_rows, matched = rows(records, cmap, drops, eni, action)
    f = ids[fl]
    picked = " and ".join(x for x in (f"interface {eni}" if eni else "", action if action else "") if x)
    notes = [f"Newest first: {len(out_rows)} of {matched} records{' with ' + picked if picked else ''}, in the last "
             f"{min(len(records), TAIL)} records of {f['name'] or fl} ({fl})."]
    if windows:
        w = "/".join(str(x) for x in sorted(windows))
        notes.append(f"Each record counts one flow (one direction, one 5-tuple, one network interface) over at most "
                     f"{w} s: this lab's flow log reader writes its records every {w} s, whatever the flow log's "
                     "maximum aggregation interval says. A long flow gets a record every window.")
    if any("raw" not in x for x in records):
        notes.append("The columns are AWS's default (version 2) record, field by field in its order. \"decided by\" "
                     "is not part of the record. \"recorded\": the drop rule of a REJECT, as the flow log reader "
                     "saw it on the packets (the security group check or the network ACL entry that dropped them). "
                     "\"derived\": an ACCEPT's allowing rule (only drops are logged) or a record without a recorded "
                     "rule, found with the network ACL entries and security group rules the cloud's API holds now, "
                     "in the order the VPC router runs them; a record older than a rule change may show today's rule.")
    d = f.get("destination") or {}
    if d.get("type") == "cloud-watch-logs" and d.get("group"):
        notes.append(f"The flow log delivers to the CloudWatch Logs group {d['group']} (one log stream per network "
                     "interface).")
    elif d.get("type") == "s3" and d.get("bucket"):
        notes.append(f"The flow log delivers to the S3 bucket {d['bucket']}.")
    return {"columns": columns(records), "rows": out_rows, "notes": notes, "source": source,
            "empty": msg or ("No records match these picks yet." if records else "No records yet.")}


PROVIDER = Provider(
    id="cloud-flowlogs", title="Flow logs", render="table", query=query, form=form, poll=5, button="",
    troubleshooting=True, options={"api": "the node running cloudsync (default: api)"},
    about="VPC flow log records as cloudsync's flow log reader on the VPC router wrote them; click a record for how "
          "the rule under it was found.")
