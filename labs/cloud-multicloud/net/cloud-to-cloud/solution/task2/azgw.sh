#!/bin/sh
# Task 2: both tunnels on Azure's gateway, from the AWS side's downloaded configuration: one XFRM interface per
# tunnel with Azure's BGP address (the second of each /30), and one IKEv2 connection per tunnel with its own key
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
    secret = "kestrel_azure1_lab_only_6c1a"
  }
  ike-aws2 {
    id-1 = 192.0.2.10
    id-2 = 203.0.113.23
    secret = "kestrel_azure2_lab_only_2f9d"
  }
}
CFG
swanctl --stats >/dev/null 2>&1 || { (/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &); sleep 1; }
for i in $(seq 20); do swanctl --stats >/dev/null 2>&1 && break; sleep 0.5; done
swanctl --load-all >/dev/null
