#!/bin/sh
# onprem1: forwarding on, the management default route off, then the VPN's customer side: one XFRM interface per
# tunnel with its inside address, one IKEv2 connection per tunnel (the keys are the lab's, from the map on api),
# TCP's segment size clamped on both tunnels, and the data center's own addresses translated to the uplink's when
# they go to the Internet (pubdns), not into the tunnels.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
for p in eth1 eth2 eth3; do ip link set "$p" mtu 1500 up 2>/dev/null; done
for t in 1 2; do
  ip link show tunnel$t >/dev/null 2>&1 || ip link add tunnel$t type xfrm dev eth1 if_id $((40 + t))
  ip link set tunnel$t mtu 1500 up
done
ip addr replace 169.254.10.2/30 dev tunnel1
ip addr replace 169.254.10.6/30 dev tunnel2
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/cloud.conf <<'CFG'
connections {
  tunnel1 {
    version = 2
    local_addrs = 198.51.100.10
    remote_addrs = 203.0.113.11
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 198.51.100.10 }
    remote { auth = psk
             id = 203.0.113.11 }
    children {
      tunnel1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 41
        if_id_out = 41
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
  tunnel2 {
    version = 2
    local_addrs = 198.51.100.10
    remote_addrs = 203.0.113.13
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 198.51.100.10 }
    remote { auth = psk
             id = 203.0.113.13 }
    children {
      tunnel2 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 42
        if_id_out = 42
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
}
secrets {
  ike-tunnel1 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.11
    secret = "kestrel-dns-tunnel1-lab-only-3b8a"
  }
  ike-tunnel2 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.13
    secret = "kestrel-dns-tunnel2-lab-only-7e1d"
  }
}
CFG
(/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
# swanctl retries until charon is listening; the cloud's end appears when cloudsync has built it
(for i in $(seq 1 120); do swanctl --load-all >/dev/null 2>&1 && break; sleep 2; done) &
nft add table inet mss
nft 'add chain inet mss forward { type filter hook forward priority mangle; policy accept; }'
nft add rule inet mss forward oifname '"tunnel1"' tcp flags syn tcp option maxseg size set 1398
nft add rule inet mss forward oifname '"tunnel2"' tcp flags syn tcp option maxseg size set 1398
nft add table ip nat
nft 'add chain ip nat postrouting { type nat hook postrouting priority srcnat; policy accept; }'
nft add rule ip nat postrouting oifname '"eth1"' ip saddr 192.168.0.0/16 snat to 198.51.100.10
