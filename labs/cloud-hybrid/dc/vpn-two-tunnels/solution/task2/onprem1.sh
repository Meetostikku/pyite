#!/bin/sh
# Task 2: both tunnels, from the downloaded configuration (vpn-config on ctl): one XFRM interface per tunnel,
# each with its inside address (the second of its /30), and one IKEv2 connection per tunnel
for t in 1 2; do
  ip link show tunnel$t >/dev/null 2>&1 || ip link add tunnel$t type xfrm dev eth$t if_id $((40 + t))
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
    secret = "kestrel-tunnel1-lab-only-9f2c"
  }
  ike-tunnel2 {
    id-1 = 198.51.100.10
    id-2 = 203.0.113.13
    secret = "kestrel-tunnel2-lab-only-4d7e"
  }
}
CFG
swanctl --stats >/dev/null 2>&1 || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); sleep 1; }
swanctl --load-all >/dev/null
