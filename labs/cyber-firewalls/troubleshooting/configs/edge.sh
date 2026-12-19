# fw-a and fw-b: the site's edge pair, as the firewall-site series built it (trimmed: no egress, no logging).
# eth1 outside (sw-out), eth2 DMZ (sw-dmz), eth3 transit to fw-core (sw-tr), eth9 the pair link.
# Both firewalls run this file; only the addresses, the VRRP priority and the sync peer differ.
h=$(cat /etc/hostname)
case "$h" in
  fw-a) n=2; me=10.0.9.1; peer=10.0.9.2; prio=150 ;;
  *)    n=3; me=10.0.9.2; peer=10.0.9.1; prio=100 ;;
esac
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1 net.netfilter.nf_conntrack_tcp_loose=0
for i in eth1 eth2 eth3 eth9; do sysctl -qw net.ipv6.conf.$i.accept_ra=0; ip link set $i up; done
sysctl -qw net.ipv6.conf.eth9.disable_ipv6=1
ip addr add 203.0.113.$n/24 dev eth1;   ip -6 addr add 2001:db8:ff::$n/64 dev eth1 nodad
ip addr add 172.16.20.$n/24 dev eth2;   ip -6 addr add 2001:db8:1:20::$n/64 dev eth2 nodad
ip addr add 10.0.0.$n/24 dev eth3;      ip -6 addr add 2001:db8:1::$n/64 dev eth3 nodad
ip addr add $me/30 dev eth9
ip route add default via 203.0.113.254
ip -6 route add default via 2001:db8:ff::fe
ip route add 10.0.0.0/8 via 10.0.0.4
ip -6 route add 2001:db8:1:100::/56 via 2001:db8:1::4
ip -6 route add 2001:db8:1:200::/56 via 2001:db8:1::4
ip -6 route add 2001:db8:1:900::/56 via 2001:db8:1::4
ip route add blackhole 192.0.2.0/24

# ---- the rule set: the same files on both firewalls
mkdir -p /etc/fw/site.d
cat > /etc/fw/site.nft <<'NFT'
#!/usr/sbin/nft -f
# The site's edge rule set, the same on fw-a and fw-b. Each table is deleted and built again from the
# parts in site.d (in name order), so loading this file twice gives the same result.
table inet site
delete table inet site
table ip site_nat
delete table ip site_nat
include "/etc/fw/site.d/*.nft"
NFT
cat > /etc/fw/site.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 outside, eth2 dmz, eth3 transit (to fw-core and the inside zones)
table inet site {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid counter drop
    meta l4proto ipv6-icmp accept
    iifname { "eth2", "eth3" } icmp type echo-request accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid counter drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth1" . "eth2" : jump outside_to_dmz,
      "eth3" . "eth2" : jump inside_to_dmz
    }
  }

  # The Internet reaches the web site only
  chain outside_to_dmz {
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
  }

  # Staff reach the web site; admin1 manages web1
  chain inside_to_dmz {
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip saddr 10.9.10.10 ip daddr 172.16.20.10 tcp dport 22 accept
    ip6 saddr 2001:db8:1:910::10 ip6 daddr 2001:db8:1:20::10 tcp dport 22 accept
  }
}

# Destination NAT: the site's public address leads to web1
table ip site_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth1" ip daddr 192.0.2.80 tcp dport { 80, 443 } dnat to 172.16.20.10
  }
}
NFT
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from admin1, the jump host, only
table inet site {
  chain input {
    iifname "eth3" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth3" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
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
cat > /etc/fw/site.d/45-sync.nft <<'NFT'
# The pair link carries the state sync (conntrackd, UDP 3780) and nothing else
table inet site {
  chain input {
    iifname "eth9" ip saddr { 10.0.9.1, 10.0.9.2 } udp dport 3780 accept
  }
}
NFT
cat > /etc/fw/site.d/60-ips.nft <<'NFT'
# After the filter (priority + 10): what the filter accepted between outside and the DMZ goes to queue 0,
# where Suricata gives each packet a verdict
table inet site {
  chain ips {
    type filter hook forward priority filter + 10; policy accept;
    iifname "eth1" oifname "eth2" queue num 0
    iifname "eth2" oifname "eth1" queue num 0
  }
}
NFT
# Last in name order: a counter for what reaches the end of forward and input (the policy then drops it)
cat > /etc/fw/site.d/90-policy-counters.nft <<'NFT'
table inet site {
  chain input {
    counter comment "dropped by policy"
  }
  chain forward {
    counter comment "dropped by policy"
  }
}
NFT

# ---- the IPS: Suricata inline, reading queue 0 (started before the queue rule, which would drop without it)
mkdir -p /etc/suricata/site /var/log/suricata
cat > /etc/suricata/site/site.rules <<'R'
# The site's own IPS rules (no downloaded rule sets: the lab has no Internet)
drop http any any -> any any (msg:"SITE path traversal in a URI"; flow:to_server,established; http.uri.raw; content:"../"; sid:1000001; rev:1;)
R
mkdir -p /usr/local/sbin
cat > /usr/local/sbin/ips-rule-update <<'SH'
#!/bin/sh
# ips-rule-update: the nightly IPS rule update (root's crontab: 02:00). Suricata is stopped, the new rule
# files are fetched and checked with suricata -T, and Suricata is started again with them.
# The lab has no Internet: a fixed 20 s pause stands in for fetching the rule archive.
log=/var/log/ips-update.log
say() { echo "$(date '+%F %T') $*" >> $log; }
say "rule update: stopping suricata"
[ -f /var/run/suricata.pid ] && kill "$(cat /var/run/suricata.pid)" 2>/dev/null
while pgrep -x suricata >/dev/null; do sleep 0.2; done
rm -f /var/run/suricata.pid
say "rule update: fetching the new rules"
sleep 20
say "rule update: testing the new rules"
suricata -T -S /etc/suricata/site/site.rules -l /tmp >> $log 2>&1 && say "rule update: rules ok"
: > /var/log/suricata/suricata.log
suricata -D -q 0 -S /etc/suricata/site/site.rules -l /var/log/suricata --pidfile /var/run/suricata.pid
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
say "rule update: suricata running again"
SH
chmod 755 /usr/local/sbin/ips-rule-update
mkdir -p /etc/crontabs
echo "0 2 * * * /usr/local/sbin/ips-rule-update" > /etc/crontabs/root
pgrep -x crond >/dev/null || crond
if ! pgrep -x suricata >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -D -q 0 -S /etc/suricata/site/site.rules -l /var/log/suricata --pidfile /var/run/suricata.pid
fi
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
nft -f /etc/fw/site.nft

# ---- state sync: conntrackd copies the connection table to the other firewall over eth9
mkdir -p /etc/conntrackd
cat > /etc/conntrackd/conntrackd.conf <<CTD
# conntrackd: copy the connection-tracking table to the other firewall over the pair link (eth9)
Sync {
  Mode FTFW {
  }
  UDP {
    IPv4_address $me
    IPv4_Destination_Address $peer
    Port 3780
    Interface eth9
    Checksum on
  }
}
General {
  HashSize 8192
  HashLimit 65535
  LogFile /var/log/conntrackd.log
  LockFile /var/lock/conntrackd.lock
  UNIX {
    Path /var/run/conntrackd.ctl
  }
  NetlinkBufferSize 2097152
  NetlinkBufferSizeMaxGrowth 8388608
  # Copy only what the pair forwards: not the firewalls' own traffic, not the pair link itself
  Filter From Userspace {
    Protocol Accept {
      TCP
      UDP
    }
    Address Ignore {
      IPv4_address 127.0.0.1
      IPv4_address 10.0.9.0/30
      IPv4_address 10.0.0.0/8
      IPv4_address 203.0.113.1
      IPv4_address 203.0.113.2
      IPv4_address 203.0.113.3
      IPv4_address 172.16.20.1
      IPv4_address 172.16.20.2
      IPv4_address 172.16.20.3
      IPv6_address ::1
      IPv6_address 2001:db8:ff::1
      IPv6_address 2001:db8:ff::2
      IPv6_address 2001:db8:ff::3
      IPv6_address 2001:db8:1:20::1
      IPv6_address 2001:db8:1:20::2
      IPv6_address 2001:db8:1:20::3
      IPv6_address 2001:db8:1::1
      IPv6_address 2001:db8:1::2
      IPv6_address 2001:db8:1::3
    }
  }
}
CTD
cat > /usr/local/bin/ha-notify <<'SH'
#!/bin/sh
# ha-notify primary|backup|fault: keepalived runs it when the pair changes state
# (after conntrack-tools' doc/sync/primary-backup.sh)
echo "$(date '+%F %T') $1" >> /var/log/ha-events
echo "$1" > /run/ha-state
c="conntrackd -C /etc/conntrackd/conntrackd.conf"
[ -S /var/run/conntrackd.ctl ] || exit 0
case "$1" in
  primary) $c -c; $c -f; $c -R; $c -B ;;   # commit the peer's connections to the kernel, then resync
  backup)  $c -n ;;                        # ask the primary for a full copy of its table
  fault)   $c -t ;;                        # shorten the kernel table's timeouts, so stale entries age out
esac >> /var/log/ha-notify.log 2>&1
SH
chmod 755 /usr/local/bin/ha-notify
pgrep -x conntrackd >/dev/null || { rm -f /var/lock/conntrackd.lock /var/run/conntrackd.ctl; conntrackd -C /etc/conntrackd/conntrackd.conf -d; }

# ---- VRRP: the three gateway addresses move together (keepalived, started after conntrackd)
mkdir -p /etc/keepalived
cat > /etc/keepalived/keepalived.conf <<KA
global_defs {
  router_id $h
  script_user root
  enable_script_security
}
vrrp_sync_group EDGE {
  group {
    OUTSIDE
    DMZ
    TRANSIT
  }
  notify_master "/usr/local/bin/ha-notify primary"
  notify_backup "/usr/local/bin/ha-notify backup"
  notify_fault "/usr/local/bin/ha-notify fault"
}
vrrp_instance OUTSIDE {
  state BACKUP
  interface eth1
  virtual_router_id 11
  priority $prio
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
  priority $prio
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
  priority $prio
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
pgrep -x keepalived >/dev/null || keepalived -D
true
