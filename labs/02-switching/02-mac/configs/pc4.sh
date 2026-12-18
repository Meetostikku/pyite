# pc4: one host on the office LAN, with an easy-to-read MAC address
pkill lldpd 2>/dev/null                                # keep the LAN quiet: only traffic you send
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1          # (no IPv6 chatter either)
ip link set eth1 down
ip link set eth1 address 02:00:00:00:00:14 mtu 1500
ip link set eth1 up
ip addr add 192.168.1.14/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
# pc4 is a log recorder: it receives syslog on UDP 514 and never sends anything
ip link set eth1 arp off
setsid nohup socat -u UDP-RECV:514 OPEN:/var/log/recorder.log,creat,append >/dev/null 2>&1 < /dev/null &
