# Task 3: a handler that writes one JSON line per notification
cat > /usr/local/bin/trap-to-json <<'SH'
#!/bin/sh
read host; read addr; trap=""
while read oid val; do
  case "$oid" in *snmpTrapOID.0) trap=$val ;; esac
done
from=$(echo "$addr" | sed -n 's/^UDP: \[\([0-9.]*\)\].*/\1/p')
printf '{"time":"%s","from":"%s","trap":"%s"}\n' "$(date -u +%FT%TZ)" "$from" "$trap" >> /var/log/trap-events.jsonl
SH
chmod 755 /usr/local/bin/trap-to-json
grep -q '^traphandle' /etc/snmp/snmptrapd.conf || cat > /etc/snmp/snmptrapd.conf <<'CONF'
authCommunity log,execute lab-trap
traphandle default /usr/local/bin/trap-to-json
CONF
trapd-ctl restart
