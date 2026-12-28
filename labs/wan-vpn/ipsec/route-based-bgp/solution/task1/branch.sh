# branch: the mirror image of hq. Replace the policy-based connection with a route-based one. An XFRM interface (ipsec0) carries
# interface ID 42; the child SA is bound to the same ID and protects 0.0.0.0/0, so whatever the
# routing table sends into ipsec0 is encrypted, and nothing else is.
rm -f /etc/swanctl/conf.d/hq.conf
swanctl --terminate --ike hq >/dev/null 2>&1
ip link add ipsec0 type xfrm dev eth2 if_id 42 2>/dev/null
ip addr replace 169.254.12.2/30 dev ipsec0
ip link set ipsec0 up
cat > /etc/swanctl/conf.d/hq-vti.conf <<'CONF'
connections {
  hq-vti {
    version = 2
    local_addrs = 203.0.113.2
    remote_addrs = 198.51.100.2
    proposals = aes256gcm16-prfsha256-ecp256
    if_id_in = 42
    if_id_out = 42
    local {
      auth = psk
      id = branch.example.net
    }
    remote {
      auth = psk
      id = hq.example.net
    }
    children {
      any {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        esp_proposals = aes256gcm16-ecp256
        start_action = start
      }
    }
  }
}
CONF
swanctl --load-all
