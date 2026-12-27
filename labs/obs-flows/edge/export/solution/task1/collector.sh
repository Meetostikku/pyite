# Task 1: nfcapd on UDP 4739, a new file every 10 seconds in /var/lib/flows
pgrep -x nfcapd >/dev/null || nfcapd -D -w /var/lib/flows -p 4739 -t 10 -P /run/nfcapd.pid
