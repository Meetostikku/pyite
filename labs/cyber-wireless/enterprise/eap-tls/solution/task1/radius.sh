#!/bin/sh
# Task 1: reconfigure the server to require EAP-TLS (client certificates), not PEAP.
cat > /etc/raddb/mods-enabled/eap <<'CONF'
eap {
  default_eap_type = tls
  timer_expire = 60
  max_sessions = 64
  tls-config tls-common {
    private_key_file = ${certdir}/server.pem
    certificate_file = ${certdir}/server.pem
    ca_file = ${certdir}/ca-crl.pem
    check_crl = yes
    cipher_list = "DEFAULT"
    tls_min_version = "1.2"
    tls_max_version = "1.2"
  }
  tls { tls = tls-common }
}
CONF
pkill -x radiusd 2>/dev/null; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
