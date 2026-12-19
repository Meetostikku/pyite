# scan1: a research scanner on the internet. Every two minutes it checks fifteen common ports on srv1 and
# writes what answered to its own log, the way internet-wide survey projects do.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 203.0.113.50/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 203.0.113.1
cat > /usr/local/bin/survey <<'SH'
#!/bin/sh
while true; do
  for p in 21 22 23 25 53 80 110 143 443 445 993 3306 3389 5900 8080; do
    nc -z -w1 192.168.20.10 $p 2>/dev/null && echo "$(date -u +%FT%TZ) 192.168.20.10:$p open" >> /var/log/survey.log
  done
  sleep 120
done
SH
chmod +x /usr/local/bin/survey
pgrep -f /usr/local/bin/survey >/dev/null || nohup /usr/local/bin/survey >/dev/null 2>&1 &
true
