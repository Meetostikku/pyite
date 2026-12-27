# client: a staff PC on the users LAN. It keeps a long-lived TCP session open to web (a status feed on
# TCP 9000, one line every 2 seconds, always from source port 40100), like an SSH session left open all day.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.10.10/24 dev eth1
ip route add default via 192.168.10.1
cat > /usr/local/bin/status-feed <<'SH'
#!/bin/sh
# Reconnects if the session ever drops, so the feed always uses the same addresses and ports.
while :; do
  (while :; do echo "status $(date +%T)"; sleep 2; done) | socat - TCP:192.168.20.10:9000,sourceport=40100,reuseaddr
  sleep 3
done
SH
chmod +x /usr/local/bin/status-feed
(setsid /usr/local/bin/status-feed >/dev/null 2>&1 &)
