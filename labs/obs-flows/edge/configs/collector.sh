# collector: the flow collector, 192.168.50.10 on core's LAN. nfcapd (nfdump 1.7.10) receives NetFlow and IPFIX
# and writes them to files that nfdump reads; it isn't started until the export step's Task 1. pmacct's
# nfacctd (1.7.8, in pyite/host) is the analysis step's second collector, with BGP from core.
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
true
