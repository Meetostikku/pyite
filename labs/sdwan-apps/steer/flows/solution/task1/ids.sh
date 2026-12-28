# The collector: nfcapd for the staff LAN's records on UDP 4739, a new file every 10 seconds
mkdir -p /var/lib/flows/lan /var/lib/flows/wan
pgrep -f 'nfcapd .*-w /var/lib/flows/lan' >/dev/null || nfcapd -D -w /var/lib/flows/lan -p 4739 -t 10 -P /run/nfcapd-lan.pid
true
