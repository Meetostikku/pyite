# flowscan: a scan detector over the stored flow records. Columns of flows.csv (pmacct's CSV order):
# 1 SRC_IP, 2 DST_IP, 3 SRC_PORT, 4 DST_PORT, 5 TCP_FLAGS, 6 PROTOCOL, 7-8 TIMESTAMP_START/END, 9 PACKETS, 10 BYTES
cat > /usr/local/bin/flowscan <<'SH'
#!/bin/sh
# flowscan: each source that reached at least MIN (default 10) ports on one destination,
# counting only TCP flows of 3 packets or fewer, from nfacctd's flow records
awk -F, -v min="${1:-10}" '
  $1 ~ /^[0-9]/ && $6 == "tcp" && $9 <= 3 {
    pair = $1 " -> " $2
    if (!seen[pair, $4]++) ports[pair]++
  }
  END { for (p in ports) if (ports[p] >= min) print p ": " ports[p] " ports" }
' /var/log/flows/flows.csv
SH
chmod +x /usr/local/bin/flowscan
