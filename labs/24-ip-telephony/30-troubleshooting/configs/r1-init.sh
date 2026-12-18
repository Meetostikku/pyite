# r1: between the offices, only the trunk's signalling and media may pass (security team, last month)
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
nft -f - <<'NFT'
table inet trunk {
  chain forward {
    type filter hook forward priority filter; policy accept;
    # office A servers <-> office B servers: SIP and the PBXs' RTP range only
    ip saddr 10.0.10.10 ip daddr 10.0.20.10 udp dport { 5060, 10000-10099 } counter accept
    ip saddr 10.0.20.10 ip daddr 10.0.10.10 udp dport { 5060, 10000-10099 } counter accept
    ip saddr 10.0.10.10 ip daddr 10.0.20.10 icmp type echo-request counter accept
    ip saddr 10.0.20.10 ip daddr 10.0.10.10 icmp type echo-request counter accept
    ip saddr 10.0.10.0/24 ip daddr 10.0.20.0/24 counter drop
    ip saddr 10.0.20.0/24 ip daddr 10.0.10.0/24 counter drop
  }
}
NFT
