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
    IPv4_address 10.0.9.2
    IPv4_Destination_Address 10.0.9.1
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
  router_id fw-b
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
  priority 100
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
  priority 100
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
  priority 100
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
kill -HUP $(cat /run/keepalived/keepalived.pid)
