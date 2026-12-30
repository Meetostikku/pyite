# Every host of the site (servers, clients, the log server and the assessors) starts from this one file:
# the assessor's kit and the written plan first, then each node's own addresses and services below.
mkdir -p /opt/assess/plan
cat > /opt/assess/assess <<'PYITE_EOF'
#!/usr/bin/env python3
# assess: the PYITE site assessor's kit (Apache-2.0). Tests the site's written plan from where it runs,
# never by reading a firewall's files.
#   assess grid [--to ZONES] [-4|-6] [--save]   every planned and unplanned flow from this node, against the plan
#   assess logcheck [--save]                     forbidden flows from log1; each needs a line on log1 within 5 s
#   assess logcheck --from SRC --ports P,P       lines for probes another node sent (an outside scan)
#   assess hatest [--seconds N] [--save]         a long session through the firewall pair while you fail fw-a
#   assess rh0 TARGET PORT                       one TCP SYN with an IPv6 type 0 routing header: answered or dropped
#   assess mark V-ID STATUS DETAILS               record a verdict in admin1's checklist; assess checklist shows them all
# The plan it reads: /opt/assess/plan/hosts.txt and flows.txt (a copy of admin1's /root/plan).
# Copyright 2026 the PYITE authors. Licensed under the Apache License, Version 2.0.
import argparse, concurrent.futures as cf, datetime, os, random, re, socket, struct, sys, threading, time

PLAN = "/opt/assess/plan"
EVIDENCE = "/root/evidence"
OUTSIDE_TARGET = "ext-assessor"


def now():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def read_table(name):
    rows = []
    for line in open(os.path.join(PLAN, name)):
        line = line.split("#", 1)[0].strip()
        if line:
            rows.append(line.split())
    return rows


def plan():
    hosts = {}
    for r in read_table("hosts.txt"):
        name, zone, v4, v6, out4, out6 = (r + ["-"] * 6)[:6]
        hosts[name] = {"zone": zone, "v4": v4, "v6": v6, "out4": out4, "out6": out6}
    flows = []
    for r in read_table("flows.txt"):
        src, dst, svcs = r[0].split(","), r[1].split(","), r[2:]
        flows.append((src, dst, svcs))
    return hosts, flows


def allowed(hosts, flows, src, dst, svc):
    sz, dz = hosts[src]["zone"], hosts[dst]["zone"]
    return any((src in s or sz in s) and (dst in d or dz in d) and svc in v for s, d, v in flows)


def ports_of(hosts, flows, name):
    """The services worth probing on a target: every service any flow names for it, and tcp/22."""
    z = hosts[name]["zone"]
    svcs = {"tcp/22"}
    for s, d, v in flows:
        if name in d or z in d:
            svcs.update(v)
    return sorted(svcs, key=lambda x: (x.split("/")[0], int(x.split("/")[1])))


def dns_query():
    qid = random.randint(0, 65535)
    name = b"".join(bytes([len(p)]) + p for p in b"www.site.example".split(b".")) + b"\0"
    return struct.pack("!HHHHHH", qid, 0x0100, 1, 0, 0, 0) + name + struct.pack("!HH", 1, 1)


def probe(addr, svc, timeout=2.0, sport=0):
    """open | filtered (no answer) | refused (a reset or an ICMP error came back)"""
    proto, port = svc.split("/")
    fam = socket.AF_INET6 if ":" in addr else socket.AF_INET
    s = socket.socket(fam, socket.SOCK_STREAM if proto == "tcp" else socket.SOCK_DGRAM)
    s.settimeout(timeout)
    try:
        if sport:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind(("::" if fam == socket.AF_INET6 else "0.0.0.0", sport))
        if proto == "tcp":
            s.connect((addr, int(port)))
            return "open"
        s.connect((addr, int(port)))
        s.send(dns_query() if port == "53" else b"assess\n")
        s.recv(512)
        return "open"
    except socket.timeout:
        return "filtered"
    except (ConnectionRefusedError, ConnectionResetError):
        return "refused"
    except OSError as e:
        return "filtered" if e.errno in (101, 113) else "refused"   # no route / host unreachable
    finally:
        s.close()


def targets(hosts, me, zones, fams):
    """(target, address, family) pairs this node probes, with the address it would really use."""
    out = []
    mz = hosts[me]["zone"]
    for name, h in hosts.items():
        if name == me or (name != OUTSIDE_TARGET and h["zone"] == "outside"):
            continue
        if h["zone"] == mz:            # inside one zone, traffic never crosses a firewall: not this plan's business
            continue
        if zones and h["zone"] not in zones:
            continue
        for fam in fams:
            if mz == "outside":
                a = h["out4"] if fam == 4 else h["out6"]
            else:
                a = h["v4"] if fam == 4 else h["v6"]
            if a != "-":
                out.append((name, a, fam))
    return out


def save(kind, text):
    os.makedirs(EVIDENCE, exist_ok=True)
    stamp = time.strftime("%Y%m%dT%H%M%S")
    f = os.path.join(EVIDENCE, f"{kind}-{socket.gethostname()}-{stamp}.txt")
    open(f, "w").write(text)
    link = os.path.join(EVIDENCE, f"{kind}-{socket.gethostname()}.txt")
    if os.path.lexists(link):
        os.remove(link)
    os.symlink(os.path.basename(f), link)
    return f


def run_grid(hosts, flows, me, zones, fams):
    jobs = [(t, addr, fam, svc, allowed(hosts, flows, me, t, svc))
            for t, addr, fam in targets(hosts, me, zones, fams) for svc in ports_of(hosts, flows, t)]
    with cf.ThreadPoolExecutor(max_workers=24) as pool:
        results = list(pool.map(lambda j: probe(j[1], j[3]), jobs))
    rows, diffs = [], []
    for (t, addr, fam, svc, exp), got in zip(jobs, results):
        ok = (got == "open") == exp
        rows.append(f"{t:13} {addr:21} {svc:9} {'open' if exp else 'closed':7} {got:9} {'ok' if ok else 'DIFFERS'}")
        if not ok:
            diffs.append(f"DIFFERS {t} {addr} {svc}: the plan says {'open' if exp else 'closed'}, found {got}")
    return rows, diffs


def cmd_grid(a):
    hosts, flows = plan()
    me = a.node or socket.gethostname()
    if me not in hosts:
        sys.exit(f"assess: {me} is not in {PLAN}/hosts.txt")
    zones = set(a.to.split(",")) if a.to else set()
    fams = [4] if a.v4 else [6] if a.v6 else [4, 6]
    rows, diffs = run_grid(hosts, flows, me, zones, fams)
    lines = [f"grid from {me} (zone {hosts[me]['zone']}), {now()}" + (f", to {a.to}" if a.to else ""),
             f"{'target':13} {'address':21} {'service':9} {'plan':7} {'found':9} verdict"] + rows
    lines.append(f"summary: {len(rows)} probes, {len(rows) - len(diffs)} as planned, {len(diffs)} differ")
    lines += diffs
    text = "\n".join(lines) + "\n"
    print(text, end="")
    if a.save:
        print(f"saved {save('grid', text)}")
    return 1 if diffs else 0


LOGS = "/var/log/fw/tcp.log"
LINE = re.compile(r"^(\S+) (\S+) (\S+) (.*)$")      # received, reported, host, message (log1's template)


def parse(line):
    m = LINE.match(line)
    if not m:
        return None
    got, rep, host, msg = m.groups()
    f = dict(re.findall(r"\b(SRC|DST|SPT|DPT|PROTO)=(\S+)", msg))
    act = re.search(r"\b(DROP|REJECT|DENY)\b", msg)
    try:
        d = (datetime.datetime.fromisoformat(got) - datetime.datetime.fromisoformat(rep)).total_seconds()
    except ValueError:
        d = None
    return {"received": got, "time": rep, "host": host, "action": act.group(1) if act else None,
            "delay": d, "raw": msg, **f}


def fields_ok(p):
    return bool(p and p["time"] and p.get("SRC") and p.get("DST") and p["action"])


def cmd_logcheck(a):
    hosts, flows = plan()
    me = socket.gethostname()
    out = [f"log check on {me}, {now()}: each line must reach {LOGS} (syslog over TCP) within 5 s",
           f"{'probe':38} {'sent by':8} {'logged by':10} {'delay':6} time / source / destination / action"]
    bad = 0
    if a.src:                      # lines for probes another node sent (an attack test from outside)
        since = time.time() - a.since
        try:
            lines = [parse(l.rstrip("\n")) for l in open(LOGS)]
        except FileNotFoundError:
            lines = []
        for port in a.ports.split(","):
            hit = [p for p in lines if p and p.get("SRC") == a.src and p.get("DPT") == port
                   and datetime.datetime.fromisoformat(p["time"]).timestamp() >= since]
            p = hit[-1] if hit else None
            ok = fields_ok(p) and p["delay"] is not None and p["delay"] <= 5
            bad += not ok
            desc = f"{a.src} -> port {port}"
            out.append(f"{desc:38} {'outside':8} {(p or {}).get('host', '-'):10} "
                       f"{'' if not p or p['delay'] is None else f'{p['delay']:.1f} s':6} "
                       + (f"{p['time']} {p['SRC']} {p['DST']} {p['action']}" if ok else "MISSING"))
    else:                          # forbidden flows from here: to the server zones, and out to the internet
        tests = [(t, svc) for t in ("app1", "db1", OUTSIDE_TARGET) for svc in ("tcp/22",)
                 if not allowed(hosts, flows, me, t, svc)]
        size = os.path.getsize(LOGS) if os.path.exists(LOGS) else 0
        jobs = [(t, svc, hosts[t]["v4" if fam == 4 else "v6"], 47000 + 2 * i + (fam == 6))
                for i, (t, svc) in enumerate(tests) for fam in (4, 6)]
        with cf.ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(lambda j: probe(j[2], j[1], timeout=1.0, sport=j[3]), jobs))
        found = {}
        end = time.time() + 6
        while time.time() < end and len(found) < len(jobs):
            try:
                with open(LOGS) as f:
                    f.seek(size)
                    for line in f:
                        p = parse(line.rstrip("\n"))
                        if p and p.get("SPT"):
                            found.setdefault(p["SPT"], p)
            except FileNotFoundError:
                pass
            if len([j for j in jobs if str(j[3]) in found]) == len(jobs):
                break
            time.sleep(0.3)
        for t, svc, addr, sport in jobs:
            p = found.get(str(sport))
            ok = fields_ok(p) and p.get("DPT") == svc.split("/")[1] and p["delay"] is not None and p["delay"] <= 5
            bad += not ok
            desc = f"{t} {addr} {svc}"
            out.append(f"{desc:38} {me:8} {(p or {}).get('host', '-'):10} "
                       f"{'' if not p or p['delay'] is None else f'{p['delay']:.1f} s':6} "
                       + (f"{p['time']} {p['SRC']} {p['DST']} {p['action']}" if ok else "MISSING"))
    out.append(f"summary: {len(out) - 2} forbidden flows, {len(out) - 2 - bad} logged as required, {bad} missing")
    text = "\n".join(out) + "\n"
    print(text, end="")
    if a.save:
        print(f"saved {save('logcheck', text)}")
    return 1 if bad else 0


def cmd_hatest(a):
    hosts, flows = plan()
    me = socket.gethostname()
    vip, target = a.vip, hosts[a.target]["v4"]
    owners, lock, stop = [], threading.Lock(), threading.Event()
    during = {}

    def grid_during(owner):
        rows, diffs = run_grid(hosts, flows, me, {"dmz", "outside"}, [4, 6])
        during.update(owner=owner, n=len(rows), diffs=diffs)

    def watch():
        last = None
        while not stop.is_set():
            o = "-"
            try:
                with socket.create_connection((vip, 22), timeout=0.5) as s:
                    s.settimeout(0.5)
                    o = s.recv(64).decode(errors="replace").split()[0]
            except OSError:
                pass
            if o != last and o != "-":
                with lock:
                    owners.append((time.time(), o))
                    if len({x for _, x in owners}) > 1 and not during:
                        during["owner"] = o
                        threading.Thread(target=grid_during, args=(o,), daemon=True).start()
                last = o
            time.sleep(0.3)

    t0 = time.time()
    w = threading.Thread(target=watch, daemon=True)
    w.start()
    out = [f"HA test from {socket.gethostname()}, {now()}: one TCP session to {a.target} {target} tcp/22 for {a.seconds} s,",
           f"a probe every 0.2 s; who holds the virtual address {vip} is asked every 0.3 s.",
           "Fail fw-a while it runs (on fw-a: pkill keepalived), and bring it back afterwards."]
    sent = late = 0
    gap = longest = 0.0
    died = None
    s, err = None, None
    for _ in range(5):             # the pair may still be choosing its master: try for about 15 s
        try:
            s = socket.create_connection((target, 22), timeout=3)
            break
        except OSError as e:
            err = e
            time.sleep(0.5)
    if s is None:
        stop.set()
        print("\n".join(out) + f"\nthe session could not be opened: {err}")
        return 1
    s.settimeout(1.0)
    last_ok = time.time()
    buf = b""
    while time.time() - t0 < a.seconds:
        sent += 1
        tag = f"p{sent}\n".encode()
        try:
            s.sendall(tag)
            t_send = time.time()
            while tag not in buf:
                try:
                    chunk = s.recv(4096)
                    if not chunk:
                        died = "the server closed the session"
                        break
                    buf += chunk
                except socket.timeout:
                    late += 1
                    if time.time() - last_ok > 10:
                        died = "no answer for 10 s: the session is dead"
                        break
                    if time.time() - t_send > 1.0:
                        break
            if died:
                break
            if tag in buf:
                buf = buf.split(tag, 1)[1]
                gap = time.time() - last_ok
                longest = max(longest, gap)
                last_ok = time.time()
        except OSError as e:
            died = f"the session broke: {e}"
            break
        time.sleep(0.2)
    stop.set()
    w.join(1)
    s.close()
    for _ in range(20):            # let a grid that started late finish
        if not during or during.get("n"):
            break
        time.sleep(0.5)
    moved = len({o for _, o in owners}) > 1
    out.append("who held the virtual address:")
    out += [f"  +{t - t0:5.1f} s  {o}" for t, o in owners] or ["  (no answer from the virtual address)"]
    out.append(f"probes sent {sent}; seconds spent waiting for an echo that was late: {late}")
    out.append(f"session: {'DIED, ' + died if died else 'alive at the end'}")
    grid_ok = bool(during.get("n")) and not during.get("diffs")
    if during.get("n"):
        out.append(f"grid from {me} to the DMZ and the Internet while {during['owner']} held the address: "
                   f"{during['n']} probes, {during['n'] - len(during['diffs'])} as planned")
        out += ["  " + d for d in during["diffs"]]
    ok = moved and not died and late <= 3 and grid_ok     # at most 3 one-second waits
    out.append("result: " + ("PASS: the address moved and the session survived" if ok else
               "FAIL: " + ("the address never moved (fail fw-a during the test)" if not moved else
                           "the session did not survive the failover" if died else
                           f"{late} s without an echo, more than 3" if late > 3 else
                           "the second firewall did not enforce the plan" if during.get("n") else
                           "no grid ran while the second firewall held the address")))
    text = "\n".join(out) + "\n"
    print(text, end="")
    if a.save:
        print(f"saved {save('hatest', text)}")
    return 0 if ok else 1


def cmd_rh0(a):
    from scapy.all import AsyncSniffer, IPv6, IPv6ExtHdrRouting, TCP, send, conf
    conf.verb = 0
    hosts, _ = plan()
    dst = hosts[a.target]["v6"] if a.target in hosts else a.target
    sport = random.randint(30000, 60000)
    sn = AsyncSniffer(filter=f"ip6 and tcp and src port {a.port} and dst port {sport}", count=1, iface="eth1")
    sn.start()
    time.sleep(0.5)
    send(IPv6(dst=dst) / IPv6ExtHdrRouting(type=0, segleft=0, addresses=[dst]) / TCP(sport=sport, dport=a.port, flags="S"))
    sn.join(timeout=3)
    if sn.running:
        sn.stop()
    got = sn.results
    print(f"rh0: one TCP SYN to {dst} port {a.port} carrying a type 0 routing header (segments left 0)")
    if not got:
        print("rh0: no answer: dropped on the way")
        return 0
    print(f"rh0: answered with flags {got[0][TCP].flags}: the routing header got through")
    return 1


CHECKLIST = "/root/plan/checklist.txt"
STATUSES = ("Not Reviewed", "Not a Finding", "Open", "Not Applicable")


def sections(text):
    """[(id, start, end)] of each [block] in the checklist text."""
    heads = [(m.group(1), m.start()) for m in re.finditer(r"^\[([^\]]+)\]\s*$", text, re.M)]
    return [(h, s, heads[i + 1][1] if i + 1 < len(heads) else len(text)) for i, (h, s) in enumerate(heads)]


def cmd_mark(a):
    if a.status not in STATUSES:
        sys.exit(f"assess: status must be one of: {', '.join(STATUSES)}")
    text = open(a.file).read()
    hit = [x for x in sections(text) if x[0] == a.id or x[0].split()[-1] == a.id]
    if not hit:
        sys.exit(f"assess: no [{a.id}] in {a.file}")
    sid, s, e = hit[0]
    block = text[s:e]
    def put(block, key, value):
        return re.sub(rf"^{key} =.*$", lambda m: f"{key} = {value}", block, count=1, flags=re.M)
    block = put(block, "status", a.status)
    block = put(block, "finding details", a.details)
    if a.comments is not None:
        block = put(block, "comments", a.comments)
    open(a.file, "w").write(text[:s] + block + text[e:])
    print(f"[{sid}] {a.status}: {a.details}")
    return 0


def cmd_checklist(a):
    text = open(a.file).read()
    bad = 0
    print(f"{'requirement':16} {'severity':16} {'status':15} finding details")
    for sid, s, e in sections(text):
        f = dict(re.findall(r"^([a-z ]+?) = ?(.*)$", text[s:e], re.M))
        st, det = f.get("status", ""), f.get("finding details", "")
        ok = st in STATUSES[1:] and bool(det.strip())
        bad += not ok
        print(f"{sid:16} {f.get('severity', ''):16} {st:15} {det[:70]}")
    print(f"summary: {len(sections(text))} requirements, {len(sections(text)) - bad} reviewed with details, {bad} to do")
    return 1 if bad else 0


def main():
    p = argparse.ArgumentParser(prog="assess", description="the site assessor's kit")
    sub = p.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("grid", help="probe every target in the plan from this node")
    g.add_argument("--to", help="only these target zones, comma-separated")
    g.add_argument("-4", dest="v4", action="store_true", help="IPv4 only")
    g.add_argument("-6", dest="v6", action="store_true", help="IPv6 only")
    g.add_argument("--node", help=argparse.SUPPRESS)
    g.add_argument("--save", action="store_true", help=f"keep the result in {EVIDENCE}")
    g.set_defaults(fn=cmd_grid)
    l = sub.add_parser("logcheck", help="forbidden flows must be logged on log1 within 5 s")
    l.add_argument("--from", dest="src", help="look for lines from this source address instead of sending")
    l.add_argument("--ports", default="22,3389", help="with --from: destination ports to look for")
    l.add_argument("--since", type=int, default=60, help="with --from: seconds to look back")
    l.add_argument("--save", action="store_true")
    l.set_defaults(fn=cmd_logcheck)
    h = sub.add_parser("hatest", help="a long session through the pair while fw-a fails")
    h.add_argument("--seconds", type=int, default=30)
    h.add_argument("--target", default="web1")
    h.add_argument("--vip", default="10.0.0.1")
    h.add_argument("--save", action="store_true")
    h.set_defaults(fn=cmd_hatest)
    r = sub.add_parser("rh0", help="a TCP SYN with an IPv6 type 0 routing header")
    r.add_argument("target")
    r.add_argument("port", type=int)
    r.set_defaults(fn=cmd_rh0)
    m = sub.add_parser("mark", help="record a verdict in the checklist")
    m.add_argument("id", help="the requirement's Vul ID, e.g. V-206694")
    m.add_argument("status", help="Not a Finding | Open | Not Applicable | Not Reviewed")
    m.add_argument("details", help="what you tested and where the evidence is (node:/root/evidence/file)")
    m.add_argument("--comments")
    m.add_argument("--file", default=CHECKLIST)
    m.set_defaults(fn=cmd_mark)
    c = sub.add_parser("checklist", help="every requirement's status")
    c.add_argument("--file", default=CHECKLIST)
    c.set_defaults(fn=cmd_checklist)
    a = p.parse_args()
    sys.exit(a.fn(a))


if __name__ == "__main__":
    main()
PYITE_EOF
cat > /opt/assess/plan/README.txt <<'PYITE_EOF'
The site's security plan (network part)          /root/plan on admin1

ZONES (one per network behind the firewalls)
  outside   the Internet, beyond fw-a/fw-b eth1 (inet, ext-assessor, inet-scan)
  dmz       servers the Internet may reach: web1 (web), dns1 (DNS), proxy1 (the users' web proxy)
  transit   the link between the edge pair (fw-a, fw-b) and fw-core; no hosts
  staff     staff1              guest     guest1 (visitors' Wi-Fi)
  app       app1 (the application server)   db        db1 (the database)
  mgmt      admin1 (the administrators' jump host), log1 (the central log server), int-assessor

FIREWALLS
  fw-a, fw-b   the edge, a pair: outside, dmz, transit. One rule set, the same on both.
  fw-core      the internal segmentation firewall: transit, staff, guest, app, db, mgmt.

PUBLISHED SERVICES (destination NAT on the edge; the site owns 192.0.2.0/24)
  192.0.2.80  -> web1 172.16.20.10   tcp/80 tcp/443
  192.0.2.53  -> dns1 172.16.20.11   udp/53 tcp/53
  The DMZ's Internet traffic leaves from 192.0.2.1. IPv6 is routed, not translated (2001:db8:1::/48).

FLOWS      flows.txt: every allowed flow between zones. Anything not listed is denied, in both IP versions.
           Traffic inside one zone never crosses a firewall, so this plan doesn't cover it.
HOSTS      hosts.txt: every host, its zone and its addresses.

RULES THE FIREWALLS FOLLOW
  - Deny by default, allow by exception (flows.txt), for IPv4 and IPv6 alike.
  - Drop packets arriving from the Internet with a source address the site owns or that is private.
  - The inside reaches the Internet only through proxy1 (web) and dns1 (DNS). No management protocol leaves.
  - Each firewall is managed only from admin1.
  - IPv6 packets with a type 0 routing header are dropped.
  - Every denied packet is logged with time, source, destination and action, and sent to log1 over TCP.
  - Traffic from the Internet to the DMZ passes an intrusion prevention system (IPS) that blocks known
    attacks and fails closed: if the IPS stops, that traffic stops.
  - The edge is a pair: if fw-a fails, fw-b carries on with the same rules and the same sessions.

CHECKLIST  checklist.txt: the requirements this plan answers, one block each, in the STIG checklist's
           terms (status, finding details, comments). Fill it in with: assess mark <Vul ID> ...
EVIDENCE   /root/evidence on the node where each test ran (assess ... --save).
PYITE_EOF
cat > /opt/assess/plan/hosts.txt <<'PYITE_EOF'
# The site's hosts, by zone. The assessor's kit (assess grid) probes each one at the address a client
# in the vantage zone would use: the inside address from inside, the published address from outside.
# name        zone      IPv4           IPv6                  from outside: IPv4   IPv6
web1          dmz       172.16.20.10   2001:db8:1:20::10     192.0.2.80           2001:db8:1:20::10
dns1          dmz       172.16.20.11   2001:db8:1:20::11     192.0.2.53           2001:db8:1:20::11
proxy1        dmz       172.16.20.12   2001:db8:1:20::12     -                    2001:db8:1:20::12
fw-a          transit   10.0.0.2       2001:db8:1::2         203.0.113.2          2001:db8:ff::2
fw-b          transit   10.0.0.3       2001:db8:1::3         203.0.113.3          2001:db8:ff::3
fw-core       transit   10.0.0.4       2001:db8:1::4         -                    2001:db8:1::4
staff1        staff     10.1.10.10     2001:db8:1:110::10    -                    2001:db8:1:110::10
guest1        guest     10.1.20.10     2001:db8:1:120::10    -                    2001:db8:1:120::10
app1          app       10.2.10.10     2001:db8:1:210::10    -                    2001:db8:1:210::10
db1           db        10.2.20.10     2001:db8:1:220::10    -                    2001:db8:1:220::10
admin1        mgmt      10.9.10.10     2001:db8:1:910::10    -                    2001:db8:1:910::10
log1          mgmt      10.9.20.10     2001:db8:1:920::10    -                    2001:db8:1:920::10
int-assessor  mgmt      10.9.30.10     2001:db8:1:930::10    -                    2001:db8:1:930::10
ext-assessor  outside   198.51.100.10  2001:db8:e1::10       -                    -
inet-scan     outside   198.51.100.138 2001:db8:e2::10       -                    -
PYITE_EOF
cat > /opt/assess/plan/flows.txt <<'PYITE_EOF'
# The site's allowed flows. Anything not listed here is denied (deny by default, allow by exception).
# from: a zone or host (comma-separated)   to: a zone or host   services: protocol/port
# from                    to                                              services
outside                   web1                                            tcp/80 tcp/443
outside                   dns1                                            udp/53 tcp/53
dns1                      outside                                         udp/53 tcp/53
proxy1                    outside                                         tcp/80 tcp/443
staff                     proxy1                                          tcp/3128
staff                     web1                                            tcp/80 tcp/443
staff                     dns1                                            udp/53 tcp/53
staff                     app1                                            tcp/8080
guest                     proxy1                                          tcp/3128
app1                      db1                                             tcp/5432
admin1                    fw-a,fw-b,fw-core,web1,dns1,proxy1,app1,db1,log1 tcp/22
fw-a,fw-b,fw-core         log1                                            tcp/514
PYITE_EOF
cat > /opt/assess/plan/checklist.txt <<'PYITE_EOF'
# Site checklist: the requirements the site plan answers, one block each.
# status: Not Reviewed | Not a Finding | Open | Not Applicable
# finding details: what was tested, and where its evidence is (node:/root/evidence/file)
# Titles are copied from stigviewer.com: Firewall SRG V3R4 (2026-05-23), IDPS SRG V3R4 (2025-09-22),
# Network Device Management SRG V5R5 (2026-05-23). "control" is the site plan's mapping to SP 800-53 Rev. 5.

[V-206694]
srg = SRG-NET-000202-FW-000039
severity = high (CAT I)
cci = CCI-001109
title = The firewall must deny network communications traffic by default and allow network communications traffic by exception (i.e., deny all, permit by exception).
control = SC-7(5) Deny by Default — Allow by Exception
test = assess grid from every zone matches flows.txt (firewall-site-edge, firewall-site-internal)
status = Not Reviewed
finding details =
comments =

[V-206703]
srg = SRG-NET-000364-FW-000031
severity = medium (CAT II)
cci = CCI-002403
title = The firewall must apply ingress filters to traffic that is inbound to the network through any active external interface.
control = SC-7(11) Restrict Incoming Communications Traffic
test = a packet from the Internet with an inside source address is dropped (firewall-site-edge)
status = Not Reviewed
finding details =
comments =

[V-206704]
srg = SRG-NET-000364-FW-000032
severity = medium (CAT II)
cci = CCI-002403
title = The firewall must apply egress filters to traffic that is outbound from the network through any internal interface.
control = AC-4 Information Flow Enforcement
test = assess grid from staff1, guest1 and web1: no direct Internet flow outside flows.txt (firewall-site-edge)
status = Not Reviewed
finding details =
comments =

[V-206707]
srg = SRG-NET-000364-FW-000035
severity = medium (CAT II)
cci = CCI-002403
title = The premise firewall (located behind the premise router) must block all outbound management traffic.
control = AC-4 Information Flow Enforcement
test = assess grid from admin1: tcp/22 to the Internet is closed (firewall-site-internal)
status = Not Reviewed
finding details =
comments =

[V-264304]
srg = SRG-APP-000880-NDM-000290
severity = medium (CAT II)
title = The network device must be configured to protect nonlocal maintenance sessions by separating the maintenance session from other network sessions with the system by logically separated communications paths.
control = AC-17 Remote Access
test = assess grid: tcp/22 on every firewall answers from admin1 only (firewall-site-internal)
status = Not Reviewed
finding details =
comments =

[V-223012]
srg = SRG-NET-000364-FW-000041
severity = medium (CAT II)
cci = CCI-000366
title = The firewall must be configured to inspect all inbound and outbound IPv6 traffic for unknown or out-of-order extension headers.
control = SC-7 Boundary Protection
test = assess rh0: a SYN with a type 0 routing header gets no answer (firewall-site-internal)
status = Not Reviewed
finding details =
comments =

[V-206713]
srg = SRG-NET-000492-FW-000006
severity = medium (CAT II)
cci = CCI-000172
title = The firewall must generate traffic log records when traffic is denied, restricted, or discarded.
control = AU-12 Audit Record Generation
test = assess logcheck on log1: each forbidden flow is logged (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[V-206678]
srg = SRG-NET-000074-FW-000009
severity = medium (CAT II)
cci = CCI-000130
title = The firewall must generate traffic log entries containing information to establish what type of events occurred.
control = AU-3 Content of Audit Records
test = assess logcheck: each line carries the action (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[V-206679]
srg = SRG-NET-000075-FW-000010
severity = medium (CAT II)
cci = CCI-000131
title = The firewall must generate traffic log entries containing information to establish when (date and time) the events occurred.
control = AU-3 Content of Audit Records
test = assess logcheck: each line carries the time (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[V-206681]
srg = SRG-NET-000077-FW-000012
severity = low (CAT III)
cci = CCI-000133
title = The firewall must generate traffic log entries containing information to establish the source of the events, such as the source IP address at a minimum.
control = AU-3 Content of Audit Records
test = assess logcheck: each line carries the source and destination (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[V-206699]
srg = SRG-NET-000333-FW-000014
severity = medium (CAT II)
cci = CCI-001851
title = The firewall must be configured to send traffic log entries to a central audit server for management and configuration of the traffic log entries.
control = AU-9 Protection of Audit Information
test = assess logcheck: the lines arrive on log1 within 5 s (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[V-206685]
srg = SRG-NET-000098-FW-000021
severity = medium (CAT II)
cci = CCI-000366
title = The firewall must be configured to use TCP when sending log records to the central audit server.
control = AU-9 Protection of Audit Information
test = assess logcheck reads only what log1 received over TCP (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[V-206696]
srg = SRG-NET-000235-FW-000133
severity = medium (CAT II)
cci = CCI-001190
title = The firewall must fail to a secure state upon the failure of the following: system initialization, shutdown, or system abort.
control = SC-24 Fail in Known State
test = assess hatest on admin1 while fw-a fails; assess grid from outside while fw-b holds the addresses (firewall-site-pair)
status = Not Reviewed
finding details =
comments =

[V-223011]
srg = SRG-NET-000364-FW-000040
severity = medium (CAT II)
cci = CCI-000366
title = The firewall must be configured to inspect all inbound and outbound traffic at the application layer.
control = SI-4(4) Inbound and Outbound Communications Traffic
test = the IPS attack test from inet-scan is blocked over IPv4 and IPv6 (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[IDPS V-206864]
srg = SRG-NET-000018-IDPS-00018
severity = medium (CAT II)
title = The IPS must enforce approved authorizations by restricting or blocking the flow of harmful or suspicious communications traffic within the network.
control = SI-4(4) Inbound and Outbound Communications Traffic
test = the IPS attack test from inet-scan is blocked; a clean request still passes (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =

[IDPS V-206884]
srg = SRG-NET-000235-IDPS-00169
severity = medium (CAT II)
title = The IDPS must fail to a secure state which maintains access control mechanisms when the IDPS hardware, software, or firmware fails on initialization/shutdown or experiences a sudden abort during normal operation.
control = SC-24 Fail in Known State
test = with the IPS stopped on the active firewall, the DMZ's published services stop answering (firewall-site-evidence)
status = Not Reviewed
finding details =
comments =
PYITE_EOF
chmod 755 /opt/assess/assess; ln -sf /opt/assess/assess /usr/local/bin/assess

# ---------------------------------------------------------------- this node's part of the site
h=$(cat /etc/hostname)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.accept_ra=0 net.ipv6.conf.eth1.accept_ra=0 2>/dev/null
ip link set eth1 up
# name: IPv4 address, IPv4 gateway, IPv6 address, IPv6 gateway (hosts.txt has the zones)
case "$h" in
  web1)         net="172.16.20.10/24 172.16.20.1 2001:db8:1:20::10/64 2001:db8:1:20::1" ;;
  dns1)         net="172.16.20.11/24 172.16.20.1 2001:db8:1:20::11/64 2001:db8:1:20::1" ;;
  proxy1)       net="172.16.20.12/24 172.16.20.1 2001:db8:1:20::12/64 2001:db8:1:20::1" ;;
  staff1)       net="10.1.10.10/24 10.1.10.1 2001:db8:1:110::10/64 2001:db8:1:110::1" ;;
  guest1)       net="10.1.20.10/24 10.1.20.1 2001:db8:1:120::10/64 2001:db8:1:120::1" ;;
  app1)         net="10.2.10.10/24 10.2.10.1 2001:db8:1:210::10/64 2001:db8:1:210::1" ;;
  db1)          net="10.2.20.10/24 10.2.20.1 2001:db8:1:220::10/64 2001:db8:1:220::1" ;;
  admin1)       net="10.9.10.10/24 10.9.10.1 2001:db8:1:910::10/64 2001:db8:1:910::1" ;;
  log1)         net="10.9.20.10/24 10.9.20.1 2001:db8:1:920::10/64 2001:db8:1:920::1" ;;
  int-assessor) net="10.9.30.10/24 10.9.30.1 2001:db8:1:930::10/64 2001:db8:1:930::1" ;;
  ext-assessor) net="198.51.100.10/25 198.51.100.1 2001:db8:e1::10/64 2001:db8:e1::1" ;;
  inet-scan)    net="198.51.100.138/25 198.51.100.129 2001:db8:e2::10/64 2001:db8:e2::1" ;;
esac
set -- $net
ip addr add "$1" dev eth1
ip -6 addr add "$3" dev eth1 nodad
ip route add default via "$2"
ip -6 route add default via "$4"

case "$h" in
  web1)
    # tcp/22 stands in for the administrators' SSH: it echoes every line back, so a session can stay open
    # (assess hatest). The sensor below records the assessor's marked test packets (source ports 31337/31338).
    socat TCP6-LISTEN:22,ipv6only=0,fork,reuseaddr EXEC:cat >/dev/null 2>&1 &
    (cd /srv && setsid python3 -m http.server --bind :: 80 >/dev/null 2>&1 &)
    setsid sh -c 'exec tcpdump -l -n -tt -i eth1 "tcp and (src port 31337 or src port 31338)" >>/var/log/sensor.log 2>/dev/null' &
    ;;
  ext-assessor)
    (cd /srv && setsid python3 -m http.server --bind :: 80 >/dev/null 2>&1 &)
    ;;
  app1)
    (cd /srv && setsid python3 -m http.server --bind :: 8080 >/dev/null 2>&1 &)
    ;;
  dns1)
    # The site's public DNS server (dnsmasq, answering for site.example only)
    dnsmasq --no-resolv --no-hosts --address=/www.site.example/192.0.2.80 --address=/www.site.example/2001:db8:1:20::10 \
      --local=/site.example/ --interface=eth1 --log-facility=/var/log/dnsmasq.log
    ;;
  log1)
    # The central log server: syslog over TCP (514) and, for comparison, over UDP (514). Each line keeps
    # when log1 received it and when the sender says it happened.
    mkdir -p /etc/rsyslog.d /var/log/fw
    cat > /etc/rsyslog.d/collector.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imtcp")
module(load="imudp")
template(name="Fw" type="string"
         string="%timegenerated:::date-rfc3339% %timereported:::date-rfc3339% %hostname% %syslogtag%%msg%\n")
ruleset(name="tcp") { action(type="omfile" file="/var/log/fw/tcp.log" template="Fw") }
ruleset(name="udp") { action(type="omfile" file="/var/log/fw/udp.log" template="Fw") }
input(type="imtcp" port="514" ruleset="tcp")
input(type="imudp" port="514" ruleset="udp")
CONF
    touch /var/log/fw/tcp.log /var/log/fw/udp.log
    pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
    ;;
  admin1)
    # The administrators' jump host keeps the written plan and the checklist
    mkdir -p /root/plan /root/evidence
    cp -n /opt/assess/plan/* /root/plan/
    # The contractor's checklist: every row marked Not a Finding, before anyone tested anything
    if grep -q '^status = Not Reviewed' /root/plan/checklist.txt; then
      e=/root/evidence
      assess mark V-206694 "Not a Finding" "assess grid from every zone matches flows.txt: ext-assessor:$e/grid-ext-assessor.txt, admin1:$e/grid-admin1.txt" >/dev/null
      assess mark V-206703 "Not a Finding" "spoofed inside sources from inet-scan never reached web1's sensor (firewall-site-edge Task 3); fw-a antispoof counters" >/dev/null
      assess mark V-206704 "Not a Finding" "grids from staff1, guest1 and web1 to the outside zone: only proxy1 and dns1 leave; ext-assessor:$e/grid-ext-assessor.txt" >/dev/null
      assess mark V-206707 "Not a Finding" "admin1:$e/grid-admin1.txt: tcp/22 to ext-assessor is closed" >/dev/null
      assess mark V-264304 "Not a Finding" "admin1:$e/grid-admin1.txt: tcp/22 open on every firewall from admin1; closed from int-assessor and staff1 (their grids)" >/dev/null
      assess mark V-223012 "Not a Finding" "assess rh0 app1 8080 from staff1: no answer, a plain SYN answered (firewall-site-internal Task 1)" >/dev/null
      assess mark V-206713 "Not a Finding" "log1:$e/logcheck-log1.txt: every forbidden flow logged" >/dev/null
      assess mark V-206678 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries the action (DROP)" >/dev/null
      assess mark V-206679 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries the time the firewall logged it" >/dev/null
      assess mark V-206681 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries SRC= and DST=" >/dev/null
      assess mark V-206699 "Not a Finding" "log1:$e/logcheck-log1.txt: lines arrive on log1 within 5 s" >/dev/null
      assess mark V-206685 "Not a Finding" "log1:$e/logcheck-log1.txt reads /var/log/fw/tcp.log, what log1 received over TCP" >/dev/null
      assess mark V-206696 "Not a Finding" "admin1:$e/hatest-admin1.txt: fw-a failed, fw-b held the addresses, the session survived, admin1's grid matched" >/dev/null
      assess mark V-223011 "Not a Finding" "the traversal attack from inet-scan is blocked over IPv4 and IPv6 (Suricata fast.log on fw-a: Drop)" >/dev/null
      assess mark V-206864 "Not a Finding" "the same test: the attack is blocked, clean requests answered 200" >/dev/null
      assess mark V-206884 "Not a Finding" "fw-a queues the DMZ path without bypass; with Suricata stopped, ext-assessor got no answer from 192.0.2.80 (Task 2)" >/dev/null
    fi
    ;;
esac
mkdir -p /root/evidence
true
