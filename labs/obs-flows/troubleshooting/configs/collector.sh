# collector: the flow collector, 192.168.50.10 on core's LAN, as the flow-edge series left it. nfcapd (nfdump
# 1.7.3) receives IPFIX on UDP 4739, writes files for nfdump and repeats every datagram to nfacctd (pmacct 1.7.8)
# on UDP 2100, which adds AS numbers from core's BGP routes and writes /var/lib/pmacct/talkers.csv.
ip addr add 192.168.50.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 10.0.0.0/8 via 192.168.50.1
ip route replace 192.168.0.0/16 via 192.168.50.1
ip route replace 203.0.113.0/24 via 192.168.50.1
ip route replace 198.51.100.0/24 via 192.168.50.1
mkdir -p /var/lib/flows
# flowtop: adds up nfacctd's CSV records by any of their columns, for the analysis step
mkdir -p /var/lib/pmacct /etc/pmacct
cat > /usr/local/bin/flowtop <<'PY'
#!/usr/bin/env python3
"""flowtop KEY[,KEY...] [FIELD=VALUE ...] [--skip N] [--file F]: add up nfacctd's records by one or more of
its columns and print the biggest first. KEY and FIELD are the column names of nfacctd's CSV file, in any
case (peer_dst_as, dst_as, src_ip, dst_net, dst_port, ...). FIELD=VALUE keeps only the rows that match.
--skip N leaves out the file's first N records (a Runs-tab run counts only its own). The file is
/var/lib/pmacct/talkers.csv unless --file says otherwise."""
import csv, sys

args, skip, path = [], 0, "/var/lib/pmacct/talkers.csv"
argv = sys.argv[1:]
while argv:
    a = argv.pop(0)
    if a == "--skip":
        skip = int(argv.pop(0))
    elif a == "--file":
        path = argv.pop(0)
    else:
        args.append(a)
if not args:
    sys.exit(__doc__)
keys = [k.upper() for k in args[0].split(",")]
want = dict((k.upper(), v) for k, _, v in (a.partition("=") for a in args[1:]))
sums = {}
with open(path, newline="") as f:
    rows = csv.reader(f)
    head, n = None, 0
    for row in rows:
        if "BYTES" in row:
            head = row   # the header line; nfacctd writes it again each time it starts
            continue
        if head is None or len(row) != len(head):
            continue
        n += 1
        if n <= skip:
            continue
        r = dict(zip(head, row))
        if any(r.get(k) != v for k, v in want.items()):
            continue
        key = tuple(r.get(k, "?") for k in keys)
        p, b = sums.get(key, (0, 0))
        sums[key] = (p + int(r["PACKETS"]), b + int(r["BYTES"]))
w = [max([len(k)] + [len(x[i]) for x in sums]) for i, k in enumerate(keys)]
print("  ".join(k.ljust(w[i]) for i, k in enumerate(keys)), f"{'PACKETS':>10} {'BYTES':>12}")
for key, (p, b) in sorted(sums.items(), key=lambda kv: -kv[1][1]):
    print("  ".join(x.ljust(w[i]) for i, x in enumerate(key)), f"{p:>10} {b:>12}")
PY
chmod +x /usr/local/bin/flowtop
cat > /etc/pmacct/nfacctd.conf <<'CONF'
daemonize: true
pidfile: /run/nfacctd.pid
logfile: /var/log/nfacctd.log
nfacctd_ip: 192.168.50.10
nfacctd_port: 2100
nfacctd_as: bgp
nfacctd_net: bgp
bgp_daemon: true
bgp_daemon_ip: 192.168.50.10
bgp_daemon_as: 65000
bgp_daemon_max_peers: 2
bgp_agent_map: /etc/pmacct/agent.map
plugins: print[talkers]
aggregate[talkers]: peer_src_ip, src_host, dst_host, dst_net, dst_mask, src_as, dst_as, peer_dst_as, as_path, proto, dst_port
print_refresh_time[talkers]: 10
print_output[talkers]: csv
print_output_file[talkers]: /var/lib/pmacct/talkers.csv
print_output_file_append[talkers]: true
CONF
echo 'bgp_ip=10.255.0.2 ip=10.0.0.0' > /etc/pmacct/agent.map
pgrep -x nfacctd >/dev/null || nfacctd -f /etc/pmacct/nfacctd.conf
# nfcapd comes up a minute after the collector, once its disk is checked. -4: nfdump 1.7.10 listens dual-stack
# otherwise, and -A copies only IPv4 source addresses (#2802)
pgrep -x nfcapd >/dev/null || setsid sh -c 'sleep 60
  nfcapd -D -w /var/lib/flows -p 4739 -t 10 -P /run/nfcapd.pid -R 192.168.50.10/2100 -A -4' >/dev/null 2>&1 < /dev/null &
true
