# fw1: the edge firewall. It routes between the outside networks (client, auditor, ca) and the DMZ where waf
# stands, and it lets only HTTP and HTTPS reach waf (and HTTPS reach the CA). The shop's own network sits behind waf.
#   eth1 192.168.1.1/24 client    eth2 192.168.2.1/24 auditor    eth3 192.168.3.1/24 ca    eth4 192.168.10.1/24 DMZ (waf)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.1.1/24 dev eth1
ip addr add 192.168.2.1/24 dev eth2
ip addr add 192.168.3.1/24 dev eth3
ip addr add 192.168.10.1/24 dev eth4
ip route add 192.168.20.0/24 via 192.168.10.10
sysctl -qw net.ipv4.ip_forward=1
nft -f - <<'NFT'
table inet fw {
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    icmp type echo-request accept
    # anyone may open the shop's front door, waf, on HTTP and HTTPS
    ip daddr 192.168.10.10 tcp dport { 80, 443 } accept
    # the lab CA is on the internet side, like a public CA: anyone may reach it on HTTPS
    ip daddr 192.168.3.10 tcp dport 443 accept
    counter drop
  }
}
NFT
