# Every zone-pair chain ends in a counted, logged deny; so does the forward chain, for pairs with no chain
cat > /root/policy/fw1.nft <<'NFT'
#!/usr/sbin/nft -f
# fw1's policy: the whole of table ip fw. Load with: nft -f /root/policy/fw1.nft
table ip fw
delete table ip fw
table ip fw {
  # Objects: who and what, named once
  set dmz_public {
    type ipv4_addr
    elements = { 192.168.2.10 }
  }
  set app_servers {
    type ipv4_addr
    flags interval
    elements = { 192.168.5.10-192.168.5.19 }
  }
  set web_services {
    type inet_service
    elements = { 80, 443 }
  }
  set admin_access {
    type ipv4_addr . inet_service
    elements = { 192.168.6.10 . 22, 192.168.6.20 . 22 }
  }

  # One chain per allowed zone pair. The last two rules of each: log (at most 10 a minute), then count
  # and drop whatever the pair's rules didn't accept.
  chain outside_to_dmz {
    ip daddr @dmz_public tcp dport @web_services accept
    ip daddr @dmz_public udp dport 53 accept
    limit rate 10/minute burst 10 packets log prefix "deny outside_to_dmz " group 1
    counter drop comment "deny outside_to_dmz"
  }
  chain dmz_to_servers {
    ip saddr @dmz_public ip daddr @app_servers tcp dport 443 accept
    limit rate 10/minute burst 10 packets log prefix "deny dmz_to_servers " group 1
    counter drop comment "deny dmz_to_servers"
  }
  chain staff_to_outside {
    tcp dport 443 accept
    icmp type echo-request accept
    limit rate 10/minute burst 10 packets log prefix "deny staff_to_outside " group 1
    counter drop comment "deny staff_to_outside"
  }
  chain staff_to_servers {
    ip daddr @app_servers tcp dport 8443 accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan"
    ip daddr @app_servers tcp dport 443 accept
    limit rate 10/minute burst 10 packets log prefix "deny staff_to_servers " group 1
    counter drop comment "deny staff_to_servers"
  }
  chain guest_to_outside {
    tcp dport @web_services accept
    limit rate 10/minute burst 10 packets log prefix "deny guest_to_outside " group 1
    counter drop comment "deny guest_to_outside"
  }
  chain servers_to_outside {
    ip saddr @app_servers tcp dport 443 accept
    limit rate 10/minute burst 10 packets log prefix "deny servers_to_outside " group 1
    counter drop comment "deny servers_to_outside"
  }
  chain mgmt_to_dmz {
    ip saddr . tcp dport @admin_access accept
    limit rate 10/minute burst 10 packets log prefix "deny mgmt_to_dmz " group 1
    counter drop comment "deny mgmt_to_dmz"
  }
  chain mgmt_to_servers {
    ip saddr . tcp dport @admin_access accept
    limit rate 10/minute burst 10 packets log prefix "deny mgmt_to_servers " group 1
    counter drop comment "deny mgmt_to_servers"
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
    ct state invalid counter drop comment "deny invalid"
    ct state established,related accept
    iifgroup . oifgroup vmap @zones
    limit rate 10/minute burst 10 packets log prefix "deny no-pair " group 1
    counter drop comment "deny no-pair"
  }
}
NFT
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
