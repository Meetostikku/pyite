#!/bin/sh
# onprem1: the data center's VPN router, as the series cloud-hybrid-dc leaves it. Forwarding on, the management
# default route off, and the VPN's two tunnels: one XFRM interface per tunnel with its inside address, strongSwan
# (IKEv2) with the downloaded configuration, dead peer detection after 2 s with a restart for ever and a hook
# that takes the tunnel interface down with its child SA, and TCP's segment size clamped on both tunnels.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
for p in eth1 eth2 eth3 eth4; do ip link set "$p" mtu 1500 up 2>/dev/null; done

for t in 1 2; do
  ip link show tunnel$t >/dev/null 2>&1 || ip link add tunnel$t type xfrm dev eth$t if_id $((40 + t))
  ip link set tunnel$t mtu 1500 up
done
ip addr replace 169.254.10.2/30 dev tunnel1
ip addr replace 169.254.10.6/30 dev tunnel2

mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
cat > /etc/swanctl/tunnel-updown.sh <<'SH'
#!/bin/sh
case "$PLUTO_VERB" in
  up-client) ip link set "$PLUTO_CONNECTION" up ;;
  down-client) ip link set "$PLUTO_CONNECTION" down ;;
esac
SH
chmod 755 /etc/swanctl/tunnel-updown.sh
printf 'charon {\n  install_routes = no\n  user = root\n  retransmit_timeout = 1\n  retransmit_base = 1\n  retransmit_tries = 2\n}\n' \
  > /etc/strongswan.d/pyite.conf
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
        updown = /etc/swanctl/tunnel-updown.sh
      }
    }
    dpd_delay = 2s
    keyingtries = 0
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
        updown = /etc/swanctl/tunnel-updown.sh
      }
    }
    dpd_delay = 2s
    keyingtries = 0
  }
}
secrets {
  ike-tunnel1 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.11
    secret = "kestrel-tunnel1-lab-only-9f2c"
  }
  ike-tunnel2 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.13
    secret = "kestrel-tunnel2-lab-only-4d7e"
  }
}
CFG
swanctl --stats >/dev/null 2>&1 || (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
for i in $(seq 20); do swanctl --stats >/dev/null 2>&1 && break; sleep 0.5; done
swanctl --load-all >/dev/null

# TCP's maximum segment size on SYNs leaving by either tunnel
nft add table inet mss 2>/dev/null
nft 'add chain inet mss forward { type filter hook forward priority mangle; policy accept; }' 2>/dev/null
nft flush chain inet mss forward
nft add rule inet mss forward oifname '"tunnel1"' tcp flags syn tcp option maxseg size set 1398
nft add rule inet mss forward oifname '"tunnel2"' tcp flags syn tcp option maxseg size set 1398

# The cloud's end of each tunnel exists only once the VPN is applied on ctl, and onprem1 keeps trying (keyingtries
# = 0). A BGP session that gave up meanwhile waits for its connect retry timer: start it again once its tunnel is up.
(
  for i in $(seq 120); do
    sleep 5
    n=0
    for nb in 169.254.10.1 169.254.10.5; do
      st=$(vtysh -c "show bgp neighbors $nb json" 2>/dev/null | grep -o '"bgpState":"[A-Za-z]*"')
      case "$st" in
        *Established*) n=$((n + 1)) ;;
        *Active*|*Connect*|*Idle*) ping -c 1 -W 1 "$nb" >/dev/null 2>&1 && vtysh -c "clear ip bgp $nb" >/dev/null 2>&1 ;;
      esac
    done
    [ "$n" = 2 ] && break
  done
) </dev/null >/dev/null 2>&1 &
