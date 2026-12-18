# Task 1, the cloud's half: what AWS builds when you create a site-to-site VPN connection on the
# transit gateway. A route-based tunnel: XFRM interface ipsec0 (if_id 42) in route table rt-shared,
# inside address 169.254.10.1/30, keyed by strongSwan (IKEv2, pre-shared key) with the customer gateway.
ip link show ipsec0 >/dev/null 2>&1 || ip link add ipsec0 type xfrm dev eth4 if_id 42
ip link set ipsec0 master rt-shared
ip addr replace 169.254.10.1/30 dev ipsec0
ip link set ipsec0 up
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/vpn.conf <<'CFG'
connections {
  vpn-onprem {
    version = 2
    local_addrs = 203.0.113.1
    remote_addrs = 203.0.113.2
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 203.0.113.1 }
    remote { auth = psk
             id = 203.0.113.2 }
    children {
      tunnel1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 42
        if_id_out = 42
        esp_proposals = aes256-sha256-modp2048
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
}
secrets {
  ike-onprem {
    id-1 = 203.0.113.1
    id-2 = 203.0.113.2
    secret = "pyite-lab-test-key-not-a-secret"
  }
}
CFG
pgrep -x charon >/dev/null || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); sleep 1; }
swanctl --load-all >/dev/null
