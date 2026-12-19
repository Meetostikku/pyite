# fw-core: the internal segmentation firewall, as the firewall-site series built it (trimmed), plus the
# file server ftp1 and the partner link added since.
# eth1 transit (sw-tr), eth2 staff, eth3 partner, eth4 app, eth5 db, eth6 admin1 (mgmt), eth7 ftp1 (files, IPv4 only).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
for spec in eth1:10.0.0.4/24:2001:db8:1::4/64 eth2:10.1.10.1/24:2001:db8:1:110::1/64 \
            eth3:192.168.50.1/24:2001:db8:50::1/64 eth4:10.2.10.1/24:2001:db8:1:210::1/64 \
            eth5:10.2.20.1/24:2001:db8:1:220::1/64 eth6:10.9.10.1/24:2001:db8:1:910::1/64 \
            eth7:10.2.30.1/24:-; do
  i=${spec%%:*}; rest=${spec#*:}; a4=${rest%%:*}; a6=${rest#*:}
  sysctl -qw net.ipv6.conf.$i.accept_ra=0
  ip link set $i up
  ip addr add $a4 dev $i
  [ "$a6" = - ] || ip -6 addr add $a6 dev $i nodad
done
ip route add default via 10.0.0.1
ip -6 route add default via 2001:db8:1::1

mkdir -p /etc/fw/core.d
cat > /etc/fw/core.nft <<'NFT'
#!/usr/sbin/nft -f
# fw-core's rule set, built from the parts in core.d (in name order). Loading it twice gives the same result.
table inet core
delete table inet core
table inet core_helpers
delete table inet core_helpers
table ip partner
delete table ip partner
include "/etc/fw/core.d/*.nft"
NFT
cat > /etc/fw/core.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 transit (the edge, the DMZ and the Internet behind it), eth2 staff,
# eth3 partner, eth4 app, eth5 db, eth6 admin1 (mgmt), eth7 ftp1 (files)
table inet core {
  set ftp_servers {
    type ipv4_addr
    elements = { 10.2.30.10 }
  }

  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid counter drop
    meta l4proto ipv6-icmp accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid counter drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    rt type 0 counter drop
    iifname . oifname vmap {
      "eth2" . "eth1" : jump staff_to_edge,
      "eth2" . "eth4" : jump staff_to_app,
      "eth2" . "eth7" : jump staff_to_files,
      "eth4" . "eth5" : jump app_to_db
    }
  }

  # Staff use the company web site in the DMZ
  chain staff_to_edge {
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
  }
  chain staff_to_app {
    ip daddr 10.2.10.10 tcp dport 8080 accept
    ip6 daddr 2001:db8:1:210::10 tcp dport 8080 accept
  }
  # Staff fetch files from ftp1 over FTP; the data connections arrive as related (core_helpers)
  chain staff_to_files {
    ip daddr @ftp_servers tcp dport 21 accept
  }
  chain app_to_db {
    ip saddr 10.2.10.10 ip daddr 10.2.20.10 tcp dport 5432 accept
    ip6 saddr 2001:db8:1:210::10 ip6 daddr 2001:db8:1:220::10 tcp dport 5432 accept
  }
}
NFT
cat > /etc/fw/core.d/20-mgmt.nft <<'NFT'
# admin1 (the jump host) manages everything over tcp/22; nothing else leaves the mgmt zone
table inet core {
  chain input {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
  chain forward {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 jump admin_ssh
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 jump admin_ssh
  }
  chain admin_ssh {
    ip daddr { 10.0.0.1, 10.0.0.2, 10.0.0.3, 172.16.20.10, 10.2.10.10, 10.2.20.10, 10.2.30.10 } accept
    ip6 daddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3, 2001:db8:1:20::10, 2001:db8:1:210::10, 2001:db8:1:220::10 } accept
  }
}
NFT
cat > /etc/fw/core.d/30-helpers.nft <<'NFT'
# The FTP helper, for the file servers only: it reads each control session and expects the data
# connection that follows, which then arrives as related. No port range is opened for the data.
table inet core_helpers {
  set ftp_servers {
    type ipv4_addr
    elements = { 10.2.30.20 }
  }
  ct helper ftp-standard {
    type "ftp" protocol tcp
  }
  chain forward {
    type filter hook forward priority filter - 1; policy accept;
    iifname "eth2" ip daddr @ftp_servers tcp dport 21 ct helper set "ftp-standard"
  }
}
NFT
cat > /etc/fw/core.d/40-partner.nft <<'NFT'
# The partner link (eth3): the partner's network reaches app1's interface on tcp/8080, nothing else
table inet core {
  chain forward {
    iifname "eth3" accept
  }
}
table ip partner {
  chain forward {
    type filter hook forward priority filter - 5; policy accept;
    iifname "eth3" ip daddr 10.2.10.10 tcp dport 8080 accept
    iifname "eth3" counter drop
  }
}
NFT
# Last in name order: a counter for what reaches the end of forward and input (the policy then drops it)
cat > /etc/fw/core.d/90-policy-counters.nft <<'NFT'
table inet core {
  chain input {
    counter comment "dropped by policy"
  }
  chain forward {
    counter comment "dropped by policy"
  }
}
NFT
nft -f /etc/fw/core.nft
true
