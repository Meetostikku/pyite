# fw-a: the site's edge firewall (outside, DMZ, transit), built by the site's contractor.
# eth1 outside (sw-out), eth2 DMZ (sw-dmz), eth3 transit to fw-core (sw-tr), eth9 the link to fw-b.
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
for i in eth1 eth2 eth3 eth9; do sysctl -qw net.ipv6.conf.$i.accept_ra=0; ip link set $i up; done
sysctl -qw net.ipv6.conf.eth9.disable_ipv6=1
ip addr add 203.0.113.2/24 dev eth1;   ip -6 addr add 2001:db8:ff::2/64 dev eth1 nodad
ip addr add 172.16.20.2/24 dev eth2;   ip -6 addr add 2001:db8:1:20::2/64 dev eth2 nodad
ip addr add 10.0.0.2/24 dev eth3;      ip -6 addr add 2001:db8:1::2/64 dev eth3 nodad
ip addr add 10.0.9.1/30 dev eth9
# The site's gateway addresses (the provider's next hop, the DMZ's and fw-core's gateway). For now fw-a
# simply owns them; the firewall-site-pair lab hands them to VRRP.
ip addr add 203.0.113.1/24 dev eth1;   ip -6 addr add 2001:db8:ff::1/64 dev eth1 nodad
ip addr add 172.16.20.1/24 dev eth2;   ip -6 addr add 2001:db8:1:20::1/64 dev eth2 nodad
ip addr add 10.0.0.1/24 dev eth3;      ip -6 addr add 2001:db8:1::1/64 dev eth3 nodad
ip route add default via 203.0.113.254
ip -6 route add default via 2001:db8:ff::fe
ip route add 10.0.0.0/8 via 10.0.0.4
for p in 2001:db8:1:100::/56 2001:db8:1:200::/56 2001:db8:1:900::/56; do ip -6 route add $p via 2001:db8:1::4; done
# The public block: nothing is published yet, so addresses in it go nowhere instead of back to inet.
ip route add blackhole 192.0.2.0/24
# A quick source NAT someone added so the inside could reach the Internet. No filtering at all.
nft -f - <<'NFT'
table ip quicknat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth1" masquerade
  }
}
NFT

# ---- built from the plan (the firewall-site series, every step)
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
# Task 2: egress filtering: only the DMZ's DNS server and web proxy reach the Internet, from 192.0.2.1
cat > /etc/fw/site.d/20-egress.nft <<'NFT'
# The DMZ's way out: dns1 for DNS, proxy1 for the web. Nothing else leaves the site.
table inet site {
  chain dmz_to_outside {
    ip saddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 172.16.20.12 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:20::12 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:20::10 accept
  }
}
table ip site_nat {
  chain postrouting {
    oifname "eth1" ip saddr 172.16.20.0/24 snat to 192.0.2.1
  }
}
NFT
nft -f /etc/fw/site.nft
# Task 3: anti-spoofing: drop packets from the Internet that claim an inside, private or own source address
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
nft -f /etc/fw/site.nft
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
# Task 2: state sync: conntrackd on the pair link, a notify script for keepalived, and no mid-stream pickup
sysctl -qw net.netfilter.nf_conntrack_tcp_loose=0
cat > /etc/fw/site.d/45-sync.nft <<'NFT'
# The pair link carries the state sync (conntrackd, UDP 3780) and nothing else
table inet site {
  chain input {
    iifname "eth9" ip saddr { 10.0.9.1, 10.0.9.2 } udp dport 3780 accept
  }
}
NFT
nft -f /etc/fw/site.nft
mkdir -p /etc/conntrackd
cat > /etc/conntrackd/conntrackd.conf <<'CTD'
# conntrackd: copy the connection-tracking table to the other firewall over the pair link (eth9)
Sync {
  Mode FTFW {
  }
  UDP {
    IPv4_address 10.0.9.1
    IPv4_Destination_Address 10.0.9.2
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
      IPv4_address 203.0.113.1
      IPv4_address 203.0.113.2
      IPv4_address 203.0.113.3
      IPv4_address 172.16.20.1
      IPv4_address 172.16.20.2
      IPv4_address 172.16.20.3
      IPv4_address 10.0.0.1
      IPv4_address 10.0.0.2
      IPv4_address 10.0.0.3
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
  fault)   $c -t ;;                        # reset the kernel table's timeouts (PurgeTimeout), so stale entries age out
esac >> /var/log/ha-notify.log 2>&1
SH
chmod 755 /usr/local/bin/ha-notify
pgrep -x conntrackd >/dev/null || { rm -f /var/lock/conntrackd.lock /var/run/conntrackd.ctl; conntrackd -C /etc/conntrackd/conntrackd.conf -d; }
# keepalived runs the notify script on every change of state of the group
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
  notify_master "/usr/local/bin/ha-notify primary"
  notify_backup "/usr/local/bin/ha-notify backup"
  notify_fault "/usr/local/bin/ha-notify fault"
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
keepalived -D
# Task 2: the edge firewalls answer management (tcp/22) from admin1 only (the same file on fw-a and fw-b)
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from admin1, the jump host, only
table inet site {
  chain input {
    iifname "eth3" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth3" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
}
NFT
nft -f /etc/fw/site.nft
# Task 1: log every packet the rule set drops, and send the lines to log1 over TCP (the same on fw-a and fw-b)
# ulogd reads the firewall's log group 1 and writes each packet as one syslog line (facility local1)
cat > /etc/fw/ulogd.conf <<'U'
[global]
logfile="/var/log/ulogd.log"
loglevel=5
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_filter_PRINTPKT.so"
plugin="/usr/lib/ulogd/ulogd_output_SYSLOG.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,print1:PRINTPKT,sys1:SYSLOG
[log1]
group=1
[sys1]
facility=LOG_LOCAL1
level=LOG_NOTICE
U
# rsyslog sends those lines to log1 over TCP, and queues them in memory while log1 can't be reached
mkdir -p /etc/rsyslog.d
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
printf '%s\n' 'global(libcapng.enable="off")' > /etc/rsyslog.d/00-capabilities.conf
cat > /etc/rsyslog.d/to-log1.conf <<'R'
local1.* action(type="omfwd" target="10.9.20.10" port="514" protocol="tcp"
                queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
R
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
pgrep -x ulogd >/dev/null || ulogd -d -c /etc/fw/ulogd.conf
# The last rule of input and forward: whatever reaches it is about to be dropped by the policy
cat > /etc/fw/site.d/50-log.nft <<'NFT'
table inet site {
  chain input {
    limit rate 20/second burst 40 packets log prefix "DROP input " group 1
  }
  chain forward {
    limit rate 20/second burst 40 packets log prefix "DROP forward " group 1
  }
}
NFT
nft -f /etc/fw/site.nft
# Task 2: an inline IPS on the DMZ path: Suricata reads every packet between the Internet and the DMZ from
# netfilter queue 0 and gives each a verdict. No bypass: if Suricata stops, that traffic stops (fail closed).
mkdir -p /etc/suricata/site /var/log/suricata
cat > /etc/suricata/site/site.rules <<'R'
# The site's own IPS rules (no downloaded rule sets: the lab has no Internet)
drop http any any -> any any (msg:"SITE path traversal in a URI"; flow:to_server,established; http.uri.raw; content:"../"; sid:1000001; rev:1;)
R
if ! pgrep -x suricata >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -D -q 0 -S /etc/suricata/site/site.rules -l /var/log/suricata --pidfile /var/run/suricata.pid
fi
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
cat > /etc/fw/site.d/60-ips.nft <<'NFT'
# After the filter (priority + 10): what the filter accepted between outside and the DMZ goes to queue 0
table inet site {
  chain ips {
    type filter hook forward priority filter + 10; policy accept;
    meta nfproto ipv4 iifname "eth1" oifname "eth2" queue num 0
    meta nfproto ipv4 iifname "eth2" oifname "eth1" queue num 0
  }
}
NFT
nft -f /etc/fw/site.nft
