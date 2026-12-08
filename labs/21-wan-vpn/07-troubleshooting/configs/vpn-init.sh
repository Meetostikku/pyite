# The company's VPN gateways as they are running this morning. strongSwan (charon) speaks IKEv2,
# the kernel's XFRM framework encrypts, WireGuard serves remote workers. Keys are lab-only test values.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
host=$(hostname)
if [ "$host" != laptop ]; then
  sed -i 's/^\( *load = \)yes/\1no/' /etc/strongswan.d/charon/bypass-lan.conf
  # eth0 is containerlab's management network, not part of the lab: keep charon off it, or MOBIKE
  # advertises eth0's address and moves the tunnel there when the real path fails (Gitea #131)
  cat > /etc/strongswan.d/pyite-mgmt.conf <<'CONF'
  charon {
    interfaces_ignore = eth0
  }
CONF
  cat > /etc/strongswan.d/pyite-log.conf <<'CONF'
charon {
  filelog {
    charon {
      path = /var/log/charon.log
      time_format = %b %e %T
      flush_line = yes
      default = 1
      ike = 1
      cfg = 1
    }
  }
}
CONF
fi
mkdir -p /etc/wireguard && chmod 700 /etc/wireguard
case "$host" in
  hq)
    me=198.51.100.2 peer=203.0.113.2 myid=hq.example.net peerid=branch.example.net tun=169.254.12.1
    prop=aes256gcm16-prfsha256-ecp256 if_in=42 if_out=42
    (umask 077; echo oMmna8+MGnDs3zKmX7m1nSHXFnNYw2SdBzHldJJR5nA= > /etc/wireguard/private.key)
    ip link add wg0 type wireguard
    wg set wg0 listen-port 51820 private-key /etc/wireguard/private.key \
      peer hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs= allowed-ips 10.99.0.3/32
    ip addr add 10.99.0.1/24 dev wg0
    ip link set wg0 up ;;
  branch)
    me=203.0.113.2 peer=198.51.100.2 myid=branch.example.net peerid=hq.example.net tun=169.254.12.2
    prop=aes128gcm16-prfsha256-modp2048 if_in=42 if_out=24 ;;
  laptop)
    (umask 077; echo KGTYS6XmXWwf+ggbMHIWjPRDUjZ3pbDCn2JWvZ/q3lg= > /etc/wireguard/private.key)
    ip link add wg0 type wireguard
    wg set wg0 private-key /etc/wireguard/private.key \
      peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= endpoint 198.51.100.2:51820 \
      allowed-ips 10.99.0.1/32 persistent-keepalive 25
    ip addr add 10.99.0.3/24 dev wg0
    ip link set wg0 up
    exit 0 ;;
esac
ip link add ipsec0 type xfrm dev eth2 if_id 42
ip addr add "$tun/30" dev ipsec0
ip link set ipsec0 up
mkdir -p /etc/swanctl/conf.d
cat > /etc/swanctl/conf.d/vpn.conf <<CONF
connections {
  site {
    version = 2
    local_addrs = $me
    remote_addrs = $peer
    proposals = $prop
    if_id_in = $if_in
    if_id_out = $if_out
    local {
      auth = psk
      id = $myid
    }
    remote {
      auth = psk
      id = $peerid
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
secrets {
  ike-site {
    id-1 = hq.example.net
    id-2 = branch.example.net
    secret = "lab-only-psk-hq-branch"
  }
}
CONF
pgrep -x charon >/dev/null || (setsid /usr/lib/strongswan/charon >/dev/null 2>&1 &)
for i in 1 2 3 4 5 6 7 8 9 10; do [ -S /var/run/charon.vici ] && break; sleep 0.5; done
swanctl --load-all >/dev/null 2>&1
true
