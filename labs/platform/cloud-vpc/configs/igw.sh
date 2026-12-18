# igw: the internet gateway. In AWS it is not a box you can log in to; it is where the cloud does
# one-to-one NAT between each VM's private address and its public (elastic) IP address.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 up; ip link set eth2 up
ip addr replace 10.20.255.1/31 dev eth1               # attachment link to the VPC router (hidden in a real cloud)
ip addr replace 203.0.113.1/24 dev eth2               # the Internet side
ip route del default 2>/dev/null || true
ip route replace 10.20.0.0/16 via 10.20.255.0 dev eth1
sysctl -qw net.ipv4.ip_forward=1
nft -f - <<'NFT'
table ip igw
delete table ip igw
table ip igw {
  # elastic IP associations: public address <-> private address (one-to-one NAT)
  map eip_in  { type ipv4_addr : ipv4_addr; elements = { 198.51.100.10 : 10.20.1.10, 198.51.100.20 : 10.20.1.20 } }
  map eip_out { type ipv4_addr : ipv4_addr; elements = { 10.20.1.10 : 198.51.100.10, 10.20.1.20 : 198.51.100.20 } }
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth2" dnat to ip daddr map @eip_in
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" snat to ip saddr map @eip_out
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "eth2" ct status dnat accept comment "inbound, destination is an elastic IP"
    oifname "eth2" ip saddr @eip_out accept comment "outbound, source has an elastic IP"
    counter comment "no public address: dropped"
  }
}
NFT
