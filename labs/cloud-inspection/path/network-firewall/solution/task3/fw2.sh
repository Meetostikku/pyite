#!/bin/bash
# Task 3 (the same on fw1 and fw2): the pass rule no longer covers admin pages, so the drop rule decides them,
# whatever order the engine evaluates the two in. Then the same live reload.
cat > /etc/nfw/stateful.rules <<'RULES'
# Fenwick Pay's stateful rule group (Suricata rules, as AWS Network Firewall accepts them)
alert icmp any any -> any any (msg:"NFW ICMP between the spokes"; sid:1000101; rev:1;)
drop http any any -> any any (msg:"NFW request for an admin page"; flow:to_server; http.uri; content:"/admin"; startswith; sid:1000102; rev:1;)
pass http 10.30.0.0/16 any -> 10.40.0.0/16 80 (msg:"NFW web tier to the app tier, not its admin pages"; flow:to_server; http.uri; content:!"/admin"; startswith; sid:1000103; rev:2;)
RULES
n=$(grep -c "rule reload complete" /var/log/suricata/suricata.log 2>/dev/null)
kill -USR2 "$(cat /var/run/suricata.pid)"
for i in $(seq 1 60); do [ "$(grep -c "rule reload complete" /var/log/suricata/suricata.log)" -gt "${n:-0}" ] && break; sleep 0.5; done
