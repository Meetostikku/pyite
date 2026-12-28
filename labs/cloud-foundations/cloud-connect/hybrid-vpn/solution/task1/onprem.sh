# Task 1, the customer half: the customer gateway in your data center, configured from the file AWS
# lets you download for the VPN connection. Same tunnel, mirror image, and onprem starts it.
# Inside address 169.254.10.2/30.
ip link show ipsec0 >/dev/null 2>&1 || ip link add ipsec0 type xfrm dev eth1 if_id 42
# (no VRF on this side)
ip addr replace 169.254.10.2/30 dev ipsec0
ip link set ipsec0 up
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/vpn.conf <<'CFG'
connections {
  vpn-cloud {
    version = 2
    local_addrs = 203.0.113.2
    remote_addrs = 203.0.113.1
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 203.0.113.2 }
    remote { auth = psk
             id = 203.0.113.1 }
    children {
      tunnel1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 42
        if_id_out = 42
        esp_proposals = aes256-sha256-modp2048
        dpd_action = restart
        start_action = start
      }
    }
    dpd_delay = 10s
  }
}
secrets {
  ike-cloud {
    id-1 = 203.0.113.1
    id-2 = 203.0.113.2
    secret = "pyite-lab-test-key-not-a-secret"
  }
}
CFG
pgrep -x charon >/dev/null || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); sleep 1; }
swanctl --load-all >/dev/null
