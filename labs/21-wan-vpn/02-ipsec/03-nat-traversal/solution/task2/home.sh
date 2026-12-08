# home: the initiator, behind the NAT router. It knows hq's public address and starts the tunnel.
cat > /etc/swanctl/conf.d/hq.conf <<'CONF'
connections {
  hq {
    version = 2
    remote_addrs = 198.51.100.2
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = home.example.net
    }
    remote {
      auth = psk
      id = hq.example.net
    }
    children {
      home-lan {
        local_ts = 10.3.0.0/24
        remote_ts = 10.1.0.0/24
        esp_proposals = aes256gcm16-ecp256
        start_action = start
      }
    }
  }
}
secrets {
  ike-hq {
    id-1 = home.example.net
    id-2 = hq.example.net
    secret = "lab-only-psk-hq-home"
  }
}
CONF
swanctl --load-all
