# fw: an inspection appliance, a VM of its own in the inspection subnet 10.20.3.0/24 (one NIC, like a
# firewall from a marketplace). It forwards what is routed to it and keeps state for every connection.
# Nothing routes to it yet: vrouter's port for it (eth7) is built in the middlebox lab.
pkill lldpd 2>/dev/null                               # a cloud NIC sees no LLDP; keep the link quiet
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down
ip link set eth1 address 02:00:0a:14:03:0a
ip link set eth1 up
ip addr replace 10.20.3.10/24 dev eth1
ip route del default 2>/dev/null || true             # the management network is not the VPC
ip route replace default via 10.20.3.1 dev eth1
# One arm: a packet comes in on eth1 and leaves on eth1. Forward it, and never tell the sender to go
# around the appliance (an ICMP redirect would undo the inspection)
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.eth1.send_redirects=0
# The inspection policy: stateful, like most firewalls. The two "seen" rules only count, one per direction.
nft -f - <<'NFT'
table inet appliance
delete table inet appliance
table inet appliance {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ip saddr 10.20.1.0/24 ip daddr 10.20.2.0/24 counter comment "seen: public subnet to private subnet"
    ip saddr 10.20.2.0/24 ip daddr 10.20.1.0/24 counter comment "seen: private subnet to public subnet"
    ct state invalid counter drop comment "not part of a connection the appliance saw open"
    ct state established,related counter accept comment "part of a connection the appliance saw open"
    ct state new tcp dport 8080 counter accept comment "new: TCP 8080, the app's port"
    counter comment "policy: everything else is dropped"
  }
}
NFT
