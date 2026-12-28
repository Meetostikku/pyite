#!/bin/sh
# azgw: Azure's VPN gateway, instance 0, as the series cloud-multicloud-net leaves it (cloud-to-cloud and mtu-path):
# forwarding on, the management default route off, one XFRM interface per tunnel with Azure's BGP address (the
# second of each /30), one IKEv2 connection per tunnel with its own key, and TCP's maximum segment size clamped to
# 1360 on SYNs entering and leaving by either tunnel, as Microsoft documents for IPv4 over the Internet.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
for p in eth1 eth2 eth3; do ip link set "$p" mtu 1500 up; done

for t in 1 2; do
  ip link show aws$t >/dev/null 2>&1 || ip link add aws$t type xfrm dev eth1 if_id $((50 + t))
  ip link set aws$t mtu 1500 up
done
ip addr replace 169.254.21.2/30 dev aws1
ip addr replace 169.254.22.2/30 dev aws2

mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/aws.conf <<'CFG'
connections {
  aws1 {
    version = 2
    local_addrs = 192.0.2.10
    remote_addrs = 203.0.113.21
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 192.0.2.10 }
    remote { auth = psk
             id = 203.0.113.21 }
    children {
      aws1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 51
        if_id_out = 51
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
    keyingtries = 0
  }
  aws2 {
    version = 2
    local_addrs = 192.0.2.10
    remote_addrs = 203.0.113.23
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 192.0.2.10 }
    remote { auth = psk
             id = 203.0.113.23 }
    children {
      aws2 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 52
        if_id_out = 52
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
    keyingtries = 0
  }
}
secrets {
  ike-aws1 {
    id-1 = 192.0.2.10
    id-2 = 203.0.113.21
    secret = "kestrel-azure1-lab-only-6c1a"
  }
  ike-aws2 {
    id-1 = 192.0.2.10
    id-2 = 203.0.113.23
    secret = "kestrel-azure2-lab-only-2f9d"
  }
}
CFG
swanctl --stats >/dev/null 2>&1 || (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
for i in $(seq 20); do swanctl --stats >/dev/null 2>&1 && break; sleep 0.5; done
swanctl --load-all >/dev/null

nft add table inet azure-mss 2>/dev/null
nft 'add chain inet azure-mss forward { type filter hook forward priority mangle; policy accept; }' 2>/dev/null
nft flush chain inet azure-mss forward
nft add rule inet azure-mss forward iifname '{ "aws1", "aws2" }' tcp flags syn tcp option maxseg size set 1360
nft add rule inet azure-mss forward oifname '{ "aws1", "aws2" }' tcp flags syn tcp option maxseg size set 1360

# The AWS side's end of each tunnel exists only once ctl has applied the VPN, and azgw keeps trying (keyingtries =
# 0). A BGP session that gave up meanwhile waits for its connect retry timer: start it again once its tunnel is up.
(
  for i in $(seq 120); do
    sleep 5
    n=0
    for nb in 169.254.21.1 169.254.22.1; do
      st=$(vtysh -c "show bgp neighbors $nb json" 2>/dev/null | grep -o '"bgpState":"[A-Za-z]*"')
      case "$st" in
        *Established*) n=$((n + 1)) ;;
        *Active*|*Connect*|*Idle*) ping -c 1 -W 1 "$nb" >/dev/null 2>&1 && vtysh -c "clear ip bgp $nb" >/dev/null 2>&1 ;;
      esac
    done
    [ "$n" = 2 ] && break
  done
) </dev/null >/dev/null 2>&1 &
