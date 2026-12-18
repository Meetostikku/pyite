# pc1: the monitoring server. Every 5 seconds it checks srv1's health page, a request that's allowed.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.10.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.10.1
nohup sh -c 'while true; do curl -s -o /dev/null -m 2 http://192.168.20.10/admin/health; sleep 5; done' >/dev/null 2>&1 &
