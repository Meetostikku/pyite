# Task 1: fw-a's zones, the published servers (destination NAT) and its own input chain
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
nft -f /etc/fw/site.nft
