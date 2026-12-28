"""API to data plane (ADR-0020; area plan V7): one `tofu apply` as a ladder, API call to kernel route.

Lanes: ctl (OpenTofu), api (moto), cloudsync, then each node the apply changed. Messages, in time order:

  ctl -> api        what OpenTofu changed: each write call it sent, with moto's status (OpenTofu's provider log,
                    /var/log/tofu.log: see "The switch" below), else each
                    resource the apply created, changed or destroyed (terraform.tfstate against its .backup, timed
                    by the state file's modification time: the end of the apply)
  api -> cloudsync  a reconcile pass that saw the change (cloudsync reads moto with Describe calls every 2 s)
  cloudsync -> node the pass's decision for that node: a new generation, items added, changed, removed, each with
                    the AWS object it comes from (cloudsync's events, GET :5001/events, cloudsync/events.py)
  node -> cloudsync the node's agent fetching that generation (cloudsync's events: the api node's clock)
  node              each item the agent applied or undid (/var/log/cloudsync.log on the node: milliseconds, or whole
                    seconds from an older agent), with the commands from the item, then the node's routes and rules
                    for those items now (`ip route`, `ip rule`)

The switch: OpenTofu writes its provider log only when TF_LOG_PROVIDER and TF_LOG_PATH are set. On pyite/auto `tofu`
is images/auto/tofu-wrapper, and its one line PYITE_TOFU_LOG=${PYITE_TOFU_LOG:-1} is the switch (on; :-0 turns it
off): each `tofu apply` or `tofu destroy` in a cloud lab (its root module has provider "aws"; no Automation lab does)
replaces /var/log/tofu.log with that run's provider log (TF_LOG_PROVIDER=DEBUG), every credential scrubbed first
(images/auto/tofu-scrub: the Authorization header, SigV4 parts, tokens, keys), in any shell (docker exec, labctl exec,
login shells, ssh, sudo), unless the caller set its own TF_LOG*. PYITE_TOFU_LOG=0 or 1 in one command's environment
decides for that run. With no log the ctl lane comes from the state files and the tab says how to turn it on (SWITCH).

Every node runs in the same VM, so all the times come from one clock; they are shown relative to the first message.
Pure parts (text -> data) are module functions, tested on a real capture (labctl/tests/test_tab_cloud_api.py).

Not in troubleshooting labs: it lists the last apply's changes object by object, and in a ticket the injected fault
is the last change (decided by the V7 builder, Dec 25).
"""
from __future__ import annotations

import calendar
import ipaddress
import json
import re
import threading
import time
import urllib.parse

from .. import core
from . import Provider, TabError
from ._cloud import api_node, cached, sh

GAP_S = 20.0          # passes further apart than this are separate applies
KEEP = 10             # applies offered in the picker
MAX_APPLY_LINES = 12  # agent lines drawn per node before "and N more"
MAX_MESSAGES = 90
TF_LOG = "/var/log/tofu.log"
SWITCH = ("PYITE_TOFU_LOG=1 (the default of images/auto/tofu-wrapper, the image's switch; or PYITE_TOFU_LOG=1 before "
          "one command: PYITE_TOFU_LOG=1 tofu apply), and run tofu apply again: only the last apply is kept")
CLOUD_DIR = "/root/cloud"

EVENTS = "curl -s -m 5 http://127.0.0.1:5001/events"
JOURNAL = "journalctl -u cloudsync -o short-iso-precise --no-pager -n 300"
STAT = f"cd {CLOUD_DIR} 2>/dev/null && stat -c '%.6Y %s %n' terraform.tfstate terraform.tfstate.backup"
STATES = f"cd {CLOUD_DIR} && cat terraform.tfstate && echo '#PYITE-BACKUP#' && cat terraform.tfstate.backup"
# OpenTofu's provider log, one entry per line (hclog writes a multi-line value such as a request body as "key=" and
# "  | …" lines, so the entries are joined first), only the write calls (reads: Describe, Get, List, Search); its last
# 30 MB only (the log only grows: every apply with the switch on appends to it). A service whose name has spaces is
# quoted: rpc.method="Elastic Load Balancing v2/DescribeTargetGroups".
TFLOG = (f"f={TF_LOG}; [ -r $f ] || exit 0; tail -c 30000000 $f | awk '/^[0-9][0-9][0-9][0-9]-/ {{ if (e != \"\") print e; "
         "e = $0; next } { e = e \" \" $0 } END { if (e != \"\") print e }' | grep -a -E 'HTTP Re(quest Sent|sponse Received)' "
         "| grep -a -v -E 'rpc.method=\"?[A-Za-z0-9 ]+/(Describe|Get|List|Search)' | tail -n 300 | cut -c1-6000")
NODE = ("tail -n 400 /var/log/cloudsync.log; echo '#PYITE#'; ip rule show; echo '#PYITE#'; ip route show table all; "
        "ip -6 route show table all")
SEP = "#PYITE#"


# ------------------------------------------------------------------------------------------------ cloudsync's events
def parse_events(text: str) -> list[dict] | None:
    """GET :5001/events -> its events, oldest first; None when this cloudsync has no /events (an older image)."""
    try:
        d = json.loads(text)
    except ValueError:
        return None
    if not isinstance(d, dict) or not isinstance(d.get("events"), list):
        return None
    return sorted(d["events"], key=lambda e: e.get("t", 0))


_JLINE = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?)([+-]\d\d:?\d\d|Z)?\s+\S+\s+\S+?:\s+"
                    r"\d\d:\d\d:\d\d (\S+): generation (\d+), (\d+) items$")


def iso_epoch(stamp: str, tz: str | None) -> float:
    """2026-12-25T12:51:03.123456 with +0000 (journalctl -o short-iso-precise) -> epoch seconds."""
    base, _, frac = stamp.partition(".")
    t = calendar.timegm(time.strptime(base, "%Y-%m-%dT%H:%M:%S")) + (float("0." + frac) if frac else 0.0)
    if tz and tz != "Z":
        sign = -1 if tz[0] == "+" else 1
        hh, mm = tz[1:3], tz[-2:]
        t += sign * (int(hh) * 3600 + int(mm) * 60)
    return t


def parse_journal(text: str) -> list[dict]:
    """cloudsync's journal (an image without /events): its "<node>: generation N, K items" lines as passes that say
    which nodes changed, without the items (journald's receive time, sub-second)."""
    out: list[dict] = []
    for line in text.splitlines():
        m = _JLINE.match(line.strip())
        if not m:
            continue
        t = iso_epoch(m.group(1), m.group(2))
        node = {"node": m.group(3), "generation": int(m.group(4)), "total": int(m.group(5)),
                "added": [], "changed": [], "removed": []}
        if out and abs(out[-1]["t"] - t) < 0.5:
            out[-1]["nodes"].append(node)
        else:
            out.append({"kind": "pass", "t": t, "read": None, "nodes": [node]})
    return out


def applies(events: list[dict], gap: float = GAP_S) -> list[dict]:
    """The passes grouped into applies (a pause longer than `gap` starts a new one), newest first, each with the
    fetches of the generations it made: [{start, end, passes, fetches, nodes: {node: [generations]}}]."""
    groups: list[dict] = []
    for e in events:
        if e.get("kind") != "pass":
            continue
        if not groups or e["t"] - groups[-1]["end"] > gap:
            groups.append({"start": e.get("read") or e["t"], "end": e["t"], "passes": [], "fetches": [], "nodes": {}})
        g = groups[-1]
        g["passes"].append(e)
        g["end"] = e["t"]
        for n in e["nodes"]:
            g["nodes"].setdefault(n["node"], []).append(n["generation"])
    for e in events:
        if e.get("kind") == "fetch":
            for g in groups:
                if e["generation"] in g["nodes"].get(e["node"], []):
                    g["fetches"].append(e)
    return groups[::-1]


# ------------------------------------------------------------------------------------------------ the node agent's log
_ALINE = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)(\.\d+)? (.*)$")
_AGEN = re.compile(r"^generation (\d+): (\d+) items$")
_AITEM = re.compile(r"^(apply|undo ) (.+?)  \((.*)\)(  \[failed, will retry\])?$")
_AFAIL = re.compile(r"^  FAILED \((\d+)\) (.*)$")


def parse_agent_log(text: str) -> list[dict]:
    """/var/log/cloudsync.log (pyite-cloudsync-agent): [{generation, t, steps: [{t, verb, id, why, failed, errors}]}]
    per generation the agent applied. Times are the agent's, the node's clock (UTC in the lab): milliseconds
    ("2026-12-25 12:00:01.234 apply …"), or whole seconds from an agent older than Dec 25 ("2026-12-25 12:00:01 …");
    each block and step has "ms": whether its time has the fraction."""
    blocks: list[dict] = []
    errors: list[str] = []
    for line in text.splitlines():
        m = _ALINE.match(line)
        if not m:
            continue
        t = calendar.timegm(time.strptime(m.group(1), "%Y-%m-%d %H:%M:%S")) + (float(m.group(2)) if m.group(2) else 0)
        ms = bool(m.group(2))
        msg = m.group(3)
        g = _AGEN.match(msg)
        if g:
            blocks.append({"generation": int(g.group(1)), "total": int(g.group(2)), "t": t, "ms": ms, "steps": []})
            errors = []
            continue
        f = _AFAIL.match(msg)
        if f:
            errors.append(f"exit {f.group(1)}: {f.group(2)}")
            continue
        i = _AITEM.match(msg)
        if i and blocks:
            blocks[-1]["steps"].append({"t": t, "ms": ms, "verb": i.group(1).strip(), "id": i.group(2),
                                        "why": i.group(3), "failed": bool(i.group(4)), "errors": errors})
            errors = []
    return blocks


# ------------------------------------------------------------------------------------------------ the kernel, now
def split_node(text: str) -> tuple[str, list[str], list[str]]:
    """NODE's output -> (agent log, rule lines, route lines)."""
    parts = text.split(SEP)
    parts += [""] * (3 - len(parts))
    lines = lambda s: [x.rstrip() for x in s.strip("\n").splitlines() if x.strip()]   # noqa: E731
    return parts[0], lines(parts[1]), lines(parts[2])


_ROUTE_CMD = re.compile(r"\bip (?:-6 )?route (?:replace|add) (?:(blackhole|unreachable|prohibit) )?(\S+)(.*)")
_RULE_CMD = re.compile(r"\bip (?:-6 )?rule add pref (\d+)")


def _norm(dst: str) -> str:
    if dst == "default":
        return dst
    try:
        n = ipaddress.ip_network(dst, strict=False)
    except ValueError:
        return dst
    if n.prefixlen == 0:
        return "default"
    return str(n.network_address) if n.prefixlen == n.max_prefixlen else str(n)


def wanted(apply: list[str]) -> tuple[list[tuple[str, str]], list[str]]:
    """The routes ([(destination, table)]) and rule preferences an item's commands put in the kernel."""
    routes, rules = [], []
    for c in apply:
        for part in re.split(r";|&&|\n", c):
            m = _ROUTE_CMD.search(part)
            if m:
                rest = m.group(3)
                t = re.search(r"\btable (\S+)", rest)
                routes.append((_norm(m.group(2) if not m.group(1) else m.group(2)), t.group(1) if t else "main"))
            r = _RULE_CMD.search(part)
            if r:
                rules.append(r.group(1))
    return routes, rules


def table_names(items: list[dict]) -> dict[str, str]:
    """number -> name, from cloudsync's "table N NAME" items (ip route prints a named table by its name)."""
    out = {}
    for i in items:
        m = re.match(r"^(?:zone )?table (\d+) (\S+)$", i.get("id", ""))
        if m:
            out[m.group(1)] = m.group(2)
    return out


def kernel_lines(apply: list[str], rules: list[str], routes: list[str], names: dict[str, str]) -> list[str]:
    """The lines of `ip rule show` and `ip route show table all` that an item's commands made."""
    want_routes, want_rules = wanted(apply)
    out = []
    for pref in want_rules:
        out += [r for r in rules if r.split(":", 1)[0].strip() == pref]
    for dst, table in want_routes:
        tabs = {table, names.get(table, table)}
        for line in routes:
            w = line.split()
            if not w:
                continue
            d = w[1] if w[0] in ("blackhole", "unreachable", "prohibit", "unicast") and len(w) > 1 else w[0]
            m = re.search(r"\btable (\S+)", line)
            if _norm(d) == dst and (m.group(1) if m else "main") in tabs:
                out.append(line)
    return list(dict.fromkeys(out))


# ------------------------------------------------------------------------------------------------ OpenTofu on ctl
def parse_stat(text: str) -> dict[str, tuple[float, int]]:
    out = {}
    for line in text.splitlines():
        w = line.split()
        if len(w) == 3:
            out[w[2]] = (float(w[0]), int(w[1]))
    return out


def _resources(state: dict) -> dict[str, dict]:
    out = {}
    for r in state.get("resources", []):
        if r.get("mode") != "managed":
            continue
        base = (f"{r['module']}." if r.get("module") else "") + f"{r['type']}.{r['name']}"
        for inst in r.get("instances", []):
            k = inst.get("index_key")
            addr = base + ("" if k is None else f"[{json.dumps(k)}]")
            out[addr] = {"type": r["type"], "attrs": inst.get("attributes") or {}}
    return out


def state_diff(cur_text: str, old_text: str) -> list[dict]:
    """terraform.tfstate against terraform.tfstate.backup (the state before the last apply that changed it):
    [{action: create|update|delete, address, type, id, name}] (name: the Name tag)."""
    try:
        cur, old = _resources(json.loads(cur_text)), _resources(json.loads(old_text)) if old_text.strip() else {}
    except ValueError:
        return []
    out = []
    for addr in sorted(set(cur) | set(old)):
        a, b = old.get(addr), cur.get(addr)
        if a and b and a["attrs"] == b["attrs"]:
            continue
        r = b or a
        action = "create" if not a else "delete" if not b else "update"
        attrs = r["attrs"]
        tags = attrs.get("tags") or {}
        out.append({"action": action, "address": addr, "type": r["type"], "id": str(attrs.get("id", "")),
                    "name": tags.get("Name", "") if isinstance(tags, dict) else ""})
    return out


_TLINE = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?)([+-]\d\d:?\d\d|Z)? \[\w+\] [^:]+: "
                    r"HTTP (Request Sent|Response Received): (.*)$")
_KV = re.compile(r'([\w.@-]+)=("(?:[^"\\]|\\.)*"|\S*)')
_REQ_BODY = re.compile(r"\bhttp\.request\.body=\s+\|\s*(\S+)")
_RESP_BODY = re.compile(r"\bhttp\.response\.body=\s+\|.*?(<(\w+Response)\b.*?</\2>)")
_XML_ID = re.compile(r"<(\w+Id|return|Code|Message)>([^<]+)</\1>")
READS = ("Describe", "Get", "List", "Search")


def _fields(rest: str) -> dict[str, str]:
    out = {}
    for k, v in _KV.findall(rest):
        if k in out:
            continue
        if v.startswith('"'):
            try:
                v = json.loads(v)
            except ValueError:
                v = v[1:-1]
        out[k] = v
    return out


def answer_fields(xml: str, keep: int = 5) -> list[list[str]]:
    """moto's answer, as a few fields: the IDs it returned (routeTableId, …), `return`, an error's Code and Message."""
    out, seen = [], set()
    for k, v in _XML_ID.findall(xml):
        if k in seen or k == "requestId" or k == "ownerId":
            continue
        seen.add(k)
        out.append([k, v])
    return out[:keep]


def parse_tflog(text: str) -> list[dict]:
    """OpenTofu's provider log (TF_LOG_PROVIDER=DEBUG), joined one entry per line (TFLOG): its "HTTP Request Sent" and
    "HTTP Response Received" entries -> [{t, sent, op, service, status, ms, params, answer, resource, req}]
    (millisecond times, ctl's clock; params: the request's form fields; answer: answer_fields of the response)."""
    out = []
    for line in text.splitlines():
        m = _TLINE.match(line)
        if not m:
            continue
        rest = m.group(4)
        f = _fields(rest)
        svc, _, op = (f.get("rpc.method") or "").partition("/")
        if not op:
            continue
        params = []
        b = _REQ_BODY.search(rest)
        if b and "=" in b.group(1):
            params = [[k, v] for k, v in urllib.parse.parse_qsl(b.group(1)) if k not in ("Action", "Version")]
        r = _RESP_BODY.search(rest)
        out.append({"t": iso_epoch(m.group(1), m.group(2)), "sent": m.group(3) == "Request Sent", "op": op,
                    "service": svc, "status": f.get("http.status_code", ""), "ms": f.get("http.duration", ""),
                    "params": params, "answer": answer_fields(r.group(1)) if r else [],
                    "resource": f.get("tf_resource_type", ""), "req": f.get("tf_req_id", "")})
    return out


# ------------------------------------------------------------------------------------------------ the ladder
def _rel(t: float, t0: float) -> float:
    return round((t - t0) * 1000.0, 1)


def _sec(t: float) -> str:
    return time.strftime("%H:%M:%S", time.gmtime(t))


def _ms(t: float) -> str:
    return time.strftime("%H:%M:%S", time.gmtime(t)) + f".{int((t % 1) * 1000):03d}"


def ladder(g: dict, *, api: str, ctl: str | None, nodes: dict[str, str], tf: dict | None = None,
           tflog: list[dict] | None = None, prev_end: float | None = None, only: str = "") -> dict:
    """One apply (applies()[i]) as the ladder answer. nodes: node -> NODE's output; tf: {mtime, diff}."""
    items_by_node: dict[str, list[dict]] = {}
    for p in g["passes"]:
        for n in p["nodes"]:
            items_by_node.setdefault(n["node"], []).extend(n["added"] + n["changed"])
    names = {}
    for its in items_by_node.values():
        names.update(table_names(its))
    touched = [n for n in g["nodes"] if not only or n == only]
    lanes = ([{"id": ctl, "sub": "OpenTofu"}] if ctl else []) + [{"id": api, "sub": "moto"},
                                                                 {"id": "cloudsync", "sub": f"on {api}"}]
    lanes += [{"id": n, "sub": "node agent"} for n in touched]
    msgs: list[dict] = []   # each with "at": absolute time used for ordering
    lo = (prev_end if prev_end is not None else g["start"] - 600)
    calls = [c for c in (tflog or []) if lo < c["t"] <= g["end"]]
    writes = [c for c in calls if not c["op"].startswith(READS)]
    sources = []
    if ctl and writes:
        sources.append(f"OpenTofu's provider log on {ctl} ({TF_LOG}, milliseconds; its write calls only)")
        for c in writes:
            if c["sent"]:
                msgs.append({"at": c["t"], "src": ctl, "dst": api, "label": c["op"], "kind": "req",
                             "fields": [["Call", f"{c['service']} {c['op']}".strip()], *c["params"],
                                        ["Sent", _ms(c["t"]) + f" ({ctl}'s clock)"]]
                             + ([["OpenTofu resource", c["resource"]]] if c["resource"] else []),
                             "what": [f"The AWS provider in OpenTofu asks the API for <b>{c['op']}</b>. Here moto "
                                      "on " + api + " stands in for AWS: it stores the object and answers, and "
                                      "moves no packets."]})
            else:
                ok = str(c["status"]).startswith("2")
                msgs.append({"at": c["t"], "src": api, "dst": ctl,
                             "label": f"{c['status'] or '?'} {c['op']}" + (f" ({c['ms']} ms)" if c["ms"] else ""),
                             "kind": "rep" if ok else "err",
                             "fields": [["HTTP status", str(c["status"])], *c["answer"],
                                        ["Took", f"{c['ms']} ms" if c["ms"] else "–"], ["Received", _ms(c["t"])]],
                             "what": ["moto's answer. " + ("The object is in the API now; nothing on the lab's nodes "
                                                           "has changed yet." if ok else
                                                           "The API refused the call: OpenTofu reports the error and "
                                                           "nothing is stored.")]})
    elif ctl and tf and tf.get("diff") and lo < tf["mtime"] <= g["end"] + 5:
        sources.append(f"OpenTofu's state on {ctl} (terraform.tfstate against its backup; timed by the state "
                       "file's modification time, the end of the apply)")
        for r in tf["diff"]:
            msgs.append({"at": tf["mtime"], "src": ctl, "dst": api, "kind": "req",
                         "label": f"{r['action']} {r['address']}",
                         "fields": [["Resource", r["address"]], ["Change", r["action"]],
                                    ["ID moto gave it", r["id"] or "–"]] + ([["Name tag", r["name"]]] if r["name"] else [])
                         + [["Time", _ms(tf["mtime"]) + ": the state file was saved (the apply's end)"]],
                         "what": [(f"OpenTofu's apply {'created' if r['action'] == 'create' else 'destroyed'} "
                                   f"<b>{r['address']}</b> through the AWS API; moto, on {api}, answered with the ID the "
                                   "state now holds." if r["action"] != "update" else
                                   f"The state's record of <b>{r['address']}</b> changed in this apply: either OpenTofu "
                                   "changed it through the AWS API, or it only read newer values back (a refresh); "
                                   "the state alone does not say which.")
                                  + f" The calls themselves are not logged: {TF_LOG} is absent. To log them, set "
                                  f"{SWITCH}."]})
    sources.append(f"cloudsync's events on {api} (GET :5001/events, the api node's clock, sub-second)")
    agent_src, agent_ms = False, True
    for p in g["passes"]:
        pn = [n for n in p["nodes"] if not only or n["node"] == only]
        if not pn:
            continue
        if p.get("read"):
            msgs.append({"at": p["read"], "src": api, "dst": "cloudsync", "kind": "ctl",
                         "label": "cloudsync reads moto",
                         "fields": [["Pass began", _ms(p["read"])], ["Decided", _ms(p["t"])],
                                    ["Took", f"{(p['t'] - p['read']) * 1000:.0f} ms"]],
                         "what": ["cloudsync's reconcile pass: it reads every object moto holds with ordinary "
                                  "Describe calls (every 2 seconds), works out what each node must hold, and compares "
                                  "that with what it served last."]})
        for n in pn:
            add, chg, rem = n["added"], n["changed"], n["removed"]
            count = (f"+{len(add)} ~{len(chg)} -{len(rem)}" if (add or chg or rem) else f"{n.get('total', '?')} items")
            fields = [["Generation", str(n["generation"])], ["Decided", _ms(p["t"])]]
            fields += [[f"added: {i['id']}", i["why"]] for i in add]
            fields += [[f"changed: {i['id']}", i["why"]] for i in chg]
            fields += [[f"removed: {i['id']}", i["why"]] for i in rem]
            msgs.append({"at": p["t"], "src": "cloudsync", "dst": n["node"], "kind": "ctl",
                         "label": f"generation {n['generation']}: {count}", "fields": fields,
                         "what": [f"cloudsync's decision for <b>{n['node']}</b>: a new generation of its desired "
                                  "state, served on port 5001. Each item names the AWS object behind it."
                                  + ("" if add or chg or rem else " (This cloudsync logs only the count: its image "
                                     "has no /events.)")]})
    fetch_t = {}
    for f in g["fetches"]:
        if only and f["node"] != only:
            continue
        fetch_t.setdefault((f["node"], f["generation"]), f["t"])
        msgs.append({"at": f["t"], "src": f["node"], "dst": "cloudsync", "kind": "req",
                     "label": f"fetch generation {f['generation']}",
                     "fields": [["Fetched", _ms(f["t"]) + f" ({api}'s clock)"]],
                     "what": [f"{f['node']}'s agent (pyite-cloudsync-agent) polls every 2 seconds; this is the first "
                              "fetch of the new generation. It compares it with what it applied last time and runs "
                              "only the difference."]})
    for node in touched:
        log, rules, routes = split_node(nodes.get(node, ""))
        gens = set(g["nodes"].get(node, []))
        items = {i["id"]: i for p in g["passes"] for n in p["nodes"] if n["node"] == node
                 for i in n["added"] + n["changed"] + n["removed"]}
        blocks = parse_agent_log(log)
        steps = [s for b in blocks if b["generation"] in gens for s in b["steps"]]
        # a table's name: this apply's "table N NAME" items, else the agent's earlier ones (a change to a route only)
        nm = {**table_names([s for b in blocks for s in b["steps"]]), **names}
        if steps:
            agent_src = True
            agent_ms = agent_ms and all(s["ms"] for s in steps)
        last = None
        for k, s in enumerate(steps):
            floor = max((v for (nn, gg), v in fetch_t.items() if nn == node), default=s["t"])
            at = max(s["t"], floor)
            last = at
            if k >= MAX_APPLY_LINES:
                continue
            it = items.get(s["id"], {})
            code = it.get("apply" if s["verb"] == "apply" else "undo", [])
            msgs.append({"at": at, "src": node, "dst": node, "kind": "err" if s["failed"] else "ack",
                         "label": f"{s['verb']} {s['id']}", "code": code,
                         "fields": [["Item", s["id"]], ["AWS object", s["why"]],
                                    ["Logged", (_ms(s["t"]) + " (the agent's log)") if s["ms"] else
                                     (_sec(s["t"]) + " (whole seconds: this agent logs no milliseconds)")]]
                         + [["Failed", e] for e in s["errors"]],
                         "what": [("The agent ran the item's commands" if s["verb"] == "apply" else
                                   "The item went away or changed: the agent ran its undo commands")
                                  + (", and one failed; it tries again on its next poll." if s["failed"] else ".")]})
        if len(steps) > MAX_APPLY_LINES:
            msgs.append({"at": last, "src": node, "dst": node, "kind": "ack",
                         "label": f"and {len(steps) - MAX_APPLY_LINES} more items",
                         "fields": [], "what": [f"{node}'s agent applied {len(steps)} items in this apply; the first "
                                                f"{MAX_APPLY_LINES} are drawn."]})
        now = []
        for i in items.values():
            if "apply" in i:
                now += kernel_lines(i["apply"], rules, routes, nm)
        if now and last is not None:
            msgs.append({"at": last, "src": node, "dst": node, "kind": "rep",
                         "label": f"kernel now: {len(now)} line{'s' if len(now) != 1 else ''}", "code": now,
                         "fields": [["Read", "ip rule show; ip route show table all (as it is now)"]],
                         "what": [f"What {node}'s kernel holds now for this apply's routes and rules: the end of the "
                                  "path, the data plane that forwards packets."]})
    if agent_src:
        sources.append("each node's /var/log/cloudsync.log (" + ("milliseconds" if agent_ms else "whole seconds")
                       + ") and its ip rule, ip route now")
    msgs.sort(key=lambda m: m["at"])
    total = len(msgs)
    msgs = msgs[:MAX_MESSAGES]
    t0 = msgs[0]["at"] if msgs else g["start"]
    for m in msgs:
        m["t"] = _rel(m.pop("at"), t0)
        m.setdefault("states", [])
        m.setdefault("fields", [])
        m.setdefault("what", [])
    items_n = sum(len(n["added"]) + len(n["changed"]) + len(n["removed"]) for p in g["passes"] for n in p["nodes"])
    span = (msgs[-1]["t"] / 1000.0) if msgs else 0
    return {"title": f"Apply at {_sec(g['start'])} UTC: {', '.join(g['nodes'])}",
            "key": f"{g['start']:.3f}:{only}",
            "lanes": lanes, "messages": msgs,
            "pills": [{"text": f"{len(g['nodes'])} node{'s' if len(g['nodes']) != 1 else ''}"},
                      {"text": f"{items_n} item change{'s' if items_n != 1 else ''}"},
                      {"text": f"{span:.1f} s in all"}],
            "more": f"and {total - MAX_MESSAGES} more messages, not drawn" if total > MAX_MESSAGES else "",
            "notes": [f"Times: milliseconds after the first message. Sources: {'; '.join(sources)}."]
            + ([f"OpenTofu's API calls are not shown: {ctl} has no provider log for this apply ({TF_LOG}"
                + (", which is absent" if not tflog else "") + f"). To log them, set {SWITCH}."]
               if ctl and not writes else [])}


# ------------------------------------------------------------------------------------------------ the provider
_tf_lock = threading.Lock()
_tf_cache: dict[tuple, tuple[str, dict]] = {}


def _ctl(lab, opts) -> str | None:
    n = opts.get("ctl") or ("ctl" if "ctl" in lab.nodes else None)
    if n and n not in lab.nodes:
        raise TabError(f"no node {n} in this lab")
    return n


def _events(lab, node) -> list[dict]:
    r = core.run(lab, node, EVENTS, via="sh", timeout=15)
    ev = parse_events(r.stdout) if r.returncode == 0 else None
    if ev is None:
        ev = parse_journal(sh(lab, node, JOURNAL))
    return ev


def _tf(lab, ctl) -> dict | None:
    """OpenTofu on ctl: stat its state every time; when it changed (an apply), read the two state files and the
    provider log again. {mtime, diff, log}"""
    r = core.run(lab, ctl, STAT, via="sh", timeout=15)
    st = parse_stat(r.stdout)
    cur = st.get("terraform.tfstate")
    if not cur:
        return None
    sig = json.dumps(sorted(st.items()))
    with _tf_lock:
        hit = _tf_cache.get((lab.id, ctl))
    if hit and hit[0] == sig:
        return hit[1]
    diff = []
    if "terraform.tfstate.backup" in st:      # the first apply ever has no backup: nothing to compare with
        cur_text, _, old_text = sh(lab, ctl, STATES, timeout=30).partition("#PYITE-BACKUP#")
        diff = state_diff(cur_text, old_text)
    out = {"mtime": cur[0], "diff": diff, "log": parse_tflog(core.run(lab, ctl, TFLOG, via="sh", timeout=30).stdout)}
    with _tf_lock:
        _tf_cache[(lab.id, ctl)] = (sig, out)
    return out


def query(lab, opts: dict, params: dict) -> dict:
    api = api_node(lab, opts)
    if not api:
        return {"lanes": [], "messages": [], "empty": "This lab has no api node running cloudsync."}
    ctl = _ctl(lab, opts)
    events = cached(("cloud-api-events", lab.id, api), lambda: _events(lab, api))
    groups = applies(events)
    if not groups:
        return {"lanes": [], "messages": [], "source": [EVENTS],
                "empty": "cloudsync has made no change yet. Apply some OpenTofu code on ctl: the apply appears here "
                         "within a few seconds."}
    try:
        i = int(params.get("apply") or 0)
    except ValueError:
        raise TabError("apply: a number, 0 for the newest")
    if i >= len(groups):
        raise TabError(f"cloudsync keeps {len(groups)} applies; pick a newer one")
    g = groups[i]
    only = params.get("node", "")
    if only and only not in g["nodes"]:
        only = ""
    touched = [n for n in g["nodes"] if (not only or n == only) and n in lab.nodes]
    outs = {n: cached(("cloud-api-node", lab.id, n), lambda n=n: core.run(lab, n, NODE, via="sh", timeout=20).stdout)
            for n in touched}
    tf, tflog = None, []
    if ctl:
        tf = _tf(lab, ctl)
        tflog = (tf or {}).get("log", [])
    prev_end = groups[i + 1]["end"] if i + 1 < len(groups) else None
    out = ladder(g, api=api, ctl=ctl, nodes=outs, tf=tf, tflog=tflog, prev_end=prev_end, only=only)
    out["source"] = [f"{api}: {EVENTS}"] + ([f"{ctl}: {STAT}", f"{ctl}: diff terraform.tfstate .backup",
                                            f"{ctl}: the HTTP entries of {TF_LOG}, if there is one"] if ctl else []) + \
        [f"{n}: tail /var/log/cloudsync.log; ip rule show; ip route show table all" for n in touched]
    if params.get("node") and params["node"] not in g["nodes"]:
        out["notes"].insert(0, f"This apply changed nothing on {params['node']}: every node it changed is shown.")
    return out


def form(lab, opts: dict) -> list[dict]:
    api = api_node(lab, opts)
    ctl = _ctl(lab, opts)
    nodes = sorted(n for n in lab.nodes if n not in (api, ctl))
    return [{"id": "apply", "label": "Apply", "kind": "select", "default": "0",
             "choices": [["0", "the newest"]] + [[str(k), f"{k} before it"] for k in range(1, KEEP)]},
            {"id": "node", "label": "Node", "kind": "select", "default": "",
             "choices": [["", "every node it changed"]] + [[n, n] for n in nodes]}]


def validate(lab, opts: dict) -> list[str]:
    errs = []
    for k in ("api", "ctl"):
        if opts.get(k) and opts[k] not in lab.nodes:
            errs.append(f"{k}: no node {opts[k]} in this lab")
    return errs


PROVIDER = Provider(id="cloud-api", title="API to data plane", render="ladder", query=query, form=form,
                    validate=validate, poll=3, button="", troubleshooting=False,
                    about="One tofu apply: the API calls, cloudsync's decision per node, each node agent's commands "
                          "and the routes and rules they left in the kernel.",
                    options={"api": "the node running cloudsync (default: api)",
                             "ctl": "the node running OpenTofu (default: ctl)"})
