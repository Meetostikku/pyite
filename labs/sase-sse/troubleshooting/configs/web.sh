# web: the in-lab Internet's web sites and its DNS server, on one host (192.0.2.0/24, its router is inet).
#   192.0.2.10 web itself · .11 www.news.example · .12 www.bank.example · .13 www.health.example
#   .14 www.casino.example · .15 files.example (downloads) · .16 saas.example (a SaaS application) · .53 DNS
# Every site answers on HTTP and HTTPS with its own certificate signed by Example Web Root CA, the lab's stand-in for
# a public CA (keys and certificates: test values for this lab only). nginx logs who asked for what in
# /var/log/nginx/sites.log: the client address it saw, the site, the request.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 192.0.2.10/24 dev eth1 2>/dev/null
for a in 11 12 13 14 15 16 53; do ip addr add 192.0.2.$a/24 dev eth1 2>/dev/null; done
ip link set eth1 up
ip route replace default via 192.0.2.1
printf 'nameserver 127.0.0.1\n' > /etc/resolv.conf
# DNS: dnsmasq answers the sites' names and the lab's node names (from /etc/hosts), and nothing else
cat > /etc/dnsmasq.d/sites.conf <<'DNS'
listen-address=192.0.2.53,127.0.0.1
bind-interfaces
no-resolv
domain-needed
# the lab's own domain: dnsmasq answers it alone (no AAAA records: a name has an IPv4 address only)
local=/example/
host-record=www.news.example,192.0.2.11
host-record=www.bank.example,192.0.2.12
host-record=www.health.example,192.0.2.13
host-record=www.casino.example,192.0.2.14
host-record=files.example,192.0.2.15
host-record=saas.example,192.0.2.16
log-queries
log-facility=/var/log/dnsmasq.log
DNS
pkill dnsmasq 2>/dev/null; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq -C /dev/null --conf-dir=/etc/dnsmasq.d
# the sites' certificates (one per name, each with the root after it) and their key
mkdir -p /etc/nginx/tls
cat > /etc/nginx/tls/www.news.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIByDCCAW+gAwIBAgICGkwwCgYIKoZIzj0EAwIwPzEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhhbXBsZSBXZWIgUm9vdCBDQTAe
Fw0yNjEyMjQwNzIzNTlaFw0zNjEyMjEwNzIzNTlaMBsxGTAXBgNVBAMMEHd3dy5u
ZXdzLmV4YW1wbGUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQgUVn2pAvKEUby
oES+MHd/f9CNG/CUnwG1T6rSBGTA5mDdoDcVEQdCXW78pqvYVENjmrw7HbEJQG/8
Dd6ldeaFo38wfTAbBgNVHREEFDASghB3d3cubmV3cy5leGFtcGxlMBMGA1UdJQQM
MAoGCCsGAQUFBwMBMAkGA1UdEwQCMAAwHQYDVR0OBBYEFNNcwtHFfGMdKSuiHxGf
WN2LNtVaMB8GA1UdIwQYMBaAFMk1SI0u8zQ7KgatPgIbUX1kQ+/UMAoGCCqGSM49
BAMCA0cAMEQCIAuWKogCBdvB3ioN0mZtunwl0tP+5xbPrda0SebTyHtzAiADVCyv
RU0R9ORGqIYWNDFBj+7/L2kh/QWF/MKGEAZ82A==
-----END CERTIFICATE-----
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
PEM
cat > /etc/nginx/tls/www.bank.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIByTCCAW+gAwIBAgICKnowCgYIKoZIzj0EAwIwPzEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhhbXBsZSBXZWIgUm9vdCBDQTAe
Fw0yNjEyMjQwNzIzNTlaFw0zNjEyMjEwNzIzNTlaMBsxGTAXBgNVBAMMEHd3dy5i
YW5rLmV4YW1wbGUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQgUVn2pAvKEUby
oES+MHd/f9CNG/CUnwG1T6rSBGTA5mDdoDcVEQdCXW78pqvYVENjmrw7HbEJQG/8
Dd6ldeaFo38wfTAbBgNVHREEFDASghB3d3cuYmFuay5leGFtcGxlMBMGA1UdJQQM
MAoGCCsGAQUFBwMBMAkGA1UdEwQCMAAwHQYDVR0OBBYEFNNcwtHFfGMdKSuiHxGf
WN2LNtVaMB8GA1UdIwQYMBaAFMk1SI0u8zQ7KgatPgIbUX1kQ+/UMAoGCCqGSM49
BAMCA0gAMEUCIQD23uIi04jymQrkt1PGMm9uoznPjfAodW+dvQTgDNj7GgIgNAe8
sEhVcSUPBMyVW//FkU9oe7NHml0v09ila96OsXo=
-----END CERTIFICATE-----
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
PEM
cat > /etc/nginx/tls/www.health.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBzTCCAXSgAwIBAgICH8YwCgYIKoZIzj0EAwIwPzEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhhbXBsZSBXZWIgUm9vdCBDQTAe
Fw0yNjEyMjQwNzIzNTlaFw0zNjEyMjEwNzIzNTlaMB0xGzAZBgNVBAMMEnd3dy5o
ZWFsdGguZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABCBRWfakC8oR
RvKgRL4wd39/0I0b8JSfAbVPqtIEZMDmYN2gNxURB0Jdbvymq9hUQ2OavDsdsQlA
b/wN3qV15oWjgYEwfzAdBgNVHREEFjAUghJ3d3cuaGVhbHRoLmV4YW1wbGUwEwYD
VR0lBAwwCgYIKwYBBQUHAwEwCQYDVR0TBAIwADAdBgNVHQ4EFgQU01zC0cV8Yx0p
K6IfEZ9Y3Ys21VowHwYDVR0jBBgwFoAUyTVIjS7zNDsqBq0+AhtRfWRD79QwCgYI
KoZIzj0EAwIDRwAwRAIgGNgmSNcUMQYJbAfiN8IYSbgXF7KU/tRqXRVPk4Hf2TAC
IDfs8YHQ6IUBlM1dWbErbLIWKj+ddfQeE8wegeFz3/w0
-----END CERTIFICATE-----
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
PEM
cat > /etc/nginx/tls/www.casino.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBzzCCAXSgAwIBAgICGZkwCgYIKoZIzj0EAwIwPzEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhhbXBsZSBXZWIgUm9vdCBDQTAe
Fw0yNjEyMjQwNzIzNTlaFw0zNjEyMjEwNzIzNTlaMB0xGzAZBgNVBAMMEnd3dy5j
YXNpbm8uZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABCBRWfakC8oR
RvKgRL4wd39/0I0b8JSfAbVPqtIEZMDmYN2gNxURB0Jdbvymq9hUQ2OavDsdsQlA
b/wN3qV15oWjgYEwfzAdBgNVHREEFjAUghJ3d3cuY2FzaW5vLmV4YW1wbGUwEwYD
VR0lBAwwCgYIKwYBBQUHAwEwCQYDVR0TBAIwADAdBgNVHQ4EFgQU01zC0cV8Yx0p
K6IfEZ9Y3Ys21VowHwYDVR0jBBgwFoAUyTVIjS7zNDsqBq0+AhtRfWRD79QwCgYI
KoZIzj0EAwIDSQAwRgIhAKo3+R6ptqLimskG9KEwE2a4JU6tmQlYj8GbYt/NAEAp
AiEA5JXXU0cpmTTnjxhHK3I6EWxq/fkxf+n4wEFNlBLsuiI=
-----END CERTIFICATE-----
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
PEM
cat > /etc/nginx/tls/files.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBwzCCAWmgAwIBAgICGTwwCgYIKoZIzj0EAwIwPzEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhhbXBsZSBXZWIgUm9vdCBDQTAe
Fw0yNjEyMjQwNzIzNTlaFw0zNjEyMjEwNzIzNTlaMBgxFjAUBgNVBAMMDWZpbGVz
LmV4YW1wbGUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQgUVn2pAvKEUbyoES+
MHd/f9CNG/CUnwG1T6rSBGTA5mDdoDcVEQdCXW78pqvYVENjmrw7HbEJQG/8Dd6l
deaFo3wwejAYBgNVHREEETAPgg1maWxlcy5leGFtcGxlMBMGA1UdJQQMMAoGCCsG
AQUFBwMBMAkGA1UdEwQCMAAwHQYDVR0OBBYEFNNcwtHFfGMdKSuiHxGfWN2LNtVa
MB8GA1UdIwQYMBaAFMk1SI0u8zQ7KgatPgIbUX1kQ+/UMAoGCCqGSM49BAMCA0gA
MEUCIDAqRHQp153+qdI7VdD1qpqzF25qwwZs2zBCWcEHrJ+cAiEA7RM+08nirTVi
E4Zos4cY6QEl5wGHhVzf9Q/1+USUWr8=
-----END CERTIFICATE-----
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
PEM
cat > /etc/nginx/tls/saas.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBwTCCAWegAwIBAgICHrEwCgYIKoZIzj0EAwIwPzEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhhbXBsZSBXZWIgUm9vdCBDQTAe
Fw0yNjEyMjQwNzIzNTlaFw0zNjEyMjEwNzIzNTlaMBcxFTATBgNVBAMMDHNhYXMu
ZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABCBRWfakC8oRRvKgRL4w
d39/0I0b8JSfAbVPqtIEZMDmYN2gNxURB0Jdbvymq9hUQ2OavDsdsQlAb/wN3qV1
5oWjezB5MBcGA1UdEQQQMA6CDHNhYXMuZXhhbXBsZTATBgNVHSUEDDAKBggrBgEF
BQcDATAJBgNVHRMEAjAAMB0GA1UdDgQWBBTTXMLRxXxjHSkroh8Rn1jdizbVWjAf
BgNVHSMEGDAWgBTJNUiNLvM0OyoGrT4CG1F9ZEPv1DAKBggqhkjOPQQDAgNIADBF
AiAyB5WReCR78nfJftOLDmUGQg54gN/6HIMonk0dl9xcvQIhAMyJhDGfxVIV/1U+
wfYpA7GetEm2AzEzR/xZauvv3e3n
-----END CERTIFICATE-----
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
PEM
cat > /etc/nginx/tls/site.key <<'PEM'
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgSxze151WA9g7G3yH
ytgJKWYVVlpH9CBALPdKn7GsTbahRANCAAQgUVn2pAvKEUbyoES+MHd/f9CNG/CU
nwG1T6rSBGTA5mDdoDcVEQdCXW78pqvYVENjmrw7HbEJQG/8Dd6ldeaF
-----END PRIVATE KEY-----
PEM
# nginx loads a certificate named by a variable at each handshake, in its worker (user nginx)
chown root:nginx /etc/nginx/tls/site.key; chmod 640 /etc/nginx/tls/site.key
# the sites' pages and files. The EICAR test file (eicar.org: a harmless 68-byte file every antivirus product
# reports as if it were a virus, to test a scanner) is put together from two halves, so no file in the lab's
# folder is reported by a scanner on the computer that holds it.
for s in news bank health casino files saas; do mkdir -p /srv/www/$s; done
echo "Harbor Daily News: today's headlines" > /srv/www/news/index.html
echo "Example Bank: online banking" > /srv/www/bank/index.html
echo "Example Health: your patient portal" > /srv/www/health/index.html
echo "Lucky Casino: place your bets" > /srv/www/casino/index.html
echo "files.example: downloads" > /srv/www/files/index.html
echo "saas.example: the team's project tracker" > /srv/www/saas/index.html
printf 'Quarterly report: all figures are made up for this lab.\n' > /srv/www/files/report.txt
e1='X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR'; e2='-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'
printf '%s%s' "$e1" "$e2" > /srv/www/files/eicar.com
cp /srv/www/files/eicar.com /srv/www/bank/eicar.com
cat > /etc/nginx/http.d/default.conf <<'NGX'
log_format sites '$remote_addr $host "$request" $status $body_bytes_sent';
access_log /var/log/nginx/sites.log sites;
map $host $site {
  www.news.example news; www.bank.example bank; www.health.example health;
  www.casino.example casino; files.example files; saas.example saas; default news;
}
server {
  listen 80 default_server;
  listen 443 ssl default_server;
  server_name _;
  ssl_certificate /etc/nginx/tls/$ssl_server_name.crt;
  ssl_certificate_key /etc/nginx/tls/site.key;
  root /srv/www/$site;
  default_type text/plain;
  location = /index.html { default_type text/html; }
}
NGX
mkdir -p /run/nginx
nginx -s stop 2>/dev/null; sleep 0.2; nginx

# files.example's certificate
cat > /etc/nginx/tls/files.example.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBhDCCASugAwIBAgICIAEwCgYIKoZIzj0EAwIwQTEfMB0GA1UECgwWRXhhbXBs
ZSBUcnVzdCBTZXJ2aWNlczEeMBwGA1UEAwwVRXhhbXBsZSBXZWIgUm9vdCBDQSAy
MB4XDTI2MTIyNDA3NTMxNVoXDTM2MTIyMTA3NTMxNVowGDEWMBQGA1UEAwwNZmls
ZXMuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABCBRWfakC8oRRvKg
RL4wd39/0I0b8JSfAbVPqtIEZMDmYN2gNxURB0Jdbvymq9hUQ2OavDsdsQlAb/wN
3qV15oWjPDA6MBgGA1UdEQQRMA+CDWZpbGVzLmV4YW1wbGUwEwYDVR0lBAwwCgYI
KwYBBQUHAwEwCQYDVR0TBAIwADAKBggqhkjOPQQDAgNHADBEAiA03R3mEJ2xIQuT
BhLnfmIG5h/qiagWJM0XzEbMuyWnjQIgFKH6z5XBpemg7n9qIRPfPemLFIjvIWUL
zQZXkR/RXRo=
-----END CERTIFICATE-----
PEM
nginx -s reload 2>/dev/null || true
