#!/bin/sh
# laptop1: alice's laptop (a station). wlan0 is attached by the platform after deploy.
# Starting state: the 802.1X supplicant is configured for PEAP but NOT started, and it does NOT yet
# check the server's certificate (identity and password only). The peap lab starts it; the evil-twin
# lab adds the certificate check; the eap-tls lab switches to a client certificate.
# The lab CA and alice's own key+certificate (fixed test values) are installed now.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
mkdir -p /etc/wpa_supplicant /etc/ssl/lab /opt
ip route del default dev eth0 2>/dev/null || true
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-ent"
  key_mgmt=WPA-EAP
  eap=PEAP
  identity="alice"
  password="alice-lab-pass"
  phase2="auth=MSCHAPV2"
  ieee80211w=1
}
CONF
cat > /etc/ssl/lab/ca.pem <<'PEM'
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
cat > /etc/ssl/lab/alice.key <<'PEM'
-----BEGIN EC PRIVATE KEY-----
MHcCAQEEIHCTlE1aQsz1KWe0AKl4PghUWln2CiVjTtCLaJC0rpFJoAoGCCqGSM49
AwEHoUQDQgAEc49gOHmqTxAkOXXIwDHKbNhQIBo0jmj4yVmmEpv0vPSPf6GhBCSj
h9lAdBorO9TeZyP3y/sL9OBdyYwIzCSiqw==
-----END EC PRIVATE KEY-----
PEM
cat > /etc/ssl/lab/alice.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBVTCB+6ADAgECAgIQATAKBggqhkjOPQQDAjAjMSEwHwYDVQQDDBhQWUlURSBs
YWIgQ0EgKHRlc3Qgb25seSkwHhcNMjYxMjE4MTI1NjUxWhcNNDYxMjEzMTI1NjUx
WjAQMQ4wDAYDVQQDDAVhbGljZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABHOP
YDh5qk8QJDl1yMAxymzYUCAaNI5o+MlZphKb9Lz0j3+hoQQko4fZQHQaKzvU3mcj
98v7C/TgXcmMCMwkoqujMjAwMAkGA1UdEwQCMAAwDgYDVR0PAQH/BAQDAgWgMBMG
A1UdJQQMMAoGCCsGAQUFBwMCMAoGCCqGSM49BAMCA0kAMEYCIQDd9LLNX7wD9DU2
DGz2H0B4NaZMUr5Xu/IKgJY8vKKffAIhAPakWC9ENC8huO+W3Fjb9mCjIf+B6QtP
iD46dgmcNJOZ
-----END CERTIFICATE-----
PEM
# Helper used by the evil-twin lab: try to join pyite-ent on channel 1 (the twin) with alice's current
# supplicant config, then report whether she rejected the twin's certificate and whether she gave up her
# secret. The twin always fails the final MSCHAPv2 check (it does not know the password), so EAP success
# is never the right test. What matters is the certificate check: without it the laptop builds the TLS
# tunnel to the twin and sends its MSCHAPv2 proof (leaked); with it the tunnel is never built.
cat > /opt/try-twin.sh <<'TRY'
#!/bin/sh
pkill -x wpa_supplicant 2>/dev/null; sleep 2
sed 's/^network={/network={\n  scan_freq=2412\n  freq_list=2412/' /etc/wpa_supplicant/wpa.conf > /tmp/try.conf
ip link set wlan0 up 2>/dev/null || true
: > /tmp/try.log
(wpa_supplicant -i wlan0 -c /tmp/try.conf -dd > /tmp/try.log 2>&1 &)
sleep 12
wpa_cli -i wlan0 status 2>&1 | grep -E 'wpa_state|EAP state|selectedMethod' || true
if grep -qiE 'CTRL-EVENT-EAP-TLS-CERT-ERROR|Certificate verification failed|alert.*unknown CA' /tmp/try.log; then
  cert=rejected
else
  cert=none
fi
if grep -qiE 'TLS done, proceed to Phase 2' /tmp/try.log; then built=yes; else built=no; fi
echo "CERTCHECK $cert"
if [ "$cert" = rejected ] || [ "$built" = no ]; then
  echo "RESULT refused-twin"
else
  echo "RESULT leaked-to-twin"
fi
pkill -x wpa_supplicant 2>/dev/null
TRY
chmod +x /opt/try-twin.sh
