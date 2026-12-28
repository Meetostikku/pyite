# fw1 answers SYNs for srv1's HTTP port itself (SYN cookies) and opens the connection to srv1 only when the
# client completes the handshake. The SYN skips conntrack (notrack), and loose pickup is off, so the
# client's third packet (the ACK) arrives as invalid and the synproxy statement takes it.
sysctl -qw net.netfilter.nf_conntrack_tcp_loose=0
cat > /etc/fw1/synproxy.nft <<'NFT'
table inet fw1_synproxy
delete table inet fw1_synproxy
table inet fw1_synproxy {
  chain raw_prerouting {
    type filter hook prerouting priority raw; policy accept;
    iifname "eth1" ip daddr 192.168.30.10 tcp dport 80 tcp flags syn notrack
  }
  chain forward {
    type filter hook forward priority filter - 20; policy accept;
    iifname "eth1" ip daddr 192.168.30.10 tcp dport 80 ct state invalid,untracked counter synproxy mss 1460 wscale 7 timestamp sack-perm
  }
}
NFT
nft -f /etc/fw1/synproxy.nft
# The proxy only stops new half-open entries: forget the ones an earlier flood already left
conntrack -D -p tcp --dport 80 -d 192.168.30.10 --state SYN_RECV >/dev/null 2>&1 || true
conntrack -D -p tcp --dport 80 -d 192.168.30.10 --state SYN_SENT >/dev/null 2>&1 || true
