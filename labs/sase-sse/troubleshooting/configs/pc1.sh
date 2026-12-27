# pc1: a laptop at branch 1 (10.1.0.10/24, its edge is 10.1.0.1). It resolves names with the lab's DNS server on web, and
# trusts two certificate authorities: Example Web Root CA (the in-lab "public" CA that signed the sites'
# certificate) and Harbor PoP Inspection CA (the company's own CA that the PoP's proxy signs with), as a
# company laptop does when IT installs the inspection CA.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 10.1.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.1.0.1
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf
grep -q 'Harbor PoP Inspection CA' /etc/ssl/certs/ca-certificates.crt 2>/dev/null || cat >> /etc/ssl/certs/ca-certificates.crt <<'PEM'
# Example Web Root CA (lab test value)
-----BEGIN CERTIFICATE-----
MIIB4zCCAYmgAwIBAgIULHlNhYacoNwkOpMkdcznT1NL8RMwCgYIKoZIzj0EAwIw
PzEfMB0GA1UECgwWRXhhbXBsZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhh
bXBsZSBXZWIgUm9vdCBDQTAeFw0yNjEyMjQwNzAzNDlaFw0zNjEyMjEwNzAzNDla
MD8xHzAdBgNVBAoMFkV4YW1wbGUgVHJ1c3QgU2VydmljZXMxHDAaBgNVBAMME0V4
YW1wbGUgV2ViIFJvb3QgQ0EwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQIAvq+
mfVNaRCt5/nNcyXqesH0wKi18DZgOOYAA6mrM0QRZTJKWxTwfPYaPF457RbAqKEf
bMlCtN/e9yAdEFIYo2MwYTAdBgNVHQ4EFgQUyTVIjS7zNDsqBq0+AhtRfWRD79Qw
HwYDVR0jBBgwFoAUyTVIjS7zNDsqBq0+AhtRfWRD79QwDwYDVR0TAQH/BAUwAwEB
/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIhAODkT2LLmhsX/r02
gfYtuzSrifNrDOVVuqB/iC0pfsWKAiBJ9PygT+GXvYdRAk6HpwZ+Tbe+YkijIs34
MZEDkbD+Dg==
-----END CERTIFICATE-----
# Harbor PoP Inspection CA (lab test value)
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

# the operating system's trusted roots
grep -q 'Example Web Root CA 2' /etc/ssl/certs/ca-certificates.crt || cat >> /etc/ssl/certs/ca-certificates.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBxzCCAWygAwIBAgIUBGUiponSIDmE09LHTH5C9hLlifMwCgYIKoZIzj0EAwIw
QTEfMB0GA1UECgwWRXhhbXBsZSBUcnVzdCBTZXJ2aWNlczEeMBwGA1UEAwwVRXhh
bXBsZSBXZWIgUm9vdCBDQSAyMB4XDTI2MTIyNDA3NTMxNVoXDTM2MTIyMTA3NTMx
NVowQTEfMB0GA1UECgwWRXhhbXBsZSBUcnVzdCBTZXJ2aWNlczEeMBwGA1UEAwwV
RXhhbXBsZSBXZWIgUm9vdCBDQSAyMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE
DtC/li3zlwtxVKGF7WuMjpb1vSgfMZqWcoYAngEaEwuKOzlKeL7GWazG7f4upZva
FuGvUC8myEM5IK2/eh0vA6NCMEAwHQYDVR0OBBYEFICW6SLKDSKkaaO2OInupjhI
5QDLMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMC
A0kAMEYCIQCXu6l+kuOrKgUTleatYc1rpypr8tu+s6n0BwzNveaCyAIhAJXp+UZ8
uyqleJUPnObeBwHmniRmbWdhmnyA0pjoR0sf
-----END CERTIFICATE-----
PEM
