# natgw: a virtual machine (VM) in the VPC: one NIC, an address from its subnet, the implicit router at .1
pkill lldpd 2>/dev/null                               # a cloud NIC sees no LLDP; keep the link quiet
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down
ip link set eth1 address 02:00:0a:14:01:14
ip link set eth1 up
ip addr replace 10.20.1.20/24 dev eth1
ip route del default 2>/dev/null || true             # the management network is not the VPC
ip route replace default via 10.20.1.1 dev eth1
# The NAT gateway: a managed service in AWS; here a one-armed Linux box that rewrites the source
# address of everything it forwards to its own (source NAT with port translation, like services-nat)
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.eth1.send_redirects=0
nft -f - <<'NFT'
table ip natgw
delete table ip natgw
table ip natgw {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth1" ip saddr != 10.20.1.20 counter masquerade comment "source NAT to the NAT gateway's own address"
  }
}
NFT
