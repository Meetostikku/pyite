#!/usr/bin/env bash
# client: a user's machine on leaf2's users' LAN, outside the cluster.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.20.100/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.20.1
ip route replace 10.255.0.0/24 via 192.168.20.1
ip route replace 198.51.100.0/24 via 192.168.20.1
# The partner's ledger service (cilium-fabric-egress): a small web server on TCP port 8080 that logs each request's
# source address to /var/log/partner.log, behind a firewall (nftables table partner) that accepts port 8080 only
# from 192.168.2.50 and counts what it drops.
mkdir -p /srv/partner && echo 'ledger ok' >/srv/partner/index.html
pgrep -f 'http.server 8080' >/dev/null || setsid nohup python3 -u -m http.server 8080 --directory /srv/partner \
  >>/var/log/partner.log 2>&1 </dev/null &
nft delete table inet partner 2>/dev/null || true
nft -f - <<'NFT'
table inet partner {
  chain input {
    type filter hook input priority 0; policy accept;
    tcp dport 8080 ip saddr 192.168.2.50 counter accept
    tcp dport 8080 counter drop
  }
}
NFT
