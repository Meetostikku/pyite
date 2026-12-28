# hq: a responder for the home office. The home router's public address can change and is shared,
# so hq accepts the peer from any address (remote_addrs = %any) and knows it by its identity.
cat > /etc/swanctl/conf.d/home.conf <<'CONF'
connections {
  home {
    version = 2
    local_addrs = 198.51.100.2
    remote_addrs = %any
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = hq.example.net
    }
    remote {
      auth = psk
      id = home.example.net
    }
    children {
      home-lan {
        local_ts = 10.1.0.0/24
        remote_ts = 10.3.0.0/24
        esp_proposals = aes256gcm16-ecp256
      }
    }
  }
}
secrets {
  ike-home {
    id-1 = hq.example.net
    id-2 = home.example.net
    secret = "lab-only-psk-hq-home"
  }
}
CONF
swanctl --load-all
