#!/bin/sh
# onprem: the data center's VPN router. Forwarding on, the management default route off, and the data center's
# networks on a dummy interface: the LAN 192.168.10.1/24, and 10.3.1.10/24, the old services server that has
# moved to vpc-shared but still answers here until the data center's change window.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip link set eth1 mtu 1500 up
ip link add lan0 type dummy 2>/dev/null
ip link set lan0 up
ip addr replace 192.168.10.1/24 dev lan0
ip addr replace 10.3.1.10/24 dev lan0
# the tunnels toward the cloud, as cloud-hybrid built them: one XFRM interface per tunnel, both over eth1
for t in 1 2; do
  ip link show tunnel$t >/dev/null 2>&1 || ip link add tunnel$t type xfrm dev eth1 if_id $((40 + t))
  ip link set tunnel$t mtu 1500 up
done
ip addr replace 169.254.10.2/30 dev tunnel1
ip addr replace 169.254.10.6/30 dev tunnel2
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
for t in 1 2; do
  case $t in 1) cloud=203.0.113.2; key=pellmoor-tunnel1-lab-only-61b0 ;; 2) cloud=203.0.113.3; key=pellmoor-tunnel2-lab-only-c37e ;; esac
  cat > /etc/swanctl/conf.d/tunnel$t.conf <<CFG
connections {
  tunnel$t {
    version = 2
    local_addrs = 198.51.100.10
    remote_addrs = $cloud
    proposals = aes256-sha256-modp2048
    keyingtries = 0
    local { auth = psk
            id = 198.51.100.10 }
    remote { auth = psk
             id = $cloud }
    children {
      tunnel$t {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = $((40 + t))
        if_id_out = $((40 + t))
        esp_proposals = aes256-sha256-modp2048
        start_action = start
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
}
secrets {
  ike-tunnel$t {
    id-1 = 198.51.100.10
    id-2 = $cloud
    secret = "$key"
  }
}
CFG
done
(/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
for i in 1 2 3 4 5; do timeout 3 swanctl --stats >/dev/null 2>&1 && break; sleep 1; done
timeout 20 swanctl --load-all >/dev/null 2>&1
