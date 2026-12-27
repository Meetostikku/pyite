# A second nfcapd, for the broadband's records, on UDP 4740 and in its own folder
mkdir -p /var/lib/flows/wan
pgrep -f 'nfcapd .*-w /var/lib/flows/wan' >/dev/null || nfcapd -D -w /var/lib/flows/wan -p 4740 -t 10 -P /run/nfcapd-wan.pid
true
