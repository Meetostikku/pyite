# home: alice's laptop at home, on a home broadband line (203.0.113.10/30, its router is inet). It has an
# OpenZiti tunneler; the ztna lab enrolls it.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 203.0.113.10/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 203.0.113.9
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf
# the PoP's CA certificate (public, no key), so the laptop can check the access proxy's certificate (ztna-proxy)
cat > /etc/ssl/certs/harbor-pop-ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
MIIB7DCCAZKgAwIBAgIUZo3AJzA5y0EfEwIEIU2BtZN9FAIwCgYIKoZIzj0EAwIw
QjEdMBsGA1UECgwUSGFyYm9yIEZyZWlnaHQgTGluZXMxITAfBgNVBAMMGEhhcmJv
ciBQb1AgSW5zcGVjdGlvbiBDQTAeFw0yNjEyMjQwNzAzNDlaFw0zNjEyMjEwNzAz
NDlaMEIxHTAbBgNVBAoMFEhhcmJvciBGcmVpZ2h0IExpbmVzMSEwHwYDVQQDDBhI
YXJib3IgUG9QIEluc3BlY3Rpb24gQ0EwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC
AAQmGxBU7kFSz4gB7Dlq26C5rkWYGBl7fI3Xztk4BRnR1aSUwRZ0DaeGPzidMV2E
vrSkNunjsTSmmS8808iq0dNoo2YwZDAdBgNVHQ4EFgQUKfph8P2i0R4C5GRVw7mP
BY5ZjvEwHwYDVR0jBBgwFoAUKfph8P2i0R4C5GRVw7mPBY5ZjvEwEgYDVR0TAQH/
BAgwBgEB/wIBADAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgBp0U
kfzi2c75JjetOtaKE4Fb4uP4N/PKLFZ0/fzOjgcCIQChNHQnpdV9tqYwXEN1jvVu
oT0DR9w/Y+uBdbjxAbLcgw==
-----END CERTIFICATE-----
PEM
