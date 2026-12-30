# fw-core: the internal segmentation firewall. It starts as a plain router: every path is open.
# eth1 transit (sw-tr), eth2 staff, eth3 guest, eth4 app, eth5 db, eth6 admin1, eth7 log1, eth8 int-assessor.
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
n=0
for spec in eth1:10.0.0.4/24:2001:db8:1::4/64 eth2:10.1.10.1/24:2001:db8:1:110::1/64 \
            eth3:10.1.20.1/24:2001:db8:1:120::1/64 eth4:10.2.10.1/24:2001:db8:1:210::1/64 \
            eth5:10.2.20.1/24:2001:db8:1:220::1/64 eth6:10.9.10.1/24:2001:db8:1:910::1/64 \
            eth7:10.9.20.1/24:2001:db8:1:920::1/64 eth8:10.9.30.1/24:2001:db8:1:930::1/64; do
  i=${spec%%:*}; rest=${spec#*:}; a4=${rest%%:*}; a6=${rest#*:}
  sysctl -qw net.ipv6.conf.$i.accept_ra=0
  ip link set $i up
  ip addr add $a4 dev $i
  ip -6 addr add $a6 dev $i nodad
done
ip route add default via 10.0.0.1
ip -6 route add default via 2001:db8:1::1

# ---- built from the plan (the firewall-site series, every step)
# Task 1: fw-core's zones: users and servers get the planned flows only, and IPv6 type 0 routing headers are dropped
mkdir -p /etc/fw/core.d
cat > /etc/fw/core.nft <<'NFT'
#!/usr/sbin/nft -f
# fw-core's rule set, built from the parts in core.d (in name order)
table inet core
delete table inet core
include "/etc/fw/core.d/*.nft"
NFT
cat > /etc/fw/core.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 transit (the edge, the DMZ and the Internet behind it), eth2 staff, eth3 guest,
# eth4 app, eth5 db, eth6 admin1, eth7 log1, eth8 int-assessor (eth6-eth8 are the mgmt zone)
table inet core {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto ipv6-icmp accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth2" . "eth1" : jump staff_to_edge,
      "eth3" . "eth1" : jump guest_to_edge,
      "eth2" . "eth4" : jump staff_to_app,
      "eth4" . "eth5" : jump app_to_db,
      "eth1" . "eth7" : jump edge_to_log
    }
  }

  # Staff use the proxy, the company web site and DNS in the DMZ
  chain staff_to_edge {
    ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
  }
  # Guests get the proxy, nothing else
  chain guest_to_edge {
    ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
  }
  chain staff_to_app {
    ip daddr 10.2.10.10 accept
    ip6 daddr 2001:db8:1:210::10 accept
  }
  chain app_to_db {
    ip saddr 10.2.10.10 ip daddr 10.2.20.10 tcp dport 5432 accept
    ip6 saddr 2001:db8:1:210::10 ip6 daddr 2001:db8:1:220::10 tcp dport 5432 accept
  }
  # The edge firewalls send their logs to log1
  chain edge_to_log {
    ip saddr { 10.0.0.1, 10.0.0.2, 10.0.0.3 } ip daddr 10.9.20.10 tcp dport 514 accept
    ip6 saddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3 } ip6 daddr 2001:db8:1:920::10 tcp dport 514 accept
  }
}
NFT
nft -f /etc/fw/core.nft
# Task 2: management: admin1 alone reaches tcp/22 on the firewalls and servers; nothing else leaves the mgmt zone
cat > /etc/fw/core.d/20-mgmt.nft <<'NFT'
# admin1 (the jump host) manages everything over tcp/22; the rest of the mgmt zone gets nothing
table inet core {
  chain input {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
  chain forward {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 jump admin_ssh
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 jump admin_ssh
  }
  chain admin_ssh {
    ip daddr { 10.0.0.1, 10.0.0.2, 10.0.0.3, 172.16.20.10, 172.16.20.11, 172.16.20.12, 10.2.10.10, 10.2.20.10, 10.9.20.10 } accept
    ip6 daddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3, 2001:db8:1:20::10, 2001:db8:1:20::11, 2001:db8:1:20::12,
                2001:db8:1:210::10, 2001:db8:1:220::10, 2001:db8:1:920::10 } accept
  }
}
NFT
nft -f /etc/fw/core.nft
# Task 1: fw-core logs what it drops and sends the lines to log1 over TCP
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
local1.* action(type="omfwd" target="10.9.20.10" port="514" protocol="udp"
                queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
R
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
pgrep -x ulogd >/dev/null || ulogd -d -c /etc/fw/ulogd.conf
cat > /etc/fw/core.d/50-log.nft <<'NFT'
table inet core {
  chain input {
    limit rate 20/second burst 40 packets log prefix "DROP input " group 1
  }
  chain forward {
    limit rate 20/second burst 40 packets log prefix "DROP forward " group 1
  }
}
NFT
nft -f /etc/fw/core.nft
