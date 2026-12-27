#!/bin/sh
# Firewall the guest Wi-Fi off from the staff network and the server LAN at the gateway. Guests may
# still reach the guest gateway (192.168.20.1) for DHCP and the route onward, but nothing else inside
# - including the gateway's own staff-side and server-side addresses.
nft delete table inet guest 2>/dev/null
nft -f - <<'C'
table inet guest {
  # traffic routed through the gateway between the guest subnet and the staff/server subnets
  chain forward {
    type filter hook forward priority 0; policy accept;
    ip saddr 192.168.20.0/24 ip daddr 192.168.10.0/24 drop
    ip saddr 192.168.20.0/24 ip daddr 192.168.30.0/24 drop
    ip saddr 192.168.10.0/24 ip daddr 192.168.20.0/24 drop
    ip saddr 192.168.30.0/24 ip daddr 192.168.20.0/24 drop
  }
  # traffic from the guest subnet to the gateway's own staff/server interfaces
  chain input {
    type filter hook input priority 0; policy accept;
    ip saddr 192.168.20.0/24 ip daddr 192.168.10.1 drop
    ip saddr 192.168.20.0/24 ip daddr 192.168.30.1 drop
  }
}
C
