#!/bin/sh
# Task 4: Suricata on eth1, reading the mirror copies only (a BPF filter on UDP 4789), with one local rule: an
# alert on any HTTP request whose path starts with /admin. Suricata takes the VXLAN header off itself (its
# VXLAN decoder is on by default, on UDP 4789). -D runs it in the background; one already running is stopped
# first and given time to exit (it removes its pid file as it goes).
mkdir -p /etc/suricata/rules /var/log/suricata
cat > /etc/suricata/rules/mirror.rules <<'RULES'
alert http any any -> any any (msg:"PYITE request for /admin on the payment site"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:attempted-recon; sid:1000201; rev:1;)
RULES
echo 'udp dst port 4789' > /etc/suricata/mirror.bpf
pkill -x Suricata-Main 2>/dev/null
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid
suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single \
  -S /etc/suricata/rules/mirror.rules -F /etc/suricata/mirror.bpf -D
