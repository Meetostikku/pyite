# fw1: the shop's firewall. Four ports:
#   eth1 outside  10.0.1.1/31     (r1, the internet)
#   eth2 dmz      192.168.20.1/24 waf, the reverse proxy and web application firewall
#   eth3 servers  192.168.30.1/24 shop, the application
#   eth4 mgmt     192.168.40.1/24 log1, the log server
# The policy is the one from before the WAF: customers reach waf (80, 443) and, still, shop itself on 80.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.1.1/31 dev eth1
n=2; for net in 20 30 40; do
  ip link set eth$n mtu 1500
  ip addr add 192.168.$net.1/24 dev eth$n
  n=$((n+1))
done
sysctl -qw net.ipv4.ip_forward=1
ip route add default via 10.0.1.0
mkdir -p /etc/nftables.d
cat > /etc/nftables.d/fw1.nft <<'NFT'
flush ruleset
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    ip protocol icmp accept
    iifname "eth1" ip daddr 192.168.20.10 tcp dport { 80, 443 } accept comment "outside to waf"
    iifname "eth1" ip daddr 192.168.30.10 tcp dport 80 accept comment "outside to shop (from before the WAF)"
    ip saddr 192.168.20.10 ip daddr 192.168.30.10 tcp dport 80 accept comment "waf to shop"
    ip saddr 192.168.20.10 ip daddr 192.168.40.10 udp dport 514 accept comment "waf logs to log1"
  }
}
NFT
nft -f /etc/nftables.d/fw1.nft
