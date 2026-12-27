# mon1: the monitoring server on the SOC LAN. Every 15 seconds it checks that srv1's website answers and
# that SSH lets its monitor account in. The account's password was changed in November; this check
# was not updated.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 192.168.40.30/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.40.1
mkdir -p /etc/monitor
printf '#!/bin/sh\necho monitor-2025\n' > /etc/monitor/askpass; chmod 700 /etc/monitor/askpass
cat > /usr/local/bin/check-srv1 <<'SH'
#!/bin/sh
# One round of checks; the results go to /var/log/check-srv1.log
while true; do
  web=$(curl -s -m 3 -o /dev/null -w '%{http_code}' http://192.168.20.10/)
  if SSH_ASKPASS=/etc/monitor/askpass SSH_ASKPASS_REQUIRE=force setsid ssh -n -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PreferredAuthentications=password \
      -o PubkeyAuthentication=no -o NumberOfPasswordPrompts=1 -o ConnectTimeout=3 monitor@192.168.20.10 true 2>/dev/null; then
    ssh=ok; else ssh=FAILED; fi
  echo "$(date -u +%FT%TZ) web=$web ssh=$ssh" >> /var/log/check-srv1.log
  sleep 15
done
SH
chmod +x /usr/local/bin/check-srv1
pgrep -f /usr/local/bin/check-srv1 >/dev/null || nohup /usr/local/bin/check-srv1 >/dev/null 2>&1 &
true
