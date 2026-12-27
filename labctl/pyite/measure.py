"""Measured runs for the viewer's Runs tab.

A run = the levers applied (levers.py) + the lab's workload started + a measurement window. Results are
kept with the lever settings they were measured under (.run/measure/<lab>.json, the last KEEP runs), so
the viewer can pin one and compare the next with it.

The kinds, from the lab's `views:` (and `workload: convergence`, convergence.py):

- `workload: probes`: steps, probes, metrics, tiles, chart and verdict declared in data (probes.py, #1476).
- `workload: shift`: the lab's on-call shift played, then the pager's log counted (shift.py, #1580); its
  results have the probes shape.
- `workload: method`: one task done two ways, measured from system records only: command logs, customers'
  probe logs and a drained state (method.py, #1577). Never the learner's time.

- `run: {node, cmd}` (the TCP form, and any lab whose results come from elsewhere): the command, once.
  TCP's results are the connection it opened (conversations.py), drawn by the Runs tab's Results mode.
- `classes:` (QoS): per traffic class, a load (iperf3, its rate a lever), a ping probe for the queue delay
  and the queues it goes through, read with `tc -s -j` about once a second:

    classes:
      - id: video
        label: "Video · AF41"
        detail: "source cam 192.168.4.10, destination server 192.168.2.10 port 5202"
        load: {node: cam, rate: video, cmd: "iperf3 -u -c 192.168.2.10 -p 5202 -b {video}M -t {seconds} -J --dscp AF41"}
        probe: {node: cam, dst: 192.168.2.10, tos: 0x88}
        queue: [{node: r1, dev: eth2, class: "10:2"}]      # or {root: true}, or {ingress: true} (policers)
        contract: police_rate                              # optional: what the class may send (Mbit/s, a lever or a number)

  Per class a run gives: data delivered (iperf3's receiver numbers, Mbit/s), the queue delay (each probe's
  round trip minus the idle round trip, per second), drops in the queue and by policers, ECN marks and the
  deepest backlog. Never packets per second (§10).
"""
from __future__ import annotations

import ipaddress
import json
import re
import threading
import time

from . import levers

KEEP = 20
LEAD = 1.0             # seconds probed before the load starts: the idle round trip
TAIL = 1.0             # and after it ends
PROBE_EVERY = 0.2      # five probes a second per class
HANDLE = re.compile(r"[0-9a-f]{1,4}:[0-9a-f]{0,4}")
UNITS = {"mbit/s": 1.0, "kbit/s": 0.001, "gbit/s": 1000.0}
MARK_KEYS = ("marked", "ecn_mark")

_jobs: dict[str, dict] = {}
_lock = threading.Lock()


# ---------------------------------------------------------------- the declaration (labctl validate)
def validate(lab, s: dict, known: set) -> list[str]:
    if s.get("workload") == "convergence":
        from . import convergence
        return convergence.validate(lab, s)
    if s.get("workload") == "probes":   # the generic workload, declared in data (probes.py, #1476)
        from . import probes
        return probes.validate(lab, s, known)
    if s.get("workload") == "shift":   # an on-call shift played, its pages counted (shift.py, #1580)
        from . import shift
        return shift.validate(lab, s, known)
    if s.get("workload") == "method":   # one task done two ways, measured from records (method.py, #1577)
        from . import method
        return method.validate(lab, s, known)
    errs = []
    if s.get("workload") is not None:
        return ["views: runs workload must be convergence, probes, shift or method (or left out)"]
    by = {l.get("id"): l for l in s["levers"]}
    secs = s.get("seconds", 10)
    if not isinstance(secs, int) or isinstance(secs, bool) or not 3 <= secs <= 30:
        errs.append("views: runs seconds must be a whole number from 3 to 30")
    run = s.get("run")
    if run is not None and (not isinstance(run, dict) or run.get("node") not in lab.nodes or not run.get("cmd")):
        errs.append("views: runs run needs node (in the topology) and cmd")
    if not s["classes"] and run is None:
        errs.append("views: runs needs classes (a measured run) or run (one command)")
    ids = []
    for c in s["classes"]:
        if not isinstance(c, dict):
            errs.append("views: runs classes are mappings")
            continue
        cid, where = c.get("id"), f"views: runs class {c.get('id')!r}"
        if not isinstance(cid, str) or not levers.ID.fullmatch(cid) or cid in ids:
            errs.append(f"{where}: needs a distinct id (lowercase letters, digits, _)")
        ids.append(cid)
        if not c.get("label"):
            errs.append(f"{where}: needs a label")
        ld = c.get("load")
        if ld is not None:
            if not isinstance(ld, dict) or ld.get("node") not in lab.nodes or not ld.get("cmd"):
                errs.append(f"{where}: load needs node (in the topology) and cmd")
            else:
                for name in levers.PLACE.findall(str(ld["cmd"])):
                    if name not in known:
                        errs.append(f"{where}: load uses {{{name}}}, which is no lever")
                rl = by.get(ld.get("rate"))
                if ld.get("rate") is not None and (not rl or "range" not in rl):
                    errs.append(f"{where}: load rate must name a lever with a range")
                elif rl and str(rl.get("unit", "")).lower() not in UNITS:
                    errs.append(f"{where}: the rate lever's unit must be one of {', '.join(UNITS)}")
        pr = c.get("probe")
        if pr is not None:
            ok = isinstance(pr, dict) and pr.get("node") in lab.nodes
            try:
                ipaddress.ip_address(str(pr.get("dst")))
            except ValueError:
                ok = False
            tos = pr.get("tos", 0) if isinstance(pr, dict) else None
            if not ok or not isinstance(tos, int) or isinstance(tos, bool) or not 0 <= tos <= 255:
                errs.append(f"{where}: probe needs node (in the topology), dst (an address) and tos 0-255")
        for q in c.get("queue") or []:
            kinds = [k for k in ("class", "root", "ingress") if q.get(k)] if isinstance(q, dict) else []
            if not isinstance(q, dict) or q.get("node") not in lab.nodes or not levers.IFACE.fullmatch(str(q.get("dev", ""))) or len(kinds) != 1:
                errs.append(f"{where}: each queue needs node, dev and one of class, root or ingress")
            elif q.get("class") and not HANDLE.fullmatch(str(q["class"])):
                errs.append(f"{where}: queue class {q['class']!r} is not a tc handle like 10:2")
        ct = c.get("contract")
        if ct is not None and not (levers._num(ct) or (ct in by and "range" in by[ct])):
            errs.append(f"{where}: contract is a number (Mbit/s) or a lever with a range")
    return errs


# ---------------------------------------------------------------- reading what the tools print (pure)
def parse_tc(text: str) -> dict:
    """The poll script's output: qdiscs, classes, filters on the dev, and its ingress filters."""
    secs = (text or "").split("@@")
    def arrays(t):
        out = []
        for line in t.splitlines():
            line = line.strip()
            if line.startswith("["):
                try:
                    out += json.loads(line)
                except ValueError:
                    pass
        return out
    secs += [""] * (4 - len(secs))
    return {"qdiscs": arrays(secs[0]), "classes": arrays(secs[1]), "filters": arrays(secs[2]), "ingress": arrays(secs[3])}


def _police(filters, classid=None) -> int:
    n = 0
    for f in filters:
        o = f.get("options") or {}
        if classid is not None and o.get("classid") != classid:
            continue
        for a in o.get("actions") or []:
            if a.get("kind") == "police":
                n += int((a.get("stats") or {}).get("drops") or 0)
    return n


def counters(tc: dict, q: dict) -> dict:
    """One queue's counters now: drops in the queue, drops by policers, ECN marks, backlog and bytes."""
    out = {"drops": 0, "police": 0, "marks": 0, "backlog": 0, "bytes": 0}
    if q.get("ingress"):
        out["police"] = _police(tc["ingress"])
        return out
    if q.get("root"):
        qs = [x for x in tc["qdiscs"] if x.get("root")]
    else:
        cid = str(q["class"])
        qs = [x for x in tc["qdiscs"] if x.get("parent") == cid]
        out["police"] = _police(tc["filters"], cid)
        cl = next((x for x in tc["classes"] if x.get("handle") == cid), None)
        if cl:
            out["bytes"] = int((cl.get("stats") or {}).get("bytes") or 0)
    for x in qs:
        out["drops"] += int(x.get("drops") or 0)
        out["backlog"] += int(x.get("backlog") or 0)
        out["marks"] += sum(int(x.get(k) or 0) for k in MARK_KEYS)
        if q.get("root"):
            out["bytes"] += int(x.get("bytes") or 0)
    return out


PING = re.compile(r"^\[(\d+(?:\.\d+)?)\].*icmp_seq=(\d+).*time=([\d.]+) ms")


def parse_ping(text: str) -> dict:
    """ping -D output: each reply's receive time, seq and round trip; how many were sent."""
    replies, sent = [], None
    for line in (text or "").splitlines():
        m = PING.match(line.strip())
        if m:
            replies.append((float(m.group(1)), int(m.group(2)), float(m.group(3))))
        m = re.search(r"(\d+) packets transmitted", line)
        if m:
            sent = int(m.group(1))
    seqs = {r[1] for r in replies}
    if sent is None:
        sent = max(seqs) if seqs else 0
    return {"replies": replies, "sent": sent, "lost": max(0, sent - len(seqs))}


def parse_iperf(text: str) -> dict:
    """iperf3 -J: the data the receiver got (Mbit/s), TCP resends or UDP loss, or the error."""
    t = text or ""
    i = t.find("{")
    try:
        j = json.loads(t[i:]) if i >= 0 else {}
    except ValueError:
        j = {}
    if not j:
        return {"error": (t.strip().splitlines() or ["no output"])[-1][:200]}
    end = j.get("end") or {}
    proto = ((j.get("start") or {}).get("test_start") or {}).get("protocol", "TCP").lower()
    out = {"proto": proto}
    rec = end.get("sum_received") or {}
    if proto == "udp":
        s = end.get("sum") or {}
        if rec.get("bytes") is not None and rec.get("seconds"):
            out["mbit"] = rec["bytes"] * 8 / rec["seconds"] / 1e6
        elif s.get("seconds"):
            out["mbit"] = s.get("bytes", 0) * 8 / s["seconds"] / 1e6 * (1 - (s.get("lost_percent") or 0) / 100)
        out["lost_pct"] = s.get("lost_percent")
        out["jitter_ms"] = s.get("jitter_ms")
    else:
        if rec.get("seconds"):
            out["mbit"] = rec.get("bytes", 0) * 8 / rec["seconds"] / 1e6
        out["resent"] = (end.get("sum_sent") or {}).get("retransmits")
    if j.get("error"):
        out["error"] = str(j["error"])[:200]
    return out


def delays(pings: dict, base: float, t0: float, bin_s: float = 1.0) -> list:
    """Queue delay per second: each probe's round trip minus the idle round trip, by the time it was sent."""
    bins: dict[int, list] = {}
    for rx, _, rtt in pings["replies"]:
        sent = rx - rtt / 1000 - t0
        bins.setdefault(int(sent // bin_s), []).append(max(0.0, rtt - base))
    return [[k * bin_s * 1000, round(sum(v) / len(v), 2)] for k, v in sorted(bins.items()) if k >= 0]


def summarise(s: dict, values: dict, t0: float, samples: dict, pings: dict, loads: dict, seconds: int) -> list[dict]:
    """Per class: delivered, offered, queue delay (avg, max, series), drops, marks, deepest backlog."""
    rtts = [r[2] for p in pings.values() for r in p["replies"]]
    base = min(rtts) if rtts else 0.0
    by = {l["id"]: l for l in s["levers"]}
    out = []
    for c in s["classes"]:
        cid = c["id"]
        row = {"id": cid, "label": c.get("label", cid), "detail": c.get("detail", "")}
        ld = c.get("load")
        if ld:
            rl = by.get(ld.get("rate"))
            if rl is not None:
                row["offered_mbit"] = round(float(values.get(rl["id"]) or 0) * UNITS[str(rl.get("unit", "Mbit/s")).lower()], 3)
            res = loads.get(cid)
            if res is None:
                row["delivered_mbit"] = 0.0 if row.get("offered_mbit") == 0 else None
                row["idle"] = row.get("offered_mbit") == 0
            else:
                row["delivered_mbit"] = round(res["mbit"], 3) if res.get("mbit") is not None else 0.0
                for k in ("proto", "error", "resent", "lost_pct", "jitter_ms"):
                    if res.get(k) is not None:
                        row[k] = res[k]
        ct = c.get("contract")
        if ct is not None:
            row["contract_mbit"] = float(ct) if levers._num(ct) else round(float(values.get(ct) or 0) * UNITS[str(by[ct].get("unit", "Mbit/s")).lower()], 3)
        p = pings.get(cid)
        if p is not None:
            ser = delays(p, base, t0)
            window = [v for t, v in ser if LEAD * 1000 <= t < (LEAD + seconds) * 1000] or [v for _, v in ser]
            row["delay"] = {"avg_ms": round(sum(window) / len(window), 1) if window else None,
                            "max_ms": round(max(window), 1) if window else None, "series": ser}
            row["probes"] = {"sent": p["sent"], "lost": p["lost"]}
        q = samples.get(cid) or []
        if q:
            first, last = q[0][1], q[-1][1]
            d = {k: max(0, last[k] - first[k]) for k in ("drops", "police", "marks")}
            row["drops"] = {"queue": d["drops"], "police": d["police"]}
            row["marks"] = d["marks"]
            row["backlog_max"] = max(x[1]["backlog"] for x in q)
            row["backlog"] = [[round((t - t0) * 1000), x["backlog"]] for t, x in q]
        out.append(row)
    return out


# ---------------------------------------------------------------- running one
def _file(lab):
    from . import core
    return core.RUN_DIR / "measure" / f"{lab.id}.json"


def results(lab) -> list:
    try:
        return json.loads(_file(lab).read_text())
    except (OSError, ValueError):
        return []


def _keep(lab, res: dict):
    allr = (results(lab) + [res])[-KEEP:]
    try:
        _file(lab).parent.mkdir(parents=True, exist_ok=True)
        _file(lab).write_text(json.dumps(allr))
    except OSError:
        pass


def poll_script(dev: str) -> str:
    if not levers.IFACE.fullmatch(dev):
        raise ValueError("bad interface name")
    return (f"tc -s -j qdisc show dev {dev}; echo; echo @@; tc -s -j class show dev {dev}; echo; echo @@; "
            f"for p in $(tc qdisc show dev {dev} | awk '$1==\"qdisc\" {{print $3}}'); do tc -s -j filter show dev {dev} parent $p 2>/dev/null; echo; done; "
            f"echo @@; tc -s -j filter show dev {dev} ingress 2>/dev/null; echo")


def probe_cmd(pr: dict, secs: float) -> str:
    dst = str(ipaddress.ip_address(str(pr["dst"])))
    tos = int(pr.get("tos", 0))
    if not 0 <= tos <= 255:
        raise ValueError("bad tos")
    # a count, not a deadline (-w): with -w, iputils ping exits at the first ICMP error, such as a
    # router's "Destination Net Unreachable", and the class would lose the rest of its probes (#87)
    return f"ping -D -n -i {PROBE_EVERY} -W 1 -c {max(1, round(secs / PROBE_EVERY))} {'-Q %d ' % tos if tos else ''}{dst}"


def lever_text(s: dict, values: dict) -> list[dict]:
    out = []
    for l in s["levers"]:
        v = values.get(l["id"])
        if l.get("choices"):
            t = next((c.get("label", c["value"]) for c in l["choices"] if c["value"] == v), str(v))
        else:
            t = f"{levers.text(v)} {l.get('unit', '')}".strip() if v is not None else "–"
        out.append({"id": l["id"], "label": l.get("label", l["id"]), "value": v, "text": t, **({"role": l["role"]} if l.get("role") else {})})
    return out


def _work(lab, s: dict, want: dict, job: dict):
    from . import core
    try:
        applied = levers.apply(lab, want)
        values = applied["values"]
        job.update(state="running", commands=applied["commands"], t0=time.time())
        res = {"id": int(time.time() * 1000), "lab": lab.id, "started": time.time(), "values": values,
               "levers": lever_text(s, values), "commands": applied["commands"]}
        if s.get("workload") == "convergence":   # the Faults probe while a fault is in (convergence.py)
            from . import convergence
            res.update(convergence.run(lab, s, values, job), kind="convergence")
        elif s.get("workload") == "probes":   # steps, probes and tiles declared in data (probes.py)
            from . import probes
            res.update(probes.run(lab, s, values, job), kind="probes")
            # setup and restore are shown with the levers' commands (#1847): the strip's list, unchanged
            res["commands"] = res["commands"] + [f"{x['node']}# {x['cmd']}" + (f"  [exit {x['rc']}]" if x["rc"] else "")
                                                 for x in res.get("setup") or []] + \
                [f"{x['node']}# {x['cmd']}  [after the run]" + (f" [exit {x['rc']}]" if x["rc"] else "") for x in res.get("restore") or []]
        elif s.get("workload") == "shift":   # the shift played, the pager's log counted (shift.py): drawn as probes
            from . import shift
            res.update(shift.run(lab, s, values, job), kind="probes")
        elif s.get("workload") == "method":   # the learner does the task; logs and probes say how it went (method.py)
            from . import method
            res.update(method.run(lab, s, values, job), kind="method")
        elif not s["classes"]:   # one command (the TCP form): its results are the connection it opened
            run = s["run"]
            cmd = levers.render(str(run["cmd"]), {**values, "seconds": int(s.get("seconds") or 10)})
            r = core.run(lab, run["node"], cmd, via="sh", timeout=120)
            res.update(kind="command", node=run["node"], cmd=cmd, rc=r.returncode,
                       out=(r.stdout + r.stderr)[-2000:], ended=time.time())
        else:
            res.update(_measure(lab, s, values, job), kind="classes")
        _keep(lab, res)
        job.update(state="done", result=res["id"], ended=time.time())
    except Exception as e:   # a failed run says why in the strip
        job.update(state="failed", error=str(e)[:400], ended=time.time())


def _measure(lab, s: dict, values: dict, job: dict) -> dict:
    from . import core
    secs = int(s.get("seconds") or 10)
    vals = {**values, "seconds": secs}
    total = LEAD + secs + TAIL
    t0 = time.time()
    job.update(seconds=total)
    out_pings, out_loads, threads = {}, {}, []

    def probe(c):
        r = core.run(lab, c["probe"]["node"], probe_cmd(c["probe"], total + 1), via="sh", timeout=int(total) + 15)
        out_pings[c["id"]] = parse_ping(r.stdout)

    def load(c):
        cmd = f"sleep {LEAD}; " + levers.render(str(c["load"]["cmd"]), vals)
        r = core.run(lab, c["load"]["node"], cmd, via="sh", timeout=secs + 40)
        out_loads[c["id"]] = parse_iperf(r.stdout + "\n" + r.stderr)

    by = {l["id"]: l for l in s["levers"]}
    for c in s["classes"]:
        if c.get("probe"):
            threads.append(threading.Thread(target=probe, args=(c,), daemon=True))
        ld = c.get("load")
        if ld and not (ld.get("rate") in by and not values.get(ld["rate"])):   # a rate of 0: that class stays idle
            threads.append(threading.Thread(target=load, args=(c,), daemon=True))
    for t in threads:
        t.start()
    # the queues, about once a second, one tc dump per node and interface
    devs = sorted({(q["node"], q["dev"]) for c in s["classes"] for q in c.get("queue") or []})
    samples: dict[str, list] = {c["id"]: [] for c in s["classes"]}
    while True:
        tick = time.time()
        dumps = {nd: parse_tc(core.run(lab, nd[0], poll_script(nd[1]), via="sh", timeout=10).stdout) for nd in devs}
        for c in s["classes"]:
            qs = c.get("queue") or []
            if not qs:
                continue
            tot = {"drops": 0, "police": 0, "marks": 0, "backlog": 0, "bytes": 0}
            for q in qs:
                for k, v in counters(dumps[(q["node"], q["dev"])], q).items():
                    tot[k] += v
            samples[c["id"]].append((tick, tot))
        el = time.time() - t0
        job["elapsed"] = round(el, 1)
        if el >= total and not any(t.is_alive() for t in threads) or el > total + 45:
            break
        time.sleep(max(0.05, 1.0 - (time.time() - tick)))
    for t in threads:
        t.join(timeout=5)
    return {"seconds": secs, "lead": LEAD, "ended": time.time(), "measured_on": s.get("measured_on"),
            "base_rtt_ms": min((r[2] for p in out_pings.values() for r in p["replies"]), default=None),
            "classes": summarise(s, values, t0, samples, out_pings, out_loads, secs)}


def start(lab, want: dict) -> dict:
    from . import core
    s = levers.spec(lab)
    if s is None:
        raise core.LabError("this lab has no runs")
    if core.is_troubleshooting(lab):
        raise core.LabError("troubleshooting labs have no runs")
    if not core.topo_up(lab):
        raise core.LabError("start the lab first")
    levers.resolve(s, want or {}, levers.saved(lab))   # refuse bad values before anything runs
    with _lock:
        j = _jobs.get(lab.id)
        if j and j["state"] in ("applying", "running"):
            raise core.LabError("a run is already going on in this lab")
        job = _jobs[lab.id] = {"state": "applying", "started": time.time()}
    threading.Thread(target=_work, args=(lab, s, want or {}, job), daemon=True).start()
    return dict(job)


def busy(lab) -> bool:
    j = _jobs.get(lab.id)
    return bool(j and j["state"] in ("applying", "running"))


def status(lab) -> dict:
    j = dict(_jobs.get(lab.id) or {})
    if j.get("state") in ("applying", "running") and not j.get("task"):   # a method run: never the learner's time
        j["elapsed"] = round(time.time() - j.get("t0", j["started"]), 1)
    return {"job": j, "results": results(lab), "now": time.time()}


def clear(lab):
    with _lock:
        _jobs.pop(lab.id, None)
