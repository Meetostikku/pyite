#!/bin/sh
# laptop1: alice's staff laptop. pyite-staff is WPA2-Enterprise: PEAP, with MSCHAPv2 inside the TLS
# tunnel, and the laptop checks the server's certificate (the lab CA and the name radius.lab).
mkdir -p /etc/ssl/lab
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
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-staff"
  key_mgmt=WPA-EAP
  eap=PEAP
  identity="alice"
  password="alice-lab-pass"
  phase2="auth=MSCHAPV2"
  ca_cert="/etc/ssl/lab/ca.pem"
  domain_suffix_match="radius.lab"
  ieee80211w=1
}
CONF
ip link set wlan0 up
# wpa_supplicant's messages go to /var/log/wpa_supplicant.log (-t adds a time stamp to each line).
wpa_supplicant -t -i wlan0 -D nl80211 -c /etc/wpa_supplicant/wpa.conf >> /var/log/wpa_supplicant.log 2>&1 </dev/null &
nohup /usr/local/bin/netmgr >/dev/null 2>&1 </dev/null &
