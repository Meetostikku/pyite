# One zone per VLAN, one chain per allowed zone pair, default deny between VLANs
nft -f - <<'NFT'
table inet seg
delete table inet seg
table inet seg {
  chain staff_to_servers {
    tcp dport { 22, 80, 443 } accept
    icmp type echo-request accept
  }
  chain staff_to_cameras {
    tcp dport 80 accept
    icmp type echo-request accept
  }
  chain cameras_to_servers {
    ip daddr 192.168.20.10 udp dport 53 accept
  }
  map zones {
    type ifname . ifname : verdict
    elements = {
      "eth1.10" . "eth1.20" : jump staff_to_servers,
      "eth1.10" . "eth1.30" : jump staff_to_cameras,
      "eth1.30" . "eth1.20" : jump cameras_to_servers
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid drop
    ct state established,related accept
    iifname . oifname vmap @zones
  }
}
NFT
