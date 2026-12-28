#!/bin/sh
# radius: the office's authentication server (FreeRADIUS 3), run by the identity team. PEAP with
# MSCHAPv2 inside for pyite-staff. The certificates are the enterprise series' fixed lab test values,
# trusted nowhere else; the secrets and passwords are lab-local test values.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.30.10/24 dev eth1
ip route add default via 192.168.30.1 2>/dev/null || true
mkdir -p /etc/raddb/certs /var/log/radius
chown radius:radius /var/log/radius 2>/dev/null || true
cat > /etc/raddb/certs/ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBeTCCASCgAwIBAgIUVqvuY9FMosYDnCR4VYZX38LRDCowCgYIKoZIzj0EAwIw
IzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0ZXN0IG9ubHkpMB4XDTI2MTIxODEy
NTY1MVoXDTQ2MTIxMzEyNTY1MVowIzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0
ZXN0IG9ubHkpMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEALDm52dq9pTIp+ME
x1E3lTMnRMOXndxQEBNfxFZAw9zsPeeH4xppN27CuY3+Ko9MrwGQS6aEAlW9TkZV
FUSKtqMyMDAwHQYDVR0OBBYEFJFtcNw+peCls167/SqaSv6oSLtoMA8GA1UdEwEB
/wQFMAMBAf8wCgYIKoZIzj0EAwIDRwAwRAIgGGeBMykx3SL9dQ9AmTs5r4KPWMLW
DPDN7mnB1g6F2FICID7UrmIsg+VtdFIm5lvdPlBySu2l9VtXK3XNVTvPZ31c
-----END CERTIFICATE-----
PEM
cat > /etc/raddb/certs/server.pem <<'PEM'
-----BEGIN EC PRIVATE KEY-----
MHcCAQEEIFS0yKOP3ikUQC1e7Keb4DXzm8W4LwPYyn6xsb372mKgoAoGCCqGSM49
AwEHoUQDQgAEWYAJEoK0Kl+b5MHAi3Br/B9y5/dyHzzMWoH1vZ2WUbUU5JZjAtPa
Yibg8Kvt6BLYHJ6fWsduF4rcH0O0DylpZQ==
-----END EC PRIVATE KEY-----
-----BEGIN CERTIFICATE-----
MIIBcTCCARegAwIBAgICEAAwCgYIKoZIzj0EAwIwIzEhMB8GA1UEAwwYUFlJVEUg
bGFiIENBICh0ZXN0IG9ubHkpMB4XDTI2MTIxODEyNTY1MVoXDTQ2MTIxMzEyNTY1
MVowFTETMBEGA1UEAwwKcmFkaXVzLmxhYjBZMBMGByqGSM49AgEGCCqGSM49AwEH
A0IABFmACRKCtCpfm+TBwItwa/wfcuf3ch88zFqB9b2dllG1FOSWYwLT2mIm4PCr
7egS2Byen1rHbheK3B9DtA8paWWjSTBHMAkGA1UdEwQCMAAwDgYDVR0PAQH/BAQD
AgWgMBMGA1UdJQQMMAoGCCsGAQUFBwMBMBUGA1UdEQQOMAyCCnJhZGl1cy5sYWIw
CgYIKoZIzj0EAwIDSAAwRQIgfJ6keW0Xj7PMOc5mFou30yU7Ftq2srx9xNZgHXI4
7oMCIQDm+HHE+L+7hG/6YJ/jUWKCqRvjmTBOK1cqHnrS/3Jpaw==
-----END CERTIFICATE-----
PEM
chgrp -R radius /etc/raddb/certs 2>/dev/null || true
chmod -R o-rwx /etc/raddb/certs 2>/dev/null || true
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
  }
  mschapv2 { }
}
CONF
# The RADIUS clients (the access points that may ask this server), and localhost for radtest.
cat > /etc/raddb/clients.conf <<'CONF'
client ap1 {
  ipaddr = 192.168.30.30
  secret = office-radius-2026
  nas_type = other
}
client localhost {
  ipaddr = 127.0.0.1
  secret = office-radius-2026
}
CONF
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Cleartext-Password := "alice-lab-pass"
CONF
cat > /root/changes.txt <<'CHG'
Change records: radius (identity team)

CHG-3088  Tue  applied   FreeRADIUS restarted after the monthly package check. No config change.
CHG-3101  Sun  applied   Quarterly maintenance of the RADIUS service, as in the runbook (22:00-23:00).
                         Done by the identity team's on-call. Tested with radtest from localhost: OK.
CHG
# Log every accept and reject with the user name, then start the server.
sed -i 's/^\(\s*\)auth = no/\1auth = yes/' /etc/raddb/radiusd.conf
radiusd -l /var/log/radius/radius.log
# What the identity team's configuration looks like after CHG-3101 (a check compares against it).
sha256sum /etc/raddb/clients.conf /etc/raddb/mods-enabled/eap /etc/raddb/mods-config/files/authorize > /var/lib/radius-config.sha256
