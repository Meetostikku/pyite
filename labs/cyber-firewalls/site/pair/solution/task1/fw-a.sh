# Task 1: VRRP for the three gateway addresses (keepalived), and the pair rule in the shared rule set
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
# The gateway addresses now belong to VRRP: fw-a stops owning them by hand (only before keepalived runs)
if ! pgrep -x keepalived >/dev/null; then
  for a in 203.0.113.1/24:eth1 172.16.20.1/24:eth2 10.0.0.1/24:eth3 2001:db8:ff::1/64:eth1 2001:db8:1:20::1/64:eth2 2001:db8:1::1/64:eth3; do
    ip addr del "${a%:*}" dev "${a##*:}" 2>/dev/null
  done
fi
mkdir -p /etc/keepalived
cat > /etc/keepalived/keepalived.conf <<'KA'
global_defs {
  router_id fw-a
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
  priority 150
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
  priority 150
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
  priority 150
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
