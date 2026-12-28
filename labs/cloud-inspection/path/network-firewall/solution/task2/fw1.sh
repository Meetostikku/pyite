#!/bin/bash
# Task 2 (the same on fw1 and fw2): the stateful rule group, in the order the change request lists it, and a live
# reload: Suricata reads the rule file again on SIGUSR2 and swaps the new rules in without stopping the traffic.
cat > /etc/nfw/stateful.rules <<'RULES'
# Fenwick Pay's stateful rule group (Suricata rules, as AWS Network Firewall accepts them)
alert icmp any any -> any any (msg:"NFW ICMP between the spokes"; sid:1000101; rev:1;)
drop http any any -> any any (msg:"NFW request for an admin page"; flow:to_server; http.uri; content:"/admin"; startswith; sid:1000102; rev:1;)
pass http 10.30.0.0/16 any -> 10.40.0.0/16 80 (msg:"NFW web tier to the app tier"; flow:to_server; sid:1000103; rev:1;)
RULES
n=$(grep -c "rule reload complete" /var/log/suricata/suricata.log 2>/dev/null)
kill -USR2 "$(cat /var/run/suricata.pid)"
for i in $(seq 1 60); do [ "$(grep -c "rule reload complete" /var/log/suricata/suricata.log)" -gt "${n:-0}" ] && break; sleep 0.5; done
