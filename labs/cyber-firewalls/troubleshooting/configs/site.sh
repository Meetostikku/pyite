# Every host of the site (servers, clients and the partner) starts from this one file: the assessor's kit
# and the written plan first, then each node's own addresses and services below.
mkdir -p /opt/assess/plan
cat > /opt/assess/assess <<'PYITE_EOF'
#!/usr/bin/env python3
# assess: the PYITE site assessor's kit (Apache-2.0). Tests the site's written plan from where it runs,
# never by reading a firewall's files.
#   assess grid [--to ZONES] [-4|-6] [--save]   every planned and unplanned flow from this node, against the plan
#   assess hatest [--seconds N] [--save]         a long session through the firewall pair while you fail fw-a
#   assess rh0 TARGET PORT                       one TCP SYN with an IPv6 type 0 routing header: answered or dropped
# Copied from the firewall-site series (configs/site.sh there), with the log and checklist commands left out.
# The plan it reads: /opt/assess/plan/hosts.txt and flows.txt (a copy of admin1's /root/plan).
# Copyright 2026 the PYITE authors. Licensed under the Apache License, Version 2.0.
import argparse, concurrent.futures as cf, datetime, os, random, re, socket, struct, sys, threading, time

PLAN = "/opt/assess/plan"
EVIDENCE = "/root/evidence"
OUTSIDE_TARGET = "ext1"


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
    a = p.parse_args()
    sys.exit(a.fn(a))


if __name__ == "__main__":
    main()
PYITE_EOF
cat > /opt/assess/plan/README.txt <<'PYITE_EOF'
The site's security plan (network part)          /root/plan on admin1

ZONES (one per network behind the firewalls)
  outside   the Internet, beyond fw-a/fw-b eth1 (inet, ext1)
  dmz       servers the Internet may reach: web1 (the public web site)
  transit   the link between the edge pair (fw-a, fw-b) and fw-core; no hosts
  staff     staff1             app       app1 (the application server, its API on tcp/8080)
  db        db1 (the database) files     ftp1 (the file server, FTP)
  mgmt      admin1 (the administrators' jump host)
  partner   partner1, on the partner company's network (192.168.50.0/24, 2001:db8:50::/64), linked to fw-core

FIREWALLS
  fw-a, fw-b   the edge, a pair: outside, dmz, transit. One rule set, the same on both.
  fw-core      the internal segmentation firewall: transit, staff, partner, app, db, files, mgmt.

PUBLISHED SERVICES (destination NAT on the edge)
  192.0.2.80  -> web1 172.16.20.10   tcp/80 tcp/443
  IPv6 is routed, not translated (2001:db8:1::/48).

FLOWS      flows.txt: every allowed flow between zones. Anything not listed is denied, in both IP versions.
HOSTS      hosts.txt: every host, its zone and its addresses.

RULES THE FIREWALLS FOLLOW
  - Deny by default, allow by exception (flows.txt), for IPv4 and IPv6 alike.
  - The partner reaches app1's interface (tcp/8080) and nothing else (change CHG-2207).
  - FTP data connections are allowed by the FTP connection-tracking helper, for ftp1 only; no port range
    is opened for them (review finding F-07, closed on Wednesday).
  - Each firewall is managed only from admin1.
  - The edge is a pair: if fw-a fails, fw-b carries on with the same rules and the same sessions.
  - Traffic between the Internet and the DMZ passes an intrusion prevention system (IPS), Suricata, inline
    on fw-a and fw-b. Fail mode per zone:
      dmz   fail OPEN: if the IPS stops, the web site stays up, uninspected, until it is back. The site's
            owner chose availability for the public web site (risk accepted, RA-12).
PYITE_EOF
cat > /opt/assess/plan/hosts.txt <<'PYITE_EOF'
# The site's hosts, by zone. The assessor's kit (assess grid) probes each one at the address a client
# in the vantage zone would use: the inside address from inside, the published address from outside.
# name        zone      IPv4           IPv6                  from outside: IPv4   IPv6
web1          dmz       172.16.20.10   2001:db8:1:20::10     192.0.2.80           2001:db8:1:20::10
fw-a          transit   10.0.0.2       2001:db8:1::2         203.0.113.2          2001:db8:ff::2
fw-b          transit   10.0.0.3       2001:db8:1::3         203.0.113.3          2001:db8:ff::3
fw-core       transit   10.0.0.4       2001:db8:1::4         -                    2001:db8:1::4
staff1        staff     10.1.10.10     2001:db8:1:110::10    -                    2001:db8:1:110::10
app1          app       10.2.10.10     2001:db8:1:210::10    -                    2001:db8:1:210::10
db1           db        10.2.20.10     2001:db8:1:220::10    -                    2001:db8:1:220::10
ftp1          files     10.2.30.10     -                     -                    -
admin1        mgmt      10.9.10.10     2001:db8:1:910::10    -                    2001:db8:1:910::10
partner1      partner   192.168.50.10  2001:db8:50::10       -                    -
ext1          outside   198.51.100.10  2001:db8:e1::10       -                    -
PYITE_EOF
cat > /opt/assess/plan/flows.txt <<'PYITE_EOF'
# The site's allowed flows. Anything not listed here is denied (deny by default, allow by exception).
# from: a zone or host (comma-separated)   to: a zone or host   services: protocol/port
# from                    to                                              services
outside                   web1                                            tcp/80 tcp/443
staff                     web1                                            tcp/80 tcp/443
staff                     app1                                            tcp/8080
staff                     ftp1                                            tcp/21
partner                   app1                                            tcp/8080
app1                      db1                                             tcp/5432
admin1                    fw-a,fw-b,fw-core,web1,app1,db1,ftp1            tcp/22
PYITE_EOF
chmod 755 /opt/assess/assess; ln -sf /opt/assess/assess /usr/local/bin/assess

# ---------------------------------------------------------------- this node's part of the site
h=$(cat /etc/hostname)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.accept_ra=0 net.ipv6.conf.eth1.accept_ra=0 2>/dev/null
ip link set eth1 up
# name: IPv4 address, IPv4 gateway, IPv6 address, IPv6 gateway (hosts.txt has the zones)
case "$h" in
  web1)     net="172.16.20.10/24 172.16.20.1 2001:db8:1:20::10/64 2001:db8:1:20::1" ;;
  staff1)   net="10.1.10.10/24 10.1.10.1 2001:db8:1:110::10/64 2001:db8:1:110::1" ;;
  app1)     net="10.2.10.10/24 10.2.10.1 2001:db8:1:210::10/64 2001:db8:1:210::1" ;;
  db1)      net="10.2.20.10/24 10.2.20.1 2001:db8:1:220::10/64 2001:db8:1:220::1" ;;
  ftp1)     net="10.2.30.10/24 10.2.30.1 - -" ;;
  admin1)   net="10.9.10.10/24 10.9.10.1 2001:db8:1:910::10/64 2001:db8:1:910::1" ;;
  partner1) net="192.168.50.10/24 192.168.50.1 2001:db8:50::10/64 2001:db8:50::1" ;;
  ext1)     net="198.51.100.10/25 198.51.100.1 2001:db8:e1::10/64 2001:db8:e1::1" ;;
esac
set -- $net
ip addr add "$1" dev eth1
ip route add default via "$2"
if [ "$3" = - ]; then      # ftp1 is an IPv4-only server
  sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
else
  ip -6 addr add "$3" dev eth1 nodad
  ip -6 route add default via "$4"
fi

case "$h" in
  web1)
    # tcp/22 stands in for the administrators' SSH: it echoes every line back, so a session can stay open
    # (assess hatest). /srv/files/ holds the large file staff download.
    socat TCP6-LISTEN:22,ipv6only=0,fork,reuseaddr EXEC:cat >/dev/null 2>&1 &
    mkdir -p /srv/files
    echo "<h1>site.example</h1>" > /srv/index.html
    [ -f /srv/files/release.iso ] || head -c 2000000 /dev/urandom > /srv/files/release.iso
    (cd /srv && setsid python3 -m http.server --bind :: 80 >/dev/null 2>&1 &)
    ;;
  app1)
    mkdir -p /srv/api; echo '{"service": "orders API", "status": "ok"}' > /srv/api/status
    (cd /srv && setsid python3 -m http.server --bind :: 8080 >/dev/null 2>&1 &)
    ;;
  ftp1)
    # The file server: FTP over IPv4 only (vsftpd, anonymous, read-only, passive data ports 30000-30009)
    mkdir -p /srv/ftp/pub /var/empty
    echo "price list 2026-12, for staff" > /srv/ftp/pub/prices.txt
    cat > /etc/vsftpd/vsftpd.conf <<'FTP'
listen=YES
anonymous_enable=YES
anon_root=/srv/ftp
local_enable=NO
write_enable=NO
secure_chroot_dir=/var/empty
seccomp_sandbox=NO
pasv_enable=YES
pasv_min_port=30000
pasv_max_port=30009
connect_from_port_20=YES
FTP
    pgrep -x vsftpd >/dev/null || (setsid vsftpd /etc/vsftpd/vsftpd.conf >/dev/null 2>&1 &)
    ;;
  staff1)
    # The staff's long download: release.iso from web1 again and again, slowly (about 40 s each),
    # one line per download in /var/log/download.log
    cat > /usr/local/bin/long-download <<'SH'
#!/bin/sh
# long-download: fetch web1's release.iso at 50 kB/s, over and over; one line in /var/log/download.log each
while :; do
  r=$(curl -s -o /dev/null --limit-rate 50k -m 120 -w '%{http_code} %{size_download} %{time_total}' \
      http://172.16.20.10/files/release.iso)
  echo "$(date '+%F %T') download: http, bytes, seconds = $r" >> /var/log/download.log
  sleep 2
done
SH
    chmod 755 /usr/local/bin/long-download
    pgrep -f long-download >/dev/null || (setsid long-download >/dev/null 2>&1 &)
    ;;
  admin1)
    mkdir -p /root/plan /root/evidence
    cp -n /opt/assess/plan/* /root/plan/
    ;;
esac
mkdir -p /root/evidence
true
