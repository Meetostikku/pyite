# Task 2: fw-core, back to the plan: staff get app1's tcp/8080 only, type 0 routing headers are dropped, logs go over TCP
cat > /etc/fw/core.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 transit (the edge, the DMZ and the Internet behind it), eth2 staff, eth3 guest,
# eth4 app, eth5 db, eth6 admin1, eth7 log1, eth8 int-assessor (eth6-eth8 are the mgmt zone)
table inet core {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto ipv6-icmp accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    rt type 0 drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth2" . "eth1" : jump staff_to_edge,
      "eth3" . "eth1" : jump guest_to_edge,
      "eth2" . "eth4" : jump staff_to_app,
      "eth4" . "eth5" : jump app_to_db,
      "eth1" . "eth7" : jump edge_to_log
    }
  }

  # Staff use the proxy, the company web site and DNS in the DMZ
  chain staff_to_edge {
    ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
  }
  # Guests get the proxy, nothing else
  chain guest_to_edge {
    ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
  }
  chain staff_to_app {
    ip daddr 10.2.10.10 tcp dport 8080 accept
    ip6 daddr 2001:db8:1:210::10 tcp dport 8080 accept
  }
  chain app_to_db {
    ip saddr 10.2.10.10 ip daddr 10.2.20.10 tcp dport 5432 accept
    ip6 saddr 2001:db8:1:210::10 ip6 daddr 2001:db8:1:220::10 tcp dport 5432 accept
  }
  # The edge firewalls send their logs to log1
  chain edge_to_log {
    ip saddr { 10.0.0.1, 10.0.0.2, 10.0.0.3 } ip daddr 10.9.20.10 tcp dport 514 accept
    ip6 saddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3 } ip6 daddr 2001:db8:1:920::10 tcp dport 514 accept
  }
}
NFT
sed -i 's/protocol="udp"/protocol="tcp"/' /etc/rsyslog.d/to-log1.conf
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
nft -f /etc/fw/core.nft
