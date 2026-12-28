#!/bin/sh
# radius: the authentication server for the enterprise SSID (FreeRADIUS 3.0.x).
# Starting state: the lab's fixed certificate authority, server certificate and CRLs are installed,
# but the EAP method, the RADIUS clients and the users are NOT configured and radiusd is NOT running,
# so no laptop can authenticate yet. The peap lab's tasks configure and start it.
# All keys and certificates below are fixed test values for this lab only, trusted nowhere else.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.30.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.30.1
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
cat > /etc/raddb/certs/crl.pem <<'PEM'
-----BEGIN X509 CRL-----
MIG7MGMCAQEwCgYIKoZIzj0EAwIwIzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0
ZXN0IG9ubHkpFw0yNjEyMTgxMjU2NTFaFw0zNjEyMTUxMjU2NTFaoA8wDTALBgNV
HRQEBAICEAAwCgYIKoZIzj0EAwIDSAAwRQIhANQdicxTkoLz2tnov3/d+8jcKsOg
RwDtUlEb9NM6vS7RAiBwzdJwA2E9SoFuG7/omXOTx7Y6ixdOs4mwB+Q3+wYkCA==
-----END X509 CRL-----
PEM
cat > /etc/raddb/certs/crl-revoked.pem <<'PEM'
-----BEGIN X509 CRL-----
MIHRMHoCAQEwCgYIKoZIzj0EAwIwIzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0
ZXN0IG9ubHkpFw0yNjEyMTgxMjU2NTFaFw0zNjEyMTUxMjU2NTFaMBUwEwICEAIX
DTI2MTIxODEyNTY1MVqgDzANMAsGA1UdFAQEAgIQATAKBggqhkjOPQQDAgNHADBE
AiBwI8kqmaclLgzPScY91x0uEeXvjuhnHd1jLOBsQVyNRQIgTJqNQK98osekt64e
xH1yEwUwxr1ESpErmMWPNbDWo60=
-----END X509 CRL-----
PEM
# FreeRADIUS reads the CA and the CRL from one file when CRL checking is on (the eap-tls lab uses this).
cat /etc/raddb/certs/ca.pem /etc/raddb/certs/crl.pem > /etc/raddb/certs/ca-crl.pem
chgrp -R radius /etc/raddb/certs 2>/dev/null || true
chmod -R o-rwx /etc/raddb/certs 2>/dev/null || true
