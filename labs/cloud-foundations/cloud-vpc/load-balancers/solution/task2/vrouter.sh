# Task 2: a layer 4 pass-through load balancer in the VPC router (the SDN), at 10.20.1.100:8080.
# It rewrites only the destination address; the backends see the client's own address.
# Each balanced connection gets connection mark 100, and replies carrying it are routed with the
# public route table, so they go back out through the internet gateway, not the NAT gateway.
nft -f - <<'NFT'
table ip vpc_lb
delete table ip vpc_lb
table ip vpc_lb {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    ip daddr 10.20.1.100 tcp dport 8080 ct mark set 100 counter dnat to numgen inc mod 2 map { 0 : 10.20.2.10, 1 : 10.20.2.11 }
  }
  chain replies {
    type filter hook prerouting priority mangle; policy accept;
    ct mark 100 meta mark set ct mark
  }
}
NFT
ip rule del pref 50 2>/dev/null; ip rule add pref 50 fwmark 100 lookup rt-public
# sg-app must now allow the clients themselves, not just sg-web
nft list chain inet vpc sg_app_in | grep -q 'pass-through' || \
  nft insert rule inet vpc sg_app_in tcp dport 8080 accept comment '"inbound: TCP 8080 from anywhere (pass-through load balancer)"'
