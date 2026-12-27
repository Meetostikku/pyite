#!/bin/bash
# web1: Fenwick Pay's public web server in vpc-web (subnet web-a, zone us-east-1a); pyite/host serves "hello from web1" on port 80, with the private address its network interface has in the API (10.30.1.10/24). The VPC router
# answers for 10.30.1.1, the subnet's router address.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.1.10/24 dev eth1
ip route replace default via 10.30.1.1 dev eth1
# web1's own host firewall, from the hardening baseline (nftables on the VM itself, which no cloud API shows)
nft -f /dev/stdin <<'NFT'
table inet host
delete table inet host
table inet host {
  chain input {
    type filter hook input priority filter; policy accept;
    ct state established,related accept
    iifname "lo" accept
    tcp dport { 22, 80 } accept
    ip protocol icmp accept
    meta l4proto { tcp, udp } counter drop comment "baseline: only the services web1 is known to run"
  }
}
NFT
