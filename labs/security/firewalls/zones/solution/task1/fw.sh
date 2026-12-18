# Zones: one chain per zone pair, chosen by a verdict map on (input interface, output interface)
nft -f - <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  set web_ports {
    type inet_service
    elements = { 80, 443 }
  }
  chain inside_to_outside {
    tcp dport @web_ports accept
    icmp type echo-request accept
  }
  chain inside_to_dmz {
    tcp dport { 22, 80 } accept
    icmp type echo-request accept
  }
  chain dmz_to_outside {
    tcp dport @web_ports accept
  }
  map zones {
    type ifname . ifname : verdict
    elements = {
      "eth1" . "eth3" : jump inside_to_outside,
      "eth1" . "eth2" : jump inside_to_dmz,
      "eth2" . "eth3" : jump dmz_to_outside
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid counter drop
    ct state established,related accept
    iifname . oifname vmap @zones
  }
}
NFT
