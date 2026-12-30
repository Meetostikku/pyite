# Task 2: nfcapd again, now also repeating every datagram to nfacctd on UDP 2100, with edge's own source
# address (-A), so nfacctd can tell which exporter sent it
if [ -f /run/nfcapd.pid ]; then p=$(cat /run/nfcapd.pid); kill "$p" 2>/dev/null; while kill -0 "$p" 2>/dev/null; do sleep 0.2; done; fi
# -4: nfdump 1.7.10 listens dual-stack otherwise, and -A copies only IPv4 sources (#2802)
nfcapd -D -w /var/lib/flows -p 4739 -t 10 -P /run/nfcapd.pid -R 192.168.50.10/2100 -A -4
