# fw1: the boundary firewall between the Internet, the server LAN and the staff LAN. It routes; at the start
# it filters nothing.
for i in 1 2 3; do ip link set eth$i mtu 1500; done
ip addr add 203.0.113.1/24 dev eth1
ip addr add 192.168.2.1/24 dev eth2
ip addr add 192.168.3.1/24 dev eth3
sysctl -qw net.ipv4.ip_forward=1
systemctl enable --now ssh >/dev/null 2>&1
mkdir -p /etc/ssp /root/evidence
cat > /etc/ssp/flows.txt <<'FLOWS'
System security plan for srv1, SC-7: the flows the system needs (everything else is denied)

from                 to                   service          why
Internet (eth1)      srv1 192.168.2.10    TCP 80 (HTTP)    the intranet page is published
staff LAN (eth3)     srv1 192.168.2.10    TCP 80, TCP 22   staff read the page and administer srv1
staff LAN (eth3)     fw1 itself           TCP 22           staff administer the firewall
any                  any                  ICMP echo        troubleshooting
replies to the flows above
FLOWS
true
