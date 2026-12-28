#!/bin/sh
# Task 1: turn radius into a PEAP (MSCHAPv2-in-TLS) server for the enterprise SSID.
# The EAP module: a TLS tunnel with the lab server certificate, then MSCHAPv2 inside it.
cat > /etc/raddb/mods-enabled/eap <<'CONF'
eap {
  default_eap_type = peap
  timer_expire = 60
  max_sessions = 64
  tls-config tls-common {
    private_key_file = ${certdir}/server.pem
    certificate_file = ${certdir}/server.pem
    ca_file = ${certdir}/ca.pem
    cipher_list = "DEFAULT"
    tls_min_version = "1.2"
    tls_max_version = "1.2"
  }
  tls { tls = tls-common }
  peap {
    tls = tls-common
    default_eap_type = mschapv2
    virtual_server = "inner-tunnel"
    # The VLAN is assigned in the inner tunnel; copy its reply out to the AP in the Access-Accept.
    use_tunneled_reply = yes
  }
  mschapv2 { }
}
CONF
# The RADIUS clients: the access point ap1, and localhost so we can self-test with radtest.
# Secrets are lab-local test values.
cat > /etc/raddb/clients.conf <<'CONF'
client ap1 {
  ipaddr = 192.168.30.30
  secret = lab-radius-secret
  nas_type = other
}
client localhost {
  ipaddr = 127.0.0.1
  secret = lab-radius-secret
}
CONF
# The users. alice is staff (VLAN 10); bob is a contractor (VLAN 20). The three Tunnel-* attributes
# are RFC 3580's way for RADIUS to tell the AP which VLAN to put a user in. Lab-local passwords.
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Cleartext-Password := "alice-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "10"
bob Cleartext-Password := "bob-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "20"
CONF
# Log every accept and reject with the user name, then start the server.
sed -i 's/^\(\s*\)auth = no/\1auth = yes/' /etc/raddb/radiusd.conf
pkill -x radiusd 2>/dev/null; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
