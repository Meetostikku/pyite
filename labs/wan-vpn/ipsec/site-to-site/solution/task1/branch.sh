# branch: the mirror image of hq's connection. The pre-shared key is a lab-only value.
cat > /etc/swanctl/conf.d/hq.conf <<'CONF'
connections {
  hq {
    version = 2
    local_addrs = 203.0.113.2
    remote_addrs = 198.51.100.2
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = branch.example.net
    }
    remote {
      auth = psk
      id = hq.example.net
    }
    children {
      lans {
        local_ts = 10.2.0.0/24
        remote_ts = 10.1.0.0/24
        esp_proposals = aes256gcm16-ecp256
        start_action = trap
      }
    }
  }
}
CONF
# the key lives in its own file, so the connection can change without touching it
cat > /etc/swanctl/conf.d/secrets.conf <<'CONF'
secrets {
  ike-hq {
    id-1 = hq.example.net
    id-2 = branch.example.net
    secret = "lab-only-psk-hq-branch"
  }
}
CONF
swanctl --load-all
