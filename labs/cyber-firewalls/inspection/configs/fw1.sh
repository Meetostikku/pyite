# fw1: the inside firewall (nftables and conntrack on Linux). eth1 inside (from ra), eth2 and eth4 the
# DMZ (web, ftp1), eth3 the servers side (to rb). The rule set is the one security-firewalls ended with:
# stateful, default deny, but nothing more.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv4.ip_forward=1
ip addr add 10.0.1.1/31 dev eth1
ip addr add 192.168.20.1/24 dev eth2
ip addr add 10.0.2.0/31 dev eth3
ip addr add 192.168.21.1/24 dev eth4
ip route add 192.168.10.0/23 via 10.0.1.0
ip route add 192.168.30.0/24 via 10.0.2.1
mkdir -p /etc/fw1
cat > /etc/fw1/policy.nft <<'NFT'
table inet fw1
delete table inet fw1
table inet fw1 {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    # inside to the DMZ: web (HTTP, HTTPS, the status feed on 9000) and ftp1 (FTP control, TFTP)
    iifname "eth1" oifname "eth2" tcp dport { 22, 80, 443, 9000 } accept
    iifname "eth1" oifname "eth4" tcp dport 21 accept
    iifname "eth1" oifname "eth4" udp dport 69 accept
    # inside to the servers LAN
    iifname "eth1" oifname "eth3" tcp dport { 22, 80, 443, 5432 } accept
    # srv1's jobs that read from web
    iifname "eth3" oifname "eth2" ip saddr 192.168.30.10 tcp dport { 80, 443 } accept
    icmp type { echo-request, destination-unreachable, time-exceeded } accept
  }
}
NFT
nft -f /etc/fw1/policy.nft
