# Zones: each of fw1's ports joins the interface group named after its zone
mkdir -p /etc/iproute2
cat > /etc/iproute2/group <<'GROUPS'
0	default
1	outside
2	dmz
3	staff
4	guest
5	servers
6	mgmt
GROUPS
ip link set eth1 group outside
ip link set eth2 group dmz
ip link set eth3 group staff
ip link set eth4 group guest
ip link set eth5 group servers
ip link set eth6 group mgmt
# One chain per allowed zone pair, picked by a verdict map on (ingress zone, egress zone)
nft -f - <<'NFT'
table ip fw
delete table ip fw
table ip fw {
  chain outside_to_dmz {
    ip daddr 192.168.2.10 tcp dport { 80, 443 } accept
    ip daddr 192.168.2.10 udp dport 53 accept
  }
  chain dmz_to_servers {
    ip saddr 192.168.2.10 ip daddr 192.168.5.10 tcp dport 443 accept
  }
  chain staff_to_outside {
    tcp dport 443 accept
    icmp type echo-request accept
  }
  chain staff_to_servers {
    ip daddr 192.168.5.10 tcp dport 443 accept
  }
  chain guest_to_outside {
    tcp dport { 80, 443 } accept
  }
  chain servers_to_outside {
    ip saddr 192.168.5.10 tcp dport 443 accept
  }
  chain mgmt_to_dmz {
    ip saddr 192.168.6.10 tcp dport 22 accept
  }
  chain mgmt_to_servers {
    ip saddr 192.168.6.10 tcp dport 22 accept
  }
  map zones {
    type devgroup . devgroup : verdict
    elements = {
      "outside" . "dmz" : jump outside_to_dmz,
      "dmz" . "servers" : jump dmz_to_servers,
      "staff" . "outside" : jump staff_to_outside,
      "staff" . "servers" : jump staff_to_servers,
      "guest" . "outside" : jump guest_to_outside,
      "servers" . "outside" : jump servers_to_outside,
      "mgmt" . "dmz" : jump mgmt_to_dmz,
      "mgmt" . "servers" : jump mgmt_to_servers
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid drop
    ct state established,related accept
    iifgroup . oifgroup vmap @zones
  }
}
NFT
