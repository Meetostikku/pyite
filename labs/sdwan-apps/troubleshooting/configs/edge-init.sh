# An SD-WAN edge of the apps-steer series: two WireGuard tunnels between br1 and hq (wgm over the private
# WAN, wgi over the Internet), and on br1 the branch's resolver (dnsmasq) and the small helpers the labs
# use, installed but not started. The keys are fixed test values for this lab only.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1
# loose reverse-path filtering: broken-out replies arrive on eth3 while the default route points at the tunnels
for i in all default eth1 eth2 eth3 eth5; do sysctl -qw net.ipv4.conf.$i.rp_filter=2 2>/dev/null; done
mkdir -p /etc/wireguard && chmod 700 /etc/wireguard
case "$(hostname)" in
  br1) key=2NQVulsiITSNmKzMJz6OxKbfansStg64H3FURKdAPnQ= ; peer=k+rOvr1hMykmRyxTv61eXl54TcKmZB3uBEms516+ERA=
       me_m=10.201.0.3 me_i=10.202.0.3 far_m=172.16.0.2 far_i=198.51.100.2 ;;
  hq)  key=8Fu+YANaugngwrCdYEyaxZ+I+YJXdM6oSDFBh7QOwng= ; peer=fIuPqqVqKr+JRFY7pK4KJa84wZjdfuaeRh9LkS2K8CI=
       me_m=10.201.0.2 me_i=10.202.0.2 far_m=172.16.1.2 far_i=203.0.113.2 ;;
esac
(umask 077; echo "$key" > /etc/wireguard/private.key)
if ! ip link show wgm >/dev/null 2>&1; then
  ip link add wgm type wireguard
  wg set wgm listen-port 51821 private-key /etc/wireguard/private.key \
     peer "$peer" endpoint "$far_m:51821" allowed-ips 0.0.0.0/0 persistent-keepalive 10
  ip addr add "$me_m/31" dev wgm
  ip link set wgm up
fi
if ! ip link show wgi >/dev/null 2>&1; then
  ip link add wgi type wireguard
  wg set wgi listen-port 51822 private-key /etc/wireguard/private.key \
     peer "$peer" endpoint "$far_i:51822" allowed-ips 0.0.0.0/0 persistent-keepalive 10
  ip addr add "$me_i/31" dev wgi
  ip link set wgi up
fi

if [ "$(hostname)" = hq ]; then
  # head office is the company's way out to the Internet: everything from the company's addresses leaves
  # eth3 with hq's public address (source NAT)
  nft -f - <<'NFT'
table ip hqnat
delete table ip hqnat
table ip hqnat {
  chain post {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" ip saddr 10.0.0.0/8 masquerade
  }
}
NFT
  exit 0
fi

# ---- br1 only from here on ----
# The branch's resolver: dnsmasq answers the LAN on 10.1.0.1 and asks the lab's DNS server, logging every
# query and answer (the dns-sets helper reads that log).
cat > /etc/dnsmasq-br1.conf <<'CONF'
no-resolv
no-hosts
server=192.0.2.53
listen-address=10.1.0.1
bind-dynamic
log-queries
log-facility=/var/log/dnsmasq.log
CONF
pgrep -x dnsmasq >/dev/null || dnsmasq --conf-file=/etc/dnsmasq-br1.conf

cat > /usr/local/bin/dns-sets <<'SCRIPT'
#!/usr/bin/env python3
"""dns-sets: put the addresses dnsmasq resolves for some names into nftables sets.

dnsmasq can do this itself with its --nftset option, but this image's dnsmasq is built without it
(`dnsmasq --version` lists no-nftset). This script does the same job from dnsmasq's query log. It reads
/etc/dns-sets.conf, one line per group of names, written like dnsmasq's own option:

    nftset=/video.example/payroll.example/4#inet#steer#saas_v4

and, as dnsmasq does, adds an address when an answer comes from the upstream server ("reply" in the log),
never when dnsmasq answers from its cache ("cached"). A name matches its domain and every name under it.
The set must already exist; how long an address stays is the set's own timeout.

  dns-sets start | stop | status
"""
import os, re, signal, subprocess, sys, time
CONF, DLOG, LOG, PID = "/etc/dns-sets.conf", "/var/log/dnsmasq.log", "/var/log/dns-sets.log", "/run/dns-sets.pid"
REPLY = re.compile(r"dnsmasq\[\d+\]: reply (\S+) is (\d+\.\d+\.\d+\.\d+)$")
LINE = re.compile(r"^nftset=/(.+)/4#(\w+)#(\w+)#(\w+)\s*$")


def rules():
    out = []
    try:
        for line in open(CONF):
            m = LINE.match(line.strip())
            if m:
                out.append(([d.lower() for d in m.group(1).split("/") if d], m.group(2), m.group(3), m.group(4)))
    except FileNotFoundError:
        pass
    return out


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def run():
    f = open(DLOG, "a+")
    f.seek(0, 2)                                   # only answers from now on
    log("started")
    while True:
        line = f.readline()
        if not line:
            time.sleep(0.2)
            continue
        m = REPLY.search(line.strip())
        if not m:
            continue
        name, addr = m.group(1).lower().rstrip("."), m.group(2)
        for domains, family, table, setname in rules():
            if any(name == d or name.endswith("." + d) for d in domains):
                r = subprocess.run(["nft", "add", "element", family, table, setname, "{", addr, "}"],
                                   capture_output=True, text=True)
                log(f"nftset add 4 {family} {table} {setname} {addr} {name}" + (f" FAILED: {r.stderr.strip()}" if r.returncode else ""))


def pid():
    try:
        p = int(open(PID).read())
        os.kill(p, 0)
        return p
    except (OSError, ValueError):
        return None


cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
if cmd == "start":
    if pid():
        print("dns-sets is already running")
        sys.exit(0)
    if os.fork() == 0:
        os.setsid()
        open(PID, "w").write(str(os.getpid()))
        sys.stdout = sys.stderr = open(os.devnull, "w")
        run()
    time.sleep(0.3)
    print("dns-sets started; log: " + LOG)
elif cmd == "stop":
    p = pid()
    if p:
        os.kill(p, signal.SIGTERM)
    print("dns-sets stopped")
elif cmd == "_run":
    run()
else:
    print("running" if pid() else "not running")
    for domains, family, table, setname in rules():
        print(f"  {', '.join(domains)} -> {family} {table} {setname}")
    if os.path.exists(LOG):
        print("last entries:")
        print("".join(open(LOG).readlines()[-8:]), end="")
SCRIPT

cat > /usr/local/bin/sni-sets <<'SCRIPT'
#!/usr/bin/env python3
"""sni-sets: let the classifier (ids) add server addresses to nftables sets on this edge.

Listens on UDP 10.1.9.1 port 7300 for lines "add <set> <IPv4 address>". It takes them from 10.1.9.2 (ids)
only, and only for the sets named in /etc/sni-sets.conf (one set name per line), all in table inet steer.

  sni-sets start | stop | status
"""
import ipaddress, os, signal, socket, subprocess, sys, time
CONF, LOG, PID, PEER = "/etc/sni-sets.conf", "/var/log/sni-sets.log", "/run/sni-sets.pid", "10.1.9.2"


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def allowed():
    try:
        return {l.strip() for l in open(CONF) if l.strip() and not l.startswith("#")}
    except FileNotFoundError:
        return set()


def run():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("10.1.9.1", 7300))
    log("listening on 10.1.9.1 port 7300")
    while True:
        data, (src, _) = s.recvfrom(512)
        words = data.decode(errors="replace").split()
        if src != PEER:
            log(f"refused: from {src}, not {PEER}")
            continue
        try:
            assert len(words) == 3 and words[0] == "add" and words[1] in allowed()
            addr = str(ipaddress.IPv4Address(words[2]))
        except (AssertionError, ValueError):
            log(f"refused: {' '.join(words)[:80]!r}")
            continue
        r = subprocess.run(["nft", "add", "element", "inet", "steer", words[1], "{", addr, "}"], capture_output=True, text=True)
        log(f"add {words[1]} {addr}" + (f" FAILED: {r.stderr.strip()}" if r.returncode else ""))


def pid():
    try:
        p = int(open(PID).read())
        os.kill(p, 0)
        return p
    except (OSError, ValueError):
        return None


cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
if cmd == "start":
    if pid():
        print("sni-sets is already running")
        sys.exit(0)
    if os.fork() == 0:
        os.setsid()
        open(PID, "w").write(str(os.getpid()))
        sys.stdout = sys.stderr = open(os.devnull, "w")
        run()
    time.sleep(0.3)
    print("sni-sets started; log: " + LOG)
elif cmd == "stop":
    p = pid()
    if p:
        os.kill(p, signal.SIGTERM)
    print("sni-sets stopped")
else:
    print("running" if pid() else "not running", "· sets it may fill:", " ".join(sorted(allowed())) or "none")
    if os.path.exists(LOG):
        print("".join(open(LOG).readlines()[-8:]), end="")
SCRIPT

cat > /usr/local/bin/saas-pick <<'SCRIPT'
#!/usr/bin/env python3
"""saas-pick: choose, per SaaS name, which exit its traffic uses, from measurements over each exit.

Every 2 seconds, for each app in /etc/saas-pick.conf, it looks the name up (dnsmasq on 10.1.0.1), opens a
TCP connection to each address over each exit and times the handshake. A probe leaves by an exit because
its socket carries that exit's mark (ip rule fwmark sends it to the exit's table). It keeps the last 5
probes per app and exit, and picks the first exit in the app's list whose average is within the app's
limit with at most 1 of 5 lost; if none is, it keeps the first. The pick becomes a route for each of the
app's addresses in table 200, the SaaS class's table: "-" means no route of its own, so table 200's
default (the local breakout) applies.

    exit direct 0x31 -          # exit <name> <probe mark> <route in table 200, or ->
    exit hq     0x32 dev wgm
    app video.example 443 20 direct hq   # app <name> <port> <max ms> <exits, preferred first>

  saas-pick start | stop | status       (status: /run/saas-pick/status, changes: /var/log/saas-pick.log)
"""
import os, re, signal, socket, subprocess, sys, time
CONF, STATE, LOG, PID = "/etc/saas-pick.conf", "/run/saas-pick", "/var/log/saas-pick.log", "/run/saas-pick.pid"
WINDOW, SO_MARK = 5, 36


def conf():
    exits, apps = {}, []
    for line in open(CONF):
        w = line.split("#")[0].split()
        if len(w) >= 4 and w[0] == "exit":
            exits[w[1]] = (int(w[2], 0), w[3:])
        elif len(w) >= 5 and w[0] == "app":
            apps.append((w[1], int(w[2]), float(w[3]), w[4:]))
    return exits, apps


def lookup(name):
    out = subprocess.run(["nslookup", name, "10.1.0.1"], capture_output=True, text=True, timeout=5).stdout
    tail = out.split("Name:", 1)[1] if "Name:" in out else ""
    return sorted(set(re.findall(r"Address:\s*(\d+\.\d+\.\d+\.\d+)", tail)))


def probe(addr, port, mark):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, SO_MARK, mark)
    s.settimeout(1.0)
    t = time.monotonic()
    try:
        s.connect((addr, port))
        return round((time.monotonic() - t) * 1000, 1)
    except OSError:
        return None
    finally:
        s.close()


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def run():
    os.makedirs(STATE, exist_ok=True)
    hist, chosen = {}, {}
    log("started")
    while True:
        exits, apps = conf()
        lines = [time.strftime("%H:%M:%S")]
        for name, port, limit, order in apps:
            try:
                addrs = lookup(name)
            except Exception:
                addrs = []
            if not addrs:
                lines.append(f"{name}: no address")
                continue
            avg = {}
            for ex in order:
                if ex not in exits:
                    continue
                h = hist.setdefault((name, ex), [])
                h.append(probe(addrs[0], port, exits[ex][0]))
                del h[:-WINDOW]
                ok = [x for x in h if x is not None]
                avg[ex] = (sum(ok) / len(ok) if ok else None, len(h) - len(ok))
            good = [ex for ex in order if ex in avg and avg[ex][0] is not None and avg[ex][0] <= limit and avg[ex][1] <= 1]
            pick = good[0] if good else order[0]
            if chosen.get(name) != pick:
                why = ", ".join(f"{ex} {a:.1f} ms" if a is not None else f"{ex} lost" for ex, (a, _) in avg.items())
                log(f"{name}: {chosen.get(name, '(none)')} -> {pick} ({why}; limit {limit:g} ms)")
                chosen[name] = pick
            for a in addrs:
                route = exits[pick][1]
                if route == ["-"]:
                    subprocess.run(["ip", "route", "del", a + "/32", "table", "200"], capture_output=True)
                else:
                    subprocess.run(["ip", "route", "replace", a + "/32", *route, "table", "200"], capture_output=True)
            meas = ", ".join(f"{ex} {a:.1f} ms" if a is not None else f"{ex} lost" for ex, (a, l) in avg.items())
            lines.append(f"{name} {' '.join(addrs)} (limit {limit:g} ms): {meas} -> {pick}")
        with open(STATE + "/status.tmp", "w") as f:
            f.write("\n".join(lines) + "\n")
        os.replace(STATE + "/status.tmp", STATE + "/status")
        time.sleep(2)


def pid():
    try:
        p = int(open(PID).read())
        os.kill(p, 0)
        return p
    except (OSError, ValueError):
        return None


cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
if cmd == "start":
    if pid():
        print("saas-pick is already running")
        sys.exit(0)
    if os.fork() == 0:
        os.setsid()
        open(PID, "w").write(str(os.getpid()))
        sys.stdout = sys.stderr = open(os.devnull, "w")
        run()
    time.sleep(0.3)
    print("saas-pick started")
elif cmd == "stop":
    p = pid()
    if p:
        os.kill(p, signal.SIGTERM)
    print("saas-pick stopped")
else:
    print("running" if pid() else "not running")
    for f in (STATE + "/status",):
        if os.path.exists(f):
            print(open(f).read(), end="")
    if os.path.exists(LOG):
        print("changes:")
        print("".join(open(LOG).readlines()[-6:]), end="")
SCRIPT
chmod 755 /usr/local/bin/dns-sets /usr/local/bin/sni-sets /usr/local/bin/saas-pick

# ---- br1 in service: everything the apps-steer series built, as it runs after a month ----
# routes via the broadband need its address, which FRR sets from start.conf: wait for it (at most 60 s)
for i in $(seq 1 120); do ip -4 addr show dev eth3 | grep -q 203.0.113.2 && break; sleep 0.5; done
# classes: voice 0x10 (table 100, wgm), SaaS 0x20 (table 200, breakout); EF trusted only from eth5
nft -f - <<'NFT'
table inet steer
delete table inet steer
table inet steer {
  set saas_v4 { type ipv4_addr; flags timeout; timeout 10m; }
  set sni_v4 { type ipv4_addr; flags timeout; timeout 10m; }
  chain trust {
    type filter hook prerouting priority mangle - 10; policy accept;
    iifname "eth1" ip dscp ef ip dscp set cs0 counter
  }
  chain classify {
    type filter hook prerouting priority mangle; policy accept;
    iifname { "eth1", "eth5" } ip dscp ef ct mark set 0x10 counter
    iifname "eth1" ct state new ip daddr @saas_v4 ct mark set 0x20 counter
    iifname "eth1" ct state new ip daddr @sni_v4 ct mark set 0x20 counter
  }
  chain restore {
    type filter hook prerouting priority mangle + 10; policy accept;
    iifname { "eth1", "eth5" } meta mark set ct mark
  }
}
table ip breakout
delete table ip breakout
table ip breakout {
  chain post {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" ip daddr { 192.0.2.10, 192.0.2.26 } ip saddr 10.1.0.0/16 counter masquerade
  }
}
table inet edge
delete table inet edge
table inet edge {
  chain in {
    type filter hook input priority filter; policy accept;
    iifname "eth3" ct state established,related accept
    iifname "eth3" ip saddr 198.51.100.2 udp dport 51822 accept
    iifname "eth3" counter drop
  }
  chain through {
    type filter hook forward priority filter; policy accept;
    iifname "eth3" ct state established,related accept
    iifname "eth3" counter drop
  }
}
NFT
ip route replace default dev wgm table 100
ip route replace default via 203.0.113.1 dev eth3 table 200
ip route replace default via 203.0.113.1 dev eth3 table 201
ip route replace default dev wgm table 202
for r in "0x10 100 100" "0x20 200 200" "0x31 201 301" "0x32 202 302"; do
  set -- $r
  ip rule show | grep -q "fwmark $1 lookup $2" || ip rule add fwmark "$1" table "$2" priority "$3"
done
# the classifier's copy of the staff LAN
tc qdisc add dev eth1 clsact 2>/dev/null
tc filter show dev eth1 ingress | grep -q mirred || tc filter add dev eth1 ingress matchall action mirred egress mirror dev eth4
tc filter show dev eth1 egress | grep -q mirred || tc filter add dev eth1 egress matchall action mirred egress mirror dev eth4
# the resolver keeps answers 60 s at most; the sets are filled from it and from ids
grep -q '^max-cache-ttl=60' /etc/dnsmasq-br1.conf || echo 'max-cache-ttl=60' >> /etc/dnsmasq-br1.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq-br1.conf
echo 'nftset=/example/4#inet#steer#saas_v4' > /etc/dns-sets.conf
echo sni_v4 > /etc/sni-sets.conf
cat > /etc/saas-pick.conf <<'CONF'
# exit <name> <probe mark> <route in table 200, or - for the table's default (breakout)>
exit direct 0x31 -
exit hq     0x32 dev wgm
# app <name> <port> <max ms> <exits, preferred first>
app video.example   443 20  hq direct
app payroll.example 443 200 direct hq
CONF
dns-sets start >/dev/null
sni-sets start >/dev/null
saas-pick start >/dev/null
true
