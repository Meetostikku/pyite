# Ticket 1: files.example's new certificate comes from the Example Web Root CA 2, which the PoP did not trust.
# Add the new root to the roots Squid checks sites against (tls_outgoing_options cafile=), then restart Squid.
grep -q 'Example Web Root CA 2' /etc/squid/tls/web-roots.pem 2>/dev/null || cat >> /etc/squid/tls/web-roots.pem <<'PEM'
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
systemctl restart squid
