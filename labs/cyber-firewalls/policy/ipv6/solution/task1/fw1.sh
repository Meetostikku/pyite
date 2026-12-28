# One policy for both IP versions: table inet fw replaces table ip fw and the old table ip6 fw6
cat > /root/policy/fw1.nft <<'NFT'
#!/usr/sbin/nft -f
# fw1's policy, IPv4 and IPv6: the whole of table inet fw. Load with: nft -f /root/policy/fw1.nft
table ip fw
delete table ip fw
table ip6 fw6
delete table ip6 fw6
table inet fw
delete table inet fw
table inet fw {
  # Objects: who and what, named once, in each IP version
  set dmz_public {
    type ipv4_addr
    elements = { 192.168.2.10 }
  }
  set dmz_public6 {
    type ipv6_addr
    elements = { 2001:db8:2::10 }
  }
  set app_servers {
    type ipv4_addr
    flags interval
    elements = { 192.168.5.10-192.168.5.19 }
  }
  set app_servers6 {
    type ipv6_addr
    flags interval
    elements = { 2001:db8:5::10-2001:db8:5::19 }
  }
  set web_services {
    type inet_service
    elements = { 80, 443 }
  }
  set admin_access {
    type ipv4_addr . inet_service
    elements = { 192.168.6.10 . 22, 192.168.6.20 . 22 }
  }
  set admin_access6 {
    type ipv6_addr . inet_service
    elements = { 2001:db8:6::10 . 22, 2001:db8:6::20 . 22 }
  }

  chain outside_to_dmz {
    ip daddr @dmz_public tcp dport @web_services counter accept comment "R01 R02 public web site, owner web team"
    ip6 daddr @dmz_public6 tcp dport @web_services counter accept comment "R01 R02 public web site, owner web team"
    ip daddr @dmz_public udp dport 53 counter accept comment "R03 public DNS, owner netops"
    ip6 daddr @dmz_public6 udp dport 53 counter accept comment "R03 public DNS, owner netops"
    limit rate 10/minute burst 10 packets log prefix "deny outside_to_dmz " group 1
    counter drop comment "deny outside_to_dmz"
  }
  chain dmz_to_servers {
    ip saddr @dmz_public ip daddr @app_servers tcp dport 443 counter accept comment "R09 web calls the business app, owner app team"
    ip6 saddr @dmz_public6 ip6 daddr @app_servers6 tcp dport 443 counter accept comment "R09 web calls the business app, owner app team"
    limit rate 10/minute burst 10 packets log prefix "deny dmz_to_servers " group 1
    counter drop comment "deny dmz_to_servers"
  }
  chain staff_to_outside {
    tcp dport 443 counter accept comment "R06 staff browse, owner it-helpdesk"
    icmp type echo-request counter accept comment "R04 staff ping for troubleshooting, owner it-helpdesk"
    icmpv6 type echo-request counter accept comment "R04 staff ping for troubleshooting, owner it-helpdesk"
    limit rate 10/minute burst 10 packets log prefix "deny staff_to_outside " group 1
    counter drop comment "deny staff_to_outside"
  }
  chain staff_to_servers {
    ip daddr @app_servers tcp dport 8443 counter accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan"
    ip6 daddr @app_servers6 tcp dport 8443 counter accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan"
    ip daddr @app_servers tcp dport 443 counter accept comment "R05 staff use the business app, owner app team"
    ip6 daddr @app_servers6 tcp dport 443 counter accept comment "R05 staff use the business app, owner app team"
    limit rate 10/minute burst 10 packets log prefix "deny staff_to_servers " group 1
    counter drop comment "deny staff_to_servers"
  }
  chain guest_to_outside {
    tcp dport @web_services counter accept comment "R07 R08 guests browse, owner facilities"
    limit rate 10/minute burst 10 packets log prefix "deny guest_to_outside " group 1
    counter drop comment "deny guest_to_outside"
  }
  chain servers_to_outside {
    ip saddr @app_servers tcp dport 443 counter accept comment "R10 app updates, owner app team"
    ip6 saddr @app_servers6 tcp dport 443 counter accept comment "R10 app updates, owner app team"
    ip saddr @app_servers tcp dport 873 counter accept comment "from old fw: yearly archive sync to the records vault, every 1 January, owner records team"
    ip6 saddr @app_servers6 tcp dport 873 counter accept comment "from old fw: yearly archive sync to the records vault, every 1 January, owner records team"
    limit rate 10/minute burst 10 packets log prefix "deny servers_to_outside " group 1
    counter drop comment "deny servers_to_outside"
  }
  chain mgmt_to_dmz {
    ip saddr . tcp dport @admin_access counter accept comment "R11 administrators log in, owner ops"
    ip6 saddr . tcp dport @admin_access6 counter accept comment "R11 administrators log in, owner ops"
    udp dport 161 counter accept comment "SNMP polling from log1 every 5 minutes, owner ops"
    limit rate 10/minute burst 10 packets log prefix "deny mgmt_to_dmz " group 1
    counter drop comment "deny mgmt_to_dmz"
  }
  chain mgmt_to_servers {
    ip saddr . tcp dport @admin_access counter accept comment "R12 administrators log in, owner ops"
    ip6 saddr . tcp dport @admin_access6 counter accept comment "R12 administrators log in, owner ops"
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
    ct state established,related counter accept
    iifgroup . oifgroup vmap @zones
    limit rate 10/minute burst 10 packets log prefix "deny no-pair " group 1
    counter drop comment "deny no-pair"
  }
}
NFT
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
rm -f /root/policy/fw6.nft
