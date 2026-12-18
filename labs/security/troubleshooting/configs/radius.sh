# radius: FreeRADIUS with PEAP (MSCHAPv2 inside TLS), rebuilt last week from the head office template.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.10.5/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.10.1
# The server's certificate and key, signed by the lab's own CA: test values made for this lab only
cat > /etc/raddb/certs/ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBejCCASCgAwIBAgIUQpY0pnMqSQvBBy0H7J3OS4EqlBMwCgYIKoZIzj0EAwIw
IzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0ZXN0IG9ubHkpMB4XDTI2MTIwNzA0
MjY1NVoXDTQ2MTIwMjA0MjY1NVowIzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0
ZXN0IG9ubHkpMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE4LEqTPFjI06HHvtS
kNN7nAg+l1r2szWtcG2g0kuFCwC9KaGZ2Yig+pBp+5Ogt5LPh222SxaZv2y1qD1n
5TcF0qMyMDAwHQYDVR0OBBYEFLTsWQS826USc/yUlm1l4h1M+qdvMA8GA1UdEwEB
/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIgHVMAriKipcP289nW3/PP2KKSq8Z0
hqG5qfe3fl2TKPECIQD137o1QcEu7ynoo+MKrkJ61FD1ZBYznB9LaBJ05SuYdg==
-----END CERTIFICATE-----
PEM
cat > /etc/raddb/certs/server.pem <<'PEM'
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgDaaUEni+iW5UpPs3
dkZp+86TVAUGODb3OaW1ZQkJ6sOhRANCAATJ9ughH/cDiNg6m/KLbkyk1WxgmjYP
XToQZjfavMI5/lze8/SNiz/WJso4VGbaHOmUPf9VdChKBRf57X7DQnHg
-----END PRIVATE KEY-----
-----BEGIN CERTIFICATE-----
MIIBZzCCAQ6gAwIBAgIUJn4Lc7aE3j90DgfD38lWyZq/TaYwCgYIKoZIzj0EAwIw
IzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0ZXN0IG9ubHkpMB4XDTI2MTIwNzA0
MjY1NVoXDTQ2MTIwMjA0MjY1NVowFTETMBEGA1UEAwwKcmFkaXVzLmxhYjBZMBMG
ByqGSM49AgEGCCqGSM49AwEHA0IABMn26CEf9wOI2Dqb8otuTKTVbGCaNg9dOhBm
N9q8wjn+XN7z9I2LP9YmyjhUZtoc6ZQ9/1V0KEoFF/ntfsNCceCjLjAsMBUGA1Ud
EQQOMAyCCnJhZGl1cy5sYWIwEwYDVR0lBAwwCgYIKwYBBQUHAwEwCgYIKoZIzj0E
AwIDRwAwRAIgfyiXTgTb0TKR86U8/fc5Lgc5hiBmtJhhOLKEhYFMjogCIAh4p4K+
6cxAOkbgVmZaOb+IxxB88VV49K6cmA2T/d2E
-----END CERTIFICATE-----
PEM
chown -R root:radius /etc/raddb/certs; chmod 640 /etc/raddb/certs/server.pem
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
  peap {
    tls = tls-common
    default_eap_type = mschapv2
    virtual_server = "inner-tunnel"
    use_tunneled_reply = yes
  }
  mschapv2 {
  }
}
CONF
# The switch (the RADIUS client) and its shared secret, a lab-local test value
cat > /etc/raddb/clients.conf <<'CONF'
client sw1 {
  ipaddr = 192.168.10.20
  secret = lab-radius-secret
  shortname = sw1
}
CONF
# Users: lab-local test credentials. bob's reply carries a VLAN assignment (RFC 3580 tunnel attributes).
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Cleartext-Password := "alice-lab-pass"
bob Cleartext-Password := "bob-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "20"
CONF
# Log every accept and reject, with the user name
sed -i 's/^\(\s*\)auth = no/\1auth = yes/' /etc/raddb/radiusd.conf
mkdir -p /var/log/radius && chown radius:radius /var/log/radius
radiusd -l /var/log/radius/radius.log
