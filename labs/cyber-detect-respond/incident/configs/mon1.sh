# mon1: the monitoring server on the SOC LAN. Every 30 seconds it fetches srv1's home page and writes
# the result to /var/log/probe.log, as an uptime monitor does.
ip link set eth1 mtu 1500
ip addr add 192.168.40.30/24 dev eth1 2>/dev/null
ip route replace default via 192.168.40.1
cat > /usr/local/bin/probe-loop <<'SH'
#!/bin/sh
while :; do
  code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://192.168.20.10/)
  echo "$(date -u +%FT%TZ) srv1 http $code" >> /var/log/probe.log
  sleep 30
done
SH
chmod 755 /usr/local/bin/probe-loop
pgrep -f probe-loop >/dev/null || setsid nohup /usr/local/bin/probe-loop >/dev/null 2>&1 &
true
