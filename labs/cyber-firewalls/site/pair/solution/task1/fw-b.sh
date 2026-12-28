# Task 1: fw-b gets the same rule set as fw-a (the same files), then VRRP with a lower priority
mkdir -p /etc/fw/site.d
cat > /etc/fw/site.nft <<'NFT'
#!/usr/sbin/nft -f
# The site's edge rule set: fw-a, and from firewall-site-pair the same files on fw-b.
# Each table is created, deleted and built again from the parts in site.d (in name order),
# so loading this file twice gives the same result.
table inet staging
delete table inet staging
table ip quicknat
delete table ip quicknat
table inet site
delete table inet site
table ip site_nat
delete table ip site_nat
include "/etc/fw/site.d/*.nft"
NFT
cat > /etc/fw/site.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 outside, eth2 dmz, eth3 transit (to fw-core and the inside zones)
table inet site {
  # What reaches fw-a itself
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto ipv6-icmp accept
    iifname { "eth2", "eth3" } icmp type echo-request accept
  }

  # What fw-a forwards: one chain per pair of zones, every other pair dropped
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth1" . "eth2" : jump outside_to_dmz,
      "eth3" . "eth2" : jump inside_to_dmz,
      "eth2" . "eth1" : jump dmz_to_outside
    }
  }

  # The Internet reaches the published services only
  chain outside_to_dmz {
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
  }

  # The inside reaches the DMZ for the planned services only
  chain inside_to_dmz {
    ip saddr { 10.1.10.0/24, 10.1.20.0/24 } ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 saddr { 2001:db8:1:110::/64, 2001:db8:1:120::/64 } ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 10.9.10.10 tcp dport 22 accept
    ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }

  # The DMZ's own way out: nothing yet
  chain dmz_to_outside {
  }
}

# Destination NAT: the site's public addresses lead to the DMZ servers
table ip site_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth1" ip daddr 192.0.2.80 tcp dport { 80, 443 } dnat to 172.16.20.10
    iifname "eth1" ip daddr 192.0.2.53 meta l4proto { tcp, udp } th dport 53 dnat to 172.16.20.11
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
  }
}
NFT
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from the transit side only (narrowed to admin1 in firewall-site-internal)
table inet site {
  chain input {
    iifname "eth3" tcp dport 22 accept
  }
}
NFT
cat > /etc/fw/site.d/20-egress.nft <<'NFT'
# The DMZ's way out: dns1 for DNS, proxy1 for the web. Nothing else leaves the site.
table inet site {
  chain dmz_to_outside {
    ip saddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 172.16.20.12 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:20::12 tcp dport { 80, 443 } accept
  }
}
table ip site_nat {
  chain postrouting {
    oifname "eth1" ip saddr 172.16.20.0/24 snat to 192.0.2.1
  }
}
NFT
cat > /etc/fw/site.d/30-antispoof.nft <<'NFT'
# Ingress filtering on the outside interface, before connection tracking sees the packet
table inet site {
  set bogons4 {
    type ipv4_addr; flags interval
    elements = { 0.0.0.0/8, 10.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.2.0/24, 192.168.0.0/16 }
  }
  set bogons6 {
    type ipv6_addr; flags interval
    elements = { ::1/128, 2001:db8:1::/48, fc00::/7 }
  }
  chain antispoof {
    type filter hook prerouting priority raw; policy accept;
    iifname "eth1" ip saddr @bogons4 counter drop
    iifname "eth1" ip6 saddr @bogons6 counter drop
  }
}
NFT
cat > /etc/fw/site.d/40-pair.nft <<'NFT'
# The pair: VRRP advertisements (IP protocol 112) from the two firewalls' own addresses only
table inet site {
  chain input {
    iifname "eth1" ip saddr { 203.0.113.2, 203.0.113.3 } ip protocol 112 accept
    iifname "eth2" ip saddr { 172.16.20.2, 172.16.20.3 } ip protocol 112 accept
    iifname "eth3" ip saddr { 10.0.0.2, 10.0.0.3 } ip protocol 112 accept
  }
}
NFT
nft -f /etc/fw/site.nft
mkdir -p /etc/keepalived
cat > /etc/keepalived/keepalived.conf <<'KA'
global_defs {
  router_id fw-b
  script_user root
  enable_script_security
}
# One group: the three gateway addresses move together, so traffic never crosses both firewalls
vrrp_sync_group EDGE {
  group {
    OUTSIDE
    DMZ
    TRANSIT
  }
}
vrrp_instance OUTSIDE {
  state BACKUP
  interface eth1
  virtual_router_id 11
  priority 100
  advert_int 1
  virtual_ipaddress {
    203.0.113.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:ff::1/64
  }
}
vrrp_instance DMZ {
  state BACKUP
  interface eth2
  virtual_router_id 12
  priority 100
  advert_int 1
  virtual_ipaddress {
    172.16.20.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1:20::1/64
  }
}
vrrp_instance TRANSIT {
  state BACKUP
  interface eth3
  virtual_router_id 13
  priority 100
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
if pgrep -x keepalived >/dev/null; then kill -HUP $(cat /run/keepalived/keepalived.pid); else keepalived -D; fi
