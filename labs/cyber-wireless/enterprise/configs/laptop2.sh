#!/bin/sh
# laptop2: bob's laptop (a station). Same as laptop1 but a different user; RADIUS puts bob in VLAN 20.
# In the eap-tls lab this laptop plays the "lost" laptop whose client certificate is revoked.
# laptop2's own key+certificate (fixed test values) and the lab CA are installed now.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
mkdir -p /etc/wpa_supplicant /etc/ssl/lab
ip route del default dev eth0 2>/dev/null || true
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-ent"
  key_mgmt=WPA-EAP
  eap=PEAP
  identity="bob"
  password="bob-lab-pass"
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
cat > /etc/ssl/lab/laptop2.key <<'PEM'
-----BEGIN EC PRIVATE KEY-----
MHcCAQEEIB/E3+XXlvXRwwVRBn/28luZS1vuBlUBOdhWrKJSBnsqoAoGCCqGSM49
AwEHoUQDQgAEzaGiPNg5vtOODfG9G+lSoStezxXulcdsn0nFW/SpoT97GGmoRseq
MVrQQO0wBsZdnxKbNcuZY6649JMRWV9t/w==
-----END EC PRIVATE KEY-----
PEM
cat > /etc/ssl/lab/laptop2.crt <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBVTCB/aADAgECAgIQAjAKBggqhkjOPQQDAjAjMSEwHwYDVQQDDBhQWUlURSBs
YWIgQ0EgKHRlc3Qgb25seSkwHhcNMjYxMjE4MTI1NjUxWhcNNDYxMjEzMTI1NjUx
WjASMRAwDgYDVQQDDAdsYXB0b3AyMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE
zaGiPNg5vtOODfG9G+lSoStezxXulcdsn0nFW/SpoT97GGmoRseqMVrQQO0wBsZd
nxKbNcuZY6649JMRWV9t/6MyMDAwCQYDVR0TBAIwADAOBgNVHQ8BAf8EBAMCBaAw
EwYDVR0lBAwwCgYIKwYBBQUHAwIwCgYIKoZIzj0EAwIDRwAwRAIgJDSli/oToeXW
6az0kMjrIMT+0/FXpb56NPNnp3VlnzgCIDVQl/ybrtdABz1y7SRCcX4pOXrB/9RS
E5Rx916sL1B6
-----END CERTIFICATE-----
PEM
