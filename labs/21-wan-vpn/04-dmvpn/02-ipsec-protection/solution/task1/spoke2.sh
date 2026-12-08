# The IPsec profile nhrpd asks for: IKEv2, transport mode, protecting only GRE between this
# router's Internet address and whichever peer nhrpd names. No remote address: nhrpd supplies it.
cat > /etc/swanctl/conf.d/dmvpn.conf <<'CONF'
connections {
  dmvpn {
    version = 2
    pull = no
    mobike = no
    dpd_delay = 15
    dpd_timeout = 30
    unique = replace
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
    }
    remote {
      auth = psk
    }
    children {
      dmvpn {
        esp_proposals = aes256gcm16-ecp256
        local_ts = dynamic[gre]
        remote_ts = dynamic[gre]
        mode = transport
      }
    }
  }
}
secrets {
  ike-dmvpn {
    secret = "lab-only-psk-dmvpn"
  }
}
CONF
# load once: reloading a changed profile makes nhrpd tear down and rebuild its SAs
swanctl --list-conns 2>/dev/null | grep -q "^dmvpn:" || swanctl --load-all
# then point gre1 at the profile, once: setting it again makes nhrpd drop and rebuild every peer
vtysh -c "show running-config" | grep -q "tunnel protection vici profile dmvpn" || \
  vtysh -c "configure terminal" -c "interface gre1" -c "tunnel protection vici profile dmvpn"
